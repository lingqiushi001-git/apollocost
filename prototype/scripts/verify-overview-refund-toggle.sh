#!/bin/zsh
set -euo pipefail

script_dir="${0:A:h}"
project_dir="${script_dir:h}"
check_dir="$(mktemp -d "${TMPDIR:-/tmp}/apollocost-overview-refund-toggle.XXXXXX")"
trap 'rm -rf -- "$check_dir"' EXIT

typeset -a source_files
for source_file in "$project_dir"/Sources/*.swift; do
  if [[ "${source_file:t}" != "ApolloCostApp.swift" ]]; then
    source_files+=("$source_file")
  fi
done

print -r -- "STAGE: compile independent overview preference checks"
xcrun swiftc \
  -parse-as-library \
  -target arm64-apple-macos13.0 \
  -module-cache-path "$check_dir/module-cache" \
  "${source_files[@]}" \
  "$script_dir/verify-overview-refund-toggle.swift" \
  -o "$check_dir/verify-overview-refund-toggle"

print -r -- "STAGE: run overview preference checks"
"$check_dir/verify-overview-refund-toggle" "$@"
