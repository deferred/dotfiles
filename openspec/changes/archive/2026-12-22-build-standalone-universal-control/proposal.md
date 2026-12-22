# Proposal

## Why

Users need one command to set up keyboard navigation on a fresh Mac, pair it with another Mac and check both services.
They should be able to repair the installation offline from a local release.

## What Changes

- Build a standalone Swift package in `universal-control/` with one public CLI, `universal-control`.
- Ship the receiver and privileged helper with the CLI so `install` can restore services without a compiler or checkout.
- Provide `help`, `install`, `status`, `doctor`, `start`, `stop`, `restart`, `keygen`, `pair`, `peers`, `swap`, `ping`,
  `logs`, `unpair` and `uninstall`.
- Add `move west|east` and `center`. Use the same navigation rules for direct commands and shortcuts.
- Manage `handoff` and `receiver` as separate services. Show Universal Control Receiver in Login Items after pairing.
- Guide users through pairing opposite edges on both Macs. Authenticate each request.
- Deploy the release with chezmoi and bind both Karabiner shortcuts to the CLI.

## Capabilities

### New Capabilities

- `universal-control-distribution`: Build and deploy a complete macOS release independently of dotfiles.

### Modified Capabilities

- `universal-control-lifecycle`: Install, manage services, configure peers and inspect local and remote health.
- `universal-control-keyboard-navigation`: Provide direct movement and local arrival using authenticated edge mappings.

## Impact

The package contains the Swift receiver, C handoff helper, CLI, shared code and tests.
The CLI uses Swift Argument Parser. Navigation uses yabai and Apple Universal Control.
Both launchd services use the `local.universal-control` namespace.
