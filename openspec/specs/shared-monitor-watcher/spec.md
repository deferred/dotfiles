# shared-monitor-watcher Specification

## Purpose

Keep the shared desktop available on each Mac only while the monitor shows that Mac's input.

## Requirements

### Requirement: Show help by default

With no arguments, `baton` SHALL show the same help as `baton --help` and exit successfully.
`baton status` SHALL show a single snapshot. `baton status --watch` and `baton status -w` SHALL show each managed
display's live readings, desktop state, proposed actions and reasons for waiting. Both modes MUST leave displays
and saved state unchanged. `baton start` SHALL resume automatic switching in the background for all eligible displays.

#### Scenario: Get help

- **WHEN** the user runs `baton` without arguments
- **THEN** Baton lists `setup`, `start`, `stop` and `status` with examples and exits without starting a watcher

#### Scenario: Watch a switch

- **WHEN** the user switches away on one display during `baton status --watch` and leaves another on this Mac
- **THEN** Baton reports the proposed disconnect and the unchanged display and leaves both desktops alone
- **AND** Ctrl+C ends the live view without stopping background switching

#### Scenario: Reject old commands and flags

- **WHEN** a caller uses `apply`, `restore`, `--apply` or positional hardware IDs
- **THEN** the command exits with a usage error and leaves displays unchanged

### Requirement: Follow confirmed input changes

To follow an input change, Baton SHALL require two fresh, consecutive readings of the same learned value on that display.
The readings MUST be at most five seconds apart. Baton MUST change only the verified external desktop when needed.
It MUST never select a monitor input or change the built-in screen. Every disable, including setup, MUST require
an open lid and an active built-in screen.

#### Scenario: Switch away and back

- **WHEN** two readings confirm any learned away input and all safety checks pass
- **THEN** Baton disables that desktop once and verifies the result
- **WHEN** two readings confirm the local input while that desktop is off because of Baton
- **THEN** Baton restores the desktop once and verifies the result

#### Scenario: Uncertain input

- **WHEN** a reading fails, changes, reports an unknown value or follows a gap of more than five seconds
- **THEN** Baton leaves that desktop unchanged until a fresh pair matches, even if two different values both mean away

#### Scenario: Unsafe disconnect

- **WHEN** the target is uncertain, the lid is closed or unknown, or the built-in screen is inactive or missing
- **THEN** Baton refuses the disconnect and reports why, even with another active external display

#### Scenario: Independent displays

- **WHEN** one shared display returns to this Mac while another switches away
- **THEN** Baton follows both confirmed selections and leaves any dedicated display alone
- **AND** if the lid closes before the disable, Baton blocks that disable without blocking restoration

### Requirement: Discover one shared monitor

`baton setup` SHALL let the user manage one chosen external display at a time without manual IDs.
It MUST match the display to a unique local desktop, keep identifiers local and preserve other saved connections.

#### Scenario: Choose among monitors

- **WHEN** setup finds several eligible monitors
- **THEN** it asks which one to manage and leaves all others unchanged
- **AND** adding a second monitor keeps the first one under management

#### Scenario: Missing or ambiguous identity

- **WHEN** a monitor has no usable serial, shares one with another display or lacks a unique desktop match
- **THEN** setup reports the problem and refuses to manage that monitor

### Requirement: Learn the connection

Setup SHALL learn one local input and one or more distinct away inputs per display from stable, user-confirmed readings.
It MUST ask before temporarily disabling the desktop. While disabled, setup MUST detect two local readings within
60 seconds. It MUST verify restoration before saving a new or updated connection.

#### Scenario: Learn a monitor that reports only the selected input

- **WHEN** the user confirms distinct readings and the return and restore checks pass
- **THEN** setup saves the mapping for that connection regardless of display name or input encoding

#### Scenario: Three computers share one monitor

- **WHEN** setup learns one local and two distinct away readings
- **THEN** either away reading can trigger a disconnect, but an unlearned fourth reading cannot

#### Scenario: Failed or interrupted setup

- **WHEN** readings conflict or vary, the user cancels or recovery fails
- **THEN** setup attempts to restore any desktop it disabled and keeps every previous profile
- **AND** it reports any remaining recovery action

#### Scenario: Crash while updating a connection

- **WHEN** setup disables a desktop and exits before saving a changed input mapping for the same display
- **THEN** on restart Baton attempts to restore the verified setup disconnect without consulting the old mapping
- **AND** it keeps the old mapping inactive until setup succeeds, even if the desktop is already back

### Requirement: Run unattended after setup

Baton SHALL start at login, restart after a crash and allow only one controller per user.
It MUST handle missing profiles or monitors quietly. Background logs SHALL have bounded size and record only changes
and errors.
Slow, absent or unresponsive displays MUST NOT prevent healthy displays from following confirmed selections.

#### Scenario: Login before setup or without a cable

- **WHEN** no profile exists and no recovery is due, or a managed monitor is absent
- **THEN** Baton waits for setup or reconnection without prompting, changing that desktop or repeating the same error

#### Scenario: Wake or reconnect

- **WHEN** the Mac wakes or a cable reconnects
- **THEN** Baton checks the connection again and follows two fresh readings without another input change or restart
- **AND** it requests setup if the saved connection no longer matches

#### Scenario: Competing controllers

- **WHEN** a second watcher tries to control the displays
- **THEN** only one can make changes

#### Scenario: One monitor times out on every read

- **WHEN** another monitor supplies a fresh pair of matching readings
- **THEN** Baton can still act on the healthy monitor without waiting for the failed one to recover

#### Scenario: Slow successful reads

- **WHEN** two monitors each take 2.7 seconds to return stable learned values
- **THEN** both can confirm their inputs within the five-second gap allowed between readings
- **AND** if the confirming reading is over five seconds old when Baton can act, it waits for a fresh pair

### Requirement: Recover only a watcher-owned disconnect

`baton status` SHALL show monitoring and each display's setup, input, desktop and recovery state without making changes.
It MUST explain unavailable states. `baton stop` and a controlled shutdown SHALL attempt every verified owned recovery.
Recovery during startup, setup cleanup, shutdown or a manual stop MUST rely on verified ownership, not input readings.
Baton MUST retain unresolved records across restarts until verified restoration or explicit retirement.

#### Scenario: Restart with a disabled desktop

- **WHEN** Baton restarts with a valid active profile and a verified disconnect from automatic switching
- **THEN** it resumes watching for this Mac's input without requiring that desktop to be online first

#### Scenario: Manual recovery

- **WHEN** the user runs `baton stop` while other inputs remain selected
- **THEN** Baton stops switching and restores its verified targets without immediately disabling them again

#### Scenario: Delayed restart after a manual stop

- **WHEN** the watcher crashes and the user runs `baton stop` before the agent restarts
- **THEN** even two confirmed away readings cannot trigger a disable until `baton start` or the next login
- **AND** a crash without a manual stop still permits automatic restart

#### Scenario: Recovery without usable settings

- **WHEN** Baton starts with missing or damaged settings and a verified owned disconnect
- **THEN** it attempts restoration even without a learned input and leaves uncertain disconnects for manual review
- **AND** a missing display does not block recovery of a reachable one

#### Scenario: Damaged recovery data

- **WHEN** individual records are invalid or conflict but other records have independent proof of ownership
- **THEN** Baton preserves the original evidence, reports the affected entries and blocks new disconnects
- **AND** it attempts recovery only for independently verified desktops
- **WHEN** the entire recovery file is unreadable
- **THEN** Baton reports the failure and leaves the file and desktops alone

#### Scenario: Unrelated or missing desktop

- **WHEN** a desktop is off without proof Baton disabled it or the target cannot be verified
- **THEN** Baton leaves it alone, reports the reason and continues recovery for other displays

### Requirement: Manage saved connections independently

Baton SHALL reuse valid single-display setups and recovery state after upgrade. Users MUST be able to update or remove
one saved connection without losing another. Unresolved recovery MUST block replacement and ordinary removal.

#### Scenario: Upgrade with a disabled display

- **WHEN** a Mac upgrades with one learned pair and a desktop Baton disabled
- **THEN** Baton recognizes both readings and can restore that desktop without repeating setup

#### Scenario: Remove a connection

- **WHEN** the user confirms removal of a connection with no outstanding recovery
- **THEN** Baton stops managing only that display, even if it is unplugged
- **WHEN** recovery for the chosen display remains unresolved
- **THEN** Baton reports the recovery needed and keeps the connection and recovery information

#### Scenario: Retire an obsolete connection

- **WHEN** the same serial returns with a different desktop identity during recovery
- **THEN** Baton never transfers ownership or enables the replacement based on the old record
- **WHEN** the user verifies the old connection is retired and explicitly confirms retirement
- **THEN** Baton saves the old evidence separately before releasing the connection for fresh setup
- **AND** retirement changes no desktop or other connection

#### Scenario: Return to the previous release

- **WHEN** the user restores all owned desktops and reinstates the previous release and its saved setup
- **THEN** the previous release can start without a recovery format error
