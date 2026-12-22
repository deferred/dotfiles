# Spec Delta

## ADDED Requirements

### Requirement: Direct navigation

`universal-control move west|east` SHALL work without a keyboard binding. Direct calls and shortcuts SHALL share
routing, arrival, keyboard transfer and error behavior using authenticated edge mappings owned by lifecycle.
Overlapping moves SHALL use the latest pointer state.

#### Scenario: Direct crossing

- **GIVEN** a paired Mac lies beyond the current outer display
- **WHEN** a user runs `move` toward that Mac from a terminal
- **THEN** the pointer crosses, the destination runs arrival and the system checks keyboard control

#### Scenario: Shortcut during a return

- **WHEN** a shortcut fires while another command returns to the keyboard owner's Mac
- **THEN** the second move waits for the return and reads the new state or times out without moving

#### Scenario: Local movement without the runtime

- **GIVEN** the user has removed both helpers and all pairings
- **WHEN** a user invokes `move` toward an adjacent local display
- **THEN** navigation still focuses the adjacent display

### Requirement: Local arrival command

`universal-control center` SHALL apply arrival behavior to the current local display without crossing a border,
contacting a peer or transferring keyboard control.

#### Scenario: No eligible window

- **WHEN** a user runs `center` on a local display with no eligible window
- **THEN** the pointer moves to the display center and the command succeeds

#### Scenario: Focus failed

- **WHEN** centering succeeds but focusing an eligible window fails
- **THEN** the command reports the focus failure and exits nonzero

### Requirement: Authenticated edge mappings

Navigation SHALL consume authenticated edge mappings owned by lifecycle without defining how peers are configured.
The destination SHALL reject an arrival request without a valid authentication proof before changing pointer or window
focus.

#### Scenario: Peer request has invalid authentication

- **WHEN** a destination receives an arrival request without a valid authentication proof
- **THEN** the destination rejects the request without changing pointer or window focus

## REMOVED Requirements

### Requirement: Reciprocal edge pairing

Pairing commands, key ownership, local persistence, confirmation and reciprocal setup are owned by lifecycle.
