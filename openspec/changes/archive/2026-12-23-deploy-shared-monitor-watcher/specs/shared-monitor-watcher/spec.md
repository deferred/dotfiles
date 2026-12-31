# Baton: shared monitor watcher

## MODIFIED Requirements

### Requirement: Preview by default

`baton` without arguments SHALL report each reading and proposed action without changing displays.
`baton apply` SHALL run the watcher using the saved connection. Neither command needs hardware IDs.

#### Scenario: Preview a switch

- **WHEN** the user switches away from this Mac during preview
- **THEN** the watcher reports the proposed disconnect and leaves the desktop enabled

#### Scenario: Reject old flags

- **WHEN** a caller uses `--apply` or supplies positional hardware IDs
- **THEN** the command exits with a usage error and leaves displays unchanged

### Requirement: Follow confirmed input changes

In `apply` mode the watcher SHALL act only after two consecutive identical readings match a learned value.
It MUST change only the verified monitor's local desktop, only when needed. It MUST never select a monitor input.

#### Scenario: Switch away and back

- **WHEN** two readings confirm the other input and the built-in panel is active
- **THEN** the watcher removes the shared desktop once and verifies the result
- **WHEN** two readings confirm this Mac's input while that desktop is off
- **THEN** it restores the desktop once and verifies the result

#### Scenario: Uncertain input

- **WHEN** a read fails, changes, or reports an unlearned value between two matching readings
- **THEN** the watcher holds the current state and requires a fresh pair

#### Scenario: Unsafe disconnect

- **WHEN** the target is uncertain, the lid is closed or the built-in panel is inactive
- **THEN** the watcher refuses to disconnect any display and reports why

## ADDED Requirements

### Requirement: Discover one shared monitor

`baton setup` SHALL discover external monitors and match each to a local desktop without manual IDs.
It MUST manage only the selected monitor and keep identifiers local to this Mac.

#### Scenario: Choose among monitors

- **WHEN** setup finds several eligible monitors
- **THEN** it asks which one to manage and leaves all others unchanged

#### Scenario: Missing or ambiguous identity

- **WHEN** a monitor has no usable serial, shares one with another display or lacks a unique desktop match
- **THEN** setup reports the problem and refuses to manage that monitor

### Requirement: Learn the connection

Setup SHALL learn distinct, stable readings for this Mac and the other input from user-confirmed selections.
It MUST ask before temporarily disabling the desktop and verify that it can detect the return while disabled.
It MUST restore the desktop before saving a new profile.

#### Scenario: Learn a monitor that reports only the selected input

- **WHEN** the user confirms two distinct readings and the return and restore checks pass
- **THEN** setup saves the mapping for this connection regardless of display name or input encoding

#### Scenario: Failed or interrupted setup

- **WHEN** readings are unreliable, the user cancels or recovery fails
- **THEN** setup attempts to restore any desktop it disabled and keeps the previous profile
- **AND** it reports any remaining recovery action

### Requirement: Run unattended after setup

The watcher SHALL start at login, restart after a crash and allow only one controller per user.
It MUST wait quietly without a usable profile or monitor. Background logs SHALL record changes and errors with bounded size.

#### Scenario: Login before setup or without a cable

- **WHEN** no profile exists or the selected monitor is absent
- **THEN** the watcher waits without changing displays, prompting or repeatedly logging the same condition

#### Scenario: Wake or reconnect

- **WHEN** the Mac wakes or the cable reconnects
- **THEN** the watcher checks the connection again and requires two fresh readings before acting
- **AND** it requests setup if the saved connection no longer matches

#### Scenario: Competing controllers

- **WHEN** a second watcher tries to control the display
- **THEN** only one can make changes

### Requirement: Recover only a watcher-owned disconnect

`baton status` SHALL report setup, monitoring and recovery state without changing displays.
`baton restore` and a controlled stop SHALL restore only a desktop the watcher disabled.
The watcher MUST retain pending recovery across process restarts until it verifies restoration.

#### Scenario: Restart with a disabled desktop

- **WHEN** the watcher restarts after disabling the desktop and can still identify the monitor
- **THEN** it resumes watching for this Mac's input without requiring the desktop to be online first

#### Scenario: Manual recovery

- **WHEN** the user runs `restore` while the other input remains selected
- **THEN** the watcher stops automatic switching and restores its own verified target without immediately disabling it again

#### Scenario: Unrelated or missing desktop

- **WHEN** a desktop is off without a matching watcher record or the target cannot be verified
- **THEN** the watcher leaves it alone and reports the reason
