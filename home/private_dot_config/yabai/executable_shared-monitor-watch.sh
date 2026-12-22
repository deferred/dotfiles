#!/usr/bin/env bash

verify_dell() {
	local displays line target=no
	displays=$(m1ddc display list detailed) || return 1
	while IFS= read -r line; do
		case "$line" in
		'['*'] DELL P2725QE ('"$uuid"')'*) target=yes ;;
		'['*) target=no ;;
		*'AN Serial:'*)
			if [[ $target == yes && ${line##* } == "$serial" ]]; then return 0; fi
			;;
		esac
	done <<<"$displays"
	return 1
}

change_desktop() {
	local action=$1 expected=on displays actual
	local builtin='[[:space:]]on[[:space:]]+(true|false)[[:space:]]+[0-9]+x[0-9]+[[:space:]]+Built-in[[:space:]]'
	if [[ $action == disable ]]; then
		expected=off
		if ! verify_dell; then
			printf 'Cannot verify Dell serial and UUID.\n' >&2
			return 1
		fi
		if ! displays=$(aspace list) || ! [[ $displays =~ $builtin ]]; then
			printf 'No active built-in screen.\n' >&2
			return 1
		fi
	fi
	aspace "$action" "$uuid" || return 1
	sleep 1
	if ! actual=$(aspace is-enabled "$uuid") || [[ $actual != "$expected" ]]; then
		printf 'Could not confirm Dell desktop is %s.\n' "$expected" >&2
		return 1
	fi
}

sample() {
	local raw input state decision
	if ! raw=$(m1ddc --read-wait 100 display "serial=$serial" get input); then
		raw=error
	fi

	# match the full P2725QE reply because the high byte identifies the local link
	case "$local_input:$raw" in
	27:27 | 27:6939 | 15:3867) input=27 ;;
	27:15 | 27:6927 | 15:3855) input=15 ;;
	*) input=unknown ;;
	esac
	state=$(aspace is-enabled "$uuid") || state=unknown
	if [[ $input == unknown || ($state != on && $state != off) ]]; then
		decision=hold
		previous=''
	elif [[ $input != "$previous" ]]; then
		decision=confirming
		previous=$input
	else
		decision=unchanged
		if [[ $input == "$local_input" && $state == off ]]; then
			decision=enable
		elif [[ $input != "$local_input" && $state == on ]]; then
			decision=disable
		fi
	fi
	if [[ $mode != apply && ($decision == enable || $decision == disable) ]]; then
		decision=would-$decision
	fi
	printf '%s raw=%s input=%s desktop=%s decision=%s\n' "$(date +%T)" "$raw" "$input" "$state" "$decision"
	case "$decision" in
	enable | disable) change_desktop "$decision" ;;
	esac
}

watch_dell() {
	local mode=preview limit=0 local_input=27 previous='' serial uuid i
	case ${1:-} in
	--probe)
		limit=20
		shift
		;;
	--apply)
		mode=apply
		shift
		;;
	esac
	if [[ ${1:-} == --dp ]]; then
		local_input=15
		shift
	fi
	if [[ $# != 2 || $1 == -* || -z $1 || -z $2 ]]; then
		printf 'Usage: %s [--probe|--apply] [--dp] SERIAL UUID\n' "$0" >&2
		return 2
	fi
	serial=$1
	uuid=$2
	# verify the pair while online, before the UUID disappears from the display list
	if [[ $mode == apply ]] && ! verify_dell; then
		printf 'Start with the Dell enabled. Cannot verify Dell serial and UUID.\n' >&2
		return 1
	fi
	for ((i = 1; limit == 0 || i <= limit; i++)); do
		if ((i > 1)); then sleep 2; fi
		sample || return 1
	done
}

${__SOURCED__:+return}
set -euo pipefail
watch_dell "$@"
