# Tasks

## 1. Privileged Handoff Helper

- [x] 1.1 Refactor `home/private_dot_config/private_karabiner/private_uc-handoff.c` so `sweep`, `serve_request`,
  `control_request`, and `main` expose only `west` and `east` movement commands that snapshot the initial
  `pointer_remote` state and succeed when it toggles. Return exit status 2 when an initially remote move reaches its
  timeout, keep an initially local timeout as an error, retain `ready`, `status`, `stage-west`, `stage-east`,
  `focus-local`, and `focus-remote`, and remove marker, probe-button, `cross-east`, `return-west`, and local `center`
  commands. Simplify `focus_keyboard` to fixed button 8 while preserving its state checks. From the repository root,
  verify `/usr/bin/xcrun clang -std=c17 -Wall -Wextra -Werror -fsyntax-only -framework CoreGraphics
  home/private_dot_config/private_karabiner/private_uc-handoff.c` exits 0. Use the link-free syntax check without
  `-framework CoreGraphics`, because `-fsyntax-only` does not link frameworks.
- [x] 1.2 Update `home/private_dot_config/private_karabiner/executable_install-uc-handoff.sh` after task 1.1 so its
  messages and installation apply to any participating Mac, the installed daemon and client use the same helper path,
  readiness is still checked before success, and the one-time legacy sudoers neutralization remains without any runtime
  sudo fallback. From the repository root, verify `bash -n
  home/private_dot_config/private_karabiner/executable_install-uc-handoff.sh` exits 0.

## 2. Shared Arrival And Peer Receiver

- [ ] 2.1 Refactor `home/private_dot_config/private_karabiner/private_uc-center.swift` so one `arrive()` path finds the
  active display containing the pointer, centers the pointer, and runs
  `home/private_dot_config/private_karabiner/executable_uc-focus-display.sh` through its deployed
  `uc-focus-display.sh` name with that display ID. Add local CLI command `arrive`, call the same path for authenticated
  network action 1, keep `ping`, `send`, `listen`, challenge/HMAC authentication, and agent plist generation, and use a
  two-second request timeout for the focus process. From the repository root, verify `/usr/bin/swiftc -swift-version 6
  -warnings-as-errors -typecheck home/private_dot_config/private_karabiner/private_uc-center.swift` exits 0.
- [ ] 2.2 Keep `home/private_dot_config/private_karabiner/executable_uc-focus-display.sh` as the arrival window policy:
  validate its display ID, focus an eligible window under the centered pointer, otherwise focus the first eligible
  visible window on that display, and return success when no eligible window exists. Add
  `spec/uc_focus_display_spec.sh` with fake `yabai` responses for all three cases. From the repository root, verify
  `bash -n home/private_dot_config/private_karabiner/executable_uc-focus-display.sh` and
  `shellspec spec/uc_focus_display_spec.sh` both exit 0.
- [ ] 2.3 Update `home/private_dot_config/private_karabiner/executable_install-uc-center.sh` after task 2.1 so every
  participating Mac can install the receiver, directional peer files still contain one hostname and one 64-hex pair
  key, and the key is written to its final mode-0600 file without placing a second copy in the trashed build staging
  directory. Preserve receiver rebuilds with no arguments and plist validation. From the repository root, verify
  `bash -n home/private_dot_config/private_karabiner/executable_install-uc-center.sh` exits 0.

## 3. Navigation Coordinator And Bindings

- [ ] 3.1 Rewrite `home/private_dot_config/private_karabiner/executable_uc-handoff.sh` after tasks 1.1 and 2.1 around one
  `west|east` state machine. When `uc-handoff-client status` is local, focus an available Yabai display first; treat only
  `could not locate a westward display.` or `could not locate a eastward display.` as an outer edge; require the matching
  `uc-center-DIRECTION` peer file; stage the current display; move through Universal Control; call `uc-center send
  DIRECTION`; and always call `focus-remote`. When status is remote, move in the requested direction, treat helper exit 2
  as a clean outer boundary, and after a successful return call `uc-center arrive` and `focus-local`. Capture arrival and
  keyboard failures separately so one cannot skip the other, remove marker and unpaired-west branches, and remove the
  broken sudo helper fallback. From the repository root, verify `bash -n
  home/private_dot_config/private_karabiner/executable_uc-handoff.sh` exits 0.
- [ ] 3.2 Add `spec/uc_handoff_spec.sh` after task 3.1 with stubbed `yabai`, `uc-handoff-client`, and `uc-center` commands.
  Cover local west/east display focus, several local displays through repeated calls, a configured outbound edge, no peer
  at an outer edge, non-neighbor Yabai failure, outbound timeout, remote return, remote boundary exit 2, arrival failure
  followed by keyboard transfer, and keyboard failure after successful arrival. From the repository root, verify
  `shellspec spec/uc_handoff_spec.sh` exits 0 with all examples passing.
- [ ] 3.3 Keep the two production manipulators in
  `home/private_dot_config/private_karabiner/private_karabiner.json` pointed at `uc-handoff.sh west|east`, remove its
  Universal Control Mouse Keys test rule, and remove the direct `ctrl + alt - r/d` display bindings from
  `home/private_dot_config/skhd/skhdrc` so no path bypasses the coordinator. From the repository root, verify
  `jq empty home/private_dot_config/private_karabiner/private_karabiner.json` exits 0 and `rg 'display --focus
  (west|east)' home/private_dot_config/skhd/skhdrc` finds no direct display binding.

## 4. Cleanup And Operator Documentation

- [ ] 4.1 Delete the production-unused
  `home/private_dot_config/private_karabiner/executable_uc-button-search.sh` and
  `home/private_dot_config/private_karabiner/private_uc-observe.c` after task 1.1. Remove `uc-marker-east`,
  `uc-marker-west`, and `uc-keyboard-focus` from `home/.chezmoiignore`, add the generated
  `.config/karabiner/uc-handoff-client`, and keep generated receiver binaries, directional peer files, and the LaunchAgent
  ignored. From the repository root, verify `rg 'uc-marker|uc-keyboard-focus|probe-button|probe-marker|uc-observe'
  home UNIVERSAL-CONTROL.md` returns no matches.
- [ ] 4.2 Rewrite `UNIVERSAL-CONTROL.md` after tasks 2.3, 3.1, and 4.1 to document identical installation on every Mac,
  reciprocal west/east hostname and pair-key mappings, `uc-center ping` checks, no config change for local display changes,
  remapping when a peer Mac changes sides, local-display precedence, owner-domain routing between two remote Macs,
  automatic keyboard transfer with button 8 only when needed, and partial failures after a completed crossing. Verify the
  documented `Mac 2 | Dell | Mac 1` commands match the installer syntax and `git diff --check -- UNIVERSAL-CONTROL.md`
  exits 0 from the repository root.

## 5. Integration Verification

- [ ] 5.1 After tasks 1.1 through 4.2, run from the repository root: `bash -n
  home/private_dot_config/private_karabiner/executable_*.sh`, `jq empty
  home/private_dot_config/private_karabiner/private_karabiner.json`, `/usr/bin/xcrun clang -std=c17 -Wall -Wextra
  -Werror -fsyntax-only home/private_dot_config/private_karabiner/private_uc-handoff.c`,
  `/usr/bin/swiftc -swift-version 6 -warnings-as-errors -typecheck
  home/private_dot_config/private_karabiner/private_uc-center.swift`, `shellspec spec/uc_handoff_spec.sh
  spec/uc_focus_display_spec.sh`, and `git diff --check`; verify every command exits 0.
- [ ] 5.2 Install both components on the two Macs in the documented `Mac 2 | Dell | Mac 1` layout and verify these
  observable paths: Mac 1 to Dell uses only local display focus; Dell to Mac 2 crosses, centers, focuses a window, and
  accepts typing without a click; Mac 2 to Dell performs the same arrival behavior; an empty arrival display stays
  centered; an unpaired outer edge does not move; and a forced arrival failure still attempts keyboard transfer and
  reports a partial result.
