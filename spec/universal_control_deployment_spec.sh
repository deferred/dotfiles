#!/usr/bin/env bash

Describe 'Universal Control deployment hook'
setup() {
	WORK_DIR="$(mktemp -d)"
	HOME="$WORK_DIR/home"
	PACKAGE="$WORK_DIR/package"
	SCRIPT="$WORK_DIR/run-before-install-universal-control.sh"
	COMMANDS_FILE="$WORK_DIR/commands"
	BUILD_COUNT="$WORK_DIR/build-count"
	INSTALL_COUNT="$WORK_DIR/install-count"
	UNRELATED='unrelated command'
	RELEASE="$HOME/.local/libexec/universal-control"
	CLI="$HOME/.local/bin/universal-control"
	mkdir -p "$HOME" "$PACKAGE/release" "$PACKAGE/Sources"
	printf '0\n' >"$BUILD_COUNT"
	printf '0\n' >"$INSTALL_COUNT"
	: >"$COMMANDS_FILE"

	cat >"$PACKAGE/release/universal-control" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
printf 'install\n' >>"$COMMANDS_FILE"
count="$(<"$INSTALL_COUNT")"
printf '%s\n' "$((count + 1))" >"$INSTALL_COUNT"
if [[ "${1:-}" != install ]]; then exit 64; fi
if [[ "${INSTALL_STATUS:-0}" != 0 ]]; then exit "$INSTALL_STATUS"; fi
[[ ! -e "$(dirname "$0")/.source-digest" ]]
# release-cli
STUB
	cat >"$PACKAGE/release/universal-control-handoff" <<'STUB'
#!/usr/bin/env bash
printf 'release-handoff\n'
STUB
	chmod +x "$PACKAGE/release/universal-control" "$PACKAGE/release/universal-control-handoff"
	touch "$PACKAGE/Package.swift" "$PACKAGE/Package.resolved" "$PACKAGE/Info.plist"
	printf 'package input\n' >"$PACKAGE/Sources/input.swift"

	cat >"$PACKAGE/build-release.sh" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
count="$(<"$BUILD_COUNT")"
printf '%s\n' "$((count + 1))" >"$BUILD_COUNT"
if [[ "${BUILD_STATUS:-0}" != 0 ]]; then exit "$BUILD_STATUS"; fi
if [[ -e "$PACKAGE/dist" || -L "$PACKAGE/dist" ]]; then /usr/bin/trash "$PACKAGE/dist"; fi
mkdir -p "$PACKAGE/dist"
cp "$PACKAGE/release/universal-control" "$PACKAGE/dist/universal-control"
cp "$PACKAGE/release/universal-control-handoff" "$PACKAGE/dist/universal-control-handoff"
chmod +x "$PACKAGE/dist/universal-control" "$PACKAGE/dist/universal-control-handoff"
printf 'archive\n' >"$PACKAGE/dist/universal-control-receiver.app.zip"
STUB
	chmod +x "$PACKAGE/build-release.sh"

	export HOME PACKAGE SCRIPT COMMANDS_FILE BUILD_COUNT INSTALL_COUNT RELEASE CLI
	export UNIVERSAL_CONTROL_PACKAGE_DIR="$PACKAGE"
	export BUILD_STATUS=0 INSTALL_STATUS=0

	chezmoi execute-template \
		--source "$PWD" \
		--destination "$HOME" \
		--file "$PWD/home/.chezmoiscripts/macos/run_before_install_universal-control.sh.tmpl" \
		>"$SCRIPT"
	chmod +x "$SCRIPT"
}
cleanup() { /usr/bin/trash "$WORK_DIR"; }
BeforeEach 'setup'
AfterEach 'cleanup'

run_deploy() { "$SCRIPT"; }
run_twice() { run_deploy && run_deploy; }
run_after_source_change() {
	run_deploy || return
	printf 'changed package input\n' >"$PACKAGE/Sources/input.swift"
	run_deploy
}
run_with_unexpected_archive() {
	run_deploy || return
	mv "$RELEASE/universal-control-receiver.app.zip" "$RELEASE/other.app.zip" || return
	run_deploy
}
run_with_unrelated_file() {
	run_deploy || return
	printf 'keep me\n' >"$RELEASE/notes"
	printf 'change\n' >"$PACKAGE/Sources/input.swift"
	run_deploy
}
run_after_build_output_change() {
	run_deploy || return
	mkdir -p "$PACKAGE/.build/debug" "$PACKAGE/Tests"
	touch "$PACKAGE/Tests/OnlyTests.swift" "$PACKAGE/Sources/.DS_Store"
	printf 'build output\n' >"$PACKAGE/.build/debug/output"
	printf 'stale output\n' >"$PACKAGE/dist/ignored"
	run_deploy
}
run_failed_build() {
	run_deploy || return
	printf 'changed package input\n' >"$PACKAGE/Sources/input.swift"
	BUILD_STATUS=1 run_deploy
}
run_alternate_destination() {
	HOME="$WORK_DIR/alternate" run_deploy
}
readlink_cli() { /usr/bin/readlink "$CLI"; }
run_with_unrelated_cli() {
	mkdir -p "${CLI%/*}"
	printf '%s\n' "$UNRELATED" >"$CLI"
	run_deploy
}
run_with_unrelated_link() {
	mkdir -p "${CLI%/*}"
	ln -s "$HOME/other" "$CLI"
	run_deploy
}
run_failed_staged_install() {
	run_deploy || return
	printf 'changed package input\n' >"$PACKAGE/Sources/input.swift"
	printf '# changed release\n' >>"$PACKAGE/release/universal-control"
	INSTALL_STATUS=1 run_deploy
}
run_with_failed_cli_link() {
	mkdir -p "${CLI%/*}"
	chmod 0555 "${CLI%/*}"
	run_deploy
	local status=$?
	chmod 0755 "${CLI%/*}"
	return "$status"
}
run_with_failed_cli_link_after_active_release() {
	run_deploy || return
	/usr/bin/trash "$CLI"
	printf 'changed package input\n' >"$PACKAGE/Sources/input.swift"
	chmod 0555 "${CLI%/*}"
	run_deploy
	local status=$?
	chmod 0755 "${CLI%/*}"
	return "$status"
}
run_after_runtime_removal() {
	mkdir -p "$HOME/Library/Application Support/universal-control"
	printf 'runtime\n' >"$HOME/Library/Application Support/universal-control/runtime"
	run_deploy || return
	/usr/bin/trash "$HOME/Library/Application Support/universal-control"
	run_deploy
}
run_without_release_marker() {
	run_deploy || return
	/usr/bin/trash "$RELEASE/.source-digest"
	run_deploy
}

It 'deploys once and skips unchanged package inputs'
When call run_twice
The status should be success
The contents of file "$BUILD_COUNT" should equal '1'
The contents of file "$INSTALL_COUNT" should equal '1'
The result of function readlink_cli should equal "$RELEASE/universal-control"
The path "$RELEASE/.source-digest" should be exist
End

It 'redeploys once after a package input changes'
When call run_after_source_change
The status should be success
The stderr should include 'Deploying Universal Control'
The contents of file "$BUILD_COUNT" should equal '2'
The contents of file "$INSTALL_COUNT" should equal '2'
End

It 'rejects an unexpected archive even when the digest matches'
When call run_with_unexpected_archive
The status should be failure
The stderr should include 'refusing to replace'
The contents of file "$INSTALL_COUNT" should equal '1'
The path "$RELEASE/other.app.zip" should be exist
End

It 'ignores tests, editor files and build output in the package digest'
When call run_after_build_output_change
The status should be success
The stderr should include 'Deploying Universal Control'
The contents of file "$BUILD_COUNT" should equal '1'
The contents of file "$INSTALL_COUNT" should equal '1'
End

It 'preserves the active release when the build fails'
When call run_failed_build
The status should be failure
The stderr should include 'active release was preserved'
The contents of file "$BUILD_COUNT" should equal '2'
The contents of file "$INSTALL_COUNT" should equal '1'
The contents of file "$RELEASE/universal-control" should include 'release-cli'
The result of function readlink_cli should equal "$RELEASE/universal-control"
End

It 'skips alternate destinations without building'
When call run_alternate_destination
The status should be success
The stderr should include 'Deploying Universal Control'
The contents of file "$BUILD_COUNT" should equal '0'
The path "$RELEASE" should not be exist
End

It 'rejects an unrelated CLI without building'
When call run_with_unrelated_cli
The status should be failure
The stderr should include 'unrelated CLI'
The contents of file "$BUILD_COUNT" should equal '0'
The contents of file "$CLI" should equal "$UNRELATED"
End

It 'preserves a dangling link to an unrelated target'
When call run_with_unrelated_link
The status should be failure
The stderr should include 'unrelated CLI'
The contents of file "$BUILD_COUNT" should equal '0'
The result of function readlink_cli should equal "$HOME/other"
End

It 'leaves unrelated files in the release alone'
When call run_with_unrelated_file
The status should be failure
The stderr should include 'refusing to replace'
The contents of file "$RELEASE/notes" should equal 'keep me'
The contents of file "$INSTALL_COUNT" should equal '1'
End

It 'preserves the previous release when staged installation fails'
When call run_failed_staged_install
The status should be failure
The stderr should include 'staged Universal Control install failed'
The stderr should include 'rerun chezmoi apply'
The contents of file "$BUILD_COUNT" should equal '2'
The contents of file "$INSTALL_COUNT" should equal '2'
The contents of file "$RELEASE/universal-control" should include 'release-cli'
The contents of file "$RELEASE/universal-control" should not include 'changed release'
The result of function readlink_cli should equal "$RELEASE/universal-control"
End

It 'reports managed CLI link activation failure'
When call run_with_failed_cli_link
The status should be failure
The stderr should include 'could not activate the managed CLI link'
The stderr should include 'runtime may have changed'
The path "$CLI" should not be exist
The path "$RELEASE" should not be exist
End

It 'restores the active release when CLI link activation fails'
When call run_with_failed_cli_link_after_active_release
The status should be failure
The stderr should include 'could not activate the managed CLI link'
The stderr should include 'runtime may have changed'
The contents of file "$BUILD_COUNT" should equal '2'
The contents of file "$INSTALL_COUNT" should equal '2'
The contents of file "$RELEASE/universal-control" should include 'release-cli'
The path "$CLI" should not be exist
The path "$RELEASE" should be exist
End

It 'skips deployment with an unchanged digest when the runtime is absent'
When call run_after_runtime_removal
The status should be success
The contents of file "$BUILD_COUNT" should equal '1'
The contents of file "$INSTALL_COUNT" should equal '1'
The path "$HOME/Library/Application Support/universal-control" should not be exist
The result of function readlink_cli should equal "$RELEASE/universal-control"
End

It 'rejects a managed release without its ownership marker'
When call run_without_release_marker
The status should be failure
The stderr should include 'unmanaged or incomplete release'
The contents of file "$BUILD_COUNT" should equal '1'
The contents of file "$INSTALL_COUNT" should equal '1'
End
End
