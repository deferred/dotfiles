#!/usr/bin/env bash
# shellcheck shell=bash

Describe 'uc-handoff.sh'
setup() {
    WORK_DIR="$(mktemp -d)"
    COMMANDS_FILE="$WORK_DIR/commands"
    FOCUS_FILE="$WORK_DIR/focus"
    SCRIPT="$WORK_DIR/uc-handoff.sh"
    cp home/private_dot_config/private_karabiner/executable_uc-handoff.sh "$SCRIPT"
    chmod +x "$SCRIPT"
    : > "$COMMANDS_FILE"
    : > "$FOCUS_FILE"
    export COMMANDS_FILE FOCUS_FILE SCRIPT

    cat > "$WORK_DIR/uc-handoff-client" <<'STUB'
#!/usr/bin/env bash
printf 'client %s\n' "$*" >> "$COMMANDS_FILE"
case "${1:-}" in
    status) printf '%s\n' "$POINTER_STATE" ;;
    ready|stage-west|stage-east) ;;
    west|east) exit "${MOVE_STATUS:-0}" ;;
    focus-local|focus-remote) exit "${KEYBOARD_STATUS:-0}" ;;
    *) exit 64 ;;
esac
STUB
    cat > "$WORK_DIR/uc-center" <<'STUB'
#!/usr/bin/env bash
printf 'center %s\n' "$*" >> "$COMMANDS_FILE"
case "${1:-}" in
    arrive|send) exit "${CENTER_STATUS:-0}" ;;
    *) exit 64 ;;
esac
STUB
    cat > "$WORK_DIR/yabai" <<'STUB'
#!/usr/bin/env bash
printf 'yabai %s\n' "$*" >> "$COMMANDS_FILE"
if [[ "${2:-}" == query && "${3:-}" == --displays && "${4:-}" == --display &&
    ( "${5:-}" == west || "${5:-}" == east ) ]]; then
    if [[ "$YABAI_RESULT" == neighbor ]]; then
        printf '%s\n' '{"id":42}'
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
    printf '%s\n' '{"id":42}'
    exit 0
fi
if [[ "${2:-}" == display && "${3:-}" == --focus ]]; then
    printf '%s\n' "$4" >> "$FOCUS_FILE"
fi
STUB
    chmod +x "$WORK_DIR/uc-handoff-client" "$WORK_DIR/uc-center" "$WORK_DIR/yabai"

    POINTER_STATE=local
    YABAI_RESULT=neighbor
    MOVE_STATUS=0
    CENTER_STATUS=0
    KEYBOARD_STATUS=0
    export POINTER_STATE YABAI_RESULT MOVE_STATUS CENTER_STATUS KEYBOARD_STATUS
    PATH="$WORK_DIR:$PATH"
    export PATH
}
cleanup() { rm -rf "$WORK_DIR"; }
BeforeEach 'setup'
AfterEach 'cleanup'

commands() { cat "$COMMANDS_FILE"; }
focus_count() { wc -l < "$FOCUS_FILE" | tr -d ' '; }
run_handoff() { bash "$SCRIPT" "$1"; }
run_local_chain() {
    bash "$SCRIPT" west
    bash "$SCRIPT" west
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

It 'visits several local displays through repeated calls'
    When run run_local_chain
    The status should be success
    The result of function focus_count should equal 2
End

configure_west_edge() {
    YABAI_RESULT=edge
    printf 'peer.example\n%s\n' '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef' > "$WORK_DIR/uc-center-west"
    export YABAI_RESULT
}
Context 'when a configured west edge is available'
Before 'configure_west_edge'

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

Context 'when the requested edge has no peer'
set_outer_edge() { YABAI_RESULT=edge; export YABAI_RESULT; }
Before 'set_outer_edge'

It 'stays in the domain at an unpaired outer edge'
    When run run_handoff east
    The status should be success
    The result of function commands should not include 'client east'
    The result of function commands should not include 'center send east'
End
End

Context 'when Yabai reports a non-neighbor failure'
set_yabai_failure() { YABAI_RESULT=failure; export YABAI_RESULT; }
Before 'set_yabai_failure'

It 'does not cross after a non-neighbor Yabai failure'
    When run run_handoff west
    The status should be failure
    The stderr should include 'unexpected yabai failure.'
    The result of function commands should not include 'client west'
End
End

Context 'when outbound movement times out'
set_outbound_timeout() {
    configure_west_edge
    MOVE_STATUS=1
    export MOVE_STATUS
}
Before 'set_outbound_timeout'

It 'reports an outbound movement timeout'
    When run run_handoff west
    The status should be failure
    The result of function commands should include 'client west'
    The result of function commands should not include 'center send west'
    The result of function commands should not include 'client focus-remote'
End
End

Context 'when the pointer is remote'
set_remote() { POINTER_STATE=remote; export POINTER_STATE; }
Before 'set_remote'

It 'returns from a remote domain and runs local arrival and keyboard transfer'
    When run run_handoff west
    The status should be success
    The result of function commands should include 'client west'
    The result of function commands should include 'center arrive'
    The result of function commands should include 'client focus-local'
End
End

Context 'when a remote movement reaches its boundary'
set_remote_boundary() {
    POINTER_STATE=remote
    MOVE_STATUS=2
    export POINTER_STATE MOVE_STATUS
}
Before 'set_remote_boundary'

It 'treats a remote boundary exit as a clean outer edge'
    When run run_handoff west
    The status should be success
    The result of function commands should include 'client west'
    The result of function commands should not include 'center arrive'
    The result of function commands should not include 'client focus-local'
End
End

Context 'when destination arrival fails'
set_arrival_failure() {
    configure_west_edge
    CENTER_STATUS=1
    export CENTER_STATUS
}
Before 'set_arrival_failure'

It 'still transfers the keyboard after arrival fails'
    When run run_handoff west
    The status should be failure
    The result of function commands should include 'center send west'
    The result of function commands should include 'client focus-remote'
    The stderr should include 'destination arrival failed'
End
End

Context 'when keyboard transfer fails'
set_keyboard_failure() {
    configure_west_edge
    KEYBOARD_STATUS=1
    export KEYBOARD_STATUS
}
Before 'set_keyboard_failure'

It 'reports keyboard failure after successful arrival'
    When run run_handoff west
    The status should be failure
    The result of function commands should include 'center send west'
    The result of function commands should include 'client focus-remote'
    The stderr should include 'keyboard transfer failed'
End
End
End
