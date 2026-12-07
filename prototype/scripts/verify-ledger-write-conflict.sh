#!/bin/zsh
set -euo pipefail
script_dir="${0:A:h}"
source_dir="${1:-${script_dir:h}/Sources}"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/apollocost-ledger-write-conflict.XXXXXX")"
trap 'rm -rf -- "$check_dir"' EXIT

sources=("$source_dir"/Ledger*.swift)
sources=(${sources:#"$source_dir"/LedgerViews.swift})
sources=(${sources:#"$source_dir"/LedgerScreenshotImportPage.swift})
xcrun swiftc -parse-as-library -target arm64-apple-macos13.0 \
    -module-cache-path "${APOLLOCOST_MODULE_CACHE:-$check_dir/module-cache}" \
    "${sources[@]}" "$source_dir"/{FinanceModels,SystemIconPreferences,ExternalEntryURLCoordinator}.swift \
    "$script_dir/verify-ledger-write-conflict.swift" -o "$check_dir/check"
"$check_dir/check" "${@:2}"
