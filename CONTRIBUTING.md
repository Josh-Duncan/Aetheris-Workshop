# Contributing to Aetheris Workshop

This repository is meant to be useful. If something here helps you, use it,
learn from it, and build on it — that's the whole point.

These notes keep the Workshop clean and easy to navigate as it grows. They
apply to anything added here, by anyone (including automated agents).

## Where things go

- `tools/` — things you run or reuse (small utilities, standalone tools).
- `validations/` — fixtures that exercise the Aetheris coding harness.
- `examples/` — worked examples meant to be read and linked.

Each top-level folder has a README that indexes its contents. When you add an
item, add a line to that folder's README so navigation never depends on
walking the tree.

## Make each item self-contained

- Give it its own folder and its own README (what it is, how to run it).
- Keep it runnable/understandable on its own, so a single folder can be
  cloned, shared, or linked without the rest of the repo.
- Exclude build output. The repo-wide `.gitignore` covers `bin/`, `obj/`, and
  common artifacts; add a local `.gitignore` if your item needs more.

## The one hard rule: nothing private goes public

This repo is public. Two separate bars, both required:

1. **No secrets, ever.** No credentials, tokens, keys, passwords, connection
   strings, or tenant identifiers — not even as examples. Use obvious
   placeholders.
2. **No private infrastructure details.** No internal host names, IP
   addresses, internal endpoints, or network topology. Generalize or omit them.

"Secret-free" is necessary but not sufficient — scrub the private-but-not-secret
details too. When in doubt, leave it out.

## Before you commit

- [ ] Item lives in the right folder and its folder README is updated.
- [ ] Item is self-contained with its own README.
- [ ] No build output (`bin/`, `obj/`, etc.) is included.
- [ ] No secrets.
- [ ] No internal host names, IPs, endpoints, or topology.
