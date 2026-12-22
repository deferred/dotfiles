# Universal Control Verification Record

## Scope

This record covers the implementation and the physical integration test for
`build-standalone-universal-control`.

## Automated Checks

Run these checks from the repository root:

- `swift test --package-path universal-control`
- `swift build --package-path universal-control`
- `swift build --package-path universal-control -c release`
- `./universal-control/build-release.sh`
- `shellspec spec/universal_control_deployment_spec.sh`
- `shellspec`
- `openspec validate build-standalone-universal-control --strict`
- `openspec validate --all --strict`
- `git diff --check`

The focused checks cover first installation, bundle replacement and signature verification, service safety,
listener ownership, stopped-service socket state, deployment rollback, CLI secret handling, local arrival,
combined diagnostics and release ownership checks.

## Physical Integration

The user confirmed task 5.3 on two physical Macs:

- Built the package outside the checkout and deployed it with chezmoi on a fresh Mac.
- Paired opposite edges and verified `doctor`, `ping all`, receiver logs and both shortcuts.
- Verified movement in both directions, return focus and keyboard transfer.
- Ran `uninstall`, `status` and offline `install` from the copied release.
- Confirmed removed keys were not restored by offline installation.
- Paired the Macs again and verified authenticated navigation in both directions.

The first westbound `doctor` check timed out once. Its retry passed, as did the eastbound check.

## Result

The implementation and physical integration test are complete. Re-run the commands above after later code changes.
