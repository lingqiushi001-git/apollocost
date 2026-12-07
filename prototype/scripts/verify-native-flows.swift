import Foundation

@main struct NativeFlowChecks {
    @MainActor static func main() throws {
        var count = 0
        func check(_ value: Bool, _ label: String) { precondition(value, label);count += 1 }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("apollocost-native-flow-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("ledger.json")
        let store = LedgerStore(fileURL: path), book = store.activeBookID!
        let baseline = try LedgerPersistence(fileURL: path).loadOrSeed(), baseTotal = store.totalBalanceMinor
        let start = Date.distantPast, end = Date.distantFuture
        let baseStats = store.incomeExpenseStatistics(from: start, to: end)
        check(store.createReplicaAccount(name: "实验美元流程", note: "", typeID: "现金钱包", balanceText: "10", currencyCode: "USD", ownerBookID: book, includesInAssets: true, selectableForRecords: true, valuationRate: "6.68507154") == nil, "native source account creates")
        let id = store.accounts.first { $0.name == "实验美元流程" }!.id
        let draft = store.makeDraft(kind: .expense)
        store.selectRecordAccount(id, draft: draft)
        check(draft.currencyCode == "USD" && draft.exchangeRate == "6.68507154", "selecting dollar account sets currency and validated snapshot")
        draft.amountText = "1";draft.note = "实验美元支出";draft.category = baseline.categories.first { $0.kind == .expense }!.name
        check(store.save(draft) == nil, "native expense saves")
        let expense = store.entries.first { $0.note == "实验美元支出" }!
        check(expense.amountMinor == 669 && expense.originalAmountMinor == 100 && expense.currencyCode == "USD", "base statistics cents distinct from native original cents")
        check(store.balanceMinor(for: id) == 900 && store.assetBalanceMinor(for: id) == 6017 && store.totalBalanceMinor == baseTotal + 6017, "source nine dollars valued directly at sixty point seventeen")
        check(store.incomeExpenseStatistics(from: start, to: end).expense == baseStats.expense + 669, "expense statistics are base currency")
        check(LedgerCurrency.displayEntryAmount(expense) == "$1.00", "main row uses original nominal amount")
        let next = store.makeDraft(kind: .income)
        check(next.accountID == id && next.currencyCode == "USD", "next income form retains last successful native account in session")
        next.category = baseline.categories.first { $0.kind == .income }!.name
        next.amountText = "1";next.note = "实验美元收入"
        check(store.save(next) == nil, "native income saves")
        check(store.balanceMinor(for: id) == 1000 && store.totalBalanceMinor == baseTotal + 6685, "source income roundtrip restores ten native dollars")
        check(store.incomeExpenseStatistics(from: start, to: end).income == baseStats.income + 669, "income statistics use converted cents")
        let rows = store.accountLedgerRows(id)
        check(rows.count == 2 && Set(rows.compactMap(\.change)) == Set([Int64(-100),100]) && Set(rows.map(\.balance)) == Set([Int64(900),1000]), "running balances and movement values use native cents")
        check(store.accountFlowTotal(rows, incoming: true) == 100 && store.accountFlowTotal(rows, incoming: false) == 100, "monthly and daily flows remain native")
        let reload = LedgerStore(fileURL: path)
        check(reload.storageMessage == nil && reload.balanceMinor(for: id) == 1000 && reload.assetBalanceMinor(for: id) == 6685, "native transaction document reloads without rejection")
        let edit = reload.makeDraft(kind: .expense, editing: expense.id)
        check(edit.amountText == "1" && edit.currencyCode == "USD", "detail editing starts with original amount and currency")
        edit.note = "实验美元支出编辑"
        check(reload.save(edit) == nil && reload.balanceMinor(for: id) == 1000, "note edit never re-converts native balance")
        var bytes = try Data(contentsOf: path)
        let bad = reload.makeDraft(kind: .expense, defaultAccountID: id);bad.amountText = "1";bad.currencyCode = "HKD"
        check(reload.save(bad) != nil && (try? Data(contentsOf: path)) == bytes, "mismatched native currency rejected without write")
        bad.currencyCode = "USD";bad.exchangeRate = "0"
        check(reload.save(bad) != nil && (try? Data(contentsOf: path)) == bytes, "invalid rate preserves bytes")
        bad.exchangeRate = "6.68507154";bad.isReimbursable = true
        check(reload.save(bad) != nil && (try? Data(contentsOf: path)) == bytes, "unverified native claim flow stays protected")
        bad.isReimbursable = false;bad.discountText = "0.01";bad.discountAccountID = id
        check(reload.save(bad) != nil && (try? Data(contentsOf: path)) == bytes, "native discount remains protected")
        check(reload.batchMarkRecords(entryIDs: [expense.id], excludeIncomeExpense: false, excludeBudget: false, pendingReimbursement: true) != nil && (try? Data(contentsOf: path)) == bytes, "batch marking cannot bypass native claim guard")
        let cny = reload.accounts.first { $0.currencyCode == "CNY" }!.id
        let switchDraft = reload.makeDraft(kind: .income, defaultAccountID: id)
        reload.selectRecordAccount(cny, draft: switchDraft)
        check(switchDraft.currencyCode == "CNY" && switchDraft.exchangeRate == nil, "switching native form back to CNY clears native rate")
        let continued = reload.makeDraft(kind: .income, defaultAccountID: id);continued.category = baseline.categories.first { $0.kind == .income }!.name;continued.amountText = "1";continued.note = "实验继续"
        check(reload.saveAndPrepareNext(continued) == nil && continued.accountID == id && continued.currencyCode == "USD" && continued.amountText.isEmpty, "save-and-continue retains native context without amount")
        bytes = try Data(contentsOf: path)
        let excessive = reload.makeDraft(kind: .income, defaultAccountID: id);excessive.amountText = "92233720368547758.07";excessive.exchangeRate = "1"
        check(reload.save(excessive) != nil && (try? Data(contentsOf: path)) == bytes, "native balance overflow rolls back before publication")
        var corrupt = try LedgerPersistence(fileURL: path).loadOrSeed()
        let index = corrupt.entries.firstIndex { $0.id == expense.id }!
        corrupt.entries[index].amountMinor += 1
        let corruptPath = root.appendingPathComponent("corrupt.json")
        try LedgerPersistence(fileURL: corruptPath).save(corrupt)
        let corruptBytes = try Data(contentsOf: corruptPath), blocked = LedgerStore(fileURL: corruptPath)
        check(blocked.storageMessage != nil && (try? Data(contentsOf: corruptPath)) == corruptBytes, "inconsistent native/base metadata is readonly on load")
        for entry in reload.entries.filter({ $0.accountID == id }) { reload.pendingDeleteID = entry.id;reload.deletePendingEntry() }
        check(reload.deleteAccountSafely(id) == nil, "new flow records and new account clean")
        let final = try LedgerPersistence(fileURL: path).loadOrSeed()
        check(final.accounts == baseline.accounts && final.entries == baseline.entries && final.categories == baseline.categories && final.tags == baseline.tags && final.books == baseline.books, "all five original collections exact after cleanup")
        print("PASS: \(count) isolated native foreign-flow checks")
    }
}
