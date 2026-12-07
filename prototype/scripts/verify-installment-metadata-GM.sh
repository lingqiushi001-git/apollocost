#!/bin/zsh
set -euo pipefail
script_dir="${0:A:h}"
source_dir="${script_dir:h}/Sources"
deliverables_dir="${script_dir:h:h:h}"
fixture_dir="${1:-$deliverables_dir/stage2-work/visual-fixtures/installment-metadata-GL}"
[[ -f "$fixture_dir/ledger.json" ]] || { print -u2 "missing fictional GM fixture: $fixture_dir"; exit 2; }
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/apollocost-installment-metadata-gm.XXXXXX")"
trap 'rm -rf -- "$check_dir"' EXIT
xcrun swiftc \
  -parse-as-library \
  -target arm64-apple-macos13.0 \
  -module-cache-path "$check_dir/module-cache" \
  "$source_dir/LedgerInstallment.swift" \
  "$source_dir/LedgerInstallmentLedger.swift" \
  "$source_dir/LedgerRecurring.swift" \
  "$source_dir/LedgerRecurringLedger.swift" \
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
  "$script_dir/verify-installment-metadata-GM.swift" \
  -o "$check_dir/verify-installment-metadata-GM"
"$check_dir/verify-installment-metadata-GM" "$fixture_dir"
