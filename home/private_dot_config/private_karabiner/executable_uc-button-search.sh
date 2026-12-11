#!/bin/bash
set -euo pipefail

config_dir="$(dirname "$0")"
client="$config_dir/uc-handoff-client"

if [[ ! -t 0 ]]; then
    printf 'Run this test in Terminal on Mac 1.\n' >&2
    exit 1
fi
if [[ -f "$config_dir/uc-keyboard-focus" ]]; then
    printf 'Disable the uc-keyboard-focus flag before testing.\n' >&2
    exit 1
fi
"$client" ready

works=6
fails=31
button=16
while (( fails - works > 1 )); do
    printf '\nButton %d (working: %d; failed: %d).\n' "$button" "$works" "$fails"
    printf 'Click this Terminal on Mac 1 and press Enter.\n'
    printf 'Then you have 8 seconds to move the pointer to a blank spot on Mac 2 without clicking.\n'
    read -r
    sleep 8
    if "$client" probe-button "$button"; then
        works=$button
    else
        result=$?
        if (( result != 2 )); then
            printf 'Test stopped. This trial did not produce a valid result.\n' >&2
            exit "$result"
        fi
        fails=$button
    fi
    button=$(( (works + fails) / 2 ))
done

printf '\nHighest working button found: %d. Next button failed: %d.\n' "$works" "$fails"
