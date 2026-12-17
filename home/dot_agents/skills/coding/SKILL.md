---
name: coding
description: >
  Use whenever writing or reasoning about any code.
---

# Coding

- Prefer the simplest solution that solves the task.
- Make the smallest change needed.
- Do not solve hypothetical future problems.
- Do not change unrelated code.
- Reuse existing code and platform features before adding new abstractions or dependencies.
- Do not create abstractions for a single use; small duplication is acceptable.
- Validate untrusted inputs and external data, not impossible internal states.
- Do not add fallbacks, compatibility shims, retries, or extra checks unless they are needed.
- Fix the root cause instead of compensating for it elsewhere.
- Simplicity must not reduce correctness, security, or required test coverage.

## Functions

- Keep functions focused on one task.
- Do not split functions unless it improves clarity or reuse.
