# universal-control-lifecycle Specification

## Purpose

Let Mac users check or uninstall the current custom Universal Control helpers and revoke local pairings.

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
It SHALL remove the handoff sudoers file only if its contents exactly match the installer's comment.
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

- **WHEN** a path redirects elsewhere, a service belongs to another user or the handoff sudoers file has unexpected content
- **THEN** cleanup reports the conflict and exits nonzero without changes
