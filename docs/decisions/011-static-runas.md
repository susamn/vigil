# ADR-011 — `runAs` is a static username, never `invoker`

**Status:** accepted

## Decision

`spec.runAs` names a fixed user — `vigil-exec` by default, or an explicit account. There is
no `invoker` value meaning "whoever called me."

## Why

An earlier draft had `runAs: invoker`, which was coherent while all clients shared uid 1000.
Once each client got its own uid ([ADR-009](009-uid-per-client.md)) it became a **recipe whose
privileges vary by caller**: the same approved recipe runs as `vigil-cl-ci` for one client and
as `susamn` for another.

That is a confused deputy and it is unreviewable. You approve a recipe once, but its effective
power is a function of who invokes it — so the risk summary cannot state what the recipe can
actually do.

With a static declaration the summary is honest:

```
⚠ repo-indexer  runAs susamn — executes with YOUR file access.
                Any client bound to this gains it.
```

It is still an escalation for `vigil-cl-ci` to be bound to that recipe. The difference is that
it is now visible at **both** review time and binding time, rather than being an invisible
property of the call site.

## Default

`vigil-exec` — a nologin account owning nothing. It cannot read your files, and you cannot
read its secrets, because `/proc/<pid>/environ` is restricted to the owning uid.

An explicit user is for recipes that genuinely need that user's home directory: wrapping
`git`, `aws`, or `kubectl` with local config. Confirmed as a real need, so the opt-in exists —
but it is the exception and is flagged accordingly.

## What breaks if you undo it

Reintroducing `invoker` makes the risk summary unable to tell the truth, because the truth
depends on a caller that is unknown at review time.
