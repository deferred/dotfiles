#!/usr/bin/env bash
# shellcheck shell=bash

Describe 'uc-focus-display.sh'
setup() {
    WORK_DIR="$(mktemp -d)"
    COMMANDS_FILE="$WORK_DIR/commands"
    SCRIPT="$PWD/home/private_dot_config/private_karabiner/executable_uc-focus-display.sh"
    export COMMANDS_FILE SCRIPT
    cat > "$WORK_DIR/yabai" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$COMMANDS_FILE"
case "$*" in
    '-m query --displays id,index')
        printf '%s\n' '[{"id":42,"index":3}]'
        ;;
    '-m query --windows id,display,role,root-window,has-ax-reference,is-visible --window mouse')
        if [[ "$FOCUS_CASE" == under-pointer ]]; then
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
            printf '%s\n' '[{"id":601,"display":3,"role":"AXWindow","root-window":true,"has-ax-reference":true,"is-visible":true}]'
        else
            printf '%s\n' '[]'
        fi
        ;;
    '-m window --focus 501'|'-m window --focus 601')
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

Context 'when an eligible window is under the pointer'
set_under_pointer() { FOCUS_CASE=under-pointer; export FOCUS_CASE; }
Before 'set_under_pointer'

It 'focuses that window'
    When run run_focus
    The status should be success
    The result of function commands should include '-m window --focus 501'
    The result of function commands should not include '--space 7'
End
End

Context 'when the pointer is over empty space'
set_fallback() { FOCUS_CASE=fallback; export FOCUS_CASE; }
Before 'set_fallback'

It 'focuses the first eligible visible window'
    When run run_focus
    The status should be success
    The result of function commands should include '-m window --focus 601'
End
End

Context 'when the display has no eligible visible windows'
set_empty() { FOCUS_CASE=empty; export FOCUS_CASE; }
Before 'set_empty'

It 'leaves the pointer centered and succeeds'
    When run run_focus
    The status should be success
    The result of function commands should not include '--focus'
End
End
End
