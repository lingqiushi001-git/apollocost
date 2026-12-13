#!/bin/zsh
set -euo pipefail

script_dir="${0:A:h}"
project_dir="${script_dir:h}"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/apollocost-preference-migration.XXXXXX")"
trap 'rm -rf -- "$check_dir"' EXIT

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
  "$project_dir/Sources/LedgerReimbursementAllocation.swift" \
  "$project_dir/Sources/LedgerSplitGroup.swift" \
  "$project_dir/Sources/LedgerLocalPreferences.swift" \
  "$project_dir/Sources/LedgerBackupSupplement.swift" \
  "$project_dir/Sources/LedgerPreferenceStorage.swift" \
  "$project_dir/Sources/LedgerPreferenceContext.swift" \
  "$project_dir/Sources/LedgerPersistence.swift" \
  "$project_dir/Sources/LedgerAttachments.swift" \
  "$script_dir/verify-preference-migration.swift" \
  -o "$check_dir/verify-preference-migration"

"$check_dir/verify-preference-migration"
