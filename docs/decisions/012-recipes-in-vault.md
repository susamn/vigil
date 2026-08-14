# ADR-012 — Recipes live in the vault, with an approval hash

**Status:** accepted

## Decision

Approved recipes are stored **inside the encrypted vault**, keyed by content hash, with
`approved_by` and `approved_at`. At invoke time the hash is re-verified; a mismatch is a hard
refusal (`409`).

Recipes are not stored as plaintext YAML files on disk.

## Why

A recipe defines what runs with your credentials. **Tampering with an approved recipe is
privilege escalation** — change one line of `stdin` in an approved weather recipe and it
posts your key to an attacker's endpoint instead, with no re-review.

Storing recipes at `/etc/vigil/recipes/*.yaml` would mean anything that can write there (root,
or a bug reachable by root) can silently alter what an approved recipe does. That defeats the
human review step entirely, and human review is the actual security boundary in this design
([ADR-005](005-recipes-not-arbitrary-code.md)).

Keeping them in the vault means they inherit the vault's confidentiality and integrity: the
body is authenticated, so tampering is detectable, and the content hash makes it detectable
per-recipe rather than only per-file.

## Consequence

Recipes are only readable when vigild is unsealed. This is fine — nothing can be invoked while
sealed anyway.

Authoring stays file-based: an agent writes YAML, validates it against the public endpoint,
and a human runs `vigil recipe approve <file>`. The file is an input to approval, not the
system of record. After approval the file can be deleted, or kept in version control as
documentation — but the vault copy is authoritative.

## Related

Submission and approval are separate operations. A submitted document containing an access
grant (`allowedClients` or similar) is rejected — otherwise an agent authoring a recipe would
be writing its own authorization, and the human would have to spot a privilege grant buried in
YAML they are skimming. Bindings are a separate, admin-only object.

## What breaks if you undo it

Plaintext recipe files on disk mean an approved recipe can be modified after review without
detection. The approval step becomes decorative.
