# Baton: local display control

## Context

`Watcher` owns one profile and one confirmation history. `DisplayControl` treats any recovery record as a reason to block
the next disable. The existing per-user lock, unique display checks and open-lid guard work for several targets.

## Goals / Non-Goals

**Goals:** Keep one writer, isolate monitor failures and support older local state. Require a working built-in panel
for every disable. Support extended desktops on open MacBooks.

**Non-Goals:** Desktop Macs, clamshell or headless operation, mirroring, picture-by-picture, window placement,
monitor input writes and network coordination.

## Decisions

### Learn one connection at a time

Keep `baton setup` interactive under the writer lock. Offer add, update and remove when profiles exist.
Choose live candidates for add, matching connections for update and saved entries for removal. Show distinct labels.
Require confirmation for removal. Reject changes to a target with unresolved recovery. A changed identity needs fresh
setup. Never infer a replacement from list order, name or port.

Learn `here` once, then prompt for `away` readings until the user finishes. Require two identical samples per value.
Reject an empty `away` list, duplicates and any value equal to `here`. Keep exact `UInt16` readings because monitors
encode inputs differently. Treating every unknown value as `away` could disconnect a desktop on a transient reading.

After the last `away` input, ask for consent to run one disconnect test per connection. While the desktop is disabled,
require two `here` readings within 60 seconds. Restore the desktop and verify it is online before saving the mapping.

Before testing an update, persist `needsSetup` on the old profile. Keep its readings inactive until setup saves the
new mapping, even if Baton crashes after restoration. Other profiles stay active.

### Store two collections under the existing lock

Keep `profile.json` and `recovery.json` separate so damaged settings cannot hide an owned disconnect.
Encode each as an array, keyed in memory by local UUID. Retain the full `Identity` for every operation.
Reject invalid identities, duplicate UUIDs or case-insensitive serial collisions within a collection.
Never use an invalid file as an empty collection. Retain atomic replacement and owner-only permissions.
Arrays fit the small number of attached screens and avoid coordinating a directory of per-display files.

Record `purpose` (`setup` or `watch`) with `pending` before a disable. Set `disabled` only after verifying removal.
On startup, clear records for verified online desktops. Report offline `pending` entries without enabling them.
Resume input monitoring only for `watch` disconnects with matching active profiles. Restore verified setup disconnects
and owned desktops without usable profiles, even if settings are damaged. Recovery needs no input confirmation.
On `baton stop` or controlled shutdown, try to restore every verified desktop Baton disabled.
Remove `recovery.json` after clearing the final entry.
If persistence fails, stop new disables. Preserve the last saved state and recheck live desktops before retrying.

### Keep uncertain evidence

Unreadable recovery data blocks all desktop writes. In a readable array, check for collisions before filtering invalid
entries. Exclude every member of a UUID or serial conflict. If any entry is invalid or conflicts, preserve the file
byte-for-byte until manual repair. Block new disables and recover only independent, verified entries. On later runs,
report those desktops as online once verified. Damaged profiles block switching and profile edits, not recovery.

If the same serial returns under a new UUID, first try reconnecting the original port and running `baton stop`.
If the old connection is gone for good, offer **Retire** in setup under the writer lock. Show the old identity.
Require a fresh screen check, the user's check of `aspace list` and explicit confirmation that the old UUID is absent
and no longer needed. Refuse unclear checks or damaged files. Save the original profile and recovery entry in an
owner-only history file before removing the profile, then the live record. Allow retry after either step, even for
a recovery-only entry. Never use history for switching. Require fresh setup for the replacement.

### Keep switching paused across agent restarts

`restore.lock` covers live processes only. With that lock held, write `stopped.json` before waiting for the writer.
Key it by boot UUID and GUI login session ID. Report any write failure and still attempt restoration.
The LaunchAgent runs `baton start --agent`. Under the writer lock, automatic starts check the
request lock and marker before switching. In the stopped session, allow recovery only and exit successfully.
Hold switching if the session cannot be verified. Explicit `baton start` clears the marker under the writer lock.
A new login invalidates it. Setup must respect it and tell the user how to resume. Normal crashes set no marker.

### Schedule independent reads and serialize changes

Use one controller. Read displays independently, with at most one read in flight per verified display.
Two serial 2.7-second reads would exceed the five-second confirmation gap. Start reads two seconds apart per
target or immediately after a slower read finishes. Process each result as it arrives.
Keep confirmation, retry and error state per UUID. Back off absent or failed targets for 30 seconds.

Require two consecutive identical learned readings. Two different `away` values do not confirm a switch.
Reset the affected history on unknown values, failures or gaps over five seconds. Sleep, wake and display changes
reset all histories and invalidate in-flight samples and queued decisions. Rediscover before acting.

Pass the target, event generation, sample sequence and start time to one writer. Prefer ready restores.
At execution, discard superseded decisions and reads older than five seconds. Obtain a fresh pair after expiry.
Immediately before each disable, recheck freshness, the unique active external target's identity, the active built-in
screen and the open lid. Restoring an owned desktop does not require an open lid.

### Show help and inspect displays

Let ArgumentParser show help and examples when `baton` runs without arguments. Keep setup and recovery instructions
in `baton setup --help` and `baton stop --help`.

`baton status` takes a read-only snapshot of profiles and recovery, including recovery-only entries.
Show the display label, current reading or reason unavailable, desktop and recovery state.
`baton status --watch` (`-w`) runs the same checks as the background watcher and reports decisions without acting.
Ctrl+C ends the live view. Neither mode needs a separate status file.

## Risks / Trade-offs

- Some monitors stop answering while disabled. Reject a failed return test and retain unresolved recovery.
- A failed shared discovery command affects all targets. Hold until the next verified snapshot. Isolate individual
  input failures when discovery succeeds.
- Only one Dell is available. Simulate extra inputs, mixed displays, timeouts, lid changes and partial recovery.
  Record hardware results separately for the existing pair of MacBooks.

## Migration Plan

1. Sync `deploy-shared-monitor-watcher` before syncing this delta. Its setup and recovery requirements are the baseline.
2. Read legacy single objects as one-element collections and scalar `away` as a singleton. Default legacy profiles to
   active and legacy disconnects to `watch` for compatibility. Convert in memory on read.
   Write each file in the new format only on its next successful update. Neither status mode migrates files.
3. Before rollout, save the old profile, binary and LaunchAgent plist. Use the existing chezmoi installer.
4. To roll back, run `baton stop`. Check `baton status` and require `recovery.json` to be absent.
   Resolve outstanding records with the new CLI first. Never discard them to permit downgrade.
5. Unload the installed job with `launchctl bootout gui/$(id -u)/local.baton`. Verify the controller stopped.
   Restore the old binary, plist and compatible single profile. If the mapping changed, set the new profile aside
   and repeat setup with the old CLI. Check `baton status` before loading the old agent with
   `launchctl bootstrap gui/$(id -u) "$HOME/Library/LaunchAgents/local.baton.plist"`.
