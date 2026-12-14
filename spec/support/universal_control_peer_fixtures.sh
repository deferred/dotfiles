#!/usr/bin/env bash

UNIVERSAL_CONTROL_TEST_PAIR_KEY='0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef'
UNIVERSAL_CONTROL_TEST_OTHER_KEY='fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210'

universal_control_write_peer() {
	local path="$1" host="$2" key="${3:-$UNIVERSAL_CONTROL_TEST_PAIR_KEY}"
	printf '%s\n%s\n' "$host" "$key" >"$path"
}
