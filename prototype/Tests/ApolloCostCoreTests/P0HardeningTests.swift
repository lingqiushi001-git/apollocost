import Foundation
import Testing
@testable import ApolloCostCore

@MainActor
@Suite("P0 止血加固回归验证（ACT-B1/B2/B5/B6/B7）")
struct P0HardeningTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("P0Hardening-\(UUID().uuidString)")
    private var ledgerURL: URL { root.appendingPathComponent("ledger.json") }
    private func cleanup() { try? FileManager.default.removeItem(at: root) }

    private func ok(_ error: String?) throws {
        try #require(error == nil, "\(error ?? "")")
    }

    @Test func actB1LivePersistenceSnapshotDetectsExternalChangeAndLockedUpgradeBackup() throws {
        defer { cleanup() }
        let book = LedgerBook(name: "主账本")
        let cash = LedgerAccount(name: "现金", openingBalanceMinor: 10_000, bookID: book.id, kind: .cash)
        let storeA = try LedgerStartup.openLocalStore(at: ledgerURL) {
            LedgerDocument(books: [book], accounts: [cash], categories: [], tags: [], entries: [])
        }
        let snapshotBooks = try storeA.withCurrentPersistenceSnapshot { $0.books.map(\.name) }
        #expect(snapshotBooks == ["主账本"])

        let storeB = try LedgerStartup.openLocalStore(at: ledgerURL)
        try ok(storeB.updateBook(book.id, name: "已更新账本", symbolName: "book", colorHex: "#2E7D32"))

        var detectedExternalChange = false
        do {
            _ = try storeA.withCurrentPersistenceSnapshot { $0.books }
        } catch {
            detectedExternalChange = true
        }
        #expect(detectedExternalChange)

        guard let prefs = storeB.preferences as? LedgerFilePreferences else {
            Issue.record("Expected LedgerFilePreferences")
            return
        }
        let (prefSnapshot, token) = try prefs.checkedSnapshotAndRevisionToken()
        #expect(prefSnapshot.version == LedgerLocalPreferenceSnapshot.currentVersion)
        try storeB.withCurrentPersistenceSnapshot { _ in
            try prefs.verifyRevisionTokenUnderDirectoryLock(token)
        }
    }

    @Test func actB2RecordPreferencesPersistAssetsPaletteAndBalanceColorWithoutDefaultsBypass() throws {
        defer { cleanup() }
        let book = LedgerBook(name: "偏好测试账本")
        let cash = LedgerAccount(name: "现金", openingBalanceMinor: 20_000, bookID: book.id, kind: .cash)
        let store = try LedgerStartup.openLocalStore(at: ledgerURL) {
            LedgerDocument(books: [book], accounts: [cash], categories: [], tags: [], entries: [])
        }
        try ok(store.updateRecordPreferences {
            $0.hidesAssetAmounts = true
            $0.iosPaletteID = "cobalt"
            $0.statisticsColorsBalance = false
        })

        let reopened = try LedgerStartup.openLocalStore(at: ledgerURL)
        #expect(reopened.recordPreferencesSnapshot.hidesAssetAmounts == true)
        #expect(reopened.recordPreferencesSnapshot.iosPaletteID == "cobalt")
        #expect(reopened.recordPreferencesSnapshot.statisticsColorsBalance == false)

        var invalid = LedgerLocalPreferenceSnapshot.captureDefaultForTest()
        invalid.recordPreferences.iosPaletteID = "invalid-palette"
        #expect(throws: Error.self) {
            _ = try invalid.encoded()
        }
    }

    @Test func actB5TimezoneIndependentPersistedRefundDateAndDocumentDecode() throws {
        let source = Date(timeIntervalSince1970: 1_770_050_000)
        #expect(LedgerSplitGroup.isValidPersistedRefundDate(refundDate: source, sourceDate: source))
        #expect(LedgerSplitGroup.isValidPersistedRefundDate(refundDate: source.addingTimeInterval(-3_600), sourceDate: source))
        #expect(!LedgerSplitGroup.isValidPersistedRefundDate(refundDate: source.addingTimeInterval(-86_400), sourceDate: source))
        #expect(!LedgerSplitGroup.isValidPersistedRefundDate(refundDate: source.addingTimeInterval(-90_000), sourceDate: source))

        let book = LedgerBook(name: "跨时区")
        let cash = LedgerAccount(name: "现金", openingBalanceMinor: 50_000, bookID: book.id, kind: .cash)
        let bank = LedgerAccount(name: "银行卡", openingBalanceMinor: 50_000, bookID: book.id, kind: .bank)
        let groupID = UUID()
        var m0 = LedgerEntry(date: source, kind: .expense, amountMinor: 6_000, accountID: cash.id, category: "餐饮", note: "", bookID: book.id)
        m0.splitGroupID = groupID
        m0.splitLineIndex = 0
        var m1 = LedgerEntry(date: source, kind: .expense, amountMinor: 4_000, accountID: bank.id, category: "餐饮", note: "", bookID: book.id)
        m1.splitGroupID = groupID
        m1.splitLineIndex = 1
        let refund = LedgerEntry(date: source.addingTimeInterval(-1_800), kind: .refund, amountMinor: 1_000, accountID: cash.id, sourceExpenseID: m0.id, category: "消费退款", note: "", bookID: book.id)

        let doc = LedgerDocument(books: [book], accounts: [cash, bank], categories: [], tags: [], entries: [m0, m1, refund])
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let encoded = try encoder.encode(doc)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(LedgerDocument.self, from: encoded)
        #expect(decoded.entries.count == 3)
    }

    @Test func actB6SplitGroupConfirmationGateAndForeignTransferCalculations() throws {
        defer { cleanup() }
        let book = LedgerBook(name: "Mac 门禁")
        let category = LedgerCategory(bookID: book.id, name: "餐饮", kind: .expense)
        var cash = LedgerAccount(name: "现金", openingBalanceMinor: 100_000, bookID: book.id, kind: .cash)
        var bank = LedgerAccount(name: "银行卡", openingBalanceMinor: 100_000, bookID: book.id, kind: .bank)
        var usd = LedgerAccount(name: "美元钱包", openingBalanceMinor: 10_000, bookID: book.id, kind: .cash, currencyCode: "USD")
        usd.assetValuationRate = "7.20"
        let store = try LedgerStartup.openLocalStore(at: ledgerURL) {
            LedgerDocument(books: [book], accounts: [cash, bank, usd], categories: [category], tags: [], entries: [])
        }
        cash = store.accounts[0]
        bank = store.accounts[1]
        usd = store.accounts[2]

        let splitDraft = store.makeDraft(kind: .expense)
        let day = Date(timeIntervalSince1970: 1_770_000_000)
        splitDraft.date = day
        splitDraft.selectCategory(category)
        splitDraft.isReimbursable = true
        let initialLines = [
            EntrySplitDraft(accountID: cash.id, amountText: "60"),
            EntrySplitDraft(accountID: bank.id, amountText: "40")
        ]
        try ok(splitDraft.applySplitPayment(initialLines, total: 10_000))
        try ok(store.save(splitDraft))

        let member0BeforeClaim = try #require(store.entries.first { $0.splitLineIndex == 0 })
        let selection = try #require(store.captureReimbursementSelection(expenseIDs: [member0BeforeClaim.id], completed: false))
        try ok(store.registerReimbursement(confirming: selection, amountText: "50", accountID: bank.id,
                                           date: day.addingTimeInterval(60), note: "", remainderPolicy: .closeRemainder))

        let member0 = try #require(store.entries.first { $0.id == member0BeforeClaim.id })
        var editedLines = store.makeDraft(kind: .expense, editing: member0.id).splitLines
        editedLines[0].amountText = "40"
        #expect(store.splitPaymentEditPreview(editedLines, total: 8_000, confirming: member0BeforeClaim) == nil)
        #expect(store.splitPaymentEditPreview(editedLines, total: 8_000, confirming: member0) != nil)
        #expect(store.updateSplitPayment(editedLines, total: 8_000, confirming: member0) != nil)
        let preview = try #require(store.splitPaymentEditPreview(editedLines, total: 8_000, confirming: member0))
        try ok(store.updateSplitPayment(editedLines, total: 8_000, confirming: member0, preview: preview))

        // Foreign expense & cross-currency refund calculation support (R04).
        let foreignDraft = store.makeDraft(kind: .expense)
        foreignDraft.date = day.addingTimeInterval(120)
        foreignDraft.accountID = usd.id
        foreignDraft.currencyCode = "USD"
        foreignDraft.exchangeRate = "7.20"
        foreignDraft.amountText = "10"
        foreignDraft.selectCategory(category)
        try ok(store.save(foreignDraft))

        let foreignExpense = try #require(store.entries.first { $0.currencyCode == "USD" && $0.kind == .expense })
        let expenseCalc = try #require(LedgerTransferCalculation(foreignExpense, accountID: usd.id, currency: "USD"))
        #expect(expenseCalc.accountChange == -1_000)
        #expect(expenseCalc.formula.contains("7.20"))

        try ok(store.recordRefund(confirming: foreignExpense, amountText: "36", currencyCode: "CNY",
                                  accountID: cash.id, date: day.addingTimeInterval(180), note: "CNY 退 USD"))
        let crossRefund = try #require(store.entries.first { $0.kind == .refund && $0.crossCurrencyRefund != nil })
        let refundCalc = try #require(LedgerTransferCalculation(crossRefund, accountID: cash.id, currency: "CNY"))
        #expect(refundCalc.accountChange == 3_600)
    }

    @Test func actB7OverflowSafeMoneyAndTransitiveExportClosure() throws {
        #expect(Money.safeSubtract(Int64.min, 1) == nil)
        #expect(Money.saturatedSubtract(Int64.min, 100) == Int64.min)
        #expect(Money.safeSum([Int64.max, 1]) == nil)
        #expect(Money.saturatedSum([Int64.max, 100]) == Int64.max)

        let book = LedgerBook(name: "闭包导出")
        let cash = LedgerAccount(name: "现金", openingBalanceMinor: 50_000, bookID: book.id, kind: .cash)
        let bank = LedgerAccount(name: "银行卡", openingBalanceMinor: 50_000, bookID: book.id, kind: .bank)
        let t = Date(timeIntervalSince1970: 1_770_000_000)
        let gID = UUID()
        var s0 = LedgerEntry(date: t, kind: .expense, amountMinor: 5_000, accountID: cash.id, category: "餐饮", note: "", bookID: book.id)
        s0.splitGroupID = gID; s0.splitLineIndex = 0; s0.isReimbursable = true
        var s1 = LedgerEntry(date: t, kind: .expense, amountMinor: 5_000, accountID: bank.id, category: "餐饮", note: "", bookID: book.id)
        s1.splitGroupID = gID; s1.splitLineIndex = 1; s1.isReimbursable = true
        var plain = LedgerEntry(date: t, kind: .expense, amountMinor: 2_000, accountID: cash.id, category: "交通", note: "", bookID: book.id)
        plain.isReimbursable = true
        var receipt = LedgerEntry(date: t.addingTimeInterval(10), kind: .income, amountMinor: 7_000, accountID: bank.id, sourceExpenseID: s1.id, category: "报销入账", note: "", bookID: book.id)
        receipt.reimbursementAllocations = [s1.id.uuidString: 5_000, plain.id.uuidString: 2_000]
        let plainRefund = LedgerEntry(date: t.addingTimeInterval(20), kind: .refund, amountMinor: 500, accountID: cash.id, sourceExpenseID: plain.id, category: "消费退款", note: "", bookID: book.id)
        let unrelated = LedgerEntry(date: t.addingTimeInterval(30), kind: .expense, amountMinor: 999, accountID: cash.id, category: "日常", note: "", bookID: book.id)

        let doc = LedgerDocument(books: [book], accounts: [cash, bank], categories: [], tags: [], entries: [s0, s1, plain, receipt, plainRefund, unrelated])
        let scoped = doc.scopedForExport(bookID: book.id, interval: nil, entryID: s0.id)
        let scopedIDs = Set(scoped.entries.map(\.id))
        #expect(scopedIDs == Set([s0.id, s1.id, receipt.id, plain.id, plainRefund.id]))
        #expect(!scopedIDs.contains(unrelated.id))
    }
}

private extension LedgerLocalPreferenceSnapshot {
    static func captureDefaultForTest() -> LedgerLocalPreferenceSnapshot {
        (try? LedgerLocalPreferenceSnapshot.capture(readValue: { _ in nil }))!
    }
}
