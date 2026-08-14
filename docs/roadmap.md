# vigil — Roadmap

Deferred work. Each entry records **where it plugs in** and **the gotchas already mapped**,
so picking one up does not mean rediscovering the problems.

Nothing here requires a format change. The extension points — the `recipients` array, the
`Provider` interface, `kind:`, `apiVersion:` — exist in v1 for exactly this reason.

---

## 1. `HttpRecipe`

**Plugs in:** a new `kind:` alongside `ExecRecipe`. New executor implementation in
`internal/recipe/`. No schema break.

Most of what vigil will realistically be asked to do is "call an HTTPS endpoint with a key
and return the JSON." That does not need a subprocess. If vigild makes the request itself:

- the key never touches argv, environ, or another process
- no spawner, no uid, no namespace, no cgroup, no `curl`
- **the host allowlist becomes actually enforced**, for free, because vigil is the one
  opening the socket

That last point is the real prize: it converts `networkIntent` from an advisory annotation
into a real fence for this class of recipe, without a proxy or eBPF.

The motivating example — fetching weather from weatherapi.com — is precisely this shape.
This is the highest-value item on the list.

**Gotchas:**
- Needs its own timeout, redirect policy (default: do not follow), and response size cap.
- TLS verification must not be configurable off. If a recipe needs a custom CA, that is a
  named CA bundle in config, not a `skipVerify` flag.
- Response redaction still applies — an API can echo your key back in an error body.

---

## 2. Streaming output sink

**Plugs in:** `internal/api` sink dispatch, alongside `buffer` and `file`.

Deferred because the two v1 sinks have none of the following problems and streaming has all
of them.

**Redaction across chunk boundaries — the one that will bite.** Output is scrubbed of secret
values. If a secret straddles two chunks — half at the end of chunk N, half at the start of
N+1 — naive per-chunk scanning misses it entirely and leaks the key in plain sight. The fix
is to hold back a sliding window of `len(longest_secret) - 1` bytes before emitting, and
flush the remainder only at EOF. Obvious once stated; invisible until it burns you. **This
needs a security regression test with a secret deliberately split across the boundary.**

**Backpressure.** The client reads slowly; the recipe keeps producing. Buffer without bound
(memory blowup), block the recipe (which may then hit its own timeout), or drop data. Must
be an explicit decision, not whatever the io code happens to do.

**Exit code arrives after the body.** HTTP 200 and headers are already sent by then. Options
are trailers (standards-correct, poorly supported) or a sentinel final frame. SSE with a
terminal event is the practical answer.

**Client disconnects mid-stream.** Kill the recipe or let it finish? If it has side effects,
killing halfway may be worse than completing.

**Streams cannot be retried.** A buffered result can be re-fetched by `exec_id`; a consumed
stream is gone.

---

## 3. Auto-renewing secret providers

**Plugs in:** new `Provider` implementations. The interface, `Material`, `State`, and
`Resolve(ctx, ref)` all exist in v1.

v1 ships `static` and `static_with_expiry` only. The shapes deferred:

| Type | Example | Difficulty |
|---|---|---|
| `oauth2_client_credentials` | most B2B APIs | easy — POST, cache, refresh at 75% of TTL |
| `oauth2_refresh_token` (rotating) | Google, Okta | **see below** |
| `exec_provider` | `aws sts`, `gcloud auth print-access-token` | easy, but see bootstrapping |
| `derived` | GitHub App JWT → installation token | two-stage, custom |

**The rotating-token trap.** Google and Okta invalidate the old refresh token when you use
it. You hold R1, you refresh, you receive A2 and R2, and R1 is now dead. If vigil crashes
after the server killed R1 but before R2 reaches disk, you are permanently locked out and
must re-authorize by hand in a browser.

v1 already prevents this: the write path is **compute → fsync → mark usable**, applied
universally. Worst case after a crash is a saved token that was never used, which is
harmless. Do not add a "fast path" that skips the fsync.

**Exec-provider bootstrapping.** `aws sts` needs AWS credentials to run. Those come from
vigil. The resolution is that an exec-provider **is a recipe** whose stdout is parsed into a
token — same YAML, same spawner, same `vigil-exec` uid, same cgroup and timeout. The only
differences are that it is admin-only, never client-invocable, and its output lands in the
vault rather than a sink. It can therefore declare `secrets:` like any other recipe. Reusing
the executor removes an entire subsystem.

**What arrives with this feature:** a scheduler with jitter, refresh at ~75% of TTL,
single-flight per secret so concurrent invocations do not stampede the provider, exponential
backoff on failure, and a `stale` state. Plus the failure policy: retry with backoff, mark
`stale`, fire a desktop notification immediately, and fail the next invoke with a clear
error. **Never serve a token known to be dead.**

---

## 4. Additional vault recipients

**Plugs in:** new `Recipient` implementations. The array and the unseal loop exist in v1.

`gpg` (interop with an existing keyring), `tpm2` (auto-unseal bound to machine state — the
one way to get unattended boot without a passphraseless key), `yubikey`.

The primary motivation is **recovery**: a second recipient means forgetting the passphrase
is survivable. v1 deliberately has no recovery path.

`vigil recipient add` already rewrites only the header, so this costs one implementation and
no migration.

---

## 5. Enforced per-host network policy

**Plugs in:** a `network: filtered` value. No schema change — `networkIntent` already carries
the host list.

Hostnames are not a kernel concept, which is the whole difficulty. Options, all imperfect:

- **netns + veth + nftables on resolved IPs.** Breaks constantly — CDN IPs rotate, rules go
  stale mid-run, and co-tenants on the same IP are transitively allowed.
- **netns + an SNI-inspecting proxy run by vigild.** Actually works; this is what real
  egress-control products do. Cost is running a proxy, and anything doing certificate
  pinning breaks.
- **eBPF cgroup socket hooks.** Elegant, filters `connect()` per-cgroup, but IP-based again
  and pulls a full eBPF toolchain into the build.

A week minimum plus ongoing breakage maintenance. Note that **`HttpRecipe` (item 1) gets
this for free** for the class of recipe that needs it most — which is a strong argument for
doing item 1 first and possibly never doing this one.

Until then, `networkIntent` must be labelled `ADVISORY — NOT ENFORCED` everywhere it is
shown.

---

## 6. Mount-namespace filesystem sandbox

**Plugs in:** `vigil-spawn`, alongside the existing `Cloneflags`.

v1 gets most of the benefit for free: recipes produce stdout only and never write files, so
they need no write access anywhere. The remaining gap is **read** access — a recipe running
as `vigil-exec` can still read world-readable files across the system.

`CLONE_NEWNS` with a minimal mount tree (a read-only `/usr`, an empty `/tmp`, nothing else)
closes it. Roughly two days. Worth doing before any recipe uses `runAs: susamn`, because
that combination is where read access actually matters.

---

## 7. Privileged tests in CI

**The most significant gap in the project.** Namespaces, uid drop, and cgroups are
build-tagged `integration` and run only locally, so **the sandbox is not covered by CI**.

Options: a privileged container job, or a VM runner. Either is a workflow edit rather than a
restructure. Until it is done, any change to `vigil-spawn` or the sandbox requires
`make test-integration` locally, and the PR should say so.

---

## 8. Smaller items

- **`vigil recipe migrate`** — needed when `vigil/v2` exists. The one-implementation-per-
  `apiVersion` rule is what keeps this tractable.
- **Reseal on suspend** — a `systemd-sleep` hook wiping the DEK before S3. ~20 lines, closes
  the "stolen while unlocked" hole. Nearly free; only deferred because seal/unseal must be
  solid first.
- **Idle auto-reseal** after N hours.
- **`vigil doctor`** — preflight: users exist, cgroup root writable, socket modes correct,
  `vigil-spawn` present and not group-writable.
- **PKGBUILD** for Arch packaging.
- **Client-readable audit** — a client reading its own records on the invoke socket. Admin-
  only in v1.
- **Recipe composition** — one recipe invoking another. A significant complexity jump in the
  executor; deliberately out of scope until something concrete needs it.
