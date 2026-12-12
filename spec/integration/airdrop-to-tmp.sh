#!/bin/bash
set -euo pipefail

source_dir="$(dirname "$0")/../../home/Library/Application Support/local.airdrop-to-tmp"
work=$(mktemp -d)
pid=''
cleanup() {
	if [[ -n "$pid" ]]; then
		kill "$pid" 2>/dev/null || true
		wait "$pid" 2>/dev/null || true
	fi
	/usr/bin/trash "$work"
}
trap cleanup EXIT
in="$work/Downloads"
out="$work/destination"
mkdir "$in" "$out"
/usr/bin/swiftc -swift-version 6 -O -warnings-as-errors -framework CoreServices \
	-o "$work/mover" "$source_dir/airdrop-to-tmp.swift"
"$work/mover" "$in" "$out" "$work/first-run" &
pid=$!

wait_for() {
	local i
	for ((i = 0; i < 80; i++)); do
		[[ ! -e "$1" ]] || return 0
		kill -0 "$pid"
		sleep 0.25
	done
	printf 'timed out waiting for %s\n' "$1" >&2
	return 1
}
wait_for "$work/first-run"
tag="0081;$(printf '%x' "$(date +%s)");sharingd;$(uuidgen)"
mkdir -p "$out/project" "$in/project/deep/tree" "$in/ordinary"
touch "$out/project/original" "$in/single.txt" "$in/ordinary/child"
ln -s "$in/ordinary" "$in/project/link"
chmod 755 "$in/project"
xattr -w com.apple.quarantine "$tag" "$in/project" "$in/single.txt" "$in/ordinary/child"

# keep writing through the same descriptor so the root folder's timestamps stay unchanged
exec 3>"$in/project/deep/tree/data"
for ((i = 0; i < 12; i++)); do
	printf '%s\n' "$i" >&3
	sleep 1
	[[ -d "$in/project" ]] || {
		printf 'folder moved during nested writes\n' >&2
		exit 1
	}
done
exec 3>&-
[[ -f "$out/single.txt" ]]
wait_for "$out/project-2"
[[ ! -e "$in/project" && -f "$out/project/original" && -f "$in/ordinary/child" ]]
[[ $(stat -f %Lp "$out/project-2") == 700 ]]
[[ $(readlink "$out/project-2/link") == "$in/ordinary" ]]
[[ $(wc -l <"$out/project-2/deep/tree/data") -eq 12 ]]
[[ $(xattr -p com.apple.quarantine "$out/project-2") == "$tag" ]]
[[ $(xattr -p local.airdrop-to-tmp.handled "$out/project-2") == 1 ]]
printf 'AirDrop mover integration test passed\n'
