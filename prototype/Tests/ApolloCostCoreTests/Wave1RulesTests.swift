import Foundation
import Testing
@testable import ApolloCostCore

@MainActor
@Suite("Wave 1 双端业务规则")
struct Wave1RulesTests {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Wave1-" + UUID().uuidString)
    private var url: URL { directory.appendingPathComponent("ledger.json") }
    private let date = Date(timeIntervalSince1970: 1_790_000_000)
    private var period: DateInterval { DateInterval(start: date.addingTimeInterval(-60), duration: 120) }
    private func cleanup() { try? FileManager.default.removeItem(at: directory) }

    private func open(_ prepare: (inout LedgerDocument) -> Void = { _ in }) throws -> LedgerStore {
        let first = LedgerBook(name: "主账本")
        let second = LedgerBook(name: "出差", sortOrder: 1)
        var document = LedgerDocument(schemaVersion: LedgerDocument.currentSchemaVersion, books: [first, second],
            accounts: [first, second].flatMap { book in
                ["现金", "钱包"].enumerated().map { index, name in
                    LedgerAccount(name: name, openingBalanceMinor: 5000, bookID: book.id, sortOrder: index)
                }
            }, categories: [first, second].flatMap { book in
                [LedgerCategory(bookID: book.id, name: "餐饮", kind: .expense),
                 LedgerCategory(bookID: book.id, name: "工资", kind: .income)]
            }, tags: [], entries: [])
        document.screenshotImportReceipts = []
        document.installmentPlans = []
        document.recurringPlans = []
        prepare(&document)
        return try LedgerStartup.openLocalStore(at: url) { document }
    }

    private func add(_ store: LedgerStore, kind: EntryKind = .expense, amount: String,
                     pending: Bool = false) throws -> LedgerEntry {
        let draft = store.makeDraft(kind: kind)
        draft.date = date
        draft.note = "合成" + kind.title + amount
        draft.amountText = amount
        if kind == .transfer {
            draft.fromAccountID = store.accounts[0].id
            draft.toAccountID = store.accounts[1].id
        } else {
            draft.accountID = store.accounts[0].id
            draft.selectCategory(try #require(store.categories.first { $0.kind == kind && $0.isOrdinaryEntryCategory }))
            draft.isReimbursable = pending
        }
        let error = store.save(draft)
        try #require(error == nil, "\(error ?? "")")
        return try #require(store.entries.first { $0.note == draft.note })
    }

    @Test func zeroCashReopensSearchableAndTransferEndpointsAreDistinct() throws {
        defer { cleanup() }
        let store = try open()
        #expect(LedgerDocument.currentSchemaVersion == 45)
        let account = store.accounts[0].id
        let balance = store.balanceMinor(for: account)
        for kind: EntryKind in [.income, .expense, .transfer] {
            _ = try add(store, kind: kind, amount: kind == .income ? "0" : "0.00")
        }
        let draft = store.makeDraft(kind: .transfer)
        draft.fromAccountID = account
        draft.toAccountID = account
        for text in ["0", "1"] {
            draft.amountText = text
            #expect(store.save(draft) != nil)
            #expect(store.saveRecordTemplate(draft: draft, name: "同户") != nil)
        }
        draft.toAccountID = nil
        draft.amountText = "0"
        #expect(store.save(draft) == nil)
        let expense = store.makeDraft(kind: .expense)
        expense.amountText = "0"
        expense.accountID = account
        expense.selectCategory(store.categories.first { $0.kind == .expense }!)
        expense.isReimbursable = true
        #expect(store.save(expense) != nil)
        expense.isReimbursable = false
        expense.currencyCode = "USD"
        expense.exchangeRate = "8"
        #expect(store.save(expense) != nil)
        let reopened = try open()
        #expect(reopened.balanceMinor(for: account) == balance)
        let result = LedgerSearchEngine.filter(reopened.searchDocument, using: .init(query: "合成"), asOf: date)
        #expect(result.count == 3 && result.allSatisfy { $0.amountMinor == 0 })
        let transfer = try #require(result.first { $0.kind == .transfer })
        #expect(reopened.batchUpdateAccount(entryIDs: [transfer.id], accountID: account) != nil)
    }

    @Test func netRowsRefundIncomeAndLoweringOriginal() throws {
        defer { cleanup() }
        let store = try open()
        let entry = try add(store, amount: "12.30")
        func refund(_ value: String) throws {
            let source = try #require(store.entries.first { $0.id == entry.id })
            let error = store.recordRefund(confirming: source, amountText: value, currencyCode: "CNY",
                                           accountID: store.accounts[0].id, date: date, note: "退款")
            try #require(error == nil, "\(error ?? "")")
        }
        func snapshot() throws -> LedgerStatisticsSnapshot {
            try #require(LedgerStatisticsEngine.snapshot(document: store.searchDocument, scope: .init(),
                                                         period: period, groupsParents: true))
        }
        try refund("2")
        let group = try #require(try snapshot().expenseCategories.first)
        let row = try #require(group.contributions[LedgerSearchEntryIdentity(entry)])
        let money = LedgerMoneyDisplayOptions()
        #expect(row.subtitle() == "原 ¥12.30 · 已退 ¥2.00")
        #expect(money.amount(row.amount, directionRequested: "-") == "-¥10.30")
        #expect(group.contributions.values.reduce(0) { $0 + $1.amount } == group.amount)
        let draft = store.makeDraft(kind: .expense, editing: entry.id)
        draft.amountText = "1.70"
        #expect(store.save(draft) == nil)
        let lower = try snapshot()
        #expect(lower.expense == 0 && lower.refundIncome == 30)
        #expect(money.amount(lower.expense, directionRequested: "-") == "¥0.00")
        #expect(money.direction("−", amount: "¥0.00") == "¥0.00")
        #expect(money.amount(lower.income, directionRequested: "+") == "+¥0.30")
        draft.amountText = "2.20"
        #expect(store.save(draft) == nil)
        try refund("0.50")
        let excess = try snapshot()
        #expect(excess.expense == 0 && excess.refundIncome == 30)
        #expect(store.entries.first { $0.id == entry.id }?.amountMinor == 220)
    }

    @Test func lockedTransferSnapshots() throws {
        let yuan = UUID(), dollar = UUID()
        var row = LedgerEntry(date: date, kind: .transfer, amountMinor: 800, fromAccountID: yuan,
                              toAccountID: dollar, category: "互转", note: "")
        row.foreignTransfer = LedgerForeignTransfer(destinationCurrencyCode: "USD", destinationAmountMinor: 100,
                                                    destinationRate: "0.12500000")
        let credit = try #require(LedgerTransferCalculation(row, accountID: dollar, currency: "USD"))
        #expect(credit.formula == "¥8.00 ÷ 8 = $1.00" && credit.accountChange == 100)
        #expect(LedgerTransferCalculation(row, accountID: yuan, currency: "CNY")?.accountChange == -800)
        #expect(LedgerTransferCalculation(row, accountID: dollar, currency: "CNY") == nil)
        row.fromAccountID = dollar
        row.toAccountID = yuan
        row.currencyCode = "USD"
        row.originalAmountMinor = 100
        row.exchangeRate = "8"
        row.foreignTransfer = LedgerForeignTransfer(destinationCurrencyCode: "CNY", destinationAmountMinor: 800, destinationRate: "8")
        let debit = try #require(LedgerTransferCalculation(row, accountID: dollar, currency: "USD"))
        #expect(debit.formula == "$1.00 × 8 = ¥8.00" && debit.accountChange == -100)
    }

    @Test func switchRecapturesClaimAndArchiveScopeIsConsistent() throws {
        defer { cleanup() }
        let store = try open()
        let origin = try #require(store.activeBookID)
        let target = try #require(store.books.first { $0.id != origin }?.id)
        store.selectBook(target)
        let row = try add(store, amount: "10", pending: true)
        _ = try add(store, amount: "3")
        store.selectBook(origin)
        #expect(store.captureReimbursementSelection(expenseIDs: [row.id], completed: false) == nil)
        var stale = row
        stale.amountMinor += 1
        #expect(store.switchToPendingReimbursement(stale) == nil && store.activeBookID == origin)
        let selection = try #require(store.switchToPendingReimbursement(row))
        #expect(selection.bookID == target && selection.pendingTotalMinor == 1000)
        store.selectBook(origin)
        #expect(store.applyReplicaBatchReimbursement(expenseIDs: [row.id], accountID: nil, date: date,
                                                    expectedSelection: selection) != nil)
        store.setBookArchived(target, archived: true)
        let document = store.searchDocument
        #expect(store.switchToPendingReimbursement(row) == nil && store.activeBookID == origin)
        var filter = LedgerSearchFilter()
        for exclude in [false, true] {
            filter.excludesArchivedBooks = exclude
            let snapshot = try #require(LedgerStatisticsEngine.snapshot(document: document, scope: filter, period: period, groupsParents: false))
            #expect(snapshot.pending == (exclude ? 0 : 1000))
            #expect(snapshot.expense == (exclude ? 0 : 300))
            #expect(snapshot.expenseCategories.count == (exclude ? 0 : 1))
            let pending = LedgerReimbursementDisplayOptions.managementRows(in: document,
                bookIDs: filter.scopedBookIDs(in: document), completed: false, query: "", showsHidden: false, includesArchivedBooks: true)
            #expect(pending.count == (exclude ? 0 : 1))
        }
        filter.bookIDs = [target]
        #expect(LedgerSearchEngine.filter(document, using: filter, asOf: date).isEmpty)
        store.setBookArchived(target, archived: false)
        let fresh = try #require(store.switchToPendingReimbursement(row))
        #expect(store.applyReplicaBatchReimbursement(expenseIDs: [row.id], accountID: nil, date: date, expectedSelection: fresh) == nil)
    }

    @Test func restoreAndVirtualSavings() throws {
        defer { cleanup() }
        let store = try open()
        let id = store.accounts[0].id
        let book = try #require(store.activeBookID)
        #expect(store.updateManagedAccountArchive(id, in: book, archived: true, includesInAssets: false) == nil)
        #expect(store.updateManagedAccountArchive(id, in: book, archived: false) == nil)
        #expect(store.accounts.first { $0.id == id }?.includesInAssets == false)
        let before = store.balanceMinor(for: id)
        let plan = try store.createSavingsPlan(name: "旅行", targetText: "100", expectedBookID: book, associatedAccountID: id)
        try store.recordSavingsMovement(planID: plan, direction: .deposit, amountText: "10", expectedBookID: book)
        try store.recordSavingsMovement(planID: plan, direction: .withdrawal, amountText: "3", expectedBookID: book)
        #expect(store.savingsPlans.first?.balanceMinor == 700 && store.entries.isEmpty)
        #expect(store.balanceMinor(for: id) == before)
        #expect(try open().accounts.first { $0.id == id }?.includesInAssets == false)
    }

    @Test func strictAndReviewUseIdenticalCSVNormalization() async throws {
        defer { cleanup() }
        let store = try open()
        let header = "日期,类型,金额,一级分类,二级分类,账户1,账户2,备注,货币,标签"
        let wx = "交易时间,交易类型,交易对方,商品,收/支,金额,支付方式,状态,交易单号"
        let stamp = "2026年11月15日 12:00:00"
        var fingerprints = Set<String>(), hashes = Set<String>()
        for ending in ["\r\n", "\n", "\r"] {
            for bom in ["", "\u{feff}"] {
                let body = "\(stamp),支出,12.34,餐饮,,现金,,\"甲\(ending)乙\"\"丙\u{feff}\",CNY,"
                let bytes = Data((bom + header + ending + body).utf8)
                let strict = await store.previewCSVImport(data: bytes, fileName: "test.csv")
                let review = await store.reviewImport(data: bytes, fileName: "test.csv", isWechat: false)
                #expect(strict.canCommit && review.canSubmitReview)
                hashes.insert(strict.sourceHash)
                for preview in [strict, review] {
                    #expect(preview.rows.count == 1)
                    let record = try #require(preview.stagedEntries.first)
                    #expect(record.note == "甲\n乙\"丙\u{feff}")
                    fingerprints.insert(LedgerCSVImport.entryFingerprint(record))
                }
                let payment = "2026-11-15 12:00:00,餐饮,\"甲\(ending)乙\u{feff}\",商品,支出,¥12.34,现金,支付成功,1234567890123456789012346901"
                let data = Data((bom + "说明\r" + wx + ending + payment).utf8)
                let a = await store.previewWechatImportForCommit(data: data, fileName: "wx.csv")
                let b = await store.reviewImport(data: data, fileName: "wx.csv", isWechat: true)
                #expect(a.rows.map(\.note) == ["甲\n乙\u{feff}"] && a.rows.map(\.note) == b.rows.map(\.note))
                #expect(a.rows.first?.rowNumber == 3 && b.rows.first?.rowNumber == 3)
            }
        }
        #expect(hashes.count == 6 && fingerprints.count == 1)
        #expect(LedgerWechatFile.normalizedCSV("\u{feff}\u{feff}甲\r\n乙\r丙") == "\u{feff}甲\n乙\n丙")
        let bad = Data((header + "\r" + stamp + ",转账,1,,,现金,现金,测试,CNY,").utf8)
        let strict = await store.previewCSVImport(data: bad, fileName: "bad.csv")
        let review = await store.reviewImport(data: bad, fileName: "bad.csv", isWechat: false)
        #expect(!strict.canCommit && !review.canSubmitReview)
        #expect(strict.rows.first?.errors.contains("转出与转入账户须不同。") == true)
        #expect(store.entries.isEmpty)
    }

    @Test func chartAndBudgetRemovalDistinguishExplicitZero() throws {
        defer { cleanup() }
        #expect(LedgerAssetMetric.allCases.map(\.chartTitle) == ["净资产趋势图", "总资产趋势图", "总负债趋势图"])
        let store = try open()
        let id = try #require(store.categories.first { $0.kind == .expense }?.id)
        #expect(store.setCategoryBudget(categoryID: id, amountText: "0") == nil)
        #expect(store.activeBook?.categoryBudgets?.first?.amountMinor == 0)
        #expect(store.setCategoryBudget(categoryID: id, amountText: "") == nil)
        #expect(store.activeBook?.categoryBudgets == nil)
        for cycle: LedgerBudgetCycle in [.week, .month, .year] {
            #expect(store.setBudget(amountText: "0", cycle: cycle, for: date, categoryID: id) == nil)
            #expect(store.categoryBudgetAmount(id, cycle: cycle, for: date) == 0)
            #expect(store.setBudget(amountText: "", cycle: cycle, for: date, categoryID: id) == nil)
            #expect(store.categoryBudgetAmount(id, cycle: cycle, for: date) == nil)
        }
        let reloaded = try open()
        #expect(reloaded.activeBook?.periodBudgets?.allSatisfy { $0.categories.isEmpty } == true)
        #expect(reloaded.entries.isEmpty)
    }

    @Test func claimCleanupProtectsUsersAndReferences() throws {
        defer { cleanup() }
        let store = try open { doc in
            doc.categories.append(LedgerCategory(bookID: doc.books[0].id, name: "报销收入", kind: .income))
        }
        let entry = try add(store, amount: "10", pending: true)
        #expect(store.applyReplicaBatchReimbursement(expenseIDs: [entry.id], accountID: nil,
            date: date, amountText: "9", remainderPolicy: .closeRemainder) == nil)
        let book = try #require(store.activeBookID)
        let system = try #require(store.categories.first { $0.isReimbursementSystemCategory == true })
        #expect(store.unusedSystemCategories(in: store.searchDocument, bookID: book).isEmpty)
        var copy = store.searchDocument
        copy.entries = []
        let sample = LedgerEntry(date: date, kind: system.kind, amountMinor: 1, category: system.name,
                                 note: "", bookID: book, categoryID: system.id)
        store.savedRecordTemplates = [.init(bookID: book, name: "受保护", source: sample)]
        #expect(!store.unusedSystemCategories(in: copy, bookID: book).contains(system.id))
        store.savedRecordTemplates = []
        store.savedFilters = [.init(bookID: book, name: "受保护", categoryID: system.id)]
        #expect(!store.unusedSystemCategories(in: copy, bookID: book).contains(system.id))
        store.savedFilters = []
        #expect(store.unusedSystemCategories(in: copy, bookID: book).contains(system.id))
        let balance = store.balanceMinor(for: store.accounts[0].id)
        #expect(store.cancelReplicaReimbursement(expenseIDs: [entry.id]) == nil)
        let reloaded = try open()
        #expect(!reloaded.categories.contains { $0.isReimbursementSystemCategory == true })
        #expect(reloaded.categories.contains { $0.name == "报销收入" && $0.isOrdinaryEntryCategory })
        #expect(reloaded.unusedSystemCategories(in: reloaded.searchDocument, bookID: book).isEmpty)
        #expect(reloaded.balanceMinor(for: store.accounts[0].id) == balance)
    }

    @Test func attachmentsOnlyUnlinkAfterLastCommittedReference() throws {
        defer { cleanup() }
        let shared = "attachments/" + UUID().uuidString + ".png"
        let alias = "attachments/" + UUID().uuidString + ".png"
        let legacy = "attachments/legacy.png"
        let store = try open { doc in
            for (index, book) in doc.books.enumerated() {
                doc.entries.append(LedgerEntry(date: date, kind: .expense, amountMinor: 100,
                    accountID: doc.accounts[2 * index].id, category: "餐饮", note: "", bookID: book.id,
                    categoryID: doc.categories[2 * index].id, attachmentPaths: index == 0 ? [shared, alias, legacy] : [shared]))
            }
        }
        let manager = FileManager.default
        try manager.createDirectory(at: directory.appendingPathComponent("attachments"), withIntermediateDirectories: true)
        let backup = directory.appendingPathComponent("backups/sample.png")
        try manager.createDirectory(at: backup.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = Data("synthetic".utf8)
        for path in [directory.appendingPathComponent(shared), directory.appendingPathComponent(legacy), backup] {
            try data.write(to: path)
        }
        try manager.createSymbolicLink(at: directory.appendingPathComponent(alias), withDestinationURL: backup)
        let stale = try open()
        let original = store.entries[0]
        #expect(store.replaceImages(for: original.id, with: []) == nil)
        #expect(manager.fileExists(atPath: directory.appendingPathComponent(shared).path))
        #expect(manager.fileExists(atPath: directory.appendingPathComponent(legacy).path))
        #expect(try manager.destinationOfSymbolicLink(atPath: directory.appendingPathComponent(alias).path) == backup.path)
        #expect(try Data(contentsOf: backup) == data)
        let other = try #require(store.books.first { $0.id != original.bookID }?.id)
        store.selectBook(other)
        let last = store.entries[0]
        #expect(stale.replaceImages(for: original.id, with: []) != nil)
        #expect(manager.fileExists(atPath: directory.appendingPathComponent(shared).path))
        let balance = store.balanceMinor(for: store.accounts[0].id)
        #expect(store.replaceImages(for: last.id, with: []) == nil)
        #expect(!manager.fileExists(atPath: directory.appendingPathComponent(shared).path))
        #expect(store.replaceImages(for: last.id, with: []) == nil)
        #expect(store.balanceMinor(for: store.accounts[0].id) == balance)
    }
}
