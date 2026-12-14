# universal-control-keyboard-navigation Specification

## Purpose

Defines keyboard-driven west/east navigation that keeps the pointer, focused window, and keyboard control aligned across
local displays and manually paired Universal Control computer domains.

## Requirements

### Requirement: Keyboard-driven directional navigation

The system SHALL expose the same west and east keyboard actions on every participating Mac, whether the pointer is local
or on a remote Mac. Each action SHALL use the pointer's current computer domain to choose local movement, an outbound
crossing, or a return toward the physical keyboard owner's domain.

#### Scenario: Navigate west with the keyboard

- **WHEN** the user invokes the configured west keyboard action
- **THEN** the system moves toward the next available display domain to the west

#### Scenario: Navigate east with the keyboard

- **WHEN** the user invokes the configured east keyboard action
- **THEN** the system moves toward the next available display domain to the east

#### Scenario: Use the same action while remote

- **GIVEN** the pointer is on a remote Mac
- **WHEN** the user invokes a configured west or east keyboard action
- **THEN** the system attempts movement in that direction without requiring a separate mouse gesture

### Requirement: Local display precedence

While the pointer is local, the system SHALL use an available local display in the requested direction before attempting
a Universal Control crossing from the keyboard action.

#### Scenario: Adjacent local display exists

- **GIVEN** the pointer is local and a local display exists in the requested direction
- **WHEN** the user invokes directional navigation
- **THEN** the system focuses that local display without attempting a Universal Control crossing

#### Scenario: Several local displays form a chain

- **GIVEN** several local displays are arranged horizontally
- **WHEN** the user repeatedly navigates in one direction
- **THEN** the system visits each local display before reaching a paired computer border

#### Scenario: Local display lookup fails

- **GIVEN** the system cannot determine whether a local display exists in the requested direction
- **WHEN** the user invokes directional navigation
- **THEN** the system reports the failure without attempting a Universal Control crossing

### Requirement: Paired border crossing

At an outer local edge, the system SHALL use the requested keyboard action to cross Universal Control only when that
direction has one configured peer.

#### Scenario: Paired peer exists at the outer edge

- **GIVEN** the pointer is local, no local display exists in the requested direction, and that edge has a configured peer
- **WHEN** the user invokes directional navigation
- **THEN** the pointer crosses to the paired Mac and destination arrival and keyboard verification begin

#### Scenario: No peer exists at the outer edge

- **GIVEN** the pointer is local and neither a local display nor a configured peer exists in the requested direction
- **WHEN** the user invokes directional navigation
- **THEN** the system leaves the pointer in the current computer domain without error

#### Scenario: Universal Control does not cross

- **GIVEN** a peer is configured at the requested outer edge
- **WHEN** the crossing does not complete within its movement timeout
- **THEN** the system reports the failure and does not run destination arrival behavior

### Requirement: Symmetric arrival behavior

After either an outbound crossing or a return crossing initiated by keyboard navigation, the system SHALL run the same
arrival behavior on the destination Mac.

#### Scenario: Arrive over a window

- **WHEN** a Universal Control crossing reaches a display that has an eligible window under its center
- **THEN** the system centers the pointer on that display and focuses that window

#### Scenario: Arrive over empty space

- **WHEN** a Universal Control crossing reaches a display whose center has no eligible window
- **THEN** the system centers the pointer and focuses an eligible visible window on that display

#### Scenario: Arrive on a display without windows

- **WHEN** a Universal Control crossing reaches a display with no eligible visible windows
- **THEN** the system leaves the pointer centered and treats window focus as complete

#### Scenario: Return after a manual crossing

- **GIVEN** the pointer reached a remote Mac through a manual Universal Control crossing
- **WHEN** the user navigates toward the physical keyboard owner's domain
- **THEN** the system returns the pointer and runs the same arrival behavior locally

### Requirement: Keyboard follows successful crossings

After a keyboard-triggered crossing, the system SHALL verify that keyboard control matches the pointer destination and
correct it when needed, without requiring an opt-in flag or a destination click when correction succeeds.

#### Scenario: Keyboard already followed the pointer

- **WHEN** the system finds keyboard control at the destination after a crossing
- **THEN** the system completes without sending a corrective input event or requiring a destination click

#### Scenario: Keyboard remained on the source

- **WHEN** the system finds keyboard control at the source after a crossing
- **THEN** the system sends one corrective input event and verifies keyboard control again

#### Scenario: Keyboard correction fails

- **WHEN** keyboard control still does not match the pointer after correction
- **THEN** the system reports that a manual destination click is required

### Requirement: Reciprocal edge pairing

Each computer domain SHALL support at most one authenticated peer on each horizontal edge, with reciprocal directions on
the two paired Macs.

#### Scenario: Pair a west and east edge

- **WHEN** Mac A configures Mac B as its west peer
- **THEN** Mac B is configured with Mac A as its east peer using the same pair key

#### Scenario: Add or remove a local display

- **GIVEN** the relative west/east position of paired Macs does not change
- **WHEN** a local display is added, removed, or rearranged within one Mac's display domain
- **THEN** the peer mapping remains valid without a configuration change

#### Scenario: Peer request has invalid authentication

- **WHEN** a destination receives an arrival request without a valid pair-key proof
- **THEN** the destination rejects the request without changing pointer or window focus

### Requirement: Owner-domain routing

The system SHALL route navigation between remote Macs through the physical keyboard owner's local display domain.

#### Scenario: Move from a west peer to an east peer

- **GIVEN** remote Macs are paired on both sides of the keyboard owner's domain
- **WHEN** the user navigates from the west peer toward the east peer
- **THEN** the pointer returns through the owner's local displays before crossing to the east peer

#### Scenario: Navigate away from the owner while remote

- **GIVEN** the pointer is on a remote Mac at the outer end of the configured horizontal chain
- **WHEN** the user navigates away from the keyboard owner's domain
- **THEN** the system leaves the pointer in the remote domain

### Requirement: Partial failure handling

After the pointer has crossed, the system SHALL attempt keyboard transfer even if centering or window focus fails, and
SHALL report the operation as partially completed.

#### Scenario: Arrival action fails after crossing

- **WHEN** the pointer crossing succeeds but destination centering or window focus fails
- **THEN** the system attempts keyboard transfer and reports that the pointer already moved
