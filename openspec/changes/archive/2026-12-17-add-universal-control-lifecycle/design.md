# Design

## Context

A ready local helper does not prove peer access. The Swift listener reads keys only at startup. The two macOS install
hooks track separate hashes.

## Goals / Non-Goals

**Goals:** Use one inventory to diagnose failures, revoke local pairings and uninstall the current generation.
Allow retries with missing binaries or jobs.

**Non-Goals:** Remote administration, changes to navigation, secure disk erasure and changes to chezmoi history.

## Decisions

### Share a fixed inventory

Deploy a Bash command under `~/.local/bin`, already on the zsh path. Keep it separate from generated binaries so
doctor works after uninstall. Use exact entries instead of prefix searches:

- `gui/$UID/local.universal-control-center` and `~/Library/LaunchAgents/local.universal-control-center.plist`.
- `system/local.universal-control-handoff` and `/Library/LaunchDaemons/local.universal-control-handoff.plist`.
- `/Library/PrivilegedHelperTools/local.universal-control-handoff` and
  `/private/var/run/local.universal-control-handoff.sock`. The daemon plist names the same socket under `/var/run`.
- `/private/etc/sudoers.d/universal-control-handoff` only if the entire file matches the handoff installer's comment.
- Include `universal-control-center.app`, `universal-control-handoff-client` and
  `universal-control-center-{west,east}` under `~/Library/Application Support/universal-control`.
- Keep the managed scripts under `~/.config/karabiner` outside the cleanup inventory.

### Diagnose without repairs

Check each component separately. Match job arguments to the installed paths and test the handoff client with `ready`.
Expect the receiver job, plist and TCP listener on 49372 only when paired. Check peer ownership and mode 0600 before
`validate`. Use the app wrapper's bounded `ping` for each valid direction so macOS applies the app's Local Network
permission without triggering arrival. Skip unsafe files. Report all failures, including partial installs.
A failed ping alone cannot prove a privacy denial.

### Refresh credentials after unpair

Check for shared keys before stopping the receiver. Confirm it has exited before clearing the selected key or both
keys for `all`. Validate remaining peers with the installed binary. Bootstrap the agent if any peer is valid;
otherwise retire its plist. Report a missing validator or failed restart as incomplete work.
Keep the handoff helper. Skip the installer because it rebuilds the app.

### Remove jobs before files

Run as the console user. Check ownership, type, path components and job identity before changes. Reject foreign jobs,
symlinks, multiply linked keys and unexpected sudoers content. Request sudo only for fixed system operations.
Stop GUI and system jobs and verify exit before moving files to Trash. Clear key contents first.
Trash the verified app executable before
its bundle so LaunchServices cannot start the discarded copy. Recheck inventory and report leftovers.
Never move a nonempty shared directory.

Uninstall removes only what is present. Leave installer hashes intact and write no opt-out marker.
A later installer change can rebuild its component, but the user must pair again.

## Risks / Trade-offs

- Shared keys across directions defeat selective revocation → reject ambiguous removal and suggest rotating keys.
- Later source changes can reinstall only one component → report the missing component and name its installer.
- A system helper may serve another login → check its configured UID and refuse removal on mismatch.

## Migration Plan

Deploy the command through chezmoi. Run doctor on each Mac before cleanup. For recovery, run both installers manually
and pair opposite edges with a new shared key. To roll back the CLI, withdraw its managed executable.
