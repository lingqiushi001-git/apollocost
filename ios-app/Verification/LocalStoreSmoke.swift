import ApolloCostCore
import Foundation

/// Host-side regression for the production iOS controller. Run with run-local-store-smoke.sh.
@main
struct LocalStoreSmoke {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static func check(_ condition: Bool, _ message: String) throws {
        guard condition else { throw Failure(message: message) }
    }

    @MainActor static func main() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? manager.removeItem(at: root) }
        let file = root.appendingPathComponent("Documents/ApolloCost/ledger.json")
        let app = try AppLedgerController(ledgerURL: file)
        let originalCount = app.store.entries.count
        try check(originalCount == 14 && app.store.accounts.count == 5, "演示数据初始化失败")
        let alias: String
        if file.path.hasPrefix("/private/var/") {
            alias = String(file.path.dropFirst("/private".count))
        } else if file.path.hasPrefix("/var/") {
            alias = "/private" + file.path
        } else {
            alias = file.path
        }
        let aliasedFile = URL(fileURLWithPath: alias)
        let stale = try AppLedgerController(ledgerURL: aliasedFile)

        let quotes = ["USD": "7.18", "HKD": "0.91", "GBP": "8.96"]
        for (code, rate) in quotes {
            try check(app.store.setCustomRate(rate, for: code) == nil && app.rate(code) == rate,
                      "本地汇率写入失败 " + code)
        }

        let wallet = try required(app.store.accounts.first { $0.currencyCode == "USD" }, "缺少美元账户")
        let category = try required(app.store.ordinaryEntryCategories.first { $0.kind == .expense }, "缺少支出分类")
        let draft = app.store.makeDraft(kind: .expense)
        app.store.selectRecordAccount(wallet.id, draft: draft)
        draft.selectCategory(category)
        draft.amountText = "12.50"
        draft.note = "合成外币费用"
        if let message = app.store.save(draft) { throw Failure(message: message) }
        let saved = try required(app.store.entries.first { $0.note == draft.note }, "未生成外币账单")
        try check(saved.amountMinor == 8_975 && saved.originalAmountMinor == 1_250 && saved.currencyCode == "USD",
                  "美元支出折算不符")
        let reopen = try AppLedgerController(ledgerURL: aliasedFile)
        try check(reopen.store.entries.count == originalCount + 1, "重开未读回新增费用")
        try check(quotes.allSatisfy { reopen.rate($0.key) == $0.value }, "重开未读回汇率")
        try check(stale.replaceWithDemo(populated: false) != nil, "陈旧会话覆盖了新版本")
        if let message = reopen.replaceWithDemo(populated: false) { throw Failure(message: message) }
        let empty = try AppLedgerController(ledgerURL: file)
        try check(empty.store.entries.isEmpty && empty.store.accounts.count == 1, "空账本重开后发生重播种")
        if let message = empty.replaceWithDemo(populated: true) { throw Failure(message: message) }
        let restored = try AppLedgerController(ledgerURL: aliasedFile)
        try check(restored.store.entries.count == originalCount && restored.store.accounts.count == 5,
                  "恢复演示账本失败")

        try phase2(app: restored)
        try phase3PublicAPIs(file: root.appendingPathComponent("phase3/ledger.json"))

        let incomplete = root.appendingPathComponent("declared-copy/ledger.json")
        try manager.createDirectory(at: incomplete.deletingLastPathComponent(), withIntermediateDirectories: true)
        let marker = incomplete.deletingPathExtension().appendingPathExtension("preferences-scope.json")
        try Data(#"{"format":"ApolloCostLocalPreferenceScope","version":1}"#.utf8).write(to: marker)
        do {
            _ = try AppLedgerController(ledgerURL: incomplete)
            throw Failure(message: "声明本地偏好的副本缺少偏好时仍可打开")
        } catch let error as Failure { throw error }
        catch { try check(!manager.fileExists(atPath: incomplete.path), "副本缺少偏好时仍新建了账本") }

        let damaged = Data("malformed synthetic ledger".utf8)
        try damaged.write(to: file, options: .atomic)
        do {
            _ = try AppLedgerController(ledgerURL: file)
            throw Failure(message: "错误打开损坏账本")
        } catch let error as Failure { throw error }
        catch { try check(try Data(contentsOf: file) == damaged, "启动覆盖损坏账本") }
        print("通过：真实 iOS 演示首建、三币汇率、外币支出、重开、清空/重置、陈旧和损坏文件保护")
    }

    /// Exercise the same commit and row projection entry points used by the iPhone screens.
    @MainActor static func phase2(app: AppLedgerController) throws {
        let store = app.store
        let cash = try required(store.accounts.first { $0.kind == .cash && $0.currencyCode == "CNY" }, "缺少现金账户")
        let bank = try required(store.accounts.first { $0.kind == .bank }, "缺少储蓄账户")
        let category = try required(store.ordinaryEntryCategories.first { $0.kind == .expense }, "缺少支出分类")
        let period = try required(store.periodRules.monthInterval(containing: app.month), "月份无效")
        let date = period.start
        let transfer = store.makeDraft(kind: .transfer)
        transfer.fromAccountID = cash.id
        transfer.toAccountID = bank.id
        transfer.feeAccountID = bank.id
        transfer.discountAccountID = cash.id
        transfer.amountText = "20"
        transfer.feeText = "1.20"
        transfer.discountText = "0.25"
        transfer.date = date
        try success(QuickRecordCommit.save(transfer, in: store, again: false))
        let transferRows = TransactionRow.overview(in: period, store: store).filter { $0.entry.kind == .transfer }
        try check(transferRows.map(\.side) == [.record, .fee, .discount] && Set(transferRows.map(\.id)).count == 3,
                  "首页转账派生行身份或顺序不符")
        try success(store.removeTransferFee(confirming: transferRows[0].entry))
        let afterDeletion = TransactionRow.overview(in: period, store: store)
        try check(!afterDeletion.contains { $0.side == .fee } && afterDeletion.contains { $0.side == .discount },
                  "单侧删除误改了优惠")

        let split = store.makeDraft(kind: .expense)
        split.selectCategory(category)
        split.date = date
        split.note = "本机组合测试"
        try success(split.applySplitPayment([.init(accountID: cash.id, amountText: "6", discountText: "1"),
                                             .init(accountID: bank.id, amountText: "4")], total: 1000))
        try success(QuickRecordCommit.save(split, in: store, again: false))
        let source = try required(store.entries.first { $0.note == split.note }, "未读回组合付款")
        try success(store.recordRefund(confirming: source, amountText: "11", currencyCode: "CNY",
                                       accountID: bank.id, date: date, note: "组合退款"))
        try success(store.setShowsRefundReceipts(false))
        let hidden = TransactionRow.overview(in: period, store: store).filter { $0.entry.sourceExpenseID == source.id }
        try check(hidden.count == 1 && hidden.first?.side == .excess && hidden.first?.excess == 200,
                  "隐藏退款入账时丢失超额投影或重复计入")
        try success(store.setRefundIncomeExcluded(refundID: hidden[0].entry.id, excluded: true))
        try success(store.setBudget(amountText: "300", cycle: .week, for: date))
        try success(store.setPendingReimbursementAllDates(true))

        let reopened = try AppLedgerController(ledgerURL: app.ledgerURL)
        let rows = TransactionRow.overview(in: period, store: reopened.store)
        try check(rows.contains { $0.id == hidden[0].id && $0.entry.refundIncomeExcluded == true },
                  "重开后退款收入标记丢失")
        try check(!reopened.store.showsRefundReceipts && reopened.store.pendingReimbursementAllDates &&
                  reopened.store.budgetBalance(cycle: .week, for: date).budget == 30_000, "预算或显示偏好读回不符")
        try check(reopened.canWrite(bookID: source.bookID) && !reopened.canWrite(bookID: UUID()), "非当前账本可写")
        try check(LedgerBankCatalog.sections.count > 1 && LedgerBankCatalog.names.count > LedgerBankCatalog.common.count,
                  "未载入 ReferenceCatalog/banks.json 完整银行目录")
        try phase2AssetAPI(store: reopened.store, bankID: bank.id)
        print("通过：iOS 速记组合付款、转账派生与单侧删除、退款显隐与超额、周预算、重开读回、账本写保护与银行目录")
    }

    @MainActor static func phase2AssetAPI(store: LedgerStore, bankID: UUID) throws {
        let bookID = try required(store.activeBookID, "未打开账本")
        let policy = LedgerAssetOwnerOptions(isMultiBookEnabled: true, ownerSelectionEnabled: true)
        try check(store.assetDisplayAccounts(options: policy).contains { $0.id == bankID }, "资产归属策略错误")
        try success(store.saveAssetGroup(name: "本机测试分组"))
        let group = try required(store.assetGroups.first, "未生成分组")
        try success(store.assignAssetGroup(accountID: bankID, groupID: group.id))
        try check(store.assetGroupKeys.contains(group.id.uuidString), "分组归属未生效")
        try success(store.createReplicaAccount(name: "本机测试信用卡", note: "", typeID: "信用卡", balanceText: "0",
            currencyCode: "CNY", ownerBookID: bookID, includesInAssets: true, selectableForRecords: true,
            bankName: "招商银行", creditLimitText: "1000", billingDay: 15, dueDay: 25))
        let credit = try required(store.accounts.first { $0.kind == .credit }, "信用账户缺失")
        try check(CreditBillingCalendar().nextDueDate(account: credit, asOf: Date()) != nil, "账单日历无还款日")
        try success(store.updateCreditOpeningRecord(credit.id, debtText: "5"))
        try check(store.balanceMinor(for: credit.id) == -500, "信用期初欠款未生效")
        try success(store.recordBalanceAdjustment(accountID: bankID, targetBalanceText: "80", note: "测试校准"))
        let date = Date()
        try success(store.saveReplicaLoanAccount(name: "合成借入", note: "", typeID: "借入", amountText: "10",
            fundingAccountID: bankID, date: date, dueDate: nil, currencyCode: "CNY", ownerBookID: bookID,
            includesInAssets: true, selectableForRecords: true))
        let loan = try required(store.accounts.first { $0.name == "合成借入" }, "借贷合同缺失")
        try success(store.saveReplicaLoanPayment(accountID: loan.id, principalText: "4", interestText: "1",
            fundingAccountID: bankID, date: date.addingTimeInterval(1), note: "合成本息"))
        try check(store.balanceMinor(for: loan.id) == -600 && store.balanceMinor(for: bankID) == 8500,
                  "分账后的本金、利息或资金账户余额错误")
    }

    @MainActor static func phase3PublicAPIs(file: URL) throws {
        let app = try AppLedgerController(ledgerURL: file)
        let store = app.store
        let book = try required(store.activeBookID, "缺少合成账本")
        let source = try required(store.entries.first { $0.note == "午餐" }, "缺少合成午餐")
        let category = try required(source.categoryID, "缺少午餐分类")
        try success(store.saveRecordTemplate(entryID: source.id, name: "午餐模板"))
        let template = try required(store.currentBookTemplates.first, "未读回模板")
        try check(store.makeDraftFromTemplate(template.id)?.amountText == Money.inputString(source.amountMinor),
                  "模板草稿金额不匹配")

        let goal = try store.createSavingsPlan(name: "合成目标", targetText: "100", expectedBookID: book)
        try store.recordSavingsMovement(planID: goal, direction: .deposit, amountText: "12.50", expectedBookID: book)
        try success(store.batchUpdateNotes(entryIDs: [source.id], note: "公开接口合成午餐"))
        let reopened = try AppLedgerController(ledgerURL: file).store
        try check(reopened.savingsPlans.first?.balanceMinor == 1_250 && reopened.currentBookTemplates.first?.id == template.id,
                  "存钱进度或模板未持久化")
        let document = reopened.searchDocument
        let selectors = LedgerSearchFilter(bookIDs: [book], categoryIDs: [category])
        let encoded = try required(LedgerRetainedSearchFilter.encode(selectors, in: document,
            originBookID: book, showsHidden: false), "筛选条件未编码")
        try check(LedgerRetainedSearchFilter.restore(encoded, in: document, originBookID: book, showsHidden: false) == selectors,
                  "恢复的筛选条件不同")
        var search = selectors
        search.query = "公开接口合成午餐"
        let rows = LedgerSearchEngine.resultRows(document, using: search, asOf: source.date)
        let visible = LedgerReimbursementDisplayOptions(showsReceipts: false)
            .searchRows(rows, in: document.entries, presentsIncomeComponents: false)
        let selectable = LedgerReimbursementDisplayOptions.batchSelectableIdentities(in: visible)
        try check(selectable == [LedgerSearchEntryIdentity(source)], "可批量编辑的搜索行与原单不匹配")
        let summary = try required(LedgerSearchEngine.summary(rows: rows, document: document), "搜索汇总失败")
        try check(rows.map(\.entry.id) == [source.id] && summary.expense == source.amountMinor, "批量备注和搜索汇总不匹配")

        let period = try required(Calendar.current.dateInterval(of: .day, for: source.date), "无效日期")
        let stats = try required(LedgerStatisticsEngine.snapshot(document: document, scope: search, period: period,
            groupsParents: false), "统计快照失败")
        let breakdown = try required(stats.expenseCategories.first, "缺少分类统计")
        try check(breakdown.entries(in: document).map(\.id) == [source.id] && breakdown.amount == source.amountMinor,
                  "分类下钻流水与金额不匹配")
        let receipt = reopened.receiptSummary(for: source.date, display: .expense, categoryID: category)
        try check(receipt.lines.contains { $0.sourceIDs.contains(source.id) } && LedgerStatisticsSection.defaultOrder.count == 7,
                  "小票源单或统计卡顺序不匹配")
        print("通过：外部模块调用小票、模板、存钱、批量、筛选记忆、搜索汇总、统计卡与分类下钻")
    }

    static func success(_ message: String?) throws {
        if let message { throw Failure(message: message) }
    }

    static func required<T>(_ value: T?, _ message: String) throws -> T {
        guard let value else { throw Failure(message: message) }
        return value
    }
}
