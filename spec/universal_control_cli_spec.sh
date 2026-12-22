#!/usr/bin/env bash
# shellcheck shell=bash

Describe 'Universal Control CLI argument errors'
BeforeAll 'build_cli'

build_cli() {
	swift build --package-path "$PWD/universal-control" >/dev/null 2>&1
	CLI="$(swift build --package-path "$PWD/universal-control" --show-bin-path)/universal-control"
}

run_cli() { "$CLI" "$@"; }

It 'rejects a missing command'
When call run_cli
The status should equal 64
The stderr should include 'Usage: universal-control <command>'
End

It 'rejects an invalid host without echoing it'
When call run_cli pair west 'bad!host'
The status should equal 64
The stderr should not include 'bad!host'
End
End
