#!/bin/zsh
set -euo pipefail

fk_script_dir="${0:A:h}"
fk_project_dir="${fk_script_dir:h}"
fk_check_dir="$(mktemp -d "${TMPDIR:-/tmp}/apollocost-backup-templates.XXXXXX")"
trap 'rm -rf -- "$fk_check_dir"' EXIT

fk_ledger_sources=("$fk_project_dir"/Sources/Ledger*.swift)
fk_ledger_sources=(${fk_ledger_sources:#"$fk_project_dir"/Sources/LedgerViews.swift})
fk_ledger_sources=(${fk_ledger_sources:#"$fk_project_dir"/Sources/LedgerScreenshotImportPage.swift})

xcrun swiftc \
  -parse-as-library \
  -target arm64-apple-macos13.0 \
  -module-cache-path "$fk_check_dir/module-cache" \
  -framework ImageIO \
  -framework CoreGraphics \
  "${fk_ledger_sources[@]}" \
  "$fk_project_dir/Sources/FinanceModels.swift" \
  "$fk_project_dir/Sources/SystemIconPreferences.swift" \
  "$fk_project_dir/Sources/ExternalEntryURLCoordinator.swift" \
  "$fk_script_dir/verify-backup-templates.swift" \
  -o "$fk_check_dir/verify-backup-templates"

"$fk_check_dir/verify-backup-templates"
