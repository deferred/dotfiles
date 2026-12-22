# Shared monitor watcher

## Purpose

Keep the Dell desktop available on the USB-C Mac only while the Dell shows that Mac's input.

## ADDED Requirements

### Requirement: Preview by default

The watcher SHALL report each input reading and decision. It MUST leave display settings alone unless `--apply` is set.

#### Scenario: Preview a switch

- **WHEN** the user switches from USB-C to DisplayPort in preview mode
- **THEN** the watcher reports the proposed disconnect and leaves the Dell enabled

### Requirement: Follow confirmed input changes

In apply mode the watcher SHALL act only after two consecutive matching reads of USB-C or DisplayPort.
It MUST change only the verified Dell's local desktop state and only when needed. It MUST never select an input.

#### Scenario: Switch away and back

- **WHEN** two readings confirm DisplayPort and the built-in screen is active
- **THEN** the Mac removes the Dell desktop once
- **WHEN** two readings confirm USB-C while the Dell desktop is absent
- **THEN** the Mac restores the Dell desktop once

#### Scenario: Uncertain input

- **WHEN** a read fails or reports another value between two DisplayPort readings
- **THEN** the watcher leaves the desktop unchanged and requires a fresh pair of matching reads

#### Scenario: Unsafe disconnect

- **WHEN** the watcher cannot verify the Dell or the built-in screen is inactive
- **THEN** it refuses to disconnect any display and reports why
