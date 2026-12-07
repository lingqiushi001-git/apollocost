#!/bin/zsh
set -euo pipefail

script_dir="${0:A:h}"
project_dir="${script_dir:h}"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/apollocost-csv-check.XXXXXX")"
trap 'rm -rf -- "$check_dir"' EXIT

ledger_sources=("$project_dir"/Sources/Ledger*.swift)

xcrun swiftc \
  -parse-as-library \
  -target arm64-apple-macos13.0 \
  -module-cache-path "$check_dir/module-cache" \
  "${ledger_sources[@]:#("$project_dir/Sources/LedgerViews.swift"|"$project_dir/Sources/LedgerScreenshotImportPage.swift")}" \
  "$project_dir/Sources/FinanceModels.swift" \
  "$project_dir/Sources/SystemIconPreferences.swift" \
  "$project_dir/Sources/ExternalEntryURLCoordinator.swift" \
  "$script_dir/verify-csv-import.swift" \
  -o "$check_dir/verify-csv-import"

"$check_dir/verify-csv-import" \
  "$project_dir/../stage3-work/fixtures/bill-import-FQ/fictional-import-FQ.csv" \
  "$project_dir/../stage3-work/refund-import-fixtures-20261127"
