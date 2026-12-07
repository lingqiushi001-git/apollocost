#!/bin/zsh
set -euo pipefail

script_dir="${0:A:h}"
stage_dir="${script_dir:h}"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/apollocost-installment-settings-gh.XXXXXX")"
trap 'rm -rf -- "$check_dir"' EXIT

source_dir="$stage_dir/Sources"
xcrun swiftc \
  -parse-as-library \
  -target arm64-apple-macos13.0 \
  -module-cache-path "$check_dir/module-cache" \
  "$source_dir/LedgerInstallment.swift" \
  "$source_dir/LedgerInstallmentLedger.swift" \
  "$source_dir/LedgerRecurring.swift" \
  "$source_dir/LedgerRecurringLedger.swift" \
  "$source_dir/FinanceModels.swift" \
  "$source_dir/LedgerCurrency.swift" \
  "$source_dir/LedgerRefundConversion.swift" "$source_dir/LedgerModels.swift" \
  "$source_dir/LedgerBackupAssets.swift" \
  "$source_dir/LedgerBackupGroupOrder.swift" \
  "$source_dir/LedgerLocalPreferences.swift" \
  "$source_dir/LedgerBackupSupplement.swift" \
  "$source_dir/LedgerPreferenceStorage.swift" \
  "$source_dir/LedgerPreferenceContext.swift" \
  "$source_dir/LedgerPersistence.swift" \
  "$source_dir/LedgerZipArchive.swift" \
  "$source_dir/LedgerExcelExport.swift" \
  "$source_dir/LedgerAttachments.swift" \
  "$source_dir/LedgerWechatFile.swift" "$source_dir/LedgerCSVImport.swift" \
  "$source_dir/LedgerExternalEntryURL.swift" \
  "$source_dir/LedgerStore.swift" \
  "$source_dir/LedgerReceipt.swift" \
  "$script_dir/verify-installment-settings-GH.swift" \
  -o "$check_dir/verify-installment-settings-GH"

"$check_dir/verify-installment-settings-GH"
