# Baton: multiple shared displays and inputs

## Why

Baton learns one shared display and one other input per Mac. It ignores a third input, and setting up a second display
replaces the first profile.

## What Changes

- Let each Mac add, update and remove shared displays independently. Keep existing setups and recovery records usable.
- Learn one local reading and one or more other readings per display. Leave unknown inputs alone.
- Follow each display separately, even when others answer slowly or time out. Show each decision and recovery state.
- **BREAKING**: Scripts must use `baton start` instead of `baton apply` and `baton stop` instead of `baton restore`.
  Bare `baton` shows help. Use `baton status --watch` or `baton status -w` for the live preview.
- Recover interrupted setup before using saved inputs. Keep a manual stop in effect across delayed agent restarts
  until the user resumes switching or logs in again.
- Preserve damaged recovery data. Let users retire an obsolete connection after checking it by hand.
- Keep the built-in screen available. Require an open lid and active built-in screen before every external disconnect.
  Leave dedicated displays alone.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `shared-monitor-watcher`: Manage several local connections, confirm input changes and recover each desktop separately.

## Impact

Update the Swift CLI, BatonCore, local state, Swift tests and LaunchAgent startup. Keep one agent per Mac and the existing
`m1ddc` and `aspace` tools. Users still select inputs on the monitor. Macs need no network link.

This follows `deploy-shared-monitor-watcher`. Sync that change first: the main spec still describes the Dell prototype,
and the deployment plan limits each Mac to one shared display.

Use the two open MacBooks and one shared Dell for hardware checks. Simulate extra inputs and displays in tests.
