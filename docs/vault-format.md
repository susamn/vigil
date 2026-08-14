# vigil — Vault Format

On-disk format for `/var/lib/vigil/vault.vgl`.

Rationale: [ADR-003](decisions/003-envelope-encryption.md).

---

## Why two layers

The naive design derives a key from the passphrase and encrypts the secrets with it
directly. That works, and it has two bad properties:

- Changing the passphrase means decrypting and re-encrypting **every secret**.
- Adding a second way in means keeping a **second full encrypted copy** of everything.

So vigil uses envelope encryption. A random 32-byte **DEK** (data encryption key) encrypts
the body. The passphrase encrypts only the DEK.

```
passphrase ──Argon2id──▶ KEK ──unwraps──▶ DEK ──decrypts──▶ secrets
```

Changing the passphrase now re-encrypts 32 bytes. Adding a YubiKey later means wrapping the
*same* DEK a second time. Neither operation touches the body.

---

## Layout

```
┌────────────────────────────────────────────────────────────┐
│ HEADER — plaintext, but authenticated                      │
│                                                            │
│   magic          "VIGIL\0"           6 bytes               │
│   format_version u16                 on-disk format        │
│   generation     u64                 bumps on every write  │
│   recipients     [ Recipient, … ]    ALWAYS an array       │
│   body_len       u64                                       │
├────────────────────────────────────────────────────────────┤
│ BODY                                                       │
│                                                            │
│   XChaCha20-Poly1305(                                      │
│       key   = DEK,                                         │
│       nonce = 24 random bytes,                             │
│       aad   = SHA256(HEADER),                              │
│       data  = CBOR{ secrets, recipes, bindings, clients }  │
│   )                                                        │
└────────────────────────────────────────────────────────────┘
```

### Recipient

```
Recipient {
    type          string      "argon2id"   (v1 — the only one)
    wrapped_dek   bytes       XChaCha20-Poly1305(KEK, DEK)
    nonce         bytes       24 bytes
    params        map         type-specific
}
```

For `argon2id`, `params` carries `salt` (16 bytes), `time`, `memory`, `threads`.

Defaults: `time=3`, `memory=256MiB`, `threads=4`. Tuned so unseal takes roughly 300–500ms
on the target machine. Stored per-vault, so raising them later does not break old vaults.

---

## The two things that are easy to get wrong

### `recipients` is an array, always

v1 ships exactly one recipient. The field is still an array, and the unseal path is still a
loop:

```go
for _, r := range header.Recipients {
    if dek, err := r.Unwrap(ctx, input); err == nil {
        return dek, nil
    }
}
return nil, ErrNoRecipientMatched
```

With one entry that loop runs once. With three it is identical code. Writing
`wrapped_dek: <bytes>` as a scalar instead would make adding a YubiKey a format-version bump
plus a migration for every vault in existence.

Every recipient wraps **the same DEK**, so any one of them opens the vault.

```go
type Recipient interface {
    Type() string
    Unwrap(context.Context, UnsealInput) ([]byte, error)  // → DEK
    Wrap(dek []byte) (Record, error)
}
```

Planned implementations beyond v1: `gpg`, `tpm2`, `yubikey`. None require a format change.

### The header is bound as AAD

The header must be plaintext — you have to read it before you can decrypt anything. That
means an attacker who can write the file could edit it. The dangerous edit is not subtle:
rewrite `params` from `time=3, memory=256MiB` to `time=1, memory=8KiB` and the passphrase
becomes brute-forceable offline in hours.

Binding `SHA256(HEADER)` as AAD on the body makes any header modification a decryption
failure. Costs one hash.

---

## Write path

Never a partial write:

```
1. serialise body, encrypt with DEK
2. build header, generation = current + 1
3. write /var/lib/vigil/vault.vgl.tmp
4. fsync(file)
5. rename existing vault.vgl → vault.vgl.bak
6. rename vault.vgl.tmp → vault.vgl
7. fsync(directory)
```

`fsync` on the directory is what actually makes the rename durable — without it a crash can
leave the old inode. Keeping generation N−1 as `.bak` means a corrupted write is recoverable
by hand.

This ordering is also the reason rotating-token providers will be safe when they arrive: new
material reaches disk before it is marked usable, so a crash can never leave the only valid
token in RAM. See ADR-008.

---

## Permissions

```
/var/lib/vigil/vault.vgl       0644 root:root
```

**World-readable on purpose.** It is ciphertext. If Argon2id plus a real passphrase is not
enough to make it public-safe, syncing it to a cloud provider was already unsafe. `0644`
means `rclone` running as your uid backs it up without `sudo`.

For backups, use `vigil export --to <path>` rather than copying the live file — it takes a
consistent snapshot plus a manifest with the generation counter, so sync never captures a
torn write.

---

## Recipient management

These commands exist in v1 despite there being one recipient, because building them proves
the design works:

```bash
vigil recipient list
vigil recipient add --type gpg --key 0xDEADBEEF   # requires unsealed
vigil recipient remove 1                          # refuses to remove the last
```

`recipient add` rewrites **only the header**. The body is untouched. Same reason passphrase
rotation is instant: rewrap the DEK, never re-encrypt the secrets.

---

## Recovery

v1 has a single recipient. **Forgetting the passphrase means permanent, unrecoverable loss
of every secret.** There is no reset. That is what encryption is.

The array-shaped recipient list is what makes adding a recovery path later a small change
rather than a migration. When you want one: a GPG key on a YubiKey, or a passphrase-protected
keyfile on offline media, wrapped alongside the existing Argon2id recipient.

---

## Crypto choices

| | | |
|---|---|---|
| KDF | Argon2id | memory-hard; GPU/ASIC resistant |
| Body AEAD | XChaCha20-Poly1305 | 24-byte nonce — random nonces are safe without a counter |
| DEK wrap | XChaCha20-Poly1305 | same primitive, one implementation to audit |
| Header binding | SHA-256 as AAD | authenticates plaintext metadata |
| Body serialisation | CBOR | deterministic, compact, no parser ambiguity |

Notably **not** GPG, despite the original sketch. Shelling out to `gpg` on every read and
write is slow, drags in an enormous dependency, and makes the format hostage to gpg-agent's
behaviour. The portability goal — "encrypted so it can be stored anywhere" — is satisfied by
any AEAD. A `gpg` *recipient* can still be added later for interoperability with an existing
keyring.

---

## Fuzzing

`FuzzVaultHeader` runs in CI. The header parser reads untrusted, potentially attacker-written
input inside a root process; it is the highest-value fuzz target in the codebase.
