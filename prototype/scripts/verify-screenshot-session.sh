#!/bin/zsh
set -euo pipefail

script_dir="${0:A:h}"
project_dir="${script_dir:h}"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/apollocost-screenshot-session.XXXXXX")"
trap 'rm -rf -- "$check_dir"' EXIT

xcrun swiftc \
  -parse-as-library \
  -target arm64-apple-macos13.0 \
  -module-cache-path "$check_dir/module-cache" \
  -framework Vision \
  -framework ImageIO \
  "$project_dir/Sources/LedgerScreenshotRecognition.swift" \
  "$project_dir/Sources/LedgerScreenshotSession.swift" \
  "$script_dir/verify-screenshot-session.swift" \
  -o "$check_dir/verify-screenshot-session"

"$check_dir/verify-screenshot-session"
