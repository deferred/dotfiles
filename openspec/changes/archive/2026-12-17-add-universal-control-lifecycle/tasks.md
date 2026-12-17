# Tasks

## 1. Command and diagnostics

- [x] 1.1 Create `home/dot_local/bin/executable_universal-control` for macOS Bash. Add `.local/bin/universal-control`
  to the non-Darwin block in `home/.chezmoiignore`. Accept `doctor`, `unpair west|east|all` and `uninstall` only.
  Print usage and exit 64 before any action for bad input. Create `spec/universal_control_lifecycle_spec.sh` with
  isolated homes and stubs for jobs, network, sudo and Trash. From repo root run
  `shellspec spec/universal_control_lifecycle_spec.sh`. Expect invalid calls to leave fixtures untouched.
- [x] 1.2 In `home/dot_local/bin/executable_universal-control`, give 1.1's dispatcher one exact inventory:
  - `gui/$UID/local.universal-control-center` and `~/Library/LaunchAgents/local.universal-control-center.plist`.
  - `system/local.universal-control-handoff` and `/Library/LaunchDaemons/local.universal-control-handoff.plist`.
  - `/Library/PrivilegedHelperTools/local.universal-control-handoff`, `/private/etc/sudoers.d/universal-control-handoff`
    and `/private/var/run/local.universal-control-handoff.sock` (the plist uses `/var/run` for the same socket).
  - `universal-control-center.app`, `universal-control-handoff-client` and `universal-control-center-{west,east}`
    under `~/Library/Application Support/universal-control`. Exclude managed files under `~/.config/karabiner`.
  - Test in `spec/universal_control_lifecycle_spec.sh`. From repo root, run
    `shellspec spec/universal_control_lifecycle_spec.sh`. Expect exact matches only, even with similar names nearby.
- [x] 1.3 Use 1.2's inventory for `doctor` in `home/dot_local/bin/executable_universal-control`. Check job targets
  and `universal-control-handoff-client ready`. Expect the receiver job, plist and TCP 49372 listener only when paired.
  Check user ownership and mode 0600 before running the installed receiver's `validate <edge>` for west and east.
  Skip unsafe files. For each valid edge, run `~/.config/karabiner/universal-control-center ping <edge>` with
  `UNIVERSAL_CONTROL_CENTER_TIMEOUT=5`. Never print keys, trigger arrival or change configuration, focus or the pointer.
  Report all failures and next steps. Name the missing component's installer. A timeout cannot prove a Local Network
  denial. Extend `spec/universal_control_lifecycle_spec.sh` and run `shellspec spec/universal_control_lifecycle_spec.sh`
  from repo root. Expect distinct zero-exit reports for
  clean absence, healthy unpaired and healthy paired states. Expect nonzero and all findings for partial installs,
  stale jobs, unsafe or invalid keys and failed pings, including simultaneous failures.

## 2. Local unpairing

- [x] 2.1 In `home/dot_local/bin/executable_universal-control`, preflight cleanup against 1.2's inventory as the
  non-root owner of `/dev/console`. Check path components, types, ownership and job identity before changes.
  Reject symlinks, multiply linked keys and foreign jobs using the selected labels. Match any receiver job or plist
  to `universal-control-center.app/Contents/MacOS/universal-control-center listen` under the runtime directory.
  Provide a shared operation to clear selected key files before Trash. Test unsafe parents, foreign jobs and missing
  files in `spec/universal_control_lifecycle_spec.sh`. Run `shellspec spec/universal_control_lifecycle_spec.sh`
  from repo root. Expect nonzero and no changes on conflicts, success for missing targets alone and no secrets
  in output or trashed files.
- [x] 2.2 Use 2.1's checks in `home/dot_local/bin/executable_universal-control` for `west`, `east` and `all`.
  If both edges share a key (compare the 64 hex digits without regard to case), reject selective removal before
  changes and suggest key rotation or `all`. Stop `gui/$UID/local.universal-control-center` and confirm exit before
  clearing and trashing `~/Library/Application Support/universal-control/universal-control-center-<edge>`.
  For `all`, clear both files even if they share a key. Run the installed receiver's `validate <edge>` for each
  remaining peer. Bootstrap the agent from `~/Library/LaunchAgents/local.universal-control-center.plist` if any
  peer is valid. Otherwise retire the plist. Report validation tool or restart failures and exit nonzero.
  Keep the handoff helper and skip the installer. Leave reciprocal cleanup to the user on the other Mac.
  Test shared keys, restart failures and successful removal in `spec/universal_control_lifecycle_spec.sh`.
  From repo root, run `shellspec spec/universal_control_lifecycle_spec.sh`. Expect the receiver to reject the removed
  key and accept a distinct valid peer without another login or reboot.
  Removing the last valid peer or using `all` must leave no receiver job or plist. Repeating a successful unpair
  must exit zero without recreating resources.

## 3. One-time uninstall

- [x] 3.1 In `home/dot_local/bin/executable_universal-control`, apply 2.1's checks to 1.2's uninstall inventory.
  Match `system/local.universal-control-handoff` and its plist to
  `/Library/PrivilegedHelperTools/local.universal-control-handoff serve $UID` for the console user. At
  `/private/etc/sudoers.d/universal-control-handoff`, accept only the following comment with one trailing newline:
  `# replaced by the local.universal-control-handoff launchd service`. Reject any other content before making changes.
  Use sudo only for fixed system operations. Unload `gui/$UID/local.universal-control-center` and
  `system/local.universal-control-handoff` if present. Confirm both have stopped before touching files.
  Test sudo denial, UID mismatch, custom policy and stop failure in `spec/universal_control_lifecycle_spec.sh`.
  From repo root, run `shellspec spec/universal_control_lifecycle_spec.sh`. Expect nonzero with remaining paths
  and intact job files.
- [x] 3.2 After 3.1's shutdown in `home/dot_local/bin/executable_universal-control`, clear all keys before Trash (2.1).
  Under `~/Library/Application Support/universal-control`, trash the verified
  `universal-control-center.app/Contents/MacOS/universal-control-center` before its bundle. Trash the client,
  both plists, helper, socket and sudoers file verified in 3.1 if present. Trash the runtime directory only
  if empty. Recheck 1.2's inventory, list leftovers and exit nonzero if any remain. Preserve managed scripts,
  keyboard rules, installer hashes and Apple settings. Write no opt-out marker. Test full and partial installs,
  interrupted cleanup and repeat runs in `spec/universal_control_lifecycle_spec.sh`. From repo root, run
  `shellspec spec/universal_control*_spec.sh`.
  Expect all tests to pass. After retry, 1.3's `doctor` must report clean absence. Unrelated files must survive,
  and repeated uninstall must exit zero without recreating resources.
