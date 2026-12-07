#!/bin/zsh
set -euo pipefail

script_dir="${0:A:h}"
project_dir="${script_dir:h}"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/apollocost-local-preferences.XXXXXX")"
trap 'rm -rf -- "$check_dir"' EXIT

xcrun swiftc \
  -parse-as-library \
  -target arm64-apple-macos13.0 \
  -module-cache-path "$check_dir/module-cache" \
  -framework ImageIO \
  -framework CoreGraphics \
  "$project_dir/Sources/LedgerLocalPreferences.swift" \
  "$script_dir/verify-local-preferences.swift" \
  -o "$check_dir/verify-local-preferences"

"$check_dir/verify-local-preferences"
