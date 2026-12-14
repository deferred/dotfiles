#!/usr/bin/env bash
set -euo pipefail
umask 077

config_dir="$(dirname "$0")"
state_dir="$HOME/Library/Application Support/universal-control"
source_file="$config_dir/universal-control-handoff.c"
helper='/Library/PrivilegedHelperTools/local.universal-control-handoff'
plist='/Library/LaunchDaemons/local.universal-control-handoff.plist'
service='system/local.universal-control-handoff'
legacy_policy='/private/etc/sudoers.d/universal-control-handoff'
if [[ "$EUID" == 0 || "$(/usr/bin/stat -f %u /dev/console)" != "$EUID" ]]; then
	printf 'Run this installer as the participating Mac login user, without sudo.\n' >&2
	exit 1
fi

stage=$(mktemp -d "${TMPDIR:-/tmp}/universal-control-handoff.XXXXXXXX")
trap '/usr/bin/trash "$stage"' EXIT
/usr/bin/xcrun clang -std=c17 -O2 -Wall -Wextra -Werror -framework CoreGraphics \
	-o "$stage/helper" "$source_file"
cat >"$stage/local.universal-control-handoff.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>local.universal-control-handoff</string>
    <key>ProgramArguments</key>
    <array>
        <string>$helper</string>
        <string>serve</string>
        <string>$EUID</string>
    </array>
    <key>KeepAlive</key>
    <true/>
    <key>ProcessType</key>
    <string>Interactive</string>
    <key>Sockets</key>
    <dict>
        <key>Control</key>
        <dict>
            <key>SockPathName</key>
            <string>/var/run/local.universal-control-handoff.sock</string>
            <key>SockPathOwner</key>
            <integer>$EUID</integer>
            <key>SockPathMode</key>
            <integer>384</integer>
        </dict>
    </dict>
</dict>
</plist>
EOF
/usr/bin/plutil -lint "$stage/local.universal-control-handoff.plist"

/usr/bin/sudo -v
if /usr/bin/sudo /bin/launchctl print "$service" >/dev/null 2>&1; then
	/usr/bin/sudo /bin/launchctl bootout "$service"
fi
/usr/bin/sudo /bin/mkdir -p /Library/PrivilegedHelperTools
/usr/bin/sudo /usr/bin/install -o root -g wheel -m 0755 "$stage/helper" "$helper"
/usr/bin/sudo /usr/bin/install -o root -g wheel -m 0644 "$stage/local.universal-control-handoff.plist" "$plist"
/usr/bin/sudo /bin/launchctl enable "$service"
/usr/bin/sudo /bin/launchctl bootstrap system "$plist"
/bin/mkdir -p "$state_dir"
/usr/bin/install -m 0700 "$stage/helper" "$state_dir/universal-control-handoff-client"

for ((attempt = 0; attempt < 25; ++attempt)); do
	if "$state_dir/universal-control-handoff-client" ready 2>"$stage/service-error"; then
		if [[ -f "$legacy_policy" ]]; then
			printf '# replaced by the local.universal-control-handoff launchd service\n' >"$stage/legacy-sudoers"
			/usr/bin/sudo /usr/bin/install -o root -g wheel -m 0440 "$stage/legacy-sudoers" "$legacy_policy"
		fi
		printf 'Universal Control handoff service is ready.\n'
		exit 0
	fi
	sleep 0.2
done

printf 'Universal Control handoff service did not become ready: %s\n' "$(<"$stage/service-error")" >&2
/usr/bin/sudo /bin/launchctl bootout "$service"
exit 1
