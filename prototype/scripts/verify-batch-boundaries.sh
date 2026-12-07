#!/bin/zsh
set -euo pipefail
script_dir="${0:A:h}"
project_dir="${script_dir:h}"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/apollocost-batch-boundaries.XXXXXX")"
trap 'rm -r -- "$check_dir"' EXIT

ledger_sources=("$project_dir"/Sources/Ledger*.swift)
ledger_sources=(${ledger_sources:#"$project_dir"/Sources/LedgerViews.swift})
ledger_sources=(${ledger_sources:#"$project_dir"/Sources/LedgerScreenshotImportPage.swift})

xcrun swiftc -parse-as-library -target arm64-apple-macos13.0 \
  -module-cache-path "$check_dir/module-cache" \
  "${ledger_sources[@]}" \
  "$project_dir"/Sources/{FinanceModels,SystemIconPreferences,ExternalEntryURLCoordinator}.swift \
  "$script_dir/verify-batch-boundaries.swift" -o "$check_dir/verify-batch-boundaries"
"$check_dir/verify-batch-boundaries" "$@"
