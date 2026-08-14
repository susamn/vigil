# ADR-010 — Go, with a redacting `Secret` type

**Status:** accepted · **Invariant** (the `Secret` type)

## Decision

Go 1.26. Secrets are `[]byte` inside a `Secret` type that renders as `[REDACTED]` through
every printing and serialisation path.

## Why

Rust was the stronger technical choice for a daemon whose entire job is holding secrets in
RAM: `zeroize`, `secrecy`, no GC silently copying plaintext into unreachable heap fragments.
Go was chosen anyway for delivery speed and a materially better systemd/daemon ecosystem.

The cost is real and is accepted knowingly: **Go's GC and immutable strings make reliable
zeroization impossible.** A `string` cannot be zeroed, and the GC may copy a `[]byte` during a
slice growth before you get to it. Mitigations reduce this; they do not eliminate it.

## Consequences, non-negotiable

**Never let a secret be a `string`.** `[]byte` end to end, allocated at fixed capacity up
front so `append` never reallocates and leaves a copy behind.

**Make accidental logging structurally impossible:**

```go
type Secret struct{ b []byte }

func (Secret) String() string               { return "[REDACTED]" }
func (Secret) MarshalJSON() ([]byte, error) { return []byte(`"[REDACTED]"`), nil }
func (Secret) LogValue() slog.Value         { return slog.StringValue("[REDACTED]") }
func (s *Secret) Expose() []byte            { return s.b }  // one greppable call site
```

`log.Printf("%v", tok)` prints `[REDACTED]`. `Expose()` is a single auditable name. This type
carries more real-world value than every other mitigation combined, because the realistic
leak is a debug log line, not a memory forensics attack.

**Memory hardening:** `unix.Mlockall(MCL_CURRENT|MCL_FUTURE)` so nothing pages to swap;
`RLIMIT_CORE=0` and `prctl(PR_SET_DUMPABLE, 0)` so a crash never writes the vault to disk.
`MemoryDenyWriteExecute=yes` and `ProtectKernelTunables=yes` in the unit file.

**A Go-specific architectural constraint:** the multithreaded runtime makes `fork()` without
immediate `exec()` unusable, which is why `vigil-spawn` must be a separate binary rather than
a pre-forked child. See [ADR-002](002-privilege-separation.md).

## What breaks if you undo it

Adding a `String()` that returns the real value, or storing a secret in a `string` field for
convenience, puts credentials into log files where they will sit unnoticed indefinitely.
`TestSecretNeverPrints` exists to catch this.
