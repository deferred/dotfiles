# Baton design

## Context

The proof uses Bash, `m1ddc` and `aspace`. Both Macs passed separate tests. The user also reported successful joint use.
Only the Dell is verified. Other displays can return plain input codes or stop answering after a disconnect.
`m1ddc` selects the first matching serial. `aspace is-enabled` reports `off` even for an unknown UUID.

## Goals / Non-Goals

Use the same command on both Macs. Leave input selection to the user and window placement to macOS and Yabai.
Support one learned pair of inputs per Mac. Do not infer input ownership from a model name or byte layout.

## Decisions

### Build a standalone Swift CLI

Use a Swift 6 package in `baton/` with the same macOS 15 target and test toolchain as `universal-control/`.
Keep the packages independent. `Baton` uses Swift Argument Parser for the `baton` executable.
`BatonCore` owns discovery, learning, decisions and recovery. Use Swift Testing with fake tools, clocks and
display events so tests never change a real desktop.

Swift gives the service native wake events and typed state. Keep the two tested hardware tools to avoid maintaining
DDC and private display APIs. Run them with Foundation `Process`, separate arguments and bounded execution times.
Treat timeouts, malformed output and nonzero exits as failures. A timed-out display change needs a fresh state check.

### Discover and teach

Match `m1ddc display list all detailed` to `m1ddc display list detailed` by unique alphanumeric serial, vendor and model.
Use CoreGraphics to verify the online display ID, UUID and external status. Reject empty, placeholder or duplicate
serials. Never select by list position. Show names only as labels.

Run `setup` on each Mac with the other watcher stopped. Prompt for “here” then “away” on the joystick.
Take two matching successful reads at each step. Require distinct values. Ask before disabling with the built-in panel
active and the lid open. Prompt for “here” again. Require the same pair of local readings while disabled within 60 seconds.
Always attempt restoration on timeout, error or interruption. Save only after verifying the desktop is back.

### Keep local state separate from the profile

Use Foundation `Codable` and atomic file replacement under `~/Library/Application Support/local.baton/`.
Limit the directory to the owner (0700) and files to 0600. Validate identities and distinct `UInt16` inputs on load.

- `profile.json`: vendor, model, serial, UUID, `here` and `away`. Treat a changed identity as a new setup.
  A cable swap can leave the same identity on some models. Ask users to repeat setup after moving inputs.
- `recovery.json`: record the verified identity before a disable, including during setup. Mark pending, then disabled
  after verification. Never overwrite an unresolved record. Clear only after verifying the same desktop is on.
  On crash, reconcile pending state against live evidence. If ownership is uncertain, report manual recovery.

Use `aspace disable UUID` and `aspace enable UUID` for changes. Verify results against fresh CoreGraphics snapshots.
While off, require a unique direct serial, vendor and model match plus an owned disconnect before enabling the saved UUID.
If the cable is missing, wait. Leave manually disabled displays alone.

### Run and recover

The monitor joystick can switch inputs without a macOS display event. Poll `m1ddc --read-wait 100 display serial=… get input`
every two seconds while present. Compare exact learned values and require two identical samples. Use the same decision
logic for preview and `apply`. Only `apply` executes those decisions.

Use a single controller to serialize polls, display changes and recovery. Keep the main run loop available for
`NSWorkspace` sleep and wake notifications and `CGDisplayRegisterReconfigurationCallback`. Pause polling during sleep.
Discard stale in-flight samples and reset confirmation on wake, reconfiguration, read failure, unknown input or gaps
over five seconds. Rediscover after wake and display changes. Rescan absent hardware every 30 seconds.
Before disabling, recheck identity, an active built-in display and an open lid via IOKit `AppleClamshellState`.
Hold if any check is uncertain. Back off after action errors.

Use a per-user advisory lock for writers. The system releases it on crash. `status` and default preview are read-only.
`restore` requests a clean stop, waits for exclusive control and reconciles any remaining recovery record.
Handle INT and TERM with Dispatch signal sources. Restore the owned target and exit cleanly. Resume via `apply` or login.
Check recovery before loading the profile. With no profile or pending recovery, report setup needed and exit successfully.

### Deploy

On Apple Silicon, build the release binary with SwiftPM from the repository root. Stage and verify it before replacing
`~/.local/bin/baton`. Keep the prior binary on build failure. Reload when the binary or plist changes.
Reuse the AirDrop LaunchAgent pattern. Run `baton apply` at login with an explicit search path.
Restart on failure with a 60-second throttle. Successful setup starts the installed agent after releasing its lock.
Use `Logger` with subsystem `local.baton` for transitions and errors. Keep per-sample output in preview.

## Risks / Trade-offs

- A monitor stops answering while off: reject setup if the local return read fails. Keep a manual recovery command.
- Sleep splits two readings: discard the old sample and rediscover after a gap. Test real sleep and wake on both Macs.
- A display identifier changes: require setup again rather than silently controlling a replacement.

## Migration Plan

Keep the Bash proof and ShellSpec tests available through hardware acceptance. Stop both scripts and restore both desktops.
Deploy through chezmoi, teach one Mac at a time, then test both Swift watchers together.
To roll back, run `restore`, unload the agent and verify both displays with `aspace list` before resuming the Bash proof.
