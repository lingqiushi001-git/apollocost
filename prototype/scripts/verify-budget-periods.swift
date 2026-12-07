import Foundation

@main @MainActor enum BudgetPeriodChecks {
    static func main() throws {
        if CommandLine.arguments.contains("--annual-carry") {
            try checkAnnualCarry()
            return
        }
        var checks = 0
        func check(_ condition: @autoclosure () -> Bool, _ message: String) {
            guard condition() else { fatalError(message) }; checks += 1
        }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        func date(_ value: String) -> Date { ISO8601DateFormatter().date(from: value + "T12:00:00Z")! }
        let november = date("2026-11-10"), december = date("2026-12-10"), october = date("2026-10-10")
        let source = LedgerBook(name: "实验预算甲", monthlyBudgetMinor: 10000)
        let other = LedgerBook(name: "实验预算乙", sortOrder: 1)
        let parent = LedgerCategory(bookID: source.id, name: "餐饮", kind: .expense)
        let child = LedgerCategory(bookID: source.id, name: "三餐", kind: .expense, parentID: parent.id)
        let transport = LedgerCategory(bookID: source.id, name: "交通", kind: .expense)
        let otherCategory = LedgerCategory(bookID: other.id, name: "独立支出", kind: .expense)
        let a = LedgerAccount(name: "实验甲账户", openingBalanceMinor: 100000, bookID: source.id)
        let b = LedgerAccount(name: "实验乙账户", openingBalanceMinor: 100000, bookID: source.id)
        let c = LedgerAccount(name: "实验他账账户", openingBalanceMinor: 100000, bookID: other.id)
        let first = LedgerEntry(date: date("2026-11-01"), kind: .expense, amountMinor: 3000, accountID: a.id, category: child.name, note: "虚构实付", bookID: source.id, categoryID: child.id, discountMinor: 500)
        let second = LedgerEntry(date: november, kind: .expense, amountMinor: 2000, accountID: a.id, category: child.name, note: "虚构周支出", bookID: source.id, categoryID: child.id)
        let excluded = LedgerEntry(date: date("2026-11-11"), kind: .expense, amountMinor: 777, accountID: a.id, category: child.name, note: "不计预算", bookID: source.id, categoryID: child.id, excludeFromBudget: true)
        let fee = LedgerEntry(date: date("2026-11-09"), kind: .transfer, amountMinor: 100, fromAccountID: a.id, toAccountID: b.id, feeMinor: 100, category: "转账", note: "虚构手续费", bookID: source.id)
        let refund = LedgerEntry(date: date("2026-11-20"), kind: .refund, amountMinor: 1000, accountID: a.id, sourceExpenseID: first.id, category: "退款", note: "虚构后续退款", bookID: source.id)
        let unrelated = LedgerEntry(date: november, kind: .expense, amountMinor: 9000, accountID: c.id, category: otherCategory.name, note: "另账本", bookID: other.id, categoryID: otherCategory.id)
        let document = LedgerDocument(schemaVersion: 5, books: [source, other], accounts: [a,b,c], categories: [parent,child,transport,otherCategory], tags: [], entries: [first,second,excluded,fee,refund,unrelated])
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("apollocost-budget-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("fictional.json")
        try LedgerPersistence(fileURL: path).save(document)
        let oldBytes = try Data(contentsOf: path)
        let store = try openLedger(at: path); store.selectBook(source.id)
        check(store.activeBook?.periodBudgets == nil && (try? Data(contentsOf: path)) == oldBytes, "old schema stays unchanged on load")
        check(store.budgetAmount(cycle: .month, for: november, calendar: calendar) == 10000, "legacy monthly fallback")
        check(store.budgetAmount(cycle: .week, for: november, calendar: calendar) == nil && store.budgetAmount(cycle: .year, for: november, calendar: calendar) == nil, "cycles do not reuse monthly amounts")
        check(store.budgetSpentMinor(cycle: .month, for: november, calendar: calendar) == 3600, "monthly paid net refund plus fee excludes flagged expense and other book")
        check(store.budgetSpentMinor(cycle: .week, for: date("2026-11-01"), calendar: calendar) == 1500, "Sunday belongs to preceding Monday week")
        check(store.budgetSpentMinor(cycle: .week, for: november, calendar: calendar) == 2100, "weekly spending and transfer fee")
        check(store.budgetSpentMinor(cycle: .year, for: november, calendar: calendar) == 3600, "yearly accounting period")
        check(store.budgetSpentMinor(cycle: .month, for: november, categoryID: parent.id, calendar: calendar) == 3500, "parent includes child expense once and excludes account fee")
        for (cycle, value) in [(LedgerBudgetCycle.month, "200"), (.week, "50"), (.year, "1000")] {
            check(store.setBudget(amountText: value, cycle: cycle, for: november, calendar: calendar) == nil, "set cycle budget")
            check(store.budgetAmount(cycle: cycle, for: november, calendar: calendar) == Money.parseMinorUnits(value), "read same cycle budget")
        }
        check(store.budgetAmount(cycle: .month, for: october, calendar: calendar) == 10000 && store.budgetAmount(cycle: .month, for: december, calendar: calendar) == 10000, "custom month does not change surrounding months")
        check(store.setBudget(amountText: "40", cycle: .month, for: november, categoryID: parent.id, calendar: calendar) == nil, "parent budget")
        check(store.setBudget(amountText: "15", cycle: .month, for: november, categoryID: child.id, calendar: calendar) == nil, "child budget")
        check(store.setBudget(amountText: "5", cycle: .month, for: november, categoryID: transport.id, calendar: calendar) == nil, "second parent budget")
        check(store.sumCategoryBudgets(cycle: .month, for: november, parentID: parent.id, calendar: calendar) == nil && store.categoryBudgetAmount(parent.id, cycle: .month, for: november, calendar: calendar) == 1500, "sum child budgets into parent")
        check(store.sumCategoryBudgets(cycle: .month, for: november, calendar: calendar) == nil && store.budgetAmount(cycle: .month, for: november, calendar: calendar) == 2000, "total sums parents without counting child twice")
        check(store.useBudgetAsDefault(cycle: .month, for: november, calendar: calendar) == nil, "set monthly default")
        check(store.budgetAmount(cycle: .month, for: december, calendar: calendar) == 2000 && store.categoryBudgetAmount(child.id, cycle: .month, for: december, calendar: calendar) == 1500, "unconfigured period inherits defaults")
        check(store.setBudget(amountText: "30", cycle: .month, for: december, calendar: calendar) == nil && store.budgetAmount(cycle: .month, for: november, calendar: calendar) == 2000, "another period overrides independently")
        check(store.clearBudget(cycle: .month, for: december, calendar: calendar) == nil && store.budgetAmount(cycle: .month, for: december, calendar: calendar) == 0 && store.categoryBudgetAmount(child.id, cycle: .month, for: december, calendar: calendar) == nil, "clear period stores zero total and no category budgets")
        check(store.resetBudget(cycle: .month, for: december, calendar: calendar) == nil && store.budgetAmount(cycle: .month, for: december, calendar: calendar) == 2000, "reset period to defaults")
        check(store.useBudgetAsDefault(cycle: .week, for: november, calendar: calendar) == nil && store.budgetAmount(cycle: .week, for: date("2026-11-17"), calendar: calendar) == 5000, "weekly default is separate")
        let stable = try Data(contentsOf: path)
        check(store.setBudget(amountText: "-1", cycle: .month, for: november, calendar: calendar) != nil && (try? Data(contentsOf: path)) == stable, "negative amount cannot write")
        check(store.setBudget(amountText: "1", cycle: .month, for: november, categoryID: otherCategory.id, calendar: calendar) != nil && (try? Data(contentsOf: path)) == stable, "foreign book category cannot write")
        store.selectBook(other.id)
        check(store.budgetAmount(cycle: .month, for: november, calendar: calendar) == nil && store.budgetSpentMinor(cycle: .month, for: november, calendar: calendar) == 9000, "other book remains isolated")
        store.selectBook(source.id)
        check(store.copyBook(source.id) == nil, "copy budgeted book")
        let copied = store.books.first { $0.id != source.id && $0.id != other.id }!
        let persisted = try LedgerPersistence(fileURL: path).loadOrSeed()
        let copiedIDs = Set(persisted.categories.filter { $0.bookID == copied.id }.map(\.id))
        check((copied.categoryBudgets ?? []).allSatisfy { copiedIDs.contains($0.categoryID) } && copied.periodBudgets?.allSatisfy { $0.categories.allSatisfy { copiedIDs.contains($0.categoryID) } } == true, "copied budgets remap category identities")
        check(Dictionary(uniqueKeysWithValues: persisted.entries.map { ($0.id, $0) }) == Dictionary(uniqueKeysWithValues: document.entries.map { ($0.id, $0) }) && Dictionary(uniqueKeysWithValues: persisted.accounts.map { ($0.id, $0) }) == Dictionary(uniqueKeysWithValues: document.accounts.map { ($0.id, $0) }), "all budget changes preserve exact finance records by identity")
        let reloaded = try openLedger(at: path); reloaded.selectBook(source.id)
        check(reloaded.budgetAmount(cycle: .month, for: november, calendar: calendar) == 2000 && reloaded.budgetAmount(cycle: .week, for: november, calendar: calendar) == 5000, "periods survive reload")
        let booksBeforeFailure = reloaded.books
        try FileManager.default.removeItem(at: path); try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false)
        check(reloaded.setBudget(amountText: "999", cycle: .month, for: november, calendar: calendar) != nil && reloaded.books == booksBeforeFailure, "failed write cannot publish a new budget")
        var pacific = calendar; pacific.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let dst = LedgerBudgetCycle.week.interval(containing: date("2026-11-01"), calendar: pacific)!
        check(dst.duration == 169 * 3600 && LedgerBudgetCycle.week.key(for: date("2026-11-01"), calendar: pacific) == "2026-10-26", "DST week uses civil dates instead of seven fixed days")
        check(LedgerBudgetCycle.month.interval(containing: date("2028-02-15"), calendar: calendar)!.duration == 29 * 86400, "leap month boundary")
        check(LedgerBudgetCycle.year.interval(containing: date("2028-02-15"), calendar: calendar)!.duration == 366 * 86400, "leap year boundary")
        let constraintsPath = root.appendingPathComponent("hierarchy-constraints.json")
        try LedgerPersistence(fileURL: constraintsPath).save(document)
        let constraints = try openLedger(at: constraintsPath); constraints.selectBook(source.id)
        check(constraints.setBudget(amountText: "150", cycle: .month, for: november, categoryID: child.id, calendar: calendar) == nil, "child may raise the containing budgets")
        check(constraints.categoryBudgetAmount(parent.id, cycle: .month, for: november, calendar: calendar) == 15000 && constraints.budgetAmount(cycle: .month, for: november, calendar: calendar) == 15000, "parent and total rise to child sum")
        let constraintsBytes = try Data(contentsOf: constraintsPath)
        check(constraints.setBudget(amountText: "149.99", cycle: .month, for: november, categoryID: parent.id, calendar: calendar) == "总预算不能小于二级分类预算之和" && (try? Data(contentsOf: constraintsPath)) == constraintsBytes, "parent below children rejects without write")
        check(constraints.setBudget(amountText: "149.99", cycle: .month, for: november, calendar: calendar) == "总预算不能小于分类预算之和" && (try? Data(contentsOf: constraintsPath)) == constraintsBytes, "total below roots rejects without write")
        check(constraints.setBudget(amountText: "25", cycle: .month, for: november, categoryID: transport.id, calendar: calendar) == nil && constraints.budgetAmount(cycle: .month, for: november, calendar: calendar) == 17500, "another root raises total without double counting child")
        let constraintsDocument = try LedgerPersistence(fileURL: constraintsPath).loadOrSeed()
        check(Dictionary(uniqueKeysWithValues: constraintsDocument.entries.map { ($0.id, $0) }) == Dictionary(uniqueKeysWithValues: document.entries.map { ($0.id, $0) }) && Dictionary(uniqueKeysWithValues: constraintsDocument.accounts.map { ($0.id, $0) }) == Dictionary(uniqueKeysWithValues: document.accounts.map { ($0.id, $0) }), "hierarchy correction preserves finance records")
        let carryPath = root.appendingPathComponent("carry-and-exclusions.json")
        try LedgerPersistence(fileURL: carryPath).save(document)
        let carry = try openLedger(at: carryPath); carry.selectBook(source.id)
        check(carry.setBudgetCarrySettings(cycle: .month, enabled: true, startDate: nil, calendar: calendar) == nil && carry.budgetCarryoverMinor(cycle: .month, for: december, calendar: calendar) == 0, "enabled without start date has no carried amount")
        check(carry.setBudget(amountText: "50", cycle: .month, for: november, calendar: calendar) == nil && carry.setBudget(amountText: "40", cycle: .month, for: november, categoryID: parent.id, calendar: calendar) == nil && carry.setBudget(amountText: "15", cycle: .month, for: november, categoryID: child.id, calendar: calendar) == nil && carry.useBudgetAsDefault(cycle: .month, for: november, calendar: calendar) == nil, "fictional default snapshot for carry")
        check(carry.setBudgetCarrySettings(cycle: .month, enabled: true, startDate: november, calendar: calendar) == nil && carry.budgetCarryoverMinor(cycle: .month, for: november, calendar: calendar) == 0, "start period does not carry itself")
        check(carry.budgetCarryoverMinor(cycle: .month, for: december, calendar: calendar) == 1400 && carry.availableBudgetMinor(cycle: .month, for: december, calendar: calendar) == 6400, "previous budget minus net spending carries into next month")
        check(carry.budgetCarryoverMinor(cycle: .month, for: date("2027-01-10"), calendar: calendar) == 6400, "carry accumulates every prior configured period")
        check(carry.budgetCarryoverMinor(cycle: .month, for: december, categoryID: parent.id, calendar: calendar) == 500 && carry.budgetCarryoverMinor(cycle: .month, for: december, categoryID: child.id, calendar: calendar) == -2000, "category carry is independent and preserves deficits")
        check(carry.setBudgetCategoryExcluded(parent.id, excluded: true, cycle: .month, for: november, calendar: calendar) == nil && carry.budgetSpentMinor(cycle: .month, for: november, calendar: calendar) == 100, "parent exclusion removes descendant expense and retains transfer fee")
        check(carry.isBudgetCategoryExcluded(child.id, cycle: .month, for: november, calendar: calendar) && !carry.isBudgetCategoryExcluded(parent.id, cycle: .month, for: december, calendar: calendar), "exclusion applies to children within one snapshot only")
        let excludedBytes = try Data(contentsOf: carryPath)
        check(carry.setBudgetCategoryExcluded(child.id, excluded: false, cycle: .month, for: november, calendar: calendar) == "一级分类已设为不计入预算" && (try? Data(contentsOf: carryPath)) == excludedBytes, "excluded parent prevents child override without writing")
        check(carry.budgetCarryoverMinor(cycle: .month, for: december, categoryID: parent.id, calendar: calendar) == 0 && carry.budgetCarryoverMinor(cycle: .month, for: december, categoryID: child.id, calendar: calendar) == 0, "excluded parent resets own and descendant carry")
        check(carry.setBudgetCategoryExcluded(parent.id, excluded: false, cycle: .month, for: november, calendar: calendar) == nil && carry.budgetSpentMinor(cycle: .month, for: november, calendar: calendar) == 3600, "unmark restores budget spending")
        check(carry.clearBudget(cycle: .month, for: december, calendar: calendar) == nil && carry.setBudget(amountText: "", cycle: .month, for: december, calendar: calendar) == nil && carry.budgetCarryoverMinor(cycle: .month, for: date("2027-01-10"), calendar: calendar) == 0, "missing period budget resets accumulated carry")
        check(carry.setBudgetCarrySettings(cycle: .month, enabled: false, startDate: november, calendar: calendar) == nil && carry.budgetCarryoverMinor(cycle: .month, for: december, calendar: calendar) == 0, "disabled carry contributes nothing")
        check(carry.setBudgetCarrySettings(cycle: .month, enabled: true, startDate: date("2027-01-10"), calendar: calendar) == nil && carry.budgetCarryoverMinor(cycle: .month, for: december, calendar: calendar) == 0 && !carry.budgetCarrySettings(cycle: .week).enabled, "future carry start and different cycles stay isolated")
        let carryReloaded = try openLedger(at: carryPath); carryReloaded.selectBook(source.id)
        let reloadedCarry = carryReloaded.budgetCarrySettings(cycle: .month, calendar: calendar)
        check(reloadedCarry.enabled && reloadedCarry.startDate == calendar.dateInterval(of: .month, for: date("2027-01-10"))?.start, "settings survive reload with civil period normalization")
        let carryDocument = try LedgerPersistence(fileURL: carryPath).loadOrSeed()
        check(Dictionary(uniqueKeysWithValues: carryDocument.entries.map { ($0.id, $0) }) == Dictionary(uniqueKeysWithValues: document.entries.map { ($0.id, $0) }) && Dictionary(uniqueKeysWithValues: carryDocument.accounts.map { ($0.id, $0) }) == Dictionary(uniqueKeysWithValues: document.accounts.map { ($0.id, $0) }), "carry and exclusions never mutate entries or accounts")
        let historyPath = root.appendingPathComponent("default-history.json")
        try LedgerPersistence(fileURL: historyPath).save(document)
        let history = try openLedger(at: historyPath); history.selectBook(source.id)
        let january = date("2026-01-10"), february = date("2026-02-10"), march = date("2026-03-10"), april = date("2026-04-10")
        check(history.setBudget(amountText: "100", cycle: .month, for: january, calendar: calendar) == nil && history.setBudget(amountText: "10", cycle: .month, for: january, categoryID: parent.id, calendar: calendar) == nil && history.useBudgetAsDefault(cycle: .month, for: january, calendar: calendar) == nil, "first dated default")
        check(history.setBudget(amountText: "50", cycle: .month, for: february, calendar: calendar) == nil, "specific period captures its default snapshot")
        check(history.setBudget(amountText: "200", cycle: .month, for: march, calendar: calendar) == nil && history.setBudget(amountText: "20", cycle: .month, for: march, categoryID: parent.id, calendar: calendar) == nil && history.useBudgetAsDefault(cycle: .month, for: march, calendar: calendar) == nil, "later dated default")
        check(history.budgetAmount(cycle: .month, for: january, calendar: calendar) == 10000 && history.budgetAmount(cycle: .month, for: april, calendar: calendar) == 20000, "date resolves the corresponding default version")
        check(history.budgetAmount(cycle: .month, for: february, calendar: calendar) == 5000 && history.categoryBudgetAmount(parent.id, cycle: .month, for: february, calendar: calendar) == 1000, "later defaults do not rewrite a specific period or its categories")
        check(history.resetBudget(cycle: .month, for: february, calendar: calendar) == nil && history.budgetAmount(cycle: .month, for: february, calendar: calendar) == 20000 && history.categoryBudgetAmount(parent.id, cycle: .month, for: february, calendar: calendar) == 2000, "explicit reset takes the latest default snapshot")
        check(history.clearBudget(cycle: .month, for: february, calendar: calendar) == nil && history.setBudget(amountText: "300", cycle: .month, for: march, calendar: calendar) == nil && history.useBudgetAsDefault(cycle: .month, for: march, calendar: calendar) == nil && history.categoryBudgetAmount(parent.id, cycle: .month, for: february, calendar: calendar) == nil && history.budgetAmount(cycle: .month, for: february, calendar: calendar) == 0, "cleared period cannot re-inherit category budgets")
        check(history.setBudget(amountText: "150", cycle: .month, for: january, calendar: calendar) == nil && history.useBudgetAsDefault(cycle: .month, for: january, calendar: calendar) == nil && history.budgetAmount(cycle: .month, for: april, calendar: calendar) == 15000 && history.budgetAmount(cycle: .month, for: march, calendar: calendar) == 30000, "backdated default replaces later defaults while specific periods remain intact")
        print("PASS: \(checks) isolated budget period, default history, carry and exclusion checks")
    }

    private static func openLedger(at url: URL) throws -> LedgerStore {
        let preferenceURL = url.deletingPathExtension().appendingPathExtension("preferences.json")
        let preferences = try LedgerFilePreferences(fileURL: preferenceURL)
        return LedgerStore(fileURL: url, preferences: preferences)
    }

    private static func checkAnnualCarry() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
            calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
        }
        let december = date(2026, 12, 31)
        let january = date(2027, 1, 1)
        let followingYear = date(2028, 1, 1)
        let budgetDate = date(2026, 11, 23)
        var book = LedgerBook(name: "虚构年度预算甲", monthlyBudgetMinor: 5_000)
        book.periodBudgets = [
            LedgerPeriodBudget(cycle: .year, periodKey: "2026-01-01", totalMinor: 8_023),
            LedgerPeriodBudget(cycle: .year, periodKey: "2027-01-01", totalMinor: 10_000),
            LedgerPeriodBudget(cycle: .year, periodKey: "2028-01-01", totalMinor: 3_700)
        ]
        var otherBook = LedgerBook(name: "虚构年度预算乙", sortOrder: 1)
        otherBook.periodBudgets = [LedgerPeriodBudget(cycle: .year, periodKey: "2027-01-01", totalMinor: 2_200)]
        let category = LedgerCategory(bookID: book.id, name: "虚构日常", kind: .expense)
        let account = LedgerAccount(name: "虚构年度现金", openingBalanceMinor: 50_000, bookID: book.id)
        let priorExpense = LedgerEntry(date: december, kind: .expense, amountMinor: 3_023, accountID: account.id,
            category: category.name, note: "", bookID: book.id, categoryID: category.id)
        let laterRefund = LedgerEntry(date: january, kind: .refund, amountMinor: 1_000, accountID: account.id,
            sourceExpenseID: priorExpense.id, category: "退款", note: "", bookID: book.id)
        let currentExpense = LedgerEntry(date: january, kind: .expense, amountMinor: 11_000, accountID: account.id,
            category: category.name, note: "", bookID: book.id, categoryID: category.id)
        let excluded = LedgerEntry(date: january, kind: .expense, amountMinor: 791, accountID: account.id,
            category: category.name, note: "", bookID: book.id, categoryID: category.id, excludeFromBudget: true)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("apollocost-annual-carry-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("fictional.json")
        var document = LedgerDocument.starter()
        document.books = [book, otherBook]
        document.accounts = [account]
        document.categories = [category]
        document.entries = [priorExpense, laterRefund, currentExpense, excluded]
        try LedgerPersistence(fileURL: url).save(document)
        let baseline = try LedgerPersistence(fileURL: url).loadOrSeed()
        let store = try openLedger(at: url)

        var count = 0
        func check(_ pass: @autoclosure () throws -> Bool, _ description: String) throws {
            guard try pass() else {
                throw NSError(domain: "AnnualBudgetCarry", code: 1, userInfo: [NSLocalizedDescriptionKey: description])
            }
            count += 1
            print("PASS \(description)")
        }
        try check(store.budgetSpentMinor(cycle: .year, for: december, calendar: calendar) == 2_023,
                  "January refund reduces the prior year’s budget spending")
        try check(store.budgetSpentMinor(cycle: .year, for: january, calendar: calendar) == 11_000,
                  "the new year includes its own expense, excluding the refund and marked expense")
        try check(store.availableBudgetMinor(cycle: .year, for: january, calendar: calendar) == -1_000,
                  "with carry disabled the new year initially has a 10.00 deficit")
        try check(store.setBudgetCarrySettings(cycle: .year, enabled: true, startDate: budgetDate, calendar: calendar) == nil,
                  "save annual carry from a date in 2026")
        try check(store.budgetCarrySettings(cycle: .year, calendar: calendar).startDate ==
                  calendar.dateInterval(of: .year, for: budgetDate)?.start, "the carry start is January 1 of the selected year")
        try check(store.budgetCarryoverMinor(cycle: .year, for: december, calendar: calendar) == 0 &&
                  store.availableBudgetMinor(cycle: .year, for: december, calendar: calendar) == 6_000,
                  "the start year has 60.00 left and does not carry itself")
        try check(store.budgetCarryoverMinor(cycle: .year, for: january, calendar: calendar) == 6_000 &&
                  store.availableBudgetMinor(cycle: .year, for: january, calendar: calendar) == 5_000,
                  "January 1 takes exactly 60.00 from the prior year")
        try check(store.budgetCarryoverMinor(cycle: .year, for: followingYear, calendar: calendar) == 5_000 &&
                  store.availableBudgetMinor(cycle: .year, for: followingYear, calendar: calendar) == 8_700,
                  "the following year accumulates the two years’ remainder exactly once")
        let reopened = try openLedger(at: url)
        try check(reopened.budgetCarryoverMinor(cycle: .year, for: january, calendar: calendar) == 6_000 &&
                  !reopened.budgetCarrySettings(cycle: .month, calendar: calendar).enabled &&
                  reopened.budgetAmount(cycle: .month, for: january, calendar: calendar) == 5_000,
                  "reopening retains annual carry and preserves the monthly budget")
        reopened.selectBook(otherBook.id)
        try check(reopened.activeBookID == otherBook.id &&
                  reopened.availableBudgetMinor(cycle: .year, for: january, calendar: calendar) == 2_200 &&
                  reopened.budgetCarryoverMinor(cycle: .year, for: january, calendar: calendar) == 0,
                  "a separate book does not inherit the enabled carry or amount")
        reopened.selectBook(book.id)
        try check(reopened.setBudgetCarrySettings(cycle: .year, enabled: true, startDate: january, calendar: calendar) == nil &&
                  reopened.budgetCarryoverMinor(cycle: .year, for: followingYear, calendar: calendar) == -1_000 &&
                  reopened.availableBudgetMinor(cycle: .year, for: followingYear, calendar: calendar) == 2_700,
                  "starting at 2027 carries the 10.00 deficit into 2028")
        try check(reopened.setBudgetCarrySettings(cycle: .year, enabled: false, startDate: january, calendar: calendar) == nil,
                  "disable annual carry")
        let finalStore = try openLedger(at: url)
        try check(finalStore.budgetCarryoverMinor(cycle: .year, for: followingYear, calendar: calendar) == 0 &&
                  finalStore.availableBudgetMinor(cycle: .year, for: followingYear, calendar: calendar) == 3_700,
                  "after reopening with carry off, 2028 has only its 37.00 budget")
        var saved = try LedgerPersistence(fileURL: url).loadOrSeed()
        try check(saved.books[0].budgetCarrySettings?.count == 1, "repeated carry edits leave a single annual setting")
        saved.books[0].budgetCarrySettings = baseline.books[0].budgetCarrySettings
        try check(saved == baseline, "all accounting objects, budgets and the other book remain unchanged")
        print("PASS: \(count) annual budget carry checks")
    }
}
