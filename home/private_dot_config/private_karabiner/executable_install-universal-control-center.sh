#!/usr/bin/env bash
set -euo pipefail
umask 077

config_dir="$(cd "$(dirname "$0")" && pwd)"
state_dir="$HOME/Library/Application Support/universal-control"
app="$state_dir/universal-control-center.app"
target="$app/Contents/MacOS/universal-control-center"
label=local.universal-control-center
domain="gui/$EUID"
plist="$HOME/Library/LaunchAgents/$label.plist"

if [[ "$EUID" == 0 ]] || ! /bin/launchctl print "$domain" >/dev/null 2>&1; then
	printf 'Run this in the Mac login session without sudo.\n' >&2
	exit 1
fi
if [[ $# -ne 0 ]]; then
	if [[ $# -ne 2 || ("$1" != west && "$1" != east) || ! "$2" =~ ^[a-zA-Z0-9.:%-]+$ ]]; then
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

stage=$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/universal-control-center.XXXXXXXX")
trap '/usr/bin/trash "$stage"' EXIT
stage_app="$stage/universal-control-center.app"
/bin/mkdir -p "$stage_app/Contents/MacOS"
cat >"$stage_app/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "https://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDisplayName</key>
    <string>Universal Control Center</string>
    <key>CFBundleExecutable</key>
    <string>universal-control-center</string>
    <key>CFBundleIdentifier</key>
    <string>local.universal-control-center</string>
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
/usr/bin/swiftc -swift-version 6 -O -warnings-as-errors -o "$stage_app/Contents/MacOS/universal-control-center" \
	"$config_dir/universal-control-center.swift"
"$stage_app/Contents/MacOS/universal-control-center" agent-plist "$target" >"$stage/$label.plist"
/usr/bin/plutil -lint "$stage/$label.plist"
/usr/bin/plutil -lint "$stage_app/Contents/Info.plist"
/usr/bin/codesign --force --sign - "$stage_app"
/usr/bin/codesign --verify --strict "$stage_app"
/bin/mkdir -p "$state_dir"
if [[ $# == 2 ]]; then
	peer_file="$state_dir/universal-control-center-$1"
	if [[ -L "$peer_file" || (-e "$peer_file" && ! -f "$peer_file") ]]; then
		printf 'Expected a regular peer file: %s\n' "$peer_file" >&2
		exit 1
	fi
	# umask only protects new files, so restrict an existing file before writing the key
	if [[ -f "$peer_file" ]]; then /bin/chmod 0600 "$peer_file"; fi
	printf '%s\n%s\n' "$2" "$key" >"$peer_file"
fi
if /bin/launchctl print "$domain/$label" >/dev/null 2>&1; then
	/bin/launchctl bootout "$domain/$label"
fi
# Update the app in place. A trashed copy keeps its bundle identifier registered in LaunchServices,
# and `open` can then start the old build.
/usr/bin/ditto "$stage_app" "$app"
peers=()
for candidate in west east; do
	[[ -f "$state_dir/universal-control-center-$candidate" ]] || continue
	if "$target" validate "$candidate"; then peers+=("$candidate"); fi
done
if ((${#peers[@]} == 0)); then
	# a KeepAlive agent would restart at every login even without a peer
	if [[ -f "$plist" ]]; then /usr/bin/trash "$plist"; fi
	printf 'Universal Control centering receiver installed; configure a peer before starting it.\n'
	exit 0
fi
/bin/mkdir -p "$HOME/Library/LaunchAgents"
/usr/bin/install -m 0600 "$stage/$label.plist" "$plist"
/bin/launchctl enable "$domain/$label"
/bin/launchctl bootstrap "$domain" "$plist"
printf 'Universal Control centering receiver installed and started.\n'

# The first request makes macOS ask for Local Network access. A failed ping is only a warning:
# the peer can be offline or not paired yet, and the install itself has already succeeded.
reached=0
for candidate in "${peers[@]}"; do
	printf 'Checking the %s peer. Approve Local Network access for Universal Control Center if macOS asks.\n' \
		"$candidate"
	if UNIVERSAL_CONTROL_CENTER_TIMEOUT=30 "$config_dir/universal-control-center" ping "$candidate"; then
		reached=1
	fi
done
if ((!reached)); then
	printf 'No peer replied. Enable Universal Control Center in System Settings > Privacy & Security > Local Network,\n' >&2
	printf 'finish pairing the other Mac, then run: %s/universal-control-center ping west|east\n' "$config_dir" >&2
fi
