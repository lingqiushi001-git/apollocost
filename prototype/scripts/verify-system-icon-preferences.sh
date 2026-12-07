#!/bin/zsh
set -euo pipefail
script_dir="${0:A:h}"
project_dir="${script_dir:h}"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/apollocost-system-icons-check.XXXXXX")"
trap 'rm -rf -- "$check_dir"' EXIT
xcrun swiftc -parse-as-library -target arm64-apple-macos13.0 \
  -module-cache-path "$project_dir/.build/module-cache" \
  "$project_dir/Sources/LedgerLocalPreferences.swift" \
  "$project_dir/Sources/LedgerPreferenceStorage.swift" \
  "$project_dir/Sources/LedgerPreferenceContext.swift" \
  "$project_dir/Sources/SystemIconPreferences.swift" \
  "$script_dir/verify-system-icon-preferences.swift" -o "$check_dir/verify-system-icon-preferences"
"$check_dir/verify-system-icon-preferences"
