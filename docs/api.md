# vigil — API

One API, three transports. `internal/api` holds transport-agnostic handlers; the transport
determines which plane a request is on and how the caller is identified.

---

## Transports

| | Path | Mode | Identity | Plane |
|---|---|---|---|---|
| Admin socket | `/run/vigil/admin.sock` | `0600 root:root` | file mode — you used `sudo` | admin |
| Invoke socket | `/run/vigil/invoke.sock` | `0660 root:vigil` | `SO_PEERCRED` uid | invoke |
| Loopback HTTP | `127.0.0.1:<port>` | — | session cookie | admin (scoped) |

All three speak HTTP. The CLI is HTTP-over-unix-socket, so `vigil status` is literally
`GET /v1/status` on the admin socket.

**Authorization on the sockets is the file mode.** Reaching the admin socket requires root,
so there is no token to check — the kernel already decided. This is why the CLI is stateless:
nothing to store, nothing to steal.

The loopback listener **does not exist** until a token is issued, and shuts down when the
last session expires. Zero network surface at rest.

---

## Sealed state

vigild starts sealed. While sealed, everything except `/v1/status` and `/v1/spec/*` returns:

```
503 Service Unavailable
{"error": "sealed", "message": "vigild is sealed; run: sudo vigil unseal"}
```

Clients must handle this — it is the normal state after a reboot.

---

## Public plane

No authentication. Reachable on the invoke socket. No side effects.

```
GET  /v1/status                 seal state, version, uptime
GET  /v1/spec/recipe            the authoring guide (docs/recipes.md)
GET  /v1/spec/recipe/schema     JSON Schema for the current apiVersion
GET  /v1/spec/versions          supported apiVersions + deprecation status
POST /v1/recipes/validate       lint a recipe document
```

`POST /v1/recipes/validate` is deliberately unauthenticated: it has no side effects and it is
useless to an agent that would need a credential to lint. It is the endpoint that lets an
agent iterate to a valid document alone, so humans only review well-formed recipes.

```jsonc
// 200 — valid
{ "valid": true,
  "riskSummary": {
    "secrets":  ["weatherapi/personal.api_key"],
    "command":  "/usr/bin/curl",
    "runAs":    "vigil-exec",
    "network":  "host",
    "networkIntent": ["api.weatherapi.com:443"],
    "networkIntentEnforced": false,
    "params":   [{"name": "city", "constrained": true}],
    "sinks":    ["buffer", "file"]
  }}

// 422 — invalid
{ "valid": false,
  "errors": [
    { "path": "spec.exec.args[3]", "line": 24,
      "rule": "secret-in-argv",
      "message": "${secret:WEATHER_KEY} may not appear in args — /proc/<pid>/cmdline is world-readable. Use inject: stdin or inject: env." }
  ]}
```

Validation errors carry a `rule` id, a JSON path, and a line number. Every rule id maps to a
section of `docs/recipes.md`.

`GET /v1/capabilities` — which secret refs and commands exist — is **admin-only**, because it
enumerates your secret names.

---

## Invoke plane

Invoke socket. Identity is the caller's uid.

```
POST /v1/invoke                 run a recipe
GET  /v1/invoke/{exec_id}       fetch a buffered result
GET  /v1/recipes                recipes this client is bound to
```

```jsonc
// POST /v1/invoke
{ "recipe": "weather-nyc",
  "params": { "city": "New York" },
  "sink":   { "type": "buffer", "ttl": "60s" } }

// 202
{ "exec_id": "x_01JQ8…", "state": "running" }
```

`?wait=15s` blocks and returns the completed result inline — sugar for the common short-job
case. Async remains the underlying model so streaming can be added without reshaping this.

```jsonc
// GET /v1/invoke/{exec_id}
{ "exec_id": "x_01JQ8…", "state": "completed",
  "exit": 0, "duration_ms": 412, "truncated": false,
  "stdout": "{\"temp_c\":21.1}", "stderr": "" }
```

For `sink.type = "file"`, vigild writes the file itself as the invoking uid; the response
carries the path and byte count, not the content.

**Errors:**

| Status | Meaning |
|---|---|
| `403` | client not bound to this recipe → audited as `INVOKE_DENIED` |
| `404` | no such recipe |
| `409` | recipe hash mismatch — the stored recipe was tampered with |
| `422` | params failed the recipe's constraints |
| `424` | a required secret is expired |
| `429` | concurrency limit reached |
| `503` | sealed |

---

## Admin plane

Admin socket (via `sudo`) or the loopback listener with an `admin`-scoped session.

### Seal

```
POST /v1/seal/unseal            {passphrase}  → never logged, never in argv
POST /v1/seal/seal
GET  /v1/seal/status
```

Failed unseal attempts are rate-limited with exponential backoff, and every attempt —
success or failure — is audited.

### Secrets

```
GET    /v1/secrets                       list — metadata only, never values
POST   /v1/secrets                       create
GET    /v1/secrets/{ref}                 metadata: type, fields, expiry, state
PUT    /v1/secrets/{ref}                 update material
DELETE /v1/secrets/{ref}
POST   /v1/secrets/{ref}/reveal          {passphrase} → plaintext
```

`reveal` requires the **vault passphrase**, not merely a valid session. An open tab on an
unlocked laptop must not be a key dump. Rate-limited, audited as `SECRET_REVEALED`, response
carries `Cache-Control: no-store`. A secret with `revealable: false` returns `403` always.

### Recipes

```
GET    /v1/recipes                       all recipes
POST   /v1/recipes                       submit — lands in `pending`, does not run
GET    /v1/recipes/{name}
POST   /v1/recipes/{name}/approve        moves pending → approved, records hash + approver
POST   /v1/recipes/{name}/reject
DELETE /v1/recipes/{name}
```

Submission and approval are separate operations on purpose. A submitted document containing
an access grant is rejected outright.

### Bindings, clients, tokens, recipients, audit

```
GET    /v1/bindings                      POST /v1/bindings        DELETE /v1/bindings/{id}
GET    /v1/clients                       POST /v1/clients         DELETE /v1/clients/{name}
GET    /v1/tokens                        POST /v1/tokens          DELETE /v1/tokens/{id}
GET    /v1/recipients                    POST /v1/recipients      DELETE /v1/recipients/{n}
GET    /v1/audit?client=&recipe=&event=&from=&to=&cursor=
```

`DELETE /v1/recipients/{n}` refuses to remove the last recipient — that would make the vault
permanently unopenable.

---

## Webapp session flow

```
1.  sudo vigil token issue --ttl 30m --scope admin
       → http://127.0.0.1:7845/#t=<32 random bytes, base64url>
       → vigild starts the loopback listener

2.  Browser opens the URL. The nonce is in the URL *fragment*, so it is never sent
    to the server, never appears in logs, and never leaks via Referer.

3.  SPA reads location.hash → POST /api/session {nonce} → clears the hash.

4.  vigild validates, marks the nonce consumed (single-use — a shoulder-surfed URL is
    already worthless), and issues:
       Set-Cookie: vigil_session=…; HttpOnly; SameSite=Strict; Path=/

5.  On expiry, logout, or last session closing → listener shuts down.
```

Sessions are **opaque 256-bit random with server-side state**, not JWTs. One issuer and one
verifier in the same process means a JWT buys nothing and costs instant revocation.

Same-origin — vigild serves the SPA itself — so there is no CORS, no second web server, and
no TLS certificate problem on loopback. CSRF protection is `SameSite=Strict` plus a required
custom header.

Scopes exist so a session can be limited: `admin` (everything), `review` (approve recipes,
no secret access), `audit` (read-only).

---

## Conventions

Errors are always:

```json
{"error": "<machine_readable_code>", "message": "<human sentence>", "details": {}}
```

Lists are cursor-paginated: `?cursor=&limit=` → `{"items": [], "next": "<cursor>|null"}`.

Requests carry a request id, echoed in `X-Vigil-Request-Id` and recorded in the audit record,
so a UI error can be traced to an audit line.

`/v1/` is the API version and is independent of `apiVersion` in recipe documents. They
version separately and deliberately.
