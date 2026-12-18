#!/bin/zsh
set -euo pipefail

script_dir="${0:A:h}"
project_dir="${script_dir:h}"
app_path="$project_dir/.build/ApolloCost.app"
module_cache="${APOLLOCOST_BUILD_DIR:-$project_dir/.build}/module-cache"

if (( $# )); then
  if [[ "$#" != 2 || "$1" != "--portable-preview" || "$2" != /*.app || -e "$2" || -L "$2" ]]; then
    print -u2 'Usage: build.sh [--portable-preview /absolute/path/NewPreview.app]'
    exit 2
  fi
  app_path="$2"
  portable_preview=1
else
  portable_preview=0
  mkdir -p "$project_dir/local-data"
fi
mkdir -p "$module_cache"
mkdir -p "$app_path/Contents/MacOS"
mkdir -p "$app_path/Contents/Resources"
cp "$project_dir/Resources/ICDIN-Bold.ttf" "$app_path/Contents/Resources/"
cp "$project_dir/Resources/Quicksand-Bold.ttf" "$app_path/Contents/Resources/"
cp -R "$project_dir/Resources/ReferenceIcons" "$app_path/Contents/Resources/"
cp -R "$project_dir/Resources/ReferenceCatalog" "$app_path/Contents/Resources/"
mkdir -p "$app_path/Contents/Resources/en.lproj"
cp "$project_dir/Resources/en.lproj/ApolloInterface.strings" "$app_path/Contents/Resources/en.lproj/"

missing_core_sources=()
while IFS= read -r core_file; do
  if ! grep -Fq "Sources/$core_file" "$script_dir/build.sh"; then
    missing_core_sources+=("$core_file")
  fi
done < <(sed -n '/sources: \[/,/^            \]/p' "$project_dir/Package.swift" | sed -n 's/.*"\([^"]*\.swift\)".*/\1/p')
if (( ${#missing_core_sources[@]} > 0 )); then
  print -u2 "build.sh is missing Package.swift Core files: ${missing_core_sources[*]}"
  exit 1
fi

xcrun swiftc \
  -parse-as-library \
  -module-cache-path "$module_cache" \
  -target arm64-apple-macos14.0 \
  "$project_dir/Sources/LedgerInstallment.swift" \
  "$project_dir/Sources/LedgerInstallmentLedger.swift" \
  "$project_dir/Sources/LedgerRecurring.swift" "$project_dir/Sources/LedgerRecurringLedger.swift" "$project_dir/Sources/LedgerRecurringSyncMerge.swift" "$project_dir/Sources/FinanceModels.swift" \
  "$project_dir/Sources/LedgerExternalEntryURL.swift" \
  "$project_dir/Sources/ExternalEntryURLCoordinator.swift" \
  "$project_dir/Sources/LedgerRecordCurrencyPreferences.swift" "$project_dir/Sources/LedgerRefundConversion.swift" "$project_dir/Sources/LedgerCurrency.swift" "$project_dir/Sources/LedgerModels.swift" \
  "$project_dir/Sources/LedgerBackupAssets.swift" \
  "$project_dir/Sources/LedgerBackupGroupOrder.swift" \
  "$project_dir/Sources/LedgerReimbursementAllocation.swift" \
  "$project_dir/Sources/LedgerReimbursementSyncMerge.swift" \
  "$project_dir/Sources/LedgerSplitGroup.swift" \
  "$project_dir/Sources/LedgerSplitGroupSyncMerge.swift" \
  "$project_dir/Sources/LedgerLocalPreferences.swift" \
  "$project_dir/Sources/LedgerIOSPreferences.swift" \
  "$project_dir/Sources/LedgerShareFormatter.swift" \
  "$project_dir/Sources/LedgerBackupSupplement.swift" \
  "$project_dir/Sources/LedgerPreferenceStorage.swift" \
  "$project_dir/Sources/LedgerPreferenceContext.swift" \
  "$project_dir/Sources/LedgerStartup.swift" \
  "$project_dir/Sources/LedgerPersistence.swift" \
  "$project_dir/Sources/LedgerZipArchive.swift" \
  "$project_dir/Sources/LedgerExcelExport.swift" \
  "$project_dir/Sources/LedgerCSVImport.swift" \
  "$project_dir/Sources/LedgerImportDecision.swift" \
  "$project_dir/Sources/LedgerWechatFile.swift" \
  "$project_dir/Sources/LedgerAttachments.swift" \
  "$project_dir/Sources/LedgerStore.swift" \
  "$project_dir/Sources/LedgerStore+BatchOperations.swift" \
  "$project_dir/Sources/LedgerStore+Installments.swift" \
  "$project_dir/Sources/LedgerStore+Recurring.swift" \
  "$project_dir/Sources/LedgerStore+Templates.swift" \
  "$project_dir/Sources/LedgerStatistics.swift" \
  "$project_dir/Sources/LedgerPriceSearchPolicy.swift" \
  "$project_dir/Sources/LedgerSearch.swift" \
  "$project_dir/Sources/LedgerReceipt.swift" \
  "$project_dir/Sources/ReplicaControls.swift" \
  "$project_dir/Sources/ReplicaSettings.swift" \
  "$project_dir/Sources/ReplicaSettingsOptions.swift" \
  "$project_dir/Sources/ReplicaStatisticsSettings.swift" \
  "$project_dir/Sources/ReplicaAccountSort.swift" \
  "$project_dir/Sources/ReplicaBillImageSettings.swift" \
  "$project_dir/Sources/ReplicaBillImageThumbnails.swift" \
  "$project_dir/Sources/ReplicaSettingsCurrency.swift" \
  "$project_dir/Sources/ReplicaSplitAccounts.swift" \
  "$project_dir/Sources/ReplicaTemplatePanel.swift" \
  "$project_dir/Sources/ReplicaCSVImport.swift" \
  "$project_dir/Sources/LedgerScreenshotRecognition.swift" \
  "$project_dir/Sources/LedgerScreenshotSession.swift" \
  "$project_dir/Sources/ReplicaScreenshotImport.swift" \
  "$project_dir/Sources/LedgerScreenshotImportPage.swift" \
  "$project_dir/Sources/ReplicaInstallments.swift" "$project_dir/Sources/ReplicaRecurring.swift" \
  "$project_dir/Sources/ReplicaInstallmentArchivePage.swift" \
  "$project_dir/Sources/ReplicaColorWheel.swift" \
  "$project_dir/Sources/ReplicaAmountPanel.swift" \
  "$project_dir/Sources/ReplicaCurrencyPanel.swift" \
  "$project_dir/Sources/ReplicaImagePanel.swift" \
  "$project_dir/Sources/ReplicaRecordSettings.swift" \
  "$project_dir/Sources/ReplicaRecordOptionsStyle.swift" \
  "$project_dir/Sources/LedgerMainNavigationOrder.swift" \
  "$project_dir/Sources/ReplicaMainNavigationSort.swift" \
  "$project_dir/Sources/ReplicaInterfaceLanguage.swift" \
  "$project_dir/Sources/ReplicaSavings.swift" \
  "$project_dir/Sources/LedgerRecordDateStyle.swift" \
  "$project_dir/Sources/ReplicaCalendarDatePanel.swift" \
  "$project_dir/Sources/LedgerPreciseTimelineSelection.swift" \
  "$project_dir/Sources/ReplicaPreciseTimelinePanel.swift" \
  "$project_dir/Sources/LedgerFlexibleDayPeriod.swift" \
  "$project_dir/Sources/ReplicaTwelveHourTimelinePanel.swift" \
  "$project_dir/Sources/LedgerClockDisplay.swift" \
  "$project_dir/Sources/LedgerMoneyDisplay.swift" \
  "$project_dir/Sources/LedgerAppearance.swift" \
  "$project_dir/Sources/LedgerCalendarCellDisplay.swift" \
  "$project_dir/Sources/LedgerStatisticsDisplay.swift" \
  "$project_dir/Sources/LedgerNumberFonts.swift" \
  "$project_dir/Sources/ReplicaNumberFontPanel.swift" \
  "$project_dir/Sources/ReplicaPersonalizationSettings.swift" \
  "$project_dir/Sources/ReplicaEntryCopy.swift" \
  "$project_dir/Sources/ReplicaTemplateUIPolicy.swift" \
  "$project_dir/Sources/LedgerAssetsUIPolicy.swift" \
  "$project_dir/Sources/LedgerAssetOwnerDisplay.swift" \
  "$project_dir/Sources/LedgerReimbursementDisplay.swift" \
  "$project_dir/Sources/LedgerOrdinaryEntryRoute.swift" \
  "$project_dir/Sources/SystemIconPreferences.swift" \
  "$project_dir/Sources/ReplicaOverview.swift" \
  "$project_dir/Sources/ReplicaReceipt.swift" \
  "$project_dir/Sources/ReplicaBooks.swift" \
  "$project_dir/Sources/ReplicaIconCatalog.swift" \
  "$project_dir/Sources/ReferenceBookPresets.swift" \
  "$project_dir/Sources/ReplicaBudget.swift" \
  "$project_dir/Sources/ReplicaSearch.swift" \
  "$project_dir/Sources/ReplicaCategories.swift" \
  "$project_dir/Sources/ReplicaTags.swift" \
  "$project_dir/Sources/ReplicaStatistics.swift" \
  "$project_dir/Sources/ReplicaCategoryStatistics.swift" \
  "$project_dir/Sources/ReplicaTransferDerivedDetail.swift" \
  "$project_dir/Sources/ReplicaRefundIncomeDetail.swift" \
  "$project_dir/Sources/ReplicaAccountDetail.swift" \
  "$project_dir/Sources/ReplicaAccountGroups.swift" \
  "$project_dir/Sources/ReplicaAssets.swift" \
  "$project_dir/Sources/ReplicaBorrowManager.swift" \
  "$project_dir/Sources/LedgerViews.swift" \
  "$project_dir/Sources/ApolloCostApp.swift" \
  -o "$app_path/Contents/MacOS/ApolloCost"

cat > "$app_path/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.apollo.apollocost.prototype</string>
<key>CFBundleName</key><string>ApolloCost</string>
<key>CFBundleDevelopmentRegion</key><string>zh-Hans</string>
<key>CFBundleLocalizations</key><array><string>zh-Hans</string></array>
<key>CFBundleDisplayName</key><string>ApolloCost</string>
<key>CFBundleURLTypes</key><array><dict>
<key>CFBundleURLName</key><string>local.apollo.apollocost.entry</string>
<key>CFBundleURLSchemes</key><array><string>apollocost</string></array>
</dict></array>
<key>CFBundleExecutable</key><string>ApolloCost</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>0.3.4</string>
<key>CFBundleShortVersionString</key><string>0.3.4</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST

if (( portable_preview )); then
  plist="$app_path/Contents/Info.plist"
  plutil -replace CFBundleIdentifier -string local.apollo.apollocost.portablepreview "$plist"
  plutil -replace CFBundleDisplayName -string 'ApolloCost 预览版' "$plist"
  plutil -remove CFBundleURLTypes "$plist"
  plutil -insert ApolloCostPortablePreview -bool YES "$plist"
fi

codesign --force --sign - "$app_path"
echo "Built: $app_path"
