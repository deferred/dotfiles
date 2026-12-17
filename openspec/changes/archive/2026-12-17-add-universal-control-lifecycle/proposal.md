# Proposal

## Why

A working local helper can hide a broken peer connection. The current installers also leave runtime files and
services that users need to remove before a fresh install.

## What Changes

- Add `universal-control doctor` to check local services, peer access, permissions and leftovers without moving focus.
- Add `universal-control unpair west|east|all` to revoke selected local keys and keep other valid peers working.
- Add `universal-control uninstall` to remove current runtime resources on this Mac once.
  Keep no opt-out setting. Future installer changes can rebuild helpers, but pairing stays manual.

## Capabilities

### New Capabilities

- `universal-control-lifecycle`: Inspect, unpair and remove the custom macOS navigation helpers.

### Modified Capabilities

None.

## Impact

Add a macOS command to the dotfiles and ShellSpec tests. Cleanup covers current local user and system
jobs, generated files and keys. It preserves managed scripts, keyboard rules, Apple settings and remote Macs.
