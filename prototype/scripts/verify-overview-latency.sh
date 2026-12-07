#!/bin/zsh
set -euo pipefail
script_dir="${0:A:h}"
project_dir="${script_dir:h}"
run_dir="$(mktemp -d "${TMPDIR:-/tmp}/apollo-overview-latency.XXXXXX")"
trap 'rm -rf -- "$run_dir"' EXIT
sources=()
for source_file in "$project_dir"/Sources/*.swift; do
  [[ "${source_file:t}" == 'ApolloCostApp.swift' ]] || sources+=("$source_file")
done
print 'STAGE: compile synthetic overview latency check'
xcrun swiftc -parse-as-library -target arm64-apple-macos13.0 -module-cache-path "$run_dir/module-cache" "${sources[@]}" "$script_dir/verify-overview-latency.swift" -o "$run_dir/check"
print 'STAGE: render synthetic overview'
"$run_dir/check" "$project_dir/../fixture/ledger.json"
