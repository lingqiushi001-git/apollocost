@_spi(RecordEditing) import ApolloCostCore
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
        try phase3BatchWrite(file: root.appendingPathComponent("phase3-batch/ledger.json"))
        try phase3SearchSummary()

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

        let cash = try required(store.savingsAccountChoices(for: book).first { $0.kind == .cash }, "缺少可绑定的人民币现金账户")
        let goal = try store.createSavingsPlan(name: "合成目标", targetText: "100", expectedBookID: book,
                                               associatedAccountID: cash.id)
        let beforeSavings = store.entries
        let balanceBeforeSavings = store.balanceMinor(for: cash.id)
        try store.recordSavingsMovement(planID: goal, direction: .deposit, amountText: "12.50", expectedBookID: book)
        try store.recordSavingsMovement(planID: goal, direction: .withdrawal, amountText: "2.50", expectedBookID: book)
        let savingsBytes = try Data(contentsOf: file)
        do {
            try store.recordSavingsMovement(planID: goal, direction: .withdrawal, amountText: "10.01", expectedBookID: book)
            throw Failure(message: "存钱计划允许超额取出")
        } catch LedgerSavingsPlan.SavingsError.insufficientFunds {}
        try check(try Data(contentsOf: file) == savingsBytes, "超额取出写入了账本")
        try check(store.entries == beforeSavings && store.balanceMinor(for: cash.id) == balanceBeforeSavings,
                  "虚拟存取产生了真实资金变动")
        try success(store.batchUpdateNotes(entryIDs: [source.id], note: "公开接口合成午餐"))
        let reopened = try AppLedgerController(ledgerURL: file).store
        try check(reopened.savingsPlans.first?.balanceMinor == 1_000 &&
                  reopened.savingsPlans.first?.associatedAccountID == cash.id &&
                  reopened.currentBookTemplates.first?.id == template.id,
                  "存钱进度或模板未持久化")
        let document = reopened.searchDocument
        let selectors = LedgerSearchFilter(bookIDs: [book], categoryIDs: [category])
        let encoded = try required(LedgerRetainedSearchFilter.encode(selectors, in: document,
            originBookID: book, showsHidden: false), "筛选条件未编码")
        let competing = try AppLedgerController(ledgerURL: file).store
        try success(reopened.updateRecordPreferences { values in
            values.retainsSearchFilter = true
            values.retainedSearchFilter = encoded
        })
        try check(competing.updateRecordPreferences { $0.retainedSearchFilter = nil } != nil,
                  "陈旧会话覆盖了搜索筛选")
        let preferences = try AppLedgerController(ledgerURL: file).store.recordPreferencesSnapshot
        try check(preferences.retainsSearchFilter == true && preferences.retainedSearchFilter == encoded &&
                  LedgerRetainedSearchFilter.restore(encoded, in: document, originBookID: book, showsHidden: false) == selectors &&
                  LedgerRetainedSearchFilter.restore(encoded, in: document, originBookID: UUID(), showsHidden: false) == nil,
                  "重开恢复筛选失败，或跨账本恢复了错误条件")
        var retainedWrites = LedgerSearchRetentionSession(initial: encoded)
        let newerSelectors = try required(LedgerRetainedSearchFilter.encode(.init(sort: .largest), in: document,
            originBookID: book, showsHidden: false), "替代筛选未编码")
        try check(retainedWrites.prepareSave(newerSelectors, stored: encoded) == .write &&
                  retainedWrites.prepareSave(newerSelectors, stored: nil) == .conflict, "筛选重试覆盖了并发写入")
        for index in 0..<22 { _ = reopened.preferences.rememberSearchQuery("合成搜索\(index)") }
        let history = reopened.preferences.recentSearchQueries
        try check(history.count == 20 && history.first == "合成搜索21" && history.last == "合成搜索2",
                  "搜索历史未按最近顺序限制为 20 条")
        try check(reopened.preferences.set(Array(history.dropFirst()), forKey: LedgerLocalPreferenceSnapshot.searchHistoryKey),
                  "单条搜索历史删除失败")
        let historyStore = try AppLedgerController(ledgerURL: file).store.preferences
        try check(historyStore.recentSearchQueries == Array(history.dropFirst()) && historyStore.clearSearchHistory(),
                  "搜索历史单删未持久化或无法清空")
        try check(try AppLedgerController(ledgerURL: file).store.preferences.recentSearchQueries.isEmpty,
                  "搜索历史清空未持久化")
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
        try check(receipt.lines.contains { $0.sourceIDs.contains(source.id) } &&
                  receipt.incomeMinor == 0 && receipt.expenseMinor >= Decimal(source.amountMinor) &&
                  receipt.balanceMinor == -receipt.expenseMinor && receipt.recordCount > 0,
                  "小票来源、日期或分类汇总不一致")
        let cardOrder = ["incomeExpense", "categories", "billSummary", "flowTrend", "assetTrend", "transfers", "reimbursements"]
        try check(LedgerStatisticsSection.defaultOrder == cardOrder &&
                  LedgerStatisticsSection.normalized(["transfers", "invalid", "transfers"]) ==
                  ["transfers"] + cardOrder.filter { $0 != "transfers" }, "统计七卡的默认顺序或去重补齐错误")
        let templateStore = try AppLedgerController(ledgerURL: file).store
        let templateSnapshot = try required(templateStore.currentBookTemplates.first, "无法重新打开模板")
        try success(templateStore.updateRecordPreferences { $0.returnsHomeAfterTemplateEntry = true })
        let draft = try required(templateStore.makeDraftFromTemplate(template.id), "无法应用重开后的模板")
        let existingIDs = Set(templateStore.entries.map(\.id))
        draft.targetBookID = book
        try success(QuickRecordCommit.save(draft, in: templateStore, again: true))
        try check(templateStore.entries.count == existingIDs.count + 1 && draft.editingEntryID == nil,
                  "模板保存再记未产生独立新账单")
        draft.targetBookID = book
        draft.amountText = "2.50"
        try success(QuickRecordCommit.save(draft, in: templateStore, again: false))
        let applied = templateStore.entries.filter { !existingIDs.contains($0.id) }
        try check(applied.count == 2 && Set(applied.map(\.amountMinor)) == [source.amountMinor, 250] &&
                  applied.allSatisfy { $0.bookID == book } && templateStore.currentBookTemplates.first == templateSnapshot,
                  "模板普通保存和保存再记的入账结果不符")
        let captured = try required(templateStore.makeDraftFromTemplate(template.id), "未捕获模板录入草稿")
        try success(templateStore.deleteRecordTemplate(template.id, expected: templateSnapshot))
        captured.targetBookID = book
        captured.note = "已捕获模板的独立草稿"
        try success(QuickRecordCommit.save(captured, in: templateStore, again: false))
        try check(templateStore.currentBookTemplates.isEmpty && templateStore.entries.contains {
            $0.note == "已捕获模板的独立草稿" && $0.amountMinor == source.amountMinor
        }, "删除模板影响了已捕获的录入草稿")
        print("通过：模板、存钱计划和虚拟资金边界、搜索历史与筛选并发、小票、统计七卡与分类下钻")
    }

    @MainActor static func phase3BatchWrite(file: URL) throws {
        let store = try AppLedgerController(ledgerURL: file).store
        let origin = try required(store.activeBookID, "缺少源账本")
        let cash = try required(store.accounts.first { $0.kind == .cash && $0.currencyCode == "CNY" }, "缺少人民币现金")
        let bank = try required(store.accounts.first { $0.kind == .bank }, "缺少储蓄账户")
        let initial = try required(store.entries.first { $0.note == "午餐" }, "缺少批量测试账单")
        let identities: Set = [LedgerSearchEntryIdentity(initial)]
        let ids: Set = [initial.id]
        let date = initial.date.addingTimeInterval(7_200)
        let categoryName = "批量迁移独有分类"
        store.saveCategory(id: nil, name: categoryName, kind: .expense)
        let savedCategory = try required(store.categories.first { $0.name == categoryName }, "分类创建失败")

        func current() throws -> LedgerEntry {
            try required(store.entries.first { $0.id == initial.id }, "未读回批量编辑账单")
        }
        try success(store.batchUpdateAccount(entryIDs: ids, accountID: bank.id))
        try check(try current().accountID == bank.id, "批量改账户失败")
        try success(store.batchUpdateAccount(entryIDs: ids, accountID: cash.id))
        try success(store.batchUpdateCategory(entryIDs: ids, categoryID: savedCategory.id))
        try success(store.batchUpdateNotes(entryIDs: ids, note: "批量备注合成样本"))
        try success(store.batchUpdateDate(entryIDs: ids, date: date))
        let edited = try current()
        try check(edited.categoryID == savedCategory.id && edited.note == "批量备注合成样本" && edited.date == date,
                  "批量分类、备注或时间写回不符")

        for (code, rate) in [("USD", "7.2"), ("HKD", "0.92"), ("GBP", "9.1"), ("CNY", "1")] {
            try success(store.batchUpdateCurrency(entryIDs: ids, currencyCode: code, rate: rate))
            let converted = try current()
            try check(converted.currencyCode == code &&
                      (code == "CNY" ? converted.amountMinor == initial.amountMinor :
                          converted.originalAmountMinor == initial.amountMinor &&
                          converted.amountMinor == LedgerCurrency.convert(initial.amountMinor, rate: rate)),
                      "批量货币改写未保留原币金额 " + code)
        }
        try success(store.saveTag(name: "批量原标签"))
        try success(store.saveTag(name: "批量新标签"))
        let oldTag = try required(store.tags.first { $0.name == "批量原标签" }, "缺少原标签")
        let newTag = try required(store.tags.first { $0.name == "批量新标签" }, "缺少新标签")
        try success(store.batchUpdateTags(entryIDs: ids, tagIDs: [oldTag.id], adding: true))
        try check(try current().tagIDs == [oldTag.id], "批量增加标签失败")
        try success(store.batchEditError(entryIDs: ids))
        try success(store.writeBatchFields(entryIDs: ids) { $0.tagIDs = [newTag.id] })
        try check(try current().tagIDs == [newTag.id], "批量设置标签重复保留原标签")
        try success(store.writeBatchFields(entryIDs: ids) { $0.tagIDs = [] })
        try check(try current().tagIDs.isEmpty, "批量清空标签失败")
        try success(store.batchUpdateTags(entryIDs: ids, tagIDs: [newTag.id], adding: true))

        try success(store.addBook(name: "批量合成目标本"))
        let target = try required(store.activeBookID, "缺少迁移目标账本")
        let crossBook = try Data(contentsOf: file)
        try check(store.batchUpdateAccount(entryIDs: ids, accountID: cash.id) != nil, "批量改账户越过账本权限")
        try check(try Data(contentsOf: file) == crossBook, "跨账本非法改账户写入账本")
        store.selectBook(origin)
        try success(store.batchMoveRecords(entryIDs: ids, to: target))
        let moved = try current()
        try check(store.activeBookID == target && moved.bookID == target && moved.categoryID != savedCategory.id &&
                  store.categories.contains { $0.id == moved.categoryID && $0.bookID == target && $0.name == savedCategory.name } &&
                  store.tags.contains { $0.id == newTag.id && $0.sharedAcrossBooks == true } &&
                  !store.selectableAccounts(in: target).contains { $0.id == cash.id } && moved.accountID == cash.id &&
                  store.searchDocument.accounts.contains { $0.id == cash.id && $0.sharedAcrossBooks != true },
                  "迁移未复制缺失分类、共享标签或保留私有账户权限")
        try success(store.batchMarkRecords(entryIDs: ids, excludeIncomeExpense: true, excludeBudget: true, pendingReimbursement: true))
        let marked = try current()
        try check(marked.excludeFromIncomeExpense && marked.excludeFromBudget && marked.isReimbursable, "批量标记未写回")
        try check(LedgerSearchBatchSelection(identities: identities, activeBookID: target, entries: store.entries,
                                            includesRelated: true) == nil, "迁移后源本选择仍可写")
        let reopened = try AppLedgerController(ledgerURL: file).store
        let restored = try required(reopened.searchDocument.entries.first { $0.id == marked.id }, "迁移记录未持久化")
        try check(reopened.activeBookID == target && restored.bookID == target && restored.categoryID == marked.categoryID &&
                  restored.tagIDs == marked.tagIDs && restored.excludeFromIncomeExpense &&
                  restored.excludeFromBudget && restored.isReimbursable, "批量迁移与标记重开后丢失")

        store.selectBook(origin)
        let source = try required(store.entries.first { $0.note == "通勤" }, "缺少退款原支出")
        try success(store.recordRefund(confirming: source, amountText: "7.00", currencyCode: "CNY",
                                       accountID: cash.id, date: source.date, note: "闭环快照合成退款"))
        let refund = try required(store.entries.first { $0.sourceExpenseID == source.id }, "未产生退款凭证")
        let selection: Set = [LedgerSearchEntryIdentity(source)]
        let snapshot = try required(LedgerSearchBatchSelection(identities: selection, activeBookID: origin,
            entries: store.entries, includesRelated: true), "无法锁定退款闭环")
        try success(store.setRefundIncomeExcluded(refundID: refund.id, excluded: true))
        let changedBytes = try Data(contentsOf: file)
        try check(snapshot.writeIDs(visibleSelection: selection, activeBookID: origin, entries: store.entries) == nil,
                  "关联退款并发变化未阻断删除")
        try check(store.batchDeleteRecords(entryIDs: [source.id]) != nil, "Core 放行了须逐笔处理的闭环删除")
        try check(try Data(contentsOf: file) == changedBytes, "拒绝闭环删除后仍发生落盘")

        let claimAmounts = ["8.00", "6.00"]
        for (index, amount) in claimAmounts.enumerated() {
            let draft = store.makeDraft(kind: .expense)
            draft.selectCategory(savedCategory)
            store.selectRecordAccount(cash.id, draft: draft)
            draft.date = source.date
            draft.note = "批量报销闭环合成原单\(index)"
            draft.amountText = amount
            draft.isReimbursable = true
            try success(QuickRecordCommit.save(draft, in: store, again: false))
        }
        let claimSources = store.entries.filter { $0.note.hasPrefix("批量报销闭环合成原单") }
        try check(claimSources.count == 2, "缺少批量报销原支出")
        let claimIDs = Set(claimSources.map(\.id))
        try success(store.applyReplicaBatchReimbursement(expenseIDs: claimIDs, accountID: cash.id,
                                                         date: source.date, amountText: "16.00"))
        let claim = try required(store.entries.first { $0.isGroupedReimbursementReceipt }, "未产生合并报销凭证")
        let root = try required(claimSources.first, "缺少报销快照起点")
        let roots: Set = [LedgerSearchEntryIdentity(root)]
        let claimSnapshot = try required(LedgerSearchBatchSelection(identities: roots, activeBookID: origin,
            entries: store.entries, includesRelated: true), "无法锁定报销闭环")
        var simulatedEntries = store.entries
        let leaf = try required(simulatedEntries.firstIndex { $0.reimbursementAdjustmentReceiptID == claim.id },
                                "未产生报销差额凭证")
        simulatedEntries[leaf].note = "仅报销差额凭证发生并发修改"
        try check(claimSnapshot.writeIDs(visibleSelection: roots, activeBookID: origin, entries: store.entries) == [root.id] &&
                  claimSnapshot.writeIDs(visibleSelection: roots, activeBookID: origin, entries: simulatedEntries) == nil,
                  "闭环快照未从原支出穿过报销凭证核验差额")

        let removable = try required(store.entries.first { $0.kind == .income && $0.sourceExpenseID == nil }, "缺少普通删除样本")
        let removal: Set = [LedgerSearchEntryIdentity(removable)]
        let fresh = try required(LedgerSearchBatchSelection(identities: removal, activeBookID: origin,
            entries: store.entries, includesRelated: true), "普通账单删除快照失败")
        let confirmed = try required(fresh.writeIDs(visibleSelection: removal, activeBookID: origin, entries: store.entries),
                                     "普通账单确认校验失败")
        let otherWindow = try AppLedgerController(ledgerURL: file).store
        try success(otherWindow.batchUpdateNotes(entryIDs: confirmed, note: "并发窗口更新"))
        let concurrentBytes = try Data(contentsOf: file)
        try check(store.confirmCurrentLedgerRevision() != nil &&
                  store.batchDeleteRecords(entryIDs: confirmed) != nil, "陈旧窗口删除了并发修改后的账单")
        try check(try Data(contentsOf: file) == concurrentBytes, "陈旧窗口删除发生落盘")
        try success(otherWindow.batchDeleteRecords(entryIDs: confirmed))
        try check(!otherWindow.entries.contains { $0.id == removable.id }, "普通账单未能批量删除")
        print("通过：八项批量改写、跨本迁移及私有账户权限、闭环和陈旧版本零落盘保护、普通删除")
    }

    static func phase3SearchSummary() throws {
        let book = LedgerBook(name: "搜索汇总合成账本")
        let date = Date()
        let source = LedgerEntry(date: date, kind: .expense, amountMinor: 1_000, category: "退款原账单", note: "", bookID: book.id)
        let refund = LedgerEntry(date: date.addingTimeInterval(1), kind: .refund, amountMinor: 1_200,
                                 sourceExpenseID: source.id, category: "退款", note: "", bookID: book.id)
        let expense = LedgerEntry(date: date, kind: .expense, amountMinor: 500, category: "合成支出", note: "", bookID: book.id)
        let income = LedgerEntry(date: date, kind: .income, amountMinor: 3_000, category: "合成收入", note: "", bookID: book.id)
        let skippedExpense = LedgerEntry(date: date, kind: .expense, amountMinor: 700, category: "不计支出", note: "",
                                         bookID: book.id, excludeFromIncomeExpense: true)
        let skippedIncome = LedgerEntry(date: date, kind: .income, amountMinor: 400, category: "不计收入", note: "",
                                        bookID: book.id, excludeFromIncomeExpense: true)
        let transfer = LedgerEntry(date: date, kind: .transfer, amountMinor: 2_000, feeMinor: 100, category: "转账",
                                   note: "", bookID: book.id, discountMinor: 50)
        let pending = LedgerEntry(date: date, kind: .expense, amountMinor: 900, category: "待报销", note: "",
                                  bookID: book.id, isReimbursable: true, reimbursementStatus: .pending)
        let reimbursed = LedgerEntry(date: date, kind: .expense, amountMinor: 600, category: "已报销", note: "",
                                     bookID: book.id, isReimbursable: true, reimbursementStatus: .completed,
                                     reimbursementAmountMinor: 600)
        let receipt = LedgerEntry(date: date, kind: .income, amountMinor: 600, sourceExpenseID: reimbursed.id,
                                  category: "报销入账", note: "", bookID: book.id)
        var document = LedgerDocument(books: [book], accounts: [], categories: [], tags: [],
                                      entries: [source, refund, expense, income, skippedExpense, skippedIncome,
                                                transfer, pending, reimbursed, receipt])
        let rows = LedgerSearchEngine.resultRows(document, using: .init(), asOf: date)
        try check(rows.filter { $0.entry.id == refund.id }.map(\.refundIncomeAmount) == [200, nil],
                  "超额退款未投影为两行，或投影金额重复")
        let summary = try required(LedgerSearchEngine.summary(rows: rows, document: document), "12 项搜索汇总失败")
        let values = [summary.expense, summary.income, try required(summary.balanceMinor, "缺少结余"),
                      summary.fee, summary.discount, summary.refund, summary.refundIncome, summary.refundTransfer,
                      summary.transfer, summary.pendingReimbursement, summary.reimbursed, summary.reimbursementIncome]
        try check(values == [500, 3_200, 2_700, 100, 50, 1_200, 200, 1_200, 2_000, 900, 600, 600] &&
                  summary.expenseTotal(includingExcluded: true) == 1_200 &&
                  summary.incomeTotal(includingExcluded: true) == 3_600, "12 汇总卡或含不计项金额不符")
        let exact = LedgerSearchEngine.resultRows(document, using: .init(query: "3"), asOf: date)
        let fuzzy = LedgerSearchEngine.resultRows(document, using: .init(query: "3"), asOf: date, fuzzyAmountSearch: true)
        try check(exact.isEmpty && fuzzy.map(\.entry.id) == [income.id] &&
                  LedgerSearchEngine.suggestions.count == 13, "金额检索或搜索建议不符")
        var large = income
        large.amountMinor = .max
        document.entries = [large, skippedIncome]
        let extreme = try required(LedgerSearchEngine.summary(document.entries, document: document), "Int64 边界基础合计失败")
        try check(extreme.income == Int64.max && extreme.incomeTotal(includingExcluded: true) == nil &&
                  LedgerMoneyDisplayOptions().amount(Int64.min).hasSuffix("758.08"), "大额汇总溢出处理或格式不符")
        print("通过：搜索 12 项精确汇总、退款双行、含不计项、金额匹配与 Int64 格式边界")
    }

    static func success(_ message: String?) throws {
        if let message { throw Failure(message: message) }
    }

    static func required<T>(_ value: T?, _ message: String) throws -> T {
        guard let value else { throw Failure(message: message) }
        return value
    }
}
