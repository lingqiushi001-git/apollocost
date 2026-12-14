#!/bin/zsh
set -euo pipefail
print "R13 · Schema v45 · $0:t:r"

script_dir="${0:A:h}"
project_dir="${script_dir:h}"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/apollocost-recurring-rules-ga.XXXXXX")"
trap 'rm -rf -- "$check_dir"' EXIT

xcrun swiftc \
  -parse-as-library \
  -target arm64-apple-macos13.0 \
  -module-cache-path "$check_dir/module-cache" \
  "$project_dir/Sources/LedgerRecurring.swift" \
  "$script_dir/verify-recurring-rules-GA.swift" \
  -o "$check_dir/verify-recurring-rules-GA"

"$check_dir/verify-recurring-rules-GA"
