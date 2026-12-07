#!/bin/zsh
set -euo pipefail

script_dir="${0:A:h}"
draft_sources="$script_dir/../Sources"
base_sources="$draft_sources"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/apollocost-gm-domain.XXXXXX")"
trap 'rm -rf -- "$check_dir"' EXIT

xcrun swiftc \
  -parse-as-library \
  -target arm64-apple-macos13.0 \
  -module-cache-path "$check_dir/module-cache" \
  "$draft_sources/LedgerInstallment.swift" \
  "$draft_sources/LedgerInstallmentLedger.swift" \
  "$base_sources/LedgerRecurring.swift" \
  "$base_sources/LedgerRecurringLedger.swift" \
  "$base_sources/FinanceModels.swift" \
  "$base_sources/LedgerExternalEntryURL.swift" \
  "$base_sources/LedgerCurrency.swift" \
  "$base_sources/LedgerRefundConversion.swift" "$base_sources/LedgerModels.swift" \
  "$base_sources/LedgerBackupAssets.swift" \
  "$base_sources/LedgerBackupGroupOrder.swift" \
  "$base_sources/LedgerLocalPreferences.swift" \
  "$base_sources/LedgerBackupSupplement.swift" \
  "$base_sources/LedgerPreferenceStorage.swift" \
  "$base_sources/LedgerPreferenceContext.swift" \
  "$base_sources/LedgerPersistence.swift" \
  "$base_sources/LedgerZipArchive.swift" \
  "$base_sources/LedgerExcelExport.swift" \
  "$base_sources/LedgerAttachments.swift" \
  "$base_sources/LedgerWechatFile.swift" "$base_sources/LedgerCSVImport.swift" \
  "$base_sources/LedgerStore.swift" \
  "$base_sources/LedgerReceipt.swift" \
  "$script_dir/verify-gm-domain.swift" \
  -o "$check_dir/verify-gm-domain"

"$check_dir/verify-gm-domain"
