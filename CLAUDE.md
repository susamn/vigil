# CLAUDE.md — vigil

Read this first, every session. It is the working contract for this repository.
Design detail lives in `docs/`; the rationale behind non-obvious decisions lives in
`docs/decisions/`. **Read the relevant ADR before changing anything it covers.**

---

## What vigil is

A **credential broker**. Secrets live encrypted at rest. Clients never receive them.
A client asks vigil to run a pre-approved *recipe*; vigil injects the credential into
a sandboxed subprocess and returns only that subprocess's output.

The distinction that defines the whole project:

> `pass` hands you the secret. **vigil never does.**

If a change would let a client obtain a secret's plaintext, that change is wrong,
regardless of how convenient it is.

## What vigil is not

- Not a secret *manager* you read from. There is no "get me the token" endpoint for clients.
- Not a token refresher — **in v1**. Only static secrets. See `docs/roadmap.md`.
- Not multi-machine. One daemon, one host.
- Not a sandbox that resists a determined attacker. It raises cost; it is not a jail.

---

## Invariants — never violate these

These exist because each one was derived from a concrete failure. Each has an ADR
explaining what breaks if you undo it. **A change that touches any of these must
cite the ADR in its PR description.**

1. **Secrets never appear in `argv`.** `/proc/<pid>/cmdline` is world-readable.
   Secrets go to env, stdin, or a `0600` tmpfs file — never a command-line argument.
   The recipe validator rejects `${secret:...}` inside `args`. → ADR-004
2. **`vigil-spawn` never links crypto or vault code.** It is a separate binary whose
   address space has never held a secret. Do not "simplify" it into vigild. → ADR-002
3. **The vault header's `recipients` field is an array**, even with one entry. Making it
   a scalar is a file-format break. → ADR-003
4. **Every string param requires a `pattern`.** In template contexts it is the only
   defense against injection — there is no shell to protect you. → ADR-013
5. **Recipes default to `network: none`.** A recipe that forgets to declare network gets
   zero egress and fails loudly. Never default to permissive. → ADR-006
6. **Recipes never write output files.** The recipe writes stdout; vigild captures,
   redacts, size-caps, and writes the file itself. → ADR-007
7. **New secret material is fsynced before it is marked usable.** Costs ~1ms, and it is
   what makes rotating-token providers safe to add later. → ADR-008
8. **`Secret` is `[]byte`, never `string`,** and implements `String()`, `MarshalJSON()`,
   and `LogValue()` returning `[REDACTED]`. Go strings are immutable and cannot be zeroed.
   → ADR-010
9. **`networkIntent` is advisory and must be labelled as such** everywhere it is displayed.
   Never render it as if it were enforced. → ADR-006

---

## Working rules

**Small PRs.** One reviewable change each. If a PR needs more than a paragraph to explain,
split it. The intended sequence is in `docs/architecture.md` § Build Order — follow it
unless there's a reason not to.

**Tests always run before a PR.** `make check` must be green. It runs exactly what CI runs,
so a green local check means a green CI.

**Every new feature ships with tests.** Not "add tests later." Specifically:
- unit tests for logic
- a **security regression test** for anything touching an invariant above
- a validator rejection case for every new rule
- Playwright coverage for new UI

**Docs change in the same PR as the behaviour.** `docs/` describing something the code
no longer does is worse than no docs.

**New dependency requires justification in the PR description.** A root daemon should be
close to dependency-free. The approved set is `golang.org/x/crypto`, `golang.org/x/sys`,
a YAML parser, and a JSON Schema validator. Adding to that list is a decision, not a detail.

**Add an ADR when you make a non-obvious call.** Five lines: what, why, and what breaks if
someone undoes it. The rationale is the part that stops it being "simplified" away later.

---

## Commands

```
make help              list all targets
make build             all three binaries into ./bin
make dev               run vigild in dev mode (unprivileged, build-tagged)
make test              unit tests
make test-integration  privileged tests — needs root, not run in CI
make test-e2e          Playwright
make lint              vet + staticcheck + gofmt check
make fuzz              short fuzz run over the parsers
make check             everything CI runs — run before every PR
```

## Layout

```
cmd/vigild/        root daemon
cmd/vigil/         CLI
cmd/vigil-spawn/   privsep helper — separate binary, no crypto imports
internal/secret/   Secret type, redaction, memory hardening
internal/vault/    on-disk format, recipients, seal/unseal
internal/recipe/   parse, validate, versioned executors
internal/exec/     job dispatch to vigil-spawn
internal/audit/    append-only JSONL
internal/api/      handlers — transport-agnostic, shared by all three transports
web/               Vue 3 + Vite + TS + Tailwind, go:embed'd into vigild
schema/            JSON Schema per recipe apiVersion
docs/decisions/    ADRs
```

## Stack

Go 1.26 · module `github.com/susamn/vigil` · Vue 3 (Composition API) + Vite + TypeScript
+ Tailwind · Playwright for UI and e2e · systemd · cgroups v2 · Arch Linux target.

## Known gaps

- Privileged tests (namespaces, uid drop, cgroups) do not run in CI. They are build-tagged
  `integration` and run locally. **The sandbox is therefore not covered by CI** — this is
  the most important gap in the project.
- `networkIntent` is not enforced. See ADR-006 and `docs/roadmap.md`.
- Secret zeroization in Go is best-effort. See ADR-010.
