# ADR-008 — Static secrets only in v1, but keep the provider shape

**Status:** accepted · **Invariant** (the five structural points below)

## Decision

v1 supports `static` and `static_with_expiry` secrets only. No auto-renewal, no scheduler.
But five structural choices are made now, at zero cost, so renewing providers can be added
without a rewrite.

## Why

Auto-renewal was originally central to the design. It was dropped for v1 because there is no
concrete renewing credential to build against, and building a provider abstraction against
imagined requirements produces an abstraction that fits nothing.

**The honest consequence:** with only static secrets, the refreshing half of vigil disappears
— scheduler, backoff, single-flight, staleness, notifications. What remains as the value is
the *broker*: a client can **use** a credential without **holding** it. That is a real
property `pass` cannot offer, and it is what the project was always actually about.

## The five things kept

1. **Material is a map of fields with metadata**, never a bare string — even for static
   secrets. A v1 that stores strings makes every downstream consumer assume strings, and
   `{access_token, refresh_token}` later becomes a rewrite.
2. **Static is a provider**, not the absence of one. The "fetch current material" path
   already runs through the provider layer, so a new type is a new implementation rather than
   a new code path.
3. **`state` exists** (`valid | expired`) — needed for expiry anyway; grows `stale |
   refreshing | failed` later.
4. **`Resolve(ctx, ref) (Material, error)`** takes a context even though v1 never blocks. The
   day it makes a network call, no caller changes.
5. **The write path is compute → fsync → mark usable**, universally.

## Why point 5 matters most

Google and Okta invalidate the old refresh token when you use it. You hold R1, refresh,
receive A2 and R2, and R1 is dead. If vigil crashes after the server killed R1 but before R2
reaches disk, you are **permanently locked out** and must re-authorize by hand in a browser.

Making persist-before-use universal — rather than a special case for that provider type —
costs about 1ms on an operation that runs hourly, and means that entire class of provider
needs no special handling when it arrives. Do not add a "fast path" that skips the fsync.

## Also

Expiry needs **no scheduler**: evaluate it lazily at read time. "Expires in 7 days" warnings
are a systemd timer running `vigil secret check`, not a loop inside vigild. One less moving
part in a root daemon.

Secret refs are namespaced from the start (`weatherapi/personal`, `github/work`) — free now,
surgery later.

## What breaks if you undo it

Storing secrets as plain strings, or skipping the fsync ordering, are both invisible in v1
and expensive in v2 — the second one specifically by making a provider type that can
permanently lock you out of an account.
