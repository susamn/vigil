# ADR-001 — vigild runs as root

**Status:** accepted

## Decision

vigild runs as root. State lives in `/var/lib/vigil` and `/etc/vigil`, not under `$HOME`.

## Why

The original sketch had a user daemon with data in `~/.local/share/vigil` and unseal gated
by `sudo`. Those are incompatible. If the daemon runs as your uid, `sudo` buys nothing:

- The vault key material sits in files your uid owns — an attacker reads them directly and
  never talks to vigil.
- After unseal, vigild's memory holds the DEK and every secret, readable by your uid via
  `/proc/<pid>/mem` or `ptrace`. Yama `ptrace_scope=1` is a hardening knob, not a boundary.

`sudo` authenticates you to become root. Unlocking a file you already own is not a privilege
escalation — it is a UI prompt in a costume.

Running as root makes it a real boundary. Your uid cannot read `/etc/vigil`, cannot attach to
vigild, and cannot extract a secret it was not bound to.

Considered and rejected: user daemon with a vault passphrase (real crypto against backup
theft, no boundary against a live same-uid attacker); root daemon with PAM/polkit only (a
gate, not crypto — the at-rest key would sit in `/etc` in the clear). The chosen design is
root **plus** a passphrase-derived KEK, which gets both properties.

## Cost, accepted knowingly

Every bug in vigild becomes a local root exploit. vigild parses untrusted YAML and executes
programs — the two most dangerous things a program can do — as uid 0.

This is why [ADR-002](002-privilege-separation.md) is mandatory, why the parsers are fuzzed,
and why the dependency policy is strict. Those are not separate good ideas; they are the
premium on this decision.

Also lost: `systemctl --user`, the session bus, gpg-agent, ssh-agent. Confirmed as
acceptable — no planned recipe needs them.

## What breaks if you undo it

Moving to a user daemon silently removes the boundary between "a process running as you" and
"your entire credential store." Everything else in the design still *works*, which is what
makes this dangerous — nothing fails, the protection just quietly stops existing.
