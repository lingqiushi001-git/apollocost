#!/bin/zsh
set -euo pipefail
script_dir="${0:A:h}"
project_dir="${script_dir:h}"
render_app="$project_dir/.build/ForeignTransferRenderer.app"
mkdir -p "$render_app/Contents/MacOS" "$render_app/Contents/Resources"
cp "$project_dir/Resources/ICDIN-Bold.ttf" "$project_dir/Resources/Quicksand-Bold.ttf" "$render_app/Contents/Resources/"
cp -R "$project_dir/Resources/ReferenceIcons" "$project_dir/Resources/ReferenceCatalog" "$render_app/Contents/Resources/"
cat > "$render_app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>local.apollo.apollocost.foreign-transfer-component-renderer</string><key>CFBundleExecutable</key><string>ForeignTransferRenderer</string><key>CFBundlePackageType</key><string>APPL</string></dict></plist>
PLIST
sources=(FinanceModels LedgerCurrency LedgerModels LedgerPersistence LedgerExcelExport LedgerAttachments LedgerStore LedgerStatistics LedgerSearch LedgerReceipt ReplicaControls ReplicaColorWheel ReplicaAmountPanel ReplicaCurrencyPanel ReplicaImagePanel ReplicaRecordSettings ReplicaOverview ReplicaReceipt ReplicaBooks ReplicaIconCatalog ReferenceBookPresets ReplicaBudget ReplicaSearch ReplicaCategories ReplicaTags ReplicaStatistics ReplicaCategoryStatistics ReplicaTransferDerivedDetail ReplicaRefundIncomeDetail ReplicaAccountDetail ReplicaAccountGroups ReplicaAssets LedgerViews)
files=()
for source in "${sources[@]}"; do files+=("$project_dir/Sources/$source.swift"); done
xcrun swiftc -parse-as-library -D APOLLOCOST_SNAPSHOT -target arm64-apple-macos13.0 -module-cache-path "$project_dir/.build/module-cache" "${files[@]}" "$script_dir/render-foreign-transfer.swift" -o "$render_app/Contents/MacOS/ForeignTransferRenderer"
"$render_app/Contents/MacOS/ForeignTransferRenderer" "${1:?Supply a declared fictional foreign-transfer fixture}" "${2:?Supply a fresh diagnostic output directory}"
