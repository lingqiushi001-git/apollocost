#!/bin/zsh
set -euo pipefail
script_dir="${0:A:h}"
project_dir="${script_dir:h}"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/apollocost-external-entry-store-GC.XXXXXX")"
trap 'rm -rf -- "$check_dir"' EXIT
ledger_sources=("$project_dir"/Sources/Ledger*.swift)
ledger_sources=(${ledger_sources:#"$project_dir"/Sources/LedgerViews.swift})
ledger_sources=(${ledger_sources:#"$project_dir"/Sources/LedgerScreenshotImportPage.swift})
source_paths=("${ledger_sources[@]}" "$project_dir"/Sources/{FinanceModels,SystemIconPreferences,ExternalEntryURLCoordinator}.swift)
xcrun swiftc -parse-as-library -target arm64-apple-macos13.0 \
  -module-cache-path "$check_dir/module-cache" "${source_paths[@]}" \
  "$script_dir/verify-external-entry-store-GC.swift" -o "$check_dir/verify-external-entry-store-GC"
"$check_dir/verify-external-entry-store-GC" "$@"
