import ApolloCostCore
import Combine
import Darwin
import Foundation

@MainActor
final class AppLedgerController: ObservableObject {
    let primaryLedgerURL: URL
    var store: LedgerStore { session.store }
    var ledgerURL: URL { session.url }
    var isViewingRestoredCopy: Bool { ledgerURL != primaryLedgerURL }

    @Published var month = Date()
    @Published private var session: Session
    private var changes: AnyCancellable?
    private var acceptedExternalRequestIDs: Set<UUID> = []

    private struct Session {
        let store: LedgerStore
        let url: URL
    }

    struct BackupPackageReview {
        let summary: LedgerBackupPreview
        var canRestore: Bool { preparedCopy != nil }
        fileprivate let preparedCopy: LedgerBackupRestore.PreparedCopy?
    }

    init(ledgerURL: URL) throws {
        primaryLedgerURL = ledgerURL
        let store = try LedgerStartup.openLocalStore(at: ledgerURL) {
            try SyntheticLedger.make(populated: true)
        }
        session = Session(store: store, url: ledgerURL)
        observeStoreChanges()
        cleanupStaleRestoredCopies()
    }

    func exportExcelWorkbook(bookID: UUID? = nil, interval: DateInterval? = nil, entryID: UUID? = nil) throws -> URL {
        let destination = try temporaryDirectory(named: "ApolloCostExports")
            .appendingPathComponent("ApolloCost-Excel-\(UUID().uuidString).xlsx")
        let document = try withLedgerSnapshot { snapshot in
            Self.scopedDocumentForExport(snapshot, bookID: bookID, interval: interval, entryID: entryID)
        }
        try LedgerExcelExporter.write(document, to: destination)
        return destination
    }

    private static func scopedDocumentForExport(
        _ snapshot: LedgerDocument,
        bookID: UUID?,
        interval: DateInterval?,
        entryID: UUID?
    ) -> LedgerDocument {
        guard bookID != nil || interval != nil || entryID != nil else { return snapshot }

        var filteredEntries: [LedgerEntry]
        if let entryID {
            let candidates = snapshot.entries.filter {
                $0.id == entryID && (bookID == nil || $0.bookID == bookID)
            }
            if let target = candidates.first {
                var relatedIDs: Set<UUID> = [target.id]
                if let groupID = target.splitGroupID {
                    for member in snapshot.entries where member.splitGroupID == groupID && member.bookID == target.bookID {
                        relatedIDs.insert(member.id)
                    }
                }
                if let sourceID = target.sourceExpenseID {
                    relatedIDs.insert(sourceID)
                }
                relatedIDs.formUnion(target.claimSourceIDs)
                if let adjReceiptID = target.reimbursementAdjustmentReceiptID {
                    relatedIDs.insert(adjReceiptID)
                }
                for entry in snapshot.entries where entry.bookID == target.bookID {
                    if let sourceID = entry.sourceExpenseID, relatedIDs.contains(sourceID) {
                        relatedIDs.insert(entry.id)
                    } else if !entry.claimSourceIDs.isEmpty && !entry.claimSourceIDs.isDisjoint(with: relatedIDs) {
                        relatedIDs.insert(entry.id)
                    } else if let adjID = entry.reimbursementAdjustmentReceiptID, relatedIDs.contains(adjID) {
                        relatedIDs.insert(entry.id)
                    }
                }
                filteredEntries = snapshot.entries.filter { $0.bookID == target.bookID && relatedIDs.contains($0.id) }
            } else {
                filteredEntries = []
            }
        } else {
            filteredEntries = snapshot.entries.filter { entry in
                if let bookID, entry.bookID != bookID { return false }
                if let interval {
                    let day = entry.accountingDate
                    return day >= interval.start && day < interval.end
                }
                return true
            }
        }

        var usedBookIDs = Set(filteredEntries.compactMap(\.bookID))
        if let bookID { usedBookIDs.insert(bookID) }
        var usedAccountIDs = Set<UUID>()
        for entry in filteredEntries {
            usedAccountIDs.formUnion(entry.referencedAccountIDs)
        }

        var scoped = snapshot
        scoped.entries = filteredEntries
        scoped.books = usedBookIDs.isEmpty ? snapshot.books : snapshot.books.filter { usedBookIDs.contains($0.id) }
        if entryID != nil {
            scoped.accounts = snapshot.accounts.filter { usedAccountIDs.contains($0.id) }
        } else {
            scoped.accounts = snapshot.accounts.filter { account in
                usedAccountIDs.contains(account.id) || (bookID == nil || account.bookID == bookID)
            }
        }
        return scoped
    }

    func exportBackupPackage() throws -> URL {
        let destination = try temporaryDirectory(named: "ApolloCostExports")
            .appendingPathComponent("ApolloCost-Backup-\(UUID().uuidString).json")
        let backup = try withLedgerSnapshot { document in
            let directory = ledgerURL.deletingLastPathComponent()
            let filters = try FilterPresetPersistence(fileURL: directory.appendingPathComponent("ledger.filters.json")).load()
            let templates = try LedgerBackupTemplateCodec.loadIfPresent(from: directory.appendingPathComponent("ledger.templates.json"))
            let attachments = try LedgerBackupAssets.capture(snapshot: document.entries.flatMap(\.attachmentPaths), directory: directory)
            let groupOrder = try readAssetGroupOrder(in: directory)
            guard let localPreferences = store.preferences as? LedgerFilePreferences else {
                throw FileOperationError("无法读取当前账本的本地偏好，未生成完整备份。")
            }
            let preferences = try localPreferences.snapshot()
            return LedgerBackupDocument(format: "ApolloCostBackup", schemaVersion: LedgerBackupDocument.currentSchemaVersion,
                createdAt: Date(), ledger: document, filters: filters, templates: templates,
                supplement: LedgerBackupSupplement(attachments: attachments, assetGroupOrder: groupOrder, preferences: preferences))
        }
        try LedgerBackupExporter.write(backup, to: destination)
        return destination
    }

    func previewBackupPackage(at url: URL) throws -> BackupPackageReview {
        try withFileAccess(to: url) {
            do {
                let prepared = try LedgerBackupRestore.prepare(url)
                return BackupPackageReview(summary: prepared.preview, preparedCopy: prepared)
            } catch {
                let summary = try LedgerBackupInspector.preview(url)
                guard !summary.warnings.isEmpty else { throw error }
                return BackupPackageReview(summary: summary, preparedCopy: nil)
            }
        }
    }

    func restoreBackupToIsolatedCopy(from url: URL) throws {
        let prepared = try withFileAccess(to: url) { try LedgerBackupRestore.prepare(url) }
        try restoreBackupToIsolatedCopy(BackupPackageReview(summary: prepared.preview, preparedCopy: prepared))
    }

    func restoreBackupToIsolatedCopy(_ review: BackupPackageReview) throws {
        guard let prepared = review.preparedCopy else {
            throw FileOperationError("备份预检未通过。\n" + review.summary.warnings.joined(separator: "\n"))
        }
        let directory = try temporaryDirectory(named: "ApolloCostRestoredCopies")
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        // Core clears automaticRecurringExecution and verifies the staged preferences before publication.
        try LedgerBackupRestore.restoreCopy(prepared, to: directory)
        let url = directory.appendingPathComponent("ledger.json")
        do {
            let copy = try openExistingStore(at: url)
            switchSession(to: Session(store: copy, url: url))
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    func returnToPrimaryLedger() throws {
        guard isViewingRestoredCopy else { return }
        let closedCopyDirectory = ledgerURL.deletingLastPathComponent()
        let primary = try openExistingStore(at: primaryLedgerURL)
        switchSession(to: Session(store: primary, url: primaryLedgerURL))
        try? FileManager.default.removeItem(at: closedCopyDirectory)
    }

    private func cleanupStaleRestoredCopies() {
        let copiesRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("ApolloCostRestoredCopies", isDirectory: true)
        guard let children = try? FileManager.default.contentsOfDirectory(
            at: copiesRoot,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return }
        let activeDirectory = isViewingRestoredCopy ? ledgerURL.deletingLastPathComponent().standardizedFileURL : nil
        for directory in children where directory.standardizedFileURL != activeDirectory {
            try? FileManager.default.removeItem(at: directory)
        }
    }

    private func openExistingStore(at url: URL) throws -> LedgerStore {
        try LedgerStartup.openLocalStore(at: url) { throw CocoaError(.fileReadNoSuchFile) }
    }

    func scanRecurring(continuing: Bool = false, isActive: @escaping @MainActor () -> Bool) {
        guard !isViewingRestoredCopy, store.storageUsable else { return }
        let selected = store
        Task { @MainActor [weak self] in
            await selected.runForegroundRecurringPlans(now: Date(), continuing: continuing) {
                self?.store === selected && self?.isViewingRestoredCopy == false && isActive()
            }
        }
    }

    private func switchSession(to next: Session) {
        changes?.cancel()
        session = next
        observeStoreChanges()
        month = Date()
    }

    private func observeStoreChanges() {
        changes = store.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }

    private func withLedgerSnapshot<T>(_ read: (LedgerDocument) throws -> T) throws -> T {
        guard store.storageUsable else { throw FileOperationError("账本读取失败，无法导出。") }
        return try LedgerPersistence(fileURL: ledgerURL).withCurrentSnapshot {
            // Read the saved document and its companions under the same lock, without seeding or migrating.
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let document = try decoder.decode(LedgerDocument.self, from: Data(contentsOf: ledgerURL))
            guard (LedgerDocument.baseSchemaVersion...LedgerDocument.currentSchemaVersion).contains(document.schemaVersion) else {
                throw FileOperationError("账本版本无法导出，请重新打开账本后重试。")
            }
            return try read(document)
        }
    }

    private func readAssetGroupOrder(in directory: URL) throws -> LedgerBackupGroupOrderSnapshot? {
        let url = directory.appendingPathComponent("ledger.asset-groups.json")
        var metadata = stat()
        guard url.path.withCString({ lstat($0, &metadata) }) == 0 else {
            let code = errno
            if code == ENOENT { return nil }
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        guard metadata.st_mode & S_IFMT == S_IFREG, metadata.st_size <= LedgerBackupGroupOrderCodec.maximumBytes else {
            throw FileOperationError("分组顺序文件无效，未生成完整备份。")
        }
        return try LedgerBackupGroupOrderCodec.decode(Data(contentsOf: url),
            allowedDefaultGroupKeys: Set(LedgerAccountType.groups + ["投资账户", "借贷账户"]))
    }

    private func withFileAccess<T>(to url: URL, _ read: () throws -> T) rethrows -> T {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try read()
    }

    private func temporaryDirectory(named name: String) throws -> URL {
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(name, isDirectory: true)
        try manager.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return directory
    }

    private struct FileOperationError: LocalizedError {
        let errorDescription: String?

        init(_ message: String) { errorDescription = message }
    }

    func prepareExternalDraft(_ request: LedgerExternalEntryRequest, now: Date = Date()) throws -> EntryDraft {
        guard !isViewingRestoredCopy else { throw FileOperationError(Self.restoredCopyLinkMessage) }
        if let id = request.requestID,
           acceptedExternalRequestIDs.contains(id) || store.externalEntry(for: id) != nil {
            throw FileOperationError("这条记账链接已打开或已保存，请使用新的请求编号。")
        }
        return try store.makeExternalEntryDraft(request, now: now)
    }

    func markExternalDraftOpened(_ request: LedgerExternalEntryRequest) {
        if let id = request.requestID { acceptedExternalRequestIDs.insert(id) }
    }

    static let restoredCopyLinkMessage = "恢复副本处于只读安全模式。请返回主账本后重新打开记账链接。"

    func canWrite(bookID: UUID?) -> Bool {
        guard !isViewingRestoredCopy, let book = store.activeBook else { return false }
        return store.storageUsable && !book.isArchived && book.id == bookID
    }

    func rate(_ code: String) -> String { store.cachedCurrencyRate(code) }

    func replaceWithDemo(populated: Bool) -> String? {
        guard !isViewingRestoredCopy else { return "恢复副本处于只读安全模式。" }
        do {
            if let error = store.replaceLocalLedger(with: try SyntheticLedger.make(populated: populated)) { return error }
            month = Date()
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}

/// All names, amounts and exchange rates here are synthetic. No source file is imported.
enum SyntheticLedger {
    static func make(populated: Bool, now: Date = Date(), calendar: Calendar = .current) throws -> LedgerDocument {
        let book = LedgerBook(name: populated ? "日常演示账本" : "日常账本", colorHex: "#158073",
                              monthlyBudgetMinor: populated ? 450_000 : nil)
        guard let categories = ReferenceBookPresets.categories(index: 0, bookID: book.id) else {
            throw NSError(domain: "ApolloCost.Demo", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法读取随应用提供的标准分类。"])
        }
        let cash = LedgerAccount(name: "现金钱包", openingBalanceMinor: populated ? 183_000 : 0,
                                 bookID: book.id, kind: .cash)
        guard populated else {
            return LedgerDocument(books: [book], accounts: [cash], categories: categories, tags: [], entries: [])
        }
        let bank = LedgerAccount(name: "日常储蓄", openingBalanceMinor: 829_000, bookID: book.id, kind: .bank, sortOrder: 1)
        func wallet(_ code: String, name: String, balance: Int64, rate: String, order: Int) -> LedgerAccount {
            var account = LedgerAccount(name: name, openingBalanceMinor: balance, bookID: book.id, kind: .cash, currencyCode: code, sortOrder: order)
            account.assetValuationRate = rate
            account.openingCurrencyCode = code
            return account
        }
        let usd = wallet("USD", name: "美元钱包", balance: 35_000, rate: "7.20", order: 2)
        let hkd = wallet("HKD", name: "港币钱包", balance: 9_000, rate: "0.92", order: 3)
        let gbp = wallet("GBP", name: "英镑钱包", balance: 8_000, rate: "9.10", order: 4)
        var entries: [LedgerEntry] = []
        func add(on date: Date, kind: EntryKind, minor: Int64, name: String, note: String,
                 account: LedgerAccount, original: Int64? = nil) throws {
            guard let category = categories.first(where: { $0.kind == kind && $0.name == name })
                    ?? categories.first(where: { $0.kind == kind }) else { throw CocoaError(.fileReadCorruptFile) }
            entries.append(LedgerEntry(date: date, kind: kind, amountMinor: minor, accountID: account.id,
                                       category: category.name, note: note, bookID: book.id, categoryID: category.id,
                                       currencyCode: account.currencyCode, exchangeRate: account.assetValuationRate,
                                       originalAmountMinor: original))
        }
        let monthStart = calendar.dateInterval(of: .month, for: now)?.start ?? now
        let bookshop = max(monthStart, calendar.date(byAdding: .day, value: -1, to: now) ?? now)
        let commute = max(monthStart, calendar.date(byAdding: .day, value: -3, to: now) ?? now)
        try add(on: now, kind: .expense, minor: 3_680, name: "三餐", note: "午餐", account: cash)
        try add(on: now, kind: .income, minor: 820_000, name: "工资", note: "月度薪资", account: bank)
        try add(on: bookshop, kind: .expense, minor: 7_128, name: "书籍", note: "外文书店", account: usd, original: 990)
        try add(on: commute, kind: .expense, minor: 600, name: "地铁", note: "通勤", account: cash)
        for month in 1...5 {
            let date = calendar.date(byAdding: .month, value: -month, to: now) ?? now
            try add(on: date, kind: .income, minor: 780_000, name: "工资", note: "月度薪资", account: bank)
            try add(on: date, kind: .expense, minor: 265_000 + Int64(month) * 2_500,
                    name: "房租", note: "月度房租", account: bank)
        }
        return LedgerDocument(schemaVersion: 11, books: [book], accounts: [cash, bank, usd, hkd, gbp],
                              categories: categories, tags: [], entries: entries)
    }
}
