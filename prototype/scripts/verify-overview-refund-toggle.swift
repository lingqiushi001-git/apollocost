import Foundation

@main @MainActor enum OverviewRefundToggleChecks {
    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("ApolloOverviewRefund-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let path = root.appendingPathComponent("ledger.json")
        let prefs = try LedgerFilePreferences(fileURL: root.appendingPathComponent("ledger.preferences.json"))
        let book = LedgerBook(name: "独立合成账本")
        let account = LedgerAccount(name: "独立合成现金", openingBalanceMinor: 0, bookID: book.id)
        let day = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 12))!
        let next = Calendar.current.date(byAdding: .day, value: 1, to: day)!
        let expense = LedgerEntry(date: day, kind: .expense, amountMinor: 400, accountID: account.id, category: "购物", note: "合成原支出", bookID: book.id)
        let refund = LedgerEntry(date: day, kind: .refund, amountMinor: 100, accountID: account.id, sourceExpenseID: expense.id, category: "购物", note: "合成退款", bookID: book.id)
        let nextRefund = LedgerEntry(date: next, kind: .refund, amountMinor: 100, accountID: account.id, sourceExpenseID: expense.id, category: "购物", note: "次日退款", bookID: book.id)
        let claim = LedgerEntry(date: day, kind: .expense, amountMinor: 500, accountID: account.id, category: "服饰", note: "合成报销支出", bookID: book.id, isReimbursable: true, reimbursementStatus: .completed, reimbursementAmountMinor: 500)
        let receipt = LedgerEntry(date: day, kind: .income, amountMinor: 500, accountID: account.id, sourceExpenseID: claim.id, category: "报销收入", note: "合成报销入账", bookID: book.id)
        let doc = LedgerDocument(books: [book], accounts: [account], categories: LedgerDocument.defaultCategories(bookID: book.id), tags: [], entries: [expense, refund, nextRefund, claim, receipt])
        try LedgerPersistence(fileURL: path).save(doc)
        let baseline = try Data(contentsOf: path)
        let store = LedgerStore(fileURL: path, preferences: prefs)
        store.selectBook(book.id)
        let state = ReplicaOverviewState(preferences: prefs)
        state.month = day
        state.selectedDay = day
        let record = RecordPreferences(defaults: prefs)
        let originalBalance = store.balanceMinor(for: account.id)
        let originalTotals = store.incomeExpenseStatistics(from: day.addingTimeInterval(-86400), to: next.addingTimeInterval(86400))
        var failures: [String] = []
        func require(_ ok: Bool, _ label: String) { if !ok { failures.append(label) } }
        for showRefund in [false, true] {
            for showClaim in [false, true] {
                record.values.showsRefundReceipts = showRefund
                record.values.showsReimbursementReceipts = showClaim
                let display = LedgerReimbursementDisplayOptions(showsReceipts: showClaim)
                let groups = state.visibleDayGroups(on: day, in: store, display: display)
                let visible = Set(groups.filter(\.showsRecord).map { $0.entry.id })
                require(visible.contains(refund.id) == showRefund, "refund=\(showRefund) claim=\(showClaim): refund row must follow refund option")
                require(visible.contains(receipt.id) == showClaim, "refund=\(showRefund) claim=\(showClaim): claim row must follow claim option")
                require(visible.contains(expense.id) && visible.contains(claim.id), "source expenses remain visible")
                state.cycle = .year
                state.month = day
                state.selectedDay = day
                let dates = state.recordDates(in: store, display: display)
                require(dates.contains { Calendar.current.isDate($0, inSameDayAs: next) } == showRefund, "refund-only day must follow refund option")
                let batch = Set(state.visibleBatchEntries(in: store, display: display).map(\.id))
                require(batch.contains(refund.id) == showRefund && batch.contains(receipt.id) == showClaim, "batch source rows follow visible choices")
                state.cycle = .month
                state.month = day
                state.selectedDay = day
            }
        }
        record.values.showsRefundReceipts = nil
        record.values.showsReimbursementReceipts = nil
        let defaults = state.visibleDayGroups(on: day, in: store, display: LedgerReimbursementDisplayOptions())
        require(defaults.contains { $0.entry.id == refund.id && $0.showsRecord }, "missing refund preference defaults to visible")
        require(store.balanceMinor(for: account.id) == originalBalance, "display choices preserve balance")
        let totals = store.incomeExpenseStatistics(from: day.addingTimeInterval(-86400), to: next.addingTimeInterval(86400))
        require(totals.income == originalTotals.income && totals.expense == originalTotals.expense, "display choices preserve financial totals")
        require((try Data(contentsOf: path)) == baseline, "display choices never mutate ledger")
        if !failures.isEmpty { for failure in failures { fputs("FAIL: \(failure)\n", stderr) }; exit(1) }
        print("PASS: independent refund/reimbursement display choices, date groups, batch, defaults and financial invariance")
    }
}
