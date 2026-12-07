#!/bin/zsh
set -euo pipefail

script_dir="${0:A:h}"
project_dir="${script_dir:h}"
request_source="$project_dir/Sources/LedgerExternalEntryURL.swift"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/apollocost-external-entry-url-gc.XXXXXX")"
trap 'rm -rf -- "$check_dir"' EXIT

xcrun swiftc \
  -parse-as-library \
  -target arm64-apple-macos13.0 \
  -module-cache-path "$check_dir/module-cache" \
  "$request_source" \
  "$script_dir/verify-external-entry-url-GC.swift" \
  -o "$check_dir/verify-external-entry-url-GC"

"$check_dir/verify-external-entry-url-GC"
