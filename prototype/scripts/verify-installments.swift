import Foundation

@main
struct VerifyInstallments {
    static var assertionCount = 0
    static let bookID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    static let otherBookID = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
    static let accountID = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!
    static let categoryID = UUID(uuidString: "00000000-0000-0000-0000-000000000004")!
    static let now = utcDate(2026, 11, 16, 8, 0)
    static let firstDate = utcDate(2026, 12, 15, 22, 13)

    static var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(secondsFromGMT: 0)!
        return value
    }

    static func main() throws {
        try testCreateAndPostKnownSample()
        try testFTRoundingInterestAndMonthEnd()
        try testCapturedRangeAndStaleSelection()
        try testDeleteCascadeAndReferenceRejection()
        try testInvalidDrafts()
        try testGraphValidation()
        try testOverflow()
        print("PASS: \(assertionCount) assertions across 7 installment domain groups")
    }

    static func testCreateAndPostKnownSample() throws {
        let account = accountSnapshot()
        let category = categorySnapshot()
        let draft = makeDraft()
        let plan = try LedgerInstallmentDomain.makePlan(
            from: draft, activeBookID: bookID, bookIDs: [bookID],
            accounts: [account], categories: [category], existingPlans: [], entries: [],
            now: now, calendar: calendar
        )
        check(plan.principalMinor == 1_200, "plan principal")
        check(plan.terms.count == 3, "term count")
        check(plan.interestMinor == 0, "total plan interest")
        check(plan.terms.map(\.principalMinor) == [400, 400, 400], "equal exact term principal")
        check(plan.terms.allSatisfy { $0.interestMinor == 0 && $0.postedPrincipalEntryID == nil && $0.postedInterestEntryID == nil }, "initial terms are unposted and zero interest")
        check(plan.terms.map(\.plannedAt) == [
            firstDate,
            calendar.date(byAdding: .month, value: 1, to: firstDate)!,
            calendar.date(byAdding: .month, value: 2, to: firstDate)!
        ], "monthly planned dates retain time")
        let pendingOnCreate = try LedgerInstallmentDomain.pendingPrincipalMinor(for: accountID, in: [plan])
        let availableOnCreate = try LedgerInstallmentDomain.availableCreditMinor(for: account, plans: [plan])
        check(pendingOnCreate == 1_200, "reserved amount")
        check(availableOnCreate == 8_800, "sample create available credit 100-12=88")
        var changedSystemCalendar = Calendar(identifier: .gregorian)
        changedSystemCalendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        try LedgerInstallmentDomain.validateGraph(plans: [plan], entries: [], bookIDs: [bookID],
            accounts: [account], categories: [category], calendar: changedSystemCalendar)
        check(plan.timeZoneIdentifier == calendar.timeZone.identifier, "plan retains creation timezone for stable validation")

        let postAt = utcDate(2026, 11, 16, 9, 30)
        let posted = try LedgerInstallmentDomain.postTerms(
            planID: plan.id, capturedTermIDs: [plan.terms[0].id], plans: [plan], entries: [],
            bookIDs: [bookID], accounts: [account], categories: [category], now: postAt, calendar: calendar
        )
        check(posted.newEntries.count == 1, "zero-interest term posts only its principal entry")
        let bill = posted.newEntries[0]
        check(bill.kind == .expense && bill.amountMinor == 400 && bill.currencyCode == "CNY", "posted bill is ordinary CNY expense")
        check(bill.accountID == accountID && bill.categoryID == categoryID && bill.note == draft.note, "posted bill references plan snapshot")
        check(bill.installmentPlanID == plan.id && bill.installmentTermID == plan.terms[0].id, "posted entry carries reverse plan/term identity")
        check(bill.date == postAt, "entry date is manual posting time")
        check(posted.plans[0].terms[0].plannedAt == firstDate, "early post preserves original planned date")
        check(posted.plans[0].terms[0].postedPrincipalEntryID == bill.id, "term owns its principal entry")
        check(!posted.newEntries.contains(where: \.isInstallmentInterest), "zero-interest terms do not create a zero-value interest row")
        let pendingAfterPost = try LedgerInstallmentDomain.pendingPrincipalMinor(for: accountID, in: posted.plans)
        let postedDebt = fictionalCreditBalance(posted.entries)
        check(postedDebt == -400, "posted ordinary expense creates credit-card debt of 4")
        let afterPostingAccount = accountSnapshot(balance: postedDebt)
        let availableAfterPost = try LedgerInstallmentDomain.availableCreditMinor(for: afterPostingAccount, plans: posted.plans)
        check(pendingAfterPost == 800, "pending amount after first post")
        check(availableAfterPost == 8_800,
              "sample post debt4 plus reserve8 keeps available88")

        let retried = try LedgerInstallmentDomain.postTerms(
            planID: plan.id, capturedTermIDs: [plan.terms[0].id], plans: posted.plans, entries: posted.entries,
            bookIDs: [bookID], accounts: [afterPostingAccount], categories: [category], now: utcDate(2026, 11, 16, 9, 31), calendar: calendar
        )
        check(retried.wasIdempotentNoOp && retried.newEntries.isEmpty, "retry of the same captured term is idempotent")
        check(retried.entries == posted.entries && retried.plans == posted.plans, "idempotent retry changes no candidate state")
        print("PASS: sample create, reservation, early post, retained planned date, idempotent retry")
    }

    static func testFTRoundingInterestAndMonthEnd() throws {
        let account = accountSnapshot()
        let category = categorySnapshot()
        let anchor = utcDate(2027, 1, 31, 23, 4)
        let draft = makeDraft(principal: 1_201, terms: 3, interest: 4, firstDate: anchor)
        let plan = try LedgerInstallmentDomain.makePlan(
            from: draft, activeBookID: bookID, bookIDs: [bookID], accounts: [account], categories: [category],
            existingPlans: [], entries: [], now: now, calendar: calendar
        )
        check(plan.principalMinor == 1_201 && plan.interestMinor == 4, "plan stores principal and interest totals")
        check(plan.roundingMode == LedgerInstallmentDomain.supportedRoundingMode
              && plan.interestBookingMode == "period" && plan.interestCreditOccupancyMode == "period",
              "plan persists the source-confirmed default modes")
        check(plan.terms.map(\.principalMinor) == [401, 400, 400], "principal half-up average and first-term remainder")
        check(plan.terms.map(\.interestMinor) == [2, 1, 1], "interest independently half-up rounded with first-term remainder")
        check(plan.terms.map(\.plannedAt) == [
            utcDate(2027, 1, 31, 23, 4), utcDate(2027, 2, 28, 23, 4), utcDate(2027, 3, 31, 23, 4)
        ], "Jan31 anchor clamps February then returns to March31")
        let pendingPrincipal = try LedgerInstallmentDomain.pendingPrincipalMinor(for: accountID, in: [plan])
        let pendingInterest = try LedgerInstallmentDomain.pendingInterestMinor(for: accountID, in: [plan])
        let pendingTotal = try LedgerInstallmentDomain.pendingTotalMinor(for: accountID, in: [plan])
        let availableOnCreate = try LedgerInstallmentDomain.availableCreditMinor(for: account, plans: [plan])
        check(pendingPrincipal == 1_201 && pendingInterest == 4 && pendingTotal == 1_205, "pending totals separate principal and interest")
        check(availableOnCreate == 8_799, "only pending principal reserves credit upfront")

        let posted = try LedgerInstallmentDomain.postTerms(
            planID: plan.id, capturedTermIDs: [plan.terms[0].id], plans: [plan], entries: [],
            bookIDs: [bookID], accounts: [account], categories: [category], now: now, calendar: calendar
        )
        check(posted.newEntries.count == 2, "interest term posts principal and separate interest rows")
        let principalRow = posted.newEntries.first { $0.installmentComponent == .principal }
        let interestRow = posted.newEntries.first { $0.installmentComponent == .interest }
        check(principalRow?.kind == .expense && principalRow?.amountMinor == 401 && principalRow?.categoryID == categoryID,
              "principal is ordinary categorized expense")
        check(interestRow?.kind == .expense && interestRow?.isInstallmentInterest == true
              && interestRow?.amountMinor == 2 && interestRow?.categoryID == nil,
              "interest remains an expense for accounting with special type and no ordinary category")
        check(interestRow?.installmentDisplayTitle == "分期利息", "special interest row exposes source display title")
        check(interestRow?.installmentPlanID == plan.id && interestRow?.installmentTermID == plan.terms[0].id,
              "interest row carries the matching plan/term link")
        check(principalRow?.date == now && interestRow?.date == now,
              "both generated rows use the captured posting time")
        check(posted.plans[0].terms[0].postedPrincipalEntryID == principalRow?.id
              && posted.plans[0].terms[0].postedInterestEntryID == interestRow?.id,
              "term stores separate principal and interest entry IDs")
        check(interestRow?.excludeFromIncomeExpense == false && interestRow?.excludeFromBudget == false,
              "interest row counts in income-expense and budget")
        check(posted.plans[0].terms[0].plannedAt == anchor, "early interest-bearing post preserves planned date")
        check(posted.plans[0].terms[0].isPosted, "term completes only after both owned rows exist")
        func graphRejects(_ label: String, planValues: [LedgerInstallmentPlan],
                          entryValues: [LedgerInstallmentEntrySnapshot],
                          matching predicate: (LedgerInstallmentDomainError) -> Bool) throws {
            try expectError(label, matching: predicate) {
                try LedgerInstallmentDomain.validateGraph(plans: planValues, entries: entryValues, bookIDs: [bookID],
                    accounts: [account], categories: [category], calendar: calendar)
            }
        }
        var wrongComponent = interestRow!
        wrongComponent.installmentComponent = .principal
        try graphRejects("interest row marked as principal", planValues: posted.plans, entryValues: [principalRow!, wrongComponent],
                         matching: { if case .reference = $0 { return true }; return false })
        var missingComponent = interestRow!
        missingComponent.installmentComponent = nil
        try graphRejects("interest row missing component", planValues: posted.plans, entryValues: [principalRow!, missingComponent],
                         matching: { if case .reference = $0 { return true }; return false })
        var wrongInterestCategory = interestRow!
        wrongInterestCategory.categoryID = categoryID
        try graphRejects("interest row given ordinary category", planValues: posted.plans, entryValues: [principalRow!, wrongInterestCategory],
                         matching: { if case .reference = $0 { return true }; return false })
        var missingInterestEntry = posted.plans[0]
        missingInterestEntry.terms[0].postedInterestEntryID = nil
        try graphRejects("interest row without matching term owner", planValues: [missingInterestEntry], entryValues: posted.entries,
                         matching: { if case .reference = $0 { return true }; return false })
        try graphRejects("term owner without interest entry", planValues: posted.plans, entryValues: [principalRow!],
                         matching: { if case .reference = $0 { return true }; return false })
        let retry = try LedgerInstallmentDomain.postTerms(
            planID: plan.id, capturedTermIDs: [plan.terms[0].id], plans: posted.plans, entries: posted.entries,
            bookIDs: [bookID], accounts: [accountSnapshot(balance: -403)], categories: [category], now: utcDate(2026, 11, 16, 8, 1), calendar: calendar
        )
        check(retry.wasIdempotentNoOp && retry.newEntries.isEmpty && retry.entries == posted.entries,
              "retry of interest-bearing term does not duplicate either component")
        let pendingPrincipalAfterPost = try LedgerInstallmentDomain.pendingPrincipalMinor(for: accountID, in: posted.plans)
        let pendingInterestAfterPost = try LedgerInstallmentDomain.pendingInterestMinor(for: accountID, in: posted.plans)
        let pendingTotalAfterPost = try LedgerInstallmentDomain.pendingTotalMinor(for: accountID, in: posted.plans)
        let debtAfterPost = fictionalCreditBalance(posted.entries)
        let availableAfterPost = try LedgerInstallmentDomain.availableCreditMinor(for: accountSnapshot(balance: debtAfterPost), plans: posted.plans)
        check(pendingPrincipalAfterPost == 800 && pendingInterestAfterPost == 2 && pendingTotalAfterPost == 802,
              "post removes current principal and interest from pending amounts")
        check(debtAfterPost == -403 && availableAfterPost == 8_797, "post debt403; principal reservation and debt leave available8797")

        let deletion = try LedgerInstallmentDomain.deletePlan(
            planID: plan.id, plans: posted.plans, entries: posted.entries, bookIDs: [bookID],
            accounts: [account], categories: [category], calendar: calendar
        )
        check(deletion.deletedEntryIDs == Set(posted.newEntries.map(\.id)) && deletion.entries.isEmpty,
              "delete cascades both principal and interest rows")
        let availableAfterDelete = try LedgerInstallmentDomain.availableCreditMinor(for: accountSnapshot(balance: 0), plans: deletion.plans)
        check(availableAfterDelete == 10_000, "cascade restores credit after recalculating account balance")

        let tinyInterest = try LedgerInstallmentDomain.makePlan(
            from: makeDraft(principal: 1_200, terms: 3, interest: 2, firstDate: anchor),
            activeBookID: bookID, bookIDs: [bookID], accounts: [account], categories: [category],
            existingPlans: [], entries: [], now: now, calendar: calendar
        )
        check(tinyInterest.terms.map(\.interestMinor) == [0, 1, 1], "zero interest components remain explicit without zero rows")
        print("PASS: FT half-up remainder-first, separate interest entry, month-end anchor and principal-only reservation")
    }

    static func testCapturedRangeAndStaleSelection() throws {
        let plan = try makePlan()
        try expectError("skipping first pending term", matching: { if case .staleTerms = $0 { return true }; return false }) {
            _ = try LedgerInstallmentDomain.postTerms(
                planID: plan.id, capturedTermIDs: [plan.terms[1].id], plans: [plan], entries: [],
                bookIDs: [bookID], accounts: [accountSnapshot()], categories: [categorySnapshot()], now: now, calendar: calendar
            )
        }
        try expectError("non-contiguous captured terms", matching: { if case .staleTerms = $0 { return true }; return false }) {
            _ = try LedgerInstallmentDomain.postTerms(
                planID: plan.id, capturedTermIDs: [plan.terms[0].id, plan.terms[2].id], plans: [plan], entries: [],
                bookIDs: [bookID], accounts: [accountSnapshot()], categories: [categorySnapshot()], now: now, calendar: calendar
            )
        }
        let posted = try LedgerInstallmentDomain.postTerms(
            planID: plan.id, capturedTermIDs: [plan.terms[0].id, plan.terms[1].id], plans: [plan], entries: [],
            bookIDs: [bookID], accounts: [accountSnapshot()], categories: [categorySnapshot()], now: now, calendar: calendar
        )
        check(posted.newEntries.count == 2 && posted.plans[0].terms[1].postedPrincipalEntryID != nil, "contiguous captured range posts together")
        try expectError("duplicate term ID in one request", matching: { if case .staleTerms = $0 { return true }; return false }) {
            _ = try LedgerInstallmentDomain.postTerms(
                planID: plan.id, capturedTermIDs: [plan.terms[0].id, plan.terms[0].id], plans: [plan], entries: [],
                bookIDs: [bookID], accounts: [accountSnapshot()], categories: [categorySnapshot()], now: now, calendar: calendar
            )
        }
        let original = plan
        try expectError("failed candidate does not mutate source arrays", matching: { if case .staleTerms = $0 { return true }; return false }) {
            _ = try LedgerInstallmentDomain.postTerms(
                planID: plan.id, capturedTermIDs: [UUID()], plans: [plan], entries: [],
                bookIDs: [bookID], accounts: [accountSnapshot()], categories: [categorySnapshot()], now: now, calendar: calendar
            )
        }
        check(plan == original, "input plan remains unchanged after failed posting")
        print("PASS: captured contiguous ranges, stale selection, no mutation on failure")
    }

    static func testDeleteCascadeAndReferenceRejection() throws {
        let plan = try makePlan()
        let posted = try LedgerInstallmentDomain.postTerms(
            planID: plan.id, capturedTermIDs: [plan.terms[0].id], plans: [plan], entries: [],
            bookIDs: [bookID], accounts: [accountSnapshot()], categories: [categorySnapshot()], now: now, calendar: calendar
        )
        let otherEntry = LedgerInstallmentEntrySnapshot(
            bookID: bookID, kind: .expense, amountMinor: 99,
            accountID: UUID(uuidString: "00000000-0000-0000-0000-000000000005")!,
            categoryID: categoryID, note: "unrelated", date: now
        )
        let withUnrelated = posted.entries + [otherEntry]
        let deletion = try LedgerInstallmentDomain.deletePlan(
            planID: plan.id, plans: posted.plans, entries: withUnrelated, bookIDs: [bookID],
            accounts: [accountSnapshot()], categories: [categorySnapshot()], calendar: calendar
        )
        check(deletion.plans.isEmpty, "delete removes plan")
        check(deletion.deletedEntryIDs == Set(posted.newEntries.map(\.id)), "delete reports only plan-owned IDs")
        check(deletion.entries == [otherEntry], "delete preserves unrelated entries byte-for-byte as values")
        let pendingAfterDelete = try LedgerInstallmentDomain.pendingPrincipalMinor(for: accountID, in: deletion.plans)
        let balanceAfterDelete = fictionalCreditBalance(deletion.entries)
        check(balanceAfterDelete == 0, "cascade removes bill effect from credit-card balance")
        let availableAfterDelete = try LedgerInstallmentDomain.availableCreditMinor(for: accountSnapshot(balance: balanceAfterDelete), plans: deletion.plans)
        check(pendingAfterDelete == 0, "delete clears reservation")
        check(availableAfterDelete == 10_000,
              "after owned expense is removed and balance recomputed, credit returns to 100")

        let ownedID = posted.newEntries[0].id
        let refund = LedgerInstallmentEntrySnapshot(
            bookID: bookID, kind: .refund, amountMinor: 100, accountID: accountID,
            categoryID: categoryID, note: "refund", date: now, sourceExpenseID: ownedID
        )
        try expectError("refund linked to owned bill", matching: { if case .unsupportedLinkedEntry(let id) = $0 { return id == ownedID }; return false }) {
            _ = try LedgerInstallmentDomain.deletePlan(
                planID: plan.id, plans: posted.plans, entries: posted.entries + [refund], bookIDs: [bookID],
                accounts: [accountSnapshot()], categories: [categorySnapshot()], calendar: calendar
            )
        }
        let claim = LedgerInstallmentEntrySnapshot(
            bookID: bookID, kind: .income, amountMinor: 100, accountID: accountID,
            categoryID: categoryID, note: "claim", date: now, claimSourceIDs: [ownedID]
        )
        try expectError("claim linked to owned bill", matching: { if case .unsupportedLinkedEntry(let id) = $0 { return id == ownedID }; return false }) {
            try LedgerInstallmentDomain.validateGraph(plans: posted.plans, entries: posted.entries + [claim], bookIDs: [bookID],
                                                      accounts: [accountSnapshot()], categories: [categorySnapshot()], calendar: calendar)
        }
        let attachedPlan = LedgerInstallmentPlan(
            id: plan.id, bookID: bookID, name: plan.name, creditAccountID: accountID, categoryID: categoryID,
            principalMinor: plan.principalMinor, interestMinor: plan.interestMinor, note: plan.note,
            terms: [LedgerInstallmentTerm(id: plan.terms[0].id, sequence: 1, plannedAt: plan.terms[0].plannedAt,
                                          principalMinor: 400, postedPrincipalEntryID: ownedID)] + Array(plan.terms.dropFirst()),
            timeZoneIdentifier: plan.timeZoneIdentifier,
            createdAt: plan.createdAt
        )
        var attachedEntries = posted.entries
        attachedEntries[0].attachmentPaths = ["fictional-receipt.jpg"]
        try expectError("owned bill with attachment", matching: { if case .reference = $0 { return true }; return false }) {
            try LedgerInstallmentDomain.validateGraph(plans: [attachedPlan], entries: attachedEntries, bookIDs: [bookID],
                                                      accounts: [accountSnapshot()], categories: [categorySnapshot()], calendar: calendar)
        }
        print("PASS: cascade removes owned entries only; refund/claim/attachment links are rejected")
    }

    static func testInvalidDrafts() throws {
        let base = makeDraft()
        func reject(_ label: String, matching predicate: (LedgerInstallmentDomainError) -> Bool = { if case .invalid = $0 { return true }; return false },
                    change: (inout LedgerInstallmentPlanDraft) -> Void) throws {
            var draft = base
            change(&draft)
            try expectError(label, matching: predicate) {
                _ = try LedgerInstallmentDomain.makePlan(from: draft, activeBookID: bookID, bookIDs: [bookID],
                    accounts: [accountSnapshot()], categories: [categorySnapshot()], existingPlans: [], entries: [], now: now, calendar: calendar)
            }
        }
        try reject("zero principal") { $0.principalMinor = 0 }
        try reject("negative interest") { $0.interestMinor = -1 }
        try reject("remainder produces invalid zero principal term") { $0.principalMinor = 1; $0.termCount = 2 }
        try reject("unsupported debt mode") { $0.debtMode = "其他欠款方式" }
        try reject("unsupported rounding mode") { $0.roundingMode = "bankers-rounding" }
        try reject("unsupported interest booking mode") { $0.interestBookingMode = "upfront" }
        try reject("unsupported interest credit occupancy") { $0.interestCreditOccupancyMode = "unsupported-occupancy" }
        try reject("unsupported start term") { $0.startTerm = 0 }
        try reject("over product cap") { $0.termCount = LedgerInstallmentDomain.maximumTermCount + 1 }
        try reject("plan belongs to another active book", matching: { if case .reference = $0 { return true }; return false }, change: { $0.bookID = otherBookID })
        let accountRejections: [(String, LedgerInstallmentAccountSnapshot)] = [
            ("loan account", accountSnapshot(kind: .loan)),
            ("cross-book account", accountSnapshot(bookID: otherBookID)),
            ("generic credit instead of ordinary credit card", accountSnapshot(typeIdentifier: "其他信用")),
            ("foreign currency credit card", accountSnapshot(currencyCode: "USD")),
            ("shared account", accountSnapshot(isSharedAcrossBooks: true)),
            ("archived account", accountSnapshot(isArchived: true)),
            ("hidden account", accountSnapshot(isHidden: true)),
            ("unselectable account", accountSnapshot(selectableForRecords: false)),
            ("missing credit limit", accountSnapshot(creditLimitMinor: nil))
        ]
        for (label, account) in accountRejections {
            try expectError(label, matching: { if case .reference = $0 { return true }; return false }) {
                _ = try LedgerInstallmentDomain.makePlan(from: base, activeBookID: bookID, bookIDs: [bookID],
                    accounts: [account], categories: [categorySnapshot()], existingPlans: [], entries: [], now: now, calendar: calendar)
            }
        }
        let categoryRejections: [(String, LedgerInstallmentCategorySnapshot)] = [
            ("income category", categorySnapshot(kind: .income)),
            ("archived category", categorySnapshot(isArchived: true)),
            ("cross-book category", categorySnapshot(bookID: otherBookID))
        ]
        for (label, category) in categoryRejections {
            try expectError(label, matching: { if case .reference = $0 { return true }; return false }) {
                _ = try LedgerInstallmentDomain.makePlan(from: base, activeBookID: bookID, bookIDs: [bookID, otherBookID],
                    accounts: [accountSnapshot()], categories: [category], existingPlans: [], entries: [], now: now, calendar: calendar)
            }
        }
        try expectError("duplicate plan ID", matching: { if case .duplicateIdentifier("计划") = $0 { return true }; return false }) {
            let existing = try makePlan(id: base.id)
            _ = try LedgerInstallmentDomain.makePlan(from: base, activeBookID: bookID, bookIDs: [bookID],
                accounts: [accountSnapshot()], categories: [categorySnapshot()], existingPlans: [existing], entries: [], now: now, calendar: calendar)
        }
        print("PASS: unsupported modes, currencies, account/category scopes, amount and date boundaries")
    }

    static func testGraphValidation() throws {
        let plan = try makePlan()
        let account = accountSnapshot()
        let category = categorySnapshot()
        func invalid(_ label: String, plans: [LedgerInstallmentPlan] = [], entries: [LedgerInstallmentEntrySnapshot] = [],
                     accounts: [LedgerInstallmentAccountSnapshot] = [], categories: [LedgerInstallmentCategorySnapshot] = [],
                     matching predicate: (LedgerInstallmentDomainError) -> Bool) throws {
            try expectError(label, matching: predicate) {
                try LedgerInstallmentDomain.validateGraph(
                    plans: plans.isEmpty ? [plan] : plans, entries: entries, bookIDs: [bookID, otherBookID],
                    accounts: accounts.isEmpty ? [account] : accounts, categories: categories.isEmpty ? [category] : categories,
                    calendar: calendar
                )
            }
        }
        try invalid("duplicate plan ID", plans: [plan, plan], matching: { if case .duplicateIdentifier("计划") = $0 { return true }; return false })
        let duplicateTermPlan = LedgerInstallmentPlan(
            id: UUID(), bookID: bookID, name: "duplicate term", creditAccountID: accountID, categoryID: categoryID,
            principalMinor: 1_200, interestMinor: 0, note: plan.note,
            terms: [LedgerInstallmentTerm(id: plan.terms[0].id, sequence: 1, plannedAt: firstDate, principalMinor: 400),
                    LedgerInstallmentTerm(id: plan.terms[0].id, sequence: 2, plannedAt: calendar.date(byAdding: .month, value: 1, to: firstDate)!, principalMinor: 400),
                    LedgerInstallmentTerm(sequence: 3, plannedAt: calendar.date(byAdding: .month, value: 2, to: firstDate)!, principalMinor: 400)],
            timeZoneIdentifier: calendar.timeZone.identifier,
            createdAt: now
        )
        try invalid("duplicate term ID", plans: [duplicateTermPlan], matching: { if case .duplicateIdentifier("分期") = $0 { return true }; return false })

        let posted = try LedgerInstallmentDomain.postTerms(
            planID: plan.id, capturedTermIDs: [plan.terms[0].id], plans: [plan], entries: [], bookIDs: [bookID],
            accounts: [account], categories: [category], now: now, calendar: calendar
        )
        let owned = posted.entries[0]
        func changedOwned(_ change: (inout LedgerInstallmentEntrySnapshot) -> Void) throws {
            var entry = owned
            change(&entry)
            try expectError("mismatched owned entry", matching: { if case .reference = $0 { return true }; return false }) {
                try LedgerInstallmentDomain.validateGraph(plans: posted.plans, entries: [entry], bookIDs: [bookID],
                    accounts: [account], categories: [category], calendar: calendar)
            }
        }
        try changedOwned { $0.bookID = otherBookID }
        try changedOwned { $0.amountMinor = 401 }
        try changedOwned { $0.kind = .income }
        try changedOwned { $0.currencyCode = "USD" }
        try changedOwned { $0.accountID = UUID() }
        try changedOwned { $0.categoryID = UUID() }
        try changedOwned { $0.sourceExpenseID = UUID() }
        try changedOwned { $0.installmentPlanID = UUID() }
        try changedOwned { $0.installmentTermID = nil }
        try expectError("dangling owned entry", matching: { if case .reference = $0 { return true }; return false }) {
            try LedgerInstallmentDomain.validateGraph(plans: posted.plans, entries: [], bookIDs: [bookID],
                accounts: [account], categories: [category], calendar: calendar)
        }
        var planWithoutReverseEntryID = posted.plans[0]
        planWithoutReverseEntryID.terms[0].postedPrincipalEntryID = nil
        try expectError("entry marker without matching term owner", matching: { if case .reference = $0 { return true }; return false }) {
            try LedgerInstallmentDomain.validateGraph(plans: [planWithoutReverseEntryID], entries: posted.entries,
                bookIDs: [bookID], accounts: [account], categories: [category], calendar: calendar)
        }
        let duplicateOwnedPlan = LedgerInstallmentPlan(
            id: plan.id, bookID: bookID, name: "duplicate owned bill", creditAccountID: accountID, categoryID: categoryID,
            principalMinor: 1_200, interestMinor: 0, note: plan.note,
            terms: [
                LedgerInstallmentTerm(id: plan.terms[0].id, sequence: 1, plannedAt: firstDate, principalMinor: 400, postedPrincipalEntryID: owned.id),
                LedgerInstallmentTerm(id: UUID(), sequence: 2, plannedAt: calendar.date(byAdding: .month, value: 1, to: firstDate)!, principalMinor: 400, postedPrincipalEntryID: owned.id),
                LedgerInstallmentTerm(id: UUID(), sequence: 3, plannedAt: calendar.date(byAdding: .month, value: 2, to: firstDate)!, principalMinor: 400)
            ],
            timeZoneIdentifier: calendar.timeZone.identifier,
            createdAt: now
        )
        try expectError("one entry owned by two terms", matching: { if case .reference = $0 { return true }; return false }) {
            try LedgerInstallmentDomain.validateGraph(plans: [duplicateOwnedPlan], entries: [owned], bookIDs: [bookID],
                accounts: [account], categories: [category], calendar: calendar)
        }
        try expectError("duplicate ledger entry IDs", matching: { if case .duplicateIdentifier("流水") = $0 { return true }; return false }) {
            try LedgerInstallmentDomain.validateGraph(plans: [], entries: [owned, owned], bookIDs: [bookID],
                accounts: [account], categories: [category], calendar: calendar)
        }
        print("PASS: graph IDs and owned-entry book/account/category/kind/amount/currency integrity")
    }

    static func testOverflow() throws {
        let maxAmountPlan = try LedgerInstallmentDomain.makePlan(
            from: makeDraft(principal: Int64.max, terms: LedgerInstallmentDomain.maximumTermCount, interest: Int64.max),
            activeBookID: bookID, bookIDs: [bookID], accounts: [accountSnapshot()], categories: [categorySnapshot()],
            existingPlans: [], entries: [], now: now, calendar: calendar
        )
        let maxPendingPrincipal = try LedgerInstallmentDomain.pendingPrincipalMinor(for: accountID, in: [maxAmountPlan])
        let maxPendingInterest = try LedgerInstallmentDomain.pendingInterestMinor(for: accountID, in: [maxAmountPlan])
        check(maxPendingPrincipal == Int64.max, "half-up allocations preserve largest representable principal total")
        check(maxPendingInterest == Int64.max, "half-up allocations preserve largest representable interest total")
        try expectError("pending principal plus interest overflow", matching: { if case .arithmeticOverflow = $0 { return true }; return false }) {
            _ = try LedgerInstallmentDomain.pendingTotalMinor(for: accountID, in: [maxAmountPlan])
        }
        let planA = LedgerInstallmentPlan(
            bookID: bookID, name: "large A", creditAccountID: accountID, categoryID: categoryID,
            principalMinor: Int64.max, interestMinor: 0, note: "", terms: [LedgerInstallmentTerm(sequence: 1, plannedAt: firstDate,
                principalMinor: Int64.max)], timeZoneIdentifier: calendar.timeZone.identifier, createdAt: now
        )
        let planB = LedgerInstallmentPlan(
            bookID: bookID, name: "large B", creditAccountID: accountID, categoryID: categoryID,
            principalMinor: 1, interestMinor: 0, note: "", terms: [LedgerInstallmentTerm(sequence: 1, plannedAt: firstDate,
                principalMinor: 1)], timeZoneIdentifier: calendar.timeZone.identifier, createdAt: now
        )
        try expectError("pending sum overflow", matching: { if case .arithmeticOverflow = $0 { return true }; return false }) {
            _ = try LedgerInstallmentDomain.pendingPrincipalMinor(for: accountID, in: [planA, planB])
        }
        try expectError("available credit addition overflow", matching: { if case .arithmeticOverflow = $0 { return true }; return false }) {
            _ = try LedgerInstallmentDomain.availableCreditMinor(for: accountSnapshot(creditLimitMinor: Int64.max, balance: 1), plans: [])
        }
        try expectError("available credit subtraction overflow", matching: { if case .arithmeticOverflow = $0 { return true }; return false }) {
            let hugePending = LedgerInstallmentPlan(
                bookID: bookID, name: "huge", creditAccountID: accountID, categoryID: categoryID,
                principalMinor: Int64.max, interestMinor: 0, note: "", terms: [LedgerInstallmentTerm(sequence: 1, plannedAt: firstDate,
                    principalMinor: Int64.max)], timeZoneIdentifier: calendar.timeZone.identifier, createdAt: now
            )
            _ = try LedgerInstallmentDomain.availableCreditMinor(for: accountSnapshot(creditLimitMinor: 0, balance: Int64.min), plans: [hugePending])
        }
        print("PASS: checked pending and available-credit arithmetic")
    }

    static func makePlan(id: UUID = UUID()) throws -> LedgerInstallmentPlan {
        var draft = makeDraft()
        draft.id = id
        return try LedgerInstallmentDomain.makePlan(from: draft, activeBookID: bookID, bookIDs: [bookID],
            accounts: [accountSnapshot()], categories: [categorySnapshot()], existingPlans: [], entries: [], now: now, calendar: calendar)
    }

    static func makeDraft(
        id: UUID = UUID(), principal: Int64 = 1_200, terms: Int = 3, interest: Int64 = 0,
        firstDate: Date = firstDate
    ) -> LedgerInstallmentPlanDraft {
        LedgerInstallmentPlanDraft(
            id: id, bookID: bookID, name: "实验消费分期FR-20261115", creditAccountID: accountID,
            categoryID: categoryID, principalMinor: principal, termCount: terms, interestMinor: interest,
            debtMode: "分期计入", startTerm: 1, firstPlannedAt: firstDate, note: "实验分期账单FR-20261115"
        )
    }

    static func accountSnapshot(
        id: UUID = accountID, bookID: UUID = bookID, isSharedAcrossBooks: Bool = false,
        kind: LedgerInstallmentAccountKind = .credit, typeIdentifier: String = "信用卡",
        currencyCode: String = "CNY", creditLimitMinor: Int64? = 10_000, balance: Int64 = 0,
        isArchived: Bool = false, isHidden: Bool = false, selectableForRecords: Bool = true
    ) -> LedgerInstallmentAccountSnapshot {
        LedgerInstallmentAccountSnapshot(
            id: id, bookID: bookID, isSharedAcrossBooks: isSharedAcrossBooks, kind: kind,
            typeIdentifier: typeIdentifier, currencyCode: currencyCode,
            creditLimitMinor: creditLimitMinor, balanceMinor: balance,
            isArchived: isArchived, isHidden: isHidden, selectableForRecords: selectableForRecords
        )
    }

    static func categorySnapshot(
        id: UUID = categoryID, bookID: UUID = bookID,
        kind: LedgerInstallmentCategoryKind = .expense, isArchived: Bool = false
    ) -> LedgerInstallmentCategorySnapshot {
        LedgerInstallmentCategorySnapshot(id: id, bookID: bookID, kind: kind, isArchived: isArchived)
    }

    static func fictionalCreditBalance(_ entries: [LedgerInstallmentEntrySnapshot]) -> Int64 {
        entries.reduce(0) { balance, entry in
            guard entry.accountID == accountID else { return balance }
            switch entry.kind {
            case .expense: return balance - entry.amountMinor
            case .income, .refund: return balance + entry.amountMinor
            case .transfer, .balanceAdjustment, .other: return balance
            }
        }
    }

    static func expectError(
        _ label: String,
        matching predicate: (LedgerInstallmentDomainError) -> Bool,
        _ body: () throws -> Void
    ) throws {
        do {
            try body()
            fatalError("FAIL: expected error: \(label)")
        } catch let error as LedgerInstallmentDomainError {
            check(predicate(error), "\(label) returned unexpected error: \(error)")
        }
    }

    static func utcDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
        var parts = DateComponents()
        parts.calendar = calendar
        parts.timeZone = calendar.timeZone
        parts.year = year
        parts.month = month
        parts.day = day
        parts.hour = hour
        parts.minute = minute
        parts.second = 0
        guard let value = calendar.date(from: parts) else { fatalError("invalid fixture date") }
        return value
    }

    static func check(_ condition: @autoclosure () -> Bool, _ label: String) {
        assertionCount += 1
        guard condition() else { fatalError("FAIL: \(label)") }
    }
}
