# ADR-007 — Recipes never write files; vigild owns all output

**Status:** accepted · **Invariant**

## Decision

A recipe writes to stdout and stderr. It never writes files. For the `file` sink, vigild
captures the output and writes the file itself, as the invoking uid.

## Why

The obvious design has the recipe write to the path the client asked for. That looked
necessary once recipes ran as `vigil-exec`, which cannot write to `/home/susamn/out.json`.

Having vigild own it is better on every axis:

- **Path traversal is impossible** — vigild resolves and validates the path; the recipe never
  sees it.
- **Redaction happens before disk.** Every secret value in scope is scrubbed from output
  before anything is written. If the recipe wrote the file, a credential echoed in an API
  error response would land on disk unredacted.
- **Size caps and atomicity** are enforced in one place.
- **Permissions and ownership** are chosen by vigild, not inherited from the sandbox.
- **The recipe needs no filesystem write access at all** — which is most of a filesystem
  sandbox, for free, without a mount namespace.

That last point is why this decision made the mount-namespace work deferrable rather than
urgent.

Redaction is automatic and cannot be disabled. Declared, opt-in redaction would be forgotten
exactly once, and once is enough.

## What breaks if you undo it

Letting recipes write files reintroduces path traversal, puts unredacted output on disk, and
forces the filesystem sandbox from "nice to have" to "required" — because a recipe with write
access can write anywhere its uid allows.
