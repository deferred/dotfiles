# Tasks

## 1. Build the independent package

- [x] 1.1 Start in `universal-control/` with no prerequisites. Add `Package.swift`, `Package.resolved`, Swift 6
  targets `UniversalControl`, `UniversalControlCore`, `UniversalControlReceiver`, C17 target `UniversalControlHandoff`
  and Swift Testing. Link ArgumentParser only to the CLI. Keep `.build/` local and ignored. Expose `universal-control`,
  `universal-control-receiver` and `universal-control-handoff`. Run `swift build` there and verify all three products.
- [x] 1.2 After 1.1, add `Sources/UniversalControl/CLI.swift` and `Tests/` in `universal-control/`.
  Define `help [command]`, `--help`, `-h` and typed direction and component arguments. Add help with each handler.
  Run `swift test` in `universal-control/`. For known commands, help must exit zero without checking other arguments
  or running the handler. Missing, extra or invalid inputs must exit 64 without echoing raw values.
- [x] 1.3 After 1.1, implement the C17 helper in `universal-control/Sources/UniversalControlHandoff/main.c`.
  Link CoreGraphics. Implement `serve UID`, client commands including `ready` and `status`, and access to the private
  launchd socket. Test exit codes in `universal-control/Tests/universal_control_handoff_helper_test.c`.
  Run its standalone C harness from `universal-control/` and verify crossings, timeouts and keyboard correction pass.

## 2. Share peer access, arrival and networking

- [x] 2.1 After 1.1, add `RuntimePaths` and `Peer` to `universal-control/Sources/UniversalControlCore/`.
  Pass the runtime root explicitly. Store peers at
  `~/Library/Application Support/universal-control/universal-control-center-{west,east}`.
  Accept a host matching `[a-zA-Z0-9.:%-]+` and 64 hex digits on separate lines. Check parents, owner, regular type,
  mode 0600 and single link before reading. Run `swift test` in `universal-control/` with isolated roots.
  Verify both directions load valid peers and unsafe paths never expose secrets.
- [x] 2.2 After 1.2, implement `Arrival` in `universal-control/Sources/UniversalControlCore/` and `center` in
  `universal-control/Sources/UniversalControl/`. Center with CoreGraphics before and after focus. Bound focus to two
  seconds or the remaining deadline. Decode yabai JSON, map display ID to index and prefer the eligible mouse window.
  Fall back to the first visible root AXWindow with an AX reference on the visible space. Run `swift test` in
  `universal-control/`. Verify empty displays succeed and query or focus failures propagate without moving the pointer.
- [x] 2.3 After 2.1 and 2.2, implement `listen` and `request` in `universal-control/Sources/UniversalControlReceiver/`.
  Use `Peer` and `Arrival`, TCP 49372, a challenge, HMAC request and reply proofs, signed deadlines and action bytes.
  Run `swift test` in `universal-control/`. Verify loopback rejects invalid proofs and expired requests.
  Only authenticated arrival can trigger focus.
- [x] 2.4 After 1.2 and 2.3, implement `ping west|east|all` in `universal-control/Sources/UniversalControl/`.
  Launch `universal-control-receiver.app` via LaunchServices with a private unique receipt and a five-second deadline.
  Share the launcher with `doctor` and `move`. Run `swift test` in `universal-control/`. Verify stale receipts fail,
  all configured peers get checked and missing or failed targets return nonzero without focus changes.

## 3. Package and control the runtime

- [x] 3.1 After 1.3 and 2.3, add `universal-control/build-release.sh` and `universal-control/Info.plist`.
  Stage release products with `swift build -c release`. Give `universal-control-receiver.app` the bundle ID
  `local.universal-control.receiver` and display name Universal Control Receiver. Set `LSUIElement` and
  `NSLocalNetworkUsageDescription`. Sign the app ad hoc, verify the signature and archive it with `ditto`.
  Run `./build-release.sh` in an isolated copy of `universal-control/`. Verify `dist/` contains only
  `universal-control`, `universal-control-handoff` and the app archive. Run `codesign --verify --strict` on the
  unpacked app and expect success.
- [x] 3.2 After 1.3 and 2.4, implement `status`, `peers` and `doctor` in `universal-control/Sources/UniversalControl/`.
  Limit the inventory to the receiver, handoff daemon, client, socket, launchd plists and peer files.
  Check job arguments, the receiver PID listening on TCP 49372, handoff `ready` and pointer `status`.
  Report unknown pointer state when unavailable. List each edge's host or absence. Flag unsafe files without reading
  them and exit nonzero from `peers` after listing valid hosts. Use the `ping` launcher for authenticated checks
  in `doctor`.
  Add diagnostic cases in `universal-control/Tests/LifecycleTests.swift`. Run `swift test` in `universal-control/`.
  Verify `doctor` passes for an absent runtime or a healthy unpaired install and reports all concurrent faults.
  Check that `status` distinguishes stopped, absent and unpaired states. Neither `status` nor `peers` may elevate,
  use the network, change focus or repair the installation.
- [x] 3.3 After 3.2, implement `start|stop|restart [handoff|receiver]` in `universal-control/Sources/UniversalControl/`.
  Default to both services. Lock mutations per user. Before changes, verify every selected job identity:
  `gui/$UID/local.universal-control.receiver` and, when selected, `system/local.universal-control.handoff`.
  Obtain required system authorization before selected system changes. Use fixed command paths
  and argument arrays. Boot out the receiver first, confirm exits and bootstrap handoff first. Preserve binaries,
  plists and keys. Skip an unpaired receiver and report why. Run `swift test` in `universal-control/` with fake
  launchd and sudo. Verify repeated stops succeed, exits are confirmed and `restart receiver` needs no sudo.
  Check handoff `ready` and receiver listener ownership. Report failures by service and suggest `install` for
  missing components.
- [x] 3.4 After 3.1 and 3.3, add `install` in `universal-control/Sources/UniversalControl/`. Resolve release files
  beside the real CLI, even through a symlink. Run as the login user. Before changes, verify the unpacked app's
  signature, console UID, target paths and job identities. Obtain sudo approval for fixed system operations only.
  Configure `serve UID` in the handoff daemon plist and give the console user a 0600 launchd socket.
  Use one handoff build for the root helper and private client. Install the client and `universal-control-receiver.app`
  under `~/Library/Application Support/universal-control/`. Update the app in place and preserve pairings.
  Create the receiver login plist with `listen` only for valid peers. Run `swift test` in `universal-control/`.
  Verify handoff is ready on a clean install and both services start on offline paired installs and partial repairs
  with a valid peer. Check symlink invocation works and unsafe targets or denied authorization leave services and
  files intact.
- [x] 3.5 After 3.3, implement `unpair west|east|all` and `uninstall` in `universal-control/Sources/UniversalControl/`.
  Under the per-user lock, check path safety, ownership and service identity before changes. Reject ambiguous
  selective removal of a shared key. Confirm job exit before clearing keys and moving files to Trash.
  On `unpair`, reload remaining peers or remove the login entry after the last peer. On `uninstall`, preserve the
  release, `~/.local/bin/universal-control` link and unrelated files. Run `swift test` in `universal-control/`.
  Verify cleanup can resume after interruption, repeated removal is safe and foreign jobs remain untouched.

## 4. Configure and operate the application

- [x] 4.1 After 2.1 and 3.4, implement `keygen <file>` and `pair west|east <host> [--key-file <file>]` in
  `universal-control/Sources/UniversalControl/`. Generate 32 random bytes with CryptoKit. Use exclusive creation to
  write 64 hex digits to a 0600 file. Accept a private key file or hidden terminal input. Under the mutation lock,
  validate both edges, reject cross-edge key reuse, confirm replacement and stage the change before stopping the
  receiver. Save only the selected edge atomically. Create the login plist on first pairing, start the receiver and
  verify its listener. Tell the user to pair the opposite edge on the other Mac with the same key.
  Run `swift test` in `universal-control/`. Verify offline setup succeeds, declining replacement leaves both mappings
  and the receiver intact, and rotation invalidates the old key. On reload failure, expect a nonzero exit, the saved
  mapping and a recovery command (`restart receiver` or `install`). Check output and discarded files for key leaks.
- [x] 4.2 After 4.1, implement `swap` in `universal-control/Sources/UniversalControl/`. Validate both mappings under
  the mutation lock. Rename a single edge or atomically exchange two in the same directory with `renameatx_np` and
  `RENAME_SWAP`. Refresh the receiver and explain how to update reciprocal edges. Run `swift test` in
  `universal-control/`. Verify host and key stay together, unsafe inputs cause no changes and swapping twice
  restores both edges.
- [x] 4.3 After 3.3, add service events under subsystem `local.universal-control` to the receiver and C helper in
  `universal-control/Sources/`. Add CLI `logs` for the last ten minutes and `logs --follow` using the same filter.
  Run `swift test` in `universal-control/`. Verify both queries exclude unrelated events and no event contains key data.
- [x] 4.4 After 1.3, 2.2 and 2.4, implement `move west|east` in `universal-control/Sources/UniversalControl/`.
  Lock for up to five seconds before reading pointer state. Prefer local displays, stage on the current display,
  route return trips, treat the handoff helper's exit 2 boundary result as a successful public no-op, and transfer
  the keyboard even if arrival fails. Run `swift test`
  in `universal-control/`. Verify moves serialize, malformed yabai replies differ from absent neighbors, local focus
  works without the handoff client and keyboard correction still runs after an arrival failure.

## 5. Deploy and verify on macOS

- [x] 5.1 After 3.4, 3.5 and 4.1–4.4, add `home/.chezmoiscripts/macos/run_before_install_universal-control.sh.tmpl`.
  Run after `install_packages.sh` only for the live macOS home.
  Hash `universal-control/` inputs by path and contents: `Package.swift`, `Package.resolved`, `build-release.sh`,
  bundle inputs and sources. Exclude build output. Before installation, reject unrelated files, foreign links,
  unexpected archives and release directories without the managed marker. Stage verified `dist/` under
  `~/.local/libexec/universal-control/`. Run the staged CLI's `install` before saving the digest and activating the
  release. Create or reuse the managed link at `~/.local/bin/universal-control`. Restore the active release if
  activation fails. If services may have changed, warn the user and explain how to retry.
  Add `spec/universal_control_deployment_spec.sh`. Run `shellspec spec/universal_control_deployment_spec.sh` at repo
  root. Verify alternate destinations and unchanged inputs skip deployment even with no runtime. Source changes must
  deploy once and failed builds must preserve the active release and running services.
- [x] 5.2 After 5.1, set both nonrepeating bindings in
  `home/private_dot_config/private_karabiner/private_karabiner.json` to `"$HOME/.local/bin/universal-control" move west`
  and `"$HOME/.local/bin/universal-control" move east`. Run `shellspec` and
  `swift test --package-path universal-control` at repo root. Verify both suites pass.
- [x] 5.3 After 5.2, build `universal-control/` outside the checkout. Deploy with chezmoi on a fresh Mac.
  Pair opposite edges on two test Macs. From a different directory verify `doctor`, `ping all`,
  `logs --follow` during a receiver restart, both shortcuts, `move` and return focus. On the test setup run `uninstall`,
  `status` and offline `install` from the copied release. Expect no restored keys. Pair opposite edges and verify
  authenticated navigation again. Record results in the change handoff.
- [x] 5.4 After 5.1, verify `restart receiver`, invalid service targets and local `center` with isolated fixtures.
  Check first install, repair, foreign jobs and unexpected release contents. At repo root run `shellspec`,
  `swift test --package-path universal-control` and `openspec validate build-standalone-universal-control --strict`.
  Run `./build-release.sh` in `universal-control/` and verify the receiver signature.
