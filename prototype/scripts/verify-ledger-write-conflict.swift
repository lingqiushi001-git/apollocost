import Darwin
import Foundation

@main struct LedgerWriteConflictChecks {
    @MainActor static func main() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("apollocost-ledger-write-check-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let path = directory.appendingPathComponent("ledger.json")
        if let flag = CommandLine.arguments.firstIndex(of: "--screenshot-ocr-import") {
            guard CommandLine.arguments.indices.contains(flag + 1) else { throw CocoaError(.fileNoSuchFile) }
            let image = URL(fileURLWithPath: CommandLine.arguments[flag + 1])
            try await checkScreenshotOCRImport(at: path, image: image)
            return
        }
        if CommandLine.arguments.contains("--book-selection") {
            try checkBookSelection(at: path)
            return
        }
        if CommandLine.arguments.contains("--currency-list-order") {
            try checkCurrencyListOrder(at: path)
            return
        }
        if CommandLine.arguments.contains("--custom-currency-rates") {
            try checkCustomCurrencyRates(at: path)
            return
        }
        if CommandLine.arguments.contains("--references") {
            try checkReferences(at: path)
            return
        }
        if CommandLine.arguments.contains("--ordinary-edit-conflicts") {
            try checkOrdinaryEditConflicts(at: path)
            return
        }
        if CommandLine.arguments.contains("--split-payment-detail") {
            try checkSplitPaymentDetail(at: path)
            return
        }
        if CommandLine.arguments.contains("--manual-image-import") {
            try checkManualImageImport(at: path)
            return
        }
        if CommandLine.arguments.contains("--import-writes") {
            try await checkImportWrites(at: path)
            return
        }
        if CommandLine.arguments.contains("--budget-writes") {
            try checkBudgetWrites(at: path)
            return
        }
        if CommandLine.arguments.contains("--asset-cutoff-adjustment") {
            try checkAssetCutoffAdjustment(at: path)
            return
        }
        if CommandLine.arguments.contains("--book-lifecycle") {
            try checkBookLifecycle(at: path, duplicateOnly: CommandLine.arguments.contains("--duplicate-only"))
            return
        }
        var seed = LedgerDocument.starter()
        seed.entries = []
        if CommandLine.arguments.contains("--settings-files") {
            seed.assetGroups = ["A", "B", "C"].enumerated().map { index, name in
                LedgerAssetGroup(name: "fictional group " + name, sortOrder: index)
            }
        }
        try LedgerPersistence(fileURL: path).save(seed)
        let accountID = seed.accounts[0].id
        let initialBalance = seed.accounts[0].openingBalanceMinor
        let categoryName = seed.categories.first { $0.kind == .expense && $0.isOrdinaryEntryCategory }!.name

        let preferenceSuite = "ApolloCost.Regression." + UUID().uuidString
        let preferences = UserDefaults(suiteName: preferenceSuite)!
        defer { preferences.removePersistentDomain(forName: preferenceSuite) }
        func makeStore() -> LedgerStore { LedgerStore(fileURL: path, preferences: preferences) }
        func draft(_ store: LedgerStore, amount: String, note: String) -> EntryDraft {
            let result = store.makeDraft(kind: .expense)
            result.accountID = accountID
            result.category = categoryName
            result.amountText = amount
            result.note = note
            return result
        }
        func require(_ condition: @autoclosure () throws -> Bool, _ reason: String) throws {
            guard try condition() else {
                throw NSError(domain: "LedgerWriteConflictChecks", code: 1, userInfo: [NSLocalizedDescriptionKey: reason])
            }
            print("PASS \(reason)")
        }

        if CommandLine.arguments.contains("--settings-files") {
            let writer = makeStore()
            let stale = makeStore()
            let originalLedger = try Data(contentsOf: path)
            let initialOrder = writer.assetGroupKeys
            let newOrder = Array(initialOrder.reversed())
            try require(newOrder != initialOrder && writer.reorderAssetGroups(newOrder) == nil,
                        "one session can reorder fictional asset groups")
            let conflict = stale.reorderAssetGroups(initialOrder)
            try require(conflict?.contains("资产分组顺序已在其他会话中改变") == true,
                        "a stale group order request cannot claim an outdated no-op")
            let backupURL = directory.appendingPathComponent("fictional-settings-backup.json")
            try require(stale.exportBackup(to: backupURL)?.contains("资产分组顺序已在其他会话中改变") == true &&
                        !FileManager.default.fileExists(atPath: backupURL.path),
                        "a stale asset-group snapshot does not produce a backup")
            let reloaded = makeStore()
            try require(reloaded.assetGroupKeys == newOrder && (try Data(contentsOf: path)) == originalLedger,
                        "reopening retains the winning order without changing ledger bytes")

            let preferencesURL = directory.appendingPathComponent("ledger.preferences.json")
            let firstPreferences = try LedgerFilePreferences(fileURL: preferencesURL)
            let historyKey = LedgerLocalPreferenceSnapshot.searchHistoryKey
            let activeBookKey = LedgerLocalPreferenceSnapshot.activeBookIDKey
            try require(firstPreferences.apply(updates: [activeBookKey: writer.activeBookID!.uuidString], removing: []),
                        "seed a local preference file for the fictional ledger")
            let stalePreferences = try LedgerFilePreferences(fileURL: preferencesURL)
            let staleBackupStore = LedgerStore(fileURL: path, preferences: stalePreferences)
            try require(firstPreferences.set(["fictional filter"], forKey: historyKey), "save preferences in the first session")
            let savedPreferences = try Data(contentsOf: preferencesURL)
            try require(staleBackupStore.exportBackup(to: backupURL)?.contains("本地偏好已在其他会话中改变") == true &&
                        !FileManager.default.fileExists(atPath: backupURL.path),
                        "a stale preferences snapshot does not produce a backup")
            try require(!stalePreferences.set(["fictional stale filter"], forKey: historyKey) &&
                        stalePreferences.lastErrorMessage?.contains("本地偏好已在其他会话中改变") == true,
                        "a stale preferences save is rejected")
            try require(try Data(contentsOf: preferencesURL) == savedPreferences,
                        "the accepted preferences file stays byte-for-byte unchanged")
            let currentPreferences = try LedgerFilePreferences(fileURL: preferencesURL)
            let currentBackupStore = LedgerStore(fileURL: path, preferences: currentPreferences)
            try require(currentBackupStore.exportBackup(to: backupURL) == nil, "a reopened session can export the complete settings")
            let supplement = try LedgerBackupInspector.read(backupURL).supplement
            try require(supplement?.assetGroupOrder?.byBook[writer.activeBookID!.uuidString] == newOrder &&
                        supplement?.preferences.searchHistory == ["fictional filter"],
                        "the backup retains the current asset order and current preferences")
            return
        }

        if CommandLine.arguments.contains("--companion-files") {
            let seedWriter = makeStore()
            try require(seedWriter.save(draft(seedWriter, amount: "1.25", note: "fictional template source")) == nil,
                        "seed the companion-file checks with one fictional bill")
            let firstFilter = makeStore()
            let staleFilter = makeStore()
            let bookID = firstFilter.activeBookID!
            let firstPreset = LedgerFilterPreset(bookID: bookID, name: "fictional first filter")
            let otherPreset = LedgerFilterPreset(bookID: bookID, name: "fictional other filter")
            try require(firstFilter.saveFilter(firstPreset) == nil, "a current session saves a filter")
            try require(staleFilter.saveFilter(otherPreset)?.contains("筛选方案已在其他会话中改变") == true,
                        "a stale filter save cannot replace the first filter")
            let backupURL = directory.appendingPathComponent("fictional-complete-backup.json")
            try require(staleFilter.exportBackup(to: backupURL)?.contains("筛选方案已在其他会话中改变") == true &&
                        !FileManager.default.fileExists(atPath: backupURL.path),
                        "stale filters do not produce a backup")
            let filters = makeStore()
            try require(filters.savedFilters.map(\.id) == [firstPreset.id] && filters.saveFilter(otherPreset) == nil,
                        "opening again preserves the first filter and allows a second filter")
            try require(staleFilter.savedFilters.isEmpty, "a rejected sidecar write does not publish its tentative filter")

            let firstTemplate = makeStore()
            let staleTemplate = makeStore()
            let sourceID = firstTemplate.entries[0].id
            try require(firstTemplate.saveRecordTemplate(entryID: sourceID, name: "fictional first template") == nil,
                        "a current session saves a template")
            let templateError = staleTemplate.saveRecordTemplate(entryID: sourceID, name: "fictional other template")
            try require(templateError?.contains("模板已在其他会话中改变") == true,
                        "a stale template save cannot replace the first template")
            try require(staleTemplate.exportBackup(to: backupURL)?.contains("模板已在其他会话中改变") == true &&
                        !FileManager.default.fileExists(atPath: backupURL.path),
                        "stale templates do not produce a backup")
            try require(firstTemplate.saveRecordTemplate(entryID: sourceID, name: "fictional second template") == nil,
                        "the current session can save consecutively across date serialization")
            let latest = makeStore()
            try require(latest.exportBackup(to: backupURL) == nil, "a current session exports both companion files")
            let backup = try LedgerBackupInspector.read(backupURL)
            try require(Set(backup.filters.map(\.id)) == [firstPreset.id, otherPreset.id] &&
                        Set(backup.templates?.map(\.name) ?? []) == ["fictional first template", "fictional second template"] &&
                        backup.ledger.entries.map(\.id) == [sourceID],
                        "the backup retains both filters, both templates and the original bill")
            return
        }

        let first = makeStore()
        let stale = makeStore()
        try require(first.save(draft(first, amount: "1.25", note: "fictional winner")) == nil, "first session can record a bill")
        let firstBytes = try Data(contentsOf: path)
        let staleError = stale.save(draft(stale, amount: "2.50", note: "fictional stale draft"))
        try require(staleError?.contains("账本文件已在其他会话中改变") == true, "stale session receives a retryable conflict explanation")
        try require(try Data(contentsOf: path) == firstBytes, "stale save leaves the first bill on disk")
        try require(stale.entries.isEmpty && stale.balanceMinor(for: accountID) == initialBalance,
                    "failed stale save rolls back its tentative in-memory changes")

        let backupURL = directory.appendingPathComponent("fictional-backup.json")
        let excelURL = directory.appendingPathComponent("fictional-export.xlsx")
        try require(stale.exportBackup(to: backupURL)?.contains("账本文件已在其他会话中改变") == true,
                    "an older session cannot export a backup missing another session's bill")
        try require(stale.exportExcel(to: excelURL)?.contains("账本文件已在其他会话中改变") == true,
                    "an older session cannot export a workbook missing another session's bill")
        try require(!FileManager.default.fileExists(atPath: backupURL.path) &&
                    !FileManager.default.fileExists(atPath: excelURL.path),
                    "stale export produces neither destination file")

        let reopened = makeStore()
        let fd = open(directory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        defer { close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        let secondDraft = draft(reopened, amount: "2.50", note: "fictional retried draft")
        let lockError = reopened.save(secondDraft)
        flock(fd, LOCK_UN)
        try require(lockError?.contains("另一个会话正在保存账本") == true, "save lock contention reports an in-progress save")
        try require(try Data(contentsOf: path) == firstBytes, "save lock contention does not overwrite the ledger")
        try require(reopened.save(secondDraft) == nil, "a fresh session can retry after the writer releases the lock")

        let reader = LedgerPersistence(fileURL: path)
        _ = try reader.loadOrSeed()
        let currentBytes = try Data(contentsOf: path)
        let contention = try reader.withCurrentSnapshot {
            reopened.save(draft(reopened, amount: "1", note: "fictional export in progress"))
        }
        try require(contention?.contains("导出快照") == true && (try Data(contentsOf: path)) == currentBytes,
                    "a writer cannot change the ledger while a current export holds its read lock")

        let final = makeStore()
        try require(Set(final.entries.map(\.note)) == ["fictional winner", "fictional retried draft"] &&
                    final.balanceMinor(for: accountID) == initialBalance - 375,
                    "reopening retains both successful bills and the correct balance")
        try require(final.exportBackup(to: backupURL) == nil, "a reopened session can export a fresh backup")
        let backupEntries = try LedgerBackupInspector.read(backupURL).ledger.entries
        try require(Set(backupEntries.map(\.id)) == Set(final.entries.map(\.id)),
                    "the exported backup contains both successful bills")
        try require(final.exportExcel(to: excelURL) == nil, "a reopened session can export a fresh workbook")
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unzip.arguments = ["-p", excelURL.path, "xl/worksheets/sheet1.xml"]
        let output = Pipe()
        unzip.standardOutput = output
        try unzip.run()
        let worksheet = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        unzip.waitUntilExit()
        try require(unzip.terminationStatus == 0 && final.entries.allSatisfy { worksheet.contains($0.id.uuidString) },
                    "the exported workbook contains both successful bills")

        let legacyPath = directory.appendingPathComponent("legacy.json")
        var legacy = seed
        legacy.schemaVersion = 1
        try LedgerPersistence(fileURL: legacyPath).save(legacy)
        let original = try Data(contentsOf: legacyPath)
        let upgraded = try LedgerPersistence(fileURL: legacyPath).loadOrSeed()
        let backup = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .first { $0.lastPathComponent.hasPrefix("legacy.pre-v1-") }
        try require(upgraded.schemaVersion == LedgerDocument.baseSchemaVersion && (try backup.map { try Data(contentsOf: $0) }) == original,
                    "a legacy ledger upgrades and its backup preserves the exact source bytes")
    }

    @MainActor private static func checkBookLifecycle(at path: URL, duplicateOnly: Bool) throws {
        var document = LedgerDocument.starter()
        let sourceID = document.books[0].id
        let other = LedgerBook(name: "虚构账本操作乙", sortOrder: 1)
        let account = document.accounts[0]
        let parent = document.categories.first { $0.bookID == sourceID && $0.name == "餐饮" }!
        let child = document.categories.first { $0.parentID == parent.id }!
        document.books[0].name = "虚构账本操作甲"
        document.books[0].monthlyBudgetMinor = 2_000
        document.books[0].categoryBudgets = [.init(categoryID: child.id, amountMinor: 500)]
        document.books[0].periodBudgets = [.init(cycle: .year, periodKey: "2026-01-01", totalMinor: 8_000,
            categories: [.init(categoryID: parent.id, amountMinor: 2_000)], excludedCategoryIDs: [child.id])]
        document.books.append(other)
        document.categories += LedgerDocument.defaultCategories(bookID: other.id)
        let date = Date(timeIntervalSince1970: 1_795_000_000)
        let expense = LedgerEntry(date: date, kind: .expense, amountMinor: 725,
            accountID: account.id, category: child.name, note: "虚构账本操作原支出", bookID: sourceID,
            categoryID: child.id, isReimbursable: true, reimbursementStatus: .pending)
        let refund = LedgerEntry(date: date, kind: .refund, amountMinor: 725,
            accountID: account.id, sourceExpenseID: expense.id, category: "退款", note: "虚构全额退款", bookID: sourceID)
        document.entries = [expense, refund]
        if duplicateOnly {
            var duplicate = parent
            duplicate.name = "虚构旧文件中的重复分类编号"
            document.categories.append(duplicate)
        }
        try LedgerPersistence(fileURL: path).save(document)
        let baseline = try LedgerPersistence(fileURL: path).loadOrSeed()
        let initialBytes = try Data(contentsOf: path)
        let preferenceURL = path.deletingPathExtension().appendingPathExtension("preferences.json")
        func open() throws -> LedgerStore {
            let preferences = try LedgerFilePreferences(fileURL: preferenceURL)
            return LedgerStore(fileURL: path, preferences: preferences)
        }
        let writer = try open()
        let preferenceBytes = try Data(contentsOf: preferenceURL)
        var checks = 0
        func check(_ condition: @autoclosure () throws -> Bool, _ description: String) throws {
            guard try condition() else { throw NSError(domain: "BookLifecycle", code: 1, userInfo: [NSLocalizedDescriptionKey: description]) }
            checks += 1
            print("PASS \(description)")
        }
        if duplicateOnly {
            try check(writer.activeBookID == sourceID && writer.categories.filter { $0.id == parent.id }.count == 2,
                      "the historical file loads with two rows sharing the same category ID")
            try check(writer.copyBook(sourceID)?.contains("重复") == true, "copy refuses an ambiguous category mapping")
            try check(writer.books.count == 2 && writer.activeBookID == sourceID, "refused copy publishes no new book")
            try check(try Data(contentsOf: path) == initialBytes && Data(contentsOf: preferenceURL) == preferenceBytes,
                      "refused copy preserves ledger and preferences byte-for-byte")
            print("PASS: \(checks) legacy category identity checks")
            return
        }

        let stale = try open()
        func verifyExistingRecords(in saved: LedgerDocument) throws {
            try check(saved.entries == baseline.entries && saved.accounts == baseline.accounts && saved.tags == baseline.tags,
                      "existing bills, balances and tags are unchanged")
            try check(saved.categories.filter { $0.bookID == sourceID || $0.bookID == other.id } == baseline.categories,
                      "original categories and their storage order are unchanged")
            try check(saved.books.first { $0.id == other.id } == baseline.books.first { $0.id == other.id },
                      "the unrelated book is unchanged")
        }
        try check(writer.entries.first { $0.id == expense.id }?.reimbursementStatus == .refunded &&
                  baseline.entries.first { $0.id == expense.id }?.reimbursementStatus == .pending,
                  "display still projects the legacy receipt from its linked refund")
        try check(writer.updateBook(sourceID, name: "虚构账本操作甲改名", symbolName: "book", colorHex: "#224466") == nil,
                  "edit local book metadata")
        let renamed = try LedgerPersistence(fileURL: path).loadOrSeed()
        try check(renamed.entries.first { $0.id == expense.id }?.reimbursementStatus == .pending,
                  "metadata save does not write the projected reimbursement status")
        try verifyExistingRecords(in: renamed)
        let afterRename = try Data(contentsOf: path)
        try check(stale.copyBook(sourceID)?.contains("其他会话") == true &&
                  Data(contentsOf: path) == afterRename, "a stale session cannot copy over a newer ledger")
        try check(writer.copyBook(sourceID) == nil && writer.activeBookID == sourceID,
                  "copy leaves the current book selected")
        let copied = try LedgerPersistence(fileURL: path).loadOrSeed()
        let copy = copied.books.first { $0.id != sourceID && $0.id != other.id }!
        let copiedParent = copied.categories.first { $0.bookID == copy.id && $0.name == parent.name }!
        let copiedChild = copied.categories.first { $0.bookID == copy.id && $0.name == child.name }!
        try check(copiedParent.id != parent.id && copiedChild.parentID == copiedParent.id && copiedChild.id != child.id,
                  "copy creates unique IDs and remaps the two-level hierarchy")
        try check(copy.monthlyBudgetMinor == 2_000 && copy.categoryBudgets?.first?.categoryID == copiedChild.id &&
                  copy.periodBudgets?.first?.categories.first?.categoryID == copiedParent.id &&
                  copy.periodBudgets?.first?.excludedCategoryIDs == [copiedChild.id],
                  "copy remaps monthly, annual and excluded-category references")
        try verifyExistingRecords(in: copied)
        try check(try Data(contentsOf: preferenceURL) == preferenceBytes, "copy leaves the selection preference unchanged")
        try check(writer.addBook(name: "虚构新建空账本") == nil && writer.activeBook?.name == "虚构新建空账本",
                  "add and select an empty book")
        let addedID = writer.activeBookID!
        writer.setBookArchived(addedID, archived: true)
        try check(writer.activeBookID == sourceID && writer.books.first { $0.id == addedID }?.isArchived == true,
                  "archiving the new current book returns to the original")
        writer.setBookArchived(addedID, archived: false)
        try check(writer.books.first { $0.id == addedID }?.isArchived == false, "restore the archived book")
        let beforeDelete = try Data(contentsOf: path)
        try check(writer.deleteBook(copy.id) == nil, "delete only the disposable copied book")
        let final = try LedgerPersistence(fileURL: path).loadOrSeed()
        try check(final.books.allSatisfy { $0.id != copy.id } && final.categories.allSatisfy { $0.bookID != copy.id } &&
                  final.books.first { $0.id == sourceID } == renamed.books.first { $0.id == sourceID },
                  "deletion retains the original book, budgets and names")
        try verifyExistingRecords(in: final)
        let directory = path.deletingLastPathComponent()
        let backup = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .first { $0.lastPathComponent.contains("before-book-delete") }
        try check(try backup.map { try Data(contentsOf: $0) } == beforeDelete, "the deletion backup preserves the prior document")
        let reopened = try open()
        try check(reopened.activeBookID == sourceID && reopened.books.count == 3 &&
                  reopened.entries.first { $0.id == expense.id }?.reimbursementStatus == .refunded,
                  "selection, copy deletion and historical display survive reopening")
        print("PASS: \(checks) book lifecycle checks")
    }

    @MainActor private static func checkAssetCutoffAdjustment(at path: URL) throws {
        let now = Date()
        let cutoff = now.addingTimeInterval(3_600)
        let past = now.addingTimeInterval(-600)
        var initial = LedgerDocument.starter()
        let book = initial.books[0]
        let otherBook = LedgerBook(name: "虚构资产乙", sortOrder: 1)
        initial.accounts[0].openingBalanceMinor = 99_800
        initial.accounts[0].openingBalanceDate = past.addingTimeInterval(-600)
        let cash = initial.accounts[0]
        let peer = LedgerAccount(name: "虚构乙滚动余额", openingBalanceMinor: 2_500, bookID: otherBook.id)
        initial.books.append(otherBook)
        initial.accounts.insert(peer, at: 1)
        let shopping = initial.categories.first { $0.bookID == book.id && $0.name == "购物" && $0.kind == .expense }!
        let spend = LedgerEntry(date: past, kind: .expense, amountMinor: 200, accountID: cash.id,
            category: shopping.name, note: "虚构已全退支出", bookID: book.id, categoryID: shopping.id,
            isReimbursable: true, reimbursementStatus: .pending)
        let refund = LedgerEntry(date: past.addingTimeInterval(1), kind: .refund, amountMinor: 200,
            accountID: cash.id, sourceExpenseID: spend.id, category: "退款", note: "虚构全额退款", bookID: book.id)
        let future = LedgerEntry(date: cutoff.addingTimeInterval(60), kind: .expense, amountMinor: 540,
            accountID: cash.id, category: shopping.name, note: "虚构未来支出", bookID: book.id, categoryID: shopping.id)
        let peerIncome = LedgerEntry(date: past, kind: .income, amountMinor: 35,
            accountID: peer.id, category: "收入", note: "虚构乙账历史", bookID: otherBook.id)
        initial.entries = [future, peerIncome, spend, refund]
        try LedgerPersistence(fileURL: path).save(initial)
        let baseline = try LedgerPersistence(fileURL: path).loadOrSeed()
        let originalBytes = try Data(contentsOf: path)
        func open(_ path: URL) throws -> LedgerStore {
            let url = path.deletingPathExtension().appendingPathExtension("preferences.json")
            return LedgerStore(fileURL: path, preferences: try LedgerFilePreferences(fileURL: url))
        }
        let writer = try open(path)
        let stale = try open(path)
        var checks = 0
        func check(_ condition: @autoclosure () throws -> Bool, _ description: String) throws {
            guard try condition() else {
                fputs("FAIL: " + description + "\n", stderr)
                throw CocoaError(.validationMultipleErrors)
            }
            checks += 1
        }
        try check(writer.balanceMinor(for: cash.id, asOf: cutoff) == 99_800 &&
                  writer.balanceMinor(for: cash.id) == 99_260, "only current posted balance is included before the cutoff")
        try check(writer.recordBalanceAdjustment(accountID: cash.id, targetBalanceText: "998",
            note: "", countsAsIncomeExpense: true, balanceCutoff: cutoff) == nil &&
            (try Data(contentsOf: path)) == originalBytes, "unchanged cutoff-adjustment writes no income")
        try check(writer.recordBalanceAdjustment(accountID: cash.id, targetBalanceText: "1000",
            note: "", countsAsIncomeExpense: true, balanceCutoff: past)?.contains("统计日期已变化") == true &&
            (try Data(contentsOf: path)) == originalBytes, "an expired cutoff rejects without writing")
        try check(writer.recordBalanceAdjustment(accountID: cash.id, targetBalanceText: "1000",
            note: "虚构截止调整", countsAsIncomeExpense: true, balanceCutoff: cutoff) == nil,
            "count a valid cutoff adjustment as income")
        let saved = try LedgerPersistence(fileURL: path).loadOrSeed()
        let entry = saved.entries.last!
        try check(entry.kind == .income && entry.amountMinor == 200 && entry.accountID == cash.id,
                  "only the true positive delta of 2.00 is posted")
        var expected = baseline
        expected.entries.append(entry)
        expected.categories.append(saved.categories.last!)
        try check(saved == expected, "exact posting preserves interleaved history and stored refund state")
        try check(writer.balanceMinor(for: cash.id, asOf: cutoff) == 100_000 &&
                  writer.balanceMinor(for: cash.id) == 99_460, "today reaches 1,000.00 and the planned 5.40 still deducts later")
        let savedBytes = try Data(contentsOf: path)
        try check(stale.recordBalanceAdjustment(accountID: cash.id, targetBalanceText: "998",
            note: "", countsAsIncomeExpense: true, balanceCutoff: cutoff)?.contains("其他会话") == true &&
            (try Data(contentsOf: path)) == savedBytes, "same balance from a stale window is rejected without changing the winner")
        let reopened = try open(path)
        try check(reopened.balanceMinor(for: cash.id, asOf: cutoff) == 100_000 &&
                  reopened.balanceMinor(for: cash.id) == 99_460, "reopen preserves both balance projections")

        let blockedURL = path.deletingLastPathComponent().appendingPathComponent("future-reset.json")
        var futureReset = baseline
        futureReset.entries.append(LedgerEntry(date: now.addingTimeInterval(1800), kind: .balanceAdjustment,
            amountMinor: 80_000, accountID: cash.id, category: "余额调整", note: "虚构晚于当前时刻的余额重置", bookID: book.id))
        try LedgerPersistence(fileURL: blockedURL).save(futureReset)
        let blocked = try open(blockedURL)
        let blockedBytes = try Data(contentsOf: blockedURL)
        for counts in [false, true] {
            try check(blocked.recordBalanceAdjustment(accountID: cash.id, targetBalanceText: "1000",
                note: "", countsAsIncomeExpense: counts, balanceCutoff: cutoff)?.contains("后续账单") == true &&
                (try Data(contentsOf: blockedURL)) == blockedBytes,
                "a later balance reset prevents claiming a target that would be overwritten")
        }
        print("PASS: \(checks) asset cutoff balance adjustment checks")
    }

    @MainActor private static func checkBudgetWrites(at path: URL) throws {
        var seed = LedgerDocument.starter()
        let firstBook = seed.books[0]
        let secondBook = LedgerBook(name: "虚构预算乙", sortOrder: 1)
        let account = seed.accounts[0]
        let category = seed.categories.first {
            $0.bookID == firstBook.id && $0.kind == .expense && $0.parentID == nil && $0.isOrdinaryEntryCategory
        }!
        let date = Date(timeIntervalSince1970: 1_795_000_000)
        let expense = LedgerEntry(date: date, kind: .expense, amountMinor: 700,
            accountID: account.id, category: category.name, note: "虚构预算原账单", bookID: firstBook.id,
            categoryID: category.id, isReimbursable: true, reimbursementStatus: .pending)
        let refund = LedgerEntry(date: date, kind: .refund, amountMinor: 700,
            accountID: account.id, sourceExpenseID: expense.id, category: "退款", note: "虚构全额退款", bookID: firstBook.id)
        seed.books.append(secondBook)
        seed.entries = [expense, refund]
        try LedgerPersistence(fileURL: path).save(seed)
        let baseline = try LedgerPersistence(fileURL: path).loadOrSeed()
        let preferenceURL = path.deletingPathExtension().appendingPathExtension("preferences.json")
        func open() throws -> LedgerStore {
            let preferences = try LedgerFilePreferences(fileURL: preferenceURL)
            return LedgerStore(fileURL: path, preferences: preferences)
        }
        let writer = try open()
        let stale = try open()
        let preferenceBytes = try Data(contentsOf: preferenceURL)
        let ledgerBytes = try Data(contentsOf: path)
        var checks = 0
        func check(_ condition: @autoclosure () throws -> Bool, _ description: String) throws {
            guard try condition() else {
                fputs("FAIL: \(description)\n", stderr)
                throw CocoaError(.validationMultipleErrors)
            }
            checks += 1
        }
        func verifyOnlyBudgetChanged() throws {
            var latest = try LedgerPersistence(fileURL: path).loadOrSeed()
            try check(latest.books.first { $0.id == secondBook.id } == baseline.books.first { $0.id == secondBook.id },
                      "budget writes preserve the unrelated book")
            latest.books = baseline.books
            try check(latest == baseline, "budget writes preserve persisted accounting objects and storage order")
            try check(try Data(contentsOf: preferenceURL) == preferenceBytes, "budget writes preserve local preferences")
        }

        try check(writer.entries.first { $0.id == expense.id }?.reimbursementStatus == .refunded &&
                  baseline.entries.first { $0.id == expense.id }?.reimbursementStatus == .pending,
                  "historical refund status is recalculated for display only")
        try check(writer.setBudget(amountText: "80.23", cycle: .year, for: date) == nil, "save a nonzero annual budget")
        try verifyOnlyBudgetChanged()
        let firstCommit = try Data(contentsOf: path)
        try check(firstCommit != ledgerBytes, "the annual budget was persisted")
        try check(stale.setBudget(amountText: "99", cycle: .year, for: date)?.contains("其他会话") == true,
                  "an earlier session cannot overwrite the accepted budget")
        try check(try Data(contentsOf: path) == firstCommit, "a refused stale write leaves the document byte-identical")
        try check(writer.setBudgetCarrySettings(cycle: .year, enabled: true, startDate: date) == nil,
                  "save annual carry independently")
        try verifyOnlyBudgetChanged()
        try check(writer.setMonthlyBudget(amountText: "95.01") == nil, "the legacy monthly total remains writable")
        try verifyOnlyBudgetChanged()
        try check(writer.setCategoryBudget(categoryID: category.id, amountText: "35.10") == nil,
                  "the legacy monthly category remains writable")
        try verifyOnlyBudgetChanged()
        let reopened = try open()
        try check(reopened.budgetAmount(cycle: .year, for: date) == 8023 &&
                  reopened.budgetCarrySettings(cycle: .year).enabled &&
                  reopened.budgetAmount(cycle: .month, for: date) == 9501 &&
                  reopened.categoryBudgetAmount(category.id, cycle: .month, for: date) == 3510,
                  "annual and legacy monthly values survive reopening")
        try check(reopened.entries.first { $0.id == expense.id }?.reimbursementStatus == .refunded,
                  "the historical refund still projects correctly after reopening")
        print("PASS \(checks) budget write isolation checks")
    }

    @MainActor private static func checkOrdinaryEditConflicts(at path: URL) throws {
        var document = LedgerDocument.starter()
        let primary = document.books[0]
        let other = LedgerBook(name: "虚构编辑乙", sortOrder: 1)
        document.books.append(other)
        document.categories += LedgerDocument.defaultCategories(bookID: other.id)
        let accounts = document.accounts
        try LedgerPersistence(fileURL: path).save(document)
        let prefs = path.deletingPathExtension().appendingPathExtension("preferences.json")
        func open() throws -> LedgerStore {
            LedgerStore(fileURL: path, preferences: try LedgerFilePreferences(fileURL: prefs))
        }
        let store = try open()
        var checks = 0
        func check(_ condition: @autoclosure () throws -> Bool, _ reason: String) throws {
            guard try condition() else {
                fputs("FAIL: \(reason)\n", stderr)
                exit(1)
            }
            checks += 1
        }
        func makeBill(_ kind: EntryKind, note: String) throws -> LedgerEntry {
            let draft = store.makeDraft(kind: kind)
            draft.amountText = "3"
            draft.note = note
            draft.accountID = accounts[0].id
            draft.fromAccountID = accounts[0].id
            draft.toAccountID = accounts[1].id
            try check(store.save(draft) == nil, "initial fictional \(kind.rawValue) saves")
            return try requiredEntry(store.entries.first { $0.note == note })
        }

        for kind: EntryKind in [.expense, .income, .transfer] {
            let initial = try makeBill(kind, note: "原 \(kind.rawValue)")
            let older = store.makeDraft(kind: kind, editing: initial.id)
            let winning = store.makeDraft(kind: kind, editing: initial.id)
            winning.amountText = "4"
            winning.note = "已保存 \(kind.rawValue)"
            try check(store.save(winning) == nil, "winning \(kind.rawValue) edit saves")
            let committed = try Data(contentsOf: path)
            older.amountText = "2"
            older.note = "过期 \(kind.rawValue)"
            let staleError = store.save(older)
            try check(staleError?.contains("原账单已修改或删除") == true, "same-store stale \(kind.rawValue) is rejected")
            try check(store.saveAndPrepareNext(older)?.contains("原账单已修改或删除") == true &&
                older.editingEntryID == initial.id && older.amountText == "2" && older.note == "过期 \(kind.rawValue)",
                "stale save-and-continue keeps the draft and editing identity")
            try check(try Data(contentsOf: path) == committed &&
                store.entries.first { $0.id == initial.id }?.amountMinor == 400,
                "rejection preserves the winning \(kind.rawValue) bytes")
            winning.note = "再次保存 \(kind.rawValue)"
            try check(store.save(winning) == nil && store.entries.first { $0.id == initial.id }?.note == winning.note,
                "a draft may be saved again after its own successful write")
        }
        let expense = try requiredEntry(store.entries.first { $0.kind == .expense })
        let independent = try open()
        let earlier = independent.makeDraft(kind: .expense, editing: expense.id)
        let updated = store.makeDraft(kind: .expense, editing: expense.id)
        updated.note = "独立会话先保存"
        try check(store.save(updated) == nil, "another file session commits")
        let currentBytes = try Data(contentsOf: path)
        earlier.note = "独立会话旧草稿"
        try check(independent.save(earlier) != nil && Data(contentsOf: path) == currentBytes,
            "the disk revision check also rejects a stale independent session")

        let missing = store.makeDraft(kind: .expense, editing: UUID())
        missing.amountText = "99"
        try check(store.save(missing)?.contains("找不到要编辑的原账单") == true &&
            Data(contentsOf: path) == currentBytes, "a missing editing ID cannot turn into a new entry")

        let current = try requiredEntry(store.entries.first { $0.id == expense.id })
        guard let destinationCategory = document.categories.first(where: {
            $0.bookID == other.id && $0.kind == .expense && $0.isOrdinaryEntryCategory && $0.parentID == nil
        }) else { throw CocoaError(.validationMissingMandatoryProperty) }
        let move = store.makeDraft(kind: .expense, editing: current.id)
        move.targetBookID = other.id
        move.selectCategory(destinationCategory)
        let change = store.makeDraft(kind: .expense, editing: current.id)
        change.note = "甲账刚改过"
        try check(store.save(change) == nil, "the original changes while a cross-book draft is open")
        let beforeMove = try Data(contentsOf: path)
        try check(store.save(move)?.contains("原账单已修改或删除") == true &&
            store.activeBookID == primary.id && Data(contentsOf: path) == beforeMove,
            "a stale cross-book move leaves both books and their account scopes untouched")
        let freshMove = store.makeDraft(kind: .expense, editing: current.id)
        freshMove.targetBookID = other.id
        freshMove.selectCategory(destinationCategory)
        try check(store.save(freshMove) == nil && store.activeBookID == other.id &&
            store.entries.first { $0.id == expense.id }?.note == "甲账刚改过",
            "a fresh cross-book move transfers the existing identity exactly once")
        let keptBytes = try Data(contentsOf: path)
        try check(store.save(change)?.contains("账单所在账本已变化") == true &&
            Data(contentsOf: path) == keptBytes, "a draft from the former book cannot edit the moved entry")

        let doomed = store.makeDraft(kind: .expense, editing: current.id)
        store.pendingDeleteID = current.id
        store.deletePendingEntry()
        let afterDelete = try Data(contentsOf: path)
        try check(store.entries.isEmpty && store.save(doomed)?.contains("原账单已修改或删除") == true &&
            Data(contentsOf: path) == afterDelete, "an open draft cannot restore a deleted entry")
        let restarted = try open()
        try check(restarted.activeBookID == other.id && restarted.entries.isEmpty,
            "opening the preserved destination after deletion has no duplicate")
        print("PASS \(checks) ordinary edit conflict checks")
    }

    @MainActor private static func checkSplitPaymentDetail(at path: URL) throws {
        var seed = LedgerDocument.starter()
        let book = seed.books[0]
        let other = LedgerBook(name: "虚构分摊乙", sortOrder: 1)
        let secondCash = LedgerAccount(name: "乙账现金", openingBalanceMinor: 500, bookID: other.id)
        let accounts = seed.accounts
        let category = seed.categories.first { $0.bookID == book.id && $0.kind == .expense && $0.name == "餐饮" }!
        let unrelated = LedgerEntry(date: Date(timeIntervalSince1970: 1_795_000_000), kind: .expense, amountMinor: 25,
            accountID: secondCash.id, category: "餐饮", note: "乙账原有虚构流水", bookID: other.id)
        seed.books.append(other)
        seed.accounts.append(secondCash)
        seed.entries = [unrelated]
        try LedgerPersistence(fileURL: path).save(seed)
        let preferenceURL = path.deletingPathExtension().appendingPathExtension("preferences.json")
        func open() throws -> LedgerStore {
            LedgerStore(fileURL: path, preferences: try LedgerFilePreferences(fileURL: preferenceURL))
        }
        var checks = 0
        func check(_ condition: @autoclosure () throws -> Bool, _ reason: String) throws {
            guard try condition() else {
                fputs("FAIL: \(reason)\n", stderr)
                throw CocoaError(.validationMultipleErrors)
            }
            checks += 1
        }

        let store = try open()
        let initialLines = [
            EntrySplitDraft(accountID: accounts[0].id, amountText: "2", discountText: "1"),
            EntrySplitDraft(accountID: accounts[1].id, amountText: "1")
        ]
        let record = store.makeDraft(kind: .expense)
        record.selectCategory(category)
        try check(record.applySplitPayment(initialLines, total: 300) == nil && store.save(record) == nil,
            "create the initial fictional split purchase")
        let original = try requiredEntry(store.entries.first)
        let firstDisk = try Data(contentsOf: path)
        let firstPrefs = try Data(contentsOf: preferenceURL)
        let originalLines = store.makeDraft(kind: .expense, editing: original.id).splitLines
        let otherSession = try open()
        let otherExpected = try requiredEntry(otherSession.entries.first)
        try check(store.updateSplitPayment(originalLines, total: 300, confirming: original) == nil &&
            Data(contentsOf: path) == firstDisk, "an unchanged current confirmation does not rewrite the ledger")

        var accepted = originalLines
        accepted[0].discountText = "0.75"
        try check(store.updateSplitPayment(accepted, total: 300, confirming: original) == nil,
            "the first confirmed allocation edit succeeds")
        let selected = try requiredEntry(store.entries.first)
        let winner = try Data(contentsOf: path)
        try check(selected.id == original.id && store.splitMembers(of: selected).map(\.id) == originalLines.map(\.id) &&
            selected.discountMinor == 75 && selected.expensePaidMinor == 125,
            "updated discount retains original split allocation IDs and gross amounts")

        var stale = originalLines
        stale[0].discountText = "0.5"
        try check(store.updateSplitPayment(stale, total: 300, confirming: original)?.contains("原组合付款已变化") == true,
            "an older window cannot overwrite a newer allocation on the same store")
        try check(store.switchSplitPaymentToSingleAccount(accounts[0].id, confirming: original)?.contains("原组合付款已变化") == true,
            "an older window cannot collapse a newer split to one account")
        try check(store.updateSplitPayment(originalLines, total: 300, confirming: original)?.contains("原组合付款已变化") == true,
            "an unchanged but stale sheet reports the conflict")
        try check(otherSession.updateSplitPayment(stale, total: 300, confirming: otherExpected) != nil,
            "a stale independent session cannot overwrite the accepted edit")
        try check(otherSession.updateSplitPayment(originalLines, total: 300, confirming: otherExpected) != nil,
            "even a no-op in a stale independent session reports the change")

        var wrongBook = selected
        wrongBook.bookID = other.id
        try check(store.updateSplitPayment(stale, total: 300, confirming: wrongBook)?.contains("账单所在账本") == true,
            "an expectation from a different book cannot edit this bill")
        try check(try Data(contentsOf: path) == winner && Data(contentsOf: preferenceURL) == firstPrefs,
            "all stale and cross-book confirmations have zero writes")
        let latest = try open()
        let latestExpected = try requiredEntry(latest.entries.first)
        try check(latestExpected.discountMinor == 75 &&
            latest.displayBalanceMinor(for: accounts[0].id) == accounts[0].openingBalanceMinor - 125 &&
            latest.displayBalanceMinor(for: accounts[1].id) == accounts[1].openingBalanceMinor - 100,
            "the winning discount and both account balances survive reopening")
        try check(latest.updateSplitPayment(stale, total: 300, confirming: latestExpected) == nil,
            "the same edit succeeds after opening the current entry")
        let after = try LedgerPersistence(fileURL: path).loadOrSeed()
        try check(after.entries.first { $0.id == unrelated.id }?.note == unrelated.note &&
            after.entries.first { $0.id == selected.id }?.discountMinor == 50,
            "the fresh retry retains the unrelated book and updates only the selected discount")

        // Execute the old closure's actual sequence on a separate fictional copy.
        let oldPath = path.deletingLastPathComponent().appendingPathComponent("previous-closure.json")
        try winner.write(to: oldPath)
        let oldStore = LedgerStore(fileURL: oldPath, preferences: try LedgerFilePreferences(
            fileURL: oldPath.deletingPathExtension().appendingPathExtension("preferences.json")))
        let draftFromLiveRecord = oldStore.makeDraft(kind: .expense, editing: original.id)
        try check(oldStore.entries.first?.discountMinor == 75 &&
            draftFromLiveRecord.applySplitPayment(stale, total: 300) == nil &&
            oldStore.save(draftFromLiveRecord) == nil &&
            oldStore.entries.first?.discountMinor == 50,
            "the previous unguarded sequence reproduces overwriting 0.75 with a 0.50 stale draft in the same store")
        print("PASS \(checks) split detail concurrency checks")
    }

    private static func requiredEntry(_ entry: LedgerEntry?) throws -> LedgerEntry {
        guard let entry else { throw CocoaError(.fileReadNoSuchFile) }
        return entry
    }

    @MainActor private static func checkManualImageImport(at path: URL) throws {
        var document = LedgerDocument.starter()
        let book = document.books[0]
        let otherBook = LedgerBook(name: "虚构补录乙", sortOrder: 1)
        let account = document.accounts[0]
        var usd = LedgerAccount(name: "虚构补录美元", openingBalanceMinor: 1_000, bookID: book.id,
            currencyCode: "USD", sortOrder: 2)
        usd.assetValuationRate = "7.20"
        document.books.append(otherBook)
        document.accounts.append(usd)
        let category = document.categories.first {
            $0.bookID == book.id && $0.kind == .expense && $0.parentID == nil && $0.isOrdinaryEntryCategory
        }!
        try LedgerPersistence(fileURL: path).save(document)
        let prefsURL = path.deletingPathExtension().appendingPathExtension("preferences.json")
        func open() throws -> LedgerStore {
            LedgerStore(fileURL: path, preferences: try LedgerFilePreferences(fileURL: prefsURL))
        }
        let store = try open()
        let original = try Data(contentsOf: path)
        let originalPrefs = try Data(contentsOf: prefsURL)
        let source = String(repeating: "a", count: 64)
        let first = LedgerScreenshotRowIdentity.manual(imageHash: source)
        let next = LedgerScreenshotRowIdentity.manual(imageHash: String(repeating: "b", count: 64))
        let automatic = LedgerScreenshotRowIdentity(imageHash: source, recognitionHash: String(repeating: "c", count: 64),
            index: 0, count: 1)
        let correctDate = "2026年11月15日 13:00:00"

        var checks = 0
        func check(_ condition: @autoclosure () throws -> Bool, _ description: String) throws {
            guard try condition() else {
                fputs("FAIL: \(description)\n", stderr)
                throw CocoaError(.validationMultipleErrors)
            }
            checks += 1
        }
        func rejects(_ message: String, _ operation: () throws -> Void) throws {
            do {
                try operation()
                try check(false, message)
            } catch is LedgerScreenshotRowError {
                try check(true, message)
            }
        }
        func prepare(_ identity: LedgerScreenshotRowIdentity = first, using selectedStore: LedgerStore = store,
                     kind: EntryKind = .expense, chosenBook: UUID = book.id, chosenAccount: UUID = account.id,
                     currency: String = "CNY", date: String = correctDate, rate: String = "") throws -> LedgerScreenshotRowPreview {
            try selectedStore.prepareScreenshotRow(identity, bookID: chosenBook, accountID: chosenAccount,
                categoryID: category.id, kind: kind, currency: currency, amountText: "12.02", dateText: date, rateText: rate)
        }

        try check(first.index == 0 && first.count == 1 && LedgerScreenshotImportReceipt.validHash(first.recognitionHash),
                  "one manually confirmed row has a valid receipt identity")
        try check(first.recognitionHash == next.recognitionHash && first.imageHash != next.imageHash,
                  "manual confirmation identity is independent of OCR fields, scoped to the exact image")
        try rejects("an omitted year cannot be inferred") { _ = try prepare(date: "11月15日 13:00:00") }
        try rejects("an impossible day cannot be saved") { _ = try prepare(date: "2026年02月30日 13:00:00") }
        try rejects("manual fallback cannot import a transfer") { _ = try prepare(kind: .transfer) }
        try rejects("a different book cannot use the current book's destination") { _ = try prepare(chosenBook: otherBook.id) }
        try rejects("USD cannot use a CNY account") { _ = try prepare(currency: "USD", rate: "7.20") }
        try rejects("unknown rates cannot turn USD into CNY") { _ = try prepare(chosenAccount: usd.id, currency: "USD") }
        let foreign = try prepare(next, chosenAccount: usd.id, currency: "USD", rate: "7.20")
        try check(foreign.entry.originalAmountMinor == 1202 && foreign.entry.amountMinor == 8654,
                  "manual foreign preview separates original and converted values")
        let preview = try prepare()
        try check(try Data(contentsOf: path) == original, "rejected and unconfirmed manual drafts leave the ledger byte-identical")
        try store.commitScreenshotRow(preview)
        let approved = try Data(contentsOf: path)
        let reopened = try open()
        try check(reopened.entries.count == 1 && reopened.entries[0].accountID == account.id &&
            reopened.entries[0].amountMinor == 1202 && reopened.entries[0].bookID == book.id,
            "one confirmed manual entry is recorded in the chosen account and book")
        try check(reopened.screenshotRowStatus(first, bookID: book.id) == .confirmed &&
            reopened.screenshotRowStatus(first, bookID: otherBook.id) == .otherBook,
            "a manual receipt survives reopening and remains pinned to its original book")
        try rejects("the same image cannot be re-entered after edits") { _ = try prepare(using: reopened, date: "2026年11月16日 13:00:00") }
        try rejects("the same image cannot be imported again when OCR later recognizes it") {
            _ = try prepare(automatic, using: reopened)
        }
        try check(try Data(contentsOf: path) == approved && Data(contentsOf: prefsURL) == originalPrefs,
                  "all blocked replays preserve both files")
        let file = path.deletingLastPathComponent().appendingPathComponent("screenshot-manual-backup.json")
        try check(reopened.exportBackup(to: file) == nil, "manual receipt can be backed up")
        let backup = try LedgerBackupInspector.read(file)
        try check(backup.ledger.screenshotImportReceipts?.first?.confirmedRows == [0] &&
            backup.ledger.screenshotImportReceipts?.first?.imageHash == source,
            "backup retains the manual receipt without changing the ledger format")
        print("PASS \(checks) screenshot manual entry checks")
    }

    @MainActor private static func checkScreenshotOCRImport(at path: URL, image: URL) async throws {
        var checks = 0
        func check(_ condition: @autoclosure () throws -> Bool, _ description: String) throws {
            guard try condition() else {
                fputs("FAIL: \(description)\n", stderr)
                throw CocoaError(.validationMultipleErrors)
            }
            checks += 1
        }
        let recognition = try await LedgerScreenshotRecognition.recognize(fileURL: image)
        try check(recognition.documentSHA256 == "97cca10d576bac41d1e277017c4fcaf60595f933c669ab0afea749203535c1a2",
            "only the frozen synthetic image is accepted")
        let candidates = LedgerScreenshotBillCandidate.recognizedRecords(recognition.lines.map(\.text))
        try check(candidates.map(\.currencyCode) == ["CNY", "USD"] &&
            candidates.map(\.amountText) == ["12.34", "7.25"], "both original rows survive OCR in reading order")
        let hash = LedgerScreenshotBillCandidate.recognitionHash(candidates)
        func identity(_ index: Int) -> LedgerScreenshotRowIdentity {
            .init(imageHash: recognition.documentSHA256, recognitionHash: hash, index: index, count: candidates.count)
        }

        let book = LedgerBook(name: "虚构同图两笔")
        let cash = LedgerAccount(name: "虚构人民币钱包", openingBalanceMinor: 10_000, bookID: book.id, openingBalanceDate: .distantPast)
        var usd = LedgerAccount(name: "虚构美元钱包", openingBalanceMinor: 2_000, bookID: book.id, currencyCode: "USD", openingBalanceDate: .distantPast)
        usd.openingCurrencyCode = "USD"
        usd.assetValuationRate = "7.20"
        let category = LedgerCategory(bookID: book.id, name: "餐饮", kind: .expense)
        let formatter = LedgerCSVImport.ordinaryDateFormatter(timeZoneID: TimeZone.current.identifier)
        guard let date = formatter.date(from: candidates[0].dateText) else { throw CocoaError(.formatting) }
        let similar = LedgerEntry(date: date, kind: .expense, amountMinor: 1234, accountID: cash.id,
            category: category.name, note: "", bookID: book.id, categoryID: category.id)
        var seed = LedgerDocument(schemaVersion: LedgerDocument.currentSchemaVersion,
            books: [book], accounts: [cash, usd], categories: [category], tags: [], entries: [similar])
        seed.screenshotImportReceipts = []
        let persistence = LedgerPersistence(fileURL: path)
        try persistence.save(seed)
        let baseline = try persistence.loadOrSeed()
        let prefs = path.deletingPathExtension().appendingPathExtension("preferences.json")
        func open() throws -> LedgerStore {
            LedgerStore(fileURL: path, preferences: try LedgerFilePreferences(fileURL: prefs))
        }
        let store = try open()
        func prepare(_ index: Int, in store: LedgerStore) throws -> LedgerScreenshotRowPreview {
            let row = candidates[index]
            return try store.prepareScreenshotRow(identity(index), bookID: book.id,
                accountID: index == 0 ? cash.id : usd.id, categoryID: category.id, kind: .expense,
                currency: row.currencyCode, amountText: row.amountText, dateText: row.dateText, rateText: index == 0 ? "" : "7.20")
        }
        let original = try Data(contentsOf: path)
        let first = try prepare(0, in: store)
        try check(first.needsSimilarBillConfirmation, "matching existing cash row requires explicit confirmation")
        do {
            try store.commitScreenshotRow(first)
            try check(false, "unconfirmed similar row must not write")
        } catch is LedgerScreenshotRowError {
            try check(try Data(contentsOf: path) == original, "unconfirmed similar row preserves the ledger bytes")
        }
        try store.commitScreenshotRow(first, confirmsSimilarBill: true)
        let reopened = try open()
        try check(reopened.screenshotRowStatus(identity(0), bookID: book.id) == .confirmed &&
            reopened.screenshotRowStatus(identity(1), bookID: book.id) == .available, "reopen retains per-row confirmation")
        try reopened.commitScreenshotRow(try prepare(1, in: reopened))
        let saved = try persistence.loadOrSeed()
        try check(saved.entries.count == 3 && saved.entries[0] == baseline.entries[0] &&
            saved.entries[1].amountMinor == 1234 && saved.entries[2].amountMinor == 5220 &&
            saved.entries[2].originalAmountMinor == 725, "only two entries append and both original amounts survive")
        try check(saved.screenshotImportReceipts?.first?.confirmedRows == [0, 1] &&
            reopened.balanceMinor(for: cash.id) == 7_532 && reopened.balanceMinor(for: usd.id) == 1_275,
            "one receipt covers both rows and balances are posted in account currencies")
        let renamed = path.deletingLastPathComponent().appendingPathComponent("renamed-screenshot.png")
        try FileManager.default.copyItem(at: image, to: renamed)
        let replay = try await LedgerScreenshotRecognition.recognize(fileURL: renamed)
        let finalStore = try open()
        try check(replay.documentSHA256 == recognition.documentSHA256 &&
            replay.lines.map(\.text) == recognition.lines.map(\.text), "changing a filename does not change recognition identity")
        let savedBytes = try Data(contentsOf: path)
        for index in candidates.indices {
            do {
                _ = try prepare(index, in: finalStore)
                try check(false, "confirmed row must reject replay")
            } catch is LedgerScreenshotRowError {
                try check(try Data(contentsOf: path) == savedBytes, "renamed-image replay leaves saved bytes intact")
            }
        }
        let backup = path.deletingLastPathComponent().appendingPathComponent("confirmed-screenshot-backup.json")
        try check(finalStore.exportBackup(to: backup) == nil, "export the ledger with its confirmation receipt")
        try check(try LedgerBackupInspector.preview(backup).warnings.isEmpty, "backup preflight accepts confirmed screenshot rows")
        let exportedBytes = try Data(contentsOf: backup)
        let restored = path.deletingLastPathComponent().appendingPathComponent("restored-screenshot-ledger")
        try LedgerBackupRestore.restoreCopy(from: backup, to: restored)
        let restoredLedger = restored.appendingPathComponent("ledger.json")
        try check(try LedgerPersistence(fileURL: restoredLedger).loadOrSeed() == saved,
            "restore preserves the full ledger including both original amounts and the receipt")
        let restoredStore = LedgerStore(fileURL: restoredLedger,
            preferences: try LedgerFilePreferences(fileURL: restored.appendingPathComponent("ledger.preferences.json")))
        try check(restoredStore.storageMessage == nil && restoredStore.balanceMinor(for: cash.id) == 7_532 &&
            restoredStore.balanceMinor(for: usd.id) == 1_275, "restored store reopens with both native balances")
        let restoredBytes = try Data(contentsOf: restoredLedger)
        for index in candidates.indices {
            let renamedIdentity = LedgerScreenshotRowIdentity(imageHash: replay.documentSHA256, recognitionHash: hash,
                index: index, count: candidates.count)
            try check(restoredStore.screenshotRowStatus(renamedIdentity, bookID: book.id) == .confirmed,
                "the renamed image is recognized as confirmed after restore")
            do {
                _ = try prepare(index, in: restoredStore)
                try check(false, "a restored confirmed row must reject replay")
            } catch is LedgerScreenshotRowError {
                try check(try Data(contentsOf: restoredLedger) == restoredBytes, "restored replay rejection is read-only")
            }
        }
        try check(try Data(contentsOf: path) == savedBytes && Data(contentsOf: backup) == exportedBytes,
            "restore and replay never alter the source ledger or exported backup")
        print("PASS: \(checks) frozen screenshot OCR and Store integration assertions")
    }

    @MainActor private static func checkImportWrites(at path: URL) async throws {
        var seed = LedgerDocument.starter()
        let book = seed.books[0]
        let account = seed.accounts[0]
        let other = LedgerBook(name: "虚构导入乙", sortOrder: 1)
        let secondAccount = LedgerAccount(name: "虚构导入乙现金", openingBalanceMinor: 9_100, bookID: other.id)
        let category = seed.categories.first {
            $0.bookID == book.id && $0.kind == .expense && $0.parentID == nil && $0.isOrdinaryEntryCategory
        }!
        let date = Date(timeIntervalSince1970: 1_795_000_000)
        let expense = LedgerEntry(date: date, kind: .expense, amountMinor: 700,
            accountID: account.id, category: category.name, note: "虚构已退款支出", bookID: book.id,
            categoryID: category.id, isReimbursable: true, reimbursementStatus: .pending)
        let refund = LedgerEntry(date: date, kind: .refund, amountMinor: 700,
            accountID: account.id, sourceExpenseID: expense.id, category: "退款", note: "虚构全额退款", bookID: book.id)
        let unrelated = LedgerEntry(date: date, kind: .expense, amountMinor: 500,
            accountID: secondAccount.id, category: "服饰", note: "虚构乙账流水", bookID: other.id)
        seed.books.append(other)
        seed.accounts.insert(secondAccount, at: 1)
        seed.categories.insert(contentsOf: LedgerDocument.defaultCategories(bookID: other.id), at: 1)
        seed.entries = [expense, unrelated, refund]
        try LedgerPersistence(fileURL: path).save(seed)
        let baseline = try LedgerPersistence(fileURL: path).loadOrSeed()
        let preferenceURL = path.deletingPathExtension().appendingPathExtension("preferences.json")
        func open() throws -> LedgerStore {
            LedgerStore(fileURL: path, preferences: try LedgerFilePreferences(fileURL: preferenceURL))
        }
        let writer = try open()
        let stale = try open()
        let preferences = try Data(contentsOf: preferenceURL)
        var checks = 0
        func check(_ condition: @autoclosure () throws -> Bool, _ description: String) throws {
            guard try condition() else {
                fputs("FAIL: \(description)\n", stderr)
                throw CocoaError(.validationMultipleErrors)
            }
            checks += 1
        }

        let dateText = "2026年11月15日 12:00:00"
        let csv = LedgerCSVImport.oneOrdinaryRow(dateText: dateText, kind: "支出", amount: "12.34",
            category: category.name, account: "虚构导入新增现金")
        if let flag = CommandLine.arguments.firstIndex(of: "--native-fixture"),
           CommandLine.arguments.indices.contains(flag + 1) {
            let target = URL(fileURLWithPath: CommandLine.arguments[flag + 1], isDirectory: true)
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            try Data(contentsOf: path).write(to: target.appendingPathComponent("ledger.json"))
            try preferences.write(to: target.appendingPathComponent("ledger.preferences.json"))
            try csv.write(to: target.appendingPathComponent("虚构写入范围.csv"))
        }
        try check(writer.entries.first { $0.id == expense.id }?.reimbursementStatus == .refunded &&
                  baseline.entries[0].reimbursementStatus == .pending,
                  "the synthetic historical row has a separate display-only projection")

        let preview = await writer.previewCSVImport(data: csv, fileName: "虚构写入范围.csv")
        let stalePreview = await stale.previewCSVImport(data: csv, fileName: "同时预览.csv")
        try check(preview.canCommit && stalePreview.canCommit, "two sessions can preview the same valid import")
        try check(writer.commitCSVImport(preview) == nil, "a valid CSV import commits")
        let afterFile = try LedgerPersistence(fileURL: path).loadOrSeed()
        try check(afterFile.entries.count == 4 && afterFile.entries.last?.amountMinor == 1234 &&
                  afterFile.entries.last?.bookID == book.id && afterFile.accounts.count == seed.accounts.count + 1,
                  "the CSV writes only a new bill and its required new account")
        var fileRemainder = afterFile
        fileRemainder.entries.removeLast()
        fileRemainder.accounts.removeLast()
        try check(fileRemainder == baseline, "CSV import preserves original rows, display-only claim fields, unrelated data and storage order")
        let committedBytes = try Data(contentsOf: path)
        try check(stale.commitCSVImport(stalePreview) != nil, "a stale second session cannot duplicate or overwrite the file import")
        try check(try Data(contentsOf: path) == committedBytes, "stale file confirmation has zero writes")

        let identity = LedgerScreenshotRowIdentity(imageHash: String(repeating: "a", count: 64),
            recognitionHash: String(repeating: "b", count: 64), index: 0, count: 1)
        func screenshot(_ store: LedgerStore) throws -> LedgerScreenshotRowPreview {
            try store.prepareScreenshotRow(identity, bookID: book.id, accountID: account.id, categoryID: category.id,
                kind: .expense, currency: "CNY", amountText: "23.45", dateText: dateText, rateText: "")
        }
        let secondSession = try open()
        let secondPreview = try screenshot(secondSession)
        let screenshotPreview = try screenshot(writer)
        try writer.commitScreenshotRow(screenshotPreview)
        let afterScreenshot = try LedgerPersistence(fileURL: path).loadOrSeed()
        try check(afterScreenshot.entries.last?.amountMinor == 2345 &&
                  afterScreenshot.screenshotImportReceipts?.first?.confirmedRows == [0],
                  "a screenshot adds its single bill and confirmation receipt atomically")
        var screenshotRemainder = afterScreenshot
        screenshotRemainder.entries.removeLast()
        screenshotRemainder.screenshotImportReceipts = afterFile.screenshotImportReceipts
        screenshotRemainder.schemaVersion = afterFile.schemaVersion
        try check(screenshotRemainder == afterFile, "screenshot confirmation preserves all original fields and storage order")
        let screenshotBytes = try Data(contentsOf: path)
        do {
            try secondSession.commitScreenshotRow(secondPreview)
            throw CocoaError(.validationMultipleErrors)
        } catch let error as CocoaError where error.code == .validationMultipleErrors {
            throw error
        } catch {
            try check(try Data(contentsOf: path) == screenshotBytes, "stale screenshot confirmation is rejected without a partial receipt")
        }
        let reopened = try open()
        try check(reopened.entries.first { $0.id == expense.id }?.reimbursementStatus == .refunded &&
                  afterScreenshot.entries[0].reimbursementStatus == .pending &&
                  reopened.screenshotRowStatus(identity, bookID: book.id) == .confirmed,
                  "reopening preserves correct reimbursement presentation and screenshot replay status")
        let reopenedPreview = await reopened.previewCSVImport(data: csv, fileName: "虚构写入范围.csv")
        try check(!reopenedPreview.canCommit && reopenedPreview.duplicateRowCount == 1 &&
                  (try Data(contentsOf: preferenceURL)) == preferences,
                  "reopening detects the imported ledger row and preserves preferences")
        print("PASS \(checks) import write scope checks")
    }

    @MainActor private static func checkBookSelection(at path: URL) throws {
        let directory = path.deletingLastPathComponent()
        let prefPath = directory.appendingPathComponent("ledger.preferences.json")
        let key = LedgerLocalPreferenceSnapshot.activeBookIDKey
        var seed = LedgerDocument.starter()
        let bookA = seed.books[0]
        let bookB = LedgerBook(name: "虚构切本乙", sortOrder: 1)
        let archived = LedgerBook(name: "虚构切本归档", isArchived: true, sortOrder: 2)
        let accountA = seed.accounts[0]
        let accountB = LedgerAccount(name: "虚构切本乙现金", openingBalanceMinor: 20_000, bookID: bookB.id)
        seed.books += [bookB, archived]
        seed.accounts.append(accountB)
        seed.categories += LedgerDocument.defaultCategories(bookID: bookB.id)
        let categoryA = seed.categories.first { $0.bookID == bookA.id && $0.kind == .expense && $0.isOrdinaryEntryCategory }!
        let categoryB = seed.categories.first { $0.bookID == bookB.id && $0.kind == .income && $0.isOrdinaryEntryCategory }!
        let billA = LedgerEntry(date: Date(timeIntervalSince1970: 1_795_000_000), kind: .expense, amountMinor: 100,
            accountID: accountA.id, category: categoryA.name, note: "虚构切本甲账单", bookID: bookA.id, categoryID: categoryA.id)
        let billB = LedgerEntry(date: Date(timeIntervalSince1970: 1_795_000_001), kind: .income, amountMinor: 225,
            accountID: accountB.id, category: categoryB.name, note: "虚构切本乙账单", bookID: bookB.id, categoryID: categoryB.id)
        seed.entries = [billA, billB]
        try LedgerPersistence(fileURL: path).save(seed)
        let ledgerBefore = try Data(contentsOf: path)
        var writes = 0
        var failPreferenceWrite = false
        let prefs = try LedgerFilePreferences(fileURL: prefPath) { bytes, staged in
            writes += 1
            try bytes.write(to: staged)
            if failPreferenceWrite { throw NSError(domain: "FictionalSelectionWrite", code: 1) }
        }
        let reader = LedgerStore(fileURL: path, preferences: prefs)
        let prefBefore = try Data(contentsOf: prefPath)
        var checks = 0
        func check(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
            guard try condition() else {
                fputs("FAIL: \(message)\n", stderr)
                throw NSError(domain: "BookSelection", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
            }
            checks += 1
        }

        try check(reader.activeBookID == bookA.id && reader.entries.map(\.id) == [billA.id], "first presentation loads only book A")
        failPreferenceWrite = true
        reader.selectBook(bookB.id)
        try check(reader.activeBookID == bookA.id && reader.entries.map(\.id) == [billA.id],
                  "failed preference write keeps the current ledger view")
        try check(try Data(contentsOf: path) == ledgerBefore,
                  "failed preference write leaves the accounting file byte-for-byte unchanged")
        try check(try Data(contentsOf: prefPath) == prefBefore, "failed preference write preserves the previous book on disk")
        try check(reader.storageMessage?.contains("切换账本失败") == true, "failure can be shown in the book picker")
        try check(try FileManager.default.contentsOfDirectory(atPath: directory.path)
            .allSatisfy { !$0.hasPrefix(".ledger-preferences-") }, "failed write removes its own staging file")

        failPreferenceWrite = false
        try check(reader.openEntryBook(for: LedgerSearchEntryIdentity(billB)),
                  "retry through search detail selects the expected book and entry")
        try check(reader.storageMessage == nil && reader.activeBookID == bookB.id && reader.entries.map(\.id) == [billB.id],
                  "successful retry clears the error and publishes only book B")
        try check(reader.balanceMinor(for: accountB.id) == 20_225, "book B retains the correct balance")
        try check(prefs.string(forKey: key) == bookB.id.uuidString && (try? Data(contentsOf: path)) == ledgerBefore,
                  "successful selection persists the preference without touching accounting bytes")
        let bookBWrites = writes
        let prefsB = try Data(contentsOf: prefPath)
        reader.selectBook(bookB.id)
        reader.selectBook(archived.id)
        reader.selectBook(UUID())
        try check(try writes == bookBWrites && reader.activeBookID == bookB.id && Data(contentsOf: prefPath) == prefsB,
                  "active, archived and missing book requests leave both state and preferences as-is")
        let reopened = LedgerStore(fileURL: path, preferences: try LedgerFilePreferences(fileURL: prefPath))
        try check(reopened.activeBookID == bookB.id && reopened.entries.map(\.id) == [billB.id], "reopening selects saved book B")

        try LedgerDirectoryLock.withLock(at: directory, exclusive: true) {
            reader.selectBook(bookA.id)
            try check(reader.activeBookID == bookB.id && reader.storageMessage != nil,
                      "another directory writer rejects the switch")
            try check(try Data(contentsOf: path) == ledgerBefore && Data(contentsOf: prefPath) == prefsB,
                      "busy directory leaves both files unchanged")
        }
        reader.selectBook(bookA.id)
        try check(reader.activeBookID == bookA.id && reader.balanceMinor(for: accountA.id) == accountA.openingBalanceMinor - 100,
                  "the same switch succeeds after the lock releases")
        try check(try Data(contentsOf: path) == ledgerBefore, "return to book A still does not rewrite the ledger")

        let competing = LedgerStore(fileURL: path, preferences: try LedgerFilePreferences(fileURL: prefPath))
        let draft = competing.makeDraft(kind: .expense)
        draft.selectCategory(categoryA)
        draft.accountID = accountA.id
        draft.amountText = "2.50"
        try check(competing.save(draft) == nil, "another store saves a legitimate fictional expense")
        let winningLedger = try Data(contentsOf: path)
        let winningPreferences = try Data(contentsOf: prefPath)
        let beforeConflictWrites = writes
        reader.selectBook(bookB.id)
        try check(reader.activeBookID == bookA.id && reader.storageMessage?.contains("其他会话") == true,
                  "a stale ledger fails selection with a reopen message")
        try check(try writes == beforeConflictWrites && Data(contentsOf: path) == winningLedger && Data(contentsOf: prefPath) == winningPreferences,
                  "stale selection does not stage preferences or alter the winner's files")
        let current = LedgerStore(fileURL: path, preferences: try LedgerFilePreferences(fileURL: prefPath))
        try check(current.entries.count == 2 && current.balanceMinor(for: accountA.id) == accountA.openingBalanceMinor - 350,
                  "reopened ledger retains the other store's expense")
        current.selectBook(bookB.id)
        let latestPreference = try Data(contentsOf: prefPath)
        competing.selectBook(bookB.id)
        try check(competing.activeBookID == bookA.id && competing.storageMessage?.contains("其他会话") == true,
                  "an independently stale preferences file also rejects the switch when the ledger is current")
        try check(try Data(contentsOf: path) == winningLedger && Data(contentsOf: prefPath) == latestPreference,
                  "preferences-only conflict leaves both authoritative files unchanged")

        let suiteName = "ApolloCost.BookSelection." + UUID().uuidString
        let fallback = UserDefaults(suiteName: suiteName)!
        defer { fallback.removePersistentDomain(forName: suiteName) }
        let legacy = LedgerStore(fileURL: path, preferences: fallback)
        legacy.selectBook(bookB.id)
        try check(legacy.activeBookID == bookB.id && fallback.string(forKey: key) == bookB.id.uuidString,
                  "legacy preferences still support selecting and remembering a book")
        try check(try Data(contentsOf: path) == winningLedger && Data(contentsOf: prefPath) == latestPreference,
                  "legacy fallback leaves the ledger and independent file preferences unchanged")
        print("PASS: \(checks) isolated book selection persistence checks")
    }

    @MainActor private static func checkCurrencyListOrder(at path: URL) throws {
        let document = LedgerDocument.starter()
        try LedgerPersistence(fileURL: path).save(document)
        let originalLedger = try Data(contentsOf: path)
        let directory = path.deletingLastPathComponent()
        let preferencesURL = directory.appendingPathComponent("ledger.preferences.json")
        let session = try LedgerFilePreferences(fileURL: preferencesURL)
        let key = LedgerLocalPreferenceSnapshot.recordPreferencesKey
        var legacy = LedgerLocalPreferenceSnapshot.RecordValues()
        legacy.enabledCurrencyCodes = ["CNY", "USD", "GBP"]
        let legacyData = try JSONEncoder().encode(legacy)
        precondition(session.set(legacyData, forKey: key))
        let otherSession = try LedgerFilePreferences(fileURL: preferencesURL)
        func record(_ prefs: LedgerFilePreferences) -> LedgerLocalPreferenceSnapshot.RecordValues {
            try! JSONDecoder().decode(LedgerLocalPreferenceSnapshot.RecordValues.self, from: prefs.data(forKey: key)!)
        }
        func currencyValues(_ prefs: LedgerFilePreferences) -> LedgerRecordCurrencyValues {
            let stored = record(prefs)
            return .init(mode: stored.recordCurrencySelectionMode, defaultCode: stored.defaultRecordCurrencyCode,
                enabledCodes: stored.enabledCurrencyCodes, currencyListOrder: stored.currencyListOrder)
        }
        func commit(_ proposed: LedgerRecordCurrencyValues, expected: LedgerRecordCurrencyValues, into prefs: LedgerFilePreferences) -> String? {
            LedgerRecordCurrencySession.commit(expected: expected, proposed: proposed, sameScope: true,
                readCurrent: { currencyValues(prefs) },
                write: {
                    var stored = record(prefs)
                    stored.currencyListOrder = $0.currencyListOrder
                    return prefs.set(try! JSONEncoder().encode(stored), forKey: key)
                })
        }
        let before = currencyValues(session)
        precondition(before.currencyListOrder == nil && LedgerRecordCurrencyOptions(values: before).foreignOrder == ["USD", "HKD", "GBP"])
        let proposed = before.movingCurrency("GBP", by: -2)
        precondition(proposed.currencyListOrder == ["GBP", "USD", "HKD"] && proposed.enabledCodes == before.enabledCodes)
        precondition(commit(proposed, expected: before, into: session) == nil)
        let savedPreferences = try Data(contentsOf: preferencesURL)
        precondition(commit(before.movingCurrency("USD", by: 2), expected: before, into: otherSession) != nil)
        precondition(try! Data(contentsOf: preferencesURL) == savedPreferences)
        let reopened = try LedgerFilePreferences(fileURL: preferencesURL)
        let reopenedValues = currencyValues(reopened)
        precondition(reopenedValues == proposed)
        let options = LedgerRecordCurrencyOptions(values: reopenedValues)
        precondition(options.enabledCodes == ["CNY", "GBP", "USD"])
        precondition(options.selectableCodes(preserving: "HKD") == ["CNY", "GBP", "USD", "HKD"])
        precondition(reopenedValues.movingCurrency("CNY", by: 1) == reopenedValues)
        let invalid = LedgerRecordCurrencyValues(currencyListOrder: ["GBP", "GBP"])
        precondition(commit(invalid, expected: reopenedValues, into: reopened) != nil)
        let backup = directory.appendingPathComponent("fictional-currency-backup.json")
        let store = LedgerStore(fileURL: path, preferences: reopened)
        precondition(store.exportBackup(to: backup) == nil)
        let savedBackup = try LedgerBackupInspector.read(backup)
        precondition(savedBackup.supplement?.preferences.recordPreferences.currencyListOrder == proposed.currencyListOrder)
        let restored = directory.appendingPathComponent("fictional-restored-currencies")
        try LedgerBackupRestore.restoreCopy(from: backup, to: restored)
        let restoredPreferences = try LedgerFilePreferences(fileURL: restored.appendingPathComponent("ledger.preferences.json"))
        precondition(currencyValues(restoredPreferences) == proposed)
        precondition(try! Data(contentsOf: path) == originalLedger)
        print("PASS: 14 isolated currency-order checks")
    }

    @MainActor private static func checkCustomCurrencyRates(at path: URL) throws {
        var document = LedgerDocument.starter()
        let book = document.books[0]
        let category = document.categories.first { $0.bookID == book.id && $0.kind == .expense }!
        let date = Date(timeIntervalSinceNow: -300)
        var existing = LedgerEntry(date: date, kind: .expense, amountMinor: 720, accountID: document.accounts[0].id,
            category: category.name, note: "虚构已存美元账单", bookID: book.id, categoryID: category.id)
        existing.currencyCode = "USD"
        existing.originalAmountMinor = 100
        existing.exchangeRate = "7.20"
        document.entries = [existing]
        try LedgerPersistence(fileURL: path).save(document)
        let original = try Data(contentsOf: path)
        let directory = path.deletingLastPathComponent()
        let preferencesURL = directory.appendingPathComponent("ledger.preferences.json")
        let prefs = try LedgerFilePreferences(fileURL: preferencesURL)
        let store = LedgerStore(fileURL: path, preferences: prefs)
        let retained = store.entries.first { $0.id == existing.id }
        let key = LedgerLocalPreferenceSnapshot.recordPreferencesKey
        func current(_ storage: LedgerFilePreferences) -> LedgerRecordCurrencyValues {
            let data = storage.data(forKey: key) ?? Data()
            let values = try? JSONDecoder().decode(LedgerLocalPreferenceSnapshot.RecordValues.self, from: data)
            return .init(customCurrencyRates: values?.customCurrencyRates)
        }
        func commit(_ proposed: LedgerRecordCurrencyValues, while expected: LedgerRecordCurrencyValues) -> String? {
            LedgerRecordCurrencySession.commit(expected: expected, proposed: proposed, sameScope: true,
                readCurrent: { current(prefs) }, write: {
                    var next = LedgerLocalPreferenceSnapshot.RecordValues()
                    next.customCurrencyRates = $0.customCurrencyRates
                    return prefs.set(try! JSONEncoder().encode(next), forKey: key)
                })
        }
        let previous = current(prefs)
        precondition(store.cachedCurrencyRate("USD") == "7.20", "Legacy preferences use the book's history")
        let edited = previous.changingRate(for: "USD", to: "7.5123456789")
        precondition(commit(edited, while: previous) == nil, "Valid prospective quote saves")
        precondition(store.cachedCurrencyRate("USD") == "7.5123456789" &&
            LedgerCurrency.convert(725, rate: store.cachedCurrencyRate("USD")) == 5446, "Quote is used at full precision")
        precondition(store.cachedCurrencyRate("CNY") == "1.00000000" && store.cachedCurrencyRate("GBP").isEmpty,
            "The base and unrelated currency are independent")
        precondition(commit(previous.changingRate(for: "USD", to: "9.00"), while: previous) != nil,
            "An older edit cannot replace a later quote")
        for (code, invalid) in [("USD", "0"), ("USD", "-1"), ("USD", "1.00000000001"), ("CNY", "2"), ("EUR", "7")] {
            precondition(commit(edited.changingRate(for: code, to: invalid), while: edited) != nil,
                "Invalid or unsupported quote has no commit")
        }
        let reopenedPrefs = try LedgerFilePreferences(fileURL: preferencesURL)
        let reopened = LedgerStore(fileURL: path, preferences: reopenedPrefs)
        precondition(reopened.cachedCurrencyRate("USD") == "7.5123456789", "Restart retains the exact quote")
        let backup = directory.appendingPathComponent("fictional-rates-backup.json")
        precondition(reopened.exportBackup(to: backup) == nil, "Custom rates export with the backup")
        let restoredDirectory = directory.appendingPathComponent("fictional-restored-rates")
        try LedgerBackupRestore.restoreCopy(from: backup, to: restoredDirectory)
        let restoredPrefs = try LedgerFilePreferences(fileURL: restoredDirectory.appendingPathComponent("ledger.preferences.json"))
        let restored = LedgerStore(fileURL: restoredDirectory.appendingPathComponent("ledger.json"), preferences: restoredPrefs)
        precondition(restored.cachedCurrencyRate("USD") == "7.5123456789" &&
            restored.entries.first?.exchangeRate == "7.20", "Restore retains the preference and existing snapshot separately")
        precondition(commit(edited.changingRate(for: "USD", to: nil), while: edited) == nil &&
            store.cachedCurrencyRate("USD") == "7.20", "Reset returns to existing book history")
        let currentLedger = try Data(contentsOf: path)
        precondition(currentLedger == original && store.entries.first?.exchangeRate == "7.20",
            "Saving and clearing preferences never rewrites historical entries")
        let cleared = current(prefs)
        precondition(commit(cleared.changingRate(for: "USD", to: "7.50"), while: cleared) == nil)
        let draft = store.makeDraft(kind: .expense)
        draft.accountID = document.accounts[0].id
        draft.selectCategory(category)
        draft.amountText = "2.00"
        draft.note = "虚构新草稿汇率"
        let draftError = LedgerRecordCurrencySession.applying("USD", cachedRate: store.cachedCurrencyRate("USD")) {
            draft.currencyCode = $0
            draft.exchangeRate = $1
        }
        precondition(draftError == nil && draft.exchangeRate == "7.50", "The ordinary draft uses the configured rate")
        let ledgerBeforeSubmit = try Data(contentsOf: path)
        precondition(ledgerBeforeSubmit == original, "A draft alone does not save a transaction")
        precondition(store.save(draft) == nil, "The ordinary FX save succeeds")
        let persisted = try LedgerPersistence(fileURL: path).loadOrSeed()
        let newExpense = persisted.entries.first { $0.note == draft.note }
        precondition(newExpense?.exchangeRate == "7.50" && newExpense?.originalAmountMinor == 200 &&
            newExpense?.amountMinor == 1500 && retained != nil && persisted.entries.first { $0.id == existing.id } == retained,
            "New USD 2.00 saves at CNY 15.00 while the existing bill is unchanged")
        print("PASS: 20 isolated custom exchange rate checks")
    }

    @MainActor private static func checkReferences(at path: URL) throws {
        let directory = path.deletingLastPathComponent()
        let base = LedgerBook(name: "fictional base")
        let second = LedgerBook(name: "fictional second", sortOrder: 1)
        var shared = LedgerAccount(name: "fictional shared", openingBalanceMinor: 0, bookID: base.id)
        shared.sharedAcrossBooks = true
        shared.visibleInAllBooks = true
        let cash = LedgerAccount(name: "fictional cash", openingBalanceMinor: 0, bookID: second.id)
        let linked = LedgerCategory(bookID: second.id, name: "fictional linked", kind: .expense)
        let unlinked = LedgerCategory(bookID: second.id, name: "fictional unlinked", kind: .expense, sortOrder: 1)
        let templateCategory = LedgerCategory(bookID: second.id, name: "fictional template category", kind: .expense, sortOrder: 2)
        let tag = LedgerTag(bookID: second.id, name: "fictional reference", sortOrder: 0)
        let seed = LedgerDocument(books: [base, second], accounts: [shared, cash],
            categories: [linked, unlinked, templateCategory], tags: [tag], entries: [])
        try LedgerPersistence(fileURL: path).save(seed)
        let suite = "ApolloCost.ReferenceRegression." + UUID().uuidString
        let preferences = UserDefaults(suiteName: suite)!
        defer { preferences.removePersistentDomain(forName: suite) }
        preferences.set(second.id.uuidString, forKey: LedgerLocalPreferenceSnapshot.activeBookIDKey)
        func makeStore() -> LedgerStore { LedgerStore(fileURL: path, preferences: preferences) }
        func require(_ condition: @autoclosure () throws -> Bool, _ reason: String) throws {
            guard try condition() else {
                throw NSError(domain: "LedgerReferenceChecks", code: 1, userInfo: [NSLocalizedDescriptionKey: reason])
            }
            print("PASS \(reason)")
        }

        let stale = makeStore()
        let writer = makeStore()
        let filter = LedgerFilterPreset(bookID: second.id, name: "fictional filter",
            accountID: shared.id, categoryID: linked.id, tagID: tag.id)
        try require(writer.saveFilter(filter) == nil, "a separate session saves references to a shared account, category and tag")
        let original = try Data(contentsOf: path)
        try require(stale.deleteAccountSafely(shared.id)?.contains("已保存的筛选方案") == true,
                    "stale account deletion respects the new filter")
        try require(stale.deleteUnusedCategory(linked.id)?.contains("已保存的筛选方案") == true,
                    "stale single-category deletion respects the new filter")
        try require(stale.deleteUnusedCategories([linked.id, unlinked.id])?.contains("已保存的筛选方案") == true,
                    "stale bulk deletion preserves all categories when any category has a new reference")
        try require(stale.deleteUnusedTag(tag.id)?.contains("已保存的筛选方案") == true,
                    "stale tag deletion respects the new filter")
        try require(stale.saveReplicaAccountProfile(shared.id, name: shared.name, note: "", typeID: shared.displayType.id,
            balanceText: "0", currencyCode: "CNY", ownerBookID: base.id, includesInAssets: true,
            selectableForRecords: true)?.contains("已保存的筛选方案") == true,
                    "narrowing the shared account cannot break another book's filter")
        try require(stale.deleteBook(second.id)?.contains("已保存的筛选方案") == true,
                    "stale book deletion respects the new saved filter")
        try require(try Data(contentsOf: path) == original, "the six rejected edits leave the ledger byte-for-byte intact")
        let fileNames = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        try require(!fileNames.contains(where: { $0.contains("before-book-delete") }),
                    "a rejected book deletion does not create a pre-deletion backup")

        let staleTemplate = makeStore()
        let draft = writer.makeDraft(kind: .expense)
        draft.accountID = cash.id
        draft.category = templateCategory.name
        draft.amountText = "1.50"
        try require(writer.saveRecordTemplate(draft: draft, name: "fictional template") == nil,
                    "a separate session saves a template without adding a ledger entry")
        try require(staleTemplate.saveReplicaAccountProfile(cash.id, name: cash.name, note: "", typeID: cash.displayType.id,
            balanceText: "0", currencyCode: "USD", ownerBookID: second.id, includesInAssets: true,
            selectableForRecords: true, valuationRate: "7.20")?.contains("已保存的记账模板") == true,
                    "stale currency change respects the newly saved template")
        try require(staleTemplate.deleteUnusedCategory(templateCategory.id)?.contains("已保存的记账模板") == true,
                    "stale category deletion respects a template created from a draft")
        try require(try Data(contentsOf: path) == original, "rejected template-sensitive edits preserve the ledger")

        try require(stale.deleteUnusedCategory(unlinked.id) == nil,
                    "an unrelated deletion can proceed despite newer companion files")
        let current = makeStore()
        let backup = directory.appendingPathComponent("fictional-shared-filter-backup.json")
        try require(current.exportBackup(to: backup) == nil && (try LedgerBackupInspector.preview(backup)).warnings.isEmpty,
                    "a valid shared-account filter exports and preflights without cross-book warnings")
        let stored = try LedgerBackupInspector.read(backup)
        try require(stored.filters.map(\.id) == [filter.id] && stored.templates?.count == 1 &&
                    stored.ledger.categories.contains(where: { $0.id == linked.id }) &&
                    !stored.ledger.categories.contains(where: { $0.id == unlinked.id }),
                    "the backup preserves both references but excludes the intentionally removed category")
    }
}
