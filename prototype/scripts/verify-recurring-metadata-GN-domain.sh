#!/bin/zsh
set -euo pipefail
print "R13 · Schema v45 · $0:t:r"
script_dir="${0:A:h}"
project_dir="${script_dir:h}"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/apollocost-recurring-metadata-GN.XXXXXX")"
trap 'rm -rf -- "$check_dir"' EXIT

ledger_sources=("$project_dir"/Sources/Ledger*.swift)
ledger_sources=(${ledger_sources:#"$project_dir"/Sources/LedgerViews.swift})
ledger_sources=(${ledger_sources:#"$project_dir"/Sources/LedgerScreenshotImportPage.swift})
xcrun swiftc -parse-as-library -target arm64-apple-macos13.0 \
  -module-cache-path "$check_dir/module-cache" \
  "${ledger_sources[@]}" "$project_dir"/Sources/{FinanceModels,SystemIconPreferences,ExternalEntryURLCoordinator}.swift \
  "$script_dir/verify-recurring-metadata-GN-domain.swift" -o "$check_dir/verify-recurring-metadata-GN-domain"
"$check_dir/verify-recurring-metadata-GN-domain"
