#!/usr/bin/env bash

source "$PWD/spec/support/universal_control_peer_fixtures.sh"

Describe 'universal-control lifecycle command'
setup() {
	WORK_DIR="$(mktemp -d)"
	HOME="$WORK_DIR/home"
	BIN_DIR="$WORK_DIR/bin"
	SCRIPT="$WORK_DIR/universal-control"
	COMMANDS_FILE="$WORK_DIR/commands"
	FIXTURE="$HOME/unrelated-sentinel"
	UNIVERSAL_CONTROL_SYSTEM_ROOT="$WORK_DIR/system"
	UNIVERSAL_CONTROL_CONSOLE_UID="$(id -u)"
	UNIVERSAL_CONTROL_LAUNCHCTL="$BIN_DIR/launchctl"
	UNIVERSAL_CONTROL_LSOF="$BIN_DIR/lsof"
	UNIVERSAL_CONTROL_TRASH="$BIN_DIR/trash"
	UNIVERSAL_CONTROL_SUDO="$BIN_DIR/sudo"
	TRASH_DIR="$WORK_DIR/trash"
	TRASH_CONTENTS="$WORK_DIR/trash-contents"
	CENTER_JOB_STATE="$WORK_DIR/center-job-state"
	HANDOFF_JOB_STATE="$WORK_DIR/handoff-job-state"
	RUNTIME_DIR="$HOME/Library/Application Support/universal-control"
	CENTER_APP="$HOME/Library/Application Support/universal-control/universal-control-center.app"
	CENTER_BINARY="$CENTER_APP/Contents/MacOS/universal-control-center"
	CENTER_PLIST="$HOME/Library/LaunchAgents/local.universal-control-center.plist"
	HANDOFF_HELPER="$UNIVERSAL_CONTROL_SYSTEM_ROOT/Library/PrivilegedHelperTools/local.universal-control-handoff"
	HANDOFF_PLIST="$UNIVERSAL_CONTROL_SYSTEM_ROOT/Library/LaunchDaemons/local.universal-control-handoff.plist"
	HANDOFF_POLICY="$UNIVERSAL_CONTROL_SYSTEM_ROOT/private/etc/sudoers.d/universal-control-handoff"
	HANDOFF_CLIENT="$HOME/Library/Application Support/universal-control/universal-control-handoff-client"
	HANDOFF_SOCKET="$UNIVERSAL_CONTROL_SYSTEM_ROOT/private/var/run/local.universal-control-handoff.sock"
	PEER_WEST="$HOME/Library/Application Support/universal-control/universal-control-center-west"
	PEER_EAST="$HOME/Library/Application Support/universal-control/universal-control-center-east"
	mkdir -p "$HOME/Library/Application Support/universal-control" "$BIN_DIR"
	export LIFECYCLE_SOURCE="$PWD/home/private_dot_local/bin/executable_universal-control"
	cat >"$SCRIPT" <<'STUB'
#!/bin/bash
source "$LIFECYCLE_SOURCE" || exit 1
system_path() { printf '%s%s\n' "$UNIVERSAL_CONTROL_SYSTEM_ROOT" "$1"; }
launchctl_path() { printf '%s\n' "$UNIVERSAL_CONTROL_LAUNCHCTL"; }
listener_path() { printf '%s\n' "$UNIVERSAL_CONTROL_LSOF"; }
trash_command() { printf '%s\n' "$UNIVERSAL_CONTROL_TRASH"; }
sudo_path() { printf '%s\n' "$UNIVERSAL_CONTROL_SUDO"; }
stat_path() { printf '%s\n' "$BIN_DIR/stat"; }
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then main "$@"; fi
STUB
	cat >"$BIN_DIR/stat" <<'STUB'
#!/bin/bash
case "$3" in
    /dev/console) printf '%s\n' "${UNIVERSAL_CONTROL_CONSOLE_UID:-$EUID}" ;;
    "$HANDOFF_SOCKET") exec /usr/bin/stat "$@" ;;
    "$UNIVERSAL_CONTROL_SYSTEM_ROOT"/*) exec /usr/bin/stat -f '0 %Lp %l' "$3" ;;
    *) exec /usr/bin/stat "$@" ;;
esac
STUB
	chmod +x "$SCRIPT"
	printf 'unchanged\n' >"$FIXTURE"
	: >"$COMMANDS_FILE"
	CENTER_JOB_PRESENT=0
	HANDOFF_JOB_PRESENT=0
	LISTENER_STATUS=1
	READY_STATUS=0
	VALID_PEERS=''
	PING_WEST_STATUS=0
	PING_EAST_STATUS=0
	BOOTOUT_STATUS=0
	BOOTSTRAP_STATUS=0
	TRASH_STATUS=0
	SUDO_STATUS=0
	: >"$TRASH_CONTENTS"
	export HOME BIN_DIR SCRIPT COMMANDS_FILE FIXTURE UNIVERSAL_CONTROL_SYSTEM_ROOT \
		UNIVERSAL_CONTROL_CONSOLE_UID UNIVERSAL_CONTROL_LAUNCHCTL UNIVERSAL_CONTROL_LSOF UNIVERSAL_CONTROL_TRASH \
		UNIVERSAL_CONTROL_SUDO \
		TRASH_DIR TRASH_CONTENTS CENTER_JOB_STATE HANDOFF_JOB_STATE \
		CENTER_APP CENTER_BINARY CENTER_PLIST HANDOFF_HELPER HANDOFF_PLIST HANDOFF_CLIENT HANDOFF_SOCKET \
		PEER_WEST PEER_EAST CENTER_JOB_PRESENT HANDOFF_JOB_PRESENT LISTENER_STATUS READY_STATUS \
		VALID_PEERS PING_WEST_STATUS PING_EAST_STATUS BOOTOUT_STATUS BOOTSTRAP_STATUS TRASH_STATUS SUDO_STATUS

	cat >"$BIN_DIR/launchctl" <<'STUB'
#!/usr/bin/env bash
printf 'launchctl %s\n' "$*" >>"$COMMANDS_FILE"
job_present() {
    local job="$1" state_file=''
    case "$job" in
        gui/*/local.universal-control-center) state_file="$CENTER_JOB_STATE";;
        system/local.universal-control-handoff) state_file="$HANDOFF_JOB_STATE";;
    esac
    if [[ -f "$state_file" ]]; then
        if [[ "$(<"$state_file")" == stopping ]]; then
            printf '0\n' >"$state_file"
            return 0
        fi
        [[ "$(<"$state_file")" == 1 ]]
    elif [[ "$job" == gui/*/local.universal-control-center ]]; then
        [[ "${CENTER_JOB_PRESENT:-0}" == 1 ]]
    else
        [[ "${HANDOFF_JOB_PRESENT:-0}" == 1 ]]
    fi
}
if [[ "${1:-}" == print ]]; then
    [[ "$2" == "gui/$EUID" ]] && exit 0
    [[ "${INSPECT_ERROR:-}" != "$2" ]] || exit 5
    if [[ -d "$TRASH_DIR" && "${FINAL_UNKNOWN:-}" == 1 ]]; then exit 5; fi
    if [[ -f "$HANDOFF_JOB_STATE" && "$(<"$HANDOFF_JOB_STATE")" == 0 && "${STOP_UNKNOWN:-}" == 1 ]]; then exit 5; fi
    job_present "${2:-}" || { printf 'Could not find service "%s" in domain %s\n' "${2##*/}" "${2%/*}" >&2; exit 1; }
    case "${2:-}" in
        gui/*/local.universal-control-center)
            printf 'program = %s\narguments = {\n%s\nlisten\n}\npid = 4321\n' "${CENTER_JOB_OUTPUT% listen}" "$CENTER_BINARY";;
        system/local.universal-control-handoff)
            printf 'program = %s\narguments = {\n%s\nserve\n%s\n}\n' "${HANDOFF_JOB_OUTPUT% serve *}" "$HANDOFF_HELPER" "${HANDOFF_JOB_OUTPUT##* serve }";;
        *) exit 1;;
    esac
    exit 0
fi
case "${1:-}" in
    bootout)
        [[ "${BOOTOUT_STATUS:-0}" == 0 ]] || exit "$BOOTOUT_STATUS"
        case "${2:-}" in
            gui/*/local.universal-control-center) printf '%s\n' "${CENTER_AFTER_BOOTOUT:-0}" >"$CENTER_JOB_STATE";;
            system/local.universal-control-handoff) printf '0\n' >"$HANDOFF_JOB_STATE";;
        esac
        ;;
    bootstrap)
        [[ "${BOOTSTRAP_STATUS:-0}" == 0 ]] || exit "$BOOTSTRAP_STATUS"
        [[ "${2:-}" == gui/* ]] && printf '1\n' >"$CENTER_JOB_STATE"
        ;;
esac
exit "${LAUNCHCTL_STATUS:-0}"
STUB
	cat >"$BIN_DIR/nc" <<'STUB'
#!/usr/bin/env bash
printf 'network %s\n' "$*" >>"$COMMANDS_FILE"
exit "${NETWORK_STATUS:-0}"
STUB
	cat >"$BIN_DIR/lsof" <<'STUB'
#!/usr/bin/env bash
printf 'lsof %s\n' "$*" >>"$COMMANDS_FILE"
if [[ "$*" == *'-p 4321 '* && "${OTHER_LISTENER:-}" == 1 ]]; then exit 1; fi
exit "${LISTENER_STATUS:-1}"
STUB
	cat >"$BIN_DIR/sudo" <<'STUB'
#!/usr/bin/env bash
printf 'sudo %s\n' "$*" >>"$COMMANDS_FILE"
[[ "${SUDO_STATUS:-0}" == 0 ]] || exit "$SUDO_STATUS"
if [[ "${1:-}" == -v ]]; then exit 0; fi
case "${1:-}" in
    "$UNIVERSAL_CONTROL_LAUNCHCTL"|"$UNIVERSAL_CONTROL_TRASH"|/usr/bin/cmp) "$@" ;;
    *) exit 64 ;;
esac
STUB
	cat >"$BIN_DIR/trash" <<'STUB'
#!/usr/bin/env bash
printf 'trash %s\n' "$*" >>"$COMMANDS_FILE"
[[ "$1" != "${FAIL_TRASH_PATH:-}" ]] || exit 1
[[ "${TRASH_STATUS:-0}" == 0 ]] || exit "$TRASH_STATUS"
mkdir -p "$TRASH_DIR"
for path in "$@"; do
    [[ -e "$path" || -L "$path" ]] || continue
    if [[ -f "$path" ]]; then cat "$path" >>"$TRASH_CONTENTS"; fi
    mv "$path" "$TRASH_DIR/$(basename "$path").$RANDOM"
done
exit "${TRASH_STATUS:-0}"
STUB
	chmod +x "$BIN_DIR"/*
	PATH="$BIN_DIR:$PATH"
	export PATH
}
cleanup() { /usr/bin/trash "$WORK_DIR"; }
BeforeEach 'setup'
AfterEach 'cleanup'

install_handoff() {
	mkdir -p "$(dirname "$HANDOFF_HELPER")" "$(dirname "$HANDOFF_PLIST")" "$(dirname "$HANDOFF_SOCKET")"
	printf 'handoff helper\n' >"$HANDOFF_HELPER"
	chmod 0755 "$HANDOFF_HELPER"
	cat >"$HANDOFF_CLIENT" <<'STUB'
#!/usr/bin/env bash
printf 'client %s\n' "$*" >>"$COMMANDS_FILE"
[[ "${1:-}" == ready ]] && exit "${READY_STATUS:-0}"
exit 0
STUB
	chmod 0700 "$HANDOFF_CLIENT"
	python3 -c 'import os, socket, sys; os.chdir(os.path.dirname(sys.argv[1])); s = socket.socket(socket.AF_UNIX); s.bind(os.path.basename(sys.argv[1])); s.close()' "$HANDOFF_SOCKET"
	printf '<plist version="1.0"><dict><key>Label</key><string>local.universal-control-handoff</string><key>ProgramArguments</key><array><string>%s</string><string>serve</string><string>%s</string></array></dict></plist>\n' \
		"$HANDOFF_HELPER" "$UNIVERSAL_CONTROL_CONSOLE_UID" >"$HANDOFF_PLIST"
	CENTER_JOB_OUTPUT=''
	HANDOFF_JOB_OUTPUT="$HANDOFF_HELPER serve $UNIVERSAL_CONTROL_CONSOLE_UID"
	HANDOFF_JOB_PRESENT=1
	printf '1\n' >"$HANDOFF_JOB_STATE"
	export CENTER_JOB_OUTPUT HANDOFF_JOB_OUTPUT HANDOFF_JOB_PRESENT
}

write_policy_stub() {
	mkdir -p "$(dirname "$HANDOFF_POLICY")"
	printf '# replaced by the local.universal-control-handoff launchd service\n' >"$HANDOFF_POLICY"
	chmod 0440 "$HANDOFF_POLICY"
}

install_center() {
	mkdir -p "$(dirname "$CENTER_BINARY")"
	cat >"$CENTER_BINARY" <<'STUB'
#!/usr/bin/env bash
printf 'receiver %s\n' "$*" >>"$COMMANDS_FILE"
if [[ "${1:-}" == validate ]]; then
    [[ ",${VALID_PEERS:-}," == *",${2:-},"* ]]
    exit $?
fi
exit 0
STUB
	chmod 0755 "$CENTER_BINARY"
}

install_center_plist() {
	mkdir -p "$(dirname "$CENTER_PLIST")"
	printf '<plist version="1.0"><dict><key>Label</key><string>local.universal-control-center</string><key>ProgramArguments</key><array><string>%s</string><string>listen</string></array></dict></plist>\n' "$CENTER_BINARY" >"$CENTER_PLIST"
}

pair_peer() {
	local direction="$1" path
	case "$direction" in
	west) path="$PEER_WEST" ;;
	east) path="$PEER_EAST" ;;
	esac
	universal_control_write_peer "$path" peer.example "${2:-$UNIVERSAL_CONTROL_TEST_PAIR_KEY}"
	chmod 0600 "$path"
}

install_ping_wrapper() {
	mkdir -p "$HOME/.config/karabiner"
	cat >"$HOME/.config/karabiner/universal-control-center" <<'STUB'
#!/usr/bin/env bash
printf 'ping %s\n' "$*" >>"$COMMANDS_FILE"
case "${2:-}" in
    west) exit "${PING_WEST_STATUS:-0}" ;;
    east) exit "${PING_EAST_STATUS:-0}" ;;
esac
exit 64
STUB
	chmod 0755 "$HOME/.config/karabiner/universal-control-center"
}

install_paired() {
	install_handoff
	install_center
	pair_peer west
	pair_peer east "$UNIVERSAL_CONTROL_TEST_OTHER_KEY"
	VALID_PEERS='west,east'
	install_center_plist
	CENTER_JOB_OUTPUT="$CENTER_BINARY listen"
	CENTER_JOB_PRESENT=1
	LISTENER_STATUS=0
	install_ping_wrapper
	export VALID_PEERS CENTER_JOB_OUTPUT CENTER_JOB_PRESENT LISTENER_STATUS
}

install_paired_shared_key() {
	install_handoff
	install_center
	pair_peer west
	pair_peer east
	VALID_PEERS='west,east'
	install_center_plist
	CENTER_JOB_OUTPUT="$CENTER_BINARY listen"
	CENTER_JOB_PRESENT=1
	LISTENER_STATUS=0
	install_ping_wrapper
	export VALID_PEERS CENTER_JOB_OUTPUT CENTER_JOB_PRESENT LISTENER_STATUS
}

run_unpair_all_twice() {
	bash "$SCRIPT" unpair all && bash "$SCRIPT" unpair all
}

run_uninstall_retry() {
	bash "$SCRIPT" uninstall
	printf '%s\n' "$?" >"$FIRST_STATUS_FILE"
	TRASH_STATUS=0
	export TRASH_STATUS
	bash "$SCRIPT" uninstall
}

run_uninstall_all_then_doctor() {
	bash "$SCRIPT" uninstall || return 1
	LISTENER_STATUS=1
	export LISTENER_STATUS
	bash "$SCRIPT" doctor
}

run_uninstall_twice() {
	bash "$SCRIPT" uninstall && bash "$SCRIPT" uninstall
}

run_inventory() {
	bash -c 'source "$1"; inventory_init; inventory_paths' bash "$SCRIPT"
}

expected_inventory() {
	printf '%s\n' \
		"center-job|gui/$EUID/local.universal-control-center" \
		"center-plist|$HOME/Library/LaunchAgents/local.universal-control-center.plist" \
		"handoff-job|system/local.universal-control-handoff" \
		"handoff-plist|$UNIVERSAL_CONTROL_SYSTEM_ROOT/Library/LaunchDaemons/local.universal-control-handoff.plist" \
		"handoff-helper|$UNIVERSAL_CONTROL_SYSTEM_ROOT/Library/PrivilegedHelperTools/local.universal-control-handoff" \
		"handoff-policy|$UNIVERSAL_CONTROL_SYSTEM_ROOT/private/etc/sudoers.d/universal-control-handoff" \
		"handoff-socket|$UNIVERSAL_CONTROL_SYSTEM_ROOT/private/var/run/local.universal-control-handoff.sock" \
		"center-app|$HOME/Library/Application Support/universal-control/universal-control-center.app" \
		"handoff-client|$HOME/Library/Application Support/universal-control/universal-control-handoff-client" \
		"peer-west|$HOME/Library/Application Support/universal-control/universal-control-center-west" \
		"peer-east|$HOME/Library/Application Support/universal-control/universal-control-center-east"
}

It 'uses one exact inventory and ignores nearby names'
mkdir -p "$HOME/Library/LaunchAgents" "$UNIVERSAL_CONTROL_SYSTEM_ROOT/Library/LaunchDaemons"
touch "$HOME/Library/LaunchAgents/local.universal-control-center-extra.plist"
touch "$UNIVERSAL_CONTROL_SYSTEM_ROOT/Library/LaunchDaemons/local.universal-control-handoff-extra.plist"
touch "$HOME/Library/Application Support/universal-control/universal-control-center-west-extra"
When call run_inventory
The output should equal "$(expected_inventory)"
End

It 'reports a clean absence'
When run bash "$SCRIPT" doctor
The status should be success
The stdout should include 'not installed'
The stderr should equal ''
End

It 'detects a stale listener even without files'
LISTENER_STATUS=0
When run /bin/bash "$SCRIPT" doctor
The status should be failure
The stderr should include 'stale receiver listener'
End

It 'names the missing handoff installer'
install_center
When run /bin/bash "$SCRIPT" doctor
The status should be failure
The stdout should include 'unpaired'
The stderr should include 'install-universal-control-handoff.sh'
End

It 'names the missing receiver installer'
install_handoff
When run /bin/bash "$SCRIPT" doctor
The status should be failure
The stdout should include 'unpaired'
The stderr should include 'install-universal-control-center.sh'
End

It 'checks a valid peer alongside unsafe credentials and a stale job'
install_paired
chmod 0644 "$PEER_WEST"
CENTER_JOB_OUTPUT="$CENTER_BINARY listen extra"
PING_EAST_STATUS=1
When run /bin/bash "$SCRIPT" doctor
The status should be failure
The stdout should include 'paired for: east'
The stderr should include 'unexpected target'
The stderr should include 'east peer did not reply'
The stderr should include '0600'
The contents of file "$COMMANDS_FILE" should not include 'validate west'
End

It 'reports a healthy unpaired installation'
install_handoff
install_center
When run bash "$SCRIPT" doctor
The status should be success
The stdout should include 'unpaired'
The stderr should equal ''
End

It 'reports a healthy paired installation'
install_handoff
install_center
pair_peer west
pair_peer east "$UNIVERSAL_CONTROL_TEST_OTHER_KEY"
VALID_PEERS='west,east'
install_center_plist
CENTER_JOB_OUTPUT="$CENTER_BINARY listen"
CENTER_JOB_PRESENT=1
LISTENER_STATUS=0
install_ping_wrapper
export VALID_PEERS CENTER_JOB_OUTPUT CENTER_JOB_PRESENT LISTENER_STATUS
When run bash "$SCRIPT" doctor
The status should be success
The stdout should include 'paired for: west east'
The stderr should equal ''
End

It 'reports unsafe, invalid and stale paired resources together'
install_handoff
install_center
pair_peer west
chmod 0644 "$PEER_WEST"
pair_peer east
install_center_plist
CENTER_JOB_OUTPUT="$CENTER_BINARY listen"
CENTER_JOB_PRESENT=1
LISTENER_STATUS=0
export CENTER_JOB_OUTPUT CENTER_JOB_PRESENT LISTENER_STATUS
When run bash "$SCRIPT" doctor
The status should be failure
The stdout should include 'unpaired'
The stderr should include 'west pairing must have mode 0600'
The stderr should include 'east pairing is invalid'
The stderr should include 'receiver launch agent is stale'
The stderr should include 'stale receiver listener'
End

It 'reports simultaneous peer ping failures'
install_handoff
install_center
pair_peer west
pair_peer east "$UNIVERSAL_CONTROL_TEST_OTHER_KEY"
VALID_PEERS='west,east'
install_center_plist
CENTER_JOB_OUTPUT="$CENTER_BINARY listen"
CENTER_JOB_PRESENT=1
LISTENER_STATUS=0
PING_WEST_STATUS=1
PING_EAST_STATUS=1
install_ping_wrapper
export VALID_PEERS CENTER_JOB_OUTPUT CENTER_JOB_PRESENT LISTENER_STATUS PING_WEST_STATUS PING_EAST_STATUS
When run bash "$SCRIPT" doctor
The status should be failure
The stdout should include 'paired for: west east'
The stderr should include 'west peer did not reply'
The stderr should include 'east peer did not reply'
The stderr should include 'Local Network access is denied'
End

It 'reports foreign jobs without installed files'
CENTER_JOB_PRESENT=1
CENTER_JOB_OUTPUT="$WORK_DIR/foreign-center listen"
HANDOFF_JOB_PRESENT=1
HANDOFF_JOB_OUTPUT="$WORK_DIR/foreign-handoff serve 999"
export CENTER_JOB_PRESENT CENTER_JOB_OUTPUT HANDOFF_JOB_PRESENT HANDOFF_JOB_OUTPUT
When run bash "$SCRIPT" doctor
The status should be failure
The stdout should include 'unpaired'
The stderr should include 'receiver launch agent has an unexpected target'
The stderr should include 'loaded without its installed files'
The stderr should include 'handoff launch daemon is loaded without its installed files'
End

It 'succeeds when selected files are already missing'
When run bash "$SCRIPT" unpair west
The status should be success
The contents of file "$COMMANDS_FILE" should not include 'trash '
The contents of file "$FIXTURE" should equal 'unchanged'
End

It 'rejects an unsafe parent before changing files'
mkdir -p "$HOME/Library" "$WORK_DIR/elsewhere"
ln -s "$WORK_DIR/elsewhere" "$HOME/Library/LaunchAgents"
When run bash "$SCRIPT" unpair west
The status should be failure
The stderr should include 'unsafe parent path'
The contents of file "$COMMANDS_FILE" should not include 'trash '
The contents of file "$FIXTURE" should equal 'unchanged'
End

It 'rejects a foreign receiver job before changing files'
CENTER_JOB_PRESENT=1
CENTER_JOB_OUTPUT="$WORK_DIR/foreign-center listen"
export CENTER_JOB_PRESENT CENTER_JOB_OUTPUT
When run bash "$SCRIPT" unpair west
The status should be failure
The stderr should include 'foreign target'
The contents of file "$COMMANDS_FILE" should not include 'trash '
The contents of file "$FIXTURE" should equal 'unchanged'
End

It 'preserves credentials if inspection fails'
install_paired
export INSPECT_ERROR="gui/$EUID/local.universal-control-center"
When run /bin/bash "$SCRIPT" unpair all
The status should be failure
The stderr should include 'state is unknown'
The contents of file "$PEER_WEST" should include "$UNIVERSAL_CONTROL_TEST_PAIR_KEY"
The contents of file "$COMMANDS_FILE" should not include 'bootout '
End

It 'rejects a plist with extra arguments'
install_paired
/usr/bin/plutil -insert ProgramArguments.2 -string extra "$CENTER_PLIST"
When run /bin/bash "$SCRIPT" unpair east
The status should be failure
The stderr should include 'plist has a foreign target'
The contents of file "$COMMANDS_FILE" should not include 'bootout '
End

It 'rejects multiply linked pairing files without exposing the key'
pair_peer west
ln "$PEER_WEST" "$WORK_DIR/west-copy"
When run bash "$SCRIPT" unpair west
The status should be failure
The stderr should include 'multiple links'
The stdout should not include "$UNIVERSAL_CONTROL_TEST_PAIR_KEY"
The stderr should not include "$UNIVERSAL_CONTROL_TEST_PAIR_KEY"
The contents of file "$COMMANDS_FILE" should not include 'trash '
End

It 'unpairs one direction and restarts a distinct remaining peer'
install_paired
When run bash "$SCRIPT" unpair west
The status should be success
The path "$PEER_WEST" should not be exist
The path "$PEER_EAST" should be exist
The path "$CENTER_PLIST" should be exist
The contents of file "$PEER_EAST" should include "$UNIVERSAL_CONTROL_TEST_OTHER_KEY"
The contents of file "$COMMANDS_FILE" should include 'bootout gui/'
The contents of file "$COMMANDS_FILE" should include 'bootstrap gui/'
The contents of file "$COMMANDS_FILE" should include 'receiver validate east'
The contents of file "$TRASH_CONTENTS" should not include "$UNIVERSAL_CONTROL_TEST_PAIR_KEY"
The stderr should equal ''
End

It 'rejects selective removal when both directions share a key'
install_paired_shared_key
pair_peer east "$(printf '%s' "$UNIVERSAL_CONTROL_TEST_PAIR_KEY" | tr a-f A-F)"
When run /bin/bash "$SCRIPT" unpair west
The status should be failure
The stderr should include 'rotate the keys or use unpair all'
The path "$PEER_WEST" should be exist
The path "$PEER_EAST" should be exist
The contents of file "$COMMANDS_FILE" should not include 'bootout '
The contents of file "$TRASH_CONTENTS" should not include "$UNIVERSAL_CONTROL_TEST_PAIR_KEY"
End

It 'waits for the receiver to disappear after bootout'
install_paired
export CENTER_AFTER_BOOTOUT=stopping
When run /bin/bash "$SCRIPT" unpair all
The status should be success
The path "$PEER_WEST" should not be exist
The path "$PEER_EAST" should not be exist
End

It 'keeps pairing keys when the receiver stays loaded'
install_paired
export CENTER_AFTER_BOOTOUT=1
When run /bin/bash "$SCRIPT" unpair all
The status should be failure
The stderr should include 'receiver launch agent did not stop'
The contents of file "$PEER_WEST" should include "$UNIVERSAL_CONTROL_TEST_PAIR_KEY"
The contents of file "$PEER_EAST" should include "$UNIVERSAL_CONTROL_TEST_OTHER_KEY"
End

It 'removes both shared pairings with all and retires the receiver'
install_paired_shared_key
When run bash "$SCRIPT" unpair all
The status should be success
The path "$PEER_WEST" should not be exist
The path "$PEER_EAST" should not be exist
The path "$CENTER_PLIST" should not be exist
The contents of file "$CENTER_JOB_STATE" should equal '0'
The path "$HANDOFF_CLIENT" should be exist
The contents of file "$TRASH_CONTENTS" should not include "$UNIVERSAL_CONTROL_TEST_PAIR_KEY"
End

It 'rejects another process listening on the receiver port'
install_paired
export OTHER_LISTENER=1
When run /bin/bash "$SCRIPT" doctor
The status should be failure
The stdout should include 'paired for:'
The stderr should include 'not listening'
End

It 'reports a registered receiver that never starts listening'
install_paired
export OTHER_LISTENER=1
When run /bin/bash "$SCRIPT" unpair west
The status should be failure
The stderr should include 'did not listen'
The path "$PEER_EAST" should be exist
End

It 'reports a receiver restart failure after clearing the selected key'
install_paired
BOOTSTRAP_STATUS=1
export BOOTSTRAP_STATUS
When run bash "$SCRIPT" unpair west
The status should be failure
The path "$PEER_WEST" should not be exist
The path "$PEER_EAST" should be exist
The path "$CENTER_PLIST" should be exist
The stderr should include 'could not be restarted'
End

It 'reports validation failure for a remaining peer'
install_paired
VALID_PEERS='west'
export VALID_PEERS
When run bash "$SCRIPT" unpair west
The status should be failure
The path "$PEER_WEST" should not be exist
The path "$PEER_EAST" should be exist
The path "$CENTER_PLIST" should not be exist
The stderr should include 'east pairing failed receiver validation'
End

retry_unpair() {
	TRASH_STATUS=1 /bin/bash "$SCRIPT" unpair east && return 1
	[[ ! -s "$PEER_EAST" ]] || return 1
	/bin/bash "$SCRIPT" unpair east || return 1
	: >"$COMMANDS_FILE"
	/bin/bash "$SCRIPT" unpair east
}

It 'retries a cleared key and leaves the working receiver alone on repeat'
install_paired
When call retry_unpair
The status should be success
The stderr should include 'could not be moved to Trash'
The path "$PEER_EAST" should not be exist
The contents of file "$CENTER_JOB_STATE" should equal '1'
The contents of file "$COMMANDS_FILE" should not include 'bootout'
The contents of file "$COMMANDS_FILE" should not include 'bootstrap'
End

It 'retires the last peer with system Bash'
install_center
install_center_plist
pair_peer west
When run /bin/bash "$SCRIPT" unpair west
The status should be success
The path "$CENTER_PLIST" should not be exist
The path "$PEER_WEST" should not be exist
End

It 'repeats a completed all unpair without recreating resources'
install_paired_shared_key
When call run_unpair_all_twice
The status should be success
The path "$PEER_WEST" should not be exist
The path "$PEER_EAST" should not be exist
The path "$CENTER_PLIST" should not be exist
The contents of file "$CENTER_JOB_STATE" should equal '0'
End

It 'stops both jobs before completing uninstall'
install_paired
When run bash "$SCRIPT" uninstall
The status should be success
The contents of file "$CENTER_JOB_STATE" should equal '0'
The contents of file "$HANDOFF_JOB_STATE" should equal '0'
The path "$CENTER_APP" should not be exist
The path "$CENTER_PLIST" should not be exist
The path "$PEER_WEST" should not be exist
The path "$HANDOFF_HELPER" should not be exist
The path "$HANDOFF_PLIST" should not be exist
The path "$HANDOFF_CLIENT" should not be exist
The contents of file "$COMMANDS_FILE" should include 'trash '
End

It 'rejects sudo denial before stopping jobs'
install_paired
SUDO_STATUS=1
export SUDO_STATUS
When run bash "$SCRIPT" uninstall
The status should be failure
The stderr should include 'sudo authorization was denied'
The contents of file "$HANDOFF_JOB_STATE" should equal '1'
The contents of file "$COMMANDS_FILE" should not include 'bootout '
The path "$CENTER_PLIST" should be exist
The path "$HANDOFF_HELPER" should be exist
End

It 'rejects a console UID mismatch before stopping jobs'
install_paired
UNIVERSAL_CONTROL_CONSOLE_UID=$((EUID + 1))
export UNIVERSAL_CONTROL_CONSOLE_UID
When run bash "$SCRIPT" uninstall
The status should be failure
The stderr should include 'not the Mac login user'
The contents of file "$HANDOFF_JOB_STATE" should equal '1'
The contents of file "$COMMANDS_FILE" should not include 'bootout '
End

It 'rejects a daemon for a longer UID with the same prefix'
install_paired
HANDOFF_JOB_OUTPUT="$HANDOFF_HELPER serve ${EUID}0"
When run /bin/bash "$SCRIPT" uninstall
The status should be failure
The stderr should include 'foreign target'
The contents of file "$COMMANDS_FILE" should not include 'bootout '
End

It 'preserves job files when shutdown cannot be confirmed'
install_paired
export STOP_UNKNOWN=1
When run /bin/bash "$SCRIPT" uninstall
The status should be failure
The stderr should include 'could not confirm'
The stderr should include "$HANDOFF_PLIST"
The contents of file "$PEER_WEST" should include "$UNIVERSAL_CONTROL_TEST_PAIR_KEY"
End

It 'rejects a regular file at the socket path'
install_paired
mv "$HANDOFF_SOCKET" "$WORK_DIR/socket"
touch "$HANDOFF_SOCKET"
When run /bin/bash "$SCRIPT" uninstall
The status should be failure
The stderr should include 'unsafe type'
The contents of file "$COMMANDS_FILE" should not include 'bootout '
End

It 'rejects a custom sudoers policy before stopping jobs'
install_paired
mkdir -p "$(dirname "$HANDOFF_POLICY")"
printf 'custom policy\n' >"$HANDOFF_POLICY"
chmod 0440 "$HANDOFF_POLICY"
When run bash "$SCRIPT" uninstall
The status should be failure
The stderr should include "Unexpected content at $HANDOFF_POLICY"
The contents of file "$HANDOFF_JOB_STATE" should equal '1'
The contents of file "$COMMANDS_FILE" should not include 'bootout '
End

It 'reports a stop failure without removing job files'
install_paired
BOOTOUT_STATUS=1
export BOOTOUT_STATUS
When run bash "$SCRIPT" uninstall
The status should be failure
The stderr should include 'could not be stopped'
The path "$CENTER_PLIST" should be exist
The path "$HANDOFF_PLIST" should be exist
The contents of file "$HANDOFF_JOB_STATE" should equal '1'
End

It 'removes a complete installation and preserves managed files'
install_paired
write_policy_stub
unset UNIVERSAL_CONTROL_CONSOLE_UID
When call run_uninstall_all_then_doctor
The status should be success
The stdout should include 'not installed'
The path "$RUNTIME_DIR" should not be exist
The path "$CENTER_APP" should not be exist
The path "$CENTER_PLIST" should not be exist
The path "$PEER_WEST" should not be exist
The path "$HANDOFF_HELPER" should not be exist
The path "$HANDOFF_PLIST" should not be exist
The path "$HANDOFF_SOCKET" should not be exist
The path "$HANDOFF_POLICY" should not be exist
The path "$HOME/.config/karabiner/universal-control-center" should be exist
The contents of file "$FIXTURE" should equal 'unchanged'
The contents of file "$TRASH_CONTENTS" should not include "$UNIVERSAL_CONTROL_TEST_PAIR_KEY"
End

rebuild_center() {
	local src=home/private_dot_config/private_karabiner installer line
	installer="$HOME/.config/karabiner/install-universal-control-center.sh"
	/bin/bash "$SCRIPT" uninstall || return 1
	cp "$src/private_universal-control-center.swift" "${installer%/*}/universal-control-center.swift" || return 1
	while IFS= read -r line; do
		printf '%s\n' "${line//\/bin\/launchctl/\"\$UNIVERSAL_CONTROL_LAUNCHCTL\"}"
	done <"$src/executable_install-universal-control-center.sh" >"$installer"
	[[ "$(<"$installer")" != *'/bin/launchctl'* ]] || return 1
	TMPDIR="$WORK_DIR" /bin/bash "$installer" 2>&1
}

It 'rebuilds the receiver without restoring old pairings'
install_paired
When call rebuild_center
The status should be success
The stdout should include 'configure a peer'
The path "$CENTER_BINARY" should be exist
The path "$CENTER_PLIST" should not be exist
The path "$PEER_WEST" should not be exist
The path "$PEER_EAST" should not be exist
End

It 'removes a partial handoff installation'
install_handoff
write_policy_stub
When run bash "$SCRIPT" uninstall
The status should be success
The path "$RUNTIME_DIR" should not be exist
The path "$HANDOFF_HELPER" should not be exist
The path "$HANDOFF_PLIST" should not be exist
The path "$HANDOFF_SOCKET" should not be exist
The path "$HANDOFF_POLICY" should not be exist
The contents of file "$HANDOFF_JOB_STATE" should equal '0'
End

It 'reports an interrupted cleanup and succeeds after retry'
install_paired
write_policy_stub
FIRST_STATUS_FILE="$WORK_DIR/first-status"
TRASH_STATUS=1
export FIRST_STATUS_FILE TRASH_STATUS
When call run_uninstall_retry
The status should be success
The contents of file "$FIRST_STATUS_FILE" should equal '1'
The stderr should include 'could not be moved to Trash'
The path "$RUNTIME_DIR" should not be exist
The path "$HANDOFF_HELPER" should not be exist
The path "$HANDOFF_POLICY" should not be exist
The contents of file "$TRASH_CONTENTS" should not include "$UNIVERSAL_CONTROL_TEST_PAIR_KEY"
End

It 'keeps the bundle when only its executable cannot move'
install_paired
export FAIL_TRASH_PATH="$CENTER_BINARY"
When run /bin/bash "$SCRIPT" uninstall
The status should be failure
The stderr should include "$CENTER_BINARY"
The path "$CENTER_BINARY" should be exist
The path "$HANDOFF_CLIENT" should not be exist
End

It 'fails when the final job check is inconclusive'
install_paired
export FINAL_UNKNOWN=1
When run /bin/bash "$SCRIPT" uninstall
The status should be failure
The stderr should include 'Cannot verify job removal: system/local.universal-control-handoff'
End

It 'preserves unrelated runtime files without treating them as managed leftovers'
install_paired
RUNTIME_EXTRA="$RUNTIME_DIR/unrelated-runtime-file"
printf 'keep this file\n' >"$RUNTIME_EXTRA"
When run bash "$SCRIPT" uninstall
The status should be success
The stderr should equal ''
The path "$RUNTIME_EXTRA" should be exist
The path "$RUNTIME_DIR" should be exist
The path "$CENTER_APP" should not be exist
The path "$HANDOFF_HELPER" should not be exist
End

It 'repeats a completed uninstall without recreating resources'
install_paired
write_policy_stub
When call run_uninstall_twice
The status should be success
The path "$RUNTIME_DIR" should not be exist
The path "$CENTER_PLIST" should not be exist
The path "$HANDOFF_HELPER" should not be exist
The contents of file "$CENTER_JOB_STATE" should equal '0'
The contents of file "$HANDOFF_JOB_STATE" should equal '0'
End

It 'rejects a missing command before changing fixtures'
When run bash "$SCRIPT"
The status should equal 64
The stderr should include 'Usage:'
The contents of file "$FIXTURE" should equal 'unchanged'
The contents of file "$COMMANDS_FILE" should equal ''
End

It 'rejects an unknown command before changing fixtures'
When run bash "$SCRIPT" unknown
The status should equal 64
The stderr should include 'Usage:'
The contents of file "$FIXTURE" should equal 'unchanged'
The contents of file "$COMMANDS_FILE" should equal ''
End

It 'rejects an invalid unpair target before changing fixtures'
When run bash "$SCRIPT" unpair north
The status should equal 64
The stderr should include 'Usage:'
The contents of file "$FIXTURE" should equal 'unchanged'
The contents of file "$COMMANDS_FILE" should equal ''
End

It 'rejects extra arguments before changing fixtures'
When run bash "$SCRIPT" doctor extra
The status should equal 64
The stderr should include 'Usage:'
The contents of file "$FIXTURE" should equal 'unchanged'
The contents of file "$COMMANDS_FILE" should equal ''
End
End
