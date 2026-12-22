# Design

## Context

The handoff daemon serves one console UID. The receiver reads keys at startup, so it must reload after peer changes.
Send network requests through the receiver app so macOS applies Local Network permission to that app.

## Goals / Non-Goals

**Goals:** Make the package easy to move to another repository. Keep one public command and separate privilege levels.
Support offline installation and repair. Protect credentials and unrelated files.

**Non-Goals:** A GUI, pairing protocol design, remote administration, persistent service disablement or public releases.
Apple manages the Universal Control connection. The CLI controls only the handoff and receiver services.

## Decisions

### Build one package with three executables

Place `universal-control/` beside `home/`. Include `Package.swift`, `Package.resolved`, sources, tests and
`build-release.sh`.
Use Swift 6, Swift Argument Parser for commands and Swift Testing for package tests.
Share peer validation, runtime paths and arrival logic in `UniversalControlCore`. Pass a runtime root explicitly.
Build the Swift receiver as an app and the C17 handoff program as a separate executable.
A single multi-mode binary would give the root process unnecessary CLI, network and configuration code.

### Separate the release from the running services

The package build stages `universal-control`, the handoff executable and a compressed, signed receiver bundle together.
Verify the signature before packing and after unpacking. Storing the receiver as an archive avoids registering a second
app with LaunchServices. Resolve these files relative to the real CLI executable, independent of the working directory.
Ship no keys or local settings. A copied release directory supports `install` without SwiftPM.

Chezmoi deploys the release under `~/.local/libexec/universal-control/`.
Link `~/.local/bin/universal-control` to the CLI there. Keep the release and link outside the cleanup inventory.
Store the app, private handoff client and peer files under
`~/Library/Application Support/universal-control/`. This lets `install` repair services without touching pairings.

### Deploy from the macOS hook

Run the chezmoi `run_before` hook only for the current user's home on macOS. Hash the manifest, dependency lockfile,
release script, bundle inputs and source paths and contents. Skip the build when the digest matches the managed release.
Accept only an empty command path or the managed link. Reject unexpected release contents before running `install`.
Stage and verify the release, run its `install`, then save the digest and activate it. Restore the active release if
activation fails. Bind the Karabiner shortcuts to `"$HOME/.local/bin/universal-control" move west` and `move east`.

### Keep lifecycle operations narrow

Use a single inventory for `status`, `doctor`, service changes and cleanup. Keep these identities:

- `gui/$UID/local.universal-control.receiver`, its login plist and listener on TCP 49372.
- `system/local.universal-control.handoff`, its daemon plist, root helper and private launchd socket.

Use fixed command paths and argument arrays. Inspect job arguments, UID, ownership, path components, links and modes
before changes. Run as the login user. Obtain sudo approval before any changes that require system access.
Elevate only fixed system operations. Validate staged inputs before replacing a live component.
Keep the client and daemon from the same build. Verify the client `ready` response and the listener's owning process.

Use launchd bootout and bootstrap for temporary stops and starts. Killing a KeepAlive process would restart it.
Wait for confirmed exit before replacing files. Start handoff before receiver and stop in reverse order.
Skip an unpaired receiver. `install` and peer changes restore the services they manage, even after a temporary stop.
Keep `doctor` as the active check. `status` reads local state and `logs` filters unified logs by the custom subsystem.

### Treat peer changes as local operations

Store the host and hex key on separate lines with owner-only mode 0600. Validate both edges before reading secrets.
Generate 32 random bytes with CryptoKit. Use exclusive file creation for `keygen <file>` and never print the key.
Users transfer this file privately and remove it after pairing both Macs.
Use hidden terminal input by default. Suppress raw argument echoes, including parser failures.

Serialize mutations with a per-user lock. Validate and stage changes before stopping the receiver.
Confirm replacement interactively. Use atomic replacement for one edge and a same-directory atomic exchange for two.
Create the login plist on first pairing. Reload the receiver so it drops old keys, then verify its listener.
Retire the plist on last removal. On reload failure, report the saved state and offer `restart receiver` or `install`.
Clear secrets before moving files to Trash. Reject ambiguous selective removal.

### Authenticate requests and coordinate navigation

Use `local.universal-control.receiver` for the bundle and Universal Control Receiver for its display name.
Declare Local Network use in the bundle. Authenticate requests with a challenge, HMAC proofs and signed deadlines.
Send each request through the installed app with a bounded wait and a unique receipt.
Direct CLI networking could trigger different privacy checks.
Use the same path for `ping`, `doctor` and remote arrival. A failed ping cannot prove a privacy denial or edge layout.

Coordinate moves in Swift. Lock moves before reading pointer state. Use the C client for handoff.
Run yabai directly and decode its JSON in Swift. Distinguish an absent neighbor from a failed query.
Share CoreGraphics centering and bounded window focus across `center`, return and remote arrival.
Keep keyboard correction independent of arrival success. Never run a late request after its deadline.

## Risks / Trade-offs

- [Local Network permission] → Check access on both Macs during pairing.
- [Partial update] → Build and verify first. Report the failed component and keep a complete release for retry.
- [Missing dependencies] → Resolve Swift dependencies at build time. Report missing yabai only for actions that use it.
