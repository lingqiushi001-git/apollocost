import Foundation
import Combine
@main @MainActor enum StatisticsChecks {
    static func main() throws {
        var n = 0
        func check(_ value: @autoclosure () -> Bool, _ text: String) { guard value() else { fatalError(text) };n += 1 }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("apollocost-statistics-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true);defer { try? FileManager.default.removeItem(at: root) }
        if CommandLine.arguments.contains("--refund-income-write-scope") {
            try checkRefundIncomeWriteScope(in: root)
            return
        }
        if CommandLine.arguments.contains("--derived-discount-write-scope") {
            try checkDerivedDiscountWriteScope(in: root)
            return
        }
        if CommandLine.arguments.contains("--domestic-transfer-extra-write-scope") {
            try checkDomesticTransferExtraWriteScope(in: root)
            return
        }
        let d = ISO8601DateFormatter().date(from: "2026-11-12T20:00:00Z")!, later = ISO8601DateFormatter().date(from: "2026-12-12T20:00:00Z")!
        let first = LedgerBook(name: "统计虚构甲", createdAt: d), second = LedgerBook(name: "统计虚构乙", createdAt: d)
        let a = LedgerAccount(name: "统计虚构账户甲", openingBalanceMinor: 10000, bookID: first.id)
        let b = LedgerAccount(name: "统计虚构账户乙", openingBalanceMinor: 5000, bookID: second.id)
        let hidden = LedgerAccount(name: "统计隐藏账户", openingBalanceMinor: 0, bookID: first.id, isHidden: true)
        let credit = LedgerAccount(name: "统计信用账户", openingBalanceMinor: -1000, bookID: first.id, kind: .credit)
        let prepaid = LedgerAccount(name: "统计充值账户", openingBalanceMinor: 0, bookID: first.id, kind: .prepaid)
        let parent = LedgerCategory(bookID: first.id, name: "父分类", kind: .expense), tag = LedgerTag(bookID: first.id, name: "虚构标签")
        let child = LedgerCategory(bookID: first.id, name: "子分类", kind: .expense, parentID: parent.id)
        let expense = LedgerEntry(date: d, kind: .expense, amountMinor: 1000, accountID: a.id, category: child.name, note: "原支出", bookID: first.id, categoryID: child.id, tagIDs: [tag.id], discountMinor: 100, isReimbursable: false, reimbursementStatus: .none, createdAt: d, updatedAt: d)
        let income = LedgerEntry(date: d, kind: .income, amountMinor: 500, accountID: a.id, category: "收入", note: "独立虚构", bookID: first.id, createdAt: d, updatedAt: d)
        let transfer = LedgerEntry(date: d, kind: .transfer, amountMinor: 200, fromAccountID: a.id, toAccountID: credit.id, feeMinor: 50, feeAccountID: a.id, category: "转账", note: "独立虚构", bookID: first.id, discountMinor: 25, discountAccountID: a.id, createdAt: d, updatedAt: d)
        let refund = LedgerEntry(date: later, kind: .refund, amountMinor: 1200, accountID: a.id, sourceExpenseID: expense.id, category: "退款", note: "独立虚构", bookID: first.id, createdAt: later, updatedAt: later)
        var ignored = expense;ignored.id = UUID();ignored.isReimbursable = false;ignored.excludeFromIncomeExpense = true;ignored.amountMinor = 200;ignored.discountMinor = 0
        let hiddenEntry = LedgerEntry(date: d, kind: .expense, amountMinor: 400, accountID: hidden.id, category: "隐藏", note: "独立虚构", bookID: first.id, createdAt: d, updatedAt: d)
        let other = LedgerEntry(date: d, kind: .expense, amountMinor: 700, accountID: b.id, category: "另一本", note: "独立虚构", bookID: second.id, createdAt: d, updatedAt: d)
        let charge = LedgerEntry(date: d, kind: .transfer, amountMinor: 300, fromAccountID: a.id, toAccountID: prepaid.id, category: "充值", note: "独立虚构", bookID: first.id, createdAt: d, updatedAt: d)
        let seed = LedgerDocument(books: [first, second], accounts: [a,b,hidden,credit,prepaid], categories: [parent,child], tags: [tag], entries: [expense,income,transfer,refund,ignored,hiddenEntry,other,charge])
        let month = Calendar.current.dateInterval(of: .month, for: d)!, december = Calendar.current.dateInterval(of: .month, for: later)!
        var scope = LedgerSearchFilter();scope.bookIDs = [first.id]
        let value = LedgerStatisticsEngine.snapshot(document: seed, scope: scope, period: month, groupsParents: true)!
        check(value.income == 525 && value.expense == 50, "net refund fee discount accounting")
        check(value.refund == 1200 && value.refundIncome == 0 && value.fee == 50 && value.discount == 125, "derived metrics")
        check(value.transfer == 0 && value.repayments == 200 && value.recharge == 300, "repayment and recharge principal are not ordinary transfers")
        check(value.pending == 0, "refunded original has no reimbursement remainder")
        check(value.expenseCategories.map(\.name) == ["转账手续费"] && value.expenseCategories.reduce(0, { $0 + $1.amount }) == value.expense, "expense categories reconcile")
        check(value.incomeCategories.reduce(0, { $0 + $1.amount }) == value.income && value.incomeCategories.count == 2, "income categories reconcile including derived")
        check(value.incomeCategories.first { $0.id == "refund-excess" } == nil, "later refund income is not attributed to source month")
        check(value.sourceIDs["income"] == Set([income.id, transfer.id]), "source month income drilldown excludes later refund")
        check(value.sourceIDs["expense"] == Set([expense.id, transfer.id]), "expense drilldown retains net-zero original and fee source")
        check(value.sourceIDs["refund"] == [expense.id] && value.sourceIDs["fee"] == [transfer.id], "refund and fee drilldowns preserve exact original source")
        var exact = LedgerSearchFilter();exact.entryIDs = [income.id]
        check(LedgerSearchEngine.filter(seed, using: exact, asOf: d).map(\.id) == [income.id], "search honors exact source identities")
        exact.entryIDs = []
        check(LedgerSearchEngine.filter(seed, using: exact, asOf: d).isEmpty, "empty source set does not broaden search")
        let next = LedgerStatisticsEngine.snapshot(document: seed, scope: scope, period: december, groupsParents: false)!
        check(next.income == 300 && next.refundIncome == 300 && next.expense == 0 && next.refund == 0, "applied refund stays with source but excess belongs to actual refund month")
        check(next.incomeCategories.first { $0.id == "refund-excess" }?.entryIDs == [refund.id] && next.sourceIDs["income"] == [refund.id], "refund month category and drilldown retain refund identity")
        let all = LedgerStatisticsEngine.snapshot(document: seed, scope: LedgerSearchFilter(), period: month, groupsParents: false)!
        check(all.expense == 750 && all.income == 525, "independent all book scope")
        var empty = scope;empty.bookIDs = [UUID()]
        check(LedgerStatisticsEngine.snapshot(document: seed, scope: empty, period: month, groupsParents: false)?.expense == 0, "empty book scope")
        let showing = LedgerStatisticsEngine.snapshot(document: seed, scope: scope, period: month, groupsParents: false, showsHidden: true)!
        check(showing.expense == 450, "hidden visibility explicit")
        var noRefund = seed;noRefund.entries.removeAll { $0.id == refund.id }
        let parentValue = LedgerStatisticsEngine.snapshot(document: noRefund, scope: scope, period: month, groupsParents: true)!
        check(parentValue.expenseCategories.first { $0.categoryID == parent.id }?.amount == 900, "child grouped into stable parent")
        check(parentValue.pending == 0, "ordinary expense is not a pending claim")
        let childValue = LedgerStatisticsEngine.snapshot(document: noRefund, scope: scope, period: month, groupsParents: false)!
        check(childValue.expenseCategories.first { $0.categoryID == child.id }?.amount == 900, "ungrouped child restored")
        var tagged = scope;tagged.tagIDs = [tag.id]
        check(LedgerStatisticsEngine.snapshot(document: noRefund, scope: tagged, period: month, groupsParents: false)?.expense == 900, "tag scoped statistics")
        var accountFilter = scope;accountFilter.accountIDs = [prepaid.id]
        check(LedgerStatisticsEngine.snapshot(document: seed, scope: accountFilter, period: month, groupsParents: false)?.recharge == 300, "destination account filter retains proper specialized metric")
        let path = root.appendingPathComponent("fiction.json");try LedgerPersistence(fileURL: path).save(seed)
        let store = LedgerStore(fileURL: path);store.selectBook(first.id)
        let actual = store.incomeExpenseStatistics(from: month.start, to: month.end)
        check(actual.income == value.income && actual.expense == value.expense, "same totals as existing validated store")
        let bytes = try Data(contentsOf: path)
        _ = LedgerStatisticsEngine.snapshot(document: store.searchDocument, scope: scope, period: month, groupsParents: true)
        check((try? Data(contentsOf: path)) == bytes, "snapshot has no persistent side effects")
        check(store.setRefundIncomeExcluded(refundID: refund.id, excluded: false) == nil, "establish canonical active-book document ordering")
        let refundBaseline = try Data(contentsOf: path)
        let cashBeforeExclusion = store.balanceMinor(for: a.id)
        check(store.setRefundIncomeExcluded(refundID: refund.id, excluded: true) == nil, "refund income exclusion saves on linked refund")
        let excludedValue = LedgerStatisticsEngine.snapshot(document: store.searchDocument, scope: scope, period: month, groupsParents: true)!
        check(excludedValue.income == 525 && excludedValue.refundIncome == 0 && excludedValue.refund == 1200 && excludedValue.expense == 50, "exclude only excess income retains full applied refund and zero net expense")
        check(store.incomeExpenseStatistics(from: month.start, to: month.end).income == 525 && store.balanceMinor(for: a.id) == cashBeforeExclusion, "store totals agree while actual cash never changes on exclusion")
        check(LedgerSearchEngine.summary([expense], document: store.searchDocument)?.refundIncome == 0, "search summary honors independent refund income exclusion")
        check(LedgerStatisticsEngine.snapshot(document: store.searchDocument, scope: scope, period: december, groupsParents: true)?.income == 0, "excess exclusion removes income from the actual refund month")
        let reloadedExclusion = LedgerStore(fileURL: path)
        check(reloadedExclusion.entries.first { $0.id == refund.id }?.refundIncomeExcluded == true, "excess-only exclusion persists reload")
        check(store.setRefundIncomeExcluded(refundID: refund.id, excluded: false) == nil && (try? Data(contentsOf: path)) == refundBaseline, "clearing optional flag restores canonical serialized document exactly")
        var firstRefund = refund;firstRefund.id = UUID();firstRefund.amountMinor = 450;firstRefund.date = d
        var secondRefund = refund;secondRefund.id = UUID();secondRefund.amountMinor = 650;secondRefund.date = d.addingTimeInterval(1)
        var thirdRefund = refund;thirdRefund.id = UUID();thirdRefund.amountMinor = 300;thirdRefund.date = d.addingTimeInterval(2);thirdRefund.refundIncomeExcluded = true
        let portions = LedgerRefundIncome.portions(for: expense, in: [expense,thirdRefund,firstRefund,secondRefund])
        check(portions.count == 1 && portions.first?.id == secondRefund.id && portions.first?.amount == 200, "successive refunds allocate remaining paid amount chronologically without double counting")
        check(LedgerRefundIncome.portions(for: expense, in: [expense,thirdRefund,firstRefund,secondRefund], includesExcluded: true).map(\.amount) == [200,300], "derived detail can still locate excluded source without reintroducing it into totals")
        var overflow = seed;var huge = income;huge.id = UUID();huge.amountMinor = Int64.max;overflow.entries = [huge,income]
        check(LedgerStatisticsEngine.snapshot(document: overflow, scope: scope, period: month, groupsParents: false) == nil, "overflow returns unavailable not wrapped numbers")
        var cal = Calendar(identifier: .gregorian);cal.timeZone = TimeZone(secondsFromGMT: 0)!
        func day(_ y: Int, _ m: Int, _ d: Int, _ hour: Int = 0) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d, hour: hour))! }
        let partial = LedgerStatisticsPeriod.range(start: day(2025,12,29,17), end: day(2026,1,3,9), calendar: cal)
        check(partial.start == day(2025,12,29) && partial.end == day(2026,1,4), "range includes both whole endpoint days")
        check(LedgerStatisticsPeriod.range(start: day(2026,1,3), end: day(2025,12,29), calendar: cal) == partial, "reversed range normalizes without negative interval")
        let years = LedgerStatisticsPeriod.buckets(in: partial, cycle: .custom, calendar: cal)
        check(years.count == 2 && years[0].start == partial.start && years[0].end == day(2026,1,1) && years[1].end == partial.end, "range uses clipped year buckets across year boundary")
        check(LedgerStatisticsPeriod.buckets(in: partial, cycle: .all, calendar: cal) == years, "all and range share annual aggregation")
        let feb = DateInterval(start: day(2024,2,1), end: day(2024,3,1))
        check(LedgerStatisticsPeriod.buckets(in: feb, cycle: .month, calendar: cal).count == 29, "monthly chart preserves leap day")
        let week = DateInterval(start: day(2026,11,9), end: day(2026,11,16))
        check(LedgerStatisticsPeriod.weekTitle(week, calendar: cal) == "2026年11月9日 ~ 15日", "week title matches observed compact date")
        let cross = DateInterval(start: day(2026,12,28), end: day(2027,1,4))
        check(LedgerStatisticsPeriod.weekTitle(cross, calendar: cal) == "2026年12月28日 ~ 2027年1月3日", "cross year week keeps year context")
        check(StatisticsCycle.all.averageUnit == "年均" && StatisticsCycle.week.tablePrefix == "周", "period headings use observed units")
        var borrow = LedgerAccount(name: "虚构借入", openingBalanceMinor: 0, bookID: first.id, kind: .loan);borrow.typeIdentifier = "借入"
        var lend = LedgerAccount(name: "虚构借出", openingBalanceMinor: 0, bookID: first.id, kind: .loan);lend.typeIdentifier = "借出"
        var payable = LedgerAccount(name: "虚构应付", openingBalanceMinor: 0, bookID: first.id, kind: .loan);payable.typeIdentifier = "其他应付"
        var receivable = LedgerAccount(name: "虚构应收", openingBalanceMinor: 0, bookID: first.id, kind: .loan);receivable.typeIdentifier = "其他应收"
        func move(_ from: UUID?, _ to: UUID?, _ amount: Int64) -> LedgerEntry { LedgerEntry(date: d, kind: .transfer, amountMinor: amount, fromAccountID: from, toAccountID: to, category: "账户互转", note: "独立虚构流转", bookID: first.id, createdAt: d, updatedAt: d) }
        let borrowed = move(borrow.id, a.id, 1000), lent = move(a.id, lend.id, 2000), repaid = move(a.id, borrow.id, 300), collected = move(lend.id, a.id, 400), ordinary = move(a.id, b.id, 500)
        let payableOrigin = move(payable.id, a.id, 600), receivableOrigin = move(a.id, receivable.id, 700), payablePay = move(a.id, payable.id, 60), receivableCollect = move(receivable.id, a.id, 70)
        var flows = seed;flows.accounts += [borrow,lend,payable,receivable];flows.entries = [borrowed,lent,repaid,collected,ordinary,payableOrigin,receivableOrigin,payablePay,receivableCollect]
        let flow = LedgerStatisticsEngine.snapshot(document: flows, scope: scope, period: month, groupsParents: true)!
        check(flow.borrowed == 1000 && flow.lent == 2000 && flow.repayments == 360 && flow.collections == 470 && flow.transfer == 500 && flow.recharge == 0, "six endpoint metrics separate borrowing lending repayment collection and transfer")
        check(flow.income == 0 && flow.expense == 0, "loan principal never invents income or expense")
        check(flow.sourceIDs["borrowed"] == [borrowed.id] && flow.sourceIDs["lent"] == [lent.id], "borrow and lend drilldowns retain exact source identities")
        check(flow.sourceIDs["repayments"] == Set([repaid.id,payablePay.id]) && flow.sourceIDs["collections"] == Set([collected.id,receivableCollect.id]), "other payable repayments and receivable collections classified by balance direction")
        check(flow.sourceIDs["transfer"] == [ordinary.id], "ordinary transfer excludes specialized and other receivable payable creation movements")
        var external = flows;external.entries = [move(nil,borrow.id,10),move(lend.id,nil,20),move(borrow.id,nil,30),move(nil,lend.id,40),move(nil,a.id,50)]
        let externalFlow = LedgerStatisticsEngine.snapshot(document: external, scope: scope, period: month, groupsParents: true)!
        check(externalFlow.repayments == 10 && externalFlow.collections == 20 && externalFlow.borrowed == 30 && externalFlow.lent == 40 && externalFlow.transfer == 50, "explicit external endpoints retain specialized direction")
        var overlap = flows;let loanToLoan = move(borrow.id,lend.id,123);overlap.entries = [loanToLoan]
        let overlapFlow = LedgerStatisticsEngine.snapshot(document: overlap, scope: scope, period: month, groupsParents: true)!
        check(overlapFlow.borrowed == 123 && overlapFlow.lent == 123 && overlapFlow.transfer == 0, "independent original endpoint predicates permit a specialized overlap without ordinary double count")
        var overflowFlow = flows;overflowFlow.entries = [move(borrow.id,a.id,Int64.max),move(borrow.id,a.id,1)]
        check(LedgerStatisticsEngine.snapshot(document: overflowFlow, scope: scope, period: month, groupsParents: true) == nil, "loan flow total overflow remains unavailable")
        var loanScoped = scope;loanScoped.accountIDs = [borrow.id]
        let loanOnly = LedgerStatisticsEngine.snapshot(document: flows, scope: loanScoped, period: month, groupsParents: true)!
        check(loanOnly.borrowed == 1000 && loanOnly.repayments == 300 && loanOnly.lent == 0 && loanOnly.transfer == 0, "loan account scope preserves both directions without unrelated cash flows")
        var homeCalendar = Calendar(identifier: .gregorian)
        homeCalendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        func homeDate(_ year: Int, _ month: Int, _ day: Int) -> Date { homeCalendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))! }
        let homeNow = homeDate(2026, 11, 13)
        let homeYear = LedgerOverviewPeriod.buckets(.year, at: homeNow, calendar: homeCalendar)
        check(homeYear.count == 12, "home annual chart has twelve monthly buckets")
        check(homeCalendar.component(.month, from: homeYear.first!.start) == 1 && homeCalendar.component(.month, from: homeYear.last!.start) == 12, "home annual bucket labels span January to December")
        check(homeYear.dropFirst().enumerated().allSatisfy { homeYear[$0.offset].end == $0.element.start }, "home annual buckets have no gaps or overlaps")
        check(LedgerOverviewPeriod.averageCount(.year, at: homeNow, asOf: homeNow, calendar: homeCalendar) == 11, "home annual average uses eleven elapsed months")
        check(LedgerOverviewPeriod.averageCount(.month, at: homeNow, asOf: homeNow, calendar: homeCalendar) == 13, "home monthly average includes today")
        let homeWeek = LedgerOverviewPeriod.buckets(.week, at: homeNow, calendar: homeCalendar)
        check(homeWeek.count == 7 && homeCalendar.component(.weekday, from: homeWeek[0].start) == 2, "home week begins Monday with seven daily buckets")
        check(LedgerOverviewPeriod.averageCount(.week, at: homeNow, asOf: homeNow, calendar: homeCalendar) == 5, "home weekly average uses elapsed Monday to Friday")
        check(LedgerStatisticsPeriod.weekTitle(LedgerOverviewPeriod.interval(.week, at: homeNow, calendar: homeCalendar), calendar: homeCalendar) == "2026年11月9日 ~ 15日", "home weekly title matches runtime reference")
        let homeLeap = LedgerOverviewPeriod.buckets(.month, at: homeDate(2024, 2, 12), calendar: homeCalendar)
        check(homeLeap.count == 29, "home leap February has twenty-nine daily buckets")
        let homeCrossYear = LedgerOverviewPeriod.interval(.week, at: homeDate(2027, 1, 1), calendar: homeCalendar)
        check(homeCalendar.component(.year, from: homeCrossYear.start) == 2026 && homeCalendar.component(.year, from: homeCrossYear.end) == 2027, "home cross-year week retains actual bounds")
        let homeDST = LedgerOverviewPeriod.buckets(.week, at: homeDate(2026, 3, 8), calendar: homeCalendar)
        check(homeDST.count == 7 && homeDST.contains { $0.duration == 23 * 3600 }, "home DST week uses calendar days rather than fixed seconds")
        check(LedgerOverviewPeriod.averageCount(.year, at: homeDate(2027, 3, 1), asOf: homeNow, calendar: homeCalendar) == 0, "home future year has no elapsed averaging buckets")
        let homeYearTotals = homeYear.map { store.incomeExpenseStatistics(from: $0.start, to: $0.end) }
        let homeWhole = LedgerOverviewPeriod.interval(.year, at: homeNow, calendar: homeCalendar)
        let homeTotal = store.incomeExpenseStatistics(from: homeWhole.start, to: homeWhole.end)
        check(homeYearTotals.reduce(Int64(0), { $0 + $1.income }) == homeTotal.income && homeYearTotals.reduce(Int64(0), { $0 + $1.expense }) == homeTotal.expense, "home monthly buckets reconcile to actual whole-year ledger totals")
        print("PASS: \(n) isolated statistics checks")
    }

    private static func checkDomesticTransferExtraWriteScope(in root: URL) throws {
        var checks = 0
        func check(_ requirement: Bool, _ label: String) {
            precondition(requirement, label)
            checks += 1
        }
        let date = Date(timeIntervalSince1970: 1_795_482_000)
        let tomorrow = date.addingTimeInterval(86_400)
        let a = LedgerBook(name: "虚构人民币甲本", createdAt: date)
        let b = LedgerBook(name: "虚构人民币乙本", createdAt: date, sortOrder: 1)
        let from = LedgerAccount(name: "虚构原转出", openingBalanceMinor: 10_000, bookID: a.id)
        let to = LedgerAccount(name: "虚构原转入", openingBalanceMinor: 20_000, bookID: a.id)
        let payer = LedgerAccount(name: "虚构第三扣费", openingBalanceMinor: 30_000, bookID: a.id)
        let other = LedgerAccount(name: "虚构乙账户", openingBalanceMinor: 40_000, bookID: b.id)
        let historical = LedgerEntry(date: date, kind: .expense, amountMinor: 100, accountID: from.id,
            category: "虚构旧支出", note: "虚构原始待报销", bookID: a.id, isReimbursable: true,
            reimbursementStatus: .pending, createdAt: date, updatedAt: date)
        let refund = LedgerEntry(date: date, kind: .refund, amountMinor: 100, accountID: from.id,
            sourceExpenseID: historical.id, category: "退款", note: "虚构历史全额退款", bookID: a.id,
            createdAt: date, updatedAt: date)
        let main = LedgerEntry(date: date, kind: .transfer, amountMinor: 200, fromAccountID: from.id,
            toAccountID: to.id, feeMinor: 50, feeAccountID: payer.id, category: "转账", note: "虚构组合转账",
            bookID: a.id, discountMinor: 100, discountAccountID: to.id, createdAt: date, updatedAt: date)
        let peer = LedgerEntry(id: main.id, date: date, kind: .income, amountMinor: 55, accountID: other.id,
            category: "虚构收入", note: "虚构乙同号", bookID: b.id, createdAt: date, updatedAt: date)
        var expected = LedgerDocument(books: [a,b], accounts: [from,to,payer,other], categories: [], tags: [],
                                      entries: [historical,peer,main,refund])
        let file = root.appendingPathComponent("ledger.json")
        try LedgerPersistence(fileURL: file).save(expected)
        let prefs = try LedgerFilePreferences(fileURL: root.appendingPathComponent("ledger.preferences.json"))
        let store = LedgerStore(fileURL: file, preferences: prefs, allowSeeding: false)
        func snapshot(_ model: LedgerStore) -> LedgerEntry { model.entries.first { $0.id == main.id && $0.bookID == a.id }! }
        func verify(_ label: String) throws {
            let disk = try LedgerPersistence(fileURL: file).loadOrSeed(allowSeeding: false)
            expected.entries[2].updatedAt = disk.entries.first { $0.id == main.id && $0.bookID == a.id }!.updatedAt
            check(disk == expected, label)
        }
        check(store.entries[0].reimbursementStatus == .refunded, "historical display shows its linked refund")
        check(store.setDomesticTransferExtra("0.75", confirming: main, isFee: true) == nil, "change the existing fee")
        expected.entries[2].feeMinor = 75
        try verify("fee editing changes only the requested amount and timestamp")
        check(store.balanceMinor(for: payer.id, asOf: tomorrow) == 29_925, "existing third payer remains")
        let edited = snapshot(store)
        let editedBytes = try Data(contentsOf: file)
        check(store.setDomesticTransferExtra("0.75", confirming: edited, isFee: true) == nil, "confirming the same fee is valid")
        let unchanged = try Data(contentsOf: file)
        check(unchanged == editedBytes, "same fee does not write a new timestamp")
        check(store.setDomesticTransferExtra("0", confirming: edited, isFee: true) == nil, "zero clears fee and payer")
        expected.entries[2].feeMinor = 0
        expected.entries[2].feeAccountID = nil
        try verify("clearing the fee preserves principal and discount")
        check(store.setDomesticTransferExtra("0.25", confirming: snapshot(store), isFee: true) == nil, "a cleared fee can be re-added")
        expected.entries[2].feeMinor = 25
        expected.entries[2].feeAccountID = from.id
        try verify("a new fee defaults to the source and preserves ledger history")
        let oldConfirmation = snapshot(store)
        let second = LedgerStore(fileURL: file, preferences: prefs, allowSeeding: false)
        let staleConfirmation = snapshot(second)
        check(store.setDomesticTransferExtra("1.25", confirming: oldConfirmation, isFee: false) == nil, "adjust inline discount while keeping its receiving account")
        expected.entries[2].discountMinor = 125
        try verify("only the discount amount and target timestamp change")
        let latest = try Data(contentsOf: file)
        check(store.setDomesticTransferExtra("0.80", confirming: oldConfirmation, isFee: true) != nil, "an outdated same-window confirmation cannot change the fee")
        check(second.setDomesticTransferExtra("0.80", confirming: staleConfirmation, isFee: true) != nil, "a stale independent window cannot overwrite the new discount")
        check(store.setDomesticTransferExtra("3", confirming: snapshot(store), isFee: false) != nil, "a discount above principal is rejected")
        let unchangedAfterErrors = try Data(contentsOf: file)
        check(unchangedAfterErrors == latest, "all rejected updates are byte-preserving")
        let reopened = LedgerStore(fileURL: file, preferences: prefs, allowSeeding: false)
        check(reopened.balanceMinor(for: from.id, asOf: tomorrow) == 9_775 &&
              reopened.balanceMinor(for: to.id, asOf: tomorrow) == 20_325 &&
              reopened.balanceMinor(for: payer.id, asOf: tomorrow) == 30_000, "reopened CNY balances reflect the saved fees and discounts")
        reopened.selectBook(b.id)
        check(reopened.entries == [peer] && reopened.balanceMinor(for: other.id, asOf: tomorrow) == 40_055,
              "other book's same-ID entry and balance remain unchanged")
        print("PASS: \(checks) targeted domestic transfer extra write scope checks")
    }

    private static func checkDerivedDiscountWriteScope(in root: URL) throws {
        var count = 0
        func check(_ result: Bool, _ message: String) {
            precondition(result, message)
            count += 1
        }
        let date = Date(timeIntervalSince1970: 1_795_482_000)
        let end = date.addingTimeInterval(86_400)
        let a = LedgerBook(name: "虚构优惠甲账本", createdAt: date)
        let b = LedgerBook(name: "虚构优惠乙账本", createdAt: date, sortOrder: 1)
        let cashA = LedgerAccount(name: "虚构甲转出", openingBalanceMinor: 10_000, bookID: a.id)
        let cashB = LedgerAccount(name: "虚构甲转入", openingBalanceMinor: 20_000, bookID: a.id)
        let other = LedgerAccount(name: "虚构乙现金", openingBalanceMinor: 30_000, bookID: b.id)
        let category = LedgerCategory(bookID: a.id, name: "虚构日用", kind: .expense)
        let historical = LedgerEntry(date: date, kind: .expense, amountMinor: 100, accountID: cashA.id,
            category: category.name, note: "虚构历史报销", bookID: a.id, categoryID: category.id,
            isReimbursable: true, reimbursementStatus: .pending, createdAt: date, updatedAt: date)
        let refund = LedgerEntry(date: date, kind: .refund, amountMinor: 100, accountID: cashA.id,
            sourceExpenseID: historical.id, category: "退款", note: "虚构全额退款", bookID: a.id,
            createdAt: date, updatedAt: date)
        let transfer = LedgerEntry(date: date, kind: .transfer, amountMinor: 200, fromAccountID: cashA.id,
            toAccountID: cashB.id, feeMinor: 50, feeAccountID: cashA.id, category: "转账",
            note: "虚构手续费和优惠同笔", bookID: a.id, discountMinor: 100, discountAccountID: cashB.id,
            createdAt: date, updatedAt: date)
        let unrelated = LedgerEntry(id: transfer.id, date: date, kind: .income, amountMinor: 55,
            accountID: other.id, category: "收入", note: "虚构乙同号", bookID: b.id,
            createdAt: date, updatedAt: date)
        let document = LedgerDocument(books: [a,b], accounts: [cashA,cashB,other], categories: [category], tags: [],
            entries: [historical, unrelated, transfer, refund])
        let file = root.appendingPathComponent("ledger.json")
        let prefs = try LedgerFilePreferences(fileURL: root.appendingPathComponent("ledger.preferences.json"))
        let persistence = LedgerPersistence(fileURL: file)
        try persistence.save(document)
        let store = LedgerStore(fileURL: file, preferences: prefs, allowSeeding: false)
        func read() throws -> LedgerDocument { try LedgerPersistence(fileURL: file).loadOrSeed(allowSeeding: false) }
        check(store.entries.first?.reimbursementStatus == .refunded, "the read model derives unrelated historical reimbursement")
        let oldConfirmation = transfer
        check(store.batchUpdateNotes(entryIDs: [transfer.id], note: "虚构已更新备注") == nil, "another action edits the target")
        let amended = try read()
        let amendedBytes = try Data(contentsOf: file)
        let amendedTransfer = store.entries.first { $0.id == transfer.id }!
        check(store.removeTransferDiscount(confirming: oldConfirmation) != nil, "outdated confirmation is rejected")
        let afterRejection = try Data(contentsOf: file)
        check(afterRejection == amendedBytes, "rejected confirmation writes nothing")
        let stale = LedgerStore(fileURL: file, preferences: prefs, allowSeeding: false)
        check(store.removeTransferDiscount(confirming: amendedTransfer) == nil, "remove the discount with a current confirmation")
        let saved = try read()
        var expected = amended
        expected.entries[2].discountMinor = 0
        expected.entries[2].discountAccountID = nil
        expected.entries[2].updatedAt = saved.entries.first { $0.bookID == a.id && $0.id == transfer.id }!.updatedAt
        check(saved == expected, "only discount fields and the target timestamp change")
        check(store.entries.first?.reimbursementStatus == .refunded, "unrelated reimbursement remains derived on screen")
        let savedBytes = try Data(contentsOf: file)
        check(stale.removeTransferDiscount(confirming: amendedTransfer) != nil, "a stale store cannot remove the discount twice")
        let afterStale = try Data(contentsOf: file)
        check(afterStale == savedBytes, "stale store preserves winning bytes")
        let reopened = LedgerStore(fileURL: file, preferences: prefs, allowSeeding: false)
        check(reopened.balanceMinor(for: cashA.id, asOf: end) == 9_750 &&
              reopened.balanceMinor(for: cashB.id, asOf: end) == 20_200, "reopen retains principal and fee and removes only the discount credit")
        reopened.selectBook(b.id)
        check(reopened.removeTransferDiscount(confirming: amendedTransfer) != nil &&
              reopened.entries == [unrelated] && reopened.balanceMinor(for: other.id, asOf: end) == 30_055,
              "the same-ID entry and balance in the other book stay intact")
        print("PASS: \(count) targeted derived discount write scope checks")
    }

    private static func checkRefundIncomeWriteScope(in root: URL) throws {
        var count = 0
        func check(_ result: Bool, _ message: String) {
            precondition(result, message)
            count += 1
        }
        let date = Date(timeIntervalSince1970: 1_795_482_000)
        let refundDate = date.addingTimeInterval(3_600)
        let nextDay = date.addingTimeInterval(86_400)
        let a = LedgerBook(name: "虚构退款甲", createdAt: date)
        let b = LedgerBook(name: "虚构退款乙", createdAt: date, sortOrder: 1)
        let cash = LedgerAccount(name: "虚构甲现金", openingBalanceMinor: 10_000, bookID: a.id)
        let otherCash = LedgerAccount(name: "虚构乙现金", openingBalanceMinor: 20_000, bookID: b.id)
        let category = LedgerCategory(bookID: a.id, name: "虚构餐饮", kind: .expense)
        let old = LedgerEntry(date: date, kind: .expense, amountMinor: 100, accountID: cash.id,
            category: category.name, note: "虚构历史报销", bookID: a.id, categoryID: category.id,
            isReimbursable: true, reimbursementStatus: .pending, createdAt: date, updatedAt: date)
        let fullyRefunded = LedgerEntry(date: refundDate, kind: .refund, amountMinor: 100, accountID: cash.id,
            sourceExpenseID: old.id, category: "退款", note: "虚构全额退款", bookID: a.id, createdAt: refundDate, updatedAt: refundDate)
        let expense = LedgerEntry(date: date, kind: .expense, amountMinor: 1_000, accountID: cash.id,
            category: category.name, note: "虚构折扣支出", bookID: a.id, categoryID: category.id,
            discountMinor: 100, discountAccountID: cash.id, createdAt: date, updatedAt: date)
        let excess = LedgerEntry(date: refundDate, kind: .refund, amountMinor: 1_200, accountID: cash.id,
            sourceExpenseID: expense.id, category: "退款", note: "虚构超额退款", bookID: a.id,
            createdAt: refundDate, updatedAt: refundDate)
        let other = LedgerEntry(id: excess.id, date: date, kind: .income, amountMinor: 55, accountID: otherCash.id,
            category: "收入", note: "虚构乙同号流水", bookID: b.id, createdAt: date, updatedAt: date)
        let seed = LedgerDocument(books: [a, b], accounts: [cash, otherCash], categories: [category], tags: [],
            entries: [old, other, expense, fullyRefunded, excess])
        let file = root.appendingPathComponent("ledger.json")
        try LedgerPersistence(fileURL: file).save(seed)
        let original = try Data(contentsOf: file)
        let preferences = try LedgerFilePreferences(fileURL: root.appendingPathComponent("ledger.preferences.json"))
        let store = LedgerStore(fileURL: file, preferences: preferences, allowSeeding: false)
        func stored() throws -> LedgerDocument { try LedgerPersistence(fileURL: file).loadOrSeed(allowSeeding: false) }
        func showsOldRefund(_ candidate: LedgerStore) -> Bool {
            candidate.entries.first { $0.id == old.id }?.reimbursementStatus == .refunded
        }
        func excessIncome(_ candidate: LedgerStore) -> Int64? {
            LedgerRefundIncome.portions(in: candidate.entries, from: date, to: nextDay).first { $0.refund.id == excess.id }?.amount
        }
        check(showsOldRefund(store) && excessIncome(store) == 300, "the old refund is derived and the excess income is three yuan")
        let balance = store.balanceMinor(for: cash.id, asOf: nextDay)
        check(store.setRefundIncomeExcluded(refundID: excess.id, excluded: true) == nil, "exclude the selected refund income")
        var expected = seed
        expected.entries[4].refundIncomeExcluded = true
        let excluded = try stored()
        check(excluded == expected, "saving the exclusion preserves the raw historical states, other book and record order")
        check(showsOldRefund(store) && excessIncome(store) == nil &&
              store.balanceMinor(for: cash.id, asOf: nextDay) == balance, "exclusion changes only surplus statistics, not cash or derived status")
        let reopened = LedgerStore(fileURL: file, preferences: preferences, allowSeeding: false)
        check(reopened.entries.first { $0.id == excess.id }?.refundIncomeExcluded == true &&
              reopened.balanceMinor(for: cash.id, asOf: nextDay) == balance, "reopening preserves the selected flag and balance")
        check(reopened.setRefundIncomeExcluded(refundID: fullyRefunded.id, excluded: true) != nil,
              "ordinary refunds without excess cannot acquire the flag")
        check(reopened.setRefundIncomeExcluded(refundID: excess.id, excluded: false) == nil, "clear the exclusion")
        let restored = try Data(contentsOf: file)
        check(restored == original && excessIncome(reopened) == 300, "round trip restores exact bytes and reinstates computed income")
        reopened.selectBook(b.id)
        check(reopened.setRefundIncomeExcluded(refundID: excess.id, excluded: true) != nil &&
              reopened.entries == [other], "the other book's same identifier is protected")
        reopened.selectBook(a.id)
        let stale = LedgerStore(fileURL: file, preferences: preferences, allowSeeding: false)
        check(reopened.setRefundIncomeExcluded(refundID: excess.id, excluded: true) == nil, "the current store commits its change")
        let committed = try Data(contentsOf: file)
        var emissions = 0
        let observation = stale.$entries.dropFirst().sink { _ in emissions += 1 }
        check(stale.setRefundIncomeExcluded(refundID: excess.id, excluded: true) != nil, "the stale store receives a save rejection")
        let afterRejection = try Data(contentsOf: file)
        withExtendedLifetime(observation) {
            check(emissions == 0 && afterRejection == committed && excessIncome(stale) == 300,
                  "the rejection publishes no intermediate entries and preserves the committed bytes")
        }
        print("PASS: \(count) targeted refund income write scope checks")
    }
}
