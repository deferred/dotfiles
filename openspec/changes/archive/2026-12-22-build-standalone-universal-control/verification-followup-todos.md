# Universal Control Verification Notes

## Automated Checks

The implementation has focused coverage for:

- Complete receiver bundle replacement and installed signature verification.
- Current receiver command forms and authenticated request handling.
- Clean-checkout CLI tests that build their executable first.
- Shared safety checks for managed files, links, ownership and permissions.
- Receiver listener ownership and unrelated port occupancy.
- Expected socket absence while the handoff service is stopped.
- Deployment rollback and restoration failure reporting.
- Selected-service preflight and receiver-only restart behavior.
- Public boundary handling when the handoff helper returns exit 2.
- Fresh runtime creation, invalid signatures, secret redaction, local arrival and combined diagnostics.

## Required Commands

Run from the repository root:

- `swift test --package-path universal-control`
- `swift build --package-path universal-control`
- `swift build --package-path universal-control -c release`
- `shellspec spec/universal_control_deployment_spec.sh`
- `shellspec`
- `openspec validate build-standalone-universal-control --strict`
- `openspec validate --all --strict`

## Completion

The implementation review is complete when all required commands pass and the physical integration record in
`verification-todos.md` remains current.
