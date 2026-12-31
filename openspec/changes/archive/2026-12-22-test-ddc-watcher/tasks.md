# Tasks

## 1. Probe the USB-C Mac

- [x] 1.1 With DDC/CI on and Auto Select off, run `m1ddc display list all detailed` and `aspace list`.
  Confirm one P2725QE, note its serial and local UUID, and check that the built-in screen is active.
- [x] 1.2 Add `home/private_dot_config/yabai/executable_shared-monitor-watch.sh`. From the repo root, run it
  with Bash and the serial and UUID from 1.1. Verify it logs reads and decisions every two seconds without changes.
- [x] 1.3 Run 1.2 on the built-in screen. Require 20/20 correct reads on USB-C (`27`) and DP (`15`) with Dell enabled.
  If both pass, manually disable only the Dell with `aspace disable "$uuid"` on DP. Record reads, then select USB-C.
  Require 20/20 reads of `27` while disabled. Restore with `aspace enable "$uuid"`. Stop if any required check fails.

## 2. Test automatic switching

- [x] 2.1 After 1.3 passes, add `--apply` to `home/private_dot_config/yabai/executable_shared-monitor-watch.sh`.
  Require two matching reads, skip redundant actions and check the result. Add `spec/shared_monitor_watch_spec.sh`.
  Run `shellspec spec/shared_monitor_watch_spec.sh` from the repo root. Verify `15` disables and `27` enables once.
  Check preview, failed or unknown reads, a wrong UUID and an inactive built-in screen prevent unsafe changes.
- [x] 2.2 Run the script from 2.1 with `--apply` for five USB-C → DP → USB-C cycles using the joystick.
  Check `yabai -m query --displays` shows two → one → two displays. Windows must stay reachable without recovery.

## USB-C test results

All four probe states returned 20/20 correct readings. Each of five live round trips showed two → one → two displays.
The watcher ignored four failed reads during switches. The user confirmed windows stayed reachable without recovery.
