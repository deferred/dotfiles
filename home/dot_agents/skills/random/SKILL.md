---
name: random
description: >
  Use when you need to generate a random number or make a random choice,
  such as picking an item from a list or rolling a die.
---

- Always generate random values through a tool call. Never invent them.
- For casual random integers, use `$RANDOM` in Bash or Zsh.
- For passwords, tokens, or other secrets, use a secure random generator
  such as `openssl rand`, rather than `$RANDOM`.
