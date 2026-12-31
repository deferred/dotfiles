# Baton tasks

## 1. Build the Swift CLI and discover displays

- [x] 1.1 Create `baton/Package.swift` for Swift 6 and macOS 15. Use `universal-control/Package.swift`
  as the toolchain reference for Argument Parser, Swift Testing and Command Line Tools linking. Add `BatonCore`,
  `Baton` (product `baton`) and `BatonTests` under `baton/`.
  In `Sources/Baton/`, define default preview and `setup`, `apply`, `status`, `restore` subcommands.
  Reject flags such as `--apply` and positional IDs. Keep the existing Bash script and ShellSpec tests as references.
  From `baton/`, run `swift build` and `swift test`. Check that `swift run baton --help`
  lists all four commands and CLI tests reject legacy syntax before touching hardware.
- [x] 1.2 After 1.1, implement `Discovery` and a bounded Foundation `Process` runner in
  `baton/Sources/BatonCore/`. Pass arguments directly. Match `m1ddc display list all detailed` and
  `m1ddc display list detailed` by unique AN serial, vendor and model. Verify the online display ID, UUID and external
  status with CoreGraphics. Reject missing, placeholder and duplicate serials. Use names only for display labels.
  Add fixtures to `baton/Tests/BatonTests/` for reordered lists, non-Dell hardware, timeouts,
  malformed output, mismatches and duplicate serials. Run `swift test` in `baton/`. Only unique matches qualify.
- [x] 1.3 After 1.2, implement `DisplayControl` and `Recovery` in `baton/Sources/BatonCore/`.
  Before `aspace disable UUID`, recheck identity, an active built-in panel and a known open lid via IOKit
  `AppleClamshellState`. Atomically save vendor, model, serial, UUID and pending state in
  `~/Library/Application Support/local.baton/recovery.json` using Codable (directory 0700, file 0600).
  Verify changes with CoreGraphics. Mark a verified disable as owned. Require ownership and unique direct identity
  before `aspace enable UUID`. Clear the record only after verified restoration. Never infer ownership from absence.
  Add fake display and process tests in `baton/Tests/BatonTests/`. Run `swift test` in `baton/`.
  Expect no unsafe writes for closed or unknown lid, inactive panel, stale UUID, failed save or uncertain ownership.

## 2. Learn and follow one connection

- [x] 2.1 After 1.3, implement `Setup` and `MonitorProfile` in `baton/Sources/BatonCore/`.
  Connect `setup` in `baton/Sources/Baton/`.
  Prompt for a target if several qualify. Collect two identical reads each for user-confirmed local and other inputs.
  Reject equal values. Get consent to disable and require two local reads while off within 60 seconds.
  Restore on success, error, timeout or cancellation. Only after verified recovery, atomically save vendor, model,
  serial, UUID, `here` and `away` to `~/Library/Application Support/local.baton/profile.json`.
  Use Codable, `UInt16` readings and owner-only permissions. Fake prompts, time and both tools under
  `baton/Tests/BatonTests/`. Run `swift test` in `baton/`. Failures must preserve the old profile.
- [x] 2.2 After 2.1, implement `Watcher` in `baton/Sources/BatonCore/`. Connect preview and `apply`
  in `baton/Sources/Baton/`. Validate the profile. Poll `m1ddc --read-wait 100 display serial=… get input`
  every two seconds. Require two identical learned readings. Reset on error, unknown input or gaps over five seconds.
  Serialize events and actions. Use `NSWorkspace` sleep and wake notifications and `CGDisplayRegisterReconfigurationCallback`.
  Pause during sleep. Discard stale results and rediscover after wake, gaps and display changes. Rescan absent hardware
  every 30 seconds. Back off after action failures. Test both Dell pairs, plain codes, stale reads and cable removal
  in `baton/Tests/BatonTests/`. Run `swift test` in `baton/`. Expect one change per confirmed
  switch, no writes in preview and no monitor input writes in any mode.
- [x] 2.3 After 2.2, wire `status` and `restore` in `baton/Sources/Baton/`. In
  `baton/Sources/BatonCore/`, use a per-user advisory lock for writers and Dispatch sources for INT and TERM.
  Keep `status` read-only. Report setup, running state and pending recovery. On `restore`, stop the controller and wait
  for the lock. Controlled stops must restore only owned targets. On restart, reconcile pending actions before requiring
  a profile. Resume a confirmed disconnect by serial even when the UUID is offline. Retain unresolved recovery records.
  Add signal, competing writer and crash tests to `baton/Tests/BatonTests/`. Run `swift test` in
  `baton/`. Expect no double action, no immediate redisconnect and no changes to manually disabled displays.

## 3. Deploy at login

- [x] 3.1 After 2.3, add `home/.chezmoiscripts/macos/run_after_install-baton.sh.tmpl` and
  `home/Library/LaunchAgents/local.baton.plist.tmpl`. Gate both in `home/.chezmoiignore` to macOS arm64.
  Build `swift build --package-path baton -c release --product baton` from the repository root.
  Stage and check `--help` before replacing `~/.local/bin/baton`. Preserve the working binary on failure.
  Render its absolute path and `apply` as separate arguments. Include user bin, Homebrew and system directories in `PATH`.
  Set `RunAtLoad`, restart on failure and throttle for 60 seconds. Reload only for a changed binary or plist, or a missing
  agent. Follow the AirDrop hook's GUI and destination checks. From the repo root check `chezmoi apply --dry-run --verbose`.
  Run `plutil -lint` on the rendered plist. Expect a valid command without IDs. Check a failed build keeps the old binary.
- [x] 3.2 After 3.1, update `baton/Sources/Baton/` to start the installed agent after successful setup
  releases its lock. Exit successfully if no profile or recovery is due. Use OSLog `Logger` with subsystem
  `local.baton` for transitions and errors. Keep samples in preview. Document setup, cable changes,
  `restore` and `aspace enable UUID` in CLI help. In `baton/`, run `swift test` and
  `swift run baton --help`. Check no prompt or restart loop before setup and one controller after setup.

## 4. Verify on hardware

- [x] 4.1 After 3.2, with user consent stop the old scripts and restore both desktops. Run `chezmoi apply` on both Macs.
  Run `baton setup` on one Mac at a time with the other watcher stopped. Use `restore` between setups.
  Restart the first agent with `launchctl kickstart gui/$(id -u)/local.baton`.
  Run five joystick round trips. Check `yabai -m query --displays | jq length` on each Mac after every switch.
  Expect two displays on the selected Mac and one on the other. Confirm windows stay reachable.
- [x] 4.2 After 4.1, check login without a monitor, wake, unplug/replug, closed lid, crash while disabled and `restore`.
  On each Mac compare `baton status` with `aspace list`. Expect safe recovery, no repeated errors and
  no unrelated changes. Record results without IDs in `openspec/changes/deploy-shared-monitor-watcher/tasks.md`.
  Repeat setup on a second model if available. Otherwise record that only the Dell has hardware evidence.

### Hardware results

On 2026-12-22, the user completed five Dell joystick round trips and confirmed windows stayed reachable on both Macs.
The first Mac logged five verified disconnects and five restores, with no errors. It ended with two displays and no pending recovery.

On 2026-12-23, both Macs reported two displays until the user restarted Baton. The cause remains unknown.
After a second sleep test, the first Mac resumed polling and verified both changes on the next joystick round trip.
The logs did not confirm a disconnect while the other input was selected at wake.

After the cable test, the same watcher verified a disconnect and restore without a restart.
It logged one error with no visible details. Both displays ended active with no pending recovery.

With the lid closed, Baton refused to disable the external display. The macOS lid events confirm the timing.
After the lid opened, both displays were active and Baton reported no pending recovery.

After a forced crash while the other Mac was selected, launchd restarted Baton. The new watcher retained the disabled
state, and only the built-in display was active. When the user switched back, the same watcher restored the desktop
and cleared the recovery record. Both displays were active again.

With the other Mac still selected, `baton restore` brought the external desktop back and cleared the recovery record.
Ten seconds later, both displays were still active and the watcher remained stopped. Launchd reported exit code 0.

At login without the Dell, Baton started once and logged one failed display scan. After reconnection, input reads
resumed without a restart. Baton verified a disconnect and restore. Both displays were active with no pending recovery.

Both controllers reported running. On the selected Mac, `aspace list` showed both displays and Baton reported no recovery.
On the other Mac, `aspace list` showed only the built-in panel and Baton reported `Recovery: disabled`.
Only the Dell has hardware evidence. No second monitor model was available for setup.
