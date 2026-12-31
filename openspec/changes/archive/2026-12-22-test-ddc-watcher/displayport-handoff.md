# Dell watcher: DisplayPort results and test steps

## Results (2026-12-22)

We tested each Mac separately with `m1ddc` 1.3.4 and `aspace` 0.4.0. Each passed all 80 reads and five live round trips.
On the DisplayPort (DP) Mac, Yabai reported 2 → 1 → 2 displays each time. The watcher ignored five failed reads
during switches. We stopped it with both displays active. The user later reported that both watchers worked together.

## Why we kept `m1ddc` and `aspace`

We tried [OpenDisplay v0.11.10][release] as a single replacement on the DP Mac. With the Dell as the main display,
its CLI read each input correctly 20/20 times. The disconnect preview reported `NEEDS CONFIRMATION (targetIsCurrentMain)`.
The actual command returned `noOp` with `confirmation declined`. Yabai still showed two displays.

The [CLI][cli] uses a [default handler][gateway] that declines confirmation. The [menu bar app][app] accepts it.
We need unattended switching with the Dell as the main display, so we stopped there. We could not test offline reads
or reconnection with OpenDisplay. Reconsider it if the CLI supports this layout without a prompt.

[release]: https://github.com/aquitaine/OpenDisplay/releases/tag/v0.11.10
[cli]: https://github.com/aquitaine/OpenDisplay/blob/v0.11.10/Tools/opendisplay/Sources/main.swift#L74-L76
[gateway]: https://github.com/aquitaine/OpenDisplay/blob/v0.11.10/Packages/TopologyCore/Sources/TopologyCore/CommandGateway.swift#L19-L38
[app]: https://github.com/aquitaine/OpenDisplay/blob/v0.11.10/Apps/OpenDisplay/Sources/AppModel.swift#L379-L387

## 1. Prepare

Test one Mac at a time. Keep both Macs awake with lids open. Ask the user to select DP, set DDC/CI on and Auto Select off,
and move the chat and a recovery terminal to the built-in screen. Ask for one joystick change at a time.

On Apple Silicon, `chezmoi apply` installs Homebrew `m1ddc` and the checksum-verified `aspace` release.
Run it first, then confirm both commands are on `PATH`. From the repo root, run:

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

On the DP Mac, DP returned `3855` (`0x0F0F`) and USB-C returned `3867` (`0x0F1B`).
On the USB-C Mac, DP returned `6927` (`0x1B0F`) and USB-C returned `6939` (`0x1B1B`).

Only after steps 1 and 2 pass, ask the user before disabling the Dell for step 3.
Recheck the built-in screen and Dell identity, then run `aspace disable "$uuid"` once.
Step 4 may show “No signal”. **Restore with `aspace enable "$uuid"` even if a check fails or the user stops.**
Verify two displays return. Stop and report any failed required row, ambiguous code or failed recovery.

## 3. Check live switching after the probe passes

Start on DP with the Dell enabled. Both Macs use the same commands with their own local UUIDs.
Preview with `bash "$watcher" "$serial" "$uuid"`. Expect `decision=unchanged` after two DP reads on the DP Mac.
Stop preview with Ctrl-C, then run `bash "$watcher" --apply "$serial" "$uuid"` in the foreground.
Ask the user for five DP → USB-C → DP round trips. Wait for windows to move at each step.
Log `yabai -m query --displays | jq length` after each switch. Expect 2 → 1 → 2 each time, with windows reachable.

Stop the watcher, restore the Dell if needed, and report counts, errors and recovery steps. Leave autostart for later.
