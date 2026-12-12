#!/usr/bin/env bash
set -euo pipefail
umask 077

config_dir="$(cd "$(dirname "$0")" && pwd)"
app="$config_dir/uc-center.app"
target="$app/Contents/MacOS/uc-center"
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
fi

stage=$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/uc-center.XXXXXXXX")
trap '/usr/bin/trash "$stage"' EXIT
stage_app="$stage/uc-center.app"
/bin/mkdir -p "$stage_app/Contents/MacOS"
cat > "$stage_app/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "https://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDisplayName</key>
    <string>Universal Control Center</string>
    <key>CFBundleExecutable</key>
    <string>uc-center</string>
    <key>CFBundleIdentifier</key>
    <string>local.uc-center</string>
    <key>CFBundleName</key>
    <string>Universal Control Center</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSLocalNetworkUsageDescription</key>
    <string>Centers the pointer and focuses a window after a Universal Control crossing.</string>
</dict>
</plist>
EOF
/usr/bin/swiftc -swift-version 6 -O -warnings-as-errors -o "$stage_app/Contents/MacOS/uc-center" \
    "$config_dir/uc-center.swift"
"$stage_app/Contents/MacOS/uc-center" agent-plist "$target" > "$stage/$label.plist"
/usr/bin/plutil -lint "$stage/$label.plist"
/usr/bin/plutil -lint "$stage_app/Contents/Info.plist"
/usr/bin/codesign --force --sign - "$stage_app"
/usr/bin/codesign --verify --strict "$stage_app"
if [[ $# == 2 ]]; then
    peer_file="$config_dir/uc-center-$1"
    printf '%s\n%s\n' "$2" "$key" > "$peer_file"
    /bin/chmod 0600 "$peer_file"
fi
if /bin/launchctl print "$domain/$label" >/dev/null 2>&1; then
    /bin/launchctl bootout "$domain/$label"
fi
# Update the app in place. A trashed copy keeps its bundle identifier registered in LaunchServices,
# and `open` can then start the old build.
/usr/bin/ditto "$stage_app" "$app"
/bin/mkdir -p "$HOME/Library/LaunchAgents"
/usr/bin/install -m 0600 "$stage/$label.plist" "$plist"
/bin/launchctl enable "$domain/$label"
/bin/launchctl bootstrap "$domain" "$plist"

printf 'Universal Control centering receiver installed.\n'

# The first request makes macOS ask for Local Network access. A failed ping is only a warning:
# the peer can be offline or not paired yet, and the install itself has already succeeded.
checked=0 reached=0
for candidate in west east; do
    [[ -f "$config_dir/uc-center-$candidate" ]] || continue
    checked=1
    printf 'Checking the %s peer. Approve Local Network access for Universal Control Center if macOS asks.\n' \
        "$candidate"
    if UC_CENTER_TIMEOUT=30 "$config_dir/uc-center" ping "$candidate"; then
        reached=1
    fi
done
if (( checked && ! reached )); then
    printf 'No peer replied. Enable Universal Control Center in System Settings > Privacy & Security > Local Network,\n' >&2
    printf 'finish pairing the other Mac, then run: %s/uc-center ping west|east\n' "$config_dir" >&2
fi
