#!/bin/zsh
set -euo pipefail

clb_script_dir="${0:A:h}"
clb_project_dir="${clb_script_dir:h}"
clb_check_dir="$(mktemp -d "${TMPDIR:-/tmp}/apollocost-complete-local-backup.XXXXXX")"
trap 'rm -rf -- "$clb_check_dir"' EXIT

clb_ledger_sources=("$clb_project_dir"/Sources/Ledger*.swift)
clb_ledger_sources=(${clb_ledger_sources:#"$clb_project_dir"/Sources/LedgerViews.swift})
clb_ledger_sources=(${clb_ledger_sources:#"$clb_project_dir"/Sources/LedgerScreenshotImportPage.swift})

xcrun swiftc \
  -parse-as-library \
  -target arm64-apple-macos13.0 \
  -module-cache-path "$clb_check_dir/module-cache" \
  -framework ImageIO \
  -framework CoreGraphics \
  "${clb_ledger_sources[@]}" \
  "$clb_project_dir/Sources/FinanceModels.swift" \
  "$clb_project_dir/Sources/SystemIconPreferences.swift" \
  "$clb_project_dir/Sources/ExternalEntryURLCoordinator.swift" \
  "$clb_script_dir/verify-complete-local-backup.swift" \
  -o "$clb_check_dir/verify-complete-local-backup"

"$clb_check_dir/verify-complete-local-backup" "$@"
