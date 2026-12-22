#!/usr/bin/env bash
# shellcheck shell=bash

Describe 'Shared Dell watcher'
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
	local local_input=$1 mode=apply desktop=on previous='' serial=ABC uuid=dell reading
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

It 'changes the Dell once each way on USB-C'
When run sequence 27 6927 6927 6927 6939 6939 6939
The status should be success
The lines of output should equal 8
The line 3 of output should equal 'disable dell'
The line 7 of output should equal 'enable dell'
End

It 'previews a disconnect on the DP Mac when the Dell shows USB-C'
reading=3867
desktop=on
When run watch_dell --probe --dp ABC dell
The status should be success
The output should include 'input=27 desktop=on decision=would-disable'
The output should not include 'disable dell'
End

It 'changes the Dell once each way on DP after two matching reads'
When run sequence 15 3855 3855 3867 3867 3867 3855 3855 3855
The status should be success
The lines of output should equal 10
The line 5 of output should equal 'disable dell'
The line 9 of output should equal 'enable dell'
End

It 'rejects replies from another link and restarts confirmation on DP'
When run sequence 15 3867 6939 6939 3867 error 3867 27 27
The status should be success
The output should include 'decision=hold'
The output should not include 'disable dell'
End

It 'ignores DP link replies in USB-C mode'
When run sequence 27 3855 3855 3867 3867
The status should be success
The output should include 'decision=hold'
The output should not include 'disable dell'
End

It 'requires a fresh pair after errors, unknown codes and input changes'
When run sequence 27 15 error 15 110 15 17 15 27 15
The status should be success
The output should include 'decision=hold'
The output should not include 'disable dell'
End

It 'accepts plain input codes'
When run sequence 27 15 15 27 27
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
When run sequence 27 15 15
The status should be failure
The stderr should include 'No active built-in screen'
The output should not include 'disable dell'
End
End
