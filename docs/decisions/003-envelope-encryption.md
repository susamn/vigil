# ADR-003 — Envelope encryption, and `recipients` is an array

**Status:** accepted · **Invariant**

## Decision

A random 32-byte DEK encrypts the vault body. The passphrase-derived KEK encrypts only the
DEK. The header carries `recipients` as an **array**, with exactly one Argon2id entry in v1,
and the unseal path is a loop. The header is bound as AAD on the body.

## Why

**Two layers.** Deriving a key from the passphrase and encrypting secrets directly means
changing the passphrase re-encrypts every secret, and a second unlock method needs a second
full copy of everything. With an envelope, passphrase rotation re-encrypts 32 bytes and a
second unlock method wraps the same DEK again. Neither touches the body.

**Array, not scalar.** v1 has one recipient and no recovery path — that was a deliberate
choice ("I will remember the passphrase"). But writing `wrapped_dek: <bytes>` as a scalar
makes adding a YubiKey or TPM recipient later a format-version bump plus a migration for
every existing vault. Writing it as a one-element array makes the same change an afternoon.
The cost today is a loop that runs once.

**AAD binding.** The header must be plaintext — you read it before you can decrypt anything.
An attacker who can write the file could rewrite Argon2 params from `time=3, memory=256MiB`
to `time=1, memory=8KiB`, making the passphrase brute-forceable offline in hours. Binding
`SHA256(HEADER)` as AAD turns any header edit into a decryption failure. Costs one hash.

**Not GPG**, despite the original sketch. Shelling out to `gpg` per read and write is slow,
drags in a large dependency, and makes the format hostage to gpg-agent behaviour. The
portability goal — "encrypted so it can live anywhere" — is met by any AEAD. A `gpg`
*recipient* can still be added later for keyring interop.

## What breaks if you undo it

Collapsing `recipients` to a scalar costs nothing today and makes every future recovery
option a migration. Dropping the AAD binding silently enables an offline KDF-downgrade attack
that leaves no trace.
