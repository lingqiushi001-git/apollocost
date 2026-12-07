#!/bin/zsh
set -euo pipefail
script_dir="${0:A:h}"
project_dir="${script_dir:h}"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/apollocost-installment-interest-store-GD.XXXXXX")"
trap 'rm -rf -- "$check_dir"' EXIT
sources=(
  LedgerInstallment LedgerInstallmentLedger LedgerRecurring LedgerRecurringLedger
  FinanceModels LedgerCurrency LedgerModels LedgerBackupAssets LedgerBackupGroupOrder
  LedgerLocalPreferences LedgerBackupSupplement LedgerPreferenceStorage LedgerPreferenceContext
  LedgerPersistence LedgerExcelExport LedgerAttachments LedgerCSVImport LedgerStore LedgerReceipt
)
source_paths=()
for source_name in "${sources[@]}"; do
  source_paths+=("$project_dir/Sources/$source_name.swift")
done
xcrun swiftc -parse-as-library -target arm64-apple-macos13.0 \
  -module-cache-path "$check_dir/module-cache" "${source_paths[@]}" \
  "$script_dir/verify-installment-interest-store-GD.swift" -o "$check_dir/verify-installment-interest-store-GD"
"$check_dir/verify-installment-interest-store-GD"
