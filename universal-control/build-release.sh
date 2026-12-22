#!/usr/bin/env bash
set -euo pipefail

package_dir="$(cd "$(dirname "$0")" && pwd)"
dist="$package_dir/dist"
stage="$(mktemp -d "${TMPDIR:-/tmp}/universal-control-release.XXXXXXXX")"
trap '/usr/bin/trash "$stage" >/dev/null 2>&1 || true' EXIT

cd "$package_dir"
swift build -c release
bin_path="$(swift build -c release --show-bin-path)"

app="$stage/universal-control-receiver.app"
/bin/mkdir -p "$app/Contents/MacOS"
receiver="$(/usr/bin/plutil -extract CFBundleExecutable raw -o - "$package_dir/Info.plist")"
/usr/bin/ditto "$bin_path/$receiver" "$app/Contents/MacOS/$receiver"
/usr/bin/ditto "$package_dir/Info.plist" "$app/Contents/Info.plist"
/usr/bin/codesign --force --sign - "$app"
/usr/bin/codesign --verify --strict "$app"

archive="$stage/universal-control-receiver.app.zip"
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$app" "$archive"
/bin/mkdir -p "$stage/dist"
/usr/bin/ditto "$bin_path/universal-control" "$stage/dist/universal-control"
/usr/bin/ditto "$bin_path/universal-control-handoff" "$stage/dist/universal-control-handoff"
/usr/bin/ditto "$archive" "$stage/dist/universal-control-receiver.app.zip"

unpacked="$stage/unpacked"
/bin/mkdir -p "$unpacked"
/usr/bin/ditto -x -k "$archive" "$unpacked"
/usr/bin/codesign --verify --strict "$unpacked/universal-control-receiver.app"

if [[ -e "$dist" || -L "$dist" ]]; then
    /usr/bin/trash "$dist"
fi
/bin/mv "$stage/dist" "$dist"
