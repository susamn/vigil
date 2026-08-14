# ADR-002 — `vigil-spawn` is a separate binary

**Status:** accepted · **Invariant**

## Decision

Recipe execution goes through `vigil-spawn`, a separately compiled binary launched by vigild
at startup **before unseal**, communicating over a `SOCK_SEQPACKET` socketpair on fd 3. It
links no crypto and no vault code. vigild never fork/execs a recipe itself.

## Why

**Security.** If vigild forked directly, the child would briefly hold a complete copy of the
unwrapped vault in its address space. `execve` wipes it, but the window is real and the
failure path — `execve` fails, the child lingers — is worse. A spawner launched before unseal
has never held a secret and therefore has nothing to leak. This is the OpenSSH and Postfix
pattern.

**Go forces it regardless.** The Go runtime is multithreaded from process start. `fork()`
without an immediate `exec()` yields a child where only the forking thread survives — no
scheduler, no GC, no other goroutines. The child is a corpse that sometimes appears to work.
The classic pre-fork privsep pattern is simply unavailable in Go.

The result is better than a fork: a distinct binary auditable in one sitting, where "has this
ever touched a secret?" is answerable by reading its imports.

## Notes

`os/exec` cannot run code between fork and exec. Anything needed in the child before
`execve` — joining a cgroup, rlimits, unsharing beyond `Cloneflags` — uses the standard
re-exec stub: `vigil-spawn` execs itself in stub mode, the stub sets up, the stub execs the
real command. This is what `runc` does. Costs ~1ms.

Each job carries its own secrets over the socketpair per invocation. The spawner never
accumulates them.

## What breaks if you undo it

Folding the spawner into vigild "to simplify" reintroduces the vault-in-forked-child window
and, in Go specifically, produces a subtly broken child process. It will appear to work in
testing. Do not do it.
