#!/usr/bin/env bash
# shellcheck shell=bash

source "$PWD/spec/support/universal_control_peer_fixtures.sh"

Describe 'universal-control-center authentication'
setup() {
	WORK_DIR="$(mktemp -d)"
	RECEIVER="$WORK_DIR/mac-a/universal-control-center.app/Contents/MacOS/universal-control-center"
	SENDER="$WORK_DIR/mac-b/universal-control-center.app/Contents/MacOS/universal-control-center"
	export UNIVERSAL_CONTROL_CENTER_PORT=49373 FOCUS_MARKER="$WORK_DIR/focus-called"
	mkdir -p "$(dirname "$RECEIVER")" "$(dirname "$SENDER")"
	/usr/bin/swiftc -swift-version 6 -warnings-as-errors -D UNIVERSAL_CONTROL_CENTER_TEST \
		-o "$RECEIVER" home/private_dot_config/private_karabiner/private_universal-control-center.swift || return 1
	cp "$RECEIVER" "$SENDER"
	universal_control_write_peer "$WORK_DIR/mac-a/universal-control-center-east" 127.0.0.1
	export HOME="$WORK_DIR"
	mkdir -p "$HOME/.config/karabiner"
	cat >"$HOME/.config/karabiner/universal-control-focus-display.sh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$1" >>"$FOCUS_MARKER"
[[ ! -f "$FOCUS_MARKER.fail" ]]
STUB
	chmod +x "$HOME/.config/karabiner/universal-control-focus-display.sh"
	"$RECEIVER" listen >"$WORK_DIR/stdout" 2>"$WORK_DIR/stderr" &
	RECEIVER_PID=$!
	universal_control_write_peer "$WORK_DIR/mac-b/universal-control-center-west" 127.0.0.1
	for ((i = 0; i < 50; i++)); do
		if "$SENDER" ping west 2>/dev/null; then return 0; fi
		sleep 0.1
	done
	return 1
}
cleanup() {
	if [[ -n "${RECEIVER_PID:-}" ]]; then
		kill "$RECEIVER_PID" 2>/dev/null || true
		wait "$RECEIVER_PID" 2>/dev/null || true
	fi
	/usr/bin/trash "$WORK_DIR"
}
reset_peer() {
	: >"$FOCUS_MARKER"
	if [[ -f "$FOCUS_MARKER.fail" ]]; then /usr/bin/trash "$FOCUS_MARKER.fail"; fi
	universal_control_write_peer "$WORK_DIR/mac-b/universal-control-center-west" 127.0.0.1
}
BeforeAll 'setup'
AfterAll 'cleanup'
BeforeEach 'reset_peer'

# the real sender refuses to send an expired request
send_expired_auth() {
	python3 - "$UNIVERSAL_CONTROL_CENTER_PORT" "$UNIVERSAL_CONTROL_TEST_PAIR_KEY" <<'PY'
import hmac
import socket
import sys

with socket.create_connection(('127.0.0.1', int(sys.argv[1])), timeout=2) as connection:
    challenge = connection.recv(16, socket.MSG_WAITALL)
    request = bytes([1]) + bytes(8 + 16)
    proof = hmac.digest(bytes.fromhex(sys.argv[2]), request + challenge, 'sha256')
    connection.sendall(request + proof)
    expected = bytes([0]) + hmac.digest(bytes.fromhex(sys.argv[2]), request + challenge + bytes([0]), 'sha256')
    if connection.recv(33, socket.MSG_WAITALL) != expected:
        raise SystemExit('expected an explicit rejection')
PY
}
invalid_reply() {
	python3 - "$SENDER" <<'PY'
import os
import socket
import subprocess
import sys

with socket.create_server(('127.0.0.1', 0)) as server:
    server.settimeout(5)
    os.environ['UNIVERSAL_CONTROL_CENTER_PORT'] = str(server.getsockname()[1])
    with subprocess.Popen([sys.argv[1], 'ping', 'west']) as sender:
        connection, _ = server.accept()
        with connection:
            connection.sendall(bytes(16))
            connection.recv(57, socket.MSG_WAITALL)
            connection.sendall(bytes([1]) + bytes(32))
        sys.exit(sender.wait())
PY
}
invalid_peer_files_rejected() {
	local content key="$UNIVERSAL_CONTROL_TEST_PAIR_KEY"
	"$SENDER" validate west || return 1
	for content in "bad host\n$key\n" "mac-b.local $key" "mac-b.local\nnot-a-key\n" \
		"mac-b.local\n+${key:1}\n" "mac-b.local\n\n$key\n" \
		"mac-b.local\n$key\nextra\n" "mac-b.local\n$key\n\n"; do
		printf '%b' "$content" >"$WORK_DIR/mac-b/universal-control-center-west"
		if "$SENDER" validate west 2>/dev/null; then return 1; fi
	done
}
send_and_return() { "$SENDER" send west && "$SENDER" arrive; }

It 'rejects a mismatched pair key without focusing a window'
universal_control_write_peer "$WORK_DIR/mac-b/universal-control-center-west" 127.0.0.1 "$UNIVERSAL_CONTROL_TEST_OTHER_KEY"
When run "$SENDER" send west
The status should be failure
The stderr should include 'denied the request'
The contents of file "$FOCUS_MARKER" should equal ''
End

It 'rejects a success reply with an invalid proof'
When call invalid_reply
The status should be failure
The stderr should include 'invalid reply'
End

It 'rejects an expired authenticated request'
When call send_expired_auth
The status should be success
The contents of file "$FOCUS_MARKER" should equal ''
End

It 'accepts a valid authenticated ping without focusing a window'
When run "$SENDER" ping west
The status should be success
The contents of file "$FOCUS_MARKER" should equal ''
End

It 'passes the destination display to focus on both authenticated and local arrival'
When call send_and_return
The status should be success
The contents of file "$FOCUS_MARKER" should equal $'42\n42'
End

It 'reports a failed focus to the authenticated sender'
: >"$FOCUS_MARKER.fail"
When run "$SENDER" send west
The status should be failure
The stderr should include 'denied the request'
The contents of file "$FOCUS_MARKER" should equal 42
End

It 'accepts a paired peer and rejects malformed files before crossing'
When call invalid_peer_files_rejected
The status should be success
End
End
