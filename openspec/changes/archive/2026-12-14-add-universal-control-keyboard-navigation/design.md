# Design

## Context

The feature is a keyboard-first control path for Universal Control. Manual pointer crossings remain supported, but a user
can invoke one of two west/east keyboard actions on every participating Mac. Each action goes through the same
coordinator, which must choose local display movement, an outbound Universal Control crossing, or a return from a remote
Mac. After a computer crossing, the destination must center and focus the pointer and make keyboard control follow it
without a manual click when possible. The resulting behavior must not include marker or probe experiments.

Yabai can select local displays by direction but does not expose Universal Control peers. macOS exposes only a local or
remote input state to the helper handling the request. Peer identity and border direction therefore remain explicit
configuration.

## Goals / Non-Goals

**Goals:**

- Make the west/east keyboard actions the single navigation entry point on every participating Mac.
- Use one coordinator to choose local display movement, outbound crossing, or remote return.
- Use one arrival function for outbound and return crossings.
- Make keyboard transfer automatic after every computer crossing and report when it is incomplete.
- Discover local display changes at runtime without changing peer configuration.
- Use authenticated peer requests and clear partial-failure reporting.
- Exclude code that only supports experiments or obsolete fallbacks.

**Non-Goals:**

- Automatic discovery of Universal Control peers or border directions.
- North/south navigation or more than one peer on the same side.
- Direct movement between two remote Macs without returning through the keyboard owner's domain.
- Replacing the private virtual-pointing protocol used to trigger Universal Control.

## Decisions

### Use west/east keyboard actions as the single entry point

Karabiner maps the configured west and east keyboard actions to `universal-control-handoff.sh west` and `universal-control-handoff.sh east` on every
participating Mac. In the Colemak profile, these are the `Ctrl+Option+R` and `Ctrl+Option+D` actions. No direct display
binding bypasses the coordinator.

Each action follows the pointer's current computer domain:

1. If the pointer is local and Yabai finds a display in the requested direction, focus that display and stop.
2. If the pointer is local at an outer edge, validate the matching peer and cross Universal Control in that direction.
3. If the pointer is remote, move in the requested direction until it returns toward the physical keyboard owner's domain.
4. After a computer crossing, run destination arrival and keyboard verification as separate results.

This keeps the user interface stable: the same keyboard action works on local displays and remote Macs, and no separate
mouse gesture is needed to request a crossing.

Rejected alternative: separate shortcuts for local display focus, outbound handoff, and return would expose the pointer's
location to the user and make the keyboard workflow depend on the current Mac.

### Use local-display precedence in one coordinator

Implement `universal-control-handoff.sh west|east` as the only coordinator. While the pointer is local, it first asks Yabai for a local
display in that direction. A successful lookup focuses that display and stops. Only Yabai's specific no-neighbor result
permits a Universal Control attempt; other query errors fail without moving the pointer.

At an outer edge, the coordinator requires `universal-control-center-west` or `universal-control-center-east`. The resulting implementation has no
unpaired west fallback or marker files. Direct skhd display bindings are not included, so they cannot bypass this
decision path.

Rejected alternative: calculating display geometry in the coordinator would duplicate Yabai's directional selection and
add code without improving behavior.

### Make crossing depend on the initial pointer state

Implement the privileged helper with one move command for each direction. It snapshots whether the pointer is local or
remote, sends directional movement, and succeeds when that state changes.

- Local to remote is an outbound crossing.
- Remote to local is a return crossing.
- A local timeout is a failed configured crossing.
- A remote timeout is an outer boundary and leaves the pointer remote.

This also permits returning after a manual crossing. It does not store remote identity, because the supported topology
routes remote-to-remote movement through the owner domain.

Rejected alternative: persisting the last remote edge cannot identify manual crossings after a restart and adds a second
state source.

### Put shared arrival behavior in the user receiver

The `universal-control-center` program owns the shared arrival function. The function finds the display containing the pointer, centers
the pointer on that display, and invokes `universal-control-focus-display.sh` with the display identifier.

The authenticated receiver calls this function after an outbound crossing. A local return calls the same function through
the local `universal-control-center arrive` command. The focus script uses the Yabai policy: focus the eligible window under the centered
pointer, otherwise focus a visible eligible window, and succeed when no eligible window exists.

macOS Local Network privacy can block a bare receiver client launched by Karabiner or a detached tmux server. The installer
packages `universal-control-center` as an agent app with a stable bundle identifier and Local Network usage description. The LaunchAgent
declares that bundle identifier, and the managed `universal-control-center` wrapper starts authenticated `send` and `ping` requests
through LaunchServices. The wrapper passes an absolute deadline and a unique token. The app stops at the deadline and
writes the token to a fixed result file, so an expired request cannot act later and no per-request files pile up. `listen`
and `arrive` commands run the app executable directly.

Rejected alternative: moving centering into the shell script through `universal-control-handoff-client` would forgo the receiver's
CoreGraphics implementation and couple arrival to the privileged service.

### Use manual reciprocal peer mappings

Each border uses a hostname and pair key in its directional peer file. A west mapping on one Mac has a matching east
mapping on the other Mac. A middle owner domain can have one peer on each side with a different key for each pair.

Local displays are not stored in these files. Adding, removing, or rearranging displays on one Mac needs no peer update
unless the paired Mac moves to the other side. The installer writes the pair file without leaving a second key copy in
its trashed staging directory.

Rejected alternative: macOS Universal Control preferences and logs use private, unstable formats and do not provide a
simple authenticated hostname mapping.

### Make keyboard transfer part of keyboard-action completion

When a keyboard action changes the pointer from local to remote or remote to local, the coordinator always asks the
privileged helper to verify keyboard state. The helper sends virtual button 8 only when keyboard control did not already
follow the pointer, then verifies the state again. A local Yabai display focus does not need this Universal Control
correction because the pointer stays in the same computer domain. The design omits an opt-in flag and button-search
commands.

Arrival and keyboard results are collected separately. A failed arrival must not skip keyboard transfer after the pointer
has already crossed.

Rejected alternative: adding an opt-in flag would make identical installations behave differently and leave successful
pointer crossings incomplete until the user clicks.

### Use authenticated transport

Use the challenge and HMAC request protocol. `ping` tests a pair without moving the pointer. The arrival request waits
long enough for pointer centering and Yabai focus before returning success or failure.

No automatic rollback is attempted after a crossing. Reversing the pointer on a network or focus failure would create a
second movement with more failure modes.

## Risks / Trade-offs

- [The virtual-pointing protocol can change with Karabiner updates] -> Use strict compile checks, helper readiness checks,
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

1. Implement the privileged helper without experimental marker, observer, Mouse Keys, button-search, or legacy fallback
   paths.
2. Implement the coordinator, helper protocol, shared arrival behavior, and single Karabiner west/east keyboard binding
   path.
3. Apply the dotfiles on both Macs. Run `~/.config/karabiner/install-universal-control-handoff.sh` from each login session without `sudo`.
4. Install and test the receiver on both Macs as shown below. Upgrade both together and keep their clocks in sync.
   Older receivers cannot read signed deadlines.
5. Verify keyboard-driven local display movement, outbound crossing, return crossing, window focus, and keyboard control
   on each pair.
6. Remove obsolete marker and keyboard-flag files from managed machines.

Rollback requires restoring the pre-change helper, receiver, coordinator, and bindings together. Directional peer files
remain compatible.

### Pairing and recovery

For `Mac 2 | Dell | Mac 1`, the Dell belongs to Mac 1. Run these commands from `~/.config/karabiner` without `sudo`.
Generate one key per pair with `openssl rand -hex 32`. Enter it at both prompts and keep it out of Git.

| Mac | Install with the peer's hostname | Test after both installs |
| --- | --- | --- |
| Mac 1 | `./install-universal-control-center.sh west mac-2.local` | `./universal-control-center ping west` |
| Mac 2 | `./install-universal-control-center.sh east mac-1.local` | `./universal-control-center ping east` |

`ping` checks reachability and the shared key. Check directions by hand. If the Macs swap sides, trash each old
directional peer file before pairing again. Run `./install-universal-control-center.sh` without arguments after receiver updates
or after removing the last peer to stop the receiver.

If `ping` fails after pairing, check **Privacy & Security > Local Network > Universal Control Center** on both Macs.
After a rebuild, macOS may take time to grant access. Retry before changing the pairing.

If the pointer crosses but button 8 fails to transfer keyboard control, check the destination Mac:

```sh
log show --last 10m --style compact --predicate 'process == "UniversalControl" AND eventMessage CONTAINS "DecryptFailed"'
```

If errors coincide with the crossing, try `pkill -9 -x UniversalControl` on both Macs. Let macOS restart the service
and retry the crossing.
