# universal-control-distribution Specification

## Purpose

Let Mac users build and deploy Universal Control independently of their dotfiles and keyboard bindings.

## Requirements

### Requirement: Standalone release

The application SHALL build and test from its own source directory. The release SHALL include the public
`universal-control` command and all custom components needed for offline installation and recovery.
Handoff requires an active Karabiner virtual HID driver. Display navigation and window focus require yabai.

#### Scenario: Build outside the repository

- **WHEN** a developer copies only the application source directory to a Mac with the build tools and dependencies
- **THEN** they can run its tests and build a release without chezmoi, Karabiner or files from the parent repository

#### Scenario: Restore from a copied release

- **GIVEN** a deployed release has no active runtime and the virtual HID driver is active
- **WHEN** a user runs `universal-control status` and then `universal-control install` from another directory
- **THEN** status reports the absent runtime and install restores the helpers without source, downloads or compilation

### Requirement: Managed deployment

Applying dotfiles to the current macOS user's home SHALL deploy a matching CLI and runtime on first use and when
the application changes. A failed build SHALL leave the active release available.

#### Scenario: First deployment

- **WHEN** the user applies the dotfiles on a fresh Mac with the virtual HID driver active
- **THEN** the CLI becomes available at `~/.local/bin/universal-control` and both shortcuts use it
- **AND** handoff is ready and the receiver waits for the first pairing

#### Scenario: Unchanged release with absent runtime

- **WHEN** the user applies the same dotfiles while the runtime is absent
- **THEN** the deployment skips the build and leaves the runtime absent

#### Scenario: Occupied command path

- **WHEN** the command path contains a file or a link to another target
- **THEN** deployment stops before installation and leaves the path intact

#### Scenario: Build failure

- **WHEN** a new build fails
- **THEN** deployment reports failure before replacing the active command or stopping working services

#### Scenario: Unmanaged release directory

- **WHEN** the release directory contains unrelated files or deployment cannot establish that it manages the directory
- **THEN** deployment stops before installation and leaves the directory intact

#### Scenario: Partial deployment

- **WHEN** installation or activation fails after runtime changes may have started
- **THEN** deployment reports the failure, warns that services may have changed and explains how to retry

#### Scenario: Other destinations

- **WHEN** the user applies dotfiles to a test destination or on another operating system
- **THEN** deployment does not build the application or change live services
