#!/bin/zsh
set -euo pipefail
script_dir="${0:A:h}"
work_dir="${script_dir:h:h}"
source_dir="${script_dir:h}/Sources"
domain_dir="$source_dir"
deliverables_dir="$work_dir"
fixture_dir="${1:-$deliverables_dir/stage2-work/visual-fixtures/cycle-FV}"
[[ -f "$fixture_dir/ledger.json" ]] || { print -u2 "missing fictional GN fixture: $fixture_dir"; exit 2; }
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/apollocost-recurring-metadata-gn.XXXXXX")"
trap 'rm -rf -- "$check_dir"' EXIT
xcrun swiftc \
  -parse-as-library \
  -target arm64-apple-macos13.0 \
  -module-cache-path "$check_dir/module-cache" \
  "$source_dir/LedgerInstallment.swift" \
  "$source_dir/LedgerInstallmentLedger.swift" \
  "$domain_dir/LedgerRecurring.swift" \
  "$domain_dir/LedgerRecurringLedger.swift" \
  "$source_dir/FinanceModels.swift" \
  "$source_dir/LedgerExternalEntryURL.swift" \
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
  "$source_dir/LedgerStore.swift" \
  "$source_dir/LedgerReceipt.swift" \
  "$script_dir/verify-recurring-metadata-GN.swift" \
  -o "$check_dir/verify-recurring-metadata-GN"
"$check_dir/verify-recurring-metadata-GN" "$fixture_dir"
