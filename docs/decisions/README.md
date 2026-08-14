# Architecture Decision Records

Each file records one non-obvious decision: what was chosen, why, and **what breaks if
someone undoes it**.

That last section is the point. Most of these decisions look arbitrary or over-cautious in
isolation, which is exactly why a future reader — human or model — will be tempted to
simplify one away. The rationale is the defense.

## Rules

- One decision per file, `NNN-kebab-title.md`.
- Add one whenever a call is made that a reasonable person would question later.
- Five to thirty lines. If it needs more, it belongs in `docs/` and the ADR links to it.
- Never delete an ADR. Supersede it: mark it `Superseded by ADR-NNN` and write the new one.
- **A PR that changes behaviour covered by an ADR must cite that ADR in its description.**

## Index

| # | Decision | Invariant |
|---|---|---|
| [001](001-root-daemon.md) | vigild runs as root | |
| [002](002-privilege-separation.md) | `vigil-spawn` is a separate binary | ✅ |
| [003](003-envelope-encryption.md) | Envelope encryption, `recipients` is an array | ✅ |
| [004](004-no-secrets-in-argv.md) | Secrets never in `argv` | ✅ |
| [005](005-recipes-not-arbitrary-code.md) | Clients invoke recipes, not scripts | |
| [006](006-network-none-default.md) | `network: none` default, `networkIntent` advisory | ✅ |
| [007](007-vigild-owns-output.md) | Recipes never write files | ✅ |
| [008](008-static-secrets-v1.md) | Static secrets only in v1, provider shape kept | ✅ |
| [009](009-uid-per-client.md) | Client identity is a uid | |
| [010](010-go-over-rust.md) | Go, with a redacting `Secret` type | ✅ |
| [011](011-static-runas.md) | `runAs` is static, never `invoker` | |
| [012](012-recipes-in-vault.md) | Recipes stored in the vault with an approval hash | |
| [013](013-mandatory-param-patterns.md) | Every string param requires a `pattern` | ✅ |

✅ = enforced invariant, also listed in [`../../CLAUDE.md`](../../CLAUDE.md).
