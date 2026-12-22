# shared-monitor-watcher Specification

## Purpose

Keep the shared desktop available on each Mac only while the monitor shows that Mac's input.

## Requirements

### Requirement: Preview by default

The watcher SHALL report each input reading and decision. It MUST leave display settings alone unless `--apply` is set.

#### Scenario: Preview a switch

- **WHEN** the user switches away from this Mac in preview mode
- **THEN** the watcher reports the proposed disconnect and leaves the Dell enabled

### Requirement: Follow confirmed input changes

In apply mode the watcher SHALL act only after two identical readings identify both the local and selected inputs.
It MUST change only the verified Dell's local desktop state and only when needed. It MUST never select an input.

#### Scenario: Switch away and back

- **WHEN** the Dell shows the other Mac's input for two consecutive readings and the built-in screen is active
- **THEN** the Mac removes the Dell desktop once
- **WHEN** two consecutive readings confirm this Mac's input while the Dell desktop is absent
- **THEN** the Mac restores the Dell desktop once

#### Scenario: Uncertain input

- **WHEN** a read fails or reports another value between two matching readings
- **THEN** the watcher leaves the desktop unchanged and requires a fresh pair of matching reads

#### Scenario: Unsafe disconnect

- **WHEN** the watcher cannot verify the Dell or the built-in screen is inactive
- **THEN** it refuses to disconnect any display and reports why
