import CoreGraphics
import CryptoKit
import Foundation
import ImageIO

@MainActor
@main
struct CompleteLocalBackupCheck {
    static var checks = 0

    static func main() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory
            .appendingPathComponent("CompleteLocalBackup-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        if CommandLine.arguments.contains("--missing-filter-references") {
            try checkMissingFilterReferences(in: root)
            print("PASS: \(checks) isolated backup filter reference checks")
            return
        }
        if CommandLine.arguments.contains("--open-restored-copy") {
            try checkOpeningRestoredCopy(in: root)
            print("PASS: \(checks) isolated restored copy opening checks")
            return
        }
        if CommandLine.arguments.contains("--saved-ledger-snapshot") {
            try checkSavedLedgerSnapshot(in: root)
            print("PASS: \(checks) isolated saved ledger backup checks")
            return
        }
        if CommandLine.arguments.contains("--book-qualified-history") {
            try checkBookQualifiedHistory(in: root)
            print("PASS: \(checks) isolated book-qualified backup checks")
            return
        }

        let sourceDirectory = root.appendingPathComponent("source", isDirectory: true)
        let sourceAttachments = sourceDirectory.appendingPathComponent("attachments", isDirectory: true)
        try manager.createDirectory(at: sourceAttachments, withIntermediateDirectories: true)

        let bookA = LedgerBook(name: "虚构备份账本 A", sortOrder: 0)
        let bookB = LedgerBook(name: "虚构备份账本 B", sortOrder: 1)
        let customGroup = LedgerAssetGroup(name: "虚构自定义组", sortOrder: 0)
        var accountA = LedgerAccount(name: "虚构账户 A", openingBalanceMinor: 101_000, bookID: bookA.id)
        let accountB = LedgerAccount(name: "虚构账户 B", openingBalanceMinor: 202_000, bookID: bookB.id)
        accountA.assetGroupID = customGroup.id
        let categoriesA = LedgerDocument.defaultCategories(bookID: bookA.id)
        let categoriesB = LedgerDocument.defaultCategories(bookID: bookB.id)
        let categoryA = categoriesA.first { $0.kind == .expense }!
        let categoryB = categoriesB.first { $0.kind == .expense }!

        let imageA = try makePNG(color: [220, 60, 40, 255])
        let imageB = try makePNG(color: [30, 110, 210, 255])
        try imageA.write(to: sourceAttachments.appendingPathComponent("shared-a.png"), options: .atomic)
        try imageB.write(to: sourceAttachments.appendingPathComponent("only-b.png"), options: .atomic)

        let entryAID = UUID()
        let entryBID = UUID()
        let timestamp = Date(timeIntervalSince1970: 1_700_000_000)
        let entryA = LedgerEntry(
            id: entryAID, date: timestamp, kind: .expense, amountMinor: 1_234,
            accountID: accountA.id, category: categoryA.name, note: "虚构附件记录 A",
            bookID: bookA.id, categoryID: categoryA.id,
            attachmentPaths: ["attachments/shared-a.png"]
        )
        let entryB = LedgerEntry(
            id: entryBID, date: timestamp.addingTimeInterval(60), kind: .expense, amountMinor: 5_678,
            accountID: accountB.id, category: categoryB.name, note: "虚构附件记录 B",
            bookID: bookB.id, categoryID: categoryB.id,
            attachmentPaths: ["attachments/shared-a.png", "attachments/only-b.png"]
        )
        var ledger = LedgerDocument(
            schemaVersion: LedgerDocument.currentSchemaVersion,
            books: [bookA, bookB], accounts: [accountA, accountB],
            categories: categoriesA + categoriesB, tags: [], entries: [entryA, entryB]
        )
        ledger.assetGroups = [customGroup]
        ledger.screenshotImportReceipts = []
        ledger.importHistory = [LedgerImportHistory(id: UUID(), bookID: bookA.id, fileName: "虚构.csv",
            sourceType: "csv", createdAt: timestamp, entryIDs: [entryA.id])]

        let ledgerURL = sourceDirectory.appendingPathComponent("ledger.json")
        try LedgerPersistence(fileURL: ledgerURL).save(ledger)
        let sourceLedgerBytes = try Data(contentsOf: ledgerURL)

        let templateSource = LedgerEntry(
            date: timestamp, kind: .expense, amountMinor: 900,
            accountID: accountA.id, category: categoryA.name, note: "虚构模板快照",
            bookID: bookA.id, categoryID: categoryA.id
        )
        let templates = [LedgerRecordTemplate(bookID: bookA.id, name: "虚构备份模板", source: templateSource)]
        let templateBytes = try LedgerBackupTemplateCodec.encode(templates)
        try templateBytes.write(to: sourceDirectory.appendingPathComponent("ledger.templates.json"), options: .atomic)

        let staleBookID = UUID()
        let staleGroupID = UUID()
        let groupOrder = LedgerBackupGroupOrderSnapshot(byBook: [
            bookA.id.uuidString: [customGroup.id.uuidString, "资金账户", staleGroupID.uuidString],
            staleBookID.uuidString: [staleGroupID.uuidString]
        ])
        let allowedGroupKeys = Set(LedgerAccountType.groups + ["投资账户", "借贷账户"])
        let groupBytes = try LedgerBackupGroupOrderCodec.encode(groupOrder, allowedDefaultGroupKeys: allowedGroupKeys)
        try groupBytes.write(to: sourceDirectory.appendingPathComponent("ledger.asset-groups.json"), options: .atomic)

        let suiteName = "ApolloCost.CompleteLocalBackup.\(UUID().uuidString)"
        guard let sourcePreferences = UserDefaults(suiteName: suiteName) else {
            throw NSError(domain: "CompleteLocalBackup", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "无法创建隔离偏好域。"])
        }
        defer { sourcePreferences.removePersistentDomain(forName: suiteName) }
        let recordValues = LedgerLocalPreferenceSnapshot.RecordValues(
            automaticRemarks: false, preciseTime: true, largeKeyboard: true,
            deletePosition: "键盘左下"
        )
        sourcePreferences.set(try JSONEncoder().encode(recordValues),
                             forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
        sourcePreferences.set(["转账": "#315A8A"], forKey: LedgerLocalPreferenceSnapshot.systemIconColorsKey)
        sourcePreferences.set(["账户创建": imageA], forKey: LedgerLocalPreferenceSnapshot.systemIconImagesKey)
        sourcePreferences.set(bookA.id.uuidString, forKey: LedgerLocalPreferenceSnapshot.activeBookIDKey)
        sourcePreferences.set(true, forKey: LedgerLocalPreferenceSnapshot.showsHiddenAccountsAndBillsKey)
        sourcePreferences.set("按年统计", forKey: LedgerLocalPreferenceSnapshot.overviewCycleKey)
        sourcePreferences.set(["虚构搜索历史 E2E"], forKey: LedgerLocalPreferenceSnapshot.searchHistoryKey)
        let expectedPreferences = try LedgerLocalPreferenceSnapshot.capture(from: sourcePreferences)

        let store = LedgerStore(fileURL: ledgerURL, preferences: sourcePreferences)
        let backupURL = root.appendingPathComponent("complete-v3-backup.json")
        let exportError = store.exportBackup(to: backupURL)
        expect(exportError == nil, "Store exports the complete isolated v3 backup: \(exportError ?? "none")")

        let backupBytes = try Data(contentsOf: backupURL)
        let backup = try LedgerBackupInspector.read(backupURL)
        let preview = try LedgerBackupInspector.preview(backupURL)
        expect(backup.schemaVersion == 3 && backup.supplement != nil, "export uses schema 3 with a supplement")
        expect(preview.warnings.isEmpty, "valid complete backup has no warnings")
        expect(preview.bookCount == 2 && preview.accountCount == 2 && preview.entryCount == 2 && preview.templateCount == 1,
               "preview exposes the two-book fixture and its template")
        expect(preview.attachmentCount == 2 && preview.attachmentBytes == imageA.count + imageB.count,
               "preview counts unique referenced PNG bytes, not duplicate references")
        expect(preview.includesGroupOrder && preview.includesPreferences,
               "preview confirms group ordering and typed preferences are present")
        expect(backup.supplement?.assetGroupOrder == groupOrder,
               "export preserves custom, default, and stale group UUID order exactly")
        expect(backup.supplement?.preferences == expectedPreferences,
               "export captures the explicitly injected defaults suite")
        expect(backup.supplement?.attachments.map(\.relativePath).sorted() ==
               ["attachments/only-b.png", "attachments/shared-a.png"],
               "export captures exactly the two paths referenced by entries")

        let restoredURL = root.appendingPathComponent("restored-copy", isDirectory: true)
        try LedgerBackupRestore.restoreCopy(from: backupURL, to: restoredURL)
        let restoredLedgerURL = restoredURL.appendingPathComponent("ledger.json")
        let restoredLedger = try LedgerPersistence(fileURL: restoredLedgerURL).loadOrSeed()
        expect(bookSignature(restoredLedger) == bookSignature(ledger), "restored copy preserves book IDs and names")
        expect(accountSignature(restoredLedger) == accountSignature(ledger), "restored copy preserves account IDs and opening balances")
        expect(entrySignature(restoredLedger) == entrySignature(ledger), "restored copy preserves entry IDs, amounts, and attachment references")
        expect(restoredLedger.importHistory == ledger.importHistory, "complete backup and restore preserve file import history")

        let restoredTemplates = try LedgerBackupTemplateCodec.load(
            from: restoredURL.appendingPathComponent("ledger.templates.json"))
        let restoredTemplateBytes = try LedgerBackupTemplateCodec.encode(restoredTemplates)
        expect(restoredTemplateBytes == templateBytes,
               "restored template IDs and snapshots are byte-equivalent after encoding")

        let restoredGroupURL = restoredURL.appendingPathComponent("ledger.asset-groups.json")
        let restoredGroupOrder = try LedgerBackupGroupOrderCodec.decode(
            Data(contentsOf: restoredGroupURL), allowedDefaultGroupKeys: allowedGroupKeys)
        expect(restoredGroupOrder == groupOrder,
               "restored group-order sidecar preserves ordering and stale UUIDs exactly")

        let restoredPreferenceURL = restoredURL.appendingPathComponent("ledger.preferences.json")
        let restoredPreferences = try LedgerFilePreferences(fileURL: restoredPreferenceURL)
        let restoredPreferenceSnapshot = try restoredPreferences.snapshot()
        expect(restoredPreferenceSnapshot == expectedPreferences,
               "restored preference file decodes to the exact typed snapshot")
        let restoredScopeMarkerURL = LedgerLocalPreferenceScope.markerURL(for: restoredLedgerURL)
        let restoredScopeMarkerData = try Data(contentsOf: restoredScopeMarkerURL)
        expect(restoredScopeMarkerData == LedgerLocalPreferenceScope.markerData,
               "v3 restore writes the explicit local-preference scope marker")
        expect(restoredPreferences.lastErrorMessage == nil &&
               restoredPreferences.string(forKey: LedgerLocalPreferenceSnapshot.activeBookIDKey) == bookA.id.uuidString &&
               restoredPreferences.stringArray(forKey: LedgerLocalPreferenceSnapshot.searchHistoryKey) == ["虚构搜索历史 E2E"],
               "restored preference getters return their stored values")
        let fallbackPreferences = SpyPreferences(values: [
            LedgerLocalPreferenceSnapshot.activeBookIDKey: bookB.id.uuidString,
            "ApolloCost.testFallbackSentinel": "must-remain-unused"
        ])
        LedgerPreferenceContext.configure(for: restoredLedgerURL, fallback: fallbackPreferences)
        expect(LedgerPreferenceContext.active.lastErrorMessage == nil &&
               LedgerPreferenceContext.active.string(forKey: LedgerLocalPreferenceSnapshot.activeBookIDKey) == bookA.id.uuidString &&
               fallbackPreferences.string(forKey: "ApolloCost.testFallbackSentinel") == "must-remain-unused",
               "a valid restore marker selects its own preference sidecar, not the fallback")
        let preferenceApplySucceeded = restoredPreferences.apply(
            updates: [LedgerLocalPreferenceSnapshot.searchHistoryKey: ["恢复副本偏好更新"]], removing: [])
        let preferencesAfterReopen = try LedgerFilePreferences(fileURL: restoredPreferenceURL)
        expect(preferenceApplySucceeded && restoredPreferences.lastErrorMessage == nil &&
               preferencesAfterReopen.stringArray(forKey: LedgerLocalPreferenceSnapshot.searchHistoryKey) == ["恢复副本偏好更新"],
               "restored local preference apply persists and is readable after reopen")

        let referencedPaths = restoredLedger.entries.flatMap(\.attachmentPaths)
        let copyPayloadsBeforeSourceRemoval = try LedgerBackupAssets.capture(snapshot: referencedPaths, directory: restoredURL)
        expect(copyPayloadsBeforeSourceRemoval.map(\.data) == backup.supplement!.attachments
                .sorted { $0.relativePath < $1.relativePath }.map(\.data),
               "restored attachment files are independently readable and byte-exact")
        try manager.removeItem(at: sourceAttachments)
        let copyPayloadsAfterSourceRemoval = try LedgerBackupAssets.capture(snapshot: referencedPaths, directory: restoredURL)
        expect(copyPayloadsAfterSourceRemoval.map(\.data) == [imageB, imageA],
               "restored images remain readable after deleting only the test-owned source attachments")

        let missingManifestBackup = replacingSupplement(in: backup, attachments: Array(backup.supplement!.attachments.dropLast()))
        let missingManifestURL = root.appendingPathComponent("missing-attachment-manifest.json")
        try encodeBackup(missingManifestBackup).write(to: missingManifestURL, options: .atomic)
        let missingManifestPreview = try LedgerBackupInspector.preview(missingManifestURL)
        let missingManifestTarget = root.appendingPathComponent("missing-manifest-copy", isDirectory: true)
        let missingManifestRejected = expectThrows("backup with a missing referenced asset is rejected") {
            try LedgerBackupRestore.restoreCopy(from: missingManifestURL, to: missingManifestTarget)
        }
        expect(missingManifestRejected && !manager.fileExists(atPath: missingManifestTarget.path) &&
               !missingManifestPreview.warnings.isEmpty,
               "missing manifest entry produces a warning and no partial target")

        var badHashAssets = backup.supplement!.attachments
        let firstAsset = badHashAssets[0]
        badHashAssets[0] = LedgerBackupAssets.Payload(
            relativePath: firstAsset.relativePath, byteCount: firstAsset.byteCount,
            sha256: String(repeating: "0", count: 64), data: firstAsset.data
        )
        let badHashBackup = replacingSupplement(in: backup, attachments: badHashAssets)
        let badHashURL = root.appendingPathComponent("bad-attachment-hash.json")
        try encodeBackup(badHashBackup).write(to: badHashURL, options: .atomic)
        let badHashTarget = root.appendingPathComponent("bad-hash-copy", isDirectory: true)
        let badHashRejected = expectThrows("backup with a mismatched asset hash is rejected") {
            try LedgerBackupRestore.restoreCopy(from: badHashURL, to: badHashTarget)
        }
        expect(badHashRejected && !manager.fileExists(atPath: badHashTarget.path),
               "bad hash fails before publishing any restore target")

        var backupObject = try jsonObject(backupBytes)
        backupObject.removeValue(forKey: "supplement")
        let missingSupplementURL = root.appendingPathComponent("v3-missing-supplement.json")
        try jsonData(backupObject).write(to: missingSupplementURL, options: .atomic)
        expectThrows("schema 3 without a supplement is rejected") {
            _ = try LedgerBackupInspector.read(missingSupplementURL)
        }

        var missingGroupObject = try jsonObject(backupBytes)
        var missingGroupSupplement = missingGroupObject["supplement"] as! [String: Any]
        missingGroupSupplement.removeValue(forKey: "assetGroupOrder")
        missingGroupObject["supplement"] = missingGroupSupplement
        let missingGroupKeyURL = root.appendingPathComponent("v3-missing-group-order-key.json")
        try jsonData(missingGroupObject).write(to: missingGroupKeyURL, options: .atomic)
        expectThrows("schema 3 supplement without the explicit group-order key is rejected") {
            _ = try LedgerBackupInspector.read(missingGroupKeyURL)
        }

        var legacyLedger = ledger
        legacyLedger.entries = ledger.entries.map { entry in
            var value = entry
            value.attachmentPaths = []
            return value
        }
        let v1Backup = LedgerBackupDocument(format: "ApolloCostBackup", schemaVersion: 1,
            createdAt: timestamp, ledger: legacyLedger, filters: [], templates: nil, supplement: nil)
        let v1URL = root.appendingPathComponent("legacy-v1.json")
        try encodeBackup(v1Backup).write(to: v1URL, options: .atomic)
        try verifyLegacyBackup(v1URL, version: 1, destination: root.appendingPathComponent("legacy-v1-copy", isDirectory: true))

        let v2Backup = LedgerBackupDocument(format: "ApolloCostBackup", schemaVersion: 2,
            createdAt: timestamp, ledger: legacyLedger, filters: [], templates: [], supplement: nil)
        let v2URL = root.appendingPathComponent("legacy-v2.json")
        try encodeBackup(v2Backup).write(to: v2URL, options: .atomic)
        try verifyLegacyBackup(v2URL, version: 2, destination: root.appendingPathComponent("legacy-v2-copy", isDirectory: true))

        let hookFailureTarget = root.appendingPathComponent("hook-failure-copy", isDirectory: true)
        let hookFailed = expectThrows("injected restore hook failure is propagated") {
            try LedgerBackupRestore.restoreCopy(from: backupURL, to: hookFailureTarget) {
                throw HarnessFailure.injected
            }
        }
        let restoreTempsAfterHook = try manager.contentsOfDirectory(atPath: root.path)
            .filter { $0.hasPrefix(".apollocost-restore-") }
        expect(hookFailed && !manager.fileExists(atPath: hookFailureTarget.path) && restoreTempsAfterHook.isEmpty,
               "hook failure leaves no published target or restore staging directory")

        let existingTarget = root.appendingPathComponent("existing-target", isDirectory: true)
        try manager.createDirectory(at: existingTarget, withIntermediateDirectories: false)
        let sentinelURL = existingTarget.appendingPathComponent("keep.bin")
        let sentinel = Data("existing target sentinel".utf8)
        try sentinel.write(to: sentinelURL, options: .atomic)
        let existingRejected = expectThrows("restore refuses an already-existing target") {
            try LedgerBackupRestore.restoreCopy(from: backupURL, to: existingTarget)
        }
        let sentinelAfterRestoreAttempt = try Data(contentsOf: sentinelURL)
        expect(existingRejected && sentinelAfterRestoreAttempt == sentinel,
               "restore leaves an existing target sentinel byte-exact")

        let stagedPublication = root.appendingPathComponent("staged-publication.bin")
        let publicationTarget = root.appendingPathComponent("publication-target.bin")
        let stagedBytes = Data("new staged publication".utf8)
        let publicationSentinel = Data("must not be replaced".utf8)
        try stagedBytes.write(to: stagedPublication, options: .atomic)
        try publicationSentinel.write(to: publicationTarget, options: .atomic)
        let publicationRejected = expectThrows("exclusive publication rejects an existing destination") {
            try LedgerBackupPublication.moveExclusively(from: stagedPublication, to: publicationTarget)
        }
        let publicationTargetAfter = try Data(contentsOf: publicationTarget)
        let stagedPublicationAfter = try Data(contentsOf: stagedPublication)
        expect(publicationRejected && publicationTargetAfter == publicationSentinel &&
               stagedPublicationAfter == stagedBytes,
               "atomic no-replace leaves both existing target and staged source byte-exact")

        let sourceLedgerAfter = try Data(contentsOf: ledgerURL)
        expect(sourceLedgerAfter == sourceLedgerBytes,
               "export and failed restore attempts do not rewrite the test source ledger")
        let backupBytesAfter = try Data(contentsOf: backupURL)
        expect(backupBytesAfter == backupBytes,
               "validation and restore failures do not rewrite the exported backup")

        let spyPreferences = SpyPreferences(values: [
            LedgerLocalPreferenceSnapshot.activeBookIDKey: bookA.id.uuidString
        ])
        let spyStore = LedgerStore(fileURL: ledgerURL, preferences: spyPreferences)
        expect(spyStore.activeBookID == bookA.id && spyPreferences.applyCount == 0,
               "loading with an already-valid active book does not redundantly persist the preference")

        let financialBeforeSelection = try LedgerPersistence(fileURL: ledgerURL).loadOrSeed()
        spyPreferences.rejectedKeys = [LedgerLocalPreferenceSnapshot.activeBookIDKey]
        spyStore.selectBook(bookB.id)
        let financialAfterSelection = try LedgerPersistence(fileURL: ledgerURL).loadOrSeed()
        expect(spyStore.activeBookID == bookA.id && spyPreferences.string(forKey: LedgerLocalPreferenceSnapshot.activeBookIDKey) == bookA.id.uuidString,
               "failed active-book preference apply keeps the prior selected book")
        expect(spyPreferences.applyCount == 1 &&
               bookSignature(financialAfterSelection) == bookSignature(financialBeforeSelection) &&
               accountSignature(financialAfterSelection) == accountSignature(financialBeforeSelection) &&
               entrySignature(financialAfterSelection) == entrySignature(financialBeforeSelection),
               "failed book selection preserves the financial document without rolling back business data")

        let missingPreferenceCopy = root.appendingPathComponent("missing-preference-sidecar", isDirectory: true)
        try manager.copyItem(at: restoredURL, to: missingPreferenceCopy)
        try manager.removeItem(at: missingPreferenceCopy.appendingPathComponent("ledger.preferences.json"))
        LedgerPreferenceContext.configure(
            for: missingPreferenceCopy.appendingPathComponent("ledger.json"), fallback: fallbackPreferences)
        expect(LedgerPreferenceContext.active.lastErrorMessage != nil &&
               LedgerPreferenceContext.active.object(forKey: LedgerLocalPreferenceSnapshot.activeBookIDKey) == nil &&
               fallbackPreferences.string(forKey: "ApolloCost.testFallbackSentinel") == "must-remain-unused",
               "a scope marker with a missing preference sidecar fails closed without using fallback preferences")

        let badMarkerCopy = root.appendingPathComponent("bad-preference-scope-marker", isDirectory: true)
        try manager.copyItem(at: restoredURL, to: badMarkerCopy)
        try Data("not a preference scope marker".utf8).write(
            to: LedgerLocalPreferenceScope.markerURL(for: badMarkerCopy.appendingPathComponent("ledger.json")),
            options: .atomic)
        LedgerPreferenceContext.configure(
            for: badMarkerCopy.appendingPathComponent("ledger.json"), fallback: fallbackPreferences)
        expect(LedgerPreferenceContext.active.lastErrorMessage != nil &&
               LedgerPreferenceContext.active.object(forKey: LedgerLocalPreferenceSnapshot.activeBookIDKey) == nil &&
               fallbackPreferences.string(forKey: "ApolloCost.testFallbackSentinel") == "must-remain-unused",
               "a corrupt scope marker fails closed without falling back to unrelated preferences")

        let aliasName = "ApolloCostBackupDestination-\(UUID().uuidString)"
        let privateTmpParent = URL(fileURLWithPath: "/private/tmp", isDirectory: true)
            .appendingPathComponent(aliasName, isDirectory: true)
        try manager.createDirectory(at: privateTmpParent, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: privateTmpParent) }
        let tmpAliasParent = URL(fileURLWithPath: "/tmp", isDirectory: true)
            .appendingPathComponent(aliasName, isDirectory: true)
        let tmpAliasBackup = tmpAliasParent.appendingPathComponent("alias-export.json")
        var tmpAliasError: String?
        do { try LedgerBackupExporter.write(backup, to: tmpAliasBackup) }
        catch { tmpAliasError = error.localizedDescription }
        let tmpAliasOutputExists = manager.fileExists(atPath: privateTmpParent.appendingPathComponent("alias-export.json").path)
        if tmpAliasError != nil || !tmpAliasOutputExists {
            print("DIAGNOSTIC: /tmp export error=\(tmpAliasError ?? "none"), canonicalOutputExists=\(tmpAliasOutputExists)")
        }
        expect(tmpAliasError == nil && tmpAliasOutputExists,
               "export accepts the macOS /tmp alias and publishes under its canonical parent")
        let tmpAliasRestore = tmpAliasParent.appendingPathComponent("alias-restore", isDirectory: true)
        try LedgerBackupRestore.restoreCopy(from: backupURL, to: tmpAliasRestore)
        expect(manager.fileExists(atPath: privateTmpParent.appendingPathComponent("alias-restore/ledger.json").path),
               "restore accepts the /tmp alias and publishes under its canonical parent")

        let varAliasName = "ApolloCostBackupDestination-\(UUID().uuidString)"
        // Exercise the same /var alias inside the process-writable macOS temporary directory.
        let temporary = manager.temporaryDirectory.path
        let canonical = temporary.hasPrefix("/var/") ? "/private" + temporary : temporary
        let varRoot = URL(fileURLWithPath: canonical.hasPrefix("/private/var/") ? canonical : "/private/var/tmp")
        let privateVarTmpParent = varRoot
            .appendingPathComponent(varAliasName, isDirectory: true)
        try manager.createDirectory(at: privateVarTmpParent, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: privateVarTmpParent) }
        let varAliasParent = URL(fileURLWithPath: String(varRoot.path.dropFirst("/private".count)), isDirectory: true)
            .appendingPathComponent(varAliasName, isDirectory: true)
        let varAliasDestination = varAliasParent.appendingPathComponent("alias-export.json")
        var varAliasError: String?
        do { try LedgerBackupExporter.write(backup, to: varAliasDestination) }
        catch { varAliasError = error.localizedDescription }
        expect(varAliasError == nil &&
               manager.fileExists(atPath: privateVarTmpParent.appendingPathComponent("alias-export.json").path),
               "export accepts the macOS /var alias and publishes under its canonical parent")

        let symlinkRealParent = root.appendingPathComponent("real-export-parent", isDirectory: true)
        try manager.createDirectory(at: symlinkRealParent, withIntermediateDirectories: false)
        let symlinkSentinelURL = symlinkRealParent.appendingPathComponent("external-sentinel.bin")
        let symlinkSentinel = Data("outside sentinel remains unchanged".utf8)
        try symlinkSentinel.write(to: symlinkSentinelURL, options: .atomic)
        let symlinkParent = root.appendingPathComponent("caller-symlink-parent", isDirectory: true)
        try manager.createSymbolicLink(at: symlinkParent, withDestinationURL: symlinkRealParent)
        let rejectedSymlinkExport = expectThrows("export refuses a caller-supplied symlink parent") {
            try LedgerBackupExporter.write(backup, to: symlinkParent.appendingPathComponent("must-not-exist.json"))
        }
        let rejectedSymlinkRestore = expectThrows("restore refuses a caller-supplied symlink parent") {
            try LedgerBackupRestore.restoreCopy(from: backupURL,
                to: symlinkParent.appendingPathComponent("must-not-exist-copy", isDirectory: true))
        }
        let symlinkSentinelAfter = try Data(contentsOf: symlinkSentinelURL)
        expect(rejectedSymlinkExport && rejectedSymlinkRestore &&
               symlinkSentinelAfter == symlinkSentinel &&
               !manager.fileExists(atPath: symlinkRealParent.appendingPathComponent("must-not-exist.json").path) &&
               !manager.fileExists(atPath: symlinkRealParent.appendingPathComponent("must-not-exist-copy").path),
               "export and restore reject a symlink parent without changing its external sentinel")

        let identityParent = root.appendingPathComponent("identity-guard-parent", isDirectory: true)
        let displacedParent = root.appendingPathComponent("identity-guard-displaced", isDirectory: true)
        try manager.createDirectory(at: identityParent, withIntermediateDirectories: false)
        let guardedDestination = try LedgerBackupDestination(identityParent.appendingPathComponent("target.json"))
        try manager.moveItem(at: identityParent, to: displacedParent)
        try manager.createDirectory(at: identityParent, withIntermediateDirectories: false)
        let changedIdentityRejected = expectThrows("destination detects a replaced parent directory") {
            try guardedDestination.validateParent()
        }
        expect(changedIdentityRejected,
               "parent device/inode identity validation blocks publication after directory replacement")
        print("PASS: \(checks) complete local backup integration assertions")
    }

    private static func checkBookQualifiedHistory(in root: URL) throws {
        let date = Date(timeIntervalSince1970: 1_795_482_000)
        let later = date.addingTimeInterval(3_600)
        let cutoff = date.addingTimeInterval(86_400)
        let a = LedgerBook(name: "虚构同号甲账本", createdAt: date)
        let b = LedgerBook(name: "虚构同号乙账本", createdAt: date, sortOrder: 1)
        let cashA = LedgerAccount(name: "虚构甲现金", openingBalanceMinor: 10_000, bookID: a.id)
        let cashB = LedgerAccount(name: "虚构乙现金", openingBalanceMinor: 20_000, bookID: b.id)
        let expenseID = UUID()
        let refundID = UUID()
        let expenseA = LedgerEntry(id: expenseID, date: date, kind: .expense, amountMinor: 400,
            accountID: cashA.id, category: "虚构餐饮", note: "虚构甲原支出", bookID: a.id, createdAt: date, updatedAt: date)
        let expenseB = LedgerEntry(id: expenseID, date: date, kind: .expense, amountMinor: 700,
            accountID: cashB.id, category: "虚构餐饮", note: "虚构乙原支出", bookID: b.id, createdAt: date, updatedAt: date)
        let refundA = LedgerEntry(id: refundID, date: later, kind: .refund, amountMinor: 500,
            accountID: cashA.id, sourceExpenseID: expenseID, category: "退款", note: "虚构甲退款",
            bookID: a.id, createdAt: later, updatedAt: later)
        let refundB = LedgerEntry(id: refundID, date: later, kind: .refund, amountMinor: 900,
            accountID: cashB.id, sourceExpenseID: expenseID, category: "退款", note: "虚构乙退款",
            bookID: b.id, createdAt: later, updatedAt: later)
        let seed = LedgerDocument(books: [a, b], accounts: [cashA, cashB], categories: [], tags: [],
            entries: [expenseB, refundA, expenseA, refundB])
        let source = root.appendingPathComponent("source/ledger.json")
        try LedgerPersistence(fileURL: source).save(seed)
        let sourceBytes = try Data(contentsOf: source)
        let preferences = try LedgerFilePreferences(fileURL: source.deletingLastPathComponent()
            .appendingPathComponent("ledger.preferences.json"))
        let store = LedgerStore(fileURL: source, preferences: preferences, allowSeeding: false)
        expect(store.balanceMinor(for: cashA.id, asOf: cutoff) == 10_100, "the supported live ledger recognizes book A's refund")
        let backupURL = root.appendingPathComponent("same-id-distinct-books.json")
        let result = store.exportBackup(to: backupURL)
        expect(result == nil, "complete backup accepts two distinct book-qualified identities: \(result ?? "none")")
        let backup = try LedgerBackupInspector.read(backupURL)
        let preview = try LedgerBackupInspector.preview(backup)
        expect(preview.warnings.isEmpty && preview.entryCount == 4, "preflight sees four safe records and both source links")
        expect(backup.ledger == seed, "export keeps all IDs, book ownership, receipt links, and order")
        let copy = root.appendingPathComponent("copy")
        try LedgerBackupRestore.restoreCopy(from: backupURL, to: copy)
        let restoredURL = copy.appendingPathComponent("ledger.json")
        let restoredBytes = try Data(contentsOf: restoredURL)
        expect(restoredBytes == sourceBytes, "recovery keeps the complete canonical ledger byte-for-byte")
        let restored = LedgerStore(fileURL: restoredURL, preferences: try LedgerFilePreferences(
            fileURL: copy.appendingPathComponent("ledger.preferences.json")), allowSeeding: false)
        expect(restored.entries == [refundA, expenseA] &&
               LedgerRefundIncome.portion(forRefund: refundA, in: restored.entries)?.amount == 100 &&
               restored.balanceMinor(for: cashA.id, asOf: cutoff) == 10_100,
               "reopened book A finds its own source and one-yuan surplus")
        restored.selectBook(b.id)
        expect(restored.entries == [expenseB, refundB] &&
               LedgerRefundIncome.portion(forRefund: refundB, in: restored.entries)?.amount == 200 &&
               restored.balanceMinor(for: cashB.id, asOf: cutoff) == 20_200,
               "reopened book B finds its own source and two-yuan surplus")
        let after = try Data(contentsOf: source)
        expect(after == sourceBytes, "export, restore and switching the restored book leave the primary ledger alone")

        for (name, warnings, change) in [
            ("same-book-duplicate", "重复", { (document: inout LedgerDocument) in document.entries.append(expenseA) }),
            ("foreign-source-only", "跨账本", { (document: inout LedgerDocument) in document.entries.removeAll { $0 == expenseA } }),
            ("missing-source", "原记录不存在", { (document: inout LedgerDocument) in document.entries[1].sourceExpenseID = UUID() })
        ] {
            var invalid = seed
            change(&invalid)
            let package = LedgerBackupDocument(format: backup.format, schemaVersion: backup.schemaVersion,
                createdAt: backup.createdAt, ledger: invalid, filters: backup.filters, templates: backup.templates,
                supplement: backup.supplement)
            let file = root.appendingPathComponent(name + ".json")
            try encodeBackup(package).write(to: file)
            let invalidPreview = try LedgerBackupInspector.preview(file)
            expect(invalidPreview.warnings.contains(where: { $0.contains(warnings) }), "preflight identifies \(name)")
            let destination = root.appendingPathComponent(name + "-copy")
            let rejected = expectThrows("restore rejects \(name)") {
                try LedgerBackupRestore.restoreCopy(from: file, to: destination)
            }
            expect(rejected && !FileManager.default.fileExists(atPath: destination.path), "no partial copy after \(name)")
        }
    }

    private static func checkSavedLedgerSnapshot(in root: URL) throws {
        let date = Date(timeIntervalSince1970: 1_795_482_000)
        let nextDay = date.addingTimeInterval(86_400)
        let book = LedgerBook(name: "虚构历史甲账本", createdAt: date)
        let otherBook = LedgerBook(name: "虚构历史乙账本", createdAt: date, sortOrder: 1)
        let cash = LedgerAccount(name: "虚构甲现金", openingBalanceMinor: 10_000, bookID: book.id)
        let otherCash = LedgerAccount(name: "虚构乙现金", openingBalanceMinor: 20_000, bookID: otherBook.id)
        let category = LedgerCategory(bookID: book.id, name: "虚构餐饮", kind: .expense)
        let otherCategory = LedgerCategory(bookID: otherBook.id, name: "虚构收入", kind: .income)
        let tag = LedgerTag(bookID: book.id, name: "虚构甲标签")
        let otherTag = LedgerTag(bookID: otherBook.id, name: "虚构乙标签")
        let expense = LedgerEntry(date: date, kind: .expense, amountMinor: 300, accountID: cash.id,
            category: category.name, note: "虚构历史待报销", bookID: book.id, categoryID: category.id,
            tagIDs: [tag.id], isReimbursable: true, reimbursementStatus: .pending, createdAt: date, updatedAt: date)
        let refund = LedgerEntry(date: date, kind: .refund, amountMinor: 300, accountID: cash.id,
            sourceExpenseID: expense.id, category: "退款", note: "虚构全额退款", bookID: book.id,
            createdAt: date, updatedAt: date)
        let otherIncome = LedgerEntry(date: date, kind: .income, amountMinor: 123,
            accountID: otherCash.id, category: otherCategory.name, note: "虚构乙账收入", bookID: otherBook.id,
            categoryID: otherCategory.id, tagIDs: [otherTag.id], createdAt: date, updatedAt: date)
        let source = root.appendingPathComponent("source/ledger.json")
        let document = LedgerDocument(books: [book, otherBook], accounts: [cash, otherCash],
            categories: [category, otherCategory], tags: [tag, otherTag], entries: [expense, otherIncome, refund])
        try LedgerPersistence(fileURL: source).save(document)
        let originalBytes = try Data(contentsOf: source)
        let preferences = try LedgerFilePreferences(fileURL: source.deletingLastPathComponent()
            .appendingPathComponent("ledger.preferences.json"))
        let store = LedgerStore(fileURL: source, preferences: preferences, allowSeeding: false)
        expect(store.activeBookID == book.id, "the historical fixture opens in book A")
        expect(store.entries.first { $0.id == expense.id }?.reimbursementStatus == .refunded,
               "the active view derives the full refund from the related record")
        expect(store.balanceMinor(for: cash.id, asOf: nextDay) == 10_000,
               "the current book has a net-zero historical expense and refund")
        let backupURL = root.appendingPathComponent("historical-book-a.json")
        let exportError = store.exportBackup(to: backupURL)
        expect(exportError == nil, "the active book A backup exports: \(exportError ?? "none")")
        let backup = try LedgerBackupInspector.read(backupURL)
        expect(backup.ledger.entries.first?.reimbursementStatus == .pending,
               "the complete backup retains the saved reimbursement value and order")
        expect(backup.ledger == document, "all backed-up ledger fields and collection order match the saved document")

        let copy = root.appendingPathComponent("restore")
        try LedgerBackupRestore.restoreCopy(from: backupURL, to: copy)
        let restoredURL = copy.appendingPathComponent("ledger.json")
        let restoredBytes = try Data(contentsOf: restoredURL)
        expect(restoredBytes == originalBytes, "the restored canonical ledger matches source bytes")
        let restored = LedgerStore(fileURL: restoredURL, preferences: try LedgerFilePreferences(
            fileURL: copy.appendingPathComponent("ledger.preferences.json")), allowSeeding: false)
        expect(restored.entries.first { $0.id == expense.id }?.reimbursementStatus == .refunded &&
               restored.balanceMinor(for: cash.id, asOf: nextDay) == 10_000,
               "the restored book derives its own refund state and balance")

        store.selectBook(otherBook.id)
        expect(store.activeBookID == otherBook.id && store.entries == [otherIncome] &&
               store.balanceMinor(for: otherCash.id, asOf: nextDay) == 20_123,
               "the second book reads only its income and independent balance")
        let otherBackupURL = root.appendingPathComponent("historical-book-b.json")
        let otherExportError = store.exportBackup(to: otherBackupURL)
        expect(otherExportError == nil, "the active book B backup exports: \(otherExportError ?? "none")")
        let otherBackup = try LedgerBackupInspector.read(otherBackupURL)
        expect(otherBackup.ledger == document && otherBackup.supplement?.preferences.activeBookID == otherBook.id,
               "switching books only affects the exported active-book preference")
        let currentSourceBytes = try Data(contentsOf: source)
        expect(currentSourceBytes == originalBytes, "export and restore do not write to the source ledger")

        var newer = document
        newer.entries[1].note = "虚构乙账较新备注"
        try LedgerPersistence(fileURL: source).save(newer)
        let staleBackupURL = root.appendingPathComponent("stale-must-not-exist.json")
        expect(store.exportBackup(to: staleBackupURL) != nil &&
               !FileManager.default.fileExists(atPath: staleBackupURL.path),
               "a stale session cannot export an outdated ledger")
        let current = try LedgerPersistence(fileURL: source).loadOrSeed(allowSeeding: false)
        expect(current == newer, "a rejected export does not affect the newer source ledger")
    }

    private static func checkOpeningRestoredCopy(in root: URL) throws {
        let manager = FileManager.default
        var document = LedgerDocument.starter()
        let second = LedgerBook(name: "虚构恢复目标账本", sortOrder: 1)
        document.books.append(second)
        let primary = root.appendingPathComponent("primary/ledger.json")
        try LedgerPersistence(fileURL: primary).save(document)
        let originalBytes = try Data(contentsOf: primary)
        let backupPath = root.appendingPathComponent("v3.json")
        let savedPreferences = LedgerLocalPreferenceSnapshot(recordPreferences: .init(preciseTime: true),
            activeBookID: second.id, automaticRecurringExecution: .init(ledgerPath: primary.path, bookIDs: [second.id]))
        let supplement = LedgerBackupSupplement(attachments: [], assetGroupOrder: nil, preferences: savedPreferences)
        let backup = LedgerBackupDocument(format: "ApolloCostBackup", schemaVersion: 3, createdAt: Date(),
            ledger: document, filters: [], templates: [], supplement: supplement)
        try encodeBackup(backup).write(to: backupPath)
        let restored = root.appendingPathComponent("v3-copy", isDirectory: true)
        try LedgerBackupRestore.restoreCopy(from: backupPath, to: restored)
        let flag = LedgerBackupRestore.openCopyArgument
        func launch(_ directory: URL) throws -> LedgerStore {
            let (file, startup) = try LedgerStartup.prepareRestoredCopy(arguments: ["ApolloCost", flag, directory.path],
                primaryLedger: primary)
            return LedgerStore(fileURL: file, preferences: startup.preferences, startupMigrationError: startup.migrationError,
                allowSeeding: false)
        }
        let copy = try launch(restored)
        expect(copy.activeBookID == second.id, "the restored process uses the copy’s saved book")
        expect(copy.automaticallyExecutingRecurringBooks.isEmpty, "opening the restored copy does not restart recurring posting")
        let copyPrefs = try LedgerLocalPreferenceSnapshot.decode(Data(contentsOf: restored.appendingPathComponent("ledger.preferences.json")))
        expect(copyPrefs.recordPreferences.preciseTime && copyPrefs.activeBookID == second.id,
               "saved local preferences are loaded from the restored copy")
        expect(copy.setMonthlyBudget(amountText: "12.34") == nil, "writes can be made to the restored ledger")
        let reopened = try launch(restored)
        expect(reopened.activeBook?.monthlyBudgetMinor == 1_234, "reopening the copy reads its own updated ledger")
        expect((try? Data(contentsOf: primary)) == originalBytes, "the primary ledger is byte-for-byte unchanged")

        let earlierV3 = root.appendingPathComponent("earlier-v3-copy", isDirectory: true)
        try manager.copyItem(at: restored, to: earlierV3)
        try manager.removeItem(at: earlierV3.appendingPathComponent(".apollocost-restored-copy"))
        let earlierStore = try launch(earlierV3)
        expect(earlierStore.activeBookID == second.id, "older v3 copies with local scope remain openable")

        for version in [1, 2] {
            let source = root.appendingPathComponent("v\(version).json")
            try encodeBackup(.init(format: "ApolloCostBackup", schemaVersion: version, createdAt: Date(),
                ledger: document, filters: [], templates: version == 2 ? [] : nil)).write(to: source)
            let legacy = root.appendingPathComponent("v\(version)-copy", isDirectory: true)
            try LedgerBackupRestore.restoreCopy(from: source, to: legacy)
            let legacyPrefs = legacy.appendingPathComponent("ledger.preferences.json")
            expect(!manager.fileExists(atPath: legacyPrefs.path), "v\(version) still restores without invented saved preferences")
            let legacyStore = try launch(legacy)
            expect(legacyStore.activeBookID == document.books[0].id && manager.fileExists(atPath: legacyPrefs.path),
                   "opening v\(version) initializes only that copy’s local defaults")
            let settings = try LedgerLocalPreferenceSnapshot.decode(Data(contentsOf: legacyPrefs))
            expect(!settings.recordPreferences.preciseTime && settings.automaticRecurringExecution == nil,
                   "v\(version) does not inherit settings from another process scope")
        }
        _ = expectThrows("the declared primary directory cannot be relaunched as a restored copy") {
            _ = try LedgerStartup.prepareRestoredCopy(arguments: ["ApolloCost", flag, restored.path],
                primaryLedger: restored.appendingPathComponent("ledger.json"))
        }
        _ = expectThrows("a missing restore argument is rejected without falling back") {
            _ = try LedgerStartup.prepareRestoredCopy(arguments: ["ApolloCost", flag], primaryLedger: primary)
        }
        _ = expectThrows("an ordinary directory fails restore-copy validation") {
            _ = try launch(primary.deletingLastPathComponent())
        }
        try manager.removeItem(at: earlierV3.appendingPathComponent("ledger.preferences.json"))
        _ = expectThrows("an earlier v3 copy missing its known preference file is rejected") {
            _ = try launch(earlierV3)
        }
        try manager.removeItem(at: earlierV3.appendingPathComponent("ledger.json"))
        let missingLedger = earlierV3.appendingPathComponent("ledger.json")
        _ = expectThrows("reading a missing ledger in restored mode cannot seed a replacement") {
            _ = try LedgerPersistence(fileURL: missingLedger).loadOrSeed(allowSeeding: false)
        }
        expect(!manager.fileExists(atPath: missingLedger.path), "the missing ledger was not recreated")
        let damaged = root.appendingPathComponent("damaged-copy", isDirectory: true)
        try manager.copyItem(at: restored, to: damaged)
        let damagedPrefs = damaged.appendingPathComponent("ledger.preferences.json")
        try Data("invalid preferences".utf8).write(to: damagedPrefs)
        let guarded = try launch(damaged)
        expect(guarded.storageMessage != nil && guarded.setMonthlyBudget(amountText: "2") != nil,
               "a damaged companion fails closed without using global preferences")
        expect((try? Data(contentsOf: primary)) == originalBytes, "rejected openings leave the primary ledger unchanged")
    }

    private static func verifyLegacyBackup(_ source: URL, version: Int, destination: URL) throws {
        let backup = try LedgerBackupInspector.read(source)
        let preview = try LedgerBackupInspector.preview(source)
        expect(backup.schemaVersion == version && backup.supplement == nil,
               "legacy v\(version) remains readable without an invented supplement")
        expect(!preview.includesPreferences && !preview.includesGroupOrder && preview.attachmentCount == 0,
               "legacy v\(version) preview does not claim preferences, group order, or attachments")
        try LedgerBackupRestore.restoreCopy(from: source, to: destination)
        let manager = FileManager.default
        expect(!manager.fileExists(atPath: destination.appendingPathComponent("ledger.preferences.json").path) &&
               !manager.fileExists(atPath: destination.appendingPathComponent("ledger.asset-groups.json").path),
               "legacy v\(version) restore does not fabricate local preference or group-order sidecars")
        let restoredTemplates = try LedgerBackupTemplateCodec.load(
            from: destination.appendingPathComponent("ledger.templates.json"))
        expect(restoredTemplates.isEmpty, "legacy v\(version) without templates restores an empty template sidecar")
    }

    private static func replacingSupplement(
        in backup: LedgerBackupDocument,
        attachments: [LedgerBackupAssets.Payload]
    ) -> LedgerBackupDocument {
        let supplement = backup.supplement!
        return LedgerBackupDocument(
            format: backup.format, schemaVersion: backup.schemaVersion, createdAt: backup.createdAt,
            ledger: backup.ledger, filters: backup.filters, templates: backup.templates,
            supplement: LedgerBackupSupplement(attachments: attachments,
                assetGroupOrder: supplement.assetGroupOrder, preferences: supplement.preferences)
        )
    }

    private static func encodeBackup(_ backup: LedgerBackupDocument) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(backup)
    }

    private static func jsonObject(_ data: Data) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: data) as! [String: Any]
    }

    private static func jsonData(_ object: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    @discardableResult
    private static func expectThrows(_ label: String, _ operation: () throws -> Void) -> Bool {
        do {
            try operation()
            expect(false, label)
            return false
        } catch {
            expect(true, label)
            return true
        }
    }

    private static func checkMissingFilterReferences(in root: URL) throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let book = LedgerBook(name: "虚构主账本", createdAt: date)
        let otherBook = LedgerBook(name: "虚构次账本", createdAt: date, sortOrder: 1)
        var account = LedgerAccount(name: "虚构共享账户", openingBalanceMinor: 2_000, bookID: otherBook.id)
        account.sharedAcrossBooks = true
        var tag = LedgerTag(bookID: otherBook.id, name: "虚构共享标签")
        tag.sharedAcrossBooks = true
        let category = LedgerCategory(bookID: book.id, name: "虚构消费", kind: .expense)
        let entry = LedgerEntry(date: date, kind: .expense, amountMinor: 350, accountID: account.id,
                                category: category.name, note: "虚构流水", bookID: book.id,
                                categoryID: category.id, tagIDs: [tag.id])
        let ledger = LedgerDocument(books: [book, otherBook], accounts: [account],
                                    categories: [category], tags: [tag], entries: [entry])
        let valid = LedgerFilterPreset(bookID: book.id, name: "虚构共享条件",
                                       accountID: account.id, categoryID: category.id, tagID: tag.id)
        let filters = [
            valid,
            LedgerFilterPreset(bookID: book.id, name: "缺账户", accountID: UUID()),
            LedgerFilterPreset(bookID: book.id, name: "缺分类", categoryID: UUID()),
            LedgerFilterPreset(bookID: book.id, name: "缺标签", tagID: UUID()),
            LedgerFilterPreset(bookID: otherBook.id, name: "同一方案缺三个引用",
                               accountID: UUID(), categoryID: UUID(), tagID: UUID())
        ]
        let sample = LedgerBackupDocument(format: "ApolloCostBackup", schemaVersion: 1,
                                          createdAt: date, ledger: ledger, filters: filters)
        let oldBackup = root.appendingPathComponent("old.json")
        try LedgerBackupExporter.write(sample, to: oldBackup)
        let oldBytes = try Data(contentsOf: oldBackup)
        let prepared = try LedgerBackupRestore.prepare(oldBackup)
        expect(prepared.preview.filterCount == 5 && prepared.preview.filtersWithMissingReferences == 4,
               "legacy preflight counts affected filters across both books once per filter")
        expect(prepared.preview.warnings.isEmpty, "missing filter lookups alone do not block recovery")

        let restored = root.appendingPathComponent("restored")
        try LedgerBackupRestore.restoreCopy(prepared, to: restored)
        let restoredLedger = restored.appendingPathComponent("ledger.json")
        let recovered = try LedgerPersistence(fileURL: restoredLedger).loadOrSeed()
        let recoveredFilters = try FilterPresetPersistence(fileURL: restored.appendingPathComponent("ledger.filters.json")).load()
        expect(recovered == ledger && recoveredFilters == filters,
               "recovery preserves every bill, balance input and filter condition")
        expect((try? Data(contentsOf: oldBackup)) == oldBytes, "recovery leaves the older backup intact")

        let store = LedgerStore(fileURL: restoredLedger, preferences: SpyPreferences())
        store.selectBook(book.id)
        expect(store.validateFilter(valid) == nil, "valid shared filter remains applicable")
        expect(store.validateFilter(filters[1]) != nil && store.validateFilter(filters[2]) != nil &&
               store.validateFilter(filters[3]) != nil,
               "broken filters cannot silently widen a restored search")
        let newBackup = root.appendingPathComponent("new.json")
        expect(store.exportBackup(to: newBackup) == nil, "previously affected ledgers can still export full backups")
        let newPreview = try LedgerBackupRestore.prepare(newBackup).preview
        expect(newPreview.filtersWithMissingReferences == 4 && newPreview.warnings.isEmpty,
               "the latest backup preserves the same actionable preflight notice")

        let clean = LedgerBackupDocument(format: "ApolloCostBackup", schemaVersion: 1,
                                         createdAt: date, ledger: ledger, filters: [valid])
        let cleanPreview = try LedgerBackupInspector.preview(clean)
        expect(cleanPreview.filtersWithMissingReferences == 0 && cleanPreview.warnings.isEmpty,
               "shared accounts and tags are not reported as missing")
    }

    private static func bookSignature(_ document: LedgerDocument) -> [String] {
        document.books.map { "\($0.id.uuidString)|\($0.name)" }.sorted()
    }

    private static func accountSignature(_ document: LedgerDocument) -> [String] {
        document.accounts.map { "\($0.id.uuidString)|\($0.openingBalanceMinor)" }.sorted()
    }

    private static func entrySignature(_ document: LedgerDocument) -> [String] {
        document.entries.map {
            "\($0.id.uuidString)|\($0.bookID?.uuidString ?? "nil")|\($0.amountMinor)|\($0.attachmentPaths.sorted().joined(separator: ","))"
        }.sorted()
    }

    private static func makePNG(color: [UInt8]) throws -> Data {
        let pixels = Data(color)
        guard let provider = CGDataProvider(data: pixels as CFData) else { throw HarnessFailure.fixture }
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let image = CGImage(width: 1, height: 1, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info,
                                  provider: provider, decode: nil, shouldInterpolate: false,
                                  intent: .defaultIntent) else { throw HarnessFailure.fixture }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, "public.png" as CFString, 1, nil) else {
            throw HarnessFailure.fixture
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw HarnessFailure.fixture }
        return output as Data
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ label: String) {
        checks += 1
        guard condition() else {
            fputs("FAIL: \(label)\n", stderr)
            exit(1)
        }
        print("PASS: \(label)")
    }
}

private final class SpyPreferences: LedgerPreferenceStorage {
    private var values: [String: Any]
    private(set) var applyCount = 0
    var rejectedKeys = Set<String>()
    var lastErrorMessage: String?

    init(values: [String: Any] = [:]) { self.values = values }

    func object(forKey key: String) -> Any? { values[key] }

    @discardableResult
    func apply(updates: [String: Any], removing: Set<String>) -> Bool {
        applyCount += 1
        guard Set(updates.keys).isDisjoint(with: rejectedKeys), removing.isDisjoint(with: rejectedKeys) else {
            lastErrorMessage = "injected preference write failure"
            return false
        }
        for (key, value) in updates { values[key] = value }
        for key in removing { values.removeValue(forKey: key) }
        return true
    }

    func string(forKey key: String) -> String? { values[key] as? String }
}

private enum HarnessFailure: Error {
    case fixture
    case injected
}
