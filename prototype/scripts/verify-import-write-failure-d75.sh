#!/bin/zsh
set -euo pipefail
script_dir="${0:A:h}"
project_dir="${script_dir:h}"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/apollo-import-failure.XXXXXX")"
trap 'rm -rf -- "$check_dir"' EXIT
ledger_sources=("$project_dir"/Sources/Ledger*.swift)
print 'STAGE: compile independent synthetic import failure checks'
xcrun swiftc -parse-as-library -target arm64-apple-macos13.0 -module-cache-path "$check_dir/module-cache" "${ledger_sources[@]:#("$project_dir/Sources/LedgerViews.swift"|"$project_dir/Sources/LedgerScreenshotImportPage.swift")}" "$project_dir/Sources/FinanceModels.swift" "$project_dir/Sources/SystemIconPreferences.swift" "$project_dir/Sources/ExternalEntryURLCoordinator.swift" "$script_dir/verify-import-write-failure-d75.swift" -o "$check_dir/check"
print 'STAGE: run synthetic failure and recovery'
"$check_dir/check"
