# vigil — Recipe Authoring Guide

This document is the human-readable half of the recipe specification. The machine-readable
half is [`../schema/recipe-v1.json`](../schema/recipe-v1.json). Both are served at runtime
from `/v1/spec/recipe` and `/v1/spec/recipe/schema`.

**This guide is written to be read by an agent.** The intended flow is: read the spec, draft
YAML, `POST /v1/recipes/validate` until it is accepted, then hand it to a human for review.

---

## What a recipe is

A recipe is a **pre-approved action** that uses a credential. Clients never receive
credentials — they name a recipe and supply parameters, and vigil runs the recipe in a
sandbox with the credential injected.

You are describing a program to run, which secrets it needs, where those secrets go, and
what the client is allowed to get back.

## What a recipe is not

- **Not a script.** There is no shell. `command` and `args` go straight to `execve`.
- **Not an access grant.** A recipe never says who may invoke it. That is a *binding*, created
  separately by an admin. A recipe containing `allowedClients` or similar is **rejected** —
  otherwise an agent authoring a recipe would be writing its own authorization.
- **Not trusted.** A human reviews and approves every recipe. Write for that reviewer.

---

## Complete example

```yaml
apiVersion: vigil/v1
kind: ExecRecipe
metadata:
  name: weather-nyc
  description: Current weather for a city via weatherapi.com

spec:
  runAs: vigil-exec

  params:
    - name: city
      type: string
      default: "New York"
      pattern: '^[A-Za-z ,.\-]{1,64}$'

  secrets:
    - ref: weatherapi/personal
      field: api_key
      as: WEATHER_KEY
      inject: stdin

  exec:
    command: /usr/bin/curl
    args: [--silent, --show-error, --fail, --config, "-"]
    stdin: |
      url = "https://api.weatherapi.com/v1/current.json?key=${secret:WEATHER_KEY}&q=${param:city}"
    timeout: 15s

  sandbox:
    network: host
    networkIntent:
      - api.weatherapi.com:443
    limits:
      memory: 64Mi
      pids: 16

  output:
    sinks: [buffer, file]
    max_bytes: 256Ki
    stderr: separate
```

---

## The rules that get recipes rejected

### 1. Secrets may never appear in `args`

`/proc/<pid>/cmdline` is **world-readable**. Any user on the machine can run `ps` during the
milliseconds your recipe executes and read the credential. `/proc/<pid>/environ`, by
contrast, is restricted to the owning uid.

So `${secret:...}` inside `args` is a hard validation error.

```yaml
# REJECTED
args: [-H, "Authorization: Bearer ${secret:TOKEN}"]

# REJECTED — this is the trap weatherapi.com sets, since it takes the key as a query param
args: ["https://api.weatherapi.com/v1/current.json?key=${secret:WEATHER_KEY}"]
```

Use `inject: env`, `inject: stdin`, or `inject: file` instead. For `curl`, `--config -` reads
its entire configuration from stdin:

```yaml
# ACCEPTED
args: [--silent, --show-error, --fail, --config, "-"]
stdin: |
  url = "https://api.weatherapi.com/v1/current.json?key=${secret:WEATHER_KEY}"
  header = "X-Extra: value"
```

### 2. Every string param needs a `pattern`

Params come from the client and are untrusted.

There is no shell, so argv is safe from word splitting and command substitution by
construction. **But that only protects argv.** A param interpolated into a URL inside a
`stdin` template is not protected by the absence of a shell:

```yaml
params:
  - name: city
    type: string          # no pattern → REJECTED
stdin: |
  url = "https://api.example.com/v1/x?key=${secret:K}&q=${param:city}"
```

A `city` value of `NYC&key=attacker_key` injects a query parameter and overrides the real
one. In template contexts the pattern is the **only** defense, which is why it is mandatory.

Write the narrowest pattern that admits the real inputs:

```yaml
pattern: '^[A-Za-z ,.\-]{1,64}$'     # city name
pattern: '^ch_[A-Za-z0-9]{16,32}$'   # a Stripe charge id
pattern: '^[a-z0-9-]{1,40}$'         # a slug
```

`integer` params use `min`/`max`; `enum` params list their values. Neither needs a pattern.

### 3. Unknown fields are errors

A mistyped `sandox:` block that silently became "no sandbox" would be a disaster. There is no
lenient mode. Extend via a new `apiVersion`, never by tolerating unknown keys.

### 4. `command` must be an absolute path

No `PATH` lookup. `curl` is rejected; `/usr/bin/curl` is accepted. `PATH` resolution depends
on environment you do not control and is a straightforward hijack.

`command` may not contain `${secret:...}` or `${param:...}`.

### 5. No shell

`/bin/sh` and `/bin/bash` as `command` are rejected. If you find yourself wanting a shell,
you want two recipes, or you want a script file installed on the system that the recipe
invokes directly.

---

## Field reference

### Top level

| Field | Required | Notes |
|---|---|---|
| `apiVersion` | ✅ | `vigil/v1` |
| `kind` | ✅ | `ExecRecipe`. `HttpRecipe` is roadmap. |
| `metadata.name` | ✅ | `^[a-z0-9][a-z0-9-]{0,62}$`, unique |
| `metadata.description` | ✅ | One line. Shown in the review summary — make it accurate. |
| `spec` | ✅ | |

### `spec.runAs`

`vigil-exec` (default) or an explicit username.

`vigil-exec` owns nothing and cannot read your files. Use an explicit user **only** when the
recipe genuinely needs that user's home directory — wrapping `git`, `aws`, or `kubectl` with
local config. It is flagged prominently at review, because any client bound to the recipe
gains that user's file access.

There is no `invoker` value. A recipe whose privileges vary by caller cannot be meaningfully
reviewed.

### `spec.params[]`

| Field | Notes |
|---|---|
| `name` | `^[a-z][a-z0-9_]{0,31}$` |
| `type` | `string` \| `integer` \| `boolean` \| `enum` |
| `required` | default `false` |
| `default` | must itself satisfy the constraints |
| `pattern` | **required for `string`** |
| `min` / `max` | `integer` only |
| `values` | `enum` only |

### `spec.secrets[]`

| Field | Notes |
|---|---|
| `ref` | vault path, e.g. `weatherapi/personal` |
| `field` | which field of the secret, e.g. `api_key` |
| `as` | the name used in `${secret:NAME}` |
| `inject` | `env` \| `stdin` \| `file` |

- `env` — set as an environment variable. Readable only by the recipe's uid.
- `stdin` — substituted into the `stdin` template. Never touches the filesystem or the
  process table.
- `file` — written to a `0600` file on tmpfs; the path is available as `${secretfile:NAME}`.
  Unlinked when the recipe exits.

An expired secret fails the invoke. vigil does not serve credentials it knows are dead.

### `spec.exec`

| Field | Notes |
|---|---|
| `command` | absolute path, no templating |
| `args` | list of strings. `${param:...}` allowed; `${secret:...}` **rejected**. |
| `env` | static non-secret environment |
| `stdin` | template string. Both `${secret:...}` and `${param:...}` allowed. |
| `cwd` | optional; defaults to an empty tmpfs |
| `timeout` | duration, e.g. `15s`. Required. Max `300s`. |

On timeout: SIGTERM, grace period, then SIGKILL to the whole process group.

### `spec.sandbox`

| Field | Enforced | Notes |
|---|---|---|
| `network` | ✅ kernel | `none` (default) \| `host` |
| `networkIntent` | ❌ **advisory** | documentation for the reviewer only |
| `limits.memory` | ✅ cgroups v2 | default `128Mi` |
| `limits.pids` | ✅ cgroups v2 | default `32` |

`network: none` puts the recipe in a namespace containing only loopback — provably zero
egress. It is the **default**, so a recipe that forgets to declare network fails loudly
rather than silently receiving full internet access.

`network: host` is all-or-nothing. `networkIntent` does **not** restrict it; it is rendered
at review as `ADVISORY — NOT ENFORCED`. Enforced per-host policy is on the roadmap.

### `spec.output`

| Field | Notes |
|---|---|
| `sinks` | subset of `[buffer, file]`. Streaming is roadmap. |
| `max_bytes` | default `1Mi`, hard cap `64Mi`. Output beyond this is truncated. |
| `stderr` | `separate` (default) \| `merge` |

Recipes **never write files**. Write to stdout; vigild captures, redacts, size-caps, and — for
the `file` sink — writes the file itself as the invoking uid. This is why recipes need no
filesystem write access at all.

Redaction is automatic. Every secret value in scope is scrubbed from stdout, stderr, and the
audit record before it reaches anywhere. You do not declare it and you cannot disable it.

---

## Templating

Two forms, with different rules, because they have different trust origins.

| | Where allowed | Why |
|---|---|---|
| `${secret:NAME}` | `stdin`, `env` values | from the vault (trusted), but must stay out of argv |
| `${param:name}` | `args`, `stdin`, `env` values | from the client (untrusted) — pattern is the defense |
| `${secretfile:NAME}` | `args`, `stdin` | a path, not a value — safe in argv |

Substitution is literal. There is no expression language, no nesting, no conditionals. If a
recipe needs logic, that logic belongs in a program installed on the system, and the recipe
invokes it.

---

## Validate before submitting

```bash
curl --unix-socket /run/vigil/invoke.sock \
     -X POST http://localhost/v1/recipes/validate \
     --data-binary @weather-nyc.yaml
```

No authentication, no side effects. Returns either `{"valid": true, "riskSummary": {…}}` or a
list of errors with JSON paths and line numbers. Iterate until it is accepted — a human
should only ever review well-formed recipes.

## Then a human approves it

```bash
sudo vigil recipe approve weather-nyc.yaml
```

The risk summary is computed from the recipe, never written by its author:

```
⚠ weather-nyc  (vigil/v1, ExecRecipe)
   reads secret   weatherapi/personal.api_key
   executes       /usr/bin/curl
   runAs          vigil-exec
   network        host  ← FULL EGRESS
   intent         api.weatherapi.com:443   (ADVISORY — NOT ENFORCED)
   params         city (pattern-constrained)
   output         buffer, file — max 256Ki

Approve? [y/N]
```

On approval the recipe is stored **inside the encrypted vault** with its content hash. If the
hash does not match at invoke time, vigil refuses to run it.

Approval does not grant access. Create a binding separately:

```bash
sudo vigil binding add --client vigil-cl-ci --recipe weather-nyc
```
