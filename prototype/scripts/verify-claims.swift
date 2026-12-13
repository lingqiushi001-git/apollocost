import Foundation
@main @MainActor enum ClaimChecks {
    static func main() throws {
        if CommandLine.arguments.contains("--reimbursement-write-scope") {
            try verifyReimbursementWriteScope()
            return
        }
        var checks = 0
        func check(_ value: @autoclosure () -> Bool, _ label: String) { guard value() else { fatalError(label) };checks += 1 }
        let decimalSeparator = Locale.current.decimalSeparator ?? "."
        check(LedgerReimbursementDisplayOptions.partialDifferenceText(400) == "4\(decimalSeparator)00",
              "whole-unit partial reimbursement difference retains two decimals")
        check(LedgerReimbursementDisplayOptions.partialDifferenceText(405) == "4\(decimalSeparator)05",
              "partial reimbursement difference retains leading zero cents")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("apollocost-claims-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let date = Date(timeIntervalSinceNow: -600), book = LedgerBook(name: "报销虚构本"), other = LedgerBook(name: "隔离本")
        let a = LedgerAccount(name: "虚构垫付", openingBalanceMinor: 100000, bookID: book.id)
        let b = LedgerAccount(name: "虚构收款", openingBalanceMinor: 0, bookID: book.id)
        let category = LedgerCategory(bookID: book.id, name: "服饰", kind: .expense)
        let expense = LedgerEntry(date: date, kind: .expense, amountMinor: 1000, accountID: a.id, category: "服饰", note: "独立虚构支出", bookID: book.id, categoryID: category.id, isReimbursable: true, reimbursementStatus: .pending)
        var trailingZeroClaim = expense
        trailingZeroClaim.amountMinor = 1230
        check(LedgerReimbursementDisplayOptions.matchesManagementRow(trailingZeroClaim, completed: false, query: "12.30", remaining: { 1230 }), "pending displayed amount including trailing zero must match")
        check(LedgerReimbursementDisplayOptions.matchesManagementRow(trailingZeroClaim, completed: false, query: "12.3", remaining: { 1230 }), "pending shortened amount remains searchable")
        check(LedgerReimbursementDisplayOptions.matchesManagementRow(trailingZeroClaim, completed: false, query: "6.30", remaining: { 630 }), "pending displayed remainder is searchable")
        check(!LedgerReimbursementDisplayOptions.matchesManagementRow(trailingZeroClaim, completed: false, query: "14.30", remaining: { 1230 }), "different amount does not match")
        trailingZeroClaim.reimbursementStatus = .completed
        trailingZeroClaim.amountMinor = 600
        trailingZeroClaim.reimbursementAmountMinor = 600
        check(LedgerReimbursementDisplayOptions.matchesManagementRow(trailingZeroClaim, completed: true, query: "6.00", remaining: { 0 }), "completed displayed whole amount must match")
        let unrelated = LedgerEntry(date: date, kind: .income, amountMinor: 777, category: "隔离收入", note: "不能改动", bookID: other.id)
        let seed = LedgerDocument(books: [book,other], accounts: [a,b], categories: [category], tags: [], entries: [expense,unrelated])
        let path = root.appendingPathComponent("claims.json");try LedgerPersistence(fileURL: path).save(seed)
        let store = LedgerStore(fileURL: path);store.selectBook(book.id)
        let before = try Data(contentsOf: path)
        check(store.applyReimbursement(expenseID: expense.id, amountText: "0", date: Date(), accountID: b.id, remainderPolicy: .keepPending, splitsPendingRemainder: true) != nil, "reject zero claim")
        check((try? Data(contentsOf: path)) == before, "failed claim leaves disk unchanged")
        check(store.applyReimbursement(expenseID: expense.id, amountText: "4", date: Date(), accountID: b.id, remainderPolicy: .keepPending, note: "部分虚构报销", splitsPendingRemainder: true) == nil, "partial claim saved")
        let done = store.entries.first { $0.id == expense.id }!, pending = store.pendingReimbursementExpenses.first!
        check(done.amountMinor == 1000 && done.reimbursementStatus == .partial && done.reimbursementAmountMinor == 400, "original principal preserved with four applied")
        check(pending.id == done.id && store.remainingReimbursementMinor(for: done.id) == 600 && pending.note == expense.note && pending.accountID == a.id, "six remaining retains original note and funding")
        check(store.entries.filter { $0.kind == .expense }.reduce(0) { $0 + $1.amountMinor } == 1000, "split preserves total expense principal")
        check(store.balanceMinor(for: a.id) == 99000 && store.balanceMinor(for: b.id) == 400, "split does not debit expense twice")
        check(store.reimbursementIncomeEntries.first?.note == "部分虚构报销", "claim receipt preserves explicit note")
        let snapshot = LedgerStatisticsEngine.snapshot(document: store.searchDocument, scope: LedgerSearchFilter(), period: DateInterval(start: date.addingTimeInterval(-1), end: Date().addingTimeInterval(60)), groupsParents: false)!
        check(snapshot.expense == 0 && snapshot.income == 777 && snapshot.pending == 600 && snapshot.reimbursed == 400 && snapshot.reimbursementIncome == 400, "claim statistics excluded from ordinary income expense")
        check(store.incomeExpenseStatistics(from: date.addingTimeInterval(-1), to: Date().addingTimeInterval(60)).expense == 0 && store.incomeByCategory(from: date.addingTimeInterval(-1), to: Date().addingTimeInterval(60)).isEmpty, "home and category totals exclude claims")
        let refund = store.makeDraft(kind: .refund, defaultAccountID: a.id);refund.sourceExpenseID = pending.id;refund.amountText = "3"
        check(store.save(refund) == nil, "refund on pending split saved")
        check(store.remainingReimbursementMinor(for: pending.id) == 300 && store.balanceMinor(for: a.id) == 99300, "refund reduces eligible amount and restores cash")
        check(store.applyReimbursement(expenseID: pending.id, amountText: "3", date: Date(), accountID: b.id, remainderPolicy: .keepPending, note: "余款虚构报销", splitsPendingRemainder: true) == nil, "remaining claim after refund saved")
        check(store.entries.first { $0.id == pending.id }?.amountMinor == 1000 && store.entries.first { $0.id == pending.id }?.reimbursementStatus == .completed, "full remainder keeps original expense with linked refund three")
        check(store.pendingReimbursementExpenses.isEmpty && store.reimbursementOverviewTotals.reimbursed == 700 && store.reimbursementOverviewTotals.income == 700, "four plus three reimbursed no pending")
        check(store.balanceMinor(for: a.id) + store.balanceMinor(for: b.id) == 100000, "refund and claims restore total original funds")
        let reopened = LedgerStore(fileURL: path);reopened.selectBook(book.id)
        check(Set(reopened.entries.map(\.id)) == Set(store.entries.map(\.id)) && reopened.entries.allSatisfy { item in guard let saved = store.entries.first(where: { $0.id == item.id }) else { return false };return item.amountMinor == saved.amountMinor && item.note == saved.note && item.sourceExpenseID == saved.sourceExpenseID && item.reimbursementStatus == saved.reimbursementStatus && item.reimbursementAmountMinor == saved.reimbursementAmountMinor } && reopened.reimbursementOverviewTotals.reimbursed == 700, "restart preserves split and linked refunds claims")
        let stored = try LedgerPersistence(fileURL: path).loadOrSeed()
        check(stored.entries.first { $0.id == unrelated.id }?.amountMinor == unrelated.amountMinor && stored.entries.first { $0.id == unrelated.id }?.note == unrelated.note, "another book remains exact")
        let after = try Data(contentsOf: path)
        check(store.applyReimbursement(expenseID: pending.id, amountText: "3", date: Date(), accountID: b.id, remainderPolicy: .keepPending, splitsPendingRemainder: true) != nil && (try? Data(contentsOf: path)) == after, "completed claim cannot duplicate receipt")
        // A discount is applied only once across multiple receipts.
        var discounted = seed;var de = expense;de.discountMinor = 200;discounted.entries = [de]
        let dp = root.appendingPathComponent("discounted.json");try LedgerPersistence(fileURL: dp).save(discounted)
        let ds = LedgerStore(fileURL: dp);ds.selectBook(book.id)
        check(ds.applyReimbursement(expenseID: de.id, amountText: "3", date: Date(), accountID: b.id, remainderPolicy: .keepPending, splitsPendingRemainder: true) == nil, "discounted split saves")
        check(ds.entries.filter { $0.kind == .expense }.reduce(0) { $0 + $1.amountMinor - $1.discountMinor } == 800 && ds.remainingReimbursementMinor(for: ds.pendingReimbursementExpenses[0].id) == 500, "discount allocated once and remaining paid amount conserved")
        // Persistence failure must roll back the completed expense, new remainder and receipt together.
        let failPath = root.appendingPathComponent("fail.json");try LedgerPersistence(fileURL: failPath).save(seed)
        let failure = LedgerStore(fileURL: failPath);failure.selectBook(book.id);let original = failure.entries, originalCategories = failure.categories
        try FileManager.default.removeItem(at: failPath);try FileManager.default.createDirectory(at: failPath, withIntermediateDirectories: false)
        check(failure.applyReimbursement(expenseID: expense.id, amountText: "4", date: Date(), accountID: b.id, remainderPolicy: .keepPending, splitsPendingRemainder: true) != nil, "write failure reported")
        check(failure.entries == original && failure.categories == originalCategories, "failed split restores all memory records categories")
        var batchSeed = seed;var secondExpense = expense;secondExpense.id = UUID();secondExpense.amountMinor = 500;secondExpense.note = "第二笔虚构支出";batchSeed.entries = [expense,secondExpense,unrelated]
        let batchPath = root.appendingPathComponent("batch.json");try LedgerPersistence(fileURL: batchPath).save(batchSeed)
        let batch = LedgerStore(fileURL: batchPath);batch.selectBook(book.id)
        let ids: Set<UUID> = [expense.id,secondExpense.id]
        check(batch.applyReplicaBatchReimbursement(expenseIDs: ids, accountID: b.id, date: Date()) == nil, "batch full claim commits")
        check(batch.reimbursementIncomeEntries.count == 1 && batch.reimbursementIncomeEntries[0].amountMinor == 1500 && batch.reimbursementIncomeEntries[0].claimSourceIDs == ids, "one aggregate receipt for both expenses")
        let groupedReceipt = batch.reimbursementIncomeEntries[0]
        check(groupedReceipt.isGroupedReimbursementReceipt && !groupedReceipt.isSingleSourceReimbursementReceipt && groupedReceipt.note.isEmpty, "BJ group count is derived presentation, not a fabricated user remark")
        check(batch.entries.filter { ids.contains($0.id) }.allSatisfy { $0.reimbursementBadge(in: batch.entries, forSearch: true) == "已报销" }, "BJ grouped source rows carry completed status without a per-source receipt amount")
        let linkedSources = LedgerSearchEngine.filter(batch.searchDocument, using: LedgerSearchFilter(entryIDs: groupedReceipt.claimSourceIDs), asOf: Date())
        check(Set(linkedSources.map(\.id)) == ids && linkedSources.allSatisfy { $0.kind == .expense }, "group source-list scope excludes receipt and unrelated book records")
        let groupedBytes = try Data(contentsOf: batchPath)
        check(batch.updateReplicaReimbursementReceipt(receiptID: groupedReceipt.id, amountText: "15", accountID: b.id, date: groupedReceipt.date, note: "") == nil && (try? Data(contentsOf: batchPath)) == groupedBytes, "BL verified two-source group accepts a no-op without changing metadata")
        check(batch.batchMoveRecords(entryIDs: [groupedReceipt.sourceExpenseID!], to: other.id) == nil && batch.entries.filter { ids.contains($0.id) || $0.id == groupedReceipt.id }.allSatisfy { $0.bookID == other.id }, "BU single parent carries full grouped closure")
        check(batch.batchMoveRecords(entryIDs: [secondExpense.id], to: book.id) == nil && batch.balanceMinor(for: b.id) == 1500, "BU another parent returns full group without reposting cash")
        check(batch.pendingReimbursementExpenses.isEmpty && batch.reimbursementOverviewTotals.reimbursed == 1500 && batch.reimbursementOverviewTotals.income == 1500, "batch amounts reconciled")
        let batchReload = LedgerStore(fileURL: batchPath);batchReload.selectBook(book.id)
        check(batchReload.pendingReimbursementExpenses.isEmpty && batchReload.reimbursementOverviewTotals.reimbursed == 1500 && batchReload.reimbursementIncomeEntries[0].reimbursementAllocations?.count == 2, "reload retains allocations for every source")
        batchReload.pendingDeleteID = secondExpense.id;let batchBytes = try Data(contentsOf: batchPath);batchReload.deletePendingEntry()
        check((try? Data(contentsOf: batchPath)) == batchBytes && batchReload.entries.contains { $0.id == secondExpense.id }, "aggregate receipt guards deletion of non-primary source")
        check(batchReload.cancelReplicaReimbursement(expenseIDs: [secondExpense.id]) == nil, "cancel by non-primary batch member")
        check(batchReload.reimbursementIncomeEntries.isEmpty && Set(batchReload.pendingReimbursementExpenses.map(\.id)) == ids && batchReload.balanceMinor(for: b.id) == 0, "cancel reverses entire batch and restores all pending sources")
        check(batch.applyReplicaBatchReimbursement(expenseIDs: ids, accountID: b.id, date: Date()) != nil, "duplicate batch cannot pay completed sources")
        let staleDeleteBytes = try Data(contentsOf: batchPath)
        batch.pendingDeleteID = batch.reimbursementIncomeEntries[0].id;batch.deletePendingEntry()
        check(batch.storageMessage?.contains("其他会话") == true && (try? Data(contentsOf: batchPath)) == staleDeleteBytes,
              "deleting from an old session is rejected after another session cancels the receipt")
        let freshBatch = LedgerStore(fileURL: batchPath);freshBatch.selectBook(book.id)
        check(freshBatch.applyReplicaBatchReimbursement(expenseIDs: ids, accountID: b.id, date: Date()) == nil,
              "fresh session settles both sources for the aggregate receipt deletion check")
        freshBatch.pendingDeleteID = freshBatch.reimbursementIncomeEntries[0].id;freshBatch.deletePendingEntry()
        check(Set(freshBatch.pendingReimbursementExpenses.map(\.id)) == ids && freshBatch.reimbursementOverviewTotals.reimbursed == 0,
              "deleting aggregate receipt recalculates every member")
        check(store.cancelReplicaReimbursement(expenseIDs: [pending.id]) == nil && store.remainingReimbursementMinor(for: pending.id) == 300, "cancel final claim preserves existing refund")
        check(store.cancelReplicaRefunds(expenseID: pending.id) == nil && store.remainingReimbursementMinor(for: pending.id) == 600, "cancel refund restores full pending balance")
        let cancelFailPath = root.appendingPathComponent("cancel-fail.json");try LedgerPersistence(fileURL: cancelFailPath).save(try LedgerPersistence(fileURL: batchPath).loadOrSeed())
        let cancelFailure = LedgerStore(fileURL: cancelFailPath);cancelFailure.selectBook(book.id)
        check(cancelFailure.applyReplicaBatchReimbursement(expenseIDs: ids, accountID: b.id, date: Date()) == nil, "cancellation failure fixture claimed")
        let cancelBefore = cancelFailure.entries
        try FileManager.default.removeItem(at: cancelFailPath);try FileManager.default.createDirectory(at: cancelFailPath, withIntermediateDirectories: false)
        check(cancelFailure.cancelReplicaReimbursement(expenseIDs: [expense.id]) != nil && cancelFailure.entries == cancelBefore, "failed cancel restores aggregate receipt and both source states")
        // Runtime reference: direct settlement10 / cash4 yields a statistical expense6.
        let directPath = root.appendingPathComponent("direct.json");try LedgerPersistence(fileURL: directPath).save(seed)
        let direct = LedgerStore(fileURL: directPath);direct.selectBook(book.id)
        check(direct.applyReimbursement(expenseID: expense.id, amountText: "4", date: Date(), accountID: b.id, remainderPolicy: .closeRemainder, note: "虚构差额备注", splitsPendingRemainder: true) == nil, "direct short claim commits")
        let adjustment = direct.entries.first { $0.isReimbursementAdjustment }!
        check(adjustment.kind == .expense && adjustment.amountMinor == 600 && adjustment.categoryID == category.id && adjustment.note == "虚构差额备注" && adjustment.date == direct.entries.first { $0.id == expense.id }!.date.addingTimeInterval(1), "direct adjustment retains original category and timestamp")
        check(direct.reimbursementOverviewTotals.reimbursed == 1000 && direct.reimbursementOverviewTotals.income == 400 && direct.pendingReimbursementExpenses.isEmpty, "direct settles ten while receiving four")
        check(direct.balanceMinor(for: a.id) == 99000 && direct.balanceMinor(for: b.id) == 400, "direct adjustment never debits funding twice")
        check(!direct.accountLedgerRows(a.id).contains { $0.id == adjustment.id } && direct.accountLedgerRows(a.id).count == 1 && direct.accountLedgerRows(b.id).count == 1, "statistical adjustment excluded from account ledgers")
        check(direct.incomeExpenseStatistics(from: date.addingTimeInterval(-1), to: Date().addingTimeInterval(60)).expense == 600 && direct.budgetSpentMinor(cycle: .month, for: date) == 600, "direct difference counts in expense and budget only")
        let adjustmentDraft = direct.makeDraft(kind: .expense, editing: adjustment.id);adjustmentDraft.excludeFromIncomeExpense = true
        check(direct.save(adjustmentDraft) == nil && direct.entries.first { $0.id == adjustment.id }?.reimbursementAdjustmentReceiptID == adjustment.reimbursementAdjustmentReceiptID && direct.balanceMinor(for: a.id) == 99000, "editing statistical toggle preserves balance exclusion metadata")
        let directReload = LedgerStore(fileURL: directPath);directReload.selectBook(book.id)
        check(directReload.reimbursementOverviewTotals.reimbursed == 1000 && directReload.balanceMinor(for: a.id) == 99000 && directReload.entries.first { $0.id == adjustment.id }?.excludeFromIncomeExpense == true, "restart preserves settled total and adjustment toggle")
        check(directReload.cancelReplicaReimbursement(expenseIDs: [expense.id]) == nil && directReload.entries.allSatisfy { !$0.isReimbursementAdjustment } && directReload.balanceMinor(for: b.id) == 0 && directReload.remainingReimbursementMinor(for: expense.id) == 1000, "cancel direct removes receipt and adjustment together")
        // One aggregate custom receipt and one ordinary adjustment, independent of source counts.
        for (label, cash, expectedExpense, expectedIncome) in [("under",300,1200,0),("over",2000,0,500)] {
            let customPath = root.appendingPathComponent(label + ".json");try LedgerPersistence(fileURL: customPath).save(batchSeed)
            let custom = LedgerStore(fileURL: customPath);custom.selectBook(book.id)
            check(custom.applyReplicaBatchReimbursement(expenseIDs: ids, accountID: b.id, date: Date(), amountText: Money.inputString(Int64(cash))) == nil, label + " batch saves")
            let receipt = custom.reimbursementIncomeEntries[0], differences = custom.entries.filter { $0.isReimbursementAdjustment }
            check(custom.reimbursementIncomeEntries.count == 1 && receipt.amountMinor == Int64(cash) && receipt.claimSourceIDs == ids && receipt.reimbursementAllocations!.values.reduce(0,+) == Int64(cash), label + " actual receipt allocated with all members retained")
            check(custom.reimbursementOverviewTotals.reimbursed == 1500 && custom.pendingReimbursementExpenses.isEmpty, label + " full settlement total independent of receipt")
            check(differences.count == 1 && differences[0].amountMinor == Int64(abs(1500-cash)) && differences[0].category == (cash < 1500 ? "报销支出" : "报销收入"), label + " one aggregate system-category difference")
            check(custom.balanceMinor(for: a.id) == 98500 && custom.balanceMinor(for: b.id) == Int64(cash) && custom.accountLedgerRows(b.id).count == 1, label + " account balances reflect cash receipt once")
            let totals = custom.incomeExpenseStatistics(from: date.addingTimeInterval(-1), to: Date().addingTimeInterval(60))
            check(totals.expense == Int64(expectedExpense) && totals.income == Int64(expectedIncome) && custom.budgetSpentMinor(cycle: .month, for: date) == Int64(expectedExpense), label + " ordinary totals and budget reconcile")
            let reloadedCustom = LedgerStore(fileURL: customPath);reloadedCustom.selectBook(book.id)
            check(reloadedCustom.reimbursementOverviewTotals.reimbursed == 1500 && reloadedCustom.balanceMinor(for: b.id) == Int64(cash), label + " restart settlement preserved")
            if cash < 1500 {
                check(reloadedCustom.cancelReplicaReimbursement(expenseIDs: [secondExpense.id]) == nil && reloadedCustom.entries.allSatisfy { !$0.isReimbursementAdjustment } && reloadedCustom.pendingReimbursementExpenses.count == 2 && reloadedCustom.balanceMinor(for: b.id) == 0, "cancel underpaid zero-allocation member reverses whole batch")
            } else {
                reloadedCustom.pendingDeleteID = receipt.id;reloadedCustom.deletePendingEntry()
                check(reloadedCustom.entries.allSatisfy { !$0.isReimbursementAdjustment } && reloadedCustom.pendingReimbursementExpenses.count == 2 && reloadedCustom.balanceMinor(for: b.id) == 0, "delete overpaid aggregate receipt removes statistical income and resets both sources")
            }
        }
        let customFailPath = root.appendingPathComponent("custom-fail.json");try LedgerPersistence(fileURL: customFailPath).save(batchSeed)
        let customFail = LedgerStore(fileURL: customFailPath);customFail.selectBook(book.id)
        let priorEntries = customFail.entries, priorCategories = customFail.categories, priorBytes = try Data(contentsOf: customFailPath)
        check(customFail.applyReplicaBatchReimbursement(expenseIDs: ids, accountID: b.id, date: Date(), amountText: "bad") != nil && (try? Data(contentsOf: customFailPath)) == priorBytes, "invalid custom amount changes no data")
        try FileManager.default.removeItem(at: customFailPath);try FileManager.default.createDirectory(at: customFailPath, withIntermediateDirectories: false)
        check(customFail.applyReplicaBatchReimbursement(expenseIDs: ids, accountID: b.id, date: Date(), amountText: "3") != nil && customFail.entries == priorEntries && customFail.categories == priorCategories, "custom batch failure rolls back sources receipt adjustment and category")
        for keep in [false, true] {
            let onePath = root.appendingPathComponent(keep ? "single-list-keep.json" : "single-list-direct.json");try LedgerPersistence(fileURL: onePath).save(seed)
            let one = LedgerStore(fileURL: onePath);one.selectBook(book.id)
            check(one.applyReplicaBatchReimbursement(expenseIDs: [expense.id], accountID: nil, date: Date(), amountText: "4", remainderPolicy: keep ? .keepPending : .closeRemainder) == nil, "one selected source supports explicit no-account claim")
            check(one.balanceMinor(for: a.id) == 99000 && one.balanceMinor(for: b.id) == 0, "no-account receipt changes no asset balance")
            check(keep ? one.pendingReimbursementExpenses.count == 1 && one.reimbursementOverviewTotals.reimbursed == 400 && one.entries.filter { $0.isReimbursementAdjustment }.isEmpty : one.pendingReimbursementExpenses.isEmpty && one.reimbursementOverviewTotals.reimbursed == 1000 && one.entries.first { $0.isReimbursementAdjustment }?.categoryID == category.id, "one selected source respects source single partial policy and category")
        }
        // Runtime reference: deleting a difference reverses the cash settlement too.
        let deleteDifferencePath = root.appendingPathComponent("delete-difference.json")
        try LedgerPersistence(fileURL: deleteDifferencePath).save(seed)
        let encodedOther = try LedgerPersistence(fileURL: deleteDifferencePath).loadOrSeed().entries.first { $0.id == unrelated.id }!
        let deleteDifference = LedgerStore(fileURL: deleteDifferencePath);deleteDifference.selectBook(book.id)
        check(deleteDifference.applyReimbursement(expenseID: expense.id, amountText: "15", date: Date(), accountID: a.id, remainderPolicy: .closeRemainder, note: "", splitsPendingRemainder: true) == nil, "single excess fifteen saves")
        let extraIncome = deleteDifference.entries.first { $0.isReimbursementAdjustment }!
        check(extraIncome.kind == .income && extraIncome.amountMinor == 500 && extraIncome.note == expense.note && deleteDifference.balanceMinor(for: a.id) == 100500, "single excess uses source note and counts cash once")
        deleteDifference.pendingDeleteID = extraIncome.id;deleteDifference.deletePendingEntry()
        check(deleteDifference.storageMessage == nil && deleteDifference.reimbursementIncomeEntries.isEmpty && deleteDifference.entries.allSatisfy { !$0.isReimbursementAdjustment } && deleteDifference.remainingReimbursementMinor(for: expense.id) == 1000 && deleteDifference.balanceMinor(for: a.id) == 99000, "difference deletion atomically removes receipt and restores pending source")
        let afterDifferenceReload = LedgerStore(fileURL: deleteDifferencePath);afterDifferenceReload.selectBook(book.id)
        check(afterDifferenceReload.pendingReimbursementExpenses.count == 1 && afterDifferenceReload.searchDocument.entries.contains(encodedOther), "difference deletion survives reload and preserves other book")
        // Runtime reference:10 reimbursed10, then refund3 => applied7, receipt10, ordinary income3.
        let settledRefundPath = root.appendingPathComponent("settled-refund.json")
        try LedgerPersistence(fileURL: settledRefundPath).save(seed)
        let settledRefund = LedgerStore(fileURL: settledRefundPath);settledRefund.selectBook(book.id)
        check(settledRefund.applyReimbursement(expenseID: expense.id, amountText: "10", date: Date(), accountID: a.id, remainderPolicy: .closeRemainder, note: "", splitsPendingRemainder: true) == nil, "full settlement before later refund")
        let lateRefund = settledRefund.makeDraft(kind: .refund, defaultAccountID: a.id);lateRefund.sourceExpenseID = expense.id;lateRefund.amountText = "3"
        check(settledRefund.save(lateRefund) == nil, "post-settlement refund saves")
        let laterDifference = settledRefund.entries.first { $0.isReimbursementAdjustment }!
        check(laterDifference.kind == .income && laterDifference.amountMinor == 300 && laterDifference.note == expense.note && settledRefund.reimbursementOverviewTotals.reimbursed == 700 && settledRefund.reimbursementOverviewTotals.income == 1000 && settledRefund.balanceMinor(for: a.id) == 100300, "later refund reconciles applied receipt difference and balance")
        let laterStats = settledRefund.incomeExpenseStatistics(from: date.addingTimeInterval(-1), to: Date().addingTimeInterval(60))
        check(laterStats.income == 300 && laterStats.expense == 0 && settledRefund.accountLedgerRows(a.id).count == 3, "later difference counts only in ordinary income not account ledger")
        let settledReload = LedgerStore(fileURL: settledRefundPath);settledReload.selectBook(book.id)
        check(settledReload.entries.contains { $0.id == laterDifference.id && $0.amountMinor == 300 } && settledReload.reimbursementOverviewTotals.reimbursed == 700, "post-settlement reconciliation survives reload")
        let editLaterRefund = settledReload.makeDraft(kind: .refund, editing: settledRefund.entries.first { $0.kind == .refund }!.id);editLaterRefund.amountText = "5"
        check(settledReload.save(editLaterRefund) == nil && settledReload.entries.first { $0.id == laterDifference.id }?.amountMinor == 500, "refund edit updates existing linked difference")
        check(settledReload.cancelReplicaRefunds(expenseID: expense.id) == nil && settledReload.entries.allSatisfy { !$0.isReimbursementAdjustment } && settledReload.reimbursementOverviewTotals.reimbursed == 1000 && settledReload.balanceMinor(for: a.id) == 100000, "cancel later refund restores settled total and removes difference")
        let again = settledReload.makeDraft(kind: .refund, defaultAccountID: a.id);again.sourceExpenseID = expense.id;again.amountText = "3"
        check(settledReload.save(again) == nil, "second later refund saves")
        settledReload.pendingDeleteID = settledReload.entries.first { $0.kind == .refund }!.id;settledReload.deletePendingEntry()
        check(settledReload.entries.allSatisfy { !$0.isReimbursementAdjustment } && settledReload.reimbursementOverviewTotals.reimbursed == 1000, "deleting linked refund reconciles difference too")
        // Match the retained original iCost ClaimDelta1124 observations, including two refunds.
        let pairedPath = root.appendingPathComponent("paired-original-two-refunds.json")
        try LedgerPersistence(fileURL: pairedPath).save(seed)
        let paired = LedgerStore(fileURL: pairedPath);paired.selectBook(book.id)
        let pairedOtherBefore = paired.searchDocument.entries.first { $0.id == unrelated.id }!
        var normalizedOther = unrelated
        normalizedOther.date = pairedOtherBefore.date;normalizedOther.createdAt = pairedOtherBefore.createdAt;normalizedOther.updatedAt = pairedOtherBefore.updatedAt
        check(normalizedOther == pairedOtherBefore, "seed roundtrip differences are confined to timestamps")
        check(paired.applyReimbursement(expenseID: expense.id, amountText: "6", date: Date(), accountID: b.id, remainderPolicy: .closeRemainder, note: "", splitsPendingRemainder: true) == nil, "paired original: close ten with six")
        let pairedReceiptID = paired.entries.first { $0.sourceExpenseID == expense.id && $0.kind == .income }!.id
        let pairedDifferenceID = paired.entries.first { $0.isReimbursementAdjustment }!.id
        check(paired.entries.first { $0.id == pairedDifferenceID }.map { $0.kind == .expense && $0.amountMinor == 400 } == true, "paired original: initial four expense")
        let first = paired.makeDraft(kind: .refund, defaultAccountID: a.id);first.sourceExpenseID = expense.id;first.amountText = "2"
        check(paired.save(first) == nil && paired.entries.first { $0.id == pairedDifferenceID }.map { $0.kind == .expense && $0.amountMinor == 200 } == true, "paired original: two refund leaves two expense")
        let second = paired.makeDraft(kind: .refund, defaultAccountID: a.id);second.sourceExpenseID = expense.id;second.amountText = "3"
        check(paired.save(second) == nil && paired.entries.first { $0.id == pairedDifferenceID }.map { $0.kind == .income && $0.amountMinor == 100 } == true, "paired original: further three refund turns difference into one income")
        let pairedReload = LedgerStore(fileURL: pairedPath);pairedReload.selectBook(book.id)
        check(pairedReload.entries.filter { $0.kind == .refund && $0.sourceExpenseID == expense.id }.count == 2 && pairedReload.entries.contains { $0.id == pairedReceiptID && $0.amountMinor == 600 }, "paired original: refunds and receipt survive reload")
        check(pairedReload.cancelReplicaRefunds(expenseID: expense.id) == nil && pairedReload.entries.first { $0.id == pairedDifferenceID }.map { $0.kind == .expense && $0.amountMinor == 400 } == true, "paired original: cancel both refunds restores four expense")
        check(pairedReload.entries.contains { $0.id == pairedReceiptID && $0.amountMinor == 600 }, "paired original: receipt remains intact")
        check(pairedReload.searchDocument.entries.contains(pairedOtherBefore), "paired original: initialized other book record remains intact")
        let timingPath = root.appendingPathComponent("same-second.json")
        try LedgerPersistence(fileURL: timingPath).save(seed)
        let timing = LedgerStore(fileURL: timingPath);timing.selectBook(book.id)
        for label in ["time-a", "time-b"] {
            let draft = timing.makeDraft(kind: .expense, defaultAccountID: a.id)
            draft.amountText = "6";draft.note = label;draft.isReimbursable = true
            check(timing.save(draft) == nil, "timing fixture created")
        }
        let timed = timing.entries.filter { $0.note == "time-a" || $0.note == "time-b" }.sorted { $0.id.uuidString < $1.id.uuidString }
        let baseSecond = floor(Date().timeIntervalSince1970) - 60
        for (index, row) in timed.enumerated() {
            let edit = timing.makeDraft(kind: .expense, editing: row.id)
            edit.date = Date(timeIntervalSince1970: baseSecond + (index == 0 ? 0.8 : 0.2))
            check(timing.save(edit) == nil, "timing fixture edited")
        }
        let timingCopy = root.appendingPathComponent("same-second-copy.json")
        try Data(contentsOf: timingPath).write(to: timingCopy)
        let timingReload = LedgerStore(fileURL: timingCopy);timingReload.selectBook(book.id)
        let timedIDs = Set(timed.map(\.id))
        check(timing.applyReplicaBatchReimbursement(expenseIDs: timedIDs, accountID: b.id, date: Date(), amountText: "3") == nil, "same-second live batch")
        check(timingReload.applyReplicaBatchReimbursement(expenseIDs: timedIDs, accountID: b.id, date: Date(), amountText: "3") == nil, "same-second reloaded batch")
        let liveAllocations = timing.reimbursementIncomeEntries.first { $0.claimSourceIDs == timedIDs }!.reimbursementAllocations!
        let reloadedAllocations = timingReload.reimbursementIncomeEntries.first { $0.claimSourceIDs == timedIDs }!.reimbursementAllocations!
        check(liveAllocations == reloadedAllocations, "same-second allocations do not change after reload")
        // Reconciliation may cross from expense to income as the refundable net shrinks.
        let crossingPath = root.appendingPathComponent("batch-crossing.json");try LedgerPersistence(fileURL: crossingPath).save(batchSeed)
        let crossing = LedgerStore(fileURL: crossingPath);crossing.selectBook(book.id)
        check(crossing.applyReplicaBatchReimbursement(expenseIDs: ids, accountID: b.id, date: Date(), amountText: "10") == nil, "underpaid batch before refund")
        let batchDifferenceID = crossing.entries.first { $0.isReimbursementAdjustment }!.id
        let crossingRefund = crossing.makeDraft(kind: .refund, defaultAccountID: a.id);crossingRefund.sourceExpenseID = expense.id;crossingRefund.amountText = "10"
        check(crossing.save(crossingRefund) == nil && crossing.entries.first { $0.id == batchDifferenceID }?.kind == .income && crossing.entries.first { $0.id == batchDifferenceID }?.amountMinor == 500, "batch refund can change difference sign without duplicate adjustment")
        crossing.pendingDeleteID = batchDifferenceID;crossing.deletePendingEntry()
        check(crossing.reimbursementIncomeEntries.isEmpty && crossing.entries.allSatisfy { !$0.isReimbursementAdjustment } && crossing.balanceMinor(for: b.id) == 0 && crossing.entries.contains { $0.kind == .refund && $0.sourceExpenseID == expense.id }, "deleting batch difference reverses all receipts and preserves refund")
        // Persistence failure must restore category creation along with every entry.
        let failedRefundPath = root.appendingPathComponent("refund-write-failure.json");try LedgerPersistence(fileURL: failedRefundPath).save(seed)
        let failedRefund = LedgerStore(fileURL: failedRefundPath);failedRefund.selectBook(book.id)
        check(failedRefund.applyReimbursement(expenseID: expense.id, amountText: "10", date: Date(), accountID: a.id, remainderPolicy: .closeRemainder, note: "", splitsPendingRemainder: true) == nil, "failure fixture starts settled")
        let failedEntries = failedRefund.entries, failedCategories = failedRefund.categories
        try FileManager.default.removeItem(at: failedRefundPath);try FileManager.default.createDirectory(at: failedRefundPath, withIntermediateDirectories: false)
        let failedDraft = failedRefund.makeDraft(kind: .refund, defaultAccountID: a.id);failedDraft.sourceExpenseID = expense.id;failedDraft.amountText = "3"
        check(failedRefund.save(failedDraft) != nil && failedRefund.entries == failedEntries && failedRefund.categories == failedCategories, "post-settlement refund failure rolls back receipt source difference category and refund")
        let noFundingPath = root.appendingPathComponent("difference-no-funding.json");try LedgerPersistence(fileURL: noFundingPath).save(seed)
        let noFunding = LedgerStore(fileURL: noFundingPath);noFunding.selectBook(book.id)
        check(noFunding.applyReplicaBatchReimbursement(expenseIDs: [expense.id], accountID: nil, date: Date(), amountText: "15") == nil, "unfunded excess settlement saves")
        let noFundingDifference = noFunding.entries.first { $0.isReimbursementAdjustment }!
        let toggleDifference = noFunding.makeDraft(kind: .income, editing: noFundingDifference.id);toggleDifference.excludeFromIncomeExpense = true
        check(noFunding.save(toggleDifference) == nil && noFunding.entries.first { $0.id == noFundingDifference.id }?.excludeFromIncomeExpense == true && noFunding.balanceMinor(for: a.id) == 99000, "unfunded statistical income toggle preserves no-account cash semantics")
        print("PASS: \(checks) isolated source-equivalent claim checks")
    }

    private static func verifyReimbursementWriteScope() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("apollocost-claim-scope-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var checks = 0
        func require(_ condition: @autoclosure () throws -> Bool, _ label: String) throws {
            guard try condition() else {
                throw NSError(domain: "ReimbursementWriteScope", code: 1, userInfo: [NSLocalizedDescriptionKey: label])
            }
            checks += 1
            print("PASS: \(label)")
        }

        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let book = LedgerBook(name: "虚构甲报销", createdAt: date)
        let other = LedgerBook(name: "虚构乙报销", createdAt: date, sortOrder: 1)
        let sourceCash = LedgerAccount(name: "虚构垫付", openingBalanceMinor: 10_000, bookID: book.id)
        let otherCash = LedgerAccount(name: "虚构乙现金", openingBalanceMinor: 20_000, bookID: other.id)
        let destination = LedgerAccount(name: "虚构收款", openingBalanceMinor: 200, bookID: book.id)
        let category = LedgerCategory(bookID: book.id, name: "购物", kind: .expense)
        let otherCategory = LedgerCategory(bookID: other.id, name: "虚构收入", kind: .income)
        let incomeCategory = LedgerCategory(bookID: book.id, name: "报销收入", kind: .income, isReimbursementSystemCategory: true)
        let differenceCategory = LedgerCategory(bookID: book.id, name: "报销支出", kind: .expense, isReimbursementSystemCategory: true)
        func payable(_ minor: Int64, _ label: String, offset: Double = 0) -> LedgerEntry {
            LedgerEntry(date: date.addingTimeInterval(offset), kind: .expense, amountMinor: minor, accountID: sourceCash.id,
                        category: category.name, note: label, bookID: book.id, categoryID: category.id,
                        isReimbursable: true, reimbursementStatus: .pending, createdAt: date, updatedAt: date)
        }
        let first = payable(600, "虚构分组垫付甲")
        let second = payable(400, "虚构分组垫付乙", offset: 60)
        let history = payable(150, "虚构未选历史报销")
        let historyRefund = LedgerEntry(date: date, kind: .refund, amountMinor: 150, accountID: sourceCash.id, sourceExpenseID: history.id,
                                        category: "退款", note: "虚构未选历史退款", bookID: book.id, createdAt: date, updatedAt: date)
        let outside = LedgerEntry(date: date, kind: .income, amountMinor: 250, accountID: otherCash.id,
                                  category: otherCategory.name, note: "虚构乙账收入", bookID: other.id,
                                  categoryID: otherCategory.id, createdAt: date, updatedAt: date)
        let original = LedgerDocument(books: [book, other], accounts: [sourceCash, otherCash, destination],
                                      categories: [category, otherCategory, incomeCategory, differenceCategory], tags: [],
                                      entries: [history, first, outside, historyRefund, second])
        let file = root.appendingPathComponent("ledger.json")
        let persistence = LedgerPersistence(fileURL: file)
        try persistence.save(original)
        let suite = "ApolloCost.ReimbursementWriteScope." + UUID().uuidString
        let preferences = UserDefaults(suiteName: suite)!
        defer { preferences.removePersistentDomain(forName: suite) }
        let store = LedgerStore(fileURL: file, preferences: preferences)
        let ids: Set<UUID> = [first.id, second.id]
        let settlement = date.addingTimeInterval(120)
        try require(store.entries.first { $0.id == history.id }?.reimbursementStatus == .refunded,
                    "the fixture projects only the historical reimbursement status")
        let pending = store.captureReimbursementSelection(expenseIDs: ids, completed: false)
        try require(pending != nil, "both selected pending sources can be captured")
        try require(store.applyReplicaBatchReimbursement(expenseIDs: ids, accountID: destination.id, date: settlement,
                                                         amountText: "8", expectedSelection: pending) == nil,
                    "two sources settle into one grouped receipt")
        let settled = try persistence.loadOrSeed()
        let receipt = settled.entries.first { $0.isGroupedReimbursementReceipt }!
        let difference = settled.entries.first { $0.isReimbursementAdjustment }!
        func originalRowsRemain(_ document: LedgerDocument) -> Bool {
            document.entries.filter { !ids.contains($0.id) && !$0.isReimbursementReceipt && !$0.isReimbursementAdjustment } ==
                [history, outside, historyRefund] &&
                Array(document.entries.prefix(original.entries.count)).map(\.id) == original.entries.map(\.id) &&
                document.accounts == original.accounts && document.books == original.books &&
                document.categories == original.categories && document.tags == original.tags
        }
        try require(originalRowsRemain(settled), "settlement leaves raw history, cross-book objects and order intact")
        try require(receipt.amountMinor == 800 && difference.amountMinor == 200 &&
                    difference.reimbursementAdjustmentReceiptID == receipt.id && store.balanceMinor(for: destination.id) == 1_000,
                    "group cash and the statistical remainder are kept separate")
        try require(store.updateReplicaReimbursementReceipt(receiptID: receipt.id, amountText: "8", accountID: destination.id,
                                                           date: settlement, note: "虚构编辑备注") == nil,
                    "group receipt note can be updated")
        let annotated = try persistence.loadOrSeed()
        try require(originalRowsRemain(annotated) && annotated.entries.first { $0.id == difference.id } == difference,
                    "note-only edit keeps the difference and unrelated objects intact")
        try require(store.updateReplicaReimbursementReceipt(receiptID: receipt.id, amountText: "9", accountID: destination.id,
                                                           date: settlement, note: "虚构编辑备注") == nil,
                    "group receipt amount can be updated")
        let changed = try persistence.loadOrSeed()
        try require(originalRowsRemain(changed) && changed.entries.first { $0.id == difference.id }?.amountMinor == 100 &&
                    store.balanceMinor(for: destination.id) == 1_100, "receipt value and difference change without rewriting other rows")
        let stale = LedgerStore(fileURL: file, preferences: preferences)
        let completed = store.captureReimbursementSelection(expenseIDs: [first.id], completed: true)
        try require(completed != nil &&
                    store.cancelReplicaReimbursement(expenseIDs: [first.id], expectedSelection: completed) == nil,
                    "cancelling a selected member reverses the grouped receipt")
        let cancelled = try persistence.loadOrSeed()
        var expected = original
        for index in expected.entries.indices where ids.contains(expected.entries[index].id) {
            expected.entries[index].updatedAt = cancelled.entries[index].updatedAt
        }
        try require(cancelled == expected && store.balanceMinor(for: destination.id) == 200 &&
                    store.remainingReimbursementMinor(for: first.id) == 600 &&
                    store.remainingReimbursementMinor(for: second.id) == 400,
                    "cancellation removes only both group artifacts and restores the two sources and cash")
        let bytes = try Data(contentsOf: file)
        try require(stale.cancelReplicaReimbursement(expenseIDs: [first.id])?.contains("其他会话") == true &&
                    (try Data(contentsOf: file)) == bytes, "a stale cancellation cannot rewrite the newer document")
        let reopened = LedgerStore(fileURL: file, preferences: preferences)
        try require(reopened.balanceMinor(for: destination.id) == 200 && reopened.pendingReimbursementExpenses.count == 2 &&
                    reopened.entries.first { $0.id == history.id }?.reimbursementStatus == .refunded &&
                    (try Data(contentsOf: file)) == bytes, "reopen retains the group cancellation and original history")
        print("PASS: \(checks) targeted reimbursement write-scope checks")
    }
}
