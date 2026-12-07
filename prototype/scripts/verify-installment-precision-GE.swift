import Foundation

@main
struct VerifyInstallmentPrecisionGE {
    static var assertions = 0
    static let bookID = UUID(uuidString: "00000000-0000-0000-0000-000000000101")!
    static let accountID = UUID(uuidString: "00000000-0000-0000-0000-000000000102")!
    static let categoryID = UUID(uuidString: "00000000-0000-0000-0000-000000000103")!
    static let now = utcDate(2026, 11, 16, 12, 0)
    static let firstDate = utcDate(2026, 12, 16, 8, 0)

    static var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(secondsFromGMT: 0)!
        return value
    }

    static let account = LedgerInstallmentAccountSnapshot(
        id: accountID, bookID: bookID, kind: .credit, typeIdentifier: "信用卡",
        currencyCode: "CNY", creditLimitMinor: 10_000, balanceMinor: 0,
        isArchived: false, isHidden: false, selectableForRecords: true
    )
    static let category = LedgerInstallmentCategorySnapshot(
        id: categoryID, bookID: bookID, kind: .expense, isArchived: false
    )

    static func main() throws {
        try testSourceVectors()
        try testDefaultAndLegacyEncoding()
        try testRejectedUnverifiedCombinations()
        try testIntegrityAndOverflowBoundaries()
        print("PASS: \(assertions) assertions across 4 GE precision domain groups")
    }

    static func testSourceVectors() throws {
        let zeroInteger = try createPlan(precision: 0, interestRounding: nil)
        check(zeroInteger.precisionDigits == 0, "new 0dp plan persists explicit precision")
        check(zeroInteger.terms.map(\.principalMinor) == [437, 300, 300], "0dp principal vector matches saved source")
        check(zeroInteger.terms.map(\.interestMinor) == [100, 0, 0], "0dp default integer-interest vector matches saved source")
        check(zeroInteger.terms.map { $0.principalMinor + $0.interestMinor } == [537, 300, 300], "0dp default installment totals")
        check(sum(zeroInteger.terms.map(\.principalMinor)) == 1_037, "0dp principal conservation")
        check(sum(zeroInteger.terms.map(\.interestMinor)) == 100, "0dp interest conservation")
        try validate(zeroInteger)

        let zeroIntegerExplicit = try createPlan(precision: 0, interestRounding: true)
        check(zeroIntegerExplicit.terms.map(\.interestMinor) == [100, 0, 0], "0dp explicit true equals nil default")
        try validate(zeroIntegerExplicit)

        let zeroCentInterest = try createPlan(precision: 0, interestRounding: false)
        check(zeroCentInterest.precisionDigits == 0, "0dp false plan persists explicit precision")
        check(zeroCentInterest.integerInterestRounding == false, "0dp false setting persists")
        check(zeroCentInterest.terms.map(\.principalMinor) == [437, 300, 300], "0dp false leaves source principal vector unchanged")
        check(zeroCentInterest.terms.map(\.interestMinor) == [34, 33, 33], "0dp false saved source interest vector")
        check(zeroCentInterest.terms.map { $0.principalMinor + $0.interestMinor } == [471, 333, 333], "0dp false saved source installment totals")
        check(sum(zeroCentInterest.terms.map(\.principalMinor)) == 1_037, "0dp false principal conservation")
        check(sum(zeroCentInterest.terms.map(\.interestMinor)) == 100, "0dp false interest conservation")
        try validate(zeroCentInterest)

        let oneDecimal = try createPlan(precision: 1, interestRounding: nil)
        check(oneDecimal.precisionDigits == 1, "new 1dp plan persists explicit precision")
        check(oneDecimal.terms.map(\.principalMinor) == [337, 350, 350], "1dp source principal vector")
        check(oneDecimal.terms.map(\.interestMinor) == [40, 30, 30], "1dp source interest vector")
        check(sum(oneDecimal.terms.map(\.principalMinor)) == 1_037, "1dp principal conservation")
        check(sum(oneDecimal.terms.map(\.interestMinor)) == 100, "1dp interest conservation")
        try validate(oneDecimal)

        let oneDecimalLatentFalse = try createPlan(precision: 1, interestRounding: false)
        check(oneDecimalLatentFalse.integerInterestRounding == false, "nonzero precision preserves the optional setting")
        check(oneDecimalLatentFalse.terms.map(\.interestMinor) == [40, 30, 30], "0dp-only switch is inert at 1dp")
        try validate(oneDecimalLatentFalse)
        print("PASS: source-confirmed 0dp true/false and 1dp allocation vectors")
    }

    static func testDefaultAndLegacyEncoding() throws {
        let defaultPlan = try createPlan(precision: 2, interestRounding: nil)
        check(defaultPlan.precisionDigits == nil, "2dp default omits precision field in new plan")
        check(defaultPlan.integerInterestRounding == nil, "2dp default omits integer-interest field")
        check(defaultPlan.roundingMode == "half-up-2dp-remainder-first", "legacy 2dp raw value unchanged")
        check(defaultPlan.terms.map(\.principalMinor) == [345, 346, 346], "2dp default principal allocation unchanged")
        check(defaultPlan.terms.map(\.interestMinor) == [34, 33, 33], "2dp default interest allocation unchanged")
        try validate(defaultPlan)

        let encodedDefault = try JSONEncoder().encode(defaultPlan)
        let defaultObject = try JSONSerialization.jsonObject(with: encodedDefault) as! [String: Any]
        check(defaultObject["precisionDigits"] == nil, "2dp JSON has no new precision key")
        check(defaultObject["integerInterestRounding"] == nil, "2dp JSON has no new interest switch key")

        var oldObject = defaultObject
        oldObject.removeValue(forKey: "precisionDigits")
        oldObject.removeValue(forKey: "integerInterestRounding")
        let oldData = try JSONSerialization.data(withJSONObject: oldObject, options: [.sortedKeys])
        let decodedOldPlan = try JSONDecoder().decode(LedgerInstallmentPlan.self, from: oldData)
        check(decodedOldPlan.precisionDigits == nil, "legacy missing precision decodes as nil")
        check(LedgerInstallmentDomain.effectivePrecisionDigits(for: decodedOldPlan) == 2, "legacy nil precision means 2dp")
        check(decodedOldPlan.integerInterestRounding == nil, "legacy missing switch remains nil")
        check(decodedOldPlan.roundingMode == "half-up-2dp-remainder-first", "legacy policy raw survives decode")
        try validate(decodedOldPlan)

        let oldDataRoundTrip = try JSONEncoder().encode(decodedOldPlan)
        let roundTripObject = try JSONSerialization.jsonObject(with: oldDataRoundTrip) as! [String: Any]
        check(roundTripObject["precisionDigits"] == nil, "legacy roundtrip does not add precision key")
        check(roundTripObject["integerInterestRounding"] == nil, "legacy roundtrip does not add switch key")
        print("PASS: old 2dp Codable shape and allocation remain intact")
    }

    static func testRejectedUnverifiedCombinations() throws {
        try expectInvalid("3dp rejects pending a milli-unit ledger") { $0.precisionDigits = 3 }
        try expectInvalid("negative precision rejects") { $0.precisionDigits = -1 }
        try expectInvalid("0dp nondefault rounding is not extrapolated") {
            $0.precisionDigits = 0
            $0.roundingMode = "ceil-2dp-remainder-first"
        }
        try expectInvalid("1dp nondefault interest booking is not extrapolated") {
            $0.precisionDigits = 1
            $0.interestBookingMode = "first"
        }
        try expectInvalid("0dp nondefault occupancy is not extrapolated") {
            $0.precisionDigits = 0
            $0.interestCreditOccupancyMode = "upfront"
        }
        try expectInvalid("positive principal remains required in every period") {
            $0.principalMinor = 2
            $0.interestMinor = 0
            $0.termCount = 3
            $0.precisionDigits = 0
        }
        print("PASS: unsupported precision and unverified combinations reject explicitly")
    }

    static func testIntegrityAndOverflowBoundaries() throws {
        let zeroInterest = try createPlan(precision: 0, interest: 0, interestRounding: false)
        check(zeroInterest.terms.map(\.interestMinor) == [0, 0, 0], "zero interest stays zero with cent-interest switch")
        try validate(zeroInterest)

        let maxPlan = try createPlan(precision: 0, principal: Int64.max, interest: 0)
        check(sum(maxPlan.terms.map(\.principalMinor)) == Int64.max, "0dp large principal conserves without overflow")
        try validate(maxPlan)

        var tampered = try createPlan(precision: 0, interestRounding: false)
        tampered.terms[0].interestMinor += 1
        try expectGraphInvalid(tampered, "edited period amount fails graph integrity")

        let posted = try createPlan(precision: 0, interestRounding: false)
        let post = try LedgerInstallmentDomain.postTerms(
            planID: posted.id, capturedTermIDs: [posted.terms[0].id],
            plans: [posted], entries: [], bookIDs: [bookID], accounts: [account],
            categories: [category], now: now, calendar: calendar
        )
        check(post.newEntries.map(\.amountMinor) == [437, 34], "first period posts separate principal and interest components")
        check(post.plans[0].terms[0].interestMinor == 34, "posted plan retains exact per-period interest")
        try LedgerInstallmentDomain.validateGraph(plans: post.plans, entries: post.entries,
                                                  bookIDs: [bookID], accounts: [account],
                                                  categories: [category], calendar: calendar)
        let deletion = try LedgerInstallmentDomain.deletePlan(
            planID: posted.id, plans: post.plans, entries: post.entries, bookIDs: [bookID],
            accounts: [account], categories: [category], calendar: calendar
        )
        check(deletion.plans.isEmpty && deletion.entries.isEmpty, "plan cascade removes posted precision entries")
        print("PASS: zero interest, large integer, graph validation, post and cascade boundaries")
    }

    static func createPlan(
        precision: Int,
        principal: Int64 = 1_037,
        interest: Int64 = 100,
        terms: Int = 3,
        interestRounding: Bool? = nil
    ) throws -> LedgerInstallmentPlan {
        let draft = LedgerInstallmentPlanDraft(
            bookID: bookID, name: "GE精度样本", creditAccountID: accountID,
            categoryID: categoryID, principalMinor: principal, termCount: terms,
            interestMinor: interest, firstPlannedAt: firstDate, note: "仅虚构验证",
            precisionDigits: precision, integerInterestRounding: interestRounding
        )
        return try LedgerInstallmentDomain.makePlan(
            from: draft, activeBookID: bookID, bookIDs: [bookID], accounts: [account],
            categories: [category], existingPlans: [], entries: [], now: now, calendar: calendar
        )
    }

    static func validate(_ plan: LedgerInstallmentPlan) throws {
        try LedgerInstallmentDomain.validateGraph(
            plans: [plan], entries: [], bookIDs: [bookID], accounts: [account],
            categories: [category], calendar: calendar
        )
    }

    static func expectInvalid(_ label: String, mutate: (inout LedgerInstallmentPlanDraft) -> Void) throws {
        var draft = LedgerInstallmentPlanDraft(
            bookID: bookID, name: "GE无效样本", creditAccountID: accountID,
            categoryID: categoryID, principalMinor: 1_037, termCount: 3,
            interestMinor: 100, firstPlannedAt: firstDate, note: "仅虚构验证"
        )
        mutate(&draft)
        do {
            _ = try LedgerInstallmentDomain.makePlan(
                from: draft, activeBookID: bookID, bookIDs: [bookID], accounts: [account],
                categories: [category], existingPlans: [], entries: [], now: now, calendar: calendar
            )
            fatalError("Expected invalid input: \(label)")
        } catch is LedgerInstallmentDomainError {
            check(true, label)
        }
    }

    static func expectGraphInvalid(_ plan: LedgerInstallmentPlan, _ label: String) throws {
        do {
            try validate(plan)
            fatalError("Expected invalid graph: \(label)")
        } catch is LedgerInstallmentDomainError {
            check(true, label)
        }
    }

    static func sum(_ values: [Int64]) -> Int64 {
        values.reduce(0, +)
    }

    static func check(_ condition: @autoclosure () -> Bool, _ label: String) {
        assertions += 1
        guard condition() else { fatalError("FAIL: \(label)") }
    }

    static func utcDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
        var components = DateComponents()
        components.calendar = calendar
        components.timeZone = calendar.timeZone
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        return calendar.date(from: components)!
    }
}
