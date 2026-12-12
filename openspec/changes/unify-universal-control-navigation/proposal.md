# Proposal

## Why

Display navigation currently uses different paths for local displays, outbound Universal Control handoffs, and returns.
This makes behavior depend on direction and leaves pointer, window, and keyboard focus inconsistent after a crossing.

## What Changes

- Use one west/east navigation command on every participating Mac.
- Let Yabai handle movement between displays owned by the current Mac.
- Cross a manually paired Universal Control border only when no local display exists in the requested direction.
- Run one shared arrival action after both outbound and return crossings to center the pointer and focus a window.
- Always verify that keyboard control followed the pointer, using virtual button 8 only when needed.
- Support any number of local displays, with at most one paired Mac on each horizontal edge.
- Require remote-to-remote movement to pass through the physical keyboard owner's display domain.
- Remove experimental marker, observer, button-search, and fallback paths.

## Capabilities

### New Capabilities

- `display-domain-navigation`: Directional navigation across local displays and paired Universal Control computer domains.

### Modified Capabilities

None.

## Impact

- Changes the Karabiner and skhd bindings for west/east display navigation.
- Simplifies the shell coordinator and privileged Universal Control helper protocol.
- Extends the authenticated peer receiver to run the shared arrival action.
- Requires the same handoff and receiver components on every participating Mac.
- Keeps manual west/east peer hostname and pair-key configuration.
- Updates Universal Control setup and behavior documentation.
