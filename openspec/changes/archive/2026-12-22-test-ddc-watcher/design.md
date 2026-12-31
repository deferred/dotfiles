# Design

## Context

Yabai already moves windows on display changes. The test depends on reading the Dell while macOS stops driving it.

## Goals / Non-Goals

Test each Mac with the lid open. Leave window placement to Yabai.

## Decisions

- Run one foreground Bash script. Poll `m1ddc --read-wait 100 display "serial=$serial" get input` every two seconds.
  The serial selector can reach displays missing from the macOS list. A display index cannot.
- Log the raw reading and desired desktop state. The P2725QE reports the local port first and the selected port second.
  Enable on `6939` (`0x1B1B`) or `3855` (`0x0F0F`). Disable on `6927` (`0x1B0F`) or `3867` (`0x0F1B`).
  Require two identical readings. Ignore all other values, including `27` and `15`, which omit the local port.
- Use `aspace` with the local Dell UUID. Check its current state before acting and verify the result after each change.
- Use preview mode for the probe. The user sets each test state and checks 20 readings after the input settles.

| Dell input | Dell desktop on USB-C Mac | Expected result |
| --- | --- | --- |
| USB-C | On | 20/20 reads of `6939` |
| DisplayPort | On | 20/20 reads of `6927` |
| DisplayPort | Off | Record only |
| USB-C | Off | 20/20 reads of `6939` |

## Risks / Trade-offs

- DisplayPort has no source → If the Dell cannot hold that selection, mark the test inconclusive and pause.
- A required row fails → Stop before `--apply`. A failed read cannot prove an input change.
- Reconnect fails → Stop with Ctrl-C and run `aspace enable "$uuid"` from the built-in screen.
