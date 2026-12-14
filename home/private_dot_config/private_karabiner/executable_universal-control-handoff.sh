#!/usr/bin/env bash
set -euo pipefail

export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
config_dir="$(dirname "$0")"
state_dir="$HOME/Library/Application Support/universal-control"
client="$state_dir/universal-control-handoff-client"
center_client="$config_dir/universal-control-center"
direction=${1:-}
case "$direction" in
east | west) ;;
*) exit 64 ;;
esac

finish_crossing() {
	local arrival_status=0 keyboard_status=0
	if [[ "$1" == send ]]; then
		"$center_client" send "$direction" || arrival_status=$?
	else
		"$center_client" arrive || arrival_status=$?
	fi
	"$client" "$2" || keyboard_status=$?
	if ((arrival_status != 0)); then
		printf 'universal-control-handoff: pointer crossed but destination arrival failed.\n' >&2
	fi
	if ((keyboard_status != 0)); then
		printf 'universal-control-handoff: pointer crossed but keyboard transfer failed; click the destination manually.\n' >&2
	fi
	if ((arrival_status != 0 || keyboard_status != 0)); then
		return 1
	fi
}

# lock the script until the previous shortcut finishes moving the pointer and keyboard
exec 8<"$0"
/usr/bin/lockf -t 5 8

pointer=local
if [[ -x "$client" ]]; then
	if ! pointer=$("$client" status) || [[ "$pointer" != local && "$pointer" != remote ]]; then
		printf 'universal-control-handoff: could not read pointer state.\n' >&2
		exit 1
	fi
fi

if [[ "$pointer" == remote ]]; then
	move_status=0
	"$client" "return-$direction" || move_status=$?
	if ((move_status == 2)); then
		exit 0
	fi
	if ((move_status != 0)); then
		exit "$move_status"
	fi
	finish_crossing arrive focus-local
	exit $?
fi

if result=$(yabai -m query --displays --display "$direction" 2>&1); then
	if ! jq -e '.id | type == "number" and . > 0' >/dev/null <<<"$result"; then
		printf 'universal-control-handoff: invalid display lookup result.\n' >&2
		exit 1
	fi
	exec yabai -m display --focus "$direction"
fi

if [[ "$result" != "could not locate a ${direction}ward display." ]]; then
	printf 'universal-control-handoff: %s\n' "$result" >&2
	exit 1
fi

[[ -f "$state_dir/universal-control-center-$direction" ]] || exit 0
if [[ ! -x "$client" ]]; then
	printf 'universal-control-handoff: install the handoff client to cross a paired edge.\n' >&2
	exit 1
fi
"$center_client" validate "$direction"
"$client" ready
display_id=$(yabai -m query --displays --display | jq -er '.id | select(type == "number")')
"$client" "stage-$direction" "$display_id"
"$client" "$direction"
finish_crossing send focus-remote
