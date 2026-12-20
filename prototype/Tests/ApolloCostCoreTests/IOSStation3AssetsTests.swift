import Foundation
import Testing
@testable import ApolloCostCore

@MainActor
@Suite("iOS 1.0 IA 重塑第 3 站（资产首页摘要、信用卡行摘要、R04 汇率计算与 R08 归档恢复）")
struct IOSStation3AssetsTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("IOSStation3-\(UUID().uuidString)")
    private var ledgerURL: URL { root.appendingPathComponent("ledger.json") }
    private func cleanup() { try? FileManager.default.removeItem(at: root) }

    private func makeDate(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12, calendar: Calendar) -> Date {
        let components = DateComponents(calendar: calendar, year: year, month: month, day: day, hour: hour)
        return calendar.date(from: components)!
    }

    @Test func creditRowSummaryCoversBillingStatesAndDueSoon() throws {
        defer { cleanup() }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!

        let book = LedgerBook(name: "信用卡摘要测试账本")
        let cash = LedgerAccount(name: "现金", openingBalanceMinor: 200_000, bookID: book.id, kind: .cash)
        let unsetCard = LedgerAccount(name: "未设账单日卡", openingBalanceMinor: 0, bookID: book.id, kind: .credit)
        let billingCard = LedgerAccount(
            name: "招行信用卡",
            openingBalanceMinor: 0,
            bookID: book.id,
            kind: .credit,
            creditLimitMinor: 1_000_000,
            billingDay: 10,
            dueDay: 25
        )
        let chargeDate = makeDate(2026, 6, 5, calendar: calendar)
        let charge = LedgerEntry(
            date: chargeDate,
            kind: .expense,
            amountMinor: 50_000,
            accountID: billingCard.id,
            category: "餐饮",
            note: "",
            bookID: book.id
        )
        let store = try LedgerStartup.openLocalStore(at: ledgerURL) {
            LedgerDocument(books: [book], accounts: [cash, unsetCard, billingCard], categories: [], tags: [], entries: [charge])
        }

        // 非信用账户返回 nil
        #expect(store.creditRowSummary(for: cash.id, asOf: makeDate(2026, 6, 15, calendar: calendar), calendar: calendar) == nil)

        // 未设账单日的信用卡：无本期应还且不提醒临期
        let unsetSummary = store.creditRowSummary(for: unsetCard.id, asOf: makeDate(2026, 6, 15, calendar: calendar), calendar: calendar)
        #expect(unsetSummary != nil)
        #expect(unsetSummary?.statementOutstandingMinor == nil)
        #expect(unsetSummary?.isOverdueOrDueSoon == false)
        #expect(unsetSummary?.hasStatementDue == false)

        // 距还款日 10 天（6/15 -> 6/25）：应还 500，非临期
        let tenDaysOut = store.creditRowSummary(for: billingCard.id, asOf: makeDate(2026, 6, 15, calendar: calendar), calendar: calendar)
        #expect(tenDaysOut?.statementOutstandingMinor == 50_000)
        #expect(tenDaysOut?.hasStatementDue == true)
        #expect(tenDaysOut?.isOverdueOrDueSoon == false)
        if let due = tenDaysOut?.nextDueDate {
            let comps = calendar.dateComponents([.year, .month, .day], from: due)
            #expect(comps.year == 2026 && comps.month == 6 && comps.day == 25)
        } else {
            Issue.record("预期 nextDueDate 非空")
        }

        // 距还款日 2 天（6/23 -> 6/25，<= 3 天）：临期高亮
        let twoDaysOut = store.creditRowSummary(for: billingCard.id, asOf: makeDate(2026, 6, 23, calendar: calendar), calendar: calendar)
        #expect(twoDaysOut?.statementOutstandingMinor == 50_000)
        #expect(twoDaysOut?.isOverdueOrDueSoon == true)

        // 全额还款后距还款日 1 天（6/24）：应还为 0，临期标志关闭
        let repay = LedgerEntry(
            date: makeDate(2026, 6, 24, hour: 9, calendar: calendar),
            kind: .transfer,
            amountMinor: 50_000,
            fromAccountID: cash.id,
            toAccountID: billingCard.id,
            category: "信用卡还款",
            note: "",
            bookID: book.id
        )
        let paidURL = root.appendingPathComponent("paid").appendingPathComponent("ledger.json")
        let paidStore = try LedgerStartup.openLocalStore(at: paidURL) {
            LedgerDocument(books: [book], accounts: [cash, unsetCard, billingCard], categories: [], tags: [], entries: [charge, repay])
        }
        let paidSummary = paidStore.creditRowSummary(for: billingCard.id, asOf: makeDate(2026, 6, 24, hour: 12, calendar: calendar), calendar: calendar)
        #expect(paidSummary?.statementOutstandingMinor == 0)
        #expect(paidSummary?.hasStatementDue == false)
        #expect(paidSummary?.isOverdueOrDueSoon == false)
    }

    @Test func r04TransferCalculationCoversTransferForeignExpenseAndCrossCurrencyRefund() {
        let usdID = UUID()
        let cnyID = UUID()
        let now = Date(timeIntervalSince1970: 1_765_000_000)

        // 1. 跨币转账：USD -> CNY，100 USD -> 725 CNY（锁定 7.25）
        var transfer = LedgerEntry(
            date: now,
            kind: .transfer,
            amountMinor: 72_500,
            fromAccountID: usdID,
            toAccountID: cnyID,
            category: "转账",
            note: "",
            currencyCode: "USD",
            exchangeRate: "7.25",
            originalAmountMinor: 10_000
        )
        transfer.foreignTransfer = LedgerForeignTransfer(
            destinationCurrencyCode: "CNY",
            destinationAmountMinor: 72_500,
            destinationRate: "7.25"
        )
        let fromCalc = LedgerTransferCalculation(transfer, accountID: usdID, currency: "USD")
        #expect(fromCalc?.accountChange == -10_000)
        #expect(fromCalc?.lockedRate == "7.25")
        #expect(fromCalc?.explanation.contains("锁定汇率") == true)

        let toCalc = LedgerTransferCalculation(transfer, accountID: cnyID, currency: "CNY")
        #expect(toCalc?.accountChange == 72_500)
        #expect(toCalc?.lockedRate == "7.25")

        // 2. 外币支出：20 USD，折合 145 CNY
        let foreignExpense = LedgerEntry(
            date: now,
            kind: .expense,
            amountMinor: 14_500,
            accountID: usdID,
            category: "购物",
            note: "",
            currencyCode: "USD",
            exchangeRate: "7.25",
            originalAmountMinor: 2_000
        )
        let expenseUSD = LedgerTransferCalculation(foreignExpense, accountID: usdID, currency: "USD")
        #expect(expenseUSD?.accountChange == -2_000)
        #expect(expenseUSD?.lockedRate == "7.25")
        let expenseCNY = LedgerTransferCalculation(foreignExpense, accountID: usdID, currency: "CNY")
        #expect(expenseCNY?.accountChange == -14_500)

        // 3. 跨币退款：10 USD 退回人民币（72.50 CNY）
        let snapshot = LedgerRefundConversionSnapshot.make(
            sourceCurrency: "USD",
            targetCurrency: "CNY",
            sourceMinor: 1_000,
            sourceRateToCNY: "7.25",
            targetRateToCNY: "1",
            supportedCurrencies: LedgerCurrency.codes
        )
        #expect(snapshot != nil)
        var crossRefund = LedgerEntry(
            date: now,
            kind: .refund,
            amountMinor: 7_250,
            accountID: cnyID,
            category: "退款",
            note: "",
            currencyCode: "CNY"
        )
        crossRefund.crossCurrencyRefund = snapshot
        let refundCalc = LedgerTransferCalculation(crossRefund, accountID: cnyID, currency: "CNY")
        #expect(refundCalc?.sourceCurrency == "USD")
        #expect(refundCalc?.destinationCurrency == "CNY")
        #expect(refundCalc?.explanation.contains("跨币退款") == true)

        // 4. 普通人民币支出返回 nil
        let cnyExpense = LedgerEntry(date: now, kind: .expense, amountMinor: 3_000, accountID: cnyID, category: "餐饮", note: "")
        #expect(LedgerTransferCalculation(cnyExpense, accountID: cnyID, currency: "CNY") == nil)
    }

    @Test func creditBillAndBorrowAssetPreferencesRoundTripInV3Backup() throws {
        defer { cleanup() }

        let defaults = LedgerLocalPreferenceSnapshot.RecordValues()
        #expect(defaults.showsCurrentCreditBill == nil)
        #expect(defaults.showBorrowedInAssets == nil)
        #expect(defaults.showLentInAssets == nil)

        let book = LedgerBook(name: "偏好备份测试账本")
        let cash = LedgerAccount(name: "现金", openingBalanceMinor: 10_000, bookID: book.id, kind: .cash)
        let store = try LedgerStartup.openLocalStore(at: ledgerURL) {
            LedgerDocument(books: [book], accounts: [cash], categories: [], tags: [], entries: [])
        }

        let err = store.updateRecordPreferences {
            $0.showsCurrentCreditBill = false
            $0.showBorrowedInAssets = false
            $0.showLentInAssets = true
        }
        #expect(err == nil)

        let reopened = try LedgerStartup.openLocalStore(at: ledgerURL)
        #expect(reopened.recordPreferencesSnapshot.showsCurrentCreditBill == false)
        #expect(reopened.recordPreferencesSnapshot.showBorrowedInAssets == false)
        #expect(reopened.recordPreferencesSnapshot.showLentInAssets == true)

        let backupURL = root.appendingPathComponent("station3-backup.json")
        let restoredDir = root.appendingPathComponent("restored")
        #expect(store.exportBackup(to: backupURL) == nil)
        let prepared = try LedgerBackupRestore.prepare(backupURL)
        try LedgerBackupRestore.restoreCopy(prepared, to: restoredDir)
        let restoredStore = try LedgerStartup.openLocalStore(at: restoredDir.appendingPathComponent("ledger.json"))
        #expect(restoredStore.recordPreferencesSnapshot.showsCurrentCreditBill == false)
        #expect(restoredStore.recordPreferencesSnapshot.showBorrowedInAssets == false)
        #expect(restoredStore.recordPreferencesSnapshot.showLentInAssets == true)
    }

    @Test func r08ArchiveExcludeAndRestorePreservesIncludesInAssetsAndPreselectedDraft() throws {
        defer { cleanup() }

        let book = LedgerBook(name: "R08 归档测试账本")
        let first = LedgerAccount(name: "默认账户", openingBalanceMinor: 10_000, bookID: book.id, kind: .cash, sortOrder: 0)
        let target = LedgerAccount(name: "目标储蓄卡", openingBalanceMinor: 50_000, bookID: book.id, kind: .bank, sortOrder: 1)
        let store = try LedgerStartup.openLocalStore(at: ledgerURL) {
            LedgerDocument(books: [book], accounts: [first, target], categories: [], tags: [], entries: [])
        }

        // 预选指定账户
        let draft = store.makeDraft(kind: .expense, defaultAccountID: target.id)
        #expect(draft.accountID == target.id)

        // 归档且不计入资产
        #expect(store.updateManagedAccountArchive(target.id, in: book.id, archived: true, includesInAssets: false) == nil)
        let archived = store.accounts.first { $0.id == target.id }
        #expect(archived?.isArchived == true)
        #expect(archived?.includesInAssets == false)

        // 取消归档时传 nil：严守 R08，不自动改写 includesInAssets
        #expect(store.updateManagedAccountArchive(target.id, in: book.id, archived: false, includesInAssets: nil) == nil)
        let restored = store.accounts.first { $0.id == target.id }
        #expect(restored?.isArchived == false)
        #expect(restored?.includesInAssets == false)
    }
}
