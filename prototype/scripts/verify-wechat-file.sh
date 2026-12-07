#!/bin/zsh
set -euo pipefail
script_dir="${0:A:h}"
project_dir="${script_dir:h}"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/apollocost-wechat-check.XXXXXX")"
trap 'rm -rf -- "$check_dir"' EXIT
xcrun swiftc -parse-as-library "$project_dir/Sources/LedgerWechatFile.swift" "$script_dir/verify-wechat-file.swift" -o "$check_dir/check"
"$check_dir/check" "$project_dir/../stage3-work/wechat-synthetic-20261127/csv-fixtures"
