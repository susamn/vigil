# ADR-006 — `network: none` by default; `networkIntent` is advisory

**Status:** accepted · **Invariant**

## Decision

`spec.sandbox.network` takes `none` (default) or `host`, enforced by `CLONE_NEWNET`.
Per-host allowlists live in a **separate field**, `networkIntent`, which is advisory and must
be labelled `ADVISORY — NOT ENFORCED` everywhere it is displayed.

## Why

**Default `none`.** A recipe that forgets to declare its network needs should fail loudly on
first run, not silently receive full internet egress. Safe-by-default costs one line in the
recipes that genuinely need network, and prevents a whole class of quiet mistake.

`none` is a namespace containing only loopback, so a recipe that does not declare network has
*provably* zero egress. That is a real property, not a policy.

**Two fields, not one.** The original design had a single `network: {allow: [host:port]}`
block. Nothing enforces hostnames — the kernel filters IPs and ports and has never heard of
`api.stripe.com`. Enforcing them requires one of:

- netns + veth + nftables on resolved IPs — CDN IPs rotate, rules go stale mid-run,
  co-tenants on the same IP are transitively allowed
- netns + an SNI-inspecting proxy — works, but means running a proxy and breaking cert pinning
- eBPF cgroup socket hooks — elegant, still IP-based, pulls a full eBPF toolchain into the build

A week minimum plus permanent breakage maintenance, for a personal tool.

The failure mode to avoid is a field that *looks* enforced. In six months nobody remembers
which half of a combined block the kernel actually honours. Splitting the enforced knob from
the advisory annotation makes the document structurally incapable of lying.

## Note

[`HttpRecipe`](../roadmap.md) gets per-host enforcement **for free** — when vigild opens the
socket itself, the allowlist is trivially real. That is a strong argument for doing
`HttpRecipe` before, and possibly instead of, building enforced network filtering.

## What breaks if you undo it

Defaulting to `host` makes forgetting to think about egress the silent path. Merging
`networkIntent` back into `network` produces a field that reviewers will trust and the kernel
will ignore — worse than having no field at all.
