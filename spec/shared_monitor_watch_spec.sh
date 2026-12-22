#!/usr/bin/env bash
# shellcheck shell=bash

Describe 'USB-C Dell watcher'
Include home/private_dot_config/yabai/executable_shared-monitor-watch.sh

sleep() { :; }

m1ddc() {
	case "$*" in
	'display list detailed')
		printf '%s\n' '[1] DELL P2725QE (dell)' ' - AN Serial:     ABC' '[2] Unknown Display (internal)'
		;;
	'--read-wait 100 display serial=ABC get input')
		[[ $reading != error ]] || return 1
		printf '%s\n' "$reading"
		;;
	*) return 1 ;;
	esac
}

aspace() {
	case "$*" in
	list) printf 'internal 1 %s false 1470x956 Built-in Retina Display\n' "${panel:-on}" ;;
	'is-enabled dell') printf '%s\n' "$desktop" ;;
	'disable dell' | 'enable dell')
		printf '%s\n' "$*"
		if [[ $1 == disable ]]; then desktop=off; else desktop=on; fi
		;;
	*) return 1 ;;
	esac
}

sequence() {
	local mode=$1 desktop=on previous='' serial=ABC uuid=dell reading
	shift
	for reading in "$@"; do
		sample || return 1
	done
}

It 'previews a disconnect by default'
reading=6927
desktop=on
When run watch_dell --probe ABC dell
The status should be success
The output should include 'decision=would-disable'
The output should not include 'disable dell'
End

It 'changes the Dell once each way for the observed raw values'
When run sequence apply 6927 6927 6927 6939 6939 6939
The status should be success
The lines of output should equal 8
The line 3 of output should equal 'disable dell'
The line 7 of output should equal 'enable dell'
End

It 'requires a fresh pair after errors, unknown codes and input changes'
When run sequence apply 15 error 15 110 15 17 15 27 15
The status should be success
The output should include 'decision=hold'
The output should not include 'disable dell'
End

It 'accepts plain input codes'
When run sequence apply 15 15 27 27
The status should be success
The line 3 of output should equal 'disable dell'
The line 6 of output should equal 'enable dell'
End

It 'rejects a UUID from another display'
When run watch_dell --apply ABC internal
The status should be failure
The stderr should include 'Cannot verify Dell'
The output should equal ''
End

It 'keeps the Dell on when the built-in panel is off'
panel=off
When run sequence apply 15 15
The status should be failure
The stderr should include 'No active built-in screen'
The output should not include 'disable dell'
End
End
