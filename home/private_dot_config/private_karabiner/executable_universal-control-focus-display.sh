#!/bin/bash
set -euo pipefail

export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
display_id=${1:-}
[[ "$display_id" =~ ^[1-9][0-9]*$ ]] || exit 64

if ! command -v yabai >/dev/null || ! command -v jq >/dev/null; then
	printf 'universal-control-focus-display: yabai and jq are required to focus windows\n' >&2
	exit 1
fi

index=$(yabai -m query --displays id,index | jq -er --argjson id "$display_id" \
	'first(.[] | select(.id == $id) | .index | select(. > 0))')
properties=id,display,role,root-window,has-ax-reference,is-visible
# shellcheck disable=SC2016 # jq supplies $index
eligible='select(.display == $index and ."is-visible" and ."has-ax-reference" and .role == "AXWindow" and ."root-window") | (.id // empty)'

if under_pointer=$(yabai -m query --windows "$properties" --window mouse 2>&1); then
	window=$(jq -er --argjson index "$index" "($eligible) // \"\"" <<<"$under_pointer")
	if [[ -n "$window" ]]; then exec yabai -m window --focus "$window"; fi
elif [[ "$under_pointer" != 'could not locate a window below the cursor.' ]]; then
	printf 'universal-control-focus-display: mouse window lookup failed: %s\n' "$under_pointer" >&2
	exit 1
fi

space=$(yabai -m query --spaces index,is-visible --display "$index" | jq -er 'first(.[] | select(."is-visible") | .index) // ""')
[[ -n "$space" ]] || exit 0
window=$(yabai -m query --windows "$properties" --space "$space" |
	jq -er --argjson index "$index" "first(.[] | $eligible) // \"\"")
[[ -n "$window" ]] || exit 0
exec yabai -m window --focus "$window"
