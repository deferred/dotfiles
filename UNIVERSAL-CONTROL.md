# Universal Control handoff shortcuts

`Ctrl+Option+R` moves west and `Ctrl+Option+D` moves east. The shortcuts focus a local display first. At a paired edge,
they cross with Universal Control and center the pointer on the display where it arrives. Moving the mouse across an
edge by hand still works as usual.

## Set up a pair

1. Apply these dotfiles on both Macs. In Displays settings, arrange the Macs in Universal Control so the west and east
   directions match your desk.
2. On each Mac whose physical keyboard will start a handoff, run `~/.config/karabiner/install-uc-handoff.sh`.
3. Generate one pair key with `openssl rand -hex 32`. Paste that same key at the hidden prompt on each Mac. Keep the key
   out of Git and use a different key for each pair.

For `Mac 2 | Dell | Mac 1`, with the Dell connected to Mac 1 in the active display layout:

```sh
# On Mac 1
~/.config/karabiner/install-uc-center.sh west mac-2.local

# On Mac 2
~/.config/karabiner/install-uc-center.sh east mac-1.local
```

Use the local hostnames shown in **System Settings → General → Sharing**. If the order changes, rerun the receiver
installer with the new directions and move the old directional pairing files out of `~/.config/karabiner/` so they do not
describe the old layout. Then rerun `~/.config/karabiner/install-uc-center.sh` to reload the pairings.

Both Macs must be on the same local network. Run `~/.config/karabiner/uc-center ping west` on Mac 1 and
`~/.config/karabiner/uc-center ping east` on Mac 2 to test the pairing without moving the pointer. The receiver uses TCP
port `49372`. If centering fails, the Universal Control crossing can still succeed.

## Move keyboard control with the pointer

On the Mac that owns the keyboard, reinstall the handoff helper and opt in:

```sh
~/.config/karabiner/install-uc-handoff.sh &&
  touch "$HOME/.config/karabiner/uc-keyboard-focus"
```

After a hotkey crossing, the helper checks whether the keyboard followed the pointer. If needed, it sends one virtual
button 8 press and release and checks again. Apps that handle extra mouse buttons may react. Yabai focuses the window
under the pointer, or a visible window on the arrival display if the pointer is over empty space.
Check that `Option+1` runs on the destination Mac without a manual click. Remove the `uc-keyboard-focus` flag to disable
this behavior.

If the receiving Mac runs `uc-observe center` from `uc-probe`, install the updated `uc-focus-display.sh` at
`~/.config/karabiner/uc-focus-display.sh`. The running receiver uses that script on the next handoff without a rebuild.
