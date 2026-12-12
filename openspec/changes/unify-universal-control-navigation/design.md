# Design

## Context

The current coordinator has separate local, outbound, and return branches. The privileged helper exposes different
commands for east and west crossings, while the peer receiver only centers outbound arrivals. Window focus runs only on
local returns, and keyboard transfer is optional. The implementation also contains marker and probe experiments that are
not part of the desired behavior.

Yabai can select local displays by direction but does not expose Universal Control peers. macOS exposes only a local or
remote input state to the current helper. Peer identity and border direction therefore remain explicit configuration.

## Goals / Non-Goals

**Goals:**

- Keep one west/east coordinator entry point and one crossing command per direction.
- Use one arrival function for outbound and return crossings.
- Discover local display changes at runtime without changing peer configuration.
- Preserve authenticated peer requests and clear partial-failure reporting.
- Remove code that only supports experiments or obsolete fallbacks.

**Non-Goals:**

- Automatic discovery of Universal Control peers or border directions.
- North/south navigation or more than one peer on the same side.
- Direct movement between two remote Macs without returning through the keyboard owner's domain.
- Replacing the private virtual-pointing protocol used to trigger Universal Control.

## Decisions

### Use local-display precedence in one coordinator

`uc-handoff.sh west|east` remains the only coordinator. While the pointer is local, it first asks Yabai for a local display
in that direction. A successful lookup focuses that display and stops. Only Yabai's specific no-neighbor result permits a
Universal Control attempt; other query errors fail without moving the pointer.

At an outer edge, the coordinator requires `uc-center-west` or `uc-center-east`. The unpaired west fallback and marker
files are removed. Direct skhd display bindings are removed so they cannot bypass this decision path.

Rejected alternative: calculating display geometry in the coordinator would duplicate Yabai's directional selection and
add code without improving behavior.

### Make crossing depend on the initial pointer state

The privileged helper exposes one move command for each direction. It snapshots whether the pointer is local or remote,
sends directional movement, and succeeds when that state changes.

- Local to remote is an outbound crossing.
- Remote to local is a return crossing.
- A local timeout is a failed configured crossing.
- A remote timeout is an outer boundary and leaves the pointer remote.

This also permits returning after a manual crossing. It does not store remote identity, because the supported topology
routes remote-to-remote movement through the owner domain.

Rejected alternative: persisting the last remote edge cannot identify manual crossings after a restart and adds a second
state source.

### Put shared arrival behavior in the user receiver

The existing `uc-center` program owns the shared arrival function. The function finds the display containing the pointer,
centers the pointer on that display, and invokes `uc-focus-display.sh` with the display identifier.

The authenticated receiver calls this function after an outbound crossing. A local return calls the same function through
a new local `uc-center arrive` command. The focus script keeps the current Yabai policy: focus the eligible window under
the centered pointer, otherwise focus a visible eligible window, and succeed when no eligible window exists.

macOS Local Network privacy can block a bare receiver client launched by Karabiner or a detached tmux server. The installer
therefore packages `uc-center` as an agent app with a stable bundle identifier and Local Network usage description. The
LaunchAgent declares that bundle identifier, and the managed `uc-center` wrapper starts authenticated `send` and `ping`
requests through LaunchServices. The wrapper passes an absolute deadline and a unique token. The app stops at the deadline
and writes the token to a fixed result file, so an expired request cannot act later and no per-request files pile up. Local
`listen` and `arrive` commands run the app executable directly.

Rejected alternative: moving centering into the shell script through `uc-handoff-client` would forgo the current
CoreGraphics code in the user receiver and couple arrival to the privileged service.

### Keep manual reciprocal peer mappings

Each border keeps a hostname and pair key in its existing directional peer file. A west mapping on one Mac has a matching
east mapping on the other Mac. A middle owner domain can have one peer on each side with a different key for each pair.

Local displays are not stored in these files. Adding, removing, or rearranging displays on one Mac needs no peer update
unless the paired Mac moves to the other side. The installer writes the pair file without leaving a second key copy in its
trashed staging directory.

Rejected alternative: macOS Universal Control preferences and logs use private, unstable formats and do not provide a
simple authenticated hostname mapping.

### Make keyboard transfer part of every crossing

After arrival, the coordinator always asks the privileged helper to verify keyboard state. The helper sends virtual button
8 only when keyboard control did not already follow the pointer, then verifies the state again. The opt-in flag and button
search commands are removed.

Arrival and keyboard results are collected separately. A failed arrival must not skip keyboard transfer after the pointer
has already crossed.

Rejected alternative: keeping the flag makes identical installations behave differently and leaves successful pointer
crossings incomplete until the user clicks.

### Keep the current authenticated transport

The challenge and HMAC request protocol remains. `ping` continues to test a pair without moving the pointer. The arrival
request waits long enough for pointer centering and Yabai focus before returning success or failure.

No automatic rollback is attempted after a crossing. Reversing the pointer on a network or focus failure would create a
second movement with more failure modes.

## Risks / Trade-offs

- [The virtual-pointing protocol can change with Karabiner updates] -> Keep strict compile checks, helper readiness checks,
  and clear runtime errors.
- [Button 8 can affect an application] -> Send it only after keyboard state proves that correction is needed and document
  the behavior.
- [The arrival request can fail after the pointer crossed] -> Still attempt keyboard transfer and report a partial result.
- [A stale peer mapping can target the wrong Mac] -> Require reciprocal setup, keep authenticated pair keys, and document
  `ping` verification after layout changes.
- [Remote-to-remote movement cannot be confirmed by local/remote state] -> Require navigation through the keyboard owner's
  display domain.
- [Yabai can fail for reasons other than a missing neighbor] -> Treat only the known no-neighbor result as an outer edge.

## Migration Plan

1. Remove experimental marker, observer, Mouse Keys, button-search, and legacy fallback paths.
2. Deploy the simplified coordinator, helper protocol, shared arrival behavior, and single Karabiner binding path.
3. Install both the privileged helper and user receiver on every participating Mac.
4. Configure and test reciprocal west/east pairings with `uc-center ping`.
5. Verify local display movement, outbound crossing, return crossing, window focus, and keyboard control on each pair.
6. Remove obsolete marker and keyboard-flag files from managed machines.

Rollback requires restoring the previous helper, receiver, coordinator, and bindings together. Existing directional peer
files remain compatible.
