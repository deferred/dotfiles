# Proposal

## Why

Switching the Dell P2725QE to DisplayPort can leave an invisible desktop on the USB-C Mac.
Can that Mac still read the selected input after it disables the Dell, so it can reconnect automatically?

## What Changes

- Probe input reads on the USB-C Mac while the user switches the Dell with its joystick.
- If the probe passes, test a foreground watcher over five round trips. Preview changes by default.

## Capabilities

### New Capabilities

- `shared-monitor-watcher`: Match the Dell's local desktop state to its selected input.

### Modified Capabilities

None.

## Impact

The proof uses `m1ddc`, `aspace`, and existing Yabai display events on one Mac.
SSH, background services, hotkeys, and testing the second Mac are out of scope.
