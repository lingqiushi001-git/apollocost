import Foundation

@main
struct VerifyInstallmentInterestGD {
    static var assertions = 0
    static let bookID = id(1)
    static let accountID = id(2)
    static let otherAccountID = id(3)
    static let categoryID = id(4)
    static let now = date(2026, 11, 16, 8, 0)
    static let firstDate = date(2026, 12, 16, 9, 30)
    static var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(secondsFromGMT: 0)!
        return value
    }

    static func main() throws {
        try testModeAllocationsAndReservations()
        try testFirstUpfrontPostingAndCascade()
        try testPeriodUpfrontAndAccountFiltering()
        try testZeroInterestAndUnsupportedValues()
        try testMalformedGraphAndOverflow()
        print("PASS: \(assertions) assertions across 5 installment interest groups")
    }

    static func testModeAllocationsAndReservations() throws {
        let expectations: [(String, String, [Int64], Int64, Int64)] = [
            ("period", "period", [1, 1, 2], 1_201, 8_799),
            ("period", "upfront", [1, 1, 2], 1_205, 8_795),
            ("first", "period", [4, 0, 0], 1_201, 8_799),
            ("first", "upfront", [4, 0, 0], 1_205, 8_795)
        ]
        var plans: [LedgerInstallmentPlan] = []
        for (booking, occupancy, expectedInterest, reservation, available) in expectations {
            let plan = try makePlan(principal: 1_201, terms: 3, interest: 4,
                                    rounding: "floor-2dp-remainder-last",
                                    booking: booking, occupancy: occupancy)
            plans.append(plan)
            check(plan.terms.map(\.principalMinor) == [400, 400, 401], "\(booking)/\(occupancy) principal remains floor-last")
            check(plan.terms.map(\.interestMinor) == expectedInterest, "\(booking)/\(occupancy) interest allocations")
            check(try LedgerInstallmentDomain.requiredCreditReservationMinor(for: plan) == reservation,
                  "\(booking)/\(occupancy) checked creation reservation")
            check(try LedgerInstallmentDomain.pendingInterestMinor(for: accountID, in: [plan]) == 4,
                  "\(booking)/\(occupancy) pending-interest display total")
            check(try LedgerInstallmentDomain.pendingOccupiedInterestMinor(for: accountID, in: [plan]) ==
                  (occupancy == "upfront" ? 4 : 0), "\(booking)/\(occupancy) occupied-interest filter")
            check(try LedgerInstallmentDomain.availableCreditMinor(for: account(), plans: [plan]) == available,
                  "\(booking)/\(occupancy) available credit on a newly built candidate")
        }
        check(plans.allSatisfy { $0.interestCreditOccupancyMode == "period" || $0.interestCreditOccupancyMode == "upfront" },
              "persisted occupancy values use the owned canonical raw strings")

        let defaultPlan = try makePlan(principal: 1_201, terms: 3, interest: 4,
                                       rounding: "half-up-2dp-remainder-first")
        check(defaultPlan.interestBookingMode == "period" && defaultPlan.interestCreditOccupancyMode == "period",
              "legacy default mode strings remain period/period")
        check(defaultPlan.roundingMode == "half-up-2dp-remainder-first",
              "legacy default rounding string remains unchanged")
        let decoded = try JSONDecoder().decode(LedgerInstallmentPlan.self, from: JSONEncoder().encode(defaultPlan))
        check(decoded == defaultPlan, "explicit period mode and legacy rounding survive Codable round trip")
        print("PASS: all four booking/occupancy combinations, GB floor-last vector, default compatibility")
    }

    static func testFirstUpfrontPostingAndCascade() throws {
        let plan = try makePlan(principal: 1_201, terms: 3, interest: 4, booking: "first", occupancy: "upfront")
        check(try LedgerInstallmentDomain.availableCreditMinor(for: account(), plans: [plan]) == 8_795,
              "first/upfront candidate begins at modeled available 8795")
        let firstPost = try LedgerInstallmentDomain.postTerms(
            planID: plan.id, capturedTermIDs: [plan.terms[0].id], plans: [plan], entries: [],
            bookIDs: [bookID], accounts: [account()], categories: [category()], now: now, calendar: calendar
        )
        check(firstPost.newEntries.count == 2, "first nonzero-interest term writes two owned rows")
        let principal = firstPost.newEntries.first { $0.installmentComponent == .principal }
        let interest = firstPost.newEntries.first { $0.installmentComponent == .interest }
        check(principal?.amountMinor == 400 && principal?.categoryID == categoryID,
              "first principal stays ordinary categorized expense")
        check(interest?.amountMinor == 4 && interest?.categoryID == nil && interest?.isInstallmentInterest == true,
              "all first-booked interest is separate special expense")
        let balanceAfterFirst = fictionalBalance(firstPost.entries)
        check(balanceAfterFirst == -404, "posted first term includes 400 principal and 4 interest in balance")
        check(try LedgerInstallmentDomain.pendingPrincipalMinor(for: accountID, in: firstPost.plans) == 801,
              "first post leaves 801 principal pending")
        check(try LedgerInstallmentDomain.pendingInterestMinor(for: accountID, in: firstPost.plans) == 0,
              "first booking leaves no pending interest")
        check(try LedgerInstallmentDomain.pendingOccupiedInterestMinor(for: accountID, in: firstPost.plans) == 0,
              "posted upfront interest stops being separately occupied")
        check(try LedgerInstallmentDomain.availableCreditMinor(for: account(balance: balanceAfterFirst), plans: firstPost.plans) == 8_795,
              "posting interest moves it from reservation into balance without double counting")

        let retry = try LedgerInstallmentDomain.postTerms(
            planID: plan.id, capturedTermIDs: [plan.terms[0].id], plans: firstPost.plans, entries: firstPost.entries,
            bookIDs: [bookID], accounts: [account(balance: balanceAfterFirst)], categories: [category()],
            now: date(2026, 11, 16, 8, 1), calendar: calendar
        )
        check(retry.wasIdempotentNoOp && retry.newEntries.isEmpty && retry.entries == firstPost.entries,
              "retry of first capture does not duplicate either expense")

        let zeroInterestPost = try LedgerInstallmentDomain.postTerms(
            planID: plan.id, capturedTermIDs: [plan.terms[1].id], plans: firstPost.plans, entries: firstPost.entries,
            bookIDs: [bookID], accounts: [account(balance: balanceAfterFirst)], categories: [category()],
            now: date(2026, 11, 16, 8, 2), calendar: calendar
        )
        check(zeroInterestPost.newEntries.count == 1 && zeroInterestPost.newEntries[0].installmentComponent == .principal,
              "later zero-interest first-booking term posts only principal")
        check(zeroInterestPost.plans[0].terms[1].isPosted,
              "zero-interest term is complete with principal marker and no interest marker")
        let finalBalance = fictionalBalance(zeroInterestPost.entries)
        check(finalBalance == -804, "second term updates debt only by principal")
        check(try LedgerInstallmentDomain.availableCreditMinor(for: account(balance: finalBalance), plans: zeroInterestPost.plans) == 8_795,
              "available credit recalculates from posted expense and remaining principal")

        let deleted = try LedgerInstallmentDomain.deletePlan(
            planID: plan.id, plans: zeroInterestPost.plans, entries: zeroInterestPost.entries,
            bookIDs: [bookID], accounts: [account()], categories: [category()], calendar: calendar
        )
        check(deleted.plans.isEmpty && deleted.entries.isEmpty && deleted.deletedEntryIDs.count == 3,
              "cascade removes posted principal and special-interest entries")
        check(try LedgerInstallmentDomain.availableCreditMinor(for: account(), plans: deleted.plans) == 10_000,
              "cascade plus recalculated balance restores full credit")
        print("PASS: first/upfront posting, idempotent retry, zero-interest term and cascade")
    }

    static func testPeriodUpfrontAndAccountFiltering() throws {
        let mixed = try makePlan(principal: 1_201, terms: 3, interest: 4, booking: "period", occupancy: "upfront")
        let availableBefore = try LedgerInstallmentDomain.availableCreditMinor(for: account(), plans: [mixed])
        let post = try LedgerInstallmentDomain.postTerms(
            planID: mixed.id, capturedTermIDs: [mixed.terms[0].id], plans: [mixed], entries: [],
            bookIDs: [bookID], accounts: [account()], categories: [category()], now: now, calendar: calendar
        )
        check(availableBefore == 8_795, "period/upfront reserves all pending interest before posting")
        check(try LedgerInstallmentDomain.pendingOccupiedInterestMinor(for: accountID, in: post.plans) == 3,
              "period/upfront releases the posted term interest from reservation")
        check(fictionalBalance(post.entries) == -401, "period/upfront actual first-term expense is 400 plus 1")
        check(try LedgerInstallmentDomain.availableCreditMinor(for: account(balance: -401), plans: post.plans) == availableBefore,
              "period/upfront available credit remains stable after the first installment is posted")

        let sameAccountPeriod = try makePlan(principal: 1, terms: 1, interest: 2,
                                             booking: "period", occupancy: "period")
        let otherAccountUpfront = try makePlan(principal: 1, terms: 1, interest: 6,
                                              booking: "first", occupancy: "upfront", accountID: otherAccountID)
        let combined = [mixed, sameAccountPeriod, otherAccountUpfront]
        check(try LedgerInstallmentDomain.pendingInterestMinor(for: accountID, in: combined) == 6,
              "display pending interest includes both occupancy policies for this account")
        check(try LedgerInstallmentDomain.pendingOccupiedInterestMinor(for: accountID, in: combined) == 4,
              "occupied interest excludes period mode and foreign account")
        check(try LedgerInstallmentDomain.pendingOccupiedInterestMinor(for: otherAccountID, in: combined) == 6,
              "occupied-interest aggregation is scoped to the requested account")
        check(try LedgerInstallmentDomain.requiredCreditReservationMinor(for: sameAccountPeriod) == 1,
              "period occupancy requires principal only at creation")
        check(try LedgerInstallmentDomain.requiredCreditReservationMinor(for: otherAccountUpfront) == 7,
              "upfront occupancy requires principal plus total interest")
        print("PASS: period/upfront transition and mixed-plan/account filtering")
    }

    static func testZeroInterestAndUnsupportedValues() throws {
        for booking in ["period", "first"] {
            for occupancy in ["period", "upfront"] {
                let plan = try makePlan(principal: 1_200, terms: 3, interest: 0,
                                        booking: booking, occupancy: occupancy)
                check(plan.terms.map(\.interestMinor) == [0, 0, 0], "zero-interest \(booking)/\(occupancy) allocations")
                check(try LedgerInstallmentDomain.pendingOccupiedInterestMinor(for: accountID, in: [plan]) == 0,
                      "zero-interest \(booking)/\(occupancy) has no interest reservation")
                check(try LedgerInstallmentDomain.requiredCreditReservationMinor(for: plan) == 1_200,
                      "zero-interest \(booking)/\(occupancy) reservation is principal only")
            }
        }
        try expectError("unknown booking mode", matching: { if case .invalid = $0 { return true }; return false }) {
            _ = try makePlan(principal: 1_200, terms: 3, interest: 4, booking: "creation")
        }
        try expectError("unknown occupancy mode", matching: { if case .invalid = $0 { return true }; return false }) {
            _ = try makePlan(principal: 1_200, terms: 3, interest: 4, occupancy: "creation")
        }
        try expectError("first booking still requires positive principal each term", matching: { if case .invalid = $0 { return true }; return false }) {
            _ = try makePlan(principal: 2, terms: 3, interest: 4, booking: "first")
        }
        print("PASS: zero-interest combinations, strict mode allowlist, positive-principal boundary")
    }

    static func testMalformedGraphAndOverflow() throws {
        let plan = try makePlan(principal: 1_201, terms: 3, interest: 4, booking: "first", occupancy: "upfront")
        let posted = try LedgerInstallmentDomain.postTerms(
            planID: plan.id, capturedTermIDs: [plan.terms[0].id], plans: [plan], entries: [],
            bookIDs: [bookID], accounts: [account()], categories: [category()], now: now, calendar: calendar
        )
        var badInterest = posted.entries.first { $0.installmentComponent == .interest }!
        badInterest.installmentComponent = .principal
        try expectError("tampered reverse component link", matching: { if case .reference = $0 { return true }; return false }) {
            try LedgerInstallmentDomain.validateGraph(plans: posted.plans, entries: [posted.entries[0], badInterest],
                bookIDs: [bookID], accounts: [account()], categories: [category()], calendar: calendar)
        }
        var unknownPlan = plan
        unknownPlan.interestCreditOccupancyMode = "creation"
        try expectError("unknown graph occupancy mode", matching: { if case .invalid = $0 { return true }; return false }) {
            try LedgerInstallmentDomain.validateGraph(plans: [unknownPlan], entries: [], bookIDs: [bookID],
                accounts: [account()], categories: [category()], calendar: calendar)
        }

        let huge = try makePlan(principal: Int64.max, terms: 1, interest: 1,
                                booking: "first", occupancy: "upfront")
        try expectError("principal plus upfront interest reservation overflow", matching: { if case .arithmeticOverflow = $0 { return true }; return false }) {
            _ = try LedgerInstallmentDomain.requiredCreditReservationMinor(for: huge)
        }
        let maxInterest = try makePlan(principal: 1, terms: 1, interest: Int64.max,
                                       booking: "first", occupancy: "upfront")
        let oneInterest = try makePlan(principal: 1, terms: 1, interest: 1,
                                       booking: "first", occupancy: "upfront")
        try expectError("occupied-interest sum overflow", matching: { if case .arithmeticOverflow = $0 { return true }; return false }) {
            _ = try LedgerInstallmentDomain.pendingOccupiedInterestMinor(for: accountID, in: [maxInterest, oneInterest])
        }
        try expectError("available credit subtraction with upfront interest overflow", matching: { if case .arithmeticOverflow = $0 { return true }; return false }) {
            _ = try LedgerInstallmentDomain.availableCreditMinor(
                for: account(creditLimit: 0, balance: Int64.min + 1),
                plans: [try makePlan(principal: 1, terms: 1, interest: 1, booking: "first", occupancy: "upfront")]
            )
        }
        print("PASS: graph tampering and checked reservation/occupied-credit arithmetic")
    }

    static func makePlan(
        principal: Int64,
        terms: Int,
        interest: Int64,
        rounding: String = "floor-2dp-remainder-last",
        booking: String = "period",
        occupancy: String = "period",
        accountID selectedAccountID: UUID = accountID
    ) throws -> LedgerInstallmentPlan {
        let draft = LedgerInstallmentPlanDraft(
            bookID: bookID, name: "GD fixture", creditAccountID: selectedAccountID,
            categoryID: categoryID, principalMinor: principal, termCount: terms,
            interestMinor: interest, roundingMode: rounding,
            interestBookingMode: booking, interestCreditOccupancyMode: occupancy,
            firstPlannedAt: firstDate, note: "Synthetic GD installment"
        )
        let accounts = selectedAccountID == accountID ? [account()] : [account(), account(id: selectedAccountID)]
        return try LedgerInstallmentDomain.makePlan(
            from: draft, activeBookID: bookID, bookIDs: [bookID], accounts: accounts,
            categories: [category()], existingPlans: [], entries: [], now: now, calendar: calendar
        )
    }

    static func account(
        id: UUID = accountID,
        creditLimit: Int64 = 10_000,
        balance: Int64 = 0
    ) -> LedgerInstallmentAccountSnapshot {
        LedgerInstallmentAccountSnapshot(
            id: id, bookID: bookID, kind: .credit, typeIdentifier: "信用卡", currencyCode: "CNY",
            creditLimitMinor: creditLimit, balanceMinor: balance, isArchived: false,
            isHidden: false, selectableForRecords: true
        )
    }

    static func category() -> LedgerInstallmentCategorySnapshot {
        LedgerInstallmentCategorySnapshot(id: categoryID, bookID: bookID, kind: .expense, isArchived: false)
    }

    static func fictionalBalance(_ entries: [LedgerInstallmentEntrySnapshot]) -> Int64 {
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
            check(predicate(error), "\(label): \(error)")
        }
    }

    static func check(_ condition: Bool, _ label: String) {
        assertions += 1
        guard condition else { fatalError("FAIL: \(label)") }
    }

    static func id(_ value: UInt32) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012llX", UInt64(value)))!
    }

    static func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
        var components = DateComponents()
        components.calendar = calendar
        components.timeZone = calendar.timeZone
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        components.second = 0
        return calendar.date(from: components)!
    }
}
