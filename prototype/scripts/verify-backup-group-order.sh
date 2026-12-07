#!/bin/zsh
set -euo pipefail

script_dir="${0:A:h}"
project_dir="${script_dir:h}"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/apollocost-backup-group-order.XXXXXX")"
trap 'rm -rf -- "$check_dir"' EXIT

xcrun swiftc \
  -parse-as-library \
  -target arm64-apple-macos13.0 \
  -module-cache-path "$check_dir/module-cache" \
  "$project_dir/Sources/LedgerBackupGroupOrder.swift" \
  "$script_dir/verify-backup-group-order.swift" \
  -o "$check_dir/verify-backup-group-order"

"$check_dir/verify-backup-group-order"
