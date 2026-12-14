# Proposal

## Why

Universal Control navigation needs a keyboard-first control path. The same west and east actions must move through local
displays, cross paired Mac borders, and return from remote Macs while keeping the pointer, focused window, and keyboard
control aligned without requiring a separate mouse workflow.

## What Changes

- Expose one west/east keyboard action on every participating Mac and use it as the single navigation entry point.
- Prefer local displays before crossing a paired Universal Control border.
- Use the same keyboard action to cross a manually paired Universal Control border only at an outer local edge, and to
  return from a remote Mac toward the physical keyboard owner's domain.
- Apply the same arrival behavior after outbound and return crossings to center the pointer and focus a window.
- Ensure keyboard control follows the pointer after every computer crossing, correcting it only when needed so successful
  navigation does not require a destination click.
- Route remote-to-remote movement through the physical keyboard owner's display domain.
- Remove obsolete experiment and fallback paths.

## Capabilities

### New Capabilities

- `universal-control-keyboard-navigation`: Keyboard navigation across local displays and paired Universal Control computer
  domains.

### Modified Capabilities

None.

## Impact

- Adds or changes keyboard bindings that invoke west/east navigation on every participating Mac.
- Changes navigation coordination and Universal Control handoff behavior.
- Adds destination-side arrival and keyboard handoff support with peer authentication.
- Requires the same handoff and receiver components on every participating Mac.
- Retains manual west/east peer configuration and authentication.
- Updates Universal Control setup and behavior documentation.
