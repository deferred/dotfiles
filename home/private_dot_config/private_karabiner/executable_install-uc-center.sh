#!/usr/bin/env bash
set -euo pipefail
umask 077

config_dir="$(cd "$(dirname "$0")" && pwd)"
target="$config_dir/uc-center"
label=local.uc-center
domain="gui/$EUID"
plist="$HOME/Library/LaunchAgents/$label.plist"

if [[ "$EUID" == 0 ]] || ! /bin/launchctl print "$domain" >/dev/null 2>&1; then
    printf 'Run this in the Mac login session without sudo.\n' >&2
    exit 1
fi
if [[ $# -ne 0 ]]; then
    if [[ $# -ne 2 || ( "$1" != west && "$1" != east ) || ! "$2" =~ ^[[:alnum:].:%-]+$ ]]; then
        printf 'Usage: %s [west|east peer-host]\n' "$0" >&2
        exit 64
    fi
    read -r -s -p 'Pair key (64 hex characters): ' key
    printf '\n'
    if [[ ! "$key" =~ ^[a-fA-F0-9]{64}$ ]]; then
        printf 'Invalid pair key.\n' >&2
        exit 1
    fi
elif [[ ! -f "$config_dir/uc-center-west" && ! -f "$config_dir/uc-center-east" ]]; then
    printf 'Pair a Mac first: %s west|east peer-host\n' "$0" >&2
    exit 1
fi

stage=$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/uc-center.XXXXXXXX")
trap '/usr/bin/trash "$stage"' EXIT
/usr/bin/swiftc -swift-version 6 -O -warnings-as-errors -o "$stage/uc-center" "$config_dir/uc-center.swift"
"$stage/uc-center" agent-plist "$target" > "$stage/$label.plist"
/usr/bin/plutil -lint "$stage/$label.plist"
if [[ $# == 2 ]]; then
    printf '%s\n%s\n' "$2" "$key" > "$stage/peer"
    /usr/bin/install -m 0600 "$stage/peer" "$config_dir/uc-center-$1"
fi
if /bin/launchctl print "$domain/$label" >/dev/null 2>&1; then
    /bin/launchctl bootout "$domain/$label"
fi
/usr/bin/install -m 0700 "$stage/uc-center" "$target"
/bin/mkdir -p "$HOME/Library/LaunchAgents"
/usr/bin/install -m 0600 "$stage/$label.plist" "$plist"
/bin/launchctl enable "$domain/$label"
/bin/launchctl bootstrap "$domain" "$plist"
printf 'Universal Control centering receiver installed.\n'
