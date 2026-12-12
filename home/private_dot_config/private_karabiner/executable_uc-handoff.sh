#!/usr/bin/env bash
set -euo pipefail

export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
config_dir="$(dirname "$0")"
client="$config_dir/uc-handoff-client"
center_client="$config_dir/uc-center"
direction=${1:-}
case "$direction" in
    east|west) ;;
    *) exit 64 ;;
esac

if [[ ! -x "$client" ]]; then
    exec yabai -m display --focus "$direction"
fi

finish_crossing() {
    local arrival_status=0 keyboard_status=0
    if [[ "$1" == send ]]; then
        "$center_client" send "$direction" || arrival_status=$?
    else
        "$center_client" arrive || arrival_status=$?
    fi
    "$client" "$2" || keyboard_status=$?
    if (( arrival_status != 0 )); then
        printf 'uc-handoff: pointer crossed but destination arrival failed.\n' >&2
    fi
    if (( keyboard_status != 0 )); then
        printf 'uc-handoff: pointer crossed but keyboard transfer failed; click the destination manually.\n' >&2
    fi
    if (( arrival_status != 0 || keyboard_status != 0 )); then
        return 1
    fi
}

if ! pointer=$("$client" status); then
    printf 'uc-handoff: could not read pointer state.\n' >&2
    exit 1
fi

if [[ "$pointer" == remote ]]; then
    move_status=0
    "$client" "$direction" || move_status=$?
    if (( move_status == 2 )); then
        exit 0
    fi
    if (( move_status != 0 )); then
        exit "$move_status"
    fi
    finish_crossing arrive focus-local
    exit $?
fi

if result=$(yabai -m query --displays --display "$direction" 2>&1); then
    exec yabai -m display --focus "$direction"
fi

if [[ "$result" != "could not locate a ${direction}ward display." ]]; then
    printf 'uc-handoff: %s\n' "$result" >&2
    exit 1
fi

[[ -f "$config_dir/uc-center-$direction" ]] || exit 0
"$client" ready
display_id=$(yabai -m query --displays --display | jq -er '.id | select(type == "number")')
"$client" "stage-$direction" "$display_id"
move_status=0
"$client" "$direction" || move_status=$?
if (( move_status != 0 )); then
    exit "$move_status"
fi
finish_crossing send focus-remote
