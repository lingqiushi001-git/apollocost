import Foundation

@MainActor
@main struct Check {
    static func main() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent("ApolloCostBackupTemplates-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        let suiteName = "ApolloCost.BackupTemplatesCheck." + UUID().uuidString
        let isolatedPreferences = UserDefaults(suiteName: suiteName)!
        defer { isolatedPreferences.removePersistentDomain(forName: suiteName) }

        var checks = 0
        func expect(_ value: @autoclosure () -> Bool, _ label: String) {
            guard value() else { fputs("FAIL: \(label)\n", stderr); exit(1) }
            checks += 1
        }
        func rejects(_ body: () throws -> Void) -> Bool {
            do { try body(); return false } catch { return true }
        }
        func encodeBackup(_ backup: LedgerBackupDocument) throws -> Data {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            return try encoder.encode(backup)
        }
        func saveRawBackup(_ backup: LedgerBackupDocument, name: String) throws -> URL {
            let url = root.appendingPathComponent(name)
            try encodeBackup(backup).write(to: url)
            return url
        }

        let bookA = LedgerBook(name: "虚构账本 A", sortOrder: 0)
        let bookB = LedgerBook(name: "虚构账本 B", sortOrder: 1)
        let accountA = LedgerAccount(name: "A 账户", openingBalanceMinor: 100_000, bookID: bookA.id)
        let accountB = LedgerAccount(name: "B 账户", openingBalanceMinor: 200_000, bookID: bookB.id)
        var sharedAccount = LedgerAccount(name: "共享账户", openingBalanceMinor: 30_000, bookID: bookA.id)
        sharedAccount.sharedAcrossBooks = true
        let categoriesA = LedgerDocument.defaultCategories(bookID: bookA.id)
        let categoriesB = LedgerDocument.defaultCategories(bookID: bookB.id)
        let categoryA = categoriesA.first { $0.kind == .expense }!
        let categoryB = categoriesB.first { $0.kind == .expense }!
        let tagA = LedgerTag(bookID: bookA.id, name: "A 标签")
        var sharedTag = LedgerTag(bookID: bookA.id, name: "共享标签")
        sharedTag.sharedAcrossBooks = true
        let tagB = LedgerTag(bookID: bookB.id, name: "B 标签")
        let ledger = LedgerDocument(books: [bookA, bookB],
                                    accounts: [accountA, accountB, sharedAccount],
                                    categories: categoriesA + categoriesB,
                                    tags: [tagA, sharedTag, tagB], entries: [])

        func makeTemplate(bookID: UUID, sourceBookID: UUID? = nil, name: String,
                          kind: EntryKind = .expense, accountID: UUID? = nil,
                          fromAccountID: UUID? = nil, toAccountID: UUID? = nil,
                          categoryID: UUID? = nil, tagIDs: [UUID] = [], note: String = "虚构模板",
                          currencyCode: String = "CNY", exchangeRate: String? = nil) -> LedgerRecordTemplate {
            let entry = LedgerEntry(date: Date(timeIntervalSince1970: 1_700_000_000), kind: kind,
                                    amountMinor: 1234, accountID: accountID,
                                    fromAccountID: fromAccountID, toAccountID: toAccountID,
                                    feeMinor: 25, feeAccountID: accountID,
                                    category: "虚构分类", note: note,
                                    bookID: sourceBookID ?? bookID, categoryID: categoryID,
                                    tagIDs: tagIDs, currencyCode: currencyCode, exchangeRate: exchangeRate,
                                    discountMinor: 10, discountAccountID: accountID,
                                    splitLines: [LedgerSplitLine(accountID: accountID, categoryID: categoryID,
                                                                 category: "拆分分类", amountMinor: 500)])
            return LedgerRecordTemplate(bookID: bookID, name: name, source: entry)
        }

        let templates = [
            makeTemplate(bookID: bookA.id, name: "A 日常", accountID: accountA.id,
                         categoryID: categoryA.id, tagIDs: [tagA.id]),
            makeTemplate(bookID: bookB.id, name: "B 共享", accountID: sharedAccount.id,
                         categoryID: categoryB.id, tagIDs: [sharedTag.id]),
            makeTemplate(bookID: bookA.id, name: "外部转入", kind: .transfer,
                         toAccountID: accountA.id),
            makeTemplate(bookID: bookA.id, name: "同账户转账", kind: .transfer,
                         fromAccountID: accountA.id, toAccountID: accountA.id)
        ]

        // Exercise the app's real store export path using isolated JSON files.
        let sourceLedgerURL = root.appendingPathComponent("ledger.json")
        try LedgerPersistence(fileURL: sourceLedgerURL).save(ledger)
        let templateBytes = try LedgerBackupTemplateCodec.encode(templates)
        try templateBytes.write(to: root.appendingPathComponent("ledger.templates.json"))
        let store = LedgerStore(fileURL: sourceLedgerURL, preferences: isolatedPreferences)
        let backupURL = root.appendingPathComponent("apollo-v2.json")
        let storeExportError = store.exportBackup(to: backupURL)
        expect(storeExportError == nil, "store exports current schema with readable templates: \(storeExportError ?? "none")")
        let backup = try LedgerBackupInspector.read(backupURL)
        let preview = try LedgerBackupInspector.preview(backupURL)
        expect(backup.schemaVersion == 3 && backup.templates?.count == 4 && preview.templateCount == 4,
               "schema 3 stores all books' templates and exposes their count")
        expect(preview.warnings.isEmpty, "same-book and shared references pass template validation")

        let restoredURL = root.appendingPathComponent("restored-copy", isDirectory: true)
        try LedgerBackupRestore.restoreCopy(from: backupURL, to: restoredURL)
        let restoredLedgerURL = restoredURL.appendingPathComponent("ledger.json")
        let restoredStore = LedgerStore(fileURL: restoredLedgerURL, preferences: isolatedPreferences)
        let restoredTemplates = try LedgerBackupTemplateCodec.load(from: restoredURL.appendingPathComponent("ledger.templates.json"))
        let restoredTemplateBytes = try LedgerBackupTemplateCodec.encode(restoredTemplates)
        expect(restoredTemplateBytes == templateBytes,
               "restore preserves template IDs, snapshots, names, and references")
        expect(restoredStore.savedRecordTemplates.map(\.bookID).sorted { $0.uuidString < $1.uuidString } ==
               templates.map(\.bookID).sorted { $0.uuidString < $1.uuidString },
               "reopened copy keeps templates attached to their original books")
        let restoredNames = Set(restoredStore.savedRecordTemplates.map(\.name))
        expect(restoredNames == Set(["A 日常", "B 共享", "外部转入", "同账户转账"]),
               "reopened store reads the complete template sidecar")
        expect(!manager.fileExists(atPath: restoredURL.appendingPathComponent("ledger.asset-groups.json").path),
               "restore does not claim or create the excluded group-order sidecar")

        // v1 backups omit the templates key and remain readable/restorable.
        let legacyBackup = LedgerBackupDocument(format: "ApolloCostBackup", schemaVersion: 1,
                                                createdAt: Date(), ledger: ledger, filters: [], templates: nil)
        let legacyURL = try saveRawBackup(legacyBackup, name: "legacy-v1.json")
        let legacyPreview = try LedgerBackupInspector.preview(legacyURL)
        let legacyRead = try LedgerBackupInspector.read(legacyURL)
        expect(legacyRead.templates == nil && legacyPreview.templateCount == 0,
               "v1 backup without templates decodes as an empty template set")
        let legacyCopy = root.appendingPathComponent("legacy-copy", isDirectory: true)
        try LedgerBackupRestore.restoreCopy(from: legacyURL, to: legacyCopy)
        let legacyTemplates = try LedgerBackupTemplateCodec.load(from: legacyCopy.appendingPathComponent("ledger.templates.json"))
        expect(legacyTemplates.isEmpty,
               "v1 restore writes an empty template sidecar")
        var v2MissingTemplatesObject: [String: Any] = try JSONSerialization.jsonObject(with: encodeBackup(
            LedgerBackupDocument(format: "ApolloCostBackup", schemaVersion: 2, createdAt: Date(), ledger: ledger, filters: [], templates: nil))) as! [String: Any]
        v2MissingTemplatesObject.removeValue(forKey: "templates")
        let v2MissingURL = root.appendingPathComponent("v2-missing-templates.json")
        try JSONSerialization.data(withJSONObject: v2MissingTemplatesObject).write(to: v2MissingURL)
        expect(rejects { _ = try LedgerBackupInspector.read(v2MissingURL) },
               "schema 2 without a templates array is rejected")
        let unknownURL = try saveRawBackup(
            LedgerBackupDocument(format: "ApolloCostBackup", schemaVersion: 4, createdAt: Date(), ledger: ledger, filters: [], templates: []),
            name: "unknown-v4.json")
        expect(rejects { _ = try LedgerBackupInspector.read(unknownURL) }, "unknown backup schema is rejected")

        // Invalid relationships are visible in inspection and never materialized.
        let missingAccount = makeTemplate(bookID: bookA.id, name: "缺失账户", accountID: UUID(), categoryID: categoryA.id)
        let wrongBookAccount = makeTemplate(bookID: bookA.id, name: "错账本账户", accountID: accountB.id, categoryID: categoryA.id)
        let wrongCategory = makeTemplate(bookID: bookA.id, name: "错账本分类", accountID: accountA.id, categoryID: categoryB.id)
        let missingCategory = makeTemplate(bookID: bookA.id, name: "缺失分类", accountID: accountA.id, categoryID: UUID())
        let wrongTag = makeTemplate(bookID: bookA.id, name: "错账本标签", accountID: accountA.id,
                                    categoryID: categoryA.id, tagIDs: [tagB.id])
        let missingTag = makeTemplate(bookID: bookA.id, name: "缺失标签", accountID: accountA.id,
                                      categoryID: categoryA.id, tagIDs: [UUID()])
        let mismatchedOwner = makeTemplate(bookID: bookB.id, sourceBookID: bookA.id, name: "快照账本不一致",
                                           accountID: accountA.id, categoryID: categoryA.id)
        let missingBook = makeTemplate(bookID: UUID(), sourceBookID: bookA.id, name: "缺失所属账本",
                                       accountID: accountA.id, categoryID: categoryA.id)
        let unsupportedKind = makeTemplate(bookID: bookA.id, name: "不支持退款模板", kind: .refund,
                                           accountID: accountA.id, categoryID: categoryA.id)
        let unsupportedCurrency = makeTemplate(bookID: bookA.id, name: "不支持外币模板", accountID: accountA.id,
                                               categoryID: categoryA.id, currencyCode: "USD", exchangeRate: "7.2")
        let invalidCollections: [([LedgerRecordTemplate], String)] = [
            ([missingAccount], "部分模板引用的账户不存在。"),
            ([wrongBookAccount], "部分模板存在跨账本关联。"),
            ([wrongCategory], "部分模板存在跨账本关联。"),
            ([missingCategory], "部分模板引用的分类不存在。"),
            ([wrongTag], "部分模板引用的标签不存在。"),
            ([missingTag], "部分模板引用的标签不存在。"),
            ([mismatchedOwner], "模板快照账本不一致"),
            ([missingBook], "找不到所属账本"),
            ([unsupportedKind], "不支持的类型"),
            ([unsupportedCurrency], "不支持的类型"),
            ([templates[0], templates[0]], "模板标识重复。")
        ]
        for (index, pair) in invalidCollections.enumerated() {
            let badBackup = LedgerBackupDocument(format: "ApolloCostBackup", schemaVersion: 2, createdAt: Date(),
                                                 ledger: ledger, filters: [], templates: pair.0)
            let badURL = try saveRawBackup(badBackup, name: "invalid-\(index).json")
            let badPreview = try LedgerBackupInspector.preview(badURL)
            expect(badPreview.warnings.contains(where: { $0.contains(pair.1) }), "invalid template relationship warns: \(pair.1)")
            let badTarget = root.appendingPathComponent("invalid-copy-\(index)", isDirectory: true)
            expect(rejects { try LedgerBackupRestore.restoreCopy(from: badURL, to: badTarget) } &&
                   !manager.fileExists(atPath: badTarget.path), "invalid template backup creates no restore target")
        }

        // Any staging failure after ledger and filters are written removes the entire temporary copy.
        let rollbackParent = root.appendingPathComponent("rollback-parent", isDirectory: true)
        try manager.createDirectory(at: rollbackParent, withIntermediateDirectories: true)
        let rollbackTarget = rollbackParent.appendingPathComponent("will-not-exist", isDirectory: true)
        let forcedFailure = rejects {
            try LedgerBackupRestore.restoreCopy(from: backupURL, to: rollbackTarget) {
                let stagedNames = try manager.contentsOfDirectory(atPath: rollbackParent.path)
                guard let stagingName = stagedNames.first(where: { $0.hasPrefix(".apollocost-restore-") }) else {
                    expect(false, "restore creates a temporary directory before template staging")
                    throw NSError(domain: "ApolloCost.BackupTemplateCheck", code: 2)
                }
                let stagingURL = rollbackParent.appendingPathComponent(stagingName, isDirectory: true)
                let coreNames = Set(try manager.contentsOfDirectory(atPath: stagingURL.path))
                expect(coreNames.contains("ledger.json") && coreNames.contains("ledger.filters.json") &&
                       !coreNames.contains("ledger.templates.json"),
                       "failure injection occurs after core files but before template sidecar")
                throw NSError(domain: "ApolloCost.BackupTemplateCheck", code: 1)
            }
        }
        expect(forcedFailure && !manager.fileExists(atPath: rollbackTarget.path),
               "failure after core files are staged leaves no final restore directory")
        let rollbackContents = try manager.contentsOfDirectory(atPath: rollbackParent.path)
        expect(rollbackContents.isEmpty,
               "failed restore removes the partial staging directory")

        // An existing export or restore destination is preserved byte-for-byte.
        let existingExport = root.appendingPathComponent("existing.json")
        let sentinel = Data("preserve existing destination".utf8)
        try sentinel.write(to: existingExport)
        let existingExportRejected = rejects { try LedgerBackupExporter.write(backup, to: existingExport) }
        let existingExportBytes = try Data(contentsOf: existingExport)
        expect(existingExportRejected && existingExportBytes == sentinel,
               "export refuses to overwrite an existing backup")
        let existingRestore = root.appendingPathComponent("existing-copy", isDirectory: true)
        try manager.createDirectory(at: existingRestore, withIntermediateDirectories: false)
        try sentinel.write(to: existingRestore.appendingPathComponent("keep.txt"))
        let existingRestoreRejected = rejects { try LedgerBackupRestore.restoreCopy(from: backupURL, to: existingRestore) }
        let existingRestoreBytes = try Data(contentsOf: existingRestore.appendingPathComponent("keep.txt"))
        expect(existingRestoreRejected && existingRestoreBytes == sentinel,
               "restore refuses to overwrite an existing directory")

        var attachedLedger = ledger
        attachedLedger.entries = [LedgerEntry(date: Date(), kind: .expense, amountMinor: 100,
                                              accountID: accountA.id, category: "虚构", note: "有附件",
                                              bookID: bookA.id, categoryID: categoryA.id,
                                              attachmentPaths: ["attachments/fictional.png"])]
        let attachedBackup = LedgerBackupDocument(format: "ApolloCostBackup", schemaVersion: 2, createdAt: Date(),
                                                  ledger: attachedLedger, filters: [], templates: templates)
        let attachedURL = try saveRawBackup(attachedBackup, name: "attached-backup.json")
        let attachedTarget = root.appendingPathComponent("attached-copy")
        expect(rejects { try LedgerBackupRestore.restoreCopy(from: attachedURL, to: attachedTarget) } &&
               !manager.fileExists(atPath: attachedTarget.path),
               "restore continues to reject backups containing attachments")

        // The standalone template payload limit is inclusive at exactly 8 MiB.
        func largeTemplate(note: String) -> LedgerRecordTemplate {
            makeTemplate(bookID: bookA.id, name: "边界", accountID: accountA.id, categoryID: categoryA.id, note: note)
        }
        let emptyNoteTemplate = largeTemplate(note: "")
        let emptySize = try LedgerBackupTemplateCodec.encode([emptyNoteTemplate]).count
        let exactNote = String(repeating: "x", count: LedgerBackupTemplateCodec.maximumBytes - emptySize)
        let exactTemplate = largeTemplate(note: exactNote)
        let exactBytes = try LedgerBackupTemplateCodec.encode([exactTemplate])
        expect(exactBytes.count == LedgerBackupTemplateCodec.maximumBytes,
               "template JSON at exactly 8 MiB is accepted")
        let exactBackup = LedgerBackupDocument(format: "ApolloCostBackup", schemaVersion: 2, createdAt: Date(),
                                               ledger: ledger, filters: [], templates: [exactTemplate])
        let exactURL = root.appendingPathComponent("exact-8mib.json")
        try LedgerBackupExporter.write(exactBackup, to: exactURL)
        let exactPreview = try LedgerBackupInspector.preview(exactURL)
        expect(exactPreview.templateCount == 1,
               "exact 8 MiB template payload exports and previews")

        let overTemplate = largeTemplate(note: exactNote + "x")
        let overURL = root.appendingPathComponent("over-8mib.json")
        let overBackup = LedgerBackupDocument(format: "ApolloCostBackup", schemaVersion: 2, createdAt: Date(),
                                              ledger: ledger, filters: [], templates: [overTemplate])
        expect(rejects { try LedgerBackupExporter.write(overBackup, to: overURL) } &&
               !manager.fileExists(atPath: overURL.path),
               "template payload one byte above 8 MiB is rejected without output")
        let overPreview = try LedgerBackupInspector.preview(overBackup)
        expect(overPreview.warnings.contains(where: { $0.contains("超过 8 MiB") }),
               "oversized template backup is flagged during inspection")
        let overRestoreURL = root.appendingPathComponent("over-8mib-copy")
        expect(rejects { try LedgerBackupRestore.restoreCopy(from: overURL, to: overRestoreURL) } &&
               !manager.fileExists(atPath: overRestoreURL.path),
               "oversized template backup cannot be restored")

        // Reject a whole JSON document above the existing 64 MiB reader limit before writing it.
        var oversizedLedger = ledger
        let oversizedEntry = LedgerEntry(date: Date(), kind: .expense, amountMinor: 1,
                                         accountID: accountA.id, category: "虚构", note: String(repeating: "y", count: LedgerBackupInspector.maximumBackupBytes),
                                         bookID: bookA.id, categoryID: categoryA.id)
        oversizedLedger.entries = [oversizedEntry]
        let tooLargeBackup = LedgerBackupDocument(format: "ApolloCostBackup", schemaVersion: 2, createdAt: Date(),
                                                  ledger: oversizedLedger, filters: [], templates: [])
        let tooLargeURL = root.appendingPathComponent("over-64mib.json")
        expect(rejects { try LedgerBackupExporter.write(tooLargeBackup, to: tooLargeURL) } &&
               !manager.fileExists(atPath: tooLargeURL.path),
               "whole backup above 64 MiB is rejected without output")

        let oversizedInputURL = root.appendingPathComponent("oversized-input.json")
        expect(manager.createFile(atPath: oversizedInputURL.path, contents: Data()),
               "create isolated sparse oversized-input fixture")
        let oversizedHandle = try FileHandle(forWritingTo: oversizedInputURL)
        try oversizedHandle.truncate(atOffset: UInt64(LedgerBackupInspector.maximumBackupBytes + 1))
        try oversizedHandle.close()
        expect(rejects { _ = try LedgerBackupInspector.read(oversizedInputURL) },
               "backup reader rejects input larger than 64 MiB before decoding")

        print("PASS: \(checks) isolated template backup checks")
    }
}
