import Foundation
import Testing
@testable import ApolloCostCore

@MainActor
@Suite("iOS 1.0 IA 重塑第 4 站（R11 净额对照、报销合计与 R05/R06/R07、全额退款建议与 R03、R15/R09 与偏好回环）")
struct IOSStation4StatsAndClosedLoopsTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("IOSStation4-\(UUID().uuidString)")
    private var ledgerURL: URL { root.appendingPathComponent("ledger.json") }
    private func cleanup() { try? FileManager.default.removeItem(at: root) }

    private func makeDate(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12, calendar: Calendar) -> Date {
        let components = DateComponents(calendar: calendar, year: year, month: month, day: day, hour: hour)
        return calendar.date(from: components)!
    }

    @Test func r11CategoryNetBreakdownAndContributionSubtitle() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!

        let book = LedgerBook(name: "R11 分类净额测试")
        let cash = LedgerAccount(name: "现金", openingBalanceMinor: 500_000, bookID: book.id, kind: .cash)
        let dining = LedgerCategory(bookID: book.id, name: "餐饮", kind: .expense)
        let date = makeDate(2026, 7, 10, calendar: calendar)
        let expense = LedgerEntry(
            date: date,
            kind: .expense,
            amountMinor: 12_000,
            accountID: cash.id,
            category: "餐饮",
            note: "聚餐",
            bookID: book.id,
            categoryID: dining.id,
            discountMinor: 1_000,
            discountAccountID: cash.id
        )
        let partialRefund = LedgerEntry(
            date: makeDate(2026, 7, 11, calendar: calendar),
            kind: .refund,
            amountMinor: 3_000,
            accountID: cash.id,
            sourceExpenseID: expense.id,
            category: "餐饮",
            note: "部分退款",
            bookID: book.id,
            categoryID: dining.id
        )
        let doc = LedgerDocument(books: [book], accounts: [cash], categories: [dining], tags: [], entries: [expense, partialRefund])
        let period = DateInterval(start: makeDate(2026, 7, 1, hour: 0, calendar: calendar),
                                  end: makeDate(2026, 8, 1, hour: 0, calendar: calendar))
        let snapshot = LedgerStatisticsEngine.snapshot(document: doc, scope: LedgerSearchFilter(bookIDs: [book.id]),
                                                       period: period, groupsParents: true, calendar: calendar)
        let category = snapshot?.expenseCategories.first { $0.categoryID == dining.id }
        #expect(category?.amount == 8_000)
        #expect(category?.netBreakdown == LedgerCategoryNetBreakdown(
            netMinor: 8_000,
            originalMinor: 12_000,
            refundedMinor: 3_000,
            discountMinor: 1_000
        ))
        #expect(category?.netBreakdown.hasRefundOffset == true)
        #expect(category?.netBreakdown.hasAdjustment == true)

        let customMoney = LedgerMoneyDisplayOptions(minimumFractionDigits: 0, usesGroupingSeparator: false, showsDirectionSigns: true)
        let contribution = LedgerCategoryContribution.expense(expense, in: doc.entries)
        let display = contribution?.display(title: "餐饮", income: false, money: customMoney)
        #expect(display?.amount == "-¥80")
        #expect(display?.subtitle == "原 ¥120 · 优惠 ¥10 · 已退 ¥30")
    }

    @Test func reimbursementManagementTotalAndR05R06R07Invariants() throws {
        defer { cleanup() }

        let now = Date(timeIntervalSince1970: 1_785_000_000)
        let mainBook = LedgerBook(name: "主账本")
        let sideBook = LedgerBook(name: "差旅账本")
        let card = LedgerAccount(name: "储蓄卡", openingBalanceMinor: 500_000, bookID: mainBook.id, kind: .bank)
        let cash = LedgerAccount(name: "现金", openingBalanceMinor: 100_000, bookID: mainBook.id, kind: .cash)
        let sideCard = LedgerAccount(name: "差旅卡", openingBalanceMinor: 200_000, bookID: sideBook.id, kind: .bank)

        // 普通待报 100（全额待报）
        let pendingOrdinary = LedgerEntry(
            date: now,
            kind: .expense,
            amountMinor: 10_000,
            accountID: card.id,
            category: "办公",
            note: "文具",
            bookID: mainBook.id,
            isReimbursable: true,
            reimbursementStatus: .pending
        )
        // 已报销结清 80（附带真实报销入账凭证）
        let completedEntry = LedgerEntry(
            date: now.addingTimeInterval(120),
            kind: .expense,
            amountMinor: 8_000,
            accountID: card.id,
            category: "差旅",
            note: "高铁",
            bookID: mainBook.id,
            isReimbursable: true,
            reimbursementStatus: .pending
        )
        // R07 跨账本待报 120
        let crossBookPending = LedgerEntry(
            date: now.addingTimeInterval(180),
            kind: .expense,
            amountMinor: 12_000,
            accountID: sideCard.id,
            category: "住宿",
            note: "酒店",
            bookID: sideBook.id,
            isReimbursable: true,
            reimbursementStatus: .pending
        )

        let seedDoc = LedgerDocument(books: [mainBook, sideBook], accounts: [card, cash, sideCard], categories: [], tags: [],
                                     entries: [pendingOrdinary, completedEntry, crossBookPending])
        let store = try LedgerStartup.openLocalStore(at: ledgerURL) { seedDoc }
        let splitDraft = store.makeDraft(kind: .expense, defaultAccountID: cash.id)
        splitDraft.date = now.addingTimeInterval(60)
        splitDraft.category = "交通"
        splitDraft.note = "打车组合"
        splitDraft.isReimbursable = true
        let splitErr = splitDraft.applySplitPayment([
            EntrySplitDraft(accountID: cash.id, amountText: "20", discountText: ""),
            EntrySplitDraft(accountID: card.id, amountText: "30", discountText: "")
        ], total: 5_000)
        #expect(splitErr == nil)
        #expect(store.save(splitDraft) == nil)
        let splitPendingA = store.entries.first { $0.splitGroupID != nil && $0.splitLineIndex == 0 }!

        if let completedSelection = store.captureReimbursementSelection(expenseIDs: [completedEntry.id], completed: false) {
            #expect(store.registerReimbursement(confirming: completedSelection, amountText: "80", accountID: card.id,
                                                date: now.addingTimeInterval(240), note: "报销到账",
                                                remainderPolicy: .closeRemainder) == nil)
        } else {
            Issue.record("预期可捕获已报销测试条目的选择快照")
        }

        let doc = store.searchDocument

        // 单账本范围不含跨账本条目
        let mainPending = LedgerReimbursementDisplayOptions.managementRows(in: doc, bookIDs: [mainBook.id], completed: false, query: "", showsHidden: false)
        #expect(mainPending.count == 3)
        #expect(LedgerReimbursementDisplayOptions.managementTotalMinor(for: mainPending, completed: false, in: doc.entries) == 15_000)

        let mainCompleted = LedgerReimbursementDisplayOptions.managementRows(in: doc, bookIDs: [mainBook.id], completed: true, query: "", showsHidden: false)
        #expect(mainCompleted.count == 1)
        #expect(LedgerReimbursementDisplayOptions.managementTotalMinor(for: mainCompleted, completed: true, in: doc.entries) == 8_000)

        // 跨账本只读范围合计正确
        let allPending = LedgerReimbursementDisplayOptions.managementRows(in: doc, bookIDs: [mainBook.id, sideBook.id], completed: false, query: "", showsHidden: false, includesArchivedBooks: true)
        #expect(allPending.count == 4)
        #expect(LedgerReimbursementDisplayOptions.managementTotalMinor(for: allPending, completed: false, in: doc.entries) == 27_000)

        // R05 批量短款分摊预览（等比例与 FIFO 合计等于实收）
        let selection = store.captureReimbursementSelection(expenseIDs: [pendingOrdinary.id, splitPendingA.id], completed: false)
        #expect(selection != nil)
        if let selection {
            let preview = store.previewReimbursementAllocations(selection: selection, amountText: "60")
            #expect(preview?.count == 2)
            #expect(preview?.reduce(Int64(0)) { $0 + $1.receivedMinor } == 6_000)
        }
    }

    @Test func suggestedFullRefundMinorCoversCNYForeignCrossCurrencyAndR03OverRefund() throws {
        defer { cleanup() }

        let now = Date(timeIntervalSince1970: 1_785_000_000)
        let book = LedgerBook(name: "退款建议测试")
        let cnyAccount = LedgerAccount(name: "人民币卡", openingBalanceMinor: 500_000, bookID: book.id, kind: .bank, currencyCode: "CNY")
        var usdAccount = LedgerAccount(name: "美元卡", openingBalanceMinor: 20_000, bookID: book.id, kind: .bank, currencyCode: "USD")
        usdAccount.assetValuationRate = "7.25"

        let cnyExpense = LedgerEntry(date: now, kind: .expense, amountMinor: 10_000, accountID: cnyAccount.id, category: "购物", note: "衬衫", bookID: book.id)
        let usdExpense = LedgerEntry(date: now, kind: .expense, amountMinor: 14_500, accountID: usdAccount.id, category: "海淘", note: "书", bookID: book.id, currencyCode: "USD", exchangeRate: "7.25", originalAmountMinor: 2_000)
        let bigCNYExpense = LedgerEntry(date: now, kind: .expense, amountMinor: 72_500, accountID: cnyAccount.id, category: "旅游", note: "机票", bookID: book.id)

        let store = try LedgerStartup.openLocalStore(at: ledgerURL) {
            LedgerDocument(books: [book], accounts: [cnyAccount, usdAccount], categories: [], tags: [],
                           entries: [cnyExpense, usdExpense, bigCNYExpense])
        }
        #expect(store.updateRecordPreferences {
            var rates = $0.customCurrencyRates ?? [:]
            rates["USD"] = "7.25"
            $0.customCurrencyRates = rates
        } == nil)
        #expect(store.recordRefund(confirming: cnyExpense, amountText: "30", currencyCode: "CNY", accountID: cnyAccount.id, date: now.addingTimeInterval(60), note: "退差价") == nil)
        #expect(store.recordRefund(confirming: usdExpense, amountText: "5", currencyCode: "USD", accountID: usdAccount.id, date: now.addingTimeInterval(60), note: "部分退") == nil)

        #expect(store.suggestedFullRefundMinor(for: cnyExpense.id, currencyCode: "CNY") == 7_000)
        #expect(store.suggestedFullRefundMinor(for: usdExpense.id, currencyCode: "USD") == 1_500)
        #expect(store.suggestedFullRefundMinor(for: bigCNYExpense.id, currencyCode: "USD") == 10_000)

        // R03 超额退款允许入账并生成超退收入
        let overRefundErr = store.recordRefund(confirming: cnyExpense, amountText: "85", currencyCode: "CNY", accountID: cnyAccount.id, date: now.addingTimeInterval(120), note: "超退")
        #expect(overRefundErr == nil)
        #expect(store.suggestedFullRefundMinor(for: cnyExpense.id, currencyCode: "CNY") == nil)
        let refundIncome = LedgerRefundIncome.portions(for: cnyExpense, in: store.entries).reduce(Int64(0)) { $0 + $1.amount }
        #expect(refundIncome == 1_500)
    }

    @Test func statisticsPreferencesR15ChartTitleAndR09ArchivedBookFilter() throws {
        defer { cleanup() }

        // R15: 资产趋势标题随指标同步
        #expect(LedgerAssetMetric.net.chartTitle == "净资产趋势图")
        #expect(LedgerAssetMetric.assets.chartTitle == "总资产趋势图")
        #expect(LedgerAssetMetric.debt.chartTitle == "总负债趋势图")

        let now = Date(timeIntervalSince1970: 1_785_000_000)
        let activeBook = LedgerBook(name: "活跃账本", isArchived: false)
        let archivedBook = LedgerBook(name: "已归档账本", isArchived: true)
        let activeCard = LedgerAccount(name: "活期卡", openingBalanceMinor: 50_000, bookID: activeBook.id, kind: .bank)
        let archivedCard = LedgerAccount(name: "旧卡", openingBalanceMinor: 20_000, bookID: archivedBook.id, kind: .bank)
        let activeEntry = LedgerEntry(date: now, kind: .expense, amountMinor: 1_000, accountID: activeCard.id, category: "餐饮", note: "午饭", bookID: activeBook.id)
        let archivedEntry = LedgerEntry(date: now, kind: .expense, amountMinor: 2_000, accountID: archivedCard.id, category: "餐饮", note: "旧账", bookID: archivedBook.id)

        let doc = LedgerDocument(books: [activeBook, archivedBook], accounts: [activeCard, archivedCard], categories: [], tags: [], entries: [activeEntry, archivedEntry])
        var includeArchived = LedgerSearchFilter()
        includeArchived.excludesArchivedBooks = false
        var excludeArchived = LedgerSearchFilter()
        excludeArchived.excludesArchivedBooks = true
        // R09: 默认包含已归档账本，开关开启时排除
        #expect(LedgerSearchEngine.filter(doc, using: includeArchived, asOf: now).count == 2)
        #expect(LedgerSearchEngine.filter(doc, using: excludeArchived, asOf: now).count == 1)

        let store = try LedgerStartup.openLocalStore(at: ledgerURL) { doc }
        let customOrder = LedgerStatisticsSection.moving(LedgerStatisticsSection.defaultOrder, id: LedgerStatisticsSection.categories.rawValue, by: -1)
        #expect(store.updateRecordPreferences {
            $0.showsNonConsumptionPeriods = true
            $0.statisticsColorsBalance = false
            $0.statisticsChartOrder = customOrder
        } == nil)

        let backupURL = root.appendingPathComponent("station4-backup.json")
        let restoredDir = root.appendingPathComponent("restored")
        #expect(store.exportBackup(to: backupURL) == nil)
        let prepared = try LedgerBackupRestore.prepare(backupURL)
        try LedgerBackupRestore.restoreCopy(prepared, to: restoredDir)
        let restoredStore = try LedgerStartup.openLocalStore(at: restoredDir.appendingPathComponent("ledger.json"))
        #expect(restoredStore.recordPreferencesSnapshot.showsNonConsumptionPeriods == true)
        #expect(restoredStore.recordPreferencesSnapshot.statisticsColorsBalance == false)
        #expect(restoredStore.recordPreferencesSnapshot.statisticsChartOrder == customOrder)
    }
}
