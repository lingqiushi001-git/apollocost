#!/bin/zsh
set -euo pipefail
here="${0:A:h}"
tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/apollo-sync-interface.XXXXXX")"
trap 'rm -rf -- "$tmp_dir"' EXIT
xcrun swiftc -parse-as-library "$here/SyncOutbox.swift" "$here/check.swift" -o "$tmp_dir/check"
"$tmp_dir/check"
