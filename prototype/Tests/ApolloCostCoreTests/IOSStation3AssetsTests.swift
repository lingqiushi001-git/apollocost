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

    @Test func categoryDisplayStylesResolveAndFallBack() {
        let bookID = UUID()
        let parent = LedgerCategory(bookID: bookID, name: "餐饮", kind: .expense)
        let child = LedgerCategory(bookID: bookID, name: "三餐", kind: .expense, parentID: parent.id)
        #expect(LedgerCategoryDisplayStyle.resolve(from: nil) == .childOnly)
        #expect(LedgerCategoryDisplayStyle.resolve(from: "invalid") == .childOnly)
        let cases: [(LedgerCategoryDisplayStyle, String)] = [
            (.parentAndChild, "餐饮 · 三餐"), (.parentOnly, "餐饮"), (.childOnly, "三餐")
        ]
        for (style, expected) in cases {
            func format(_ category: LedgerCategory?, in pool: [LedgerCategory]) -> String {
                LedgerCategoryDisplayStyle.format(category: category, fallbackName: "原分类", categories: pool, style: style)
            }
            #expect(format(child, in: [parent, child]) == expected)
            #expect(format(parent, in: [parent, child]) == "餐饮")
            #expect(format(child, in: [child]) == "三餐")
            #expect(format(nil, in: []) == "原分类")
        }
    }

    @Test func categoryDisplayStyleSnapshotRoundTripAndValidation() throws {
        typealias Snapshot = LedgerLocalPreferenceSnapshot
        var snapshot = Snapshot()
        let legacy = try Snapshot.decode(snapshot.encoded())
        #expect(legacy.recordPreferences.categoryDisplayStyle == nil)
        for raw in ["parentAndChild", "parentOnly", "childOnly"] {
            snapshot.recordPreferences.categoryDisplayStyle = raw
            let decoded = try Snapshot.decode(snapshot.encoded())
            #expect(decoded.recordPreferences.categoryDisplayStyle == raw)
        }
        snapshot.recordPreferences.categoryDisplayStyle = "invalid"
        let error = Snapshot.SnapshotError(code: .invalidRecordPreferences, detail: "categoryDisplayStyle")
        #expect(throws: error) { try snapshot.encoded() }
        let invalidData = try JSONEncoder().encode(snapshot)
        #expect(throws: error) { try Snapshot.decode(invalidData) }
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

    @Test func assetGroupingProjectionAutoFallbackAndDualViewSections() throws {
        defer { cleanup() }

        // 1. 无自定义分组自动回退按账户类型；有自定义分组默认自定义分组；显式偏好优先
        #expect(LedgerIOSAssetGroupingProjection.resolvedMode(preferred: nil, hasCustomGroups: false) == .accountType)
        #expect(LedgerIOSAssetGroupingProjection.resolvedMode(preferred: nil, hasCustomGroups: true) == .customGroups)
        #expect(LedgerIOSAssetGroupingProjection.resolvedMode(preferred: .customGroups, hasCustomGroups: false) == .customGroups)
        #expect(LedgerIOSAssetGroupingProjection.resolvedMode(preferred: .accountType, hasCustomGroups: true) == .accountType)

        let book = LedgerBook(name: "P3 资产分组投影测试")
        let dailyGroup = LedgerAssetGroup(name: "日常消费", sortOrder: 0)
        let fxGroup = LedgerAssetGroup(name: "外币储备", sortOrder: 1)
        let emptyGroup = LedgerAssetGroup(name: "旅行基金", sortOrder: 2)
        let deletedGroupID = UUID()

        var cash = LedgerAccount(name: "现金", openingBalanceMinor: 10_000, bookID: book.id, kind: .cash, sortOrder: 0)
        cash.assetGroupID = dailyGroup.id

        var card = LedgerAccount(name: "招行信用卡", openingBalanceMinor: -5_000, bookID: book.id, kind: .credit, sortOrder: 1)
        card.assetGroupID = dailyGroup.id
        card.includesInAssets = false

        var bank = LedgerAccount(name: "工资卡", openingBalanceMinor: 50_000, bookID: book.id, kind: .bank, sortOrder: 2)
        bank.assetGroupID = nil

        var orphan = LedgerAccount(name: "历史账户", openingBalanceMinor: 8_000, bookID: book.id, kind: .wallet, sortOrder: 3)
        orphan.assetGroupID = deletedGroupID

        var usd = LedgerAccount(name: "美元账户", openingBalanceMinor: 2_000, bookID: book.id, kind: .cash, currencyCode: "USD", sortOrder: 4)
        usd.assetValuationRate = "7.20"
        usd.openingCurrencyCode = "USD"
        usd.assetGroupID = fxGroup.id

        let accounts = [cash, card, bank, orphan, usd]
        let customGroups = [dailyGroup, fxGroup, emptyGroup]

        // 2. 按账户类型：忽略自定义分组 assetGroupID，按 orderedKeys 排序，自动隐藏空系统分组
        let typeSections = LedgerIOSAssetGroupingProjection.sections(
            mode: .accountType,
            accounts: accounts,
            customGroups: customGroups,
            orderedKeys: ["信用账户", "资金账户"]
        )
        #expect(typeSections.map(\.id) == ["信用账户", "资金账户"])
        #expect(typeSections[0].accounts.map(\.name) == ["招行信用卡"])
        #expect(typeSections[1].accounts.map(\.name) == ["现金", "工资卡", "历史账户", "美元账户"])

        // 3. 自定义分组「全部」态：按 orderedKeys 排序，跳过空自定义分组，未归入及已删分组 ID 收归底部「未分组账户」
        let customAll = LedgerIOSAssetGroupingProjection.sections(
            mode: .customGroups,
            accounts: accounts,
            customGroups: customGroups,
            orderedKeys: [fxGroup.id.uuidString, dailyGroup.id.uuidString]
        )
        #expect(customAll.map(\.title) == ["外币储备", "日常消费", LedgerIOSAssetGroupingProjection.ungroupedSectionTitle])
        #expect(customAll[0].isCustomGroup == true && customAll[0].isUngrouped == false)
        #expect(customAll[0].accounts.map(\.name) == ["美元账户"])
        #expect(customAll[1].accounts.map(\.name) == ["现金", "招行信用卡"])
        #expect(customAll[2].id == LedgerIOSAssetGroupingProjection.ungroupedSectionID)
        #expect(customAll[2].isUngrouped == true)
        #expect(customAll[2].accounts.map(\.name) == ["工资卡", "历史账户"])

        // 全部分配完时不出现「未分组账户」
        var assignedBank = bank
        assignedBank.assetGroupID = dailyGroup.id
        var assignedOrphan = orphan
        assignedOrphan.assetGroupID = fxGroup.id
        let fullyAssigned = LedgerIOSAssetGroupingProjection.sections(
            mode: .customGroups,
            accounts: [cash, card, assignedBank, assignedOrphan, usd],
            customGroups: customGroups,
            orderedKeys: [dailyGroup.id.uuidString, fxGroup.id.uuidString]
        )
        #expect(fullyAssigned.map(\.title) == ["日常消费", "外币储备"])
        #expect(fullyAssigned.contains(where: \.isUngrouped) == false)

        // 4. 单分组筛选态与小计校验（尊重 includesInAssets == false）
        let store = try LedgerStartup.openLocalStore(at: ledgerURL) {
            var doc = LedgerDocument(books: [book], accounts: accounts, categories: [], tags: [], entries: [])
            doc.assetGroups = customGroups
            return doc
        }
        let filteredDaily = LedgerIOSAssetGroupingProjection.sections(
            mode: .customGroups,
            accounts: accounts,
            customGroups: customGroups,
            orderedKeys: [],
            selectedCustomGroupID: dailyGroup.id
        )
        #expect(filteredDaily.count == 1)
        #expect(filteredDaily[0].title == "日常消费")
        #expect(filteredDaily[0].accounts.map(\.name) == ["现金", "招行信用卡"])
        let dailySubtotal = store.assetGroupBaseTotalMinor(
            for: filteredDaily[0].accounts,
            options: LedgerAssetOwnerOptions(isMultiBookEnabled: false, ownerSelectionEnabled: false),
            asOf: nil
        )
        #expect(dailySubtotal == 10_000)

        // 空自定义分组筛选态返回单空分区
        let filteredEmpty = LedgerIOSAssetGroupingProjection.sections(
            mode: .customGroups,
            accounts: accounts,
            customGroups: customGroups,
            orderedKeys: [],
            selectedCustomGroupID: emptyGroup.id
        )
        #expect(filteredEmpty.count == 1)
        #expect(filteredEmpty[0].title == "旅行基金")
        #expect(filteredEmpty[0].accounts.isEmpty)

        // 无效/已删分组 ID 自动回落「全部」
        let fallbackAll = LedgerIOSAssetGroupingProjection.sections(
            mode: .customGroups,
            accounts: accounts,
            customGroups: customGroups,
            orderedKeys: [fxGroup.id.uuidString, dailyGroup.id.uuidString],
            selectedCustomGroupID: deletedGroupID
        )
        #expect(fallbackAll == customAll)
    }
}
