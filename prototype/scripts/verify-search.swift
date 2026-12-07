import Foundation

@main enum SearchChecks {
    static func main() throws {
        var checks = 0
        func check(_ condition: @autoclosure () -> Bool, _ message: String) { guard condition() else { fatalError(message) }; checks += 1 }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        func date(_ value: String) -> Date { ISO8601DateFormatter().date(from: value + "T12:00:00Z")! }
        let now = date("2026-11-12"), b1 = LedgerBook(name: "实验搜索甲"), b2 = LedgerBook(name: "实验搜索乙")
        let a1 = LedgerAccount(name: "实验A20261024", openingBalanceMinor: 0, bookID: b1.id)
        let a2 = LedgerAccount(name: "实验B20261024", openingBalanceMinor: 0, bookID: b1.id, kind: .credit)
        let hidden = LedgerAccount(name: "实验隐藏", openingBalanceMinor: 0, bookID: b2.id, isHidden: true)
        let root = LedgerCategory(bookID: b1.id, name: "餐饮", kind: .expense)
        let sub = LedgerCategory(bookID: b1.id, name: "三餐", kind: .expense, parentID: root.id)
        let tag = LedgerTag(bookID: b1.id, name: "虚构标签")
        let transfer = LedgerEntry(date: date("2026-11-01"), kind: .transfer, amountMinor: 200, fromAccountID: a1.id, toAccountID: a2.id, feeMinor: 0, category: "转账", note: "实验-转账优惠统计-20261101", bookID: b1.id, discountMinor: 100)
        let expense = LedgerEntry(date: date("2026-11-02"), kind: .expense, amountMinor: 10000, accountID: a1.id, category: sub.name, note: "实验午餐", bookID: b1.id, categoryID: sub.id, tagIDs: [tag.id], discountMinor: 1000, attachmentPaths: ["fictional.png"])
        let excluded = LedgerEntry(date: date("2026-11-03"), kind: .expense, amountMinor: 500, accountID: a1.id, category: "日用", note: "实验排除", bookID: b1.id, excludeFromIncomeExpense: true, excludeFromBudget: true)
        let refund = LedgerEntry(date: date("2026-11-04"), kind: .refund, amountMinor: 1000, accountID: a1.id, sourceExpenseID: expense.id, category: "退款", note: "实验退款", bookID: b1.id)
        let income = LedgerEntry(date: date("2026-11-05"), kind: .income, amountMinor: 20000, accountID: a1.id, category: "工资", note: "EXPERIMENT income", bookID: b1.id)
        let other = LedgerEntry(date: date("2026-11-06"), kind: .expense, amountMinor: 999, category: "日用", note: "实验另账", bookID: b2.id)
        let hiddenEntry = LedgerEntry(date: date("2026-11-07"), kind: .expense, amountMinor: 200, accountID: hidden.id, category: "日用", note: "实验隐藏", bookID: b2.id)
        let adjustment = LedgerEntry(date: date("2026-11-08"), kind: .balanceAdjustment, amountMinor: 500, accountID: a1.id, category: "调整", note: "实验调整", bookID: b1.id)
        let d = LedgerDocument(schemaVersion: 5, books: [b1,b2], accounts: [a1,a2,hidden], categories: [root,sub], tags: [tag], entries: [transfer,expense,excluded,refund,income,other,hiddenEntry,adjustment])
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        let encodedBefore = try encoder.encode(d)
        func find(_ f: LedgerSearchFilter, hidden: Bool = false) -> [LedgerEntry] { LedgerSearchEngine.filter(d, using: f, asOf: now, calendar: calendar, showsHidden: hidden) }
        var f = LedgerSearchFilter(); f.query = transfer.note
        check(find(f).map(\.id) == [transfer.id], "exact fictional keyword")
        let t = LedgerSearchEngine.summary(find(f), document: d)!
        check(t.expense == 0 && t.income == 0 && t.discount == 100 && t.transfer == 200, "source-observed transfer discount stays separate from income")
        f.query = "全部"
        check(find(f).count == 6 && find(f, hidden: true).count == 7, "global fiction search excludes hidden accounts and balance adjustments")
        f.bookIDs = [b1.id]; check(find(f).count == 5, "book scope does not leak another book")
        f.bookIDs = []; f.accountIDs = [a2.id]; check(find(f).map(\.id) == [transfer.id], "transfer endpoint filter")
        f.accountIDs = []; f.categoryIDs = [root.id]; check(find(f).map(\.id) == [expense.id], "parent category includes child")
        f.categoryIDs = []; f.tagIDs = [tag.id]; check(find(f).map(\.id) == [expense.id], "tag filter")
        f.tagIDs = [tag.id, UUID()]; check(find(f).map(\.id) == [expense.id], "any-tag matching needs one selected tag")
        f.matchesAllTags = true; check(find(f).isEmpty, "all-tag matching rejects a missing tag")
        f.tagIDs = [tag.id]; check(find(f).map(\.id) == [expense.id], "all-tag matching accepts complete set")
        f.tagIDs = []; check(find(f).count == 6, "empty all-tag selection does not hide untagged records")
        f.matchesAllTags = false
        f.tagIDs = []; f.minimumMinor = 10000; f.maximumMinor = 10000
        check(find(f).map(\.id) == [expense.id], "inclusive original amount bounds in cents")
        f.minimumMinor = 10001; f.maximumMinor = 10000; check(f.validationMessage != nil && find(f).isEmpty, "invalid amount range cannot broaden search")
        f = LedgerSearchFilter(); f.query = "experiment"; check(find(f).map(\.id) == [income.id], "literal search is case insensitive")
        f.query = tag.name; check(find(f).map(\.id) == [expense.id], "literal tag search")
        f.query = "包含图片"; check(find(f).map(\.id) == [expense.id], "has image keyword")
        f.query = "不包含账户"; check(find(f).map(\.id) == [other.id], "no account keyword checks every endpoint")
        f.query = "还款"; check(find(f).map(\.id) == [transfer.id], "repayment uses a credit destination")
        f.query = "不计收支"; check(find(f).map(\.id) == [excluded.id], "excluded income expense keyword")
        f.query = "不计预算"; check(find(f).map(\.id) == [excluded.id], "excluded budget keyword")
        f.query = "全部"; f.time = .custom; f.start = date("2026-11-02"); f.end = f.start
        check(find(f).map(\.id) == [expense.id], "custom end date includes the complete day")
        f.start = date("2026-11-03"); check(find(f).isEmpty, "reversed dates return no matches")
        f = LedgerSearchFilter(); f.query = "全部"; f.sort = .smallest
        check(find(f).first?.id == transfer.id && find(f).last?.id == income.id, "amount sort")
        f.sort = .oldest; check(find(f).first?.id == transfer.id && find(f).last?.id == other.id, "date sort")
        let s = LedgerSearchEngine.summary(find(f), document: d)!
        check(s.expense == 8999 && s.excludedExpense == 500 && s.income == 20000 && s.refund == 1000 && s.refundTransfer == 1000 && s.discount == 1100, "refund reduces original paid expense once; excluded records separate")
        check(LedgerSearchTime.quarter.interval(asOf: now, calendar: calendar)?.start == calendar.date(from: DateComponents(year: 2026, month: 9, day: 1)), "three calendar month range")
        var pacific = calendar; pacific.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        check(LedgerSearchTime.week.interval(asOf: date("2026-11-01"), calendar: pacific)?.duration == 169 * 3600, "DST week uses calendar bounds")
        let huge = LedgerEntry(date: now, kind: .income, amountMinor: .max, category: "虚构", note: "", bookID: b1.id)
        check(LedgerSearchEngine.summary([huge, huge], document: d) == nil, "overflow cannot become a fabricated summary")
        var interest = LedgerEntry(date: now, kind: .expense, amountMinor: 100, accountID: a1.id, category: "利息支出", note: "虚构借款关联", bookID: b1.id)
        interest.relatedLoanAccountID = a2.id
        var linked = d;linked.entries.append(interest)
        var loanFilter = LedgerSearchFilter();loanFilter.accountIDs = [a2.id]
        check(LedgerSearchEngine.filter(linked, using: loanFilter, asOf: now, calendar: calendar).contains { $0.id == interest.id }, "loan account scope includes interest paid by another account")
        check(LedgerSearchEngine.accountIDs(interest) == [a1.id,a2.id], "interest retains both funding and loan association")
        let crossExpense = LedgerEntry(date: date("2026-10-13"), kind: .expense, amountMinor: 200, accountID: a1.id, category: "服饰", note: "实验跨月", bookID: b1.id)
        let crossRefund = LedgerEntry(date: date("2026-11-13"), kind: .refund, amountMinor: 300, accountID: a1.id, sourceExpenseID: crossExpense.id, category: "退款", note: "实验十一月退款", bookID: b1.id)
        let smallIncome = LedgerEntry(date: now, kind: .income, amountMinor: 150, accountID: a1.id, category: "工资", note: "实验一元五", bookID: b1.id)
        var componentDocument = d;componentDocument.entries += [crossExpense, crossRefund, smallIncome]
        let componentBefore = try encoder.encode(componentDocument)
        check(LedgerSearchEngine.incomeComponent(crossRefund, document: componentDocument) == 100, "income drilldown projects only excess without changing refund")
        check(LedgerSearchEngine.incomeComponent(transfer, document: componentDocument) == 100, "income drilldown projects transfer discount rather than principal")
        check(LedgerSearchEngine.incomeComponent(crossExpense, document: componentDocument) == nil, "expense cannot become a fabricated income row")
        var componentFilter = LedgerSearchFilter();componentFilter.entryIDs = [crossRefund.id, smallIncome.id];componentFilter.sort = .smallest
        check(LedgerSearchEngine.filter(componentDocument, using: componentFilter, asOf: now, incomeComponents: true).map(\.id) == [crossRefund.id, smallIncome.id], "component sorting uses visible one yuan before direct one fifty")
        check(LedgerSearchEngine.filter(componentDocument, using: componentFilter, asOf: now).map(\.id) == [smallIncome.id, crossRefund.id], "ordinary search retains full refund amount sorting")
        componentFilter.maximumMinor = 100
        check(LedgerSearchEngine.filter(componentDocument, using: componentFilter, asOf: now, incomeComponents: true).map(\.id) == [crossRefund.id], "component amount filter uses the displayed excess")
        check(LedgerSearchEngine.filter(componentDocument, using: componentFilter, asOf: now).isEmpty, "ordinary amount bounds still use real amounts")
        let componentAfter = try encoder.encode(componentDocument)
        check(componentAfter == componentBefore, "component presentation never rewrites underlying entries")
        var excludedRefund = crossRefund;excludedRefund.refundIncomeExcluded = true
        var excludedComponent = componentDocument;excludedComponent.entries.removeAll { $0.id == crossRefund.id };excludedComponent.entries.append(excludedRefund)
        check(LedgerSearchEngine.incomeComponent(excludedRefund, document: excludedComponent) == nil, "excluded excess disappears from income presentation without deleting cash refund")
        let hiddenRefundAccount = LedgerAccount(name: "虚构隐藏来源账户", openingBalanceMinor: 0, bookID: b1.id, isHidden: true)
        var hiddenRefundSource = crossExpense
        hiddenRefundSource.accountID = hiddenRefundAccount.id
        hiddenRefundSource.note = "隐藏来源独有关键词"
        var hiddenRefundDocument = componentDocument
        hiddenRefundDocument.accounts.append(hiddenRefundAccount)
        hiddenRefundDocument.entries.removeAll { $0.id == crossExpense.id }
        hiddenRefundDocument.entries.append(hiddenRefundSource)
        var hiddenRefundFilter = LedgerSearchFilter()
        hiddenRefundFilter.query = hiddenRefundSource.note
        check(LedgerSearchEngine.filter(hiddenRefundDocument, using: hiddenRefundFilter, asOf: now).isEmpty, "visible refund cannot expose hidden source keyword")
        check(Set(LedgerSearchEngine.filter(hiddenRefundDocument, using: hiddenRefundFilter, asOf: now, showsHidden: true).map(\.id)) == [hiddenRefundSource.id, crossRefund.id], "explicit hidden visibility includes source and related refund")
        var firstClaim = LedgerEntry(date: now, kind: .expense, amountMinor: 1000, accountID: a1.id, category: "餐饮", note: "实验合并BL-支出10", bookID: b1.id, isReimbursable: true)
        var secondClaim = LedgerEntry(date: now, kind: .expense, amountMinor: 500, accountID: a1.id, category: "餐饮", note: "实验合并BL-支出5", bookID: b1.id, isReimbursable: true)
        let batch = UUID(); firstClaim.reimbursementBatchID = batch; secondClaim.reimbursementBatchID = batch
        var claimReceipt = LedgerEntry(date: date("2026-11-11"), kind: .income, amountMinor: 1700, accountID: a2.id, sourceExpenseID: firstClaim.id, category: "报销收入", note: "实验收据备注", bookID: b1.id)
        claimReceipt.reimbursementBatchID = batch
        claimReceipt.reimbursementAllocations = [firstClaim.id.uuidString:1000, secondClaim.id.uuidString:700]
        var claimDifference = LedgerEntry(date: claimReceipt.date, kind: .income, amountMinor: 200, accountID: a2.id, category: "报销收入", note: claimReceipt.note, bookID: b1.id)
        claimDifference.reimbursementAdjustmentReceiptID = claimReceipt.id
        var grouped = d; grouped.entries = [firstClaim, secondClaim, claimReceipt, claimDifference]
        let groupedBefore = try encoder.encode(grouped)
        var groupFilter = LedgerSearchFilter(); groupFilter.query = "实验合并BL-支出"
        func groupIDs(_ filter: LedgerSearchFilter) -> Set<UUID> { Set(LedgerSearchEngine.filter(grouped, using: filter, asOf: now).map(\.id)) }
        check(groupIDs(groupFilter) == Set(grouped.entries.map(\.id)), "shared source keyword finds both parents, grouped receipt and difference")
        check(LedgerSearchEngine.resultRows(grouped, using: groupFilter, asOf: now).count == 4, "group keyword creates four real rows without duplicate cash projections")
        groupFilter.entryIDs = [firstClaim.id, secondClaim.id]
        check(groupIDs(groupFilter) == [firstClaim.id,secondClaim.id], "explicit grouped source list remains exactly two parents")
        groupFilter.entryIDs = nil; groupFilter.accountIDs = [a2.id]
        check(groupIDs(groupFilter) == [claimReceipt.id,claimDifference.id], "related keyword respects each derived row account")
        groupFilter.accountIDs = []; groupFilter.time = .custom; groupFilter.start = now; groupFilter.end = now
        check(groupIDs(groupFilter) == [firstClaim.id,secondClaim.id], "related search respects derived record date rather than source date")
        groupFilter = LedgerSearchFilter(); groupFilter.query = "实验合并BL-支出"; groupFilter.bookIDs = [b2.id]
        check(groupIDs(groupFilter).isEmpty, "related keywords cannot bypass selected book")
        groupFilter.bookIDs = []; groupFilter.maximumMinor = 250
        check(groupIDs(groupFilter) == [claimDifference.id], "related search applies each row amount bound")
        groupFilter.maximumMinor = nil; groupFilter.query = "实验收据备注"
        check(groupIDs(groupFilter) == [claimReceipt.id,claimDifference.id], "receipt note does not manufacture matches on source parents")
        grouped.entries[0].accountID = hidden.id; grouped.entries[1].accountID = hidden.id
        groupFilter.query = "实验合并BL-支出"
        check(groupIDs(groupFilter).isEmpty, "hidden source metadata is not exposed through derived rows")
        check(LedgerSearchEngine.filter(grouped, using: groupFilter, asOf: now, showsHidden: true).count == 4, "explicit hidden visibility includes related fictional sources")
        grouped.entries[0] = firstClaim; grouped.entries[1] = secondClaim
        let groupedAfter = try encoder.encode(grouped)
        check(groupedAfter == groupedBefore, "group-related search preserves complete stored document")
        let encodedAfter = try encoder.encode(d)
        check(encodedAfter == encodedBefore, "all searches preserve the complete input document")
        print("PASS: \(checks) isolated search and summary checks")
    }
}
