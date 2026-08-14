# ADR-004 — Secrets never appear in `argv`

**Status:** accepted · **Invariant**

## Decision

Secrets are injected via environment variables, stdin templates, or `0600` tmpfs files.
Never as command-line arguments. The recipe validator rejects `${secret:...}` anywhere inside
`spec.exec.args`, and `command` may not be templated at all.

## Why

`/proc/<pid>/cmdline` is **world-readable** on Linux. Any user on the machine can `ps aux`
during the milliseconds a recipe runs and read the credential. `/proc/<pid>/environ`, by
contrast, is mode `0400` and restricted to the owning uid — and recipes run as `vigil-exec`,
so only root and that account can read it.

This rule was found by working a real example rather than by theory. weatherapi.com takes its
API key as a **query parameter**, so the natural recipe is:

```
curl 'https://api.weatherapi.com/v1/current.json?key=SECRET&q=New York'
```

That URL is an argv element. The key would have leaked to every user on the box on every
invocation. An earlier draft of the design explicitly permitted `${secret:...}` in args for
exactly this case — that draft was wrong.

The workaround is unremarkable: `curl --config -` reads its entire configuration, URL
included, from stdin.

## Note on the ranking

An earlier formulation was "secrets may be interpolated into args; params may not." That had
the trust reasoning right — vault material is trusted, client params are not — but drew the
wrong conclusion. The argv concern is about *disclosure to other processes*, which is
orthogonal to trust. Both rules are needed, for different reasons.
See [ADR-013](013-mandatory-param-patterns.md).

## What breaks if you undo it

Every recipe using a query-parameter API — a large fraction of real APIs — silently
broadcasts its credential to every local user, on every invocation, with no error and no
audit trace. The security regression test `TestNoSecretInArgv` exists to prevent this from
being reintroduced.
