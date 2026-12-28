---
name: git-commit
description: >
  Use this skill when the user asks to commit changes, split changes into commits, write a commit message,
  or types /commit.
license: MIT
allowed-tools: shell(git:*)
---

# Git commit

## Commit

- Commit only changes made during this session.
- Keep unrelated changes out, including changes already staged.
- Put one logical change in each commit.
- Once the user agrees to a grouping, do not change it.
- Ask one short question if the files or grouping are unclear.
- If the user asks only for a message, do not stage or commit anything.

## Message

- Follow repository commit-message rules; otherwise use Conventional Commits.
- The subject says what changed.
- Write the subject line in the imperative mood, without a trailing period.
- Keep the subject line within 72 characters.
- When using Conventional Commits, choose an existing scope from recent history for the affected files or area.
- If no suitable scope exists, omit it or propose one for approval.

## Body

- Always write a body.
- The body explains why it changed.
- Explain the problem, motivation, and benefit.
- Do not repeat details visible in the diff.
- Do not invent the reason. Ask if it is unclear.
- Keep the body concise.
- Wrap body lines at 72 characters when practical.
- Do not break URLs, code, or long identifiers.
