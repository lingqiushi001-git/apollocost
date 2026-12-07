import Foundation

@main
struct VerifyInstallmentRoundingGB {
    static var assertions = 0
    static let bookID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    static let accountID = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
    static let categoryID = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!
    static let now = utcDate(2026, 11, 16, 12, 0)
    static let firstDate = utcDate(2026, 12, 16, 8, 0)

    static var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(secondsFromGMT: 0)!
        return value
    }

    static func main() throws {
        try testSourceConfirmedVectorsAndCanonicalModes()
        try testAllPoliciesConserveTotals()
        try testHalfUpTieAndPositivePrincipalBoundary()
        try testGraphPostRetryAndDelete()
        print("PASS: \(assertions) assertions across 4 GB rounding domain groups")
    }

    static func testSourceConfirmedVectorsAndCanonicalModes() throws {
        let sourceCases: [(String, [Int64], [Int64])] = [
            ("ceil-2dp-remainder-first", [399, 401, 401], [0, 2, 2]),
            ("ceil-2dp-remainder-last", [401, 401, 399], [2, 2, 0]),
            ("floor-2dp-remainder-last", [400, 400, 401], [1, 1, 2])
        ]
        for (rawMode, principal, interest) in sourceCases {
            let plan = try createPlan(mode: rawMode)
            check(plan.roundingMode == rawMode, "persist canonical mode \(rawMode)")
            check(plan.terms.map(\.principalMinor) == principal, "source principal vector \(rawMode)")
            check(plan.terms.map(\.interestMinor) == interest, "source interest vector \(rawMode)")
            check(plan.terms.reduce(0) { $0 + $1.principalMinor } == 1_201, "source principal sum \(rawMode)")
            check(plan.terms.reduce(0) { $0 + $1.interestMinor } == 4, "source interest sum \(rawMode)")
            try validate(plan)
        }

        let legacy = try createPlan(mode: "half-up-2dp-remainder-first")
        check(LedgerInstallmentDomain.supportedRoundingMode == "half-up-2dp-remainder-first",
              "legacy default canonical raw value unchanged")
        check(legacy.terms.map(\.principalMinor) == [401, 400, 400], "legacy principal semantics unchanged")
        check(legacy.terms.map(\.interestMinor) == [2, 1, 1], "legacy interest semantics unchanged")
        check(Set(LedgerInstallmentDomain.supportedRoundingModes) == Set([
            "half-up-2dp-remainder-first", "half-up-2dp-remainder-last",
            "ceil-2dp-remainder-first", "ceil-2dp-remainder-last",
            "floor-2dp-remainder-first", "floor-2dp-remainder-last"
        ]), "only six explicit canonical policies are accepted")
        try expectInvalid("unknown rounding policy is rejected") { draft in
            draft.roundingMode = "bankers-3dp-remainder-middle"
        }
        print("PASS: three source vectors, legacy default compatibility, canonical modes")
    }

    static func testAllPoliciesConserveTotals() throws {
        let cases: [(String, [Int64], [Int64])] = [
            ("half-up-2dp-remainder-first", [401, 400, 400], [2, 1, 1]),
            ("half-up-2dp-remainder-last", [400, 400, 401], [1, 1, 2]),
            ("ceil-2dp-remainder-first", [399, 401, 401], [0, 2, 2]),
            ("ceil-2dp-remainder-last", [401, 401, 399], [2, 2, 0]),
            ("floor-2dp-remainder-first", [401, 400, 400], [2, 1, 1]),
            ("floor-2dp-remainder-last", [400, 400, 401], [1, 1, 2])
        ]
        for (rawMode, expectedPrincipal, expectedInterest) in cases {
            let plan = try createPlan(mode: rawMode)
            check(plan.terms.map(\.principalMinor) == expectedPrincipal, "2dp principal vector \(rawMode)")
            check(plan.terms.map(\.interestMinor) == expectedInterest, "2dp interest vector \(rawMode)")
            check(plan.terms.allSatisfy { $0.principalMinor > 0 }, "positive principal periods \(rawMode)")
            check(plan.terms.allSatisfy { $0.interestMinor >= 0 }, "nonnegative interest periods \(rawMode)")
            check(plan.terms.reduce(0) { $0 + $1.principalMinor } == plan.principalMinor,
                  "principal total conservation \(rawMode)")
            check(plan.terms.reduce(0) { $0 + $1.interestMinor } == plan.interestMinor,
                  "interest total conservation \(rawMode)")
            try validate(plan)

            let zeroInterest = try createPlan(mode: rawMode, interest: 0)
            check(zeroInterest.terms.allSatisfy { $0.interestMinor == 0 },
                  "zero interest stays zero under \(rawMode)")
            try validate(zeroInterest)
        }
        let maximumTotal = try createPlan(mode: "ceil-2dp-remainder-last", principal: Int64.max, interest: Int64.max)
        check(maximumTotal.terms.reduce(Int64(0)) { $0 + $1.principalMinor } == Int64.max,
              "Int64 maximum principal is conserved without overflow")
        check(maximumTotal.terms.reduce(Int64(0)) { $0 + $1.interestMinor } == Int64.max,
              "Int64 maximum interest is conserved without overflow")
        try validate(maximumTotal)
        print("PASS: all six 2dp policies conserve principal and interest")
    }

    static func testHalfUpTieAndPositivePrincipalBoundary() throws {
        let halfUpFirst = try createPlan(mode: "half-up-2dp-remainder-first", principal: 5, interest: 5, terms: 2)
        let halfUpLast = try createPlan(mode: "half-up-2dp-remainder-last", principal: 5, interest: 5, terms: 2)
        check(halfUpFirst.terms.map(\.principalMinor) == [2, 3], "half-up exact tie with first remainder")
        check(halfUpLast.terms.map(\.principalMinor) == [3, 2], "half-up exact tie with last remainder")
        check(halfUpFirst.terms.map(\.interestMinor) == [2, 3], "half-up interest exact tie")
        check(halfUpLast.terms.map(\.interestMinor) == [3, 2], "half-up interest exact tie last")

        try expectInvalid("ceil producing a nonpositive principal term is rejected") { draft in
            draft.roundingMode = "ceil-2dp-remainder-first"
            draft.principalMinor = 1
            draft.interestMinor = 0
            draft.termCount = 3
        }
        try expectInvalid("floor producing a zero principal term is rejected") { draft in
            draft.roundingMode = "floor-2dp-remainder-last"
            draft.principalMinor = 2
            draft.interestMinor = 0
            draft.termCount = 3
        }
        print("PASS: exact half-up boundaries and positive principal period guard")
    }

    static func testGraphPostRetryAndDelete() throws {
        let plan = try createPlan(mode: "floor-2dp-remainder-last")
        let posted = try LedgerInstallmentDomain.postTerms(
            planID: plan.id, capturedTermIDs: [plan.terms[0].id], plans: [plan], entries: [],
            bookIDs: [bookID], accounts: [account()], categories: [category()], now: now, calendar: calendar
        )
        check(posted.newEntries.count == 2, "nonzero first interest creates distinct principal and interest rows")
        check(posted.newEntries.map(\.amountMinor).sorted() == [1, 400], "posted floor-last first components match allocation")
        try LedgerInstallmentDomain.validateGraph(plans: posted.plans, entries: posted.entries, bookIDs: [bookID],
            accounts: [account()], categories: [category()], calendar: calendar)

        let retry = try LedgerInstallmentDomain.postTerms(
            planID: plan.id, capturedTermIDs: [plan.terms[0].id], plans: posted.plans, entries: posted.entries,
            bookIDs: [bookID], accounts: [account(balance: -500)], categories: [category()], now: utcDate(2026, 11, 16, 12, 1), calendar: calendar
        )
        check(retry.wasIdempotentNoOp && retry.newEntries.isEmpty, "same captured term retry creates nothing")
        check(retry.plans == posted.plans && retry.entries == posted.entries, "retry leaves graph unchanged")

        let deleted = try LedgerInstallmentDomain.deletePlan(
            planID: plan.id, plans: posted.plans, entries: posted.entries, bookIDs: [bookID],
            accounts: [account(balance: -500)], categories: [category()], calendar: calendar
        )
        check(deleted.plans.isEmpty && deleted.entries.isEmpty, "delete removes plan and only its two owned entries")
        check(deleted.deletedEntryIDs == Set(posted.newEntries.map(\.id)), "delete reports both owned IDs")
        try LedgerInstallmentDomain.validateGraph(plans: deleted.plans, entries: deleted.entries, bookIDs: [bookID],
            accounts: [account()], categories: [category()], calendar: calendar)
        print("PASS: valid graph, separate posting, idempotent retry and cascade delete")
    }

    static func createPlan(
        mode: String,
        principal: Int64 = 1_201,
        interest: Int64 = 4,
        terms: Int = 3,
        id: UUID = UUID()
    ) throws -> LedgerInstallmentPlan {
        var draft = LedgerInstallmentPlanDraft(
            id: id, bookID: bookID, name: "GB舍入验证", creditAccountID: accountID,
            categoryID: categoryID, principalMinor: principal, termCount: terms,
            interestMinor: interest, roundingMode: mode, firstPlannedAt: firstDate, note: "隔离虚构数据"
        )
        draft.debtMode = LedgerInstallmentDomain.supportedDebtMode
        draft.startTerm = 1
        return try LedgerInstallmentDomain.makePlan(
            from: draft, activeBookID: bookID, bookIDs: [bookID], accounts: [account()], categories: [category()],
            existingPlans: [], entries: [], now: now, calendar: calendar
        )
    }

    static func validate(_ plan: LedgerInstallmentPlan) throws {
        try LedgerInstallmentDomain.validateGraph(plans: [plan], entries: [], bookIDs: [bookID],
            accounts: [account()], categories: [category()], calendar: calendar)
    }

    static func expectInvalid(_ label: String, mutate: (inout LedgerInstallmentPlanDraft) -> Void) throws {
        var draft = LedgerInstallmentPlanDraft(
            bookID: bookID, name: "GB无效验证", creditAccountID: accountID, categoryID: categoryID,
            principalMinor: 1_201, termCount: 3, interestMinor: 4,
            firstPlannedAt: firstDate, note: "隔离虚构数据"
        )
        mutate(&draft)
        do {
            _ = try LedgerInstallmentDomain.makePlan(from: draft, activeBookID: bookID, bookIDs: [bookID],
                accounts: [account()], categories: [category()], existingPlans: [], entries: [], now: now, calendar: calendar)
            fatalError("FAIL: \(label)")
        } catch let error as LedgerInstallmentDomainError {
            if case .invalid = error { check(true, label) }
            else { fatalError("FAIL: \(label) returned \(error)") }
        }
    }

    static func account(balance: Int64 = 0) -> LedgerInstallmentAccountSnapshot {
        LedgerInstallmentAccountSnapshot(
            id: accountID, bookID: bookID, kind: .credit, typeIdentifier: "信用卡", currencyCode: "CNY",
            creditLimitMinor: 10_000, balanceMinor: balance, isArchived: false, isHidden: false, selectableForRecords: true
        )
    }

    static func category() -> LedgerInstallmentCategorySnapshot {
        LedgerInstallmentCategorySnapshot(id: categoryID, bookID: bookID, kind: .expense, isArchived: false)
    }

    static func utcDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
        var components = DateComponents()
        components.calendar = calendar
        components.timeZone = TimeZone(secondsFromGMT: 0)
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        return calendar.date(from: components)!
    }

    static func check(_ condition: @autoclosure () -> Bool, _ label: String) {
        assertions += 1
        guard condition() else { fatalError("FAIL: \(label)") }
    }
}
