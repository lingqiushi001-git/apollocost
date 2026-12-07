#!/bin/zsh
set -euo pipefail

spm_script_dir="${0:A:h}"
spm_project_dir="${spm_script_dir:h}"
spm_check_dir="$(mktemp -d "${TMPDIR:-/tmp}/apollocost-startup-preference-migration.XXXXXX")"
trap 'rm -rf -- "$spm_check_dir"' EXIT

xcrun swiftc \
  -parse-as-library \
  -target arm64-apple-macos13.0 \
  -module-cache-path "$spm_check_dir/module-cache" \
  "$spm_project_dir/Sources/LedgerInstallment.swift" \
  "$spm_project_dir/Sources/LedgerInstallmentLedger.swift" \
  "$spm_project_dir/Sources/LedgerRecurring.swift" \
  "$spm_project_dir/Sources/LedgerRecurringLedger.swift" \
  "$spm_project_dir/Sources/FinanceModels.swift" \
  "$spm_project_dir/Sources/LedgerCurrency.swift" \
  "$spm_project_dir/Sources/LedgerRefundConversion.swift" "$spm_project_dir/Sources/LedgerModels.swift" \
  "$spm_project_dir/Sources/LedgerBackupAssets.swift" \
  "$spm_project_dir/Sources/LedgerBackupGroupOrder.swift" \
  "$spm_project_dir/Sources/LedgerLocalPreferences.swift" \
  "$spm_project_dir/Sources/LedgerBackupSupplement.swift" \
  "$spm_project_dir/Sources/LedgerPreferenceStorage.swift" \
  "$spm_project_dir/Sources/LedgerPreferenceContext.swift" \
  "$spm_project_dir/Sources/LedgerStartup.swift" \
  "$spm_project_dir/Sources/LedgerPersistence.swift" \
  "$spm_project_dir/Sources/LedgerZipArchive.swift" \
  "$spm_project_dir/Sources/LedgerExcelExport.swift" \
  "$spm_project_dir/Sources/LedgerWechatFile.swift" "$spm_project_dir/Sources/LedgerCSVImport.swift" \
  "$spm_project_dir/Sources/LedgerAttachments.swift" \
  "$spm_project_dir/Sources/LedgerStore.swift" \
  "$spm_project_dir/Sources/LedgerReceipt.swift" \
  "$spm_script_dir/verify-startup-preference-migration.swift" \
  -o "$spm_check_dir/verify-startup-preference-migration"

"$spm_check_dir/verify-startup-preference-migration"
