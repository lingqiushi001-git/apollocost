#!/bin/zsh
set -euo pipefail

script_dir="${0:A:h}"
project_dir="${script_dir:h}"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/apollocost-file-preferences.XXXXXX")"
trap 'rm -rf -- "$check_dir"' EXIT

source_dir="$project_dir/Sources"
sources=("$source_dir"/Ledger*.swift)
sources=(${sources:#"$source_dir"/LedgerViews.swift})
sources=(${sources:#"$source_dir"/LedgerScreenshotImportPage.swift})
xcrun swiftc \
  -parse-as-library \
  -target arm64-apple-macos13.0 \
  -module-cache-path "$check_dir/module-cache" \
  -framework ImageIO \
  -framework CoreGraphics \
  "${sources[@]}" "$source_dir"/{FinanceModels,SystemIconPreferences,ExternalEntryURLCoordinator}.swift \
  "$script_dir/verify-local-preference-storage.swift" \
  -o "$check_dir/verify-local-preference-storage"

"$check_dir/verify-local-preference-storage" "$@"
