#!/bin/zsh
set -euo pipefail

script_dir="${0:A:h}"
project_dir="${script_dir:h}"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/apollocost-screenshot-order.XXXXXX")"
trap 'rm -rf -- "$check_dir"' EXIT

xcrun swiftc \
  -parse-as-library \
  -target arm64-apple-macos13.0 \
  -module-cache-path "$check_dir/module-cache" \
  -framework Vision \
  -framework ImageIO \
  "$project_dir/Sources/LedgerScreenshotRecognition.swift" \
  "$script_dir/verify-screenshot-recognition-order-orientation.swift" \
  -o "$check_dir/verify-screenshot-recognition-order-orientation"

"$check_dir/verify-screenshot-recognition-order-orientation"
