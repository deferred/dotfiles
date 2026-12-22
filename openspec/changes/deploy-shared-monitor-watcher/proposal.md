# Baton

Baton makes each Mac’s desktop follow the input you select on a shared monitor.

## Why

The two Macs followed the Dell joystick in a joint test. The watcher still needs manual IDs, a terminal and four
model-specific readings. Other monitors may report only the selected input.

## What Changes

- Discover compatible displays. Teach each Mac which two readings mean “here” and “away” once per connection.
- Manage one shared display per Mac. Save its identity and readings locally only after a successful recovery test.
- **BREAKING** The standalone Swift CLI uses `baton setup`, `apply`, `status` and `restore`.
  Run it without arguments to preview decisions. The new CLI rejects the old flags and positional IDs.
- Start at login after setup. Handle sleep, unplugging and restarts without changing unrelated desktops.
- Keep both Macs independent. The user selects the input. The watcher only changes the local desktop.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `shared-monitor-watcher`: Generalize the Dell proof to learned connections and safe background operation.

## Impact

Add a standalone Swift package under `baton/` with Swift Testing. Chezmoi builds the CLI and installs it
in `~/.local/bin` with a user LaunchAgent. Keep the Bash watcher and its ShellSpec tests as a reference during rollout.

Reuse `m1ddc` and `aspace` from chezmoi. A compatible monitor must report the return to this Mac while its desktop
is disabled. Multiple managed displays, network coordination and monitor input writes are out of scope.
