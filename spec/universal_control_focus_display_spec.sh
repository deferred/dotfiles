#!/usr/bin/env bash
# shellcheck shell=bash

Describe 'universal-control-focus-display.sh'
setup() {
	WORK_DIR="$(mktemp -d)"
	COMMANDS_FILE="$WORK_DIR/commands"
	SCRIPT="$PWD/home/private_dot_config/private_karabiner/executable_universal-control-focus-display.sh"
	export COMMANDS_FILE SCRIPT
	cat >"$WORK_DIR/yabai" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$COMMANDS_FILE"
case "$*" in
    '-m query --displays id,index')
        printf '%s\n' '[{"id":42,"index":3}]'
        ;;
    '-m query --windows id,display,role,root-window,has-ax-reference,is-visible --window mouse')
        if [[ "$FOCUS_CASE" == fallback ]]; then
            printf '%s\n' 'could not locate a window below the cursor.' >&2
            exit 1
        fi
        if [[ "$FOCUS_CASE" == lookup-failure ]]; then
            printf '%s\n' 'connection failed' >&2
            exit 1
        fi
        if [[ "$FOCUS_CASE" == under-pointer || "$FOCUS_CASE" == preferred-failure ]]; then
            printf '%s\n' '{"id":501,"display":3,"role":"AXWindow","root-window":true,"has-ax-reference":true,"is-visible":true}'
        else
            printf '%s\n' '{"id":502,"display":3,"role":"AXButton","root-window":false,"has-ax-reference":true,"is-visible":true}'
        fi
        ;;
    '-m query --spaces index,is-visible --display 3')
        printf '%s\n' '[{"index":7,"is-visible":true}]'
        ;;
    '-m query --windows id,display,role,root-window,has-ax-reference,is-visible --space 7')
        if [[ "$FOCUS_CASE" == fallback ]]; then
            printf '%s\n' '[
                {"id":599,"display":1,"role":"AXWindow","root-window":true,"has-ax-reference":true,"is-visible":true},
                {"id":600,"display":3,"role":"AXWindow","root-window":true,"has-ax-reference":true,"is-visible":false},
                {"id":601,"display":3,"role":"AXWindow","root-window":true,"has-ax-reference":true,"is-visible":true},
                {"id":602,"display":3,"role":"AXWindow","root-window":true,"has-ax-reference":true,"is-visible":true}]'
        elif [[ "$FOCUS_CASE" == truncated ]]; then
            exit 0
        else
            printf '%s\n' '[]'
        fi
        ;;
    '-m window --focus 501')
        [[ "$FOCUS_CASE" != preferred-failure ]]
        ;;
    '-m window --focus 601')
        ;;
esac
STUB
	chmod +x "$WORK_DIR/yabai"
	PATH="$WORK_DIR:$PATH"
	export PATH
}
cleanup() { rm -rf "$WORK_DIR"; }
BeforeEach 'setup'
AfterEach 'cleanup'

commands() { cat "$COMMANDS_FILE"; }
run_focus() { bash "$SCRIPT" 42; }

It 'reports a failed mouse lookup instead of treating it as empty space'
export FOCUS_CASE=lookup-failure
When run run_focus
The status should be failure
The stderr should include 'connection failed'
The result of function commands should not include '--space 7'
End

It 'does not confuse a missing response with an empty list of windows'
export FOCUS_CASE=truncated
When run run_focus
The status should be failure
The result of function commands should not include '--focus'
End

Context 'when an eligible window is under the pointer'
set_under_pointer() {
	FOCUS_CASE=under-pointer
	export FOCUS_CASE
}
Before 'set_under_pointer'

It 'focuses that window'
When run run_focus
The status should be success
The result of function commands should include '-m window --focus 501'
The result of function commands should not include '--space 7'
End
End

Context 'when the eligible window under the pointer cannot be focused'
set_preferred_failure() {
	FOCUS_CASE=preferred-failure
	export FOCUS_CASE
}
Before 'set_preferred_failure'

It 'reports the focus failure without using a fallback window'
When run run_focus
The status should be failure
The result of function commands should include '-m window --focus 501'
The result of function commands should not include '-m window --focus 601'
End
End

Context 'when the pointer is over empty space'
set_fallback() {
	FOCUS_CASE=fallback
	export FOCUS_CASE
}
Before 'set_fallback'

It 'focuses the first eligible visible window'
When run run_focus
The status should be success
The result of function commands should include '-m window --focus 601'
End
End

Context 'when the display has no eligible visible windows'
set_empty() {
	FOCUS_CASE=empty
	export FOCUS_CASE
}
Before 'set_empty'

It 'leaves the pointer centered and succeeds'
When run run_focus
The status should be success
The result of function commands should not include '--focus'
End
End
End
