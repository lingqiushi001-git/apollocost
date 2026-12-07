#!/bin/zsh
set -euo pipefail

script_dir="${0:A:h}"
project_dir="${script_dir:h}"
draft_source="$project_dir/../stage3-work/GD-draft/LedgerInstallment.swift"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/apollocost-installment-interest-gd.XXXXXX")"
trap 'rm -rf -- "$check_dir"' EXIT

xcrun swiftc \
  -parse-as-library \
  -target arm64-apple-macos13.0 \
  -module-cache-path "$check_dir/module-cache" \
  "$draft_source" \
  "$script_dir/verify-installment-interest-GD.swift" \
  -o "$check_dir/verify-installment-interest-GD"

"$check_dir/verify-installment-interest-GD"
