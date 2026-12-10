#!/bin/bash
set -euo pipefail

export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
display_id=${1:-}
[[ "$display_id" =~ ^[1-9][0-9]*$ ]] || exit 64

if ! command -v yabai >/dev/null || ! command -v jq >/dev/null; then
    printf 'uc-focus-display: yabai and jq are required to focus windows\n' >&2
    exit 1
fi

display=$(yabai -m query --displays id,index,has-focus | jq -ce --argjson id "$display_id" 'first(.[] | select(.id == $id))')
index=$(jq -er '.index | select(. > 0)' <<< "$display")
if jq -e '."has-focus" == false' <<< "$display" >/dev/null; then
    exec yabai -m display --focus "$index"
fi

space=$(yabai -m query --spaces index,is-visible --display "$index" | jq -r 'first(.[] | select(."is-visible") | .index)')
[[ -n "$space" ]] || exit 0
window=$(yabai -m query --windows id,display,role,root-window,has-ax-reference,is-visible --space "$space" |
    jq -r --argjson index "$index" 'first(.[] | select(.display == $index and ."is-visible" and ."has-ax-reference"
        and .role == "AXWindow" and ."root-window") | .id)')
[[ -n "$window" ]] || exit 0
exec yabai -m window --focus "$window"
