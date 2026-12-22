# universal-control-lifecycle Specification

## Purpose

Let Mac users install, configure, operate, diagnose and safely remove the custom Universal Control helpers and local
peer pairings.

## Requirements

### Requirement: Diagnose local and peer health

`universal-control doctor` SHALL report helper readiness, receiver state, key permissions and authenticated
peer access by direction. It SHALL preserve configuration, pointer position and focus.

#### Scenario: Consistent setup

- **WHEN** the installation works and every configured peer replies
- **THEN** doctor reports success and exits zero

#### Scenario: No peers

- **WHEN** the helpers are fully uninstalled or healthy but unpaired with no active receiver or login entry
- **THEN** doctor distinguishes an absent installation from an unpaired one and exits zero

#### Scenario: Partial installation or unsafe pairing

- **WHEN** a required component is missing from an installation or a pairing file has unsafe permissions
- **THEN** doctor identifies the problem, skips unsafe credentials, checks other valid peers and exits nonzero

#### Scenario: Problems coexist

- **WHEN** one peer fails to reply and a current service or resource is stale
- **THEN** doctor reports both issues, suggests next steps and exits nonzero
- **AND** it lists denied network access as a possible cause, not a confirmed diagnosis

### Requirement: Explicit local unpairing

`universal-control unpair` SHALL require exactly one of `west`, `east` or `all`. It SHALL remove the selected local
pairings and retain the handoff helper. It SHALL leave reciprocal cleanup to the user on the other Mac.

#### Scenario: Missing or invalid target

- **WHEN** the user supplies no target, an unknown target or extra arguments
- **THEN** the command prints usage and exits 64 without changes

#### Scenario: One peer remains

- **WHEN** the user removes west while east has a different valid key
- **THEN** the receiver rejects the removed key and continues to accept east without a login or reboot

#### Scenario: Both directions share a key

- **WHEN** the user tries to remove just one direction and both use the same key
- **THEN** unpair exits nonzero without changes and suggests rotating the keys or removing both pairings

#### Scenario: Last peer removed

- **WHEN** the user removes the last valid peer or selects `all`
- **THEN** the receiver stops and loses its login entry
- **AND** `all` removes both local pairings even if they share a key

### Requirement: One-time local uninstall

`universal-control uninstall` SHALL remove the current custom services, startup entries, receiver app,
handoff helper and client, socket and pairing files.
It SHALL leave no opt-out setting.

#### Scenario: Complete or partial installation

- **WHEN** some or all current resources exist
- **THEN** uninstall clears them and removes the runtime directory only if empty
- **AND** it preserves unrelated files, managed dotfiles, keyboard rules, Apple settings and remote Macs

#### Scenario: Future update

- **WHEN** a later dotfile update triggers an installer
- **THEN** it can rebuild that component without restoring old pairings

### Requirement: Safe and repeatable cleanup

Commands SHALL keep key values out of output and discarded files. Cleanup SHALL reject unsafe targets and report
incomplete work with nonzero status. Missing targets alone SHALL count as success.

#### Scenario: Retry after a failure

- **WHEN** a job cannot stop or the user lacks permission to remove a resource
- **THEN** cleanup identifies the remaining resource and preserves files needed by any running job
- **AND** the user can retry after fixing the issue

#### Scenario: Repeated cleanup

- **WHEN** the user repeats a successful unpair or uninstall
- **THEN** it exits zero without recreating resources

#### Scenario: Unsafe cleanup target

- **WHEN** a path redirects elsewhere or a service belongs to another user
- **THEN** cleanup reports the conflict and exits nonzero without changes

### Requirement: Discover commands

`universal-control help [command]` and `--help` SHALL explain usage without requiring an installation.
For a known command, `--help` or `-h` SHALL show its usage without validating the remaining arguments or running it.
Otherwise, the CLI SHALL exit 64 for missing or unknown commands or invalid arguments.
It SHALL make no changes and disclose no input on these errors.

#### Scenario: Learn how to pair

- **WHEN** a user runs `universal-control help pair`
- **THEN** help shows both directions, the host argument, key input options and the reciprocal step

#### Scenario: Secret supplied as an argument

- **WHEN** a user appends a key to `pair west mac.local` as a positional argument
- **THEN** the CLI prints usage without the key and exits 64 before reading or writing credentials

### Requirement: Install the local runtime

`universal-control install` SHALL install or repair both helpers as the participating login user.
It SHALL preserve pairings, verify handoff readiness and run the receiver only with at least one valid peer.

#### Scenario: Clean installation

- **WHEN** the user installs without peers
- **THEN** handoff is ready and the receiver is available without a listener or login entry

#### Scenario: Restore a partial setup

- **WHEN** the user reinstalls with a valid peer and a missing helper
- **THEN** both services become ready with the existing key even when the peer is offline

#### Scenario: Unsafe or unauthorized operation

- **WHEN** a target redirects elsewhere, a job belongs to another user or required authorization fails
- **THEN** the command exits nonzero before replacing files or stopping services

### Requirement: Control installed services

`start`, `stop` and `restart` SHALL accept an optional `handoff` or `receiver` target and default to both.
They SHALL preserve binaries, pairings and startup settings.
They SHALL verify the result and report failures by service.

#### Scenario: Temporary stop

- **WHEN** the user runs `stop` twice on an installed system
- **THEN** both calls succeed and both services stay stopped until started again or their next normal startup

#### Scenario: Start unpaired

- **WHEN** the user runs `start` or `restart` without any configured peers
- **THEN** handoff becomes ready and the CLI reports the receiver as inactive because it has no peers

#### Scenario: Restart only the receiver

- **WHEN** the user runs `restart receiver` with a valid pairing
- **THEN** the receiver reloads credentials and resumes listening without elevation or a handoff restart

#### Scenario: Invalid service target

- **WHEN** a user supplies a target other than `handoff` or `receiver`
- **THEN** the CLI reports a usage error without changing either service

#### Scenario: Missing runtime

- **WHEN** a requested component needs installation before it can start
- **THEN** the command exits nonzero and suggests `universal-control install` without installing anything

### Requirement: Inspect local state

`status` SHALL report installation state, both services, receiver listener, pointer domain and peer directions.
`peers` SHALL list the host or absence of a peer for each direction. Both commands SHALL work without network access,
elevation, focus changes or repairs.

#### Scenario: Distinguish installed states

- **WHEN** the user runs `status` with stopped services and valid peers
- **THEN** the CLI distinguishes stopped from missing and unpaired, and reports unavailable pointer state as unknown

#### Scenario: Unsafe credentials

- **WHEN** the user runs `peers` with one unsafe file and one valid peer
- **THEN** the CLI marks the unsafe direction without reading it, lists the valid host and exits nonzero

### Requirement: Generate a pairing key

`keygen <file>` SHALL write a fresh random 256-bit key as 64 hexadecimal characters to a new owner-only file.
The caller controls transfer and removal of this file. The CLI SHALL never display the key.

#### Scenario: Create a key for two Macs

- **WHEN** the user generates a key in a private directory
- **THEN** `pair` can use the file on either Mac and only the owner can read or write it

#### Scenario: Existing destination

- **WHEN** the path already exists or points through an unsafe link
- **THEN** generation fails without changing the target

### Requirement: Configure a local peer

`pair <west|east> <host> [--key-file <file>]` SHALL read a 64-digit hex key from a hidden prompt or a private file.
Before making changes, it SHALL validate the host, key and file safety, reject key reuse across edges and require
confirmation for replacements. It SHALL save only the selected local edge mapping.
Pairing SHALL work offline and refresh the local receiver without rebuilding it.

#### Scenario: First edge

- **WHEN** the user saves the first peer while the other Mac is offline
- **THEN** the local receiver starts and registers as `local.universal-control.receiver` in Login Items
- **AND** the CLI records only the selected local mapping
- **AND** the CLI distinguishes local success from verified peer access

#### Scenario: Invalid or unconfirmed change

- **WHEN** the key is malformed, matches the other edge, comes from an unsafe file or the user declines replacement
- **THEN** the command exits nonzero and keeps both prior mappings and the running receiver intact

#### Scenario: Rotate credentials

- **WHEN** the user confirms a new key on an occupied edge
- **THEN** before `pair` succeeds, the receiver accepts the new key and the other edge's key but rejects the old key

#### Scenario: Reload fails

- **WHEN** the receiver fails to start after a valid pairing change
- **THEN** the CLI exits nonzero, identifies which mapping is saved and gives a recovery command

### Requirement: Pair reciprocal edges

Each Mac SHALL support at most one authenticated peer per horizontal edge across all its displays.
Users SHALL configure opposite edges locally on the two Macs with the same key.
`pair` SHALL print instructions for configuring the opposite edge on the other Mac with that key.

#### Scenario: Show reciprocal instructions

- **WHEN** the user saves a peer mapping with `pair`
- **THEN** the CLI prints instructions for configuring the opposite edge on the other Mac with the same key

#### Scenario: Pair reciprocal edges

- **WHEN** Mac A saves Mac B as its west peer, and Mac B saves Mac A as its east peer with the same key
- **THEN** each Mac keeps only its local edge mapping and requests authenticate in both directions

#### Scenario: Preserve an edge mapping when displays change

- **GIVEN** the relative west/east position of paired Macs does not change
- **WHEN** a local display is added, removed or rearranged within one Mac's display domain
- **THEN** the selected local edge mapping remains valid without a pairing change

### Requirement: Exchange peer directions

`swap` SHALL exchange local west and east mappings, including an empty edge, without changing hosts or keys.
It SHALL reject unsafe or invalid mappings before changes and remind the user to update reciprocal edges.

#### Scenario: Move a single Mac to the other side

- **WHEN** the user runs `swap` with only a west peer
- **THEN** only east has that peer and the receiver accepts its existing key

#### Scenario: Exchange two peers

- **WHEN** the user swaps two valid peers
- **THEN** each direction targets the other host with its corresponding key and both remain authorized

### Requirement: Check selected peers

`ping <west|east|all>` SHALL check authenticated replies within a bounded time without changing pointer or focus.
`all` selects every configured direction. The CLI SHALL report each selected result and exit nonzero for an explicitly
requested missing direction, no targets, invalid credentials or failed checks.

#### Scenario: One paired Mac

- **WHEN** only west is configured and reachable
- **THEN** `ping all` succeeds and `ping east` fails

#### Scenario: Check both directions

- **WHEN** the user selects `all` with one unreachable and one reachable peer
- **THEN** both results appear and the command fails without claiming a specific permission denial

#### Scenario: No peers

- **WHEN** the user selects `all` without configured peers
- **THEN** the command reports no targets and exits nonzero

### Requirement: Inspect service logs

`logs` SHALL show recent local events from these custom services only. `logs --follow` SHALL show events as they occur.
Events SHALL exclude credential values.

#### Scenario: Watch a restart

- **WHEN** a user follows logs through a receiver restart and interrupts the command
- **THEN** they see the receiver restart and the interruption leaves services running
