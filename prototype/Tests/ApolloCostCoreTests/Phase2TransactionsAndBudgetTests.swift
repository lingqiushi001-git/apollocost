import Foundation
import Testing
@testable import ApolloCostCore

@MainActor
@Suite("Phase 2A 特殊交易")
struct Phase2TransactionsTests {
    private struct Fixture {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("phase2-tx-" + UUID().uuidString)
        let store: LedgerStore
        let book: LedgerBook
        let cash: LedgerAccount
        let bank: LedgerAccount
        let usd: LedgerAccount
        let hkd: LedgerAccount
        let category: LedgerCategory
        var url: URL { directory.appendingPathComponent("ledger.json") }

        @MainActor init(sortOrder: Int = 0) throws {
            let book = LedgerBook(name: "合成交易测试")
            func wallet(_ name: String, _ code: String, _ rate: String, order: Int) -> LedgerAccount {
                var result = LedgerAccount(name: name, openingBalanceMinor: 0, bookID: book.id,
                                           kind: .cash, currencyCode: code, sortOrder: order)
                result.openingCurrencyCode = code
                result.assetValuationRate = rate
                return result
            }
            let cash = LedgerAccount(name: "合成现金", openingBalanceMinor: 0, bookID: book.id, sortOrder: sortOrder)
            let bank = LedgerAccount(name: "合成储蓄", openingBalanceMinor: 0, bookID: book.id, kind: .bank, sortOrder: 1)
            let usd = wallet("合成美元", "USD", "7", order: 2)
            let hkd = wallet("合成港元", "HKD", "0.875", order: 3)
            let category = LedgerCategory(bookID: book.id, name: "合成消费", kind: .expense)
            self.book = book
            self.cash = cash
            self.bank = bank
            self.usd = usd
            self.hkd = hkd
            self.category = category
            store = try LedgerStartup.openLocalStore(at: directory.appendingPathComponent("ledger.json")) {
                LedgerDocument(schemaVersion: 11, books: [book], accounts: [cash, bank, usd, hkd],
                               categories: [category], tags: [], entries: [])
            }
        }

        @MainActor func expense(currency: String = "CNY") throws -> LedgerEntry {
            let draft = store.makeDraft(kind: .expense)
            store.selectRecordAccount(currency == "USD" ? usd.id : cash.id, draft: draft)
            draft.selectCategory(category)
            draft.amountText = "10"
            draft.date = Date(timeIntervalSince1970: 1_704_024_000) // 2023-12-31 UTC
            try #require(store.save(draft) == nil)
            return try #require(store.entries.first { $0.kind == .expense })
        }
    }

    @Test func transferAdjustmentDeletionPreservesTheOppositeSide() throws {
        let f = try Fixture()
        defer { try? FileManager.default.removeItem(at: f.directory) }
        let s = f.store
        let draft = s.makeDraft(kind: .transfer)
        draft.fromAccountID = f.cash.id
        draft.toAccountID = f.bank.id
        draft.amountText = "30"
        draft.feeText = "2"
        draft.feeAccountID = f.bank.id
        draft.discountText = "1"
        draft.discountAccountID = f.cash.id
        try #require(s.save(draft) == nil)
        let initial = try #require(s.entries.first)
        #expect(initial.feeMinor == 200 && initial.discountMinor == 100)
        #expect(s.balanceMinor(for: f.cash.id) == -2900 && s.balanceMinor(for: f.bank.id) == 2800)
        try #require(s.removeTransferDiscount(confirming: initial) == nil)
        let feeOnly = try #require(s.entries.first)
        #expect(feeOnly.feeMinor == 200 && feeOnly.feeAccountID == f.bank.id && feeOnly.discountMinor == 0)
        let edit = s.makeDraft(kind: .transfer, editing: feeOnly.id)
        edit.discountText = "1"
        edit.discountAccountID = f.cash.id
        try #require(s.save(edit) == nil)
        let restored = try #require(s.entries.first)
        try #require(s.removeTransferFee(confirming: restored) == nil)
        let updated = try #require(s.entries.first)
        #expect(updated.feeMinor == 0 && updated.discountAccountID == f.cash.id)
        #expect(s.removeTransferDiscount(confirming: initial) != nil)
        try #require(s.removeTransferDiscount(confirming: updated) == nil)
        let reopened = try LedgerStartup.openLocalStore(at: f.url)
        #expect(reopened.entries.first?.id == initial.id)
        #expect(reopened.balanceMinor(for: f.cash.id) == -3000 && reopened.balanceMinor(for: f.bank.id) == 3000)
    }

    @Test func recurringTransferOwnsBothAdjustments() throws {
        let f = try Fixture()
        defer { try? FileManager.default.removeItem(at: f.directory) }
        let due = Date(timeIntervalSince1970: 1_797_408_000)
        let transfer = LedgerRecurringTransfer(fromAccountID: f.cash.id, toAccountID: f.bank.id,
            feeMinor: 15, feeAccountID: f.cash.id, discountMinor: 7, discountAccountID: f.bank.id)
        let draft = LedgerRecurringPlanDraft(bookID: f.book.id, name: "周期测试", kind: .transfer,
            accountID: nil, categoryID: nil, amountMinor: 340, note: "", startAt: due, totalOccurrences: 2,
            timeZoneIdentifier: "Etc/UTC", transfer: transfer)
        try #require(f.store.createRecurringPlan(draft, now: due.addingTimeInterval(-1000)) == nil)
        let plan = try #require(f.store.currentRecurringPlans.first)
        let occurrence = try #require(plan.pendingOccurrenceID)
        try #require(f.store.postRecurringOccurrence(planID: plan.id, capturedOccurrenceID: occurrence, now: due) == nil)
        let source = try #require(f.store.entries.first { $0.isRecurringOwned })
        #expect(f.store.removeTransferFee(confirming: source) != nil)
        #expect(f.store.removeTransferDiscount(confirming: source) != nil)
        #expect(f.store.entries.first == source)
    }

    @Test func splitRulesAndConversion() throws {
        let f = try Fixture()
        defer { try? FileManager.default.removeItem(at: f.directory) }
        let draft = f.store.makeDraft(kind: .expense)
        draft.selectCategory(f.category)
        let a = EntrySplitDraft(accountID: f.cash.id, amountText: "6", discountText: "1")
        let b = EntrySplitDraft(accountID: f.bank.id, amountText: "4")
        #expect(draft.applySplitPayment([a], total: 600) != nil)
        #expect(draft.applySplitPayment([a, .init(accountID: f.cash.id, amountText: "4")], total: 1000) != nil)
        #expect(draft.applySplitPayment([a, .init(accountID: f.bank.id, amountText: "0")], total: 600) != nil)
        #expect(draft.applySplitPayment([a, b], total: 999) != nil)
        #expect(draft.applySplitPayment([a, .init(accountID: f.bank.id, amountText: "4", discountText: "1")], total: 1000) != nil)
        try #require(draft.applySplitPayment([a, b], total: 1000) == nil)
        try #require(f.store.save(draft) == nil)
        let entry = try #require(f.store.entries.first)
        #expect(f.store.splitMembers(of: entry).count == 2 && entry.discountMinor == 100)
        #expect(f.store.balanceMinor(for: f.cash.id) == -500 && f.store.balanceMinor(for: f.bank.id) == -400)
        try #require(f.store.switchSplitPaymentToSingleAccount(f.bank.id, confirming: entry) == nil)
        #expect(f.store.entries.first?.isSplitGroupMember == false && f.store.entries.first?.accountID == f.bank.id)
    }

    @Test func crossYearRefundsUseFrozenRatesAndReallocateOnRevocation() throws {
        let f = try Fixture()
        defer { try? FileManager.default.removeItem(at: f.directory) }
        let s = f.store
        let expense = try f.expense(currency: "USD")
        let january = expense.date.addingTimeInterval(86_400 * 2)
        let february = january.addingTimeInterval(86_400 * 34)
        func post(_ text: String, _ currency: String, to account: LedgerAccount, on date: Date) -> String? {
            s.recordRefund(confirming: expense, amountText: text, currencyCode: currency,
                           accountID: account.id, date: date, note: "")
        }
        #expect(post("1", "USD", to: f.usd, on: expense.date.addingTimeInterval(-86_400)) != nil)
        try #require(post("4", "USD", to: f.usd, on: january) == nil)
        #expect(s.remainingRefundMinor(for: expense.id) == 4200)
        try #require(post("56", "CNY", to: f.hkd, on: february) == nil)
        let excess = try #require(s.entries.first { $0.crossCurrencyRefund != nil })
        #expect(excess.thirdCurrencyRefundPosting?.roundedAccountMinor == 6400)
        #expect(s.balanceMinor(for: f.hkd.id) == 6400 && s.remainingRefundMinor(for: expense.id) == 0)
        #expect(LedgerRefundIncome.portion(forRefund: excess, in: s.entries)?.amount == 1400)
        try #require(s.setRefundIncomeExcluded(refundID: excess.id, excluded: true) == nil)
        try #require(s.setCustomRate("0.9", for: "HKD") == nil)
        let reopened = try LedgerStartup.openLocalStore(at: f.url)
        let excluded = try #require(reopened.entries.first { $0.id == excess.id })
        #expect(LedgerRefundIncome.portion(forRefund: excluded, in: reopened.entries) == nil)
        #expect(LedgerRefundIncome.portion(forRefund: excluded, in: reopened.entries, includesExcluded: true)?.amount == 1400)
        #expect(reopened.balanceMinor(for: f.hkd.id) == 6400)
        let first = try #require(reopened.entries.first { $0.kind == .refund && $0.id != excess.id })
        reopened.pendingDeleteID = first.id
        reopened.deletePendingEntry()
        #expect(reopened.remainingRefundMinor(for: expense.id) == 1400)
        #expect(LedgerRefundIncome.portion(forRefund: excluded, in: reopened.entries, includesExcluded: true) == nil)
        try #require(reopened.cancelReplicaRefunds(expenseID: expense.id) == nil)
        #expect(reopened.entries.map(\.id) == [expense.id])
        #expect(reopened.balanceMinor(for: f.hkd.id) == 0 && reopened.remainingRefundMinor(for: expense.id) == 7000)
    }

    @Test func cnySourceWithForeignRefundAndThirdCurrencyDestination() throws {
        let f = try Fixture()
        defer { try? FileManager.default.removeItem(at: f.directory) }
        let source = try f.expense()
        let error = f.store.recordRefund(confirming: source, amountText: "2", currencyCode: "USD",
                                         accountID: f.hkd.id, date: source.date, note: "第三币到账")
        try #require(error == nil)
        let reopened = try LedgerStartup.openLocalStore(at: f.url)
        let refund = try #require(reopened.entries.first { $0.kind == .refund })
        #expect(refund.importedRefundFX?.sourceAmountMinor == 200)
        #expect(reopened.balanceMinor(for: f.hkd.id) == 1600)
        #expect(LedgerRefundIncome.portion(forRefund: refund, in: reopened.entries)?.amount == 400)
    }

    @Test func duplicateLookupsAndExhaustedAccountOrder() throws {
        let f = try Fixture(sortOrder: .max)
        defer { try? FileManager.default.removeItem(at: f.directory) }
        let expense = try f.expense()
        var doc = f.store.searchDocument
        var duplicate = f.cash
        duplicate.name = "重复账户别名"
        doc.accounts.append(duplicate)
        let tag = LedgerTag(bookID: f.book.id, name: "首个标签")
        var later = tag
        later.name = "重复标签别名"
        doc.tags = [tag, later]
        doc.entries[0].tagIDs = [tag.id]
        func results(_ query: String) -> [UUID] {
            LedgerSearchEngine.filter(doc, using: LedgerSearchFilter(query: query), asOf: expense.date).map(\.id)
        }
        #expect(results(f.cash.name) == [expense.id] && results(tag.name) == [expense.id])
        #expect(results(duplicate.name).isEmpty && results(later.name).isEmpty)
        let interval = DateInterval(start: expense.date, duration: 86400)
        #expect(LedgerStatisticsEngine.snapshot(document: doc, scope: .init(), period: interval,
            groupsParents: true, showsHidden: false)?.expense == expense.amountMinor)
        let before = try Data(contentsOf: f.url)
        let error = f.store.createReplicaAccount(name: "超限", note: "", typeID: "现金钱包", balanceText: "0",
            currencyCode: "CNY", ownerBookID: f.book.id, includesInAssets: true, selectableForRecords: true)
        #expect(error != nil && f.store.accounts.count == 4)
        #expect(try Data(contentsOf: f.url) == before)
    }
}

@MainActor
@Suite("Phase 2A 报销生命周期")
struct Phase2ReimbursementTests {
    private struct Fixture {
        let directory: URL
        let store: LedgerStore
        let book: LedgerBook
        let other: LedgerBook
        let account: LedgerAccount
        let sources: [LedgerEntry]
        let date: Date

        @MainActor init() throws {
            directory = FileManager.default.temporaryDirectory.appendingPathComponent("claims-" + UUID().uuidString)
            let book = LedgerBook(name: "合成出差"), other = LedgerBook(name: "合成隔离")
            let account = LedgerAccount(name: "合成储蓄", openingBalanceMinor: 20_000, bookID: book.id, kind: .bank)
            let category = LedgerCategory(bookID: book.id, name: "交通", kind: .expense)
            let date = Date(timeIntervalSince1970: 1_700_000_000)
            let sources = [Int64(800), 600, 300].enumerated().map { index, amount in
                LedgerEntry(date: date.addingTimeInterval(Double(index) - 120), kind: .expense,
                            amountMinor: amount, accountID: account.id, category: category.name, note: "",
                            bookID: book.id, categoryID: category.id, isReimbursable: true, reimbursementStatus: .pending)
            }
            self.book = book
            self.other = other
            self.account = account
            self.sources = sources
            self.date = date
            let url = directory.appendingPathComponent("ledger.json")
            store = try LedgerStartup.openLocalStore(at: url) {
                LedgerDocument(books: [book, other], accounts: [account], categories: [category], tags: [], entries: sources)
            }
            store.selectBook(book.id)
        }
    }

    @Test func partialPaymentCanRemainPendingOrCloseAndExcessPostsOnlyOnce() throws {
        let f = try Fixture()
        defer { try? FileManager.default.removeItem(at: f.directory) }
        let store = f.store
        let split = f.sources[0], closed = f.sources[1], excess = f.sources[2]
        #expect(store.applyReimbursement(expenseID: split.id, amountText: "5", date: f.date, accountID: nil,
                                         remainderPolicy: .keepPending, splitsPendingRemainder: true) == nil)
        #expect(store.entries.first { $0.id == split.id }?.amountMinor == 800)
        #expect(store.entries.first { $0.id == split.id }?.reimbursementStatus == .partial)
        #expect(store.remainingReimbursementMinor(for: split.id) == 300)
        #expect(store.applyReimbursement(expenseID: closed.id, amountText: "4", date: f.date, accountID: f.account.id,
                                         remainderPolicy: .closeRemainder, splitsPendingRemainder: true) == nil)
        let under = try #require(store.entries.first { $0.isClaimIncome(for: closed.id) })
        #expect(store.entries.first { $0.id == closed.id }?.reimbursementStatus == .completed)
        #expect(store.entries.contains { $0.reimbursementAdjustmentReceiptID == under.id && $0.kind == .expense && $0.amountMinor == 200 })
        #expect(store.applyReimbursement(expenseID: excess.id, amountText: "5", date: f.date, accountID: f.account.id,
                                         remainderPolicy: .closeRemainder, splitsPendingRemainder: true) == nil)
        let over = try #require(store.entries.first { $0.isClaimIncome(for: excess.id) })
        #expect(store.entries.contains { $0.reimbursementAdjustmentReceiptID == over.id && $0.kind == .income && $0.amountMinor == 200 })
        #expect(store.balanceMinor(for: f.account.id) == 20_000 - 1700 + 900)
    }

    @Test func groupedReceiptReallocatesRestoresEverySourceAndRejectsStaleOrForeignBook() throws {
        let f = try Fixture()
        defer { try? FileManager.default.removeItem(at: f.directory) }
        let store = f.store, ids = Set(f.sources.map(\.id))
        let snapshot = try #require(store.captureReimbursementSelection(expenseIDs: ids, completed: false))
        store.selectBook(f.other.id)
        #expect(store.applyReplicaBatchReimbursement(expenseIDs: ids, accountID: nil, date: f.date,
                                                      amountText: "10", expectedSelection: snapshot) != nil)
        store.selectBook(f.book.id)
        #expect(store.applyReplicaBatchReimbursement(expenseIDs: ids, accountID: nil, date: f.date,
                                                      amountText: "10", expectedSelection: snapshot) == nil)
        let receipt = try #require(store.entries.first { $0.isGroupedReimbursementReceipt })
        #expect(f.sources.map { receipt.claimAmount(for: $0.id) } == [800, 200, 0])
        let beforeEdit = try #require(store.captureReimbursementSelection(expenseIDs: ids, completed: true))
        #expect(store.updateReplicaReimbursementReceipt(receiptID: receipt.id, amountText: "20", accountID: f.account.id,
                                                         date: f.date, note: "合成收款") == nil)
        let changed = try #require(store.entries.first { $0.id == receipt.id })
        #expect(f.sources.map { changed.claimAmount(for: $0.id) } == [800, 600, 600])
        #expect(store.entries.contains { $0.reimbursementAdjustmentReceiptID == receipt.id && $0.kind == .income && $0.amountMinor == 300 })
        #expect(store.cancelReplicaReimbursement(expenseIDs: ids, expectedSelection: beforeEdit) != nil)
        #expect(store.cancelReplicaReimbursement(expenseIDs: [f.sources[2].id]) == nil)
        let reopened = try LedgerStartup.openLocalStore(at: f.directory.appendingPathComponent("ledger.json"))
        #expect(Set(reopened.entries.map(\.id)) == ids)
        #expect(reopened.entries.allSatisfy { $0.reimbursementStatus == .pending && $0.reimbursementAmountMinor == 0 })
        #expect(reopened.balanceMinor(for: f.account.id) == 18_300)
    }
}

@MainActor
@Suite("Phase 2A 周期预算")
struct Phase2BudgetTests {
    private struct Fixture {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("phase2-budget-" + UUID().uuidString)
        let store: LedgerStore
        let parent: LedgerCategory
        let child: LedgerCategory
        let date: Date
        let calendar: Calendar
        let other: LedgerBook

        @MainActor init() throws {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
            let date = try #require(calendar.date(from: DateComponents(year: 2024, month: 6, day: 12, hour: 12)))
            let book = LedgerBook(name: "预算测试", monthlyBudgetMinor: 5000)
            let other = LedgerBook(name: "独立测试账本", sortOrder: 1)
            let account = LedgerAccount(name: "预算现金", openingBalanceMinor: 8000, bookID: book.id)
            let parent = LedgerCategory(bookID: book.id, name: "餐饮", kind: .expense)
            let child = LedgerCategory(bookID: book.id, name: "午餐", kind: .expense, parentID: parent.id)
            let entry = LedgerEntry(date: date, kind: .expense, amountMinor: 1000, accountID: account.id,
                                    category: child.name, note: "", bookID: book.id, categoryID: child.id)
            self.parent = parent
            self.child = child
            self.date = date
            self.calendar = calendar
            self.other = other
            store = try LedgerStartup.openLocalStore(at: directory.appendingPathComponent("ledger.json")) {
                LedgerDocument(books: [book, other], accounts: [account], categories: [parent, child], tags: [], entries: [entry])
            }
            store.selectBook(book.id)
        }
    }

    @Test func carrySignsAreIndependentForEachCycleAndPersist() throws {
        let f = try Fixture()
        defer { try? FileManager.default.removeItem(at: f.directory) }
        let store = f.store
        let annual = try #require(LedgerBudgetCycle.year.interval(containing: f.date, calendar: f.calendar))
        for cycle in LedgerBudgetCycle.allCases {
            let next = try #require(cycle.interval(containing: f.date, calendar: f.calendar)).end
            #expect(store.setBudget(amountText: "15", cycle: cycle, for: f.date, calendar: f.calendar) == nil)
            #expect(store.setBudgetCarrySettings(cycle: cycle, enabled: true, startDate: f.date,
                                                  calendar: f.calendar, carriesSurplus: true, carriesDeficit: false) == nil)
            #expect(store.budgetBalance(cycle: cycle, for: next, calendar: f.calendar).carried == 500)
            #expect(store.setBudget(amountText: "5", cycle: cycle, for: f.date, calendar: f.calendar) == nil)
            #expect(store.budgetBalance(cycle: cycle, for: next, calendar: f.calendar).carried == 0)
            #expect(store.setBudgetCarrySettings(cycle: cycle, enabled: true, startDate: f.date,
                                                  calendar: f.calendar, carriesSurplus: false, carriesDeficit: true) == nil)
            #expect(store.budgetBalance(cycle: cycle, for: next, calendar: f.calendar).carried == -500)
            #expect(store.setBudget(amountText: "10", cycle: cycle, for: next, calendar: f.calendar) == nil)
            #expect(store.budgetBalance(cycle: cycle, for: next, calendar: f.calendar).remaining == 500)
            #expect(store.setBudget(amountText: "15", cycle: cycle, for: f.date, calendar: f.calendar) == nil)
            #expect(store.budgetBalance(cycle: cycle, for: next, calendar: f.calendar).carried == 0)
        }
        #expect(store.setBudgetCarrySettings(cycle: .month, enabled: false, startDate: f.date, calendar: f.calendar) == nil)
        #expect(store.setBudgetCarrySettings(cycle: .year, enabled: true, startDate: f.date, calendar: f.calendar) == nil)
        #expect(!store.budgetCarrySettings(cycle: .year).carriesSurplus)
        #expect(store.setBudgetCarrySettings(cycle: .year, enabled: true, startDate: f.date, calendar: f.calendar,
                                              carriesSurplus: true, carriesDeficit: true) == nil)
        let reopened = try LedgerStartup.openLocalStore(at: f.directory.appendingPathComponent("ledger.json"))
        #expect(!reopened.budgetCarrySettings(cycle: .month).enabled)
        #expect(reopened.budgetCarrySettings(cycle: .week).carriesDeficit)
        #expect(!reopened.budgetCarrySettings(cycle: .week).carriesSurplus)
        #expect(reopened.budgetCarrySettings(cycle: .year).carriesSurplus)
        #expect(reopened.budgetBalance(cycle: .year, for: annual.end, calendar: f.calendar).carried == 500)
        reopened.selectBook(f.other.id)
        #expect(!reopened.budgetCarrySettings(cycle: .year).enabled)
        #expect(reopened.budgetBalance(cycle: .year, for: annual.end, calendar: f.calendar).carried == 0)

        let legacy = try JSONDecoder().decode(LedgerBudgetCarrySettings.self, from: Data(#"{"cycle":"week","enabled":true}"#.utf8))
        #expect(legacy.carriesSurplus && legacy.carriesDeficit)
    }

    @Test func periodRuleChangesPreserveStorageAnchorsAndCarryStart() throws {
        let f = try Fixture()
        defer { try? FileManager.default.removeItem(at: f.directory) }
        let store = f.store
        for cycle in [LedgerBudgetCycle.week, .month] {
            #expect(store.setBudget(amountText: "25", cycle: cycle, for: f.date, calendar: f.calendar) == nil)
            #expect(store.setBudgetCarrySettings(cycle: cycle, enabled: true, startDate: f.date, calendar: f.calendar) == nil)
        }
        let original = store.periodRules
        #expect(store.setBudgetPeriodRules(firstWeekday: 1, monthStartDay: 28) == nil)
        for cycle in [LedgerBudgetCycle.week, .month] {
            let anchor = try #require(cycle.storageAnchor(for: f.date, calendar: f.calendar, rules: original))
            let display = try #require(cycle.displayStart(forStorageAnchor: anchor, calendar: f.calendar, rules: store.periodRules))
            #expect(cycle.storageAnchor(for: display, calendar: f.calendar, rules: store.periodRules) == anchor)
            #expect(store.budgetAmount(cycle: cycle, for: display, calendar: f.calendar) == 2500)
            #expect(store.budgetCarrySettings(cycle: cycle, calendar: f.calendar).startDate == display)
        }
        #expect(store.budgetAmount(cycle: .month, for: f.date, calendar: f.calendar) == 5000)
        let reopened = try LedgerStartup.openLocalStore(at: f.directory.appendingPathComponent("ledger.json"))
        #expect(reopened.periodRules == LedgerPeriodRules(firstWeekday: 1, monthStartDay: 28))
    }

    @Test func categoryTotalsExclusionAndDefaultHistory() throws {
        let f = try Fixture()
        defer { try? FileManager.default.removeItem(at: f.directory) }
        let store = f.store
        let next = try #require(LedgerBudgetCycle.month.interval(containing: f.date, calendar: f.calendar)).end
        func amount(_ text: String, _ id: UUID? = nil) -> String? {
            store.setBudget(amountText: text, cycle: .month, for: f.date, categoryID: id, calendar: f.calendar)
        }
        func balance(_ id: UUID? = nil) -> LedgerBudgetBalance {
            store.budgetBalance(cycle: .month, for: f.date, categoryID: id, calendar: f.calendar)
        }
        #expect(amount("12", f.child.id) == nil)
        #expect(amount("20", f.parent.id) == nil)
        #expect(store.sumCategoryBudgets(cycle: .month, for: f.date, parentID: f.parent.id, calendar: f.calendar) == nil)
        #expect(balance(f.parent.id).budget == 1200)
        #expect(store.sumCategoryBudgets(cycle: .month, for: f.date, calendar: f.calendar) == nil)
        #expect(balance().remaining == 200)
        #expect(balance().usageFraction(includingCarry: true) == Decimal(1000) / Decimal(1200))
        #expect(store.useBudgetAsDefault(cycle: .month, for: f.date, calendar: f.calendar) == nil)
        #expect(store.budgetAmount(cycle: .month, for: next, calendar: f.calendar) == 1200)
        #expect(amount("4", f.child.id) == nil)
        #expect(balance(f.child.id).remaining == -600)
        #expect(balance(f.child.id).usageFraction(includingCarry: false) == Decimal(string: "2.5"))
        #expect(store.setBudgetCategoryExcluded(f.parent.id, excluded: true, cycle: .month, for: f.date, calendar: f.calendar) == nil)
        #expect(balance(f.child.id).excluded && balance().spent == 0)
        #expect(amount("99", f.child.id) != nil)
        #expect(store.sumCategoryBudgets(cycle: .month, for: f.date, parentID: f.parent.id, calendar: f.calendar) != nil)
        #expect(store.setBudgetCategoryExcluded(f.child.id, excluded: false, cycle: .month, for: f.date, calendar: f.calendar) != nil)
        #expect(store.resetBudget(cycle: .month, for: f.date, calendar: f.calendar) == nil)
        #expect(!balance(f.child.id).excluded && balance(f.child.id).budget == 1200)
        #expect(store.clearBudget(cycle: .month, for: f.date, calendar: f.calendar) == nil)
        #expect(balance().budget == 0 && balance(f.child.id).budget == nil)
        #expect(store.budgetAmount(cycle: .month, for: next, calendar: f.calendar) == 1200)
    }
}

extension Phase2ReimbursementTests {
    @Test func expenseDetailTogglePreservesPartialRefundAndRejectsStaleSettledAndOtherBookWrites() throws {
        let f = try Fixture()
        defer { try? FileManager.default.removeItem(at: f.directory) }
        let store = f.store, id = f.sources[0].id
        let pending = try #require(store.entries.first { $0.id == id })
        #expect(store.setPendingReimbursement(false, confirming: pending, expectedRemainingMinor: 800) == nil)
        let expense = try #require(store.entries.first { $0.id == id })
        #expect(expense.reimbursementStatus == .none && !expense.isReimbursable)
        #expect(store.setPendingReimbursement(true, confirming: pending, expectedRemainingMinor: 800) != nil)
        #expect(store.recordRefund(confirming: expense, amountText: "2", currencyCode: "CNY",
                                   accountID: f.account.id, date: f.date, note: "") == nil)
        let afterRefund = try #require(store.entries.first { $0.id == id })
        let refund = try #require(store.entries.first { $0.kind == .refund && $0.sourceExpenseID == id })
        #expect(store.setPendingReimbursement(true, confirming: afterRefund, expectedRemainingMinor: 800) != nil)
        store.selectBook(f.other.id)
        #expect(store.setPendingReimbursement(true, confirming: afterRefund, expectedRemainingMinor: 600) != nil)
        store.selectBook(f.book.id)
        #expect(store.setPendingReimbursement(true, confirming: afterRefund, expectedRemainingMinor: 600) == nil)
        let marked = try #require(store.entries.first { $0.id == id })
        #expect(marked.isReimbursable && marked.reimbursementStatus == .pending)
        #expect(marked.amountMinor == 800 && store.remainingReimbursementMinor(for: id) == 600)
        #expect(store.entries.first { $0.id == refund.id } == refund)
        let selected = try #require(store.captureReimbursementSelection(expenseIDs: Set(f.sources.map(\.id)), completed: false))
        let preview = try #require(store.previewReimbursementAllocations(selection: selected, amountText: "8"))
        #expect(preview.map(\.receivedMinor) == [600, 200, 0])
        #expect(store.applyReimbursement(expenseID: id, amountText: "6", date: f.date, accountID: nil,
                                         remainderPolicy: .closeRemainder, splitsPendingRemainder: true) == nil)
        let settled = try #require(store.entries.first { $0.id == id })
        #expect(!store.canTogglePendingReimbursement(for: settled))
        #expect(store.setPendingReimbursement(false, confirming: settled, expectedRemainingMinor: 0) != nil)
    }
}

extension Phase2ReimbursementTests {
    @Test func originalCurrencyRefundsDoNotLeavePhantomPendingAndArchivedBooksAreReadOnly() throws {
        let f = try Fixture()
        defer { try? FileManager.default.removeItem(at: f.directory) }
        var document = f.store.searchDocument
        var source = f.sources[0]
        source.currencyCode = "USD"
        source.originalAmountMinor = 2
        source.exchangeRate = "7.25"
        source.amountMinor = 15
        var refund = LedgerEntry(date: f.date, kind: .refund, amountMinor: 7, accountID: f.account.id,
            sourceExpenseID: source.id, category: "退款", note: "", bookID: f.book.id,
            currencyCode: "USD", exchangeRate: "7.25", originalAmountMinor: 1)
        var returned = [refund]
        refund.id = UUID()
        returned.append(refund)
        var archived = f.other
        archived.isArchived = true
        var archivedRow = f.sources[1]
        archivedRow.bookID = archived.id
        archivedRow.accountID = nil
        archivedRow.categoryID = nil
        document.books = [f.book, archived]
        document.entries = [source, archivedRow] + returned
        #expect(f.store.replaceLocalLedger(with: document) == nil)
        let row = try #require(f.store.entries.first { $0.id == source.id })
        #expect(row.reimbursementStatus == .refunded)
        #expect(f.store.remainingReimbursementMinor(for: row.id) == 0)
        #expect(LedgerReimbursementDisplayOptions.remaining(row, entries: f.store.entries) == 0)
        let rows = LedgerReimbursementDisplayOptions.managementRows(in: f.store.searchDocument, bookIDs: [f.book.id, archived.id],
            completed: false, query: "", showsHidden: true, includesArchivedBooks: true)
        #expect(rows.map(\.id) == [archivedRow.id])
        #expect(!f.store.canTogglePendingReimbursement(for: archivedRow))
        #expect(f.store.captureReimbursementSelection(expenseIDs: [archivedRow.id], completed: false) == nil)
    }

    @Test func splitPaymentReceiptAfterRefundEditsOnlySettlementAndRejectsCreditAndInvalidDates() throws {
        let f = try Fixture()
        defer { try? FileManager.default.removeItem(at: f.directory) }
        var document = f.store.searchDocument
        let cash = LedgerAccount(name: "合成钱包", openingBalanceMinor: 1_000, bookID: f.book.id)
        let credit = LedgerAccount(name: "合成信用", openingBalanceMinor: 0, bookID: f.book.id, kind: .credit)
        document.accounts += [cash, credit]
        var source = f.sources[0]
        source.accountID = f.account.id
        source.splitGroupID = UUID()
        source.splitLineIndex = 0
        var other = source
        other.id = UUID()
        other.accountID = cash.id
        other.amountMinor = 300
        other.splitLineIndex = 1
        let refund = LedgerEntry(date: f.date, kind: .refund, amountMinor: 100, accountID: cash.id, sourceExpenseID: source.id,
                                 category: source.category, note: "", bookID: f.book.id)
        document.entries = [source, other, refund]
        #expect(f.store.replaceLocalLedger(with: document) == nil)
        let pending = try #require(f.store.captureReimbursementSelection(expenseIDs: [source.id], completed: false))
        func register(_ account: UUID?, policy: ReimbursementRemainderPolicy) -> String? {
            f.store.registerReimbursement(confirming: pending, amountText: "5", accountID: account,
                                          date: f.date, note: "", remainderPolicy: policy)
        }
        #expect(register(credit.id, policy: .closeRemainder) != nil)
        #expect(register(credit.id, policy: .keepPending) != nil)
        #expect(register(cash.id, policy: .closeRemainder) == nil)
        let receipt = try #require(f.store.entries.first { $0.isReimbursementReceipt })
        let settled = try #require(f.store.captureReimbursementSelection(expenseIDs: [source.id], completed: true))
        let sourceBeforeEdit = try #require(f.store.entries.first { $0.id == source.id })
        func edit(_ account: UUID?, date: Date) -> String? {
            f.store.updateReplicaReimbursementReceipt(receiptID: receipt.id, amountText: "9", accountID: account,
                                                       date: date, note: "", expectedSelection: settled)
        }
        #expect(edit(credit.id, date: f.date) != nil)
        #expect(edit(nil, date: source.date.addingTimeInterval(-1)) != nil)
        #expect(edit(nil, date: Date.now.addingTimeInterval(60)) != nil)
        #expect(edit(f.account.id, date: f.date) == nil)
        #expect(f.store.entries.first { $0.id == source.id } == sourceBeforeEdit)
        #expect(f.store.entries.contains { $0.reimbursementAdjustmentReceiptID == receipt.id && $0.kind == .income && $0.amountMinor == 200 })
    }
}
