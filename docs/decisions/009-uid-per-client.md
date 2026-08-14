# ADR-009 — Client identity is a uid, one per client

**Status:** accepted

## Decision

Client identity comes from `SO_PEERCRED` on the invoke socket. Each client gets its own
system account (`vigil-cl-ci`, `vigil-cl-backup`), nologin, no home, in group `vigil`,
launched via `User=` in its systemd unit. There are **no bearer tokens** on the invoke plane.

Resolution sits behind an interface so mTLS or token identities can be added later without
touching call sites.

## Why

`SO_PEERCRED` gives an identity that is asserted by the kernel: unforgeable, with no
credential to steal, leak, rotate, or expire. Revocation is `gpasswd -d <user> vigil`.

**A single shared uid does not work.** If every client runs as uid 1000, then your terminal,
a systemd timer, an agent, and a malicious `npm postinstall` are all the same caller. Bindings
could only ever say "uid 1000 may invoke everything bound to uid 1000," and the audit log's
`who` column is always `susamn` — technically true, operationally useless.

The obvious patch — a per-client token file at `~/.config/vigil/clients/ci.token` — is
theatre: every uid-1000 process can read it. You would be protecting uid 1000 from uid 1000.

Distinct uids are the **only** mechanism that actually separates clients on one machine. The
root daemon ([ADR-001](001-root-daemon.md)) is what makes this available at all; a user daemon
could not do it.

Chosen primarily for **audit**: the webapp presents activity per client, which requires
clients to be distinguishable.

## The limit, stated so nobody over-expects it

This only works for clients that something launches under a different user — systemd units,
timers, `sudo -u` wrappers. Anything interactive, and any agent that needs to read your home
directory, runs as uid 1000 and audits as `owner`. Services get real identities; you-adjacent
things collapse into one bucket.

That is not a flaw in the design. It is a fact about Unix: a process that must read your files
must run as you, and therefore is you.

## What breaks if you undo it

Collapsing to one uid makes every binding meaningless and every audit record identical.
Replacing `SO_PEERCRED` with a token file reintroduces a stealable credential in exchange for
nothing.
