#!/usr/bin/env bash
# shellcheck shell=bash

Describe 'private_universal-control-handoff.c'
setup() {
	WORK_DIR="$(mktemp -d)"
	TEST_BIN="$WORK_DIR/universal-control-handoff-helper-test"
	/usr/bin/xcrun clang -std=c17 -Wall -Wextra -Werror -framework CoreGraphics \
		-o "$TEST_BIN" spec/universal_control_handoff_helper_test.c
	export TEST_BIN
}
cleanup() { /usr/bin/trash "$WORK_DIR" >/dev/null 2>&1 || true; }
BeforeEach 'setup'
AfterEach 'cleanup'

run_helper() { "$TEST_BIN"; }

It 'checks directional crossings, timeouts and keyboard correction'
When run run_helper
The status should be success
End
End
