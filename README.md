# vigil

A credential broker for a single machine.

Secrets are encrypted at rest and never leave the daemon. Clients do not fetch
credentials — they ask vigil to run a pre-approved **recipe**, and vigil executes it in a
sandboxed subprocess with the credential injected, returning only the output.

```
client ──"run weather-nyc for New York"──▶ vigild ──▶ curl (sandboxed, key injected)
                                                        │
       ◀──────────── {"temp_c": 21.1, …} ───────────────┘
```

The client never sees the API key. That is the entire point.

## Status

Pre-alpha. Design is complete and documented; implementation is starting.

## Documentation

| | |
|---|---|
| [`docs/architecture.md`](docs/architecture.md) | System design, trust model, build order |
| [`docs/vault-format.md`](docs/vault-format.md) | On-disk encrypted format |
| [`docs/api.md`](docs/api.md) | Socket and HTTP API surface |
| [`docs/recipes.md`](docs/recipes.md) | Recipe authoring guide |
| [`docs/roadmap.md`](docs/roadmap.md) | Deferred work, with the gotchas already mapped |
| [`docs/decisions/`](docs/decisions/) | ADRs — why things are the way they are |
| [`CLAUDE.md`](CLAUDE.md) | Working rules and invariants |

## Requirements

Linux with systemd and cgroups v2 · Go 1.26+ · Node 24+ (webapp only) · root (the daemon
runs as root by design — see [ADR-001](docs/decisions/001-root-daemon.md))

## Quick start

```bash
make build
make check     # run before every PR
```

## License

TBD.
