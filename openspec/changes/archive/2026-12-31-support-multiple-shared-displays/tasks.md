# Tasks

## 1. Model displays and saved state

- [x] 1.1 Extend `Rig` in `baton/Tests/BatonTests/ControlTests.swift` and the fixtures in
  `baton/Tests/BatonTests/DiscoveryTests.swift`.
  No prerequisites. Simulate an open MacBook, two shared monitors and one dedicated monitor. Give each a UUID,
  serial, connection state and input queue. Record `aspace` actions by UUID and fake `m1ddc` reads by serial.
  Keep real tools out of tests. Run `swift test` in `baton/`. Expect unique matches after list reordering and
  rejection of ambiguous serials, stale UUIDs and built-in targets.
- [x] 1.2 After 1.1, add collection loading and saving to `MonitorProfile` in `baton/Sources/BatonCore/Setup.swift`
  and `Store` in `baton/Sources/BatonCore/DisplayControl.swift`. Encode `profile.json` and `recovery.json` as separate
  arrays keyed in memory by local UUID. Keep each `target: Identity` (`vendor`, `model`, `serial`, `uuid`).
  Store `here: UInt16`, a nonempty `away: [UInt16]` of distinct values excluding `here`, and `needsSetup` per profile.
  Keep `Recovery.state` (`pending` or `disabled`) and add `purpose` (`setup` or `watch`). Read legacy single objects
  and scalar `away` as singletons. Default legacy profiles to active and recovery to `watch`. Convert each file only
  on its next successful update. Distinguish missing from damaged files. Check each collection for duplicate UUIDs
  and case-insensitive serial conflicts before rejecting invalid identities. Exclude all conflicting entries.
  Return independent valid recovery entries alongside errors. Keep atomic writes and modes 0700 (directory) and
  0600 (files). Update callers and fixtures for the new types. Add round-trip and failed-load tests in
  `baton/Tests/BatonTests/SetupTests.swift` and `baton/Tests/BatonTests/ControlTests.swift`.
  Run `swift test` in `baton/`. Expect legacy and array inputs to load identically. Invalid or untouched files
  must stay byte-for-byte intact.

## 2. Protect each desktop and recover independently

- [x] 2.1 After 1.2, update `DisplayControl.disable`, `clearIfOnline` and `restore` in
  `baton/Sources/BatonCore/DisplayControl.swift` to change only the entry matching the full target identity.
  Save `pending` with its purpose before disable and `disabled` after verified removal. Keep unresolved entries.
  Before every disable, check current evidence, unique active external target, active built-in screen and open lid.
  Restore only verified owned disconnects, even with the lid closed. Clear an entry only after verifying the same
  desktop is online. Remove `recovery.json` after the last verified recovery. Stop new disables on write failure
  and reconcile from live state on retry.
  Add tests in `baton/Tests/BatonTests/ControlTests.swift`. Run `swift test` in `baton/`. Expect independent records,
  no built-in or dedicated writes, and no disable with a closed or unknown lid or a missing or inactive panel.
  Test a failed save after restore and restart. Expect no duplicate enable. Test upgrade from legacy files, new writes,
  full restore and reinstating the old profile. Expect legacy loaders to read it and find no recovery file.
- [x] 2.2 After 2.1, update `DisplayControl.resume` and `Controller.stop` in
  `baton/Sources/BatonCore/Controller.swift` and controlled shutdown in `baton/Sources/BatonCore/Watcher.swift`.
  Read recovery even if settings fail to load. On startup, clear verified online entries in healthy recovery files.
  Resume watching only `watch` disconnects with matching active profiles. Without waiting for input confirmation,
  restore verified `setup` disconnects and owned desktops without usable profiles.
  Keep offline `pending` entries for manual review. On `baton stop`, INT or TERM, try all verified owned recoveries.
  Block switching and profile edits on corrupt settings. Block desktop writes on unreadable recovery. For damaged
  arrays, preserve the file byte-for-byte, block disables and report invalid and conflicting entries. Recover only
  independently verified siblings. On later runs, report verified online desktops without rewriting the damaged file.
  Preserve `WriterLock` and `restore.lock`. Test restart with legacy state, a crash between changes, missing hardware,
  manual disables and competing writers in `baton/Tests/BatonTests/ControllerTests.swift`. Run `swift test` in `baton/`.
  Include no settings with and without recovery, corrupt settings, invalid and duplicate records beside a valid one,
  and unreadable JSON. Expect one writer, unchanged damaged files and recovery of independently verified displays.
- [x] 2.3 After 2.2, update `Start` in `baton/Sources/Baton/Baton.swift` to distinguish `baton start --agent`
  from explicit `baton start`. Use `start` and `--agent` in `ProgramArguments` in
  `home/Library/LaunchAgents/local.baton.plist.tmpl`. Keep crash restart enabled (`KeepAlive.SuccessfulExit = false`).
  In `Controller.stop` in `baton/Sources/BatonCore/Controller.swift`, hold `restore.lock` and write `stopped.json`
  with the boot UUID and GUI login session ID before waiting for the writer. Report write errors but still try recovery.
  In `Watcher.start` in `baton/Sources/BatonCore/Watcher.swift`, check `restore.lock` and the marker under `WriterLock`
  before automatic switching. Allow only recovery in stopped or uncertain sessions. Exit successfully when stopped.
  Explicit `baton start` clears the marker under `WriterLock`. A new login invalidates it. Crashes set no marker.
  In `baton/Tests/BatonTests/ControllerTests.swift`, simulate a crash, restore, delayed startup and two away reads.
  Add parser checks in `baton/Tests/BatonTests/CommandTests.swift`. Run `swift test` in `baton/`.
  Expect no redisconnect until resume and normal automatic restart after a crash without a manual stop.

## 3. Follow each connection

- [x] 3.1 After 2.3, update `Watcher.start` and `poll` in `baton/Sources/BatonCore/Watcher.swift`. Keep one controller.
  Run independent reads with one in flight per verified UUID. Track previous value, sample time, next poll, retry
  and last error per UUID. Start reads two seconds apart or as soon as a longer read finishes. Process each result
  immediately. Back off absent or failed targets for 30 seconds. Require two consecutive identical learned readings
  on one display. Reset that display's history on unknown or failed reads or gaps over five seconds. On sleep, wake
  or reconfiguration, reset all histories, discard in-flight samples and rediscover before acting.
  Serialize writes and prefer ready restores. At write time, recheck the target, event generation, sequence and
  sample start time. Discard superseded decisions and require a fresh pair if the confirming read is over five seconds
  old. Recheck safety before each write. Use the same decisions for `baton status --watch` and background switching.
  Add fake-clock cases in `baton/Tests/BatonTests/WatcherTests.swift`. Run `swift test` in `baton/`. Expect either
  learned away value to work, alternating values to hold, and a healthy monitor to switch despite repeated four-second
  timeouts on others. Simulate two successful 2.7-second reads per monitor across two monitors. Expect both to switch.
  Delay a write past five seconds. Verify fresh confirmation before retry and no overlapping writes. Test opposite
  switches, lid closure between writes, wake and reconnect without another input change.
- [x] 3.2 After 3.1, update `Controller.status` in `baton/Sources/BatonCore/Controller.swift` and `Watcher.report`
  and `issue` in `baton/Sources/BatonCore/Watcher.swift`. Read profiles and recovery without a separate status file.
  Label each managed and recovery-only display. Show controller, setup, input, desktop and recovery state, including
  paused sessions and damaged records. Explain unavailable readings, preview actions and holds. Log only changes and
  errors in the background. Suppress repeated errors per target. Test mixed states in
  `baton/Tests/BatonTests/ControllerTests.swift` and `baton/Tests/BatonTests/WatcherTests.swift`. Run `swift test`
  in `baton/`. Expect distinct reports and no file or display writes from either status mode, even with legacy state.

## 4. Manage connections in setup

- [x] 4.1 After 3.1, extend `Setup.run` and `pair` in `baton/Sources/BatonCore/Setup.swift` under the writer lock.
  Label choices distinctly. Offer live candidates for add, matching live connections for update and saved entries
  for confirmed removal, even while unplugged. Require fresh setup for a changed identity. Never match by list order,
  name or port. Block profile edits on damaged settings and ordinary changes to a target with unresolved recovery.
  Learn `here` once, then prompt for `away` values until the user finishes. Require two matching samples per value.
  Reject duplicates, `here` as `away` and empty `away` lists. After the last `away` input, ask before disabling.
  For updates, persist `needsSetup` on the old profile before the test. Disable once with `purpose: setup`.
  Verify two `here` readings within 60 seconds while disabled, then restore and verify before saving the mapping.
  On interruption, attempt restoration and report unresolved recovery.
  Simulate crashes during add and update, including swapped inputs with the same identity and a crash after restore.
  Test three inputs, duplicate values, failed returns, cancellation, update and removal in
  `baton/Tests/BatonTests/SetupTests.swift`. Run `swift test` in `baton/`. Expect only successful setup to replace
  the selected mapping. After a failed or interrupted disconnect test, keep the old mapping inactive until setup
  succeeds. All edits must preserve sibling records.
- [x] 4.2 After 4.1, add **Retire** to `Setup.run` in `baton/Sources/BatonCore/Setup.swift` under the writer lock.
  Show the old identity. Verify the old UUID is absent from a fresh screen list. Require user review of `aspace list`.
  Ask the user to confirm the old UUID is absent and no longer needed. Refuse uncertain checks or damaged files.
  Save the original profile and recovery entry in owner-only history before removing the profile, then the live record.
  Never use history for switching. Allow retry after either step, including when only the recovery entry remains.
  In `baton/Tests/BatonTests/SetupTests.swift` test a new UUID with the same serial, cancellation and write failures.
  Run `swift test` in `baton/`. Expect no desktop writes, no automatic transfer, intact sibling records and evidence
  before releasing the old identity. Require fresh setup for the replacement.
- [x] 4.3 After 3.2 and 4.2, update `Baton.configuration` and `SetupCommand` in `baton/Sources/Baton/Baton.swift`.
  Make bare `baton` show the same help and examples as `baton --help` and exit successfully.
  Explain open lids, inputs, displays and cable changes in `baton setup --help`. Cover manual recovery and retirement
  in `baton stop --help`. For a changed UUID, try the original port and `baton stop` before retirement.
  After setup releases the lock, call `Controller.startAgent()` only for an installed agent, active profiles and a
  running session. Respect `stopped.json` and explain how to resume with `baton start`.
  Keep `baton status` a snapshot. Check that `--watch` and `-w` select the read-only watcher.
  Reject `apply`, `restore`, `--apply` and positional hardware IDs with a usage error and no display changes.
  Extend `baton/Tests/BatonTests/CommandTests.swift` and `baton/Tests/BatonTests/ControllerTests.swift`.
  In `baton/`, run `swift test` and `swift run baton --help`. Expect passing tests, accurate help and no extra agent.

## 5. Check the existing hardware

- [x] 5.1 After 4.3, get user consent. On each Mac, back up `~/.local/bin/baton`,
  `~/Library/Application Support/local.baton/profile.json` and `~/Library/LaunchAgents/local.baton.plist`.
  Run `chezmoi apply` from the repo root on both Macs to deploy the release from `baton/` through
  `home/.chezmoiscripts/macos/run_after_install-baton.sh.tmpl`.
  Use the existing two open MacBooks and one shared Dell. Check the saved pair before repeating `baton setup` on
  one Mac at a time with the other watcher stopped. Run `baton start` where the agent is not running.
  Switch away and back. Sleep the selected Mac with its lid open, select the other input and wake the first Mac.
  Expect a disconnect without another input change or restart. Repeat with the desktop disabled before sleep and the
  local input selected during sleep. Expect restoration. For each wake, record the delay and recovery state before
  moving the joystick. Unplug and reconnect, then run `baton stop` on each Mac.
  Compare `baton status` with `aspace list` after each step. Expect both built-in screens usable, only the selected
  Mac using the shared desktop after confirmation, and no unresolved recovery after restore with cables connected.
  Record results without IDs in `openspec/changes/support-multiple-shared-displays/tasks.md`. Mark extra displays
  and inputs as simulated. No additional hardware is required.

### Hardware results

These checks used the CLI before the command rename.

- Both open MacBooks used the saved inputs. Switching the Dell both ways left only the selected Mac using it.
  Both built-in screens stayed active. `baton status` agreed with `aspace list`.
- After switching away during sleep, the waking Mac dropped the Dell and reported `disabled/watch`.
  After switching back during sleep, it restored the Dell and reported `none`.
  Both changes were fast by user observation at the 10-second checks. We did not time them precisely.
- After a same-port cable reconnect, the selected Mac showed the Dell online with no recovery. The watcher stayed up.
- After `baton restore` on each Mac, both sessions were paused. Both showed the Dell online with no recovery.
- The first setup update stopped when the input command failed during the return test. Baton restored the desktop,
  kept the profile inactive and cleared recovery. The patched build retries within the same 60-second window.
- Repeat setup passed on this Mac with the patched build. The saved input pair matched the original pair.
  Both screens were online, recovery was clear and switching stayed paused.
- On the other Mac, setup refused to run while the controller was busy. After `baton restore`, setup retried a
  failed input read and completed in 37 seconds. After resume, the controller was running, the profile was active,
  both screens were online and recovery was clear.
- Extra displays and inputs were simulated in the Swift tests.

The user confirmed the other Mac's backup and deployment via `chezmoi apply` on both Macs.
This Mac's backup and installed release were verified locally.
