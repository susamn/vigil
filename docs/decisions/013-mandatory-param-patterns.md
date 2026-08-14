# ADR-013 — Every string param requires a `pattern`

**Status:** accepted · **Invariant**

## Decision

`spec.params[]` entries of `type: string` must declare a `pattern`. A recipe without one is
rejected by the validator. No lenient mode, no default-permissive pattern.

## Why

Params come from the client and are untrusted.

The instinct is that "there is no shell" makes this unnecessary — argv is a list passed
straight to `execve`, so there is no word splitting, no globbing, no command substitution.
That reasoning is correct **and it only covers argv**.

A param interpolated into a URL inside a `stdin` template is not protected by the absence of
a shell:

```yaml
stdin: |
  url = "https://api.weatherapi.com/v1/current.json?key=${secret:K}&q=${param:city}"
```

A `city` value of `NYC&key=attacker_key` injects a query parameter and overrides the real key
— sending your credential nowhere useful, or worse, causing the request to be made with an
attacker-chosen key against an attacker-chosen backend. Nothing in the execution model stops
this. **In template contexts the pattern is the only defense.**

Making it mandatory rather than recommended matters because the failure is silent. A recipe
with an unconstrained param works perfectly for every honest input, so the gap is invisible
until someone looks for it.

## Notes

`integer` params use `min`/`max`; `enum` params list `values`. Neither needs a pattern —
their types already constrain them totally.

Patterns should be the narrowest expression that admits real inputs. `^.*$` satisfies the
schema and defeats the purpose; the validator warns on patterns that match the empty string
or are trivially permissive.

This is the counterpart to [ADR-004](004-no-secrets-in-argv.md). That one is about
*disclosure* of trusted material; this one is about *injection* of untrusted material. Both
are needed, for different reasons, and an early draft conflated them.

## What breaks if you undo it

Any recipe using a param in a template becomes an injection point. The failure is invisible in
normal use and there is no runtime signal that a recipe is vulnerable.
