#!/usr/bin/env bash
# shellcheck shell=bash

source "$PWD/spec/support/universal_control_peer_fixtures.sh"

Describe 'universal-control-handoff.sh'
setup() {
	WORK_DIR="$(mktemp -d)"
	export HOME="$WORK_DIR"
	STATE_DIR="$HOME/Library/Application Support/universal-control"
	mkdir -p "$STATE_DIR"
	COMMANDS_FILE="$WORK_DIR/commands"
	SCRIPT="$WORK_DIR/universal-control-handoff.sh"
	cp home/private_dot_config/private_karabiner/executable_universal-control-handoff.sh "$SCRIPT"
	chmod +x "$SCRIPT"
	: >"$COMMANDS_FILE"
	export COMMANDS_FILE SCRIPT WORK_DIR

	cat >"$STATE_DIR/universal-control-handoff-client" <<'STUB'
#!/usr/bin/env bash
printf 'client %s\n' "$*" >> "$COMMANDS_FILE"
case "${1:-}" in
    status)
        if [[ -f "$WORK_DIR/returned" ]]; then POINTER_STATE=local; fi
        printf '%s\n' "$POINTER_STATE" ;;
    ready|stage-west|stage-east) ;;
    west|east|return-west|return-east)
        if [[ -n "${SLOW_RETURN:-}" ]]; then
            sleep 0.2
            : >"$WORK_DIR/returned"
        fi
        exit "$MOVE_STATUS" ;;
    focus-local|focus-remote) exit "${KEYBOARD_STATUS:-0}" ;;
    *) exit 64 ;;
esac
STUB
	cat >"$WORK_DIR/universal-control-center" <<'STUB'
#!/usr/bin/env bash
printf 'center %s\n' "$*" >> "$COMMANDS_FILE"
case "${1:-}" in
    validate) exit "${VALIDATE_STATUS:-0}" ;;
    arrive|send) exit "${CENTER_STATUS:-0}" ;;
    *) exit 64 ;;
esac
STUB
	cat >"$WORK_DIR/yabai" <<'STUB'
#!/usr/bin/env bash
printf 'yabai %s\n' "$*" >> "$COMMANDS_FILE"
if [[ "${2:-}" == query && "${3:-}" == --displays && "${4:-}" == --display &&
    ( "${5:-}" == west || "${5:-}" == east ) ]]; then
    if [[ "$YABAI_RESULT" == neighbor ]]; then
        printf '%s\n' '{"id":42}'
        exit 0
    fi
    if [[ "$YABAI_RESULT" == malformed ]]; then
        printf '%s\n' '{}'
        exit 0
    fi
    if [[ "$YABAI_RESULT" == edge ]]; then
        printf 'could not locate a %sward display.\n' "$5"
    else
        printf '%s\n' 'unexpected yabai failure.'
    fi
    exit 1
fi
if [[ "${2:-}" == query && "${3:-}" == --displays && "${4:-}" == --display ]]; then
    printf '{"id":%s}\n' "${DISPLAY_ID:-42}"
    exit 0
fi
STUB
	chmod +x "$STATE_DIR/universal-control-handoff-client" "$WORK_DIR/universal-control-center" "$WORK_DIR/yabai"

	POINTER_STATE=local
	YABAI_RESULT=neighbor
	MOVE_STATUS=0
	CENTER_STATUS=0
	KEYBOARD_STATUS=0
	VALIDATE_STATUS=0
	DISPLAY_ID=42
	export DISPLAY_ID VALIDATE_STATUS POINTER_STATE YABAI_RESULT MOVE_STATUS CENTER_STATUS KEYBOARD_STATUS
	PATH="$WORK_DIR:$PATH"
	export PATH
}
cleanup() { /usr/bin/trash "$WORK_DIR"; }
BeforeEach 'setup'
AfterEach 'cleanup'

commands() { cat "$COMMANDS_FILE"; }
run_handoff() { bash "$SCRIPT" "$1"; }
run_overlapping() {
	local first
	export POINTER_STATE=remote SLOW_RETURN=1
	bash "$SCRIPT" east &
	first=$!
	bash "$SCRIPT" east || return 1
	wait "$first"
}
run_layout_change() {
	bash "$SCRIPT" west || return 1
	bash "$SCRIPT" west || return 1
	YABAI_RESULT=edge DISPLAY_ID=43 bash "$SCRIPT" west
}
run_owner_route() {
	POINTER_STATE=remote bash "$SCRIPT" east || return 1
	bash "$SCRIPT" east || return 1
	YABAI_RESULT=edge DISPLAY_ID=43 bash "$SCRIPT" east
}
set_missing_client() {
	mv "$STATE_DIR/universal-control-handoff-client" "$STATE_DIR/universal-control-handoff-client.disabled"
}

It 'focuses a local west display first'
When run run_handoff west
The status should be success
The result of function commands should include 'yabai -m display --focus west'
The result of function commands should not include 'client west'
End

It 'focuses a local east display first'
When run run_handoff east
The status should be success
The result of function commands should include 'yabai -m display --focus east'
The result of function commands should not include 'client east'
End

Context 'when the handoff client is not installed'
Before 'set_missing_client'

It 'falls back to local Yabai display focus'
When run run_handoff west
The status should be success
The result of function commands should include 'yabai -m display --focus west'
The result of function commands should not include 'client status'
End

It 'stops cleanly at an unpaired edge without a client'
YABAI_RESULT=edge
When run run_handoff west
The status should be success
The result of function commands should not include '--focus'
End
End

It 'reads the new pointer state after an overlapping return finishes'
When run run_overlapping
The status should be success
The result of function commands should equal 'client status
client return-east
center arrive
client focus-local
client status
yabai -m query --displays --display east
yabai -m display --focus east'
End

It 'keeps the west peer when a local neighbor disappears and the active display changes'
universal_control_write_peer "$STATE_DIR/universal-control-center-west" peer.example
When run run_layout_change
The status should be success
The result of function commands should equal 'client status
yabai -m query --displays --display west
yabai -m display --focus west
client status
yabai -m query --displays --display west
yabai -m display --focus west
client status
yabai -m query --displays --display west
center validate west
client ready
yabai -m query --displays --display
client stage-west 43
client west
center send west
client focus-remote'
End

configure_west_edge() {
	YABAI_RESULT=edge
	universal_control_write_peer "$STATE_DIR/universal-control-center-west" peer.example
	export YABAI_RESULT
}
Context 'when a configured west edge is available'
Before 'configure_west_edge'

It 'does not assume an unknown pointer state is local'
POINTER_STATE=unknown
When run run_handoff west
The status should be failure
The stderr should include 'could not read pointer state'
The result of function commands should equal 'client status'
End

It 'rejects a malformed local display lookup before moving'
YABAI_RESULT=malformed
When run run_handoff west
The status should be failure
The stderr should include 'invalid display lookup'
The result of function commands should not include '--focus'
The result of function commands should not include 'client west'
End

It 'stops before staging when the receiver rejects a peer'
VALIDATE_STATUS=1
When run run_handoff west
The status should be failure
The result of function commands should include 'center validate west'
The result of function commands should not include 'client stage-west'
The result of function commands should not include 'client west'
End

It 'crosses a configured outbound edge and completes arrival and keyboard transfer'
When run run_handoff west
The status should be success
The result of function commands should include 'client ready'
The result of function commands should include 'client stage-west 42'
The result of function commands should include 'client west'
The result of function commands should include 'center send west'
The result of function commands should include 'client focus-remote'
End
End

It 'stays in the domain at an unpaired outer edge'
YABAI_RESULT=edge
When run run_handoff east
The status should be success
The result of function commands should not include 'client east'
The result of function commands should not include 'center send east'
End

It 'returns through the owner and stages the current display before crossing east'
universal_control_write_peer "$STATE_DIR/universal-control-center-east" mac-2.local
When run run_owner_route
The status should be success
The result of function commands should equal 'client status
client return-east
center arrive
client focus-local
client status
yabai -m query --displays --display east
yabai -m display --focus east
client status
yabai -m query --displays --display east
center validate east
client ready
yabai -m query --displays --display
client stage-east 43
client east
center send east
client focus-remote'
End

It 'does not cross after a non-neighbor Yabai failure'
YABAI_RESULT=failure
When run run_handoff west
The status should be failure
The stderr should include 'unexpected yabai failure.'
The result of function commands should not include 'client west'
End

It 'reports an outbound movement timeout'
configure_west_edge
MOVE_STATUS=1
When run run_handoff west
The status should be failure
The result of function commands should include 'client west'
The result of function commands should not include 'center send west'
The result of function commands should not include 'client focus-remote'
End

Context 'when the pointer is remote'
set_remote() {
	POINTER_STATE=remote
	export POINTER_STATE
}
Before 'set_remote'

It 'returns from a remote domain and runs local arrival and keyboard transfer'
When run run_handoff west
The status should be success
The result of function commands should include 'client return-west'
The result of function commands should include 'center arrive'
The result of function commands should include 'client focus-local'
End

It 'reports both failures after a successful return'
CENTER_STATUS=1
KEYBOARD_STATUS=1
When run run_handoff east
The status should be failure
The result of function commands should include 'client focus-local'
The stderr should include 'pointer crossed but destination arrival failed'
The stderr should include 'click the destination manually'
End

It 'treats a remote boundary exit as a clean outer edge'
MOVE_STATUS=2
When run run_handoff west
The status should be success
The result of function commands should include 'client return-west'
The result of function commands should not include 'center arrive'
The result of function commands should not include 'client focus-local'
End
End

It 'still transfers the keyboard after arrival fails'
configure_west_edge
CENTER_STATUS=1
When run run_handoff west
The status should be failure
The result of function commands should include 'center send west'
The result of function commands should include 'client focus-remote'
The stderr should include 'destination arrival failed'
End

It 'reports keyboard failure after successful arrival'
configure_west_edge
KEYBOARD_STATUS=1
When run run_handoff west
The status should be failure
The result of function commands should include 'center send west'
The result of function commands should include 'client focus-remote'
The stderr should include 'keyboard transfer failed'
End
End
