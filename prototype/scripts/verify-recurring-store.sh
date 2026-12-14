#!/bin/zsh
set -euo pipefail
print "R13 · Schema v45 · $0:t:r"

script_dir="${0:A:h}"
project_dir="${script_dir:h}"
recurring_check_dir="$(mktemp -d "${TMPDIR:-/tmp}/apollocost-recurring-store-check.XXXXXX")"
trap 'rm -rf -- "$recurring_check_dir"' EXIT

ledger_sources=("$project_dir"/Sources/Ledger*.swift)
ledger_sources=(${ledger_sources:#"$project_dir"/Sources/LedgerViews.swift})
ledger_sources=(${ledger_sources:#"$project_dir"/Sources/LedgerScreenshotImportPage.swift})

xcrun swiftc \
  -parse-as-library \
  -target arm64-apple-macos13.0 \
  -module-cache-path "$recurring_check_dir/module-cache" \
  "${ledger_sources[@]}" \
  "$project_dir"/Sources/{FinanceModels,SystemIconPreferences,ExternalEntryURLCoordinator}.swift \
  "$script_dir/verify-recurring-store.swift" \
  -o "$recurring_check_dir/verify-recurring-store"

"$recurring_check_dir/verify-recurring-store" "$@"

if (( $# == 0 )); then
  for scenario in foreign-transfer external-transfer receipt-isolation transfer exact-recurring-writes linked-book-rates currency linked-book income; do
    "$recurring_check_dir/verify-recurring-store" "--$scenario"
  done
fi
