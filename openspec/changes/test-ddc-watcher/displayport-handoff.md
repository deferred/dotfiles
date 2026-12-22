# Test the Dell watcher on the DisplayPort Mac

Run these checks on the Mac connected to the Dell P2725QE **via DisplayPort (DP)**, on branch `feat/shared-monitor`.
The completed tasks in `tasks.md` cover only the USB-C Mac. It passed all 80 reads and five live round trips.
Its watcher is now stopped. Test one Mac at a time.

**Do not run the current `--apply` on the DP Mac.** It would disconnect the Dell when you select DP.
Use `--probe` and read `raw=`. Ignore the USB-C-specific `decision=` during these checks.

## 1. Prepare

Keep both Macs awake with lids open. Ask the user to select DP, set DDC/CI on and Auto Select off,
and move the chat and a recovery terminal to the built-in screen. Ask for one joystick change at a time.

The USB-C test used Homebrew `m1ddc` 1.3.4 and the [aspace CLI](https://github.com/asumaran/aspace/releases/tag/v0.4.0).
Put both on `PATH`. From the repo root, run:

```bash
watcher=home/private_dot_config/yabai/executable_shared-monitor-watch.sh
shellspec spec/shared_monitor_watch_spec.sh
m1ddc display list all detailed
m1ddc display list detailed
aspace list
yabai -m query --displays | jq length
```

Set `serial` to the Dell's local `AN Serial` and `uuid` to its local macOS UUID. Keep both out of Git.
Match the same Dell in both tools. Stop if the match is unclear or the built-in screen is off.
Prepare `aspace enable "$uuid"` in the recovery terminal with the variable set there too.

## 2. Check input readings before automation

After each input settles, run `bash "$watcher" --probe "$serial" "$uuid"` once. Each run takes about 45 seconds.
Check `desktop=` against the table. Record raw values and counts for each row.

| Step | User selects | Local Dell desktop | Expected input |
| --- | --- | --- | --- |
| 1 | DP | On | DP, 20/20 |
| 2 | USB-C | On | USB-C, 20/20 |
| 3 | Stay on USB-C | Off | Record only |
| 4 | DP | Off | DP, 20/20 |

On the USB-C Mac, DP returned `6927` (`0x1B0F`) and USB-C returned `6939` (`0x1B1B`).
Plain codes are `15` and `27`. The DP link may differ. Confirm distinct values against the joystick, never guess.

Only after steps 1 and 2 pass, ask the user before disabling the Dell for step 3.
Recheck the built-in screen and Dell identity, then run `aspace disable "$uuid"` once.
Step 4 may show “No signal”. **Restore with `aspace enable "$uuid"` even if a check fails or the user stops.**
Verify two displays return. Stop and report any failed required row, ambiguous code or failed recovery.

## 3. Check live switching after the probe passes

Ask before changing the script. Add a local input option to `watch_dell` and `sample`, keeping USB-C as the default.
For DP, enable on DP and disable on USB-C. Accept only confirmed codes. Keep both safety checks and the two-read rule.
Extend `spec/shared_monitor_watch_spec.sh` for both mappings. Run ShellSpec again and `shellcheck "$watcher"`.

Start on DP with the Dell enabled. Verify the new DP mode in preview first, then run it with `--apply` in the foreground.
Ask the user for five DP → USB-C → DP round trips. Wait for windows to move at each step.
Log `yabai -m query --displays | jq length` after each switch. Expect 2 → 1 → 2 each time, with windows reachable.

Stop the watcher, restore the Dell if needed, and report counts, errors and recovery steps. Leave autostart for later.
