#!/bin/zsh
set -euo pipefail

script_dir="${0:A:h}"
project_dir="${script_dir:h}"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/apollocost-installment-precision-GE.XXXXXX")"
trap 'rm -rf -- "$check_dir"' EXIT

sources=(
  LedgerInstallment LedgerInstallmentLedger FinanceModels LedgerStore
  LedgerRecurring LedgerRecurringLedger LedgerCurrency LedgerModels
  LedgerBackupAssets LedgerBackupGroupOrder LedgerLocalPreferences
  LedgerBackupSupplement LedgerPreferenceStorage LedgerPreferenceContext
  LedgerExternalEntryURL LedgerPersistence LedgerExcelExport LedgerAttachments
  LedgerCSVImport LedgerReceipt
)
source_paths=()
for source_name in "${sources[@]}"; do
  source_path="$project_dir/Sources/$source_name.swift"
  if [[ ! -f "$source_path" ]]; then
    print -u2 "Missing source: $source_path"
    exit 2
  fi
  source_paths+=("$source_path")
done

xcrun swiftc -parse-as-library -target arm64-apple-macos13.0 \
  -module-cache-path "$check_dir/module-cache" "${source_paths[@]}" \
  "$script_dir/verify-installment-precision-store-GE.swift" \
  -o "$check_dir/verify-installment-precision-store-GE"

"$check_dir/verify-installment-precision-store-GE"
