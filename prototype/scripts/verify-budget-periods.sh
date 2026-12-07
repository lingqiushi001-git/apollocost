#!/bin/zsh
set -euo pipefail
script_dir="${0:A:h}"
source_dir="${script_dir:h}/Sources"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/apollocost-budget.XXXXXX")"
trap 'rm -r -- "$check_dir"' EXIT

sources=("$source_dir"/Ledger*.swift)
sources=(${sources:#"$source_dir"/LedgerViews.swift})
sources=(${sources:#"$source_dir"/LedgerScreenshotImportPage.swift})
xcrun swiftc -parse-as-library -target arm64-apple-macos13.0 \
    -module-cache-path "${APOLLOCOST_MODULE_CACHE:-$check_dir/module-cache}" \
    "${sources[@]}" "$source_dir"/{FinanceModels,SystemIconPreferences,ExternalEntryURLCoordinator}.swift \
    "$script_dir/verify-budget-periods.swift" -o "$check_dir/verify-budget"
"$check_dir/verify-budget" "$@"
