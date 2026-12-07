#!/bin/zsh
set -euo pipefail

script_dir="${0:A:h}"
project_dir="${script_dir:h}"
source_dir="$project_dir/Sources"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/apollocost-screenshot-selection-FZ.XXXXXX")"
trap 'rm -rf -- "$check_dir"' EXIT

store_hash="$(shasum -a 256 "$project_dir/Sources/LedgerStore.swift" | awk '{print $1}')"
print "LedgerStore.swift SHA-256: $store_hash"

xcrun swiftc \
  -parse-as-library \
  -target arm64-apple-macos13.0 \
  -module-cache-path "$check_dir/module-cache" \
  -framework ImageIO \
  -framework CoreGraphics \
  "$project_dir/Sources/LedgerInstallment.swift" \
  "$project_dir/Sources/LedgerInstallmentLedger.swift" \
  "$project_dir/Sources/LedgerRecurring.swift" \
  "$project_dir/Sources/LedgerRecurringLedger.swift" \
  "$project_dir/Sources/FinanceModels.swift" \
  "$project_dir/Sources/LedgerCurrency.swift" \
  "$project_dir/Sources/LedgerRefundConversion.swift" "$project_dir/Sources/LedgerModels.swift" \
  "$project_dir/Sources/LedgerBackupAssets.swift" \
  "$project_dir/Sources/LedgerBackupGroupOrder.swift" \
  "$project_dir/Sources/LedgerLocalPreferences.swift" \
  "$project_dir/Sources/LedgerBackupSupplement.swift" \
  "$project_dir/Sources/LedgerPreferenceStorage.swift" \
  "$project_dir/Sources/LedgerPreferenceContext.swift" \
  "$project_dir/Sources/LedgerPersistence.swift" \
  "$source_dir/LedgerZipArchive.swift" \
  "$project_dir/Sources/LedgerExcelExport.swift" \
  "$project_dir/Sources/LedgerAttachments.swift" \
  "$project_dir/Sources/LedgerWechatFile.swift" "$project_dir/Sources/LedgerCSVImport.swift" \
  "$project_dir/Sources/LedgerStore.swift" \
  "$script_dir/verify-screenshot-selection-FZ.swift" \
  -o "$check_dir/verify-screenshot-selection-FZ"

"$check_dir/verify-screenshot-selection-FZ"
