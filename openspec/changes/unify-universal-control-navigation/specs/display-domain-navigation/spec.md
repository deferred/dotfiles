# Spec Delta

## Purpose

Defines consistent west/east navigation across displays owned by one Mac and across manually paired Universal Control
borders between Macs.

## ADDED Requirements

### Requirement: Common directional navigation

The system SHALL expose the same west and east navigation actions while the pointer is local or on a remote Mac.

#### Scenario: Navigate west

- **WHEN** the user invokes westward navigation
- **THEN** the system moves toward the next available display domain to the west

#### Scenario: Navigate east

- **WHEN** the user invokes eastward navigation
- **THEN** the system moves toward the next available display domain to the east

### Requirement: Local display precedence

While the pointer is local, the system SHALL use an available local display in the requested direction before attempting
a Universal Control crossing.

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

At an outer local edge, the system SHALL cross Universal Control only when that direction has one configured peer.

#### Scenario: Paired peer exists at the outer edge

- **GIVEN** the pointer is local, no local display exists in the requested direction, and that edge has a configured peer
- **WHEN** the user invokes directional navigation
- **THEN** the pointer crosses to the paired Mac

#### Scenario: No peer exists at the outer edge

- **GIVEN** the pointer is local and neither a local display nor a configured peer exists in the requested direction
- **WHEN** the user invokes directional navigation
- **THEN** the system leaves the pointer in the current computer domain without error

#### Scenario: Universal Control does not cross

- **GIVEN** a peer is configured at the requested outer edge
- **WHEN** the crossing does not complete within its movement timeout
- **THEN** the system reports the failure and does not run destination arrival behavior

### Requirement: Symmetric arrival behavior

After either an outbound crossing or a return crossing, the system SHALL run the same arrival behavior on the destination
Mac.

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

After a crossing, the system SHALL verify that keyboard control matches the pointer destination and correct it when
needed, without requiring an opt-in flag.

#### Scenario: Keyboard already followed the pointer

- **WHEN** the system finds keyboard control at the destination after a crossing
- **THEN** the system completes without sending a corrective input event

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
