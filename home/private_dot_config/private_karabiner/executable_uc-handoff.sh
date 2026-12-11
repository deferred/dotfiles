#!/usr/bin/env bash
set -euo pipefail

export PATH='/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin'
helper='/Library/PrivilegedHelperTools/local.uc-handoff'
config_dir="$(dirname "$0")"
client="$config_dir/uc-handoff-client"
center_client="$config_dir/uc-center"
socket='/var/run/local.uc-handoff.sock'
direction=${1:-}
case "$direction" in
    east|west) ;;
    *) exit 64 ;;
esac

cross() {
    if [[ -S "$socket" ]]; then
        "$client" "$1"
    elif [[ "$1" == east || "$1" == west ]]; then
        /usr/bin/sudo -n "$helper" "$1"
    else
        return 1
    fi
}

focus_keyboard() {
    if [[ -f "$config_dir/uc-keyboard-focus" && -S "$socket" ]]; then
        "$client" "focus-$1"
    fi
}

if [[ ! -x "$client" ]]; then
    exec yabai -m display --focus "$direction"
fi

has_neighbor() {
    [[ -f "$config_dir/uc-marker-$1" || -f "$config_dir/uc-center-$1" ]]
}

pointer=$("$client" status)
configured=false
if has_neighbor west || has_neighbor east; then
    configured=true
fi

if [[ "$pointer" == remote ]]; then
    if [[ "$direction" == east ]]; then
        if [[ "$configured" == true ]] && ! has_neighbor west; then exit 0; fi
        cross east
    else
        has_neighbor east || exit 0
        cross return-west
    fi
    display_id=$(yabai -m query --displays --display mouse | jq -er '.id | select(type == "number")')
    "$client" center "$display_id"
    focus_status=0
    focus_keyboard local || focus_status=$?
    if [[ -x "$config_dir/uc-focus-display.sh" ]]; then
        "$config_dir/uc-focus-display.sh" "$display_id"
    fi
    exit "$focus_status"
fi

if result=$(yabai -m query --displays --display "$direction" 2>&1); then
    exec yabai -m display --focus "$direction"
fi

if [[ "$result" != "could not locate a ${direction}ward display." ]]; then
    printf 'uc-handoff: %s\n' "$result" >&2
    exit 1
fi

if has_neighbor "$direction" || [[ "$direction" == west && "$configured" == false ]]; then
    if [[ -S "$socket" ]]; then
        "$client" ready
    fi
    display_id=$(yabai -m query --displays --display | jq -er '.id | select(type == "number")')
    if [[ -f "$config_dir/uc-marker-$direction" && -S "$socket" ]]; then
        "$client" "stage-$direction" "$display_id"
        cross "mark-$direction"
        focus_keyboard remote
        exit 0
    elif [[ "$direction" == east ]]; then
        [[ -S "$socket" ]] || exit 1
        "$client" stage-east "$display_id"
        cross cross-east
    else
        "$client" stage-west "$display_id"
        cross west
    fi
    if [[ -x "$center_client" && -f "$config_dir/uc-center-$direction" ]]; then
        "$center_client" send "$direction"
    fi
    focus_keyboard remote
fi
