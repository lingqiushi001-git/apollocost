import Foundation
import Testing
@testable import ApolloCostCore

@MainActor
@Suite("P1 加固与五项拍板回归验证（ACT-M1/M2/M3/M4/M6/M8 + Decision 5）")
struct P1HardeningTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("P1Hardening-\(UUID().uuidString)")
    private var ledgerURL: URL { root.appendingPathComponent("ledger.json") }
    private func cleanup() { try? FileManager.default.removeItem(at: root) }

    private func ok(_ error: String?) throws {
        try #require(error == nil, "\(error ?? "")")
    }

    @Test func decision5ReverseRateCalculationCachedUpdateAndTransfers() throws {
        defer { cleanup() }
        let book = LedgerBook(name: "跨币互转账本")
        let cny = LedgerAccount(name: "人民币现金", openingBalanceMinor: 500_000, bookID: book.id, kind: .cash, currencyCode: "CNY")
        var usd = LedgerAccount(name: "美元现金", openingBalanceMinor: 0, bookID: book.id, kind: .cash, currencyCode: "USD")
        usd.assetValuationRate = "7.20"
        usd.openingCurrencyCode = "USD"
        var hkd = LedgerAccount(name: "港币现金", openingBalanceMinor: 100_000, bookID: book.id, kind: .cash, currencyCode: "HKD")
        hkd.assetValuationRate = "0.92"
        hkd.openingCurrencyCode = "HKD"
        var gbp = LedgerAccount(name: "英镑现金", openingBalanceMinor: 0, bookID: book.id, kind: .cash, currencyCode: "GBP")
        gbp.assetValuationRate = "9.10"
        gbp.openingCurrencyCode = "GBP"
        let credit = LedgerAccount(name: "人民币信用卡", openingBalanceMinor: 0, bookID: book.id, kind: .credit, currencyCode: "CNY")

        let store = try LedgerStartup.openLocalStore(at: ledgerURL) {
            LedgerDocument(books: [book], accounts: [cny, usd, hkd, gbp, credit], categories: [], tags: [], entries: [])
        }

        // Exact rate and reverse-derived base quote
        let exact = try #require(LedgerCurrency.exactRate(original: 10_000, converted: 1_380))
        #expect(LedgerCurrency.convert(10_000, rate: exact) == 1_380)
        let derived = try #require(LedgerCurrency.baseRateToCNY(
            fromCurrency: "CNY", toCurrency: "USD", sourceMinor: 10_000, targetMinor: 1_380, sourceBaseRate: nil
        ))
        #expect(derived.currencyCode == "USD")
        #expect(LedgerCurrency.isValidCustomRate(derived.rateToCNY, for: "USD"))

        // Persist updated cached reference rate and reload
        try ok(store.updateCachedCurrencyRate(derived.rateToCNY, for: "USD"))
        #expect(store.cachedCurrencyRate("USD") == derived.rateToCNY)
        let reopened = try LedgerStartup.openLocalStore(at: ledgerURL) {
            fatalError("unexpected reseed")
        }
        #expect(reopened.cachedCurrencyRate("USD") == derived.rateToCNY)

        // CNY -> USD transfer with reverse-calculated destination rate
        let preview = try #require(LedgerIOSQuickRecordPolicy.transferPreview(
            fromCurrency: "CNY",
            toCurrency: "USD",
            draftCurrencyCode: "CNY",
            draftExchangeRate: nil,
            draftTransferDestinationRate: exact,
            inputMinor: 10_000,
            cachedRate: { store.cachedCurrencyRate($0) },
            moneyDisplay: LedgerMoneyDisplayOptions()
        ))
        #expect(!preview.isMissingRate)
        #expect(preview.summary.contains("13.80"))

        let draft = store.makeDraft(kind: .transfer)
        draft.fromAccountID = cny.id
        draft.toAccountID = usd.id
        draft.currencyCode = "CNY"
        draft.exchangeRate = nil
        draft.transferDestinationRate = exact
        draft.amountText = "100"
        try ok(store.save(draft))
        let savedCNYToUSD = try #require(store.entries.last(where: { $0.fromAccountID == cny.id && $0.toAccountID == usd.id }))
        #expect(savedCNYToUSD.foreignTransfer?.destinationAmountMinor == 1_380)
        #expect(savedCNYToUSD.foreignTransfer?.destinationRate == exact)

        // HKD -> CNY credit card repayment priced in CNY with custom sourceRate
        let hkdRate = try #require(LedgerCurrency.exactRate(original: 9_200, converted: 10_000))
        let creditDraft = store.makeDraft(kind: .transfer)
        creditDraft.fromAccountID = hkd.id
        creditDraft.toAccountID = credit.id
        creditDraft.currencyCode = "CNY"
        creditDraft.exchangeRate = nil
        creditDraft.transferSourceRate = hkdRate
        creditDraft.amountText = "92"
        try ok(store.save(creditDraft))
        let savedCredit = try #require(store.entries.last(where: { $0.fromAccountID == hkd.id && $0.toAccountID == credit.id }))
        #expect(savedCredit.foreignTransfer?.hasSourceSnapshot == true)
        #expect(savedCredit.foreignTransfer?.sourceAmountMinor == 10_000)

        // HKD -> GBP foreign cash pair with custom destination rate
        let gbpRate = try #require(LedgerCurrency.exactRate(original: 10_000, converted: 1_010))
        let fxDraft = store.makeDraft(kind: .transfer)
        fxDraft.fromAccountID = hkd.id
        fxDraft.toAccountID = gbp.id
        fxDraft.currencyCode = "HKD"
        fxDraft.exchangeRate = "0.92"
        fxDraft.transferDestinationRate = gbpRate
        fxDraft.amountText = "100"
        try ok(store.save(fxDraft))
        let savedFX = try #require(store.entries.last(where: { $0.fromAccountID == hkd.id && $0.toAccountID == gbp.id }))
        #expect(savedFX.foreignTransfer?.destinationAmountMinor == 1_010)
        #expect(savedFX.foreignTransfer?.destinationRate == gbpRate)
    }

    @Test func actM1DeleteBookCleansImportHistoryAndScreenshotReceipts() async throws {
        defer { cleanup() }
        let primary = LedgerBook(name: "主账本", sortOrder: 0)
        let secondary = LedgerBook(name: "待删账本", sortOrder: 1)
        let pAccount = LedgerAccount(name: "现金", openingBalanceMinor: 10_000, bookID: primary.id, kind: .cash)
        let sAccountA = LedgerAccount(name: "卡A", openingBalanceMinor: 10_000, bookID: secondary.id, kind: .bank)
        let sCategory = LedgerCategory(bookID: secondary.id, name: "餐饮", kind: .expense)
        let receipt = LedgerScreenshotImportReceipt(
            imageHash: String(repeating: "a", count: 64),
            recognitionHash: String(repeating: "b", count: 64),
            bookID: secondary.id,
            rowCount: 1,
            confirmedRows: [0]
        )
        var doc = LedgerDocument(
            schemaVersion: LedgerDocument.currentSchemaVersion,
            books: [primary, secondary],
            accounts: [pAccount, sAccountA],
            categories: [sCategory],
            tags: [],
            entries: []
        )
        doc.screenshotImportReceipts = [receipt]
        doc.importHistory = []
        let store = try LedgerStartup.openLocalStore(at: ledgerURL) { doc }
        store.selectBook(secondary.id)
        let csv = Data("日期,类型,金额,一级分类,二级分类,账户1,账户2,备注,货币,标签\n2026年11月15日 12:00:00,支出,10,餐饮,,卡A,,午饭,CNY,\n".utf8)
        let preview = await store.reviewImport(data: csv, fileName: "sample.csv", isWechat: false)
        try #require(preview.canCommit)
        try ok(store.commitCSVImport(preview))
        let beforeSnapshot = try store.withCurrentPersistenceSnapshot { $0 }
        #expect(beforeSnapshot.importHistory?.contains(where: { $0.bookID == secondary.id }) == true)
        #expect(beforeSnapshot.screenshotImportReceipts?.contains(where: { $0.bookID == secondary.id }) == true)

        try ok(store.deleteBook(secondary.id))
        let reopened = try LedgerStartup.openLocalStore(at: ledgerURL) {
            fatalError("unexpected reseed")
        }
        #expect(reopened.books.map(\.id) == [primary.id])
        let afterSnapshot = try reopened.withCurrentPersistenceSnapshot { $0 }
        #expect((afterSnapshot.importHistory ?? []).isEmpty)
        #expect((afterSnapshot.screenshotImportReceipts ?? []).isEmpty)
    }

    @Test func actM2AndM8BackupRetentionPrunesOldLabelBackups() throws {
        defer { cleanup() }
        let book = LedgerBook(name: "测试账本")
        let cash = LedgerAccount(name: "现金", openingBalanceMinor: 1_000, bookID: book.id, kind: .cash)
        let store = try LedgerStartup.openLocalStore(at: ledgerURL) {
            LedgerDocument(books: [book], accounts: [cash], categories: [], tags: [], entries: [])
        }
        let dir = ledgerURL.deletingLastPathComponent()
        let migrateSentinel = dir.appendingPathComponent("ledger.before-migrate-v1.json")
        try Data("{}".utf8).write(to: migrateSentinel)

        for i in 1...23 {
            var doc = try store.withCurrentPersistenceSnapshot { $0 }
            doc.books[0].name = "账本-\(i)"
            try store.persistence.save(doc, backupLabel: "auto-check")
        }
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        let autoBackups = files.filter { $0.hasPrefix("ledger.auto-check-") && $0.hasSuffix(".json") }
        #expect(autoBackups.count == 20)
        #expect(files.contains("ledger.before-migrate-v1.json"))
    }

    @Test func actM3DailySummariesMatchExactStatistics() throws {
        defer { cleanup() }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let book = LedgerBook(name: "日汇总测试")
        let cash = LedgerAccount(name: "现金", openingBalanceMinor: 100_000, bookID: book.id, kind: .cash)
        let catExp = LedgerCategory(bookID: book.id, name: "三餐", kind: .expense)
        let catInc = LedgerCategory(bookID: book.id, name: "工资", kind: .income)
        let day1 = calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 12))!
        let day2 = calendar.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 12))!
        let expense = LedgerEntry(date: day1, kind: .expense, amountMinor: 5_000, accountID: cash.id,
                                  category: "三餐", note: "", bookID: book.id, categoryID: catExp.id)
        let refund = LedgerEntry(date: day2, kind: .refund, amountMinor: 6_500, accountID: cash.id,
                                 sourceExpenseID: expense.id, category: "退款", note: "", bookID: book.id)
        let salary = LedgerEntry(date: day2, kind: .income, amountMinor: 20_000, accountID: cash.id,
                                 category: "工资", note: "", bookID: book.id, categoryID: catInc.id)
        let store = try LedgerStartup.openLocalStore(at: ledgerURL) {
            LedgerDocument(books: [book], accounts: [cash], categories: [catExp, catInc], tags: [], entries: [expense, refund, salary])
        }
        let interval = try #require(calendar.dateInterval(of: .month, for: day1))
        let summaries = store.dailyIncomeExpenseSummaries(in: interval, calendar: calendar)
        let totalIncome = summaries.reduce(Int64(0)) { $0 + $1.income }
        let totalExpense = summaries.reduce(Int64(0)) { $0 + $1.expense }
        let expected = store.incomeExpenseStatistics(from: interval.start, to: interval.end, calendar: calendar)
        #expect(totalIncome == expected.income)
        #expect(totalExpense == expected.expense)
    }

    @Test func actM4AuthorizeDefaultRecurringAndSilentPosting() throws {
        defer { cleanup() }
        let book = LedgerBook(name: "默认自动补记测试")
        let cash = LedgerAccount(name: "现金", openingBalanceMinor: 10_000, bookID: book.id, kind: .cash, openingBalanceDate: .distantPast)
        let cat = LedgerCategory(bookID: book.id, name: "订阅", kind: .expense)
        let november = ISO8601DateFormatter().date(from: "2026-11-01T00:00:00+14:00")!
        let now = ISO8601DateFormatter().date(from: "2026-11-02T09:00:00+08:00")!
        let store = try LedgerStartup.openLocalStore(at: ledgerURL) {
            LedgerDocument(schemaVersion: LedgerDocument.currentSchemaVersion, books: [book], accounts: [cash], categories: [cat], tags: [], entries: [])
        }
        let draft = LedgerRecurringPlanDraft(
            bookID: book.id,
            name: "视频会员",
            accountID: cash.id,
            categoryID: cat.id,
            amountMinor: 1_500,
            startAt: november,
            totalOccurrences: 1,
            timeZoneIdentifier: "Pacific/Kiritimati"
        )
        try ok(store.createRecurringPlan(draft, now: november))
        try ok(store.authorizeDefaultAutomaticRecurringIfUnset())
        #expect(store.automaticallyExecutingRecurringBooks.contains(book.id))
        let posted = store.runDueRecurringPlans(now: now)
        #expect(posted == 1)
        #expect(store.recurringFailures.isEmpty)
        #expect(!store.recurringLimitReached)
    }
}
