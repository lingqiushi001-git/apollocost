#!/bin/zsh
set -euo pipefail
script_dir="${0:A:h}"
project_dir="${script_dir:h}"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/apollocost-url-coordinator.XXXXXX")"
trap 'rm -rf -- "$check_dir"' EXIT
xcrun swiftc -parse-as-library -target arm64-apple-macos13.0 \
  -module-cache-path "$check_dir/module-cache" \
  "$project_dir/Sources/LedgerExternalEntryURL.swift" \
  "$project_dir/Sources/ExternalEntryURLCoordinator.swift" \
  "$script_dir/verify-external-entry-coordinator-20261129.swift" -o "$check_dir/check"
"$check_dir/check"
