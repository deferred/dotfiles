# Universal Control navigation

`Ctrl+Option+R` moves west and `Ctrl+Option+D` moves east. The commands use local Yabai displays first. At a local
outer edge, they cross to a paired Mac through Universal Control.

After a crossing, the destination centers the pointer and focuses a window. The same action runs for outbound and return
crossings. Moving the pointer across an edge by hand still works as usual.

## Install on every Mac

Apply these dotfiles on every participating Mac. Run both installers from the login session without `sudo`:

```sh
~/.config/karabiner/install-uc-handoff.sh
~/.config/karabiner/install-uc-center.sh
```

The handoff installer builds the privileged helper and creates the user client at
`~/.config/karabiner/uc-handoff-client`. The center installer builds the authenticated receiver as a small app and creates
its LaunchAgent. Approve Local Network access when macOS asks. Run the center installer without arguments to rebuild the
receiver after a code or configuration update.

After installing, the center installer pings each paired peer once. If no peer replies, it prints a warning but still
succeeds, because the peer can be offline or not paired yet. Check that **Universal Control Center** is enabled in
**System Settings > Privacy & Security > Local Network**, then run `~/.config/karabiner/uc-center ping west|east`.
The `uc-center` command sends authenticated requests through this app identity, so the permission also works from
Karabiner and tmux. A request that takes longer than five seconds is dropped and cannot act later.

macOS ties the Local Network permission to the exact receiver build. After a code change, the new build can be denied
for up to a minute, so the installer warning is expected. Wait, then run `uc-center ping west|east` again. Rebuilding
unchanged code does not need a new approval.

## Pair two Macs

Use one random 64-hex-character key for each pair. The key must be the same on both Macs. Do not store it in Git.

```sh
openssl rand -hex 32
```

The pair installer takes one direction and one hostname. It writes one hostname line and one 64-hex-character key line
to the matching `uc-center-west` or `uc-center-east` file. Each file is mode `0600`.

For the `Mac 2 | Dell | Mac 1` layout, where the Dell display is connected to Mac 1:

```sh
# On Mac 1, Mac 2 is west
~/.config/karabiner/install-uc-center.sh west mac-2.local

# On Mac 2, Mac 1 is east
~/.config/karabiner/install-uc-center.sh east mac-1.local
```

Use the hostnames shown in **System Settings > General > Sharing**. The two directions must be reciprocal and must use the
same pair key. The receiver uses TCP port `49372`, so both Macs must be reachable on the local network.

Test each pair without moving the pointer:

```sh
# On Mac 1
~/.config/karabiner/uc-center ping west

# On Mac 2
~/.config/karabiner/uc-center ping east
```

An invalid key or hostname mapping is rejected without changing pointer or window focus.

## Display layout changes

Peer files describe the edge between computer domains, not individual displays. Adding, removing, or rearranging local
displays does not require a configuration change while the paired Mac stays on the same side.

If a paired Mac moves from west to east, rerun the center installer with the new direction on both Macs. Remove the old
directional peer files before testing the new mapping. Run `uc-center ping` again after the change.

## Navigation rules

The two Karabiner actions call `uc-handoff.sh west` and `uc-handoff.sh east`. The coordinator follows this order:

1. Read whether the pointer is local or remote.
2. If local, ask Yabai for a display in the requested direction.
3. Focus that local display when it exists. No Universal Control crossing starts.
4. Treat only the exact Yabai no-neighbor result as a local outer edge.
5. At that edge, cross only when the matching directional peer file exists.
6. If remote, move in the requested direction to return toward the keyboard owner's domain.
7. After a successful return, run the same arrival action locally.

This gives local displays precedence. An unpaired outer edge leaves the pointer in its current computer domain without an
error. A Yabai failure that is not a no-neighbor result stops without attempting a crossing.

When two remote Macs are paired on opposite sides of the keyboard owner's domain, navigation routes through that owner.
For example, moving from a west remote Mac toward an east remote Mac first returns to the owner's local displays, then
crosses the east edge. Moving away from the owner at the outer end of a remote chain leaves the pointer remote.

## Arrival and keyboard focus

After an outbound or return crossing, the receiver finds the active display under the pointer and centers the pointer
there. It then asks Yabai to focus an eligible window under the centered pointer. If there is no such window, it focuses
the first eligible visible window on that display. A display with no eligible windows still counts as a successful
arrival, and the pointer stays centered.

The handoff helper checks keyboard control after every crossing. It sends one virtual button 8 press and release only when
keyboard control did not follow the pointer. If the second check still fails, the command reports that a manual click is
required. No opt-in file or extra command is needed.

The pointer crossing is not rolled back after an arrival failure. The coordinator still attempts keyboard transfer after
centering or window focus fails, then reports a partial result. A successful crossing can therefore require a manual
destination click even when the pointer has already moved.

## Troubleshooting: the pointer moves but the keyboard stays

Button 8 travels over Apple's Universal Control link. If that link loses sync, the pointer can still cross, but the
destination ignores the button and the helper reports that button 8 did not transfer keyboard control. Check the
destination Mac for decrypt errors:

```sh
log show --last 10m --style compact --predicate 'process == "UniversalControl" AND eventMessage CONTAINS "DecryptFailed"'
```

If it lists errors, restart Universal Control on both Macs. The system starts it again by itself:

```sh
pkill -9 -x UniversalControl
```

Then cross again. The issue is in the macOS link, not in these scripts.
