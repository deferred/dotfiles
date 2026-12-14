# Tasks

## 1. Privileged Handoff Helper

- [x] 1.1 Implement `home/private_dot_config/private_karabiner/private_universal-control-handoff.c` so `sweep`, `serve_request`,
  `control_request`, and `main` expose only `west` and `east` movement commands that snapshot the initial
  `pointer_remote` state and succeed when it toggles. Return exit status 2 when an initially remote move reaches its
  timeout, treat an initially local timeout as an error, provide `ready`, `status`, `stage-west`, `stage-east`,
  `focus-local`, and `focus-remote`, and omit marker, probe-button, `cross-east`, `return-west`, and local `center`
  commands. Implement `focus_keyboard` with fixed button 8 while preserving its state checks. From the repository root,
  verify `/usr/bin/xcrun clang -std=c17 -Wall -Wextra -Werror -fsyntax-only
  home/private_dot_config/private_karabiner/private_universal-control-handoff.c` exits 0.
- [x] 1.2 Implement `home/private_dot_config/private_karabiner/executable_install-universal-control-handoff.sh` after task 1.1 so its
  messages and installation apply to any participating Mac, the installed daemon and client use the same compiled helper
  implementation, readiness is checked before success, and the script performs one-time legacy sudoers neutralization
  without any runtime sudo fallback. From the repository root, verify `bash -n
  home/private_dot_config/private_karabiner/executable_install-universal-control-handoff.sh` exits 0.

## 2. Shared Arrival And Peer Receiver

- [x] 2.1 Implement `home/private_dot_config/private_karabiner/private_universal-control-center.swift` so one `arrive()` path finds the
  active display containing the pointer, centers the pointer, and runs
  `home/private_dot_config/private_karabiner/executable_universal-control-focus-display.sh` through its deployed
  `universal-control-focus-display.sh` name with that display ID. Add local CLI command `arrive`, call the same path for authenticated
  network action 1, keep `ping`, `send`, `listen`, challenge/HMAC authentication, and agent plist generation, and use a
  two-second request timeout for the focus process. From the repository root, verify `/usr/bin/swiftc -swift-version 6
  -warnings-as-errors -typecheck home/private_dot_config/private_karabiner/private_universal-control-center.swift` exits 0.
- [x] 2.2 Implement `home/private_dot_config/private_karabiner/executable_universal-control-focus-display.sh` as the arrival window
  policy: validate its display ID, focus an eligible window under the centered pointer, otherwise focus the first eligible
  visible window on that display, and return success when no eligible window exists. Add
  `spec/universal_control_focus_display_spec.sh` with fake `yabai` responses for all three cases. From the repository root, verify
  `bash -n home/private_dot_config/private_karabiner/executable_universal-control-focus-display.sh` and
  `shellspec spec/universal_control_focus_display_spec.sh` both exit 0.
- [x] 2.3 Implement `home/private_dot_config/private_karabiner/executable_install-universal-control-center.sh` after task 2.1 so every
  participating Mac can install the receiver, directional peer files contain one hostname and one 64-hex pair
  key, and the key is written to its final mode-0600 file without placing a second copy in the trashed build staging
  directory. Support receiver rebuilds with no arguments and plist validation. From the repository root, verify
  `bash -n home/private_dot_config/private_karabiner/executable_install-universal-control-center.sh` exits 0.

## 3. Keyboard Navigation Coordinator And Bindings

- [x] 3.1 Implement `home/private_dot_config/private_karabiner/executable_universal-control-handoff.sh` after tasks 1.1 and 2.1 as the
  single state machine called by the west/east keyboard actions. When `universal-control-handoff-client status` is local, focus an
  available Yabai display first; treat only `could not locate a westward display.` or `could not locate a eastward
  display.` as an outer edge; require the matching `universal-control-center-DIRECTION` peer file; stage the current display; move
  through Universal Control; call `universal-control-center send DIRECTION`; and always call `focus-remote`. When status is remote, move
  in the requested direction, treat helper exit 2 as a clean outer boundary, and after a successful return call
  `universal-control-center arrive` and `focus-local`. Capture arrival and keyboard failures separately so one cannot skip the other,
  remove marker and unpaired-west branches, and remove the broken sudo helper fallback. From the repository root, verify
  `bash -n
  home/private_dot_config/private_karabiner/executable_universal-control-handoff.sh` exits 0.
- [x] 3.2 Add `spec/universal_control_handoff_spec.sh` after task 3.1 with stubbed `yabai`, `universal-control-handoff-client`, and `universal-control-center` commands.
  Cover local west/east display focus, several local displays through repeated calls, a configured outbound edge, no peer
  at an outer edge, non-neighbor Yabai failure, outbound timeout, remote return, remote boundary exit 2, arrival failure
  followed by keyboard transfer, and keyboard failure after successful arrival. From the repository root, verify
  `shellspec spec/universal_control_handoff_spec.sh` exits 0 with all examples passing.
- [x] 3.3 Configure the two production Karabiner keyboard manipulators in
  `home/private_dot_config/private_karabiner/private_karabiner.json` so the west and east shortcuts invoke
  `universal-control-handoff.sh west|east` (Ctrl+Option+R and Ctrl+Option+D in the Colemak profile), remove the Universal Control Mouse
  Keys test rule, and remove the direct `ctrl + alt - r/d` display bindings from
  `home/private_dot_config/skhd/skhdrc` so no path bypasses the coordinator. From the repository root, verify
  `jq empty home/private_dot_config/private_karabiner/private_karabiner.json` exits 0 and `rg 'display --focus
  (west|east)' home/private_dot_config/skhd/skhdrc` finds no direct display binding.

## 4. Cleanup And Operator Documentation

- [x] 4.1 Remove the production-unused
  `home/private_dot_config/private_karabiner/executable_universal-control-button-search.sh` and
  `home/private_dot_config/private_karabiner/private_universal-control-observe.c` after task 1.1. Remove `universal-control-marker-east`,
  `universal-control-marker-west`, and `universal-control-keyboard-focus` from `home/.chezmoiignore`, add the generated
  `.config/karabiner/universal-control-handoff-client`, and keep the generated receiver app, directional peer files, and the LaunchAgent
  ignored. From the repository root, verify `rg
  'universal-control-marker|universal-control-keyboard-focus|probe-button|probe-marker|universal-control-observe'
  home` returns no matches.
- [x] 4.2 After tasks 2.3, 3.1, and 4.1, document setup and recovery in `design.md`.
  Check the `Mac 2 | Dell | Mac 1` example against the installer syntax. Verify that the navigation spec covers
  local display precedence, reciprocal pairing, owner-domain routing, keyboard transfer, and partial failures.

## 5. Integration Verification

- [x] 5.1 After tasks 1.1 through 4.2, run from the repository root: `bash -n
  home/private_dot_config/private_karabiner/executable_*.sh`, `jq empty
  home/private_dot_config/private_karabiner/private_karabiner.json`, `/usr/bin/xcrun clang -std=c17 -Wall -Wextra
  -Werror -fsyntax-only home/private_dot_config/private_karabiner/private_universal-control-handoff.c`,
  `/usr/bin/swiftc -swift-version 6 -warnings-as-errors -typecheck
  home/private_dot_config/private_karabiner/private_universal-control-center.swift`, `shellspec spec/universal_control_handoff_spec.sh
  spec/universal_control_focus_display_spec.sh`, and `git diff --check`; verify every command exits 0.
- [x] 5.2 Install both components on the two Macs in the documented `Mac 2 | Dell | Mac 1` layout and invoke the
  configured west/east keyboard actions to verify these observable paths: Mac 1 to Dell uses only local display focus;
  Dell to Mac 2 crosses, centers, focuses a window, and accepts typing without a click; Mac 2 to Dell performs the same
  arrival behavior; an empty arrival display stays centered; an unpaired outer edge does not move; and a forced arrival
  failure still attempts keyboard transfer and reports a partial result.
