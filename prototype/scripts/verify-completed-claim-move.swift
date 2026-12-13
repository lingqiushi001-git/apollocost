import Foundation

@main struct CompletedClaimMoveChecks {
    @MainActor static func main() throws {
        var checks = 0
        func check(_ ok: Bool, _ label: String) { precondition(ok, label); checks += 1 }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("apollocost-completed-move-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = LedgerBook(name: "实验全额报销源"), target = LedgerBook(name: "实验全额报销目标"), other = LedgerBook(name: "实验不变账本")
        let a = LedgerAccount(name: "实验垫付", openingBalanceMinor: 10000, bookID: source.id)
        let b = LedgerAccount(name: "实验入账", openingBalanceMinor: 0, bookID: source.id)
        let category = LedgerCategory(bookID: source.id, name: "实验烟酒", kind: .expense)
        let untouchedCategory = LedgerCategory(bookID: other.id, name: "实验不变收入", kind: .income)
        let date = Date(timeIntervalSinceNow: -600)
        let expense = LedgerEntry(date: date, kind: .expense, amountMinor: 1000, accountID: a.id, category: category.name, note: "实验全额迁移-支出", bookID: source.id, categoryID: category.id, isReimbursable: true, reimbursementStatus: .pending)
        let untouched = LedgerEntry(date: date, kind: .income, amountMinor: 777, category: untouchedCategory.name, note: "实验不变记录", bookID: other.id, categoryID: untouchedCategory.id)
        let seed = LedgerDocument(books: [source,target,other], accounts: [a,b], categories: [category,untouchedCategory], tags: [], entries: [expense,untouched])
        for sameAccount in [true,false] {
            let path = root.appendingPathComponent(sameAccount ? "same.json" : "different.json")
            try LedgerPersistence(fileURL: path).save(seed)
            let store = LedgerStore(fileURL: path); store.selectBook(source.id)
            let funding = sameAccount ? a.id : b.id
            check(store.applyReimbursement(expenseID: expense.id, amountText: "10", date: Date(), accountID: funding, remainderPolicy: .closeRemainder, note: "实验全额迁移-报销", splitsPendingRemainder: true) == nil, "create actual full receipt")
            let settled = try LedgerPersistence(fileURL: path).loadOrSeed()
            let savedUntouched = settled.entries.first { $0.id == untouched.id }!
            let parent = settled.entries.first { $0.id == expense.id }!, receipt = settled.entries.first { $0.isClaimIncome(for: expense.id) }!
            check(parent.reimbursementBadge(in: settled.entries) == "全额报销" && receipt.isReimbursementReceipt, "BA full badge and receipt classification")
            check(receipt.isSingleSourceReimbursementReceipt && LedgerSearchEngine.incomeComponent(receipt, document: settled) == nil, "single receipt uses dedicated detail and stays out of ordinary income drilldown")
            var groupedReceipt = receipt; groupedReceipt.reimbursementBatchID = UUID(); groupedReceipt.reimbursementAllocations = [parent.id.uuidString: 1000]
            check(groupedReceipt.isReimbursementReceipt && !groupedReceipt.isSingleSourceReimbursementReceipt, "grouped receipt does not inherit unverified single-source detail")
            check(parent.reimbursementStatus == .completed && parent.reimbursementAmountMinor == 1000 && receipt.amountMinor == 1000, "full settlement has exactly ten principal and receipt")
            check(store.batchMoveRecords(entryIDs: [expense.id], to: target.id) == nil, "BA select only parent moves closure")
            let moved = try LedgerPersistence(fileURL: path).loadOrSeed()
            let movedParent = moved.entries.first { $0.id == parent.id }!, movedReceipt = moved.entries.first { $0.id == receipt.id }!
            check(movedParent.bookID == target.id && movedReceipt.bookID == target.id && moved.entries.count == settled.entries.count, "both original identities move without duplication")
            var expectedParent = parent; expectedParent.bookID = target.id; expectedParent.categoryID = movedParent.categoryID; expectedParent.category = movedParent.category; expectedParent.updatedAt = movedParent.updatedAt
            var expectedReceipt = receipt; expectedReceipt.bookID = target.id; expectedReceipt.categoryID = movedReceipt.categoryID; expectedReceipt.category = movedReceipt.category; expectedReceipt.updatedAt = movedReceipt.updatedAt
            expectedParent.retainAccountPostings([a.id])
            expectedReceipt.retainAccountPostings([funding])
            check(movedParent == expectedParent && movedReceipt == expectedReceipt, "all financial metadata links dates notes and flags preserved")
            check(moved.entries.first { $0.id == untouched.id } == savedUntouched && moved.books == settled.books && moved.tags == settled.tags, "other book record books and tags untouched")
            check(store.balanceMinor(for: a.id, in: source.id) == (sameAccount ? 10000 : 9000) && store.balanceMinor(for: b.id, in: source.id) == (sameAccount ? 0 : 1000), "cash endpoints unchanged by migration")
            check(movedParent.reimbursementBadge(in: moved.entries) == "全额报销", "badge follows relationship after migration")
            let summary = LedgerSearchEngine.summary([movedParent,movedReceipt], document: moved)!
            check(summary.expense == 0 && summary.income == 0 && summary.reimbursed == 1000 && summary.reimbursementIncome == 1000, "no ordinary income or spending is manufactured")
            let reopened = LedgerStore(fileURL: path); reopened.selectBook(target.id)
            check(reopened.reimbursementOverviewTotals.reimbursed == 1000 && reopened.reimbursementOverviewTotals.income == 1000, "restart retains settlement totals")
            check(reopened.batchMoveRecords(entryIDs: [parent.id], to: source.id) == nil, "BA reverse selected parent carries receipt")
            let returned = try LedgerPersistence(fileURL: path).loadOrSeed()
            check(returned.entries.first { $0.id == parent.id }?.categoryID == parent.categoryID && returned.entries.first { $0.id == receipt.id }?.categoryID == receipt.categoryID && returned.entries.filter { $0.id == parent.id || $0.id == receipt.id }.allSatisfy { $0.bookID == source.id }, "reverse reuses both source category identities")
            check(reopened.cancelReplicaReimbursement(expenseIDs: [parent.id]) == nil, "cancel after roundtrip still follows original link")
            check(reopened.entries.first { $0.id == parent.id }?.reimbursementStatus == .pending && !reopened.entries.contains { $0.id == receipt.id } && reopened.balanceMinor(for: a.id) == 9000 && reopened.balanceMinor(for: b.id) == 0, "cancel removes cash receipt exactly once")
            reopened.pendingDeleteID = parent.id; reopened.deletePendingEntry()
            check(reopened.balanceMinor(for: a.id) == 10000 && reopened.balanceMinor(for: b.id) == 0 && reopened.searchDocument.entries.contains(savedUntouched), "cleanup restores opening balances and other book")
            if sameAccount {
                for mode in ["missing-receipt","duplicate","receipt-amount","parent-amount","partial","closed","parent-batch","receipt-batch","allocation","cross-book","refund","adjustment","fx","foreign-endpoint","receipt-only","receipt-category","fee"] {
                    var bad = settled
                    let p = bad.entries.firstIndex { $0.id == parent.id }!, r = bad.entries.firstIndex { $0.id == receipt.id }!
                    switch mode {
                    case "missing-receipt": bad.entries.remove(at: r)
                    case "duplicate": var copy = receipt; copy.id = UUID(); bad.entries.append(copy)
                    case "receipt-amount": bad.entries[r].amountMinor = 999
                    case "parent-amount": bad.entries[p].reimbursementAmountMinor = 999
                    case "partial": bad.entries[p].reimbursementStatus = .partial
                    case "closed": bad.entries[p].reimbursementStatus = .closed
                    case "parent-batch": bad.entries[p].reimbursementBatchID = UUID()
                    case "receipt-batch": bad.entries[r].reimbursementBatchID = UUID()
                    case "allocation": bad.entries[r].reimbursementAllocations = [parent.id.uuidString: 1000]
                    case "cross-book": bad.entries[r].bookID = other.id
                    case "refund": bad.entries.append(LedgerEntry(date: date, kind: .refund, amountMinor: 1, accountID: a.id, sourceExpenseID: parent.id, category: "实验退款", note: "实验退款", bookID: source.id))
                    case "adjustment": var diff = untouched; diff.id = UUID(); diff.bookID = source.id; diff.reimbursementAdjustmentReceiptID = receipt.id; bad.entries.append(diff)
                    case "fx": bad.entries[r].currencyCode = "USD"; bad.entries[r].originalAmountMinor = 100; bad.entries[r].exchangeRate = "10"
                    case "foreign-endpoint": bad.accounts[0].currencyCode = "USD"
                    case "receipt-category": bad.entries[r].categoryID = UUID(); bad.entries[r].category = "实验不存在分类"
                    case "fee": bad.entries[p].feeMinor = 1
                    default: break
                    }
                    let file = root.appendingPathComponent(mode + ".json")
                    if ["receipt-amount", "receipt-batch", "allocation", "cross-book"].contains(mode) {
                        do { try LedgerPersistence(fileURL: file).save(bad); preconditionFailure(mode) }
                        catch CocoaError.fileReadCorruptFile {
                            check(!FileManager.default.fileExists(atPath: file.path), "reject invalid v45 receipt: " + mode)
                        }
                        continue
                    }
                    try LedgerPersistence(fileURL: file).save(bad)
                    let rejected = LedgerStore(fileURL: file); rejected.selectBook(source.id); let bytes = try Data(contentsOf: file)
                    let ids: Set<UUID> = [mode == "receipt-only" ? receipt.id : parent.id]
                    check(rejected.batchMoveRecords(entryIDs: ids, to: target.id) != nil && (try? Data(contentsOf: file)) == bytes, "unsupported closure writes nothing: " + mode)
                }
                let failPath = root.appendingPathComponent("failed-save.json"); try LedgerPersistence(fileURL: failPath).save(settled)
                let failing = LedgerStore(fileURL: failPath); failing.selectBook(source.id); let prior = failing.searchDocument
                try FileManager.default.removeItem(at: failPath); try FileManager.default.createDirectory(at: failPath, withIntermediateDirectories: false)
                check(failing.batchMoveRecords(entryIDs: [parent.id], to: target.id) != nil && failing.searchDocument.entries == prior.entries && failing.searchDocument.accounts == prior.accounts && failing.searchDocument.categories == prior.categories, "failed persistence rolls back complete closure and copied categories")
            }
        }
        print("PASS: \(checks) isolated completed-claim batch-move checks")
    }
}
