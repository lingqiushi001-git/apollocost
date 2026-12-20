#!/bin/zsh
set -euo pipefail

verification_dir="${0:A:h}"
app_dir="${verification_dir:h}"
core_dir="${app_dir:h}/prototype"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/ApolloCostLocalSmoke.XXXXXX")"
trap 'rm -rf -- "$scratch"' EXIT
export CLANG_MODULE_CACHE_PATH="$scratch/modules"
export SWIFTPM_MODULECACHE_OVERRIDE="$scratch/modules"

build_options=(--package-path "$core_dir" --scratch-path "$scratch/build" --disable-sandbox --manifest-cache local)
swift build "${build_options[@]}"
products="$(swift build "${build_options[@]}" --show-bin-path)"
if [[ -f "$products/libApolloCostCore.a" ]]; then
    link_inputs=(-I "$products" -L "$products" -lApolloCostCore)
else
    link_inputs=(-I "$products/Modules" "$products"/ApolloCostCore.build/*.swift.o)
fi

ln -s "$core_dir/Resources/ReferenceCatalog" "$scratch/ReferenceCatalog"
xcrun swiftc -D DEBUG -module-cache-path "$scratch/modules" -parse-as-library "${link_inputs[@]}" \
    "$app_dir/ApolloCostiOS/State/AppLedgerController.swift" "$app_dir/ApolloCostiOS/State/TransactionRow.swift" \
    "$app_dir/ApolloCostiOS/Views/QuickRecordCommit.swift" "$verification_dir/LocalStoreSmoke.swift" \
    -o "$scratch/LocalStoreSmoke"
"$scratch/LocalStoreSmoke"
