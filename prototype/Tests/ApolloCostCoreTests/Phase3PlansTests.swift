import ApolloCostCore
import Foundation
import Testing

@MainActor
@Suite("Phase 3A 分期与周期计划")
struct Phase3PlansTests {
    private struct Fixture {
        let book: LedgerBook
        let card: LedgerAccount
        let cash: LedgerAccount
        let bank: LedgerAccount
        let category: LedgerCategory
        let tag: LedgerTag
        let document: LedgerDocument

        init() {
            book = LedgerBook(name: "合成计划")
            var credit = LedgerAccount(name: "测试信用卡", openingBalanceMinor: 0, bookID: book.id,
                                       kind: .credit, creditLimitMinor: 100_000)
            credit.typeIdentifier = "信用卡"
            card = credit
            cash = LedgerAccount(name: "钱包", openingBalanceMinor: 10_000, bookID: book.id)
            bank = LedgerAccount(name: "银行", openingBalanceMinor: 20_000, bookID: book.id, kind: .bank)
            category = LedgerCategory(bookID: book.id, name: "合成消费", kind: .expense)
            tag = LedgerTag(bookID: book.id, name: "合成标签")
            var seed = LedgerDocument.starter()
            seed.schemaVersion = 11
            seed.books = [book]
            seed.accounts = [card, cash, bank]
            seed.categories = [category]
            seed.tags = [tag]
            document = seed
        }

        func installment(_ start: Date) -> LedgerInstallmentPlanDraft {
            LedgerInstallmentPlanDraft(bookID: book.id, name: "设备分期", creditAccountID: card.id,
                categoryID: category.id, principalMinor: 1_200, termCount: 3, interestMinor: 60,
                firstPlannedAt: start, note: "合成")
        }

        func recurring(_ start: Date) -> LedgerRecurringPlanDraft {
            LedgerRecurringPlanDraft(bookID: book.id, name: "周期消费", accountID: cash.id,
                categoryID: category.id, amountMinor: 500, startAt: start, totalOccurrences: 3,
                timeZoneIdentifier: "Asia/Shanghai")
        }
    }

    private func withLedger(_ run: (Fixture, LedgerStore, URL) throws -> Void) throws {
        let f = Fixture()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("plan-test-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("ledger.json")
        let store = try LedgerStartup.openLocalStore(at: url) { f.document }
        store.selectBook(f.book.id)
        try run(f, store, url)
    }

    private func day(_ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar.date(from: DateComponents(year: 2028, month: month, day: day, hour: hour))!
    }

    private func saved(_ error: String?, sourceLocation: SourceLocation = #_sourceLocation) throws {
        try #require(error == nil, Comment(rawValue: error ?? ""), sourceLocation: sourceLocation)
    }

    private func recurring(_ store: LedgerStore, _ id: UUID) throws -> LedgerRecurringPlan {
        try #require(store.currentRecurringPlans.first { $0.id == id })
    }

    private func verifyOwnedExpenseRejectsRefundAndReimbursement(_ source: LedgerEntry, in store: LedgerStore,
                                                                  receivingAccount: UUID, url: URL) throws {
        let persisted = try Data(contentsOf: url)
        try #require(source.isReimbursable && source.reimbursementStatus == .pending)
        #expect(!store.canRecordRefund(for: source))
        #expect(store.recordRefund(confirming: source, amountText: "1", currencyCode: "CNY",
                                   accountID: receivingAccount, date: source.date, note: "") != nil)
        #expect(store.applyReimbursement(expenseID: source.id, amountText: "1", date: source.date,
                                         accountID: receivingAccount, remainderPolicy: .keepPending) != nil)
        #expect(try Data(contentsOf: url) == persisted)
        #expect(store.entries.first { $0.id == source.id } == source)
    }

    @Test func threeEditTracksRejectStalePlansAndPreserveUnrelatedFields() throws {
        try withLedger { f, s, url in
            let now = day(1, 1, 12)
            var coreDraft = f.installment(now)
            try saved(s.createInstallmentPlan(coreDraft, now: now))
            let original = try #require(s.currentInstallmentPlans.first)
            coreDraft.name = "更新后的合同"
            coreDraft.principalMinor = 1_500
            try saved(s.replaceUnpostedInstallmentPlan(expectedPlan: original, expectedBookID: f.book.id,
                                                       draft: coreDraft, now: now))
            let revised = try #require(s.currentInstallmentPlans.first)
            #expect(revised.name == "更新后的合同" && revised.principalMinor == 1_500)
            #expect(revised.terms.map(\.id) == original.terms.map(\.id))
            let metadata = LedgerInstallmentPlanMetadataDraft(isReimbursable: false, excludeFromIncomeExpense: false,
                                                              excludeFromBudget: false, tagIDs: [], note: "复核")
            let bytes = try Data(contentsOf: url)
            #expect(s.replaceUnpostedInstallmentPlan(expectedPlan: original, expectedBookID: f.book.id,
                                                     draft: coreDraft, now: now) != nil)
            #expect(s.updateUnpostedInstallmentMetadata(expectedPlan: original, expectedBookID: f.book.id,
                                                        metadata: metadata, now: now) != nil)
            #expect(s.updateUnpostedInstallmentSettings(planID: original.id, roundingMode: "floor-2dp-remainder-last",
                interestBookingMode: "period", interestCreditOccupancyMode: "period", expectedPlan: original) != nil)
            #expect(try Data(contentsOf: url) == bytes)
            try saved(s.updateUnpostedInstallmentMetadata(expectedPlan: revised, expectedBookID: f.book.id,
                                                           metadata: metadata, now: now))
            let annotated = try #require(s.currentInstallmentPlans.first)
            #expect(annotated.note == "复核" && annotated.terms == revised.terms)
            try saved(s.updateUnpostedInstallmentSettings(planID: annotated.id, roundingMode: "floor-2dp-remainder-last",
                interestBookingMode: "period", interestCreditOccupancyMode: "period", expectedPlan: annotated))
            let reopened = try LedgerStartup.openLocalStore(at: url)
            let configured = try #require(reopened.currentInstallmentPlans.first)
            #expect(configured.roundingMode == "floor-2dp-remainder-last" && configured.note == "复核")
            #expect(configured.name == revised.name && configured.principalMinor == 1_500)
        }
    }
}

extension Phase3PlansTests {
    @Test func precisionAndMillesSurvivePostingAndReopen() throws {
        try withLedger { f, s, url in
            let start = day(1, 15, 12)
            let cases: [(Int, [Int64], [Int64])] = [
                (0, [437, 300, 300], [100, 0, 0]),
                (1, [337, 350, 350], [40, 30, 30]),
                (2, [345, 346, 346], [34, 33, 33]),
                (3, [345, 345, 345], [33, 33, 33])
            ]
            for (digits, principal, interest) in cases {
                var draft = f.installment(start)
                draft.principalMinor = digits == 3 ? 1_036 : 1_037
                draft.interestMinor = 100
                draft.precisionDigits = digits
                try saved(s.createInstallmentPlan(draft, now: start))
                let plan = try #require(s.currentInstallmentPlans.first { $0.id == draft.id })
                #expect(plan.terms.map(\.principalMinor) == principal)
                #expect(plan.terms.map(\.interestMinor) == interest)
                if digits == 3 {
                    #expect(plan.terms.compactMap(\.principalMilles) == [3_454, 3_453, 3_453])
                    #expect(plan.terms.compactMap(\.interestMilles) == [334, 333, 333])
                    let preview = try LedgerInstallmentDomain.previewAmounts(from: draft)
                    #expect(preview.first?.combinedMinor == 379)
                    let first = [plan.terms[0]]
                    #expect(try LedgerInstallmentDomain.exactContractTotalMilles(for: first) == 3_788)
                    #expect(try LedgerInstallmentDomain.postingAmountMinor(for: first) == 378)
                    try saved(s.postInstallmentTerms(planID: plan.id, capturedTermIDs: [plan.terms[0].id], now: start))
                    let reopened = try LedgerStartup.openLocalStore(at: url)
                    let restored = try #require(reopened.currentInstallmentPlans.first { $0.id == draft.id })
                    let exact = try LedgerInstallmentDomain.exactSummary(for: restored)
                    #expect(exact.totalPrincipalMilles == 10_360 && exact.totalInterestMilles == 1_000)
                    #expect(exact.postedPrincipalMilles == 3_454 && exact.pendingPrincipalMilles == 6_906)
                    #expect(exact.postedInterestMilles == 334 && exact.pendingInterestMilles == 666)
                    #expect(reopened.entries.map(\.amountMinor).sorted() == [33, 345])
                }
            }
        }
    }

    @Test func roundingPoliciesIndependentlyPlacePrincipalAndInterestRemainders() throws {
        // 1201/3 rounds down with half-up, while 5/3 rounds up. Together they distinguish all six policies.
        let cases: [(LedgerInstallmentRoundingPolicy, [Int64], [Int64])] = [
            (.halfUpRemainderFirst, [401, 400, 400], [1, 2, 2]),
            (.halfUpRemainderLast, [400, 400, 401], [2, 2, 1]),
            (.ceilRemainderFirst, [399, 401, 401], [1, 2, 2]),
            (.ceilRemainderLast, [401, 401, 399], [2, 2, 1]),
            (.floorRemainderFirst, [401, 400, 400], [3, 1, 1]),
            (.floorRemainderLast, [400, 400, 401], [1, 1, 3])
        ]
        for (policy, principal, interest) in cases {
            var draft = Fixture().installment(day(1, 1, 12))
            draft.principalMinor = 1_201
            draft.interestMinor = 5
            draft.roundingMode = policy.rawValue
            let preview = try LedgerInstallmentDomain.previewAllocations(from: draft)
            #expect(preview.map(\.principalMinor) == principal)
            #expect(preview.map(\.interestMinor) == interest)
        }
    }

    @Test func historicalStartSkipsChargesAndCreditReservation() throws {
        try withLedger { f, s, _ in
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = Calendar.current.timeZone
            let anchor = try #require(calendar.date(from: DateComponents(year: 2028, month: 1, day: 31, hour: 12)))
            var draft = f.installment(anchor)
            draft.startTerm = 2
            try saved(s.createInstallmentPlan(draft, now: day(1, 1)))
            let plan = try #require(s.currentInstallmentPlans.first)
            #expect(plan.terms.map { calendar.component(.day, from: $0.plannedAt) } == [31, 29, 31])
            #expect(plan.terms.map { $0.isHistoricalBeforeStart == true } == [true, false, false])
            let dueDay = calendar.startOfDay(for: plan.terms[1].plannedAt)
            var travelCalendar = calendar
            travelCalendar.timeZone = TimeZone(secondsFromGMT: calendar.timeZone.secondsFromGMT(for: dueDay) > 0
                                                ? -12 * 3_600 : 14 * 3_600)!
            #expect(!plan.hasDueTerm(at: dueDay.addingTimeInterval(-1), calendar: travelCalendar))
            #expect(plan.hasDueTerm(at: dueDay, calendar: travelCalendar))
            #expect(s.entries.isEmpty && s.estimatedCreditAvailableMinor(for: f.card.id) == 99_200)
            #expect(s.postInstallmentTerms(planID: plan.id, capturedTermIDs: [plan.terms[0].id], now: anchor) != nil)
            #expect(s.postInstallmentTerms(planID: plan.id, capturedTermIDs: [plan.terms[2].id], now: anchor) != nil)
            #expect(s.entries.isEmpty)
            try saved(s.postInstallmentTerms(planID: plan.id, capturedTermIDs: [plan.terms[1].id], now: anchor))
            #expect(s.balanceMinor(for: f.card.id) == -420 && s.entries.count == 2)
            #expect(s.estimatedCreditAvailableMinor(for: f.card.id) == 99_180)
        }
    }

    @Test func upfrontDebtIsReplacedByActualChargesWithoutOccupyingCreditTwice() throws {
        try withLedger { f, s, _ in
            let now = day(1, 2, 12)
            var draft = f.installment(now)
            draft.principalDebtMode = .upfront
            draft.interestDebtMode = .upfront
            draft.interestCreditOccupancyMode = "upfront"
            try saved(s.createInstallmentPlan(draft, now: now))
            let plan = try #require(s.currentInstallmentPlans.first)
            #expect(s.balanceMinor(for: f.card.id) == 0 && s.displayBalanceMinor(for: f.card.id) == -1_260)
            #expect(s.estimatedCreditAvailableMinor(for: f.card.id) == 98_740)
            let initial = try #require(s.installmentDebtProjection(for: f.card.id))
            #expect(initial.virtualDebtMinor == 1_260 && initial.reservedPrincipalMinor == 1_200)
            #expect(initial.reservedInterestMinor == 60 && initial.remainingRestorationMinor == 0)
            try saved(s.postInstallmentTerms(planID: plan.id, capturedTermIDs: [plan.terms[0].id], now: day(1, 3)))
            let afterPosting = try #require(s.installmentDebtProjection(for: f.card.id))
            #expect(afterPosting.virtualDebtMinor == 840 && afterPosting.reservedPrincipalMinor == 800)
            #expect(afterPosting.reservedInterestMinor == 40)
            #expect(s.balanceMinor(for: f.card.id) == -420 && s.displayBalanceMinor(for: f.card.id) == -1_260)
            #expect(s.estimatedCreditAvailableMinor(for: f.card.id) == 98_740)
            #expect(s.displayBalanceMinor(for: f.card.id, asOf: now) == 0)
        }
    }

    @Test func restorationShrinksOnlyWithPostedPrincipal() throws {
        try withLedger { f, s, _ in
            let now = day(1, 2, 12)
            var draft = f.installment(now)
            draft.creditRestorationMinor = 600
            try saved(s.createInstallmentPlan(draft, now: now))
            let plan = try #require(s.currentInstallmentPlans.first)
            #expect(s.displayBalanceMinor(for: f.card.id) == 0)
            #expect(s.estimatedCreditAvailableMinor(for: f.card.id) == 99_400)
            let created = try #require(s.installmentDebtProjection(for: f.card.id))
            #expect(created.reservedPrincipalMinor == 600 && created.remainingRestorationMinor == 600)
            #expect(created.virtualDebtMinor == 0 && created.reservedInterestMinor == 0)
            try saved(s.postInstallmentTerms(planID: plan.id, capturedTermIDs: [plan.terms[0].id], now: now))
            // 800 pending principal less 200 remaining restoration, plus 420 real charges.
            #expect(s.estimatedCreditAvailableMinor(for: f.card.id) == 98_980)
            let partial = try #require(s.installmentDebtProjection(for: f.card.id))
            #expect(partial.reservedPrincipalMinor == 600 && partial.remainingRestorationMinor == 200)
            try saved(s.postInstallmentTerms(planID: plan.id, capturedTermIDs: [plan.terms[1].id], now: now))
            #expect(s.estimatedCreditAvailableMinor(for: f.card.id) == 98_760)
            let exhausted = try #require(s.installmentDebtProjection(for: f.card.id))
            #expect(exhausted.reservedPrincipalMinor == 400 && exhausted.remainingRestorationMinor == 0)
        }
    }

    @Test func principalAndInterestHaveDistinctMetadataAndPostOnce() throws {
        try withLedger { f, s, url in
            let now = Date(timeIntervalSince1970: 1_704_067_200)
            var draft = f.installment(now)
            draft.isReimbursable = true
            draft.excludeFromBudget = true
            draft.excludeFromIncomeExpense = true
            draft.note = ""
            draft.noteIsExplicitlyEmpty = true
            draft.tagIDs = [f.tag.id]
            try saved(s.createInstallmentPlan(draft, now: now))
            let plan = try #require(s.currentInstallmentPlans.first)
            let firstID = plan.terms[0].id
            try saved(s.postInstallmentTerms(planID: plan.id, capturedTermIDs: [firstID], now: now))
            let bytes = try Data(contentsOf: url)
            #expect(s.postInstallmentTerms(planID: plan.id, capturedTermIDs: [firstID], now: now) != nil)
            #expect(try Data(contentsOf: url) == bytes)
            let reopened = try LedgerStartup.openLocalStore(at: url)
            let first = try #require(reopened.currentInstallmentPlans.first?.terms.first)
            let principal = try #require(reopened.entries.first { $0.id == first.postedPrincipalEntryID })
            let interest = try #require(reopened.entries.first { $0.id == first.postedInterestEntryID })
            #expect(reopened.entries.count == 2 && principal.amountMinor == 400 && interest.amountMinor == 20)
            #expect(principal.categoryID == f.category.id && principal.tagIDs == [f.tag.id])
            #expect(principal.isReimbursable && principal.reimbursementStatus == .pending)
            try verifyOwnedExpenseRejectsRefundAndReimbursement(principal, in: reopened, receivingAccount: f.cash.id, url: url)
            #expect(interest.categoryID == nil && interest.tagIDs.isEmpty && !interest.isReimbursable)
            for entry in [principal, interest] {
                #expect(entry.kind == .expense && entry.accountID == f.card.id && entry.note.isEmpty)
                #expect(entry.excludeFromBudget && entry.excludeFromIncomeExpense)
                #expect(entry.installmentPlanID == plan.id && entry.installmentTermID == firstID)
            }
        }
    }

    @Test func postedInstallmentMetadataEditsProtectAmountsOwnershipAndStaleForms() throws {
        try withLedger { f, s, url in
            let now = Date(timeIntervalSince1970: 1_704_067_200)
            try saved(s.createInstallmentPlan(f.installment(now), now: now))
            let plan = try #require(s.currentInstallmentPlans.first)
            try saved(s.postInstallmentTerms(planID: plan.id, capturedTermIDs: [plan.terms[0].id], now: now))
            let principal = try #require(s.entries.first { $0.installmentComponent == .principal })
            let interest = try #require(s.entries.first { $0.installmentComponent == .interest })
            try saved(s.updateInstallmentEntryMetadata(confirming: principal, reimbursable: true,
                excludeFromIncomeExpense: true, excludeFromBudget: false, tagIDs: [f.tag.id]))
            let snapshot = try Data(contentsOf: url)
            #expect(s.updateInstallmentEntryMetadata(confirming: principal, reimbursable: false,
                excludeFromIncomeExpense: false, excludeFromBudget: true, tagIDs: []) != nil)
            #expect(s.updateInstallmentEntryMetadata(confirming: interest, reimbursable: true,
                excludeFromIncomeExpense: false, excludeFromBudget: false, tagIDs: []) != nil)
            #expect(s.updateInstallmentEntryMetadata(confirming: interest, reimbursable: false,
                excludeFromIncomeExpense: false, excludeFromBudget: false, tagIDs: [f.tag.id]) != nil)
            #expect(try Data(contentsOf: url) == snapshot)
            try saved(s.updateInstallmentEntryMetadata(confirming: interest, reimbursable: false,
                excludeFromIncomeExpense: false, excludeFromBudget: true, tagIDs: []))
            let reopened = try LedgerStartup.openLocalStore(at: url)
            let p = try #require(reopened.entries.first { $0.id == principal.id })
            let i = try #require(reopened.entries.first { $0.id == interest.id })
            #expect(p.amountMinor == 400 && p.tagIDs == [f.tag.id] && p.reimbursementStatus == .pending)
            #expect(p.excludeFromIncomeExpense && !p.excludeFromBudget && p.categoryID == f.category.id)
            #expect(i.amountMinor == 20 && i.tagIDs.isEmpty && i.reimbursementStatus == .none && i.categoryID == nil)
            #expect(!i.excludeFromIncomeExpense && i.excludeFromBudget)
            #expect(p.installmentTermID == plan.terms[0].id && i.installmentTermID == plan.terms[0].id)
            #expect(reopened.balanceMinor(for: f.card.id) == -420)
        }
    }

    @Test(arguments: [false, true])
    func completeThenArchiveAndDelete(keepBills: Bool) throws {
        try withLedger { f, s, url in
            let now = day(1, 2, 12)
            let draft = f.installment(now)
            try saved(s.createInstallmentPlan(draft, now: now))
            let plan = try #require(s.currentInstallmentPlans.first)
            let ids = plan.terms.map(\.id)
            #expect(s.setInstallmentPlanArchived(planID: plan.id, bookID: f.book.id, archived: true, now: now) != nil)
            try saved(s.postInstallmentTerms(planID: plan.id, capturedTermIDs: [ids[0]], now: now))
            if keepBills {
                #expect(s.closePendingInstallmentTerms(planID: plan.id, bookID: f.book.id, capturedTermIDs: ids, now: now) != nil)
                try saved(s.closePendingInstallmentTerms(planID: plan.id, bookID: f.book.id,
                    capturedTermIDs: Array(ids.dropFirst()), now: now))
                let closed = try #require(s.currentInstallmentPlans.first)
                #expect(closed.terms.dropFirst().allSatisfy { $0.closedWithoutPostingAt == now && !$0.hasActualOwnerEntries })
                #expect(s.balanceMinor(for: f.card.id) == -420 && s.entries.count == 2)
            } else {
                try saved(s.postInstallmentTerms(planID: plan.id, capturedTermIDs: Array(ids.dropFirst()), now: now))
                #expect(s.balanceMinor(for: f.card.id) == -1_260 && s.entries.count == 6)
            }
            try saved(s.setInstallmentPlanArchived(planID: plan.id, bookID: f.book.id, archived: true, now: now))
            let archived = try #require(s.archivedInstallmentPlans.first)
            #expect(s.currentInstallmentPlans.isEmpty && archived.terms.allSatisfy(\.isPosted))
            let entryIDs = Set(s.entries.map(\.id))
            if keepBills {
                try saved(s.deleteArchivedInstallmentPlanKeepingBills(planID: plan.id, bookID: f.book.id))
            } else {
                try saved(s.deleteInstallmentPlan(plan.id))
            }
            let reopened = try LedgerStartup.openLocalStore(at: url)
            #expect(reopened.currentInstallmentPlans.isEmpty && reopened.archivedInstallmentPlans.isEmpty)
            if keepBills {
                #expect(Set(reopened.entries.map(\.id)) == entryIDs && reopened.balanceMinor(for: f.card.id) == -420)
                for entry in reopened.entries {
                    let context = try #require(reopened.installmentDisplayContext(for: entry))
                    #expect(context.sequence == 1 && context.termCount == 3 && context.planName == draft.name)
                    #expect(entry.installmentPlanID == nil && entry.installmentTermID == nil)
                    #expect(context.component == (entry.amountMinor == 400 ? .principal : .interest))
                }
            } else {
                #expect(reopened.entries.isEmpty && reopened.balanceMinor(for: f.card.id) == 0)
            }
        }
    }
}

extension Phase3PlansTests {
    @Test(arguments: [false, true])
    func externalTransferPostsEachLocalAccountExactlyOnce(outgoing: Bool) throws {
        try withLedger { f, s, url in
            let due = day(1, 2)
            let now = day(1, 2, 12)
            var draft = f.recurring(due)
            draft.kind = .transfer
            draft.categoryID = nil
            draft.accountID = nil
            draft.transfer = LedgerRecurringTransfer(fromAccountID: outgoing ? f.cash.id : nil,
                toAccountID: outgoing ? nil : f.cash.id, feeMinor: 50, feeAccountID: f.bank.id,
                discountMinor: 20, discountAccountID: f.cash.id)
            var invalid = draft
            invalid.transfer?.fromAccountID = nil
            invalid.transfer?.toAccountID = nil
            #expect(s.createRecurringPlan(invalid, now: now) != nil)
            invalid = draft
            invalid.transfer?.discountMinor = 501
            #expect(s.createRecurringPlan(invalid, now: now) != nil)
            #expect(s.entries.isEmpty && s.currentRecurringPlans.isEmpty)
            try saved(s.createRecurringPlan(draft, now: now))
            let token = try #require(try recurring(s, draft.id).pendingOccurrenceID)
            try saved(s.postRecurringOccurrence(planID: draft.id, capturedOccurrenceID: token, now: now))
            let reopened = try LedgerStartup.openLocalStore(at: url)
            let entry = try #require(reopened.entries.first)
            #expect(entry.kind == .transfer && entry.amountMinor == 500 && reopened.entries.count == 1)
            #expect(entry.fromAccountID == draft.transfer?.fromAccountID && entry.toAccountID == draft.transfer?.toAccountID)
            #expect(entry.feeMinor == 50 && entry.feeAccountID == f.bank.id)
            #expect(entry.discountMinor == 20 && entry.discountAccountID == f.cash.id)
            #expect(reopened.balanceMinor(for: f.cash.id) == (outgoing ? 9_520 : 10_520))
            #expect(reopened.balanceMinor(for: f.bank.id) == 19_950)
        }
    }

    @Test func calendarRulesRespectShortMonthsAndAnchoredWeeks() throws {
        try withLedger { f, s, _ in
            let created = day(1, 1)
            let schedules: [(LedgerRecurringRule, Date, [Date])] = [
                (.monthly(everyMonths: 1, monthDays: [31], includesLastDay: false),
                 day(1, 30), [day(1, 31), day(3, 31), day(5, 31)]),
                (.monthly(everyMonths: 1, monthDays: [31], includesLastDay: true),
                 day(1, 30), [day(1, 31), day(2, 29), day(3, 31)]),
                (.weekly(everyWeeks: 2, isoWeekdays: [1, 5]),
                 day(1, 4), [day(1, 7), day(1, 17), day(1, 21)])
            ]
            for (rule, start, dueDates) in schedules {
                var draft = f.recurring(start)
                draft.rule = rule
                try saved(s.createRecurringPlan(draft, now: created))
                for due in dueDates {
                    let plan = try recurring(s, draft.id)
                    #expect(plan.nextDueAt == due)
                    let token = try #require(plan.pendingOccurrenceID)
                    try saved(s.postRecurringOccurrence(planID: plan.id, capturedOccurrenceID: token, now: due))
                }
                let completed = try recurring(s, draft.id)
                #expect(completed.occurrences.map(\.scheduledAt) == dueDates && completed.isFinished)
                #expect(completed.nextDueAt == nil && completed.pendingOccurrenceID == nil)
            }
        }
    }

    @Test func executionUsesConfirmedRateAndLocksEachOccurrenceAcrossRestart() throws {
        try withLedger { f, s, url in
            var draft = f.recurring(day(1, 2))
            draft.amountMinor = 1_400
            draft.foreignAmount = LedgerRecurringForeignAmount(currencyCode: "USD", originalMinor: 200,
                                                              exchangeRate: "7.00000000")
            try saved(s.setCustomRate("7.00000000", for: "USD"))
            try saved(s.createRecurringPlan(draft, now: day(1, 1)))
            let plan = try recurring(s, draft.id)
            let foreign = try #require(plan.foreignAmount)
            let firstToken = try #require(plan.pendingOccurrenceID)
            let oldQuote = s.recurringExecutionRate(foreign, bookID: f.book.id)
            try saved(s.setCustomRate("7.25000000", for: "USD"))
            #expect(s.postRecurringOccurrence(planID: plan.id, capturedOccurrenceID: firstToken,
                now: day(1, 2), confirmedRate: oldQuote) != nil)
            let unposted = try recurring(s, plan.id)
            #expect(s.entries.isEmpty && unposted.pendingOccurrenceID == firstToken)
            let freshQuote = s.recurringExecutionRate(foreign, bookID: f.book.id)
            #expect(freshQuote == "7.25000000")
            try saved(s.postRecurringOccurrence(planID: plan.id, capturedOccurrenceID: firstToken,
                now: day(1, 2), confirmedRate: freshQuote))
            try saved(s.setCustomRate("7.50000000", for: "USD"))
            let next = try #require(try recurring(s, plan.id).pendingOccurrenceID)
            try saved(s.postRecurringOccurrence(planID: plan.id, capturedOccurrenceID: next,
                now: day(1, 3), confirmedRate: "7.50000000"))
            let reopened = try LedgerStartup.openLocalStore(at: url)
            let history = try recurring(reopened, plan.id).occurrences
            #expect(history.map(\.executionExchangeRate) == ["7.25000000", "7.50000000"])
            let entries = try history.map { occurrence in try #require(reopened.entries.first { $0.id == occurrence.entryID }) }
            #expect(entries.map(\.amountMinor) == [1_450, 1_500])
            #expect(entries.map(\.exchangeRate) == ["7.25000000", "7.50000000"])
            #expect(entries.allSatisfy { $0.currencyCode == "USD" && $0.originalAmountMinor == 200 })
            #expect(reopened.balanceMinor(for: f.cash.id) == 7_050)
        }
    }

    @Test func automaticScanPostsOverdueAndTodayWithoutSuccessNotice() throws {
        try withLedger { f, s, url in
            let now = day(2, 1, 1) // 1 February in the plan's time zone, still 31 January in UTC.
            let missed = f.recurring(day(1, 31))
            let today = f.recurring(day(2, 1))
            let tomorrow = f.recurring(day(2, 2))
            for draft in [missed, today, tomorrow] { try saved(s.createRecurringPlan(draft, now: day(1, 30))) }
            #expect(s.runDueRecurringPlans(now: now) == 0 && s.entries.isEmpty)
            try saved(s.setAutomaticRecurringExecution(true, bookID: f.book.id))
            let reopened = try LedgerStartup.openLocalStore(at: url)
            let before = try recurring(reopened, missed.id)
            #expect(LedgerRecurringDomain.isOverdueForManualExecution(before, now: now))
            #expect(!LedgerRecurringDomain.isDueForAutomaticExecution(before, now: now))
            #expect(reopened.runDueRecurringPlans(now: now) == 3)
            #expect(reopened.runDueRecurringPlans(now: now) == 0)
            #expect(reopened.recurringExecutionMessage == nil)
            #expect(try recurring(reopened, today.id).completedCount == 1)
            #expect(try recurring(reopened, missed.id).completedCount == 2)
            #expect(try recurring(reopened, tomorrow.id).completedCount == 0)
            let caughtUp = try recurring(reopened, missed.id)
            #expect(caughtUp.occurrences.first?.scheduledAt == day(1, 31) && caughtUp.occurrences.first?.postedAt == now)
        }
    }

    @Test func zeroExecutionEditIncrementsRevisionAndPostingLocksFinancialFields() throws {
        try withLedger { f, s, url in
            let now = Date(timeIntervalSince1970: 1_704_067_200)
            var draft = f.recurring(now)
            draft.isReimbursable = true
            try saved(s.createRecurringPlan(draft, now: now))
            let original = try recurring(s, draft.id)
            let oldToken = try #require(original.pendingOccurrenceID)
            draft.name = "变更金额"
            draft.amountMinor = 800
            try saved(s.updateRecurringPlan(draft, now: now))
            let edited = try recurring(s, draft.id)
            let token = try #require(edited.pendingOccurrenceID)
            #expect(token == oldToken && edited.semanticRevision == original.semanticRevision + 1 && edited.amountMinor == 800)
            #expect(s.postRecurringOccurrence(planID: draft.id, capturedOccurrenceID: oldToken, now: now) != nil)
            try saved(s.setRecurringPlanPaused(draft.id, paused: true, now: now))
            #expect(s.postRecurringOccurrence(planID: draft.id, capturedOccurrenceID: token, capturedRevision: edited.semanticRevision, now: now) != nil)
            try saved(s.setRecurringPlanPaused(draft.id, paused: false, now: now))
            #expect(s.entries.isEmpty)
            try saved(s.postRecurringOccurrence(planID: draft.id, capturedOccurrenceID: token, capturedRevision: edited.semanticRevision, now: now))
            let snapshot = try Data(contentsOf: url)
            #expect(s.postRecurringOccurrence(planID: draft.id, capturedOccurrenceID: token, capturedRevision: edited.semanticRevision, now: now) != nil)
            draft.amountMinor = 900
            #expect(s.updateRecurringPlan(draft, now: now) != nil)
            #expect(try Data(contentsOf: url) == snapshot)
            let reopened = try LedgerStartup.openLocalStore(at: url)
            let final = try recurring(reopened, draft.id)
            #expect(final.completedCount == 1 && final.occurrences.first?.id == token)
            #expect(final.pendingOccurrenceID != nil && final.pendingOccurrenceID != token)
            #expect(reopened.entries.count == 1 && reopened.entries.first?.amountMinor == 800)
            let owned = try #require(reopened.entries.first)
            try verifyOwnedExpenseRejectsRefundAndReimbursement(owned, in: reopened, receivingAccount: f.cash.id, url: url)
            try saved(reopened.deleteRecurringPlan(final.id))
            #expect(reopened.currentRecurringPlans.isEmpty && reopened.entries.map(\.id) == final.occurrences.map(\.entryID))
        }
    }
}
