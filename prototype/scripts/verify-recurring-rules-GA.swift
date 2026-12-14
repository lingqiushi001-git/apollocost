import Foundation

@main
struct VerifyRecurringRulesGA {
    static var assertions = 0
    static let bookID = UUID(uuidString: "10000000-0000-0000-0000-000000000001")!
    static let accountID = UUID(uuidString: "10000000-0000-0000-0000-000000000002")!
    static let categoryID = UUID(uuidString: "10000000-0000-0000-0000-000000000003")!
    static let utc = "Etc/UTC"

    static func main() throws {
        try testLegacyEncodingAndDailyRule()
        try testWeeklyRulesAndCivilWeekAnchors()
        try testMonthlyRulesAndEndDate()
        try testUnlimitedAndHorizon()
        try testReplaceUnexecutedPlanAndTokenRotation()
        try testInvalidRules()
        try testGraphAndUnlimitedHistory()
        print("PASS: \(assertions) assertions across 7 GA recurring-rule groups")
    }

    static func testLegacyEncodingAndDailyRule() throws {
        let start = date(2026, 12, 16, zone: utc)
        let legacy = try make(start: start, now: date(2026, 11, 16, zone: utc), count: 2)
        check(legacy.rule == nil && legacy.isUnlimited == nil,
              "legacy finite daily plans keep absent optional rule fields")
        check(legacy.effectiveRule == .daily(everyDays: 1) && legacy.executionLimit == 2
              && legacy.remainingLimit == 2 && legacy.remainingCount == 2,
              "legacy nil rule remains finite daily interval one")

        let encoded = try JSONEncoder().encode(legacy)
        let object = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        check(object["rule"] == nil && object["isUnlimited"] == nil,
              "legacy nil rule fields are omitted from encoded JSON")
        var oldObject = object
        oldObject.removeValue(forKey: "rule")
        oldObject.removeValue(forKey: "isUnlimited")
        let decoded = try JSONDecoder().decode(LedgerRecurringPlan.self,
                                                from: JSONSerialization.data(withJSONObject: oldObject))
        check(decoded.id == legacy.id && decoded.startAt == legacy.startAt
              && decoded.createdAt == legacy.createdAt && decoded.pendingOccurrenceID == legacy.pendingOccurrenceID,
              "old plan decode preserves identifiers and date values")
        try LedgerRecurringDomain.validateGraph([decoded], context: context())

        var explicitTwoDay = draft(start: start, count: 3)
        explicitTwoDay.rule = .daily(everyDays: 2)
        let everyOtherDay = try LedgerRecurringDomain.makePlan(from: explicitTwoDay, context: context(),
                                                                existingPlans: [], now: start)
        check(everyOtherDay.intervalDays == 2 && everyOtherDay.effectiveRule == .daily(everyDays: 2),
              "new explicit daily rule supports a two-day interval")
        check(everyOtherDay.nextDueAt == start,
              "daily two-day rule includes its configured start date")
        let everyOtherDayPosted = try post(everyOtherDay, at: start)
        check(everyOtherDayPosted.plans[0].nextDueAt == start.addingTimeInterval(2 * 86_400),
              "daily two-day rule advances on the local calendar cadence")

        var ambiguousOld = draft(start: start, count: 2)
        ambiguousOld.intervalDays = 2
        _ = try expectError("legacy nil rule with interval two remains invalid") {
            _ = try LedgerRecurringDomain.makePlan(from: ambiguousOld, context: context(),
                                                    existingPlans: [], now: start)
        }
        print("PASS: nil-field legacy compatibility and explicit daily intervals")
    }

    static func testWeeklyRulesAndCivilWeekAnchors() throws {
        let start = date(2026, 12, 16, zone: utc) // Wednesday
        var mondayOnly = draft(start: start, count: 2)
        mondayOnly.rule = .weekly(everyWeeks: 1, isoWeekdays: [1])
        let weekly = try LedgerRecurringDomain.makePlan(from: mondayOnly, context: context(),
                                                        existingPlans: [], now: date(2026, 11, 1, zone: utc))
        check(weekly.nextDueAt == date(2026, 12, 21, zone: utc),
              "weekly first date is the next selected ISO Monday")
        let first = try post(weekly, at: date(2026, 12, 21, zone: utc))
        check(first.plans[0].nextDueAt == date(2026, 12, 28, zone: utc),
              "weekly interval advances one anchored civil week")

        var everyOtherWeek = draft(start: start, count: 3)
        everyOtherWeek.rule = .weekly(everyWeeks: 2, isoWeekdays: [1, 5])
        let biweekly = try LedgerRecurringDomain.makePlan(from: everyOtherWeek, context: context(),
                                                          existingPlans: [], now: date(2026, 11, 1, zone: utc))
        check(biweekly.nextDueAt == date(2026, 12, 18, zone: utc),
              "two-week Monday-Friday rule includes Friday in its anchor week")
        let biweeklyFirst = try post(biweekly, at: date(2026, 12, 18, zone: utc))
        check(biweeklyFirst.plans[0].nextDueAt == date(2026, 12, 28, zone: utc),
              "two-week cadence skips the intervening week and selects Monday")

        let apia = "Pacific/Apia"
        var apiaMondayDraft = draft(start: date(2011, 12, 26, zone: apia), count: 3, zone: apia)
        apiaMondayDraft.rule = .weekly(everyWeeks: 1, isoWeekdays: [1])
        let apiaMonday = try LedgerRecurringDomain.makePlan(from: apiaMondayDraft, context: context(),
                                                            existingPlans: [], now: date(2011, 12, 1, zone: apia))
        let apiaCalendar = try LedgerRecurringDomain.calendar(timeZoneIdentifier: apia)
        check(localYMD(apiaMonday.nextDueAt!, calendar: apiaCalendar) == [2011, 12, 26],
              "Apia weekly Monday starts on its selected local civil day")
        let apiaMondayPosted = try post(apiaMonday, at: date(2011, 12, 26, zone: apia))
        check(localYMD(apiaMondayPosted.plans[0].nextDueAt!, calendar: apiaCalendar) == [2012, 1, 2],
              "Apia skipped date does not turn consecutive Mondays into different weekly phases")

        var apiaBiweeklyDraft = draft(start: date(2011, 12, 26, zone: apia), count: 2, zone: apia)
        apiaBiweeklyDraft.rule = .weekly(everyWeeks: 2, isoWeekdays: [1])
        let apiaBiweekly = try LedgerRecurringDomain.makePlan(from: apiaBiweeklyDraft, context: context(),
                                                              existingPlans: [], now: date(2011, 12, 1, zone: apia))
        let apiaBiweeklyPosted = try post(apiaBiweekly, at: date(2011, 12, 26, zone: apia))
        check(localYMD(apiaBiweeklyPosted.plans[0].nextDueAt!, calendar: apiaCalendar) == [2012, 1, 9],
              "Apia two-week cadence remains anchored across the skipped Friday")

        var sundayDraft = draft(start: date(2011, 12, 25, zone: apia), count: 2, zone: apia)
        sundayDraft.rule = .weekly(everyWeeks: 1, isoWeekdays: [7])
        let sunday = try LedgerRecurringDomain.makePlan(from: sundayDraft, context: context(),
                                                        existingPlans: [], now: date(2011, 12, 1, zone: apia))
        let sundayPosted = try post(sunday, at: date(2011, 12, 25, zone: apia))
        check(localYMD(sundayPosted.plans[0].nextDueAt!, calendar: apiaCalendar) == [2012, 1, 1],
              "Apia Sunday cadence remains correct across the year/week boundary")

        let la = "America/Los_Angeles"
        var dstDraft = draft(start: date(2026, 3, 6, zone: la), count: 2, zone: la)
        dstDraft.rule = .weekly(everyWeeks: 1, isoWeekdays: [1])
        let dst = try LedgerRecurringDomain.makePlan(from: dstDraft, context: context(),
                                                      existingPlans: [], now: date(2026, 2, 1, zone: la))
        let laCalendar = try LedgerRecurringDomain.calendar(timeZoneIdentifier: la)
        let dstPosted = try post(dst, at: date(2026, 3, 9, zone: la))
        check(localYMD(dst.nextDueAt!, calendar: laCalendar) == [2026, 3, 9]
              && localYMD(dstPosted.plans[0].nextDueAt!, calendar: laCalendar) == [2026, 3, 16],
              "weekly cadence uses civil dates through a spring daylight-saving transition")
        print("PASS: ISO weekday rules, interval anchoring, Apia skipped date, and DST")
    }

    static func testMonthlyRulesAndEndDate() throws {
        let start = date(2026, 12, 16, zone: utc)
        var monthlyDraft = draft(start: start, count: 4)
        monthlyDraft.rule = .monthly(everyMonths: 1, monthDays: [15, 31], includesLastDay: true)
        let monthly = try LedgerRecurringDomain.makePlan(from: monthlyDraft, context: context(),
                                                          existingPlans: [], now: date(2026, 11, 1, zone: utc))
        check(monthly.nextDueAt == date(2026, 12, 31, zone: utc),
              "monthly day 15/31/last begins on December 31")
        let decPost = try post(monthly, at: date(2026, 12, 31, zone: utc))
        check(decPost.plans[0].nextDueAt == date(2027, 1, 15, zone: utc),
              "monthly rule returns the first configured date in January")
        let janPost = try post(decPost.plans[0], at: date(2027, 1, 15, zone: utc))
        check(janPost.plans[0].nextDueAt == date(2027, 1, 31, zone: utc),
              "monthly dates can produce two occurrences in one month")
        let jan31Post = try post(janPost.plans[0], at: date(2027, 1, 31, zone: utc))
        check(jan31Post.plans[0].nextDueAt == date(2027, 2, 15, zone: utc),
              "monthly cadence skips nonexistent February 31 without clamping")

        var lastDayDraft = draft(start: date(2027, 1, 31, zone: utc), count: 3)
        lastDayDraft.rule = .monthly(everyMonths: 1, monthDays: [31], includesLastDay: true)
        let lastDay = try LedgerRecurringDomain.makePlan(from: lastDayDraft, context: context(),
                                                          existingPlans: [], now: date(2026, 12, 1, zone: utc))
        let feb28 = try post(lastDay, at: date(2027, 1, 31, zone: utc))
        check(feb28.plans[0].nextDueAt == date(2027, 2, 28, zone: utc),
              "explicit last-day option includes February 28")
        let mar31 = try post(feb28.plans[0], at: date(2027, 2, 28, zone: utc))
        check(mar31.plans[0].nextDueAt == date(2027, 3, 31, zone: utc),
              "31st cadence resumes the selected day after a short month")

        var leapDraft = draft(start: date(2028, 2, 1, zone: utc), count: 2)
        leapDraft.rule = .monthly(everyMonths: 1, monthDays: [31], includesLastDay: true)
        let leap = try LedgerRecurringDomain.makePlan(from: leapDraft, context: context(),
                                                       existingPlans: [], now: date(2028, 1, 1, zone: utc))
        check(leap.nextDueAt == date(2028, 2, 29, zone: utc),
              "explicit last-day option resolves to February 29 in a leap year")

        var sourceShortMonthDraft = draft(start: date(2027, 2, 16, zone: utc), count: 0)
        sourceShortMonthDraft.rule = .monthly(everyMonths: 1, monthDays: [31], includesLastDay: false)
        sourceShortMonthDraft.isUnlimited = true
        let sourceShortMonth = try LedgerRecurringDomain.makePlan(from: sourceShortMonthDraft, context: context(),
            existingPlans: [], now: date(2026, 11, 1, zone: utc))
        check(sourceShortMonth.nextDueAt == date(2027, 3, 31, zone: utc),
              "source-confirmed day 31 skips February when last-day is not selected")
        sourceShortMonthDraft.rule = .monthly(everyMonths: 1, monthDays: [31], includesLastDay: true)
        let sourceWithLastDay = try LedgerRecurringDomain.makePlan(from: sourceShortMonthDraft, context: context(),
            existingPlans: [], now: date(2026, 11, 1, zone: utc))
        check(sourceWithLastDay.nextDueAt == date(2027, 2, 28, zone: utc),
              "source-confirmed last-day selection adds February 28 explicitly")

        var noMatchDraft = draft(start: date(2026, 12, 14, zone: utc),
                                 endDate: date(2026, 12, 16, zone: utc), count: 2)
        noMatchDraft.rule = .weekly(everyWeeks: 1, isoWeekdays: [7])
        let noMatch = try LedgerRecurringDomain.makePlan(from: noMatchDraft, context: context(),
                                                          existingPlans: [], now: date(2026, 11, 1, zone: utc))
        check(noMatch.nextDueAt == nil && noMatch.pendingOccurrenceID == nil && noMatch.isFinished,
              "finite schedule ending before its first selected date is valid and finished")
        print("PASS: monthly days, skipped short-month dates, leap February, and inclusive end date")
    }

    static func testUnlimitedAndHorizon() throws {
        var unlimitedDraft = draft(start: date(2026, 12, 16, zone: utc),
                                   endDate: date(2027, 1, 15, zone: utc), count: 0)
        unlimitedDraft.rule = .monthly(everyMonths: 1, monthDays: [15, 31], includesLastDay: true)
        unlimitedDraft.isUnlimited = true
        let plan = try LedgerRecurringDomain.makePlan(from: unlimitedDraft, context: context(),
                                                       existingPlans: [], now: date(2026, 11, 1, zone: utc))
        check(plan.executionLimit == nil && plan.remainingLimit == nil && plan.isUnlimited == true,
              "unlimited plan exposes nil limits rather than a numeric count")
        check(plan.nextDueAt == date(2026, 12, 31, zone: utc),
              "unlimited monthly plan selects its first occurrence")
        let first = try post(plan, at: date(2027, 1, 1, zone: utc))
        check(first.plans[0].nextDueAt == date(2027, 1, 15, zone: utc)
              && first.plans[0].remainingLimit == nil,
              "manual post preserves unlimited semantics and advances to next selected day")
        let second = try post(first.plans[0], at: date(2027, 1, 15, zone: utc))
        check(second.plans[0].nextDueAt == nil && second.plans[0].pendingOccurrenceID == nil
              && second.plans[0].isFinished && second.plans[0].remainingLimit == nil,
              "inclusive end date finishes an unlimited plan without fabricating a remaining count")

        var lastDateDraft = draft(start: date(2100, 12, 31, zone: utc), count: 0)
        lastDateDraft.isUnlimited = true
        let lastDatePlan = try LedgerRecurringDomain.makePlan(from: lastDateDraft, context: context(),
                                                               existingPlans: [], now: date(2100, 12, 1, zone: utc))
        let lastDatePost = try post(lastDatePlan, at: date(2100, 12, 31, zone: utc))
        check(lastDatePost.occurrence != nil && lastDatePost.plans[0].nextDueAt == nil
              && lastDatePost.plans[0].isFinished,
              "unlimited plan can post its last supported calendar date and then finish")
        _ = try expectError("finite plan requiring a date past the supported horizon") {
            _ = try make(start: date(2100, 12, 31, zone: utc), now: date(2100, 12, 1, zone: utc), count: 2)
        }
        let finiteEnd = try make(start: date(2100, 12, 31, zone: utc),
                                 now: date(2100, 12, 1, zone: utc), count: 2,
                                 endDate: date(2100, 12, 31, zone: utc))
        let finiteLastPost = try post(finiteEnd, at: date(2100, 12, 31, zone: utc))
        check(finiteLastPost.occurrence != nil && finiteLastPost.plans[0].isFinished
              && finiteLastPost.plans[0].remainingCount == 1,
              "inclusive end date lets a finite plan finish at the horizon with unused count")
        print("PASS: unlimited semantics, inclusive end, and supported calendar horizon")
    }

    static func testReplaceUnexecutedPlanAndTokenRotation() throws {
        let start = date(2026, 12, 16, zone: utc)
        let original = try make(start: start, now: date(2026, 11, 1, zone: utc), count: 4)
        let originalToken = original.pendingOccurrenceID!
        let createdAt = original.createdAt

        var explicitEquivalent = draft(from: original)
        explicitEquivalent.rule = .daily(everyDays: 1)
        explicitEquivalent.isUnlimited = false
        let equivalentPlan = try LedgerRecurringDomain.replaceUnexecutedPlan(
            planID: original.id, draft: explicitEquivalent, plans: [original], context: context(),
            now: date(2026, 11, 1, zone: utc)
        )[0]
        check(equivalentPlan.pendingOccurrenceID == originalToken,
              "nil legacy daily rule and explicit daily-one rule keep the same semantic confirmation token")

        var weekly = draft(start: start, count: 4, name: "每周预算", amount: 200)
        weekly.id = original.id
        weekly.rule = .weekly(everyWeeks: 1, isoWeekdays: [1, 5])
        weekly.note = "通勤"
        let weeklyPlan = try LedgerRecurringDomain.replaceUnexecutedPlan(
            planID: original.id, draft: weekly, plans: [equivalentPlan], context: context(),
            now: date(2026, 11, 2, zone: utc)
        )[0]
        check(weeklyPlan.id == original.id && weeklyPlan.createdAt == createdAt
              && weeklyPlan.updatedAt == date(2026, 11, 2, zone: utc),
              "full edit preserves stable plan identity and original creation time")
        check(weeklyPlan.name == "每周预算" && weeklyPlan.amountMinor == 200 && weeklyPlan.note == "通勤"
              && weeklyPlan.effectiveRule == .weekly(everyWeeks: 1, isoWeekdays: [1, 5]),
              "unexecuted edit persists all supplied semantic fields")
        check(weeklyPlan.pendingOccurrenceID != originalToken && weeklyPlan.nextDueAt == date(2026, 12, 18, zone: utc),
              "editing schedule rotates confirmation token and recalculates next date")
        _ = try expectError("old occurrence confirmation rejected after edit") {
            _ = try LedgerRecurringDomain.postNext(planID: original.id, capturedOccurrenceID: originalToken,
                                                    plans: [weeklyPlan], context: context(),
                                                    now: date(2026, 12, 18, zone: utc))
        }

        var monthly = draft(start: start, endDate: date(2027, 1, 15, zone: utc), count: 0,
                            name: "月度计划", amount: 300)
        monthly.id = original.id
        monthly.rule = .monthly(everyMonths: 1, monthDays: [15, 31], includesLastDay: true)
        monthly.isUnlimited = true
        monthly.note = "已确认"
        let monthlyPlan = try LedgerRecurringDomain.replaceUnexecutedPlan(
            planID: original.id, draft: monthly, plans: [weeklyPlan], context: context(),
            now: date(2026, 11, 3, zone: utc)
        )[0]
        check(monthlyPlan.effectiveRule == .monthly(everyMonths: 1, monthDays: [15, 31], includesLastDay: true)
              && monthlyPlan.executionLimit == nil && monthlyPlan.nextDueAt == date(2026, 12, 31, zone: utc),
              "edit supports monthly rule and unlimited end-bound plan")
        check(monthlyPlan.pendingOccurrenceID != weeklyPlan.pendingOccurrenceID,
              "changing rule, amount, note, or limit invalidates captured occurrence token")

        var sameDraft = draft(from: monthlyPlan)
        let sameToken = monthlyPlan.pendingOccurrenceID
        let sameMeaning = try LedgerRecurringDomain.replaceUnexecutedPlan(
            planID: original.id, draft: sameDraft, plans: [monthlyPlan], context: context(),
            now: date(2026, 11, 4, zone: utc)
        )[0]
        check(sameMeaning.pendingOccurrenceID == sameToken && sameMeaning.semanticRevision == monthlyPlan.semanticRevision,
              "semantically unchanged edit preserves confirmation token")
        sameDraft.rule = nil
        sameDraft.intervalDays = 1
        sameDraft.isUnlimited = false
        sameDraft.totalOccurrences = 0
        _ = try expectError("invalid finite count cannot be silently treated as unlimited") {
            _ = try LedgerRecurringDomain.replaceUnexecutedPlan(
                planID: original.id, draft: sameDraft, plans: [sameMeaning], context: context(),
                now: date(2026, 11, 5, zone: utc)
            )
        }

        let posted = try post(monthlyPlan, at: date(2026, 12, 31, zone: utc))
        var afterExecutionDraft = draft(from: posted.plans[0])
        afterExecutionDraft.amountMinor += 1
        _ = try expectError("edit after execution remains blocked") {
            _ = try LedgerRecurringDomain.replaceUnexecutedPlan(
                planID: original.id, draft: afterExecutionDraft, plans: posted.plans, context: context(),
                now: date(2027, 1, 1, zone: utc)
            )
        }
        check(original.amountMinor == 100 && original.note.isEmpty && original.pendingOccurrenceID == originalToken,
              "failed and successful candidate edits never mutate the original value")
        print("PASS: weekly/monthly/unlimited replacement, stable identity, and stale-token invalidation")
    }

    static func testInvalidRules() throws {
        let start = date(2026, 12, 16, zone: utc)
        let badRules: [LedgerRecurringRule] = [
            .daily(everyDays: 0), .daily(everyDays: 366),
            .weekly(everyWeeks: 0, isoWeekdays: [1]), .weekly(everyWeeks: 1, isoWeekdays: []),
            .weekly(everyWeeks: 1, isoWeekdays: [1, 1]), .weekly(everyWeeks: 1, isoWeekdays: [5, 1]),
            .weekly(everyWeeks: 1, isoWeekdays: [8]), .monthly(everyMonths: 0, monthDays: [15], includesLastDay: false),
            .monthly(everyMonths: 1, monthDays: [32], includesLastDay: false),
            .monthly(everyMonths: 1, monthDays: [31, 15], includesLastDay: true),
            .monthly(everyMonths: 1, monthDays: [], includesLastDay: false)
        ]
        for rule in badRules {
            var candidate = draft(start: start, count: 2)
            candidate.rule = rule
            _ = try expectError("noncanonical rule \(rule)") {
                _ = try LedgerRecurringDomain.makePlan(from: candidate, context: context(),
                                                        existingPlans: [], now: start)
            }
        }
        var badUnlimited = draft(start: start, count: 1)
        badUnlimited.isUnlimited = true
        _ = try expectError("unlimited stores zero finite count") {
            _ = try LedgerRecurringDomain.makePlan(from: badUnlimited, context: context(),
                                                    existingPlans: [], now: start)
        }
        var badFiniteFalse = draft(start: start, count: 0)
        badFiniteFalse.isUnlimited = false
        _ = try expectError("false unlimited flag still requires valid finite count") {
            _ = try LedgerRecurringDomain.makePlan(from: badFiniteFalse, context: context(),
                                                    existingPlans: [], now: start)
        }
        print("PASS: invalid intervals, noncanonical weekdays/monthdays, and count-mode mismatch")
    }

    static func testGraphAndUnlimitedHistory() throws {
        let start = date(2000, 1, 1, zone: utc)
        var unlimitedDraft = draft(start: start, count: 0)
        unlimitedDraft.isUnlimited = true
        let base = try LedgerRecurringDomain.makePlan(from: unlimitedDraft, context: context(),
                                                       existingPlans: [], now: start)
        let calendar = try LedgerRecurringDomain.calendar(timeZoneIdentifier: utc)
        var history: [LedgerRecurringOccurrence] = []
        history.reserveCapacity(10_001)
        var due = start
        for index in 1...10_001 {
            let key = LedgerRecurringDomain.dayKey(due, calendar: calendar)
            history.append(LedgerRecurringOccurrence(
                id: LedgerRecurringDomain.identity(planID: base.id, dayKey: key),
                sequence: index, scheduledAt: due, scheduledDayKey: key, postedAt: due,
                entryID: LedgerRecurringDomain.identity(planID: base.id, dayKey: key, entry: true)
            ))
            due = calendar.date(byAdding: .day, value: 1, to: due)!
        }
        var longHistory = base
        longHistory.occurrences = history
        longHistory.updatedAt = history.last!.postedAt
        longHistory.nextDueAt = due
        longHistory.pendingOccurrenceID = LedgerRecurringDomain.identity(planID: base.id, dayKey: LedgerRecurringDomain.dayKey(due, calendar: calendar))
        try LedgerRecurringDomain.validateGraph([longHistory], context: context())
        check(longHistory.completedCount == 10_001 && longHistory.executionLimit == nil
              && longHistory.remainingLimit == nil && !longHistory.isFinished,
              "unlimited graph accepts more than the finite product count cap")
        let posted = try post(longHistory, at: due)
        check(posted.occurrence?.sequence == 10_002 && posted.plans[0].completedCount == 10_002,
              "manual unlimited post continues past the finite count cap")

        var wrongWeek = base
        wrongWeek.rule = .weekly(everyWeeks: 2, isoWeekdays: [1])
        wrongWeek.intervalDays = 1
        wrongWeek.nextDueAt = start
        wrongWeek.pendingOccurrenceID = UUID()
        _ = try expectError("graph rejects a noncanonical weekly next date") {
            try LedgerRecurringDomain.validateGraph([wrongWeek], context: context())
        }
        var duplicatedGlobalToken = base
        duplicatedGlobalToken.id = UUID()
        duplicatedGlobalToken.pendingOccurrenceID = base.pendingOccurrenceID
        _ = try expectError("graph rejects duplicate pending token across plans") {
            try LedgerRecurringDomain.validateGraph([base, duplicatedGlobalToken], context: context())
        }
        print("PASS: graph canonicality, cross-plan token uniqueness, and unlimited history")
    }

    static func post(_ plan: LedgerRecurringPlan, at date: Date) throws -> LedgerRecurringPostResult {
        guard let token = plan.pendingOccurrenceID else { throw Failure(description: "missing pending token") }
        return try LedgerRecurringDomain.postNext(planID: plan.id, capturedOccurrenceID: token, capturedRevision: plan.semanticRevision,
                                                   plans: [plan], context: context(), now: date)
    }

    static func make(start: Date, now: Date, count: Int, endDate: Date? = nil,
                     zone: String = utc) throws -> LedgerRecurringPlan {
        try LedgerRecurringDomain.makePlan(from: draft(start: start, endDate: endDate, count: count, zone: zone),
                                           context: context(), existingPlans: [], now: now)
    }

    static func draft(start: Date, endDate: Date? = nil, count: Int,
                      name: String = "GA 测试周期", amount: Int64 = 100,
                      zone: String = utc) -> LedgerRecurringPlanDraft {
        LedgerRecurringPlanDraft(bookID: bookID, name: name, accountID: accountID,
            categoryID: categoryID, amountMinor: amount, startAt: start, endDate: endDate,
            totalOccurrences: count, timeZoneIdentifier: zone)
    }

    static func draft(from plan: LedgerRecurringPlan) -> LedgerRecurringPlanDraft {
        LedgerRecurringPlanDraft(id: plan.id, bookID: plan.bookID, name: plan.name,
            accountID: plan.accountID, categoryID: plan.categoryID, amountMinor: plan.amountMinor,
            note: plan.note, startAt: plan.startAt, endDate: plan.endDate,
            intervalDays: plan.intervalDays, totalOccurrences: plan.totalOccurrences,
            timeZoneIdentifier: plan.timeZoneIdentifier, rule: plan.rule, isUnlimited: plan.isUnlimited)
    }

    static func context() -> LedgerRecurringContext {
        LedgerRecurringContext(activeBookID: bookID, bookIDs: [bookID],
            accounts: [LedgerRecurringAccountSnapshot(id: accountID, bookID: bookID, kind: .cash,
                currencyCode: "CNY", isSharedAcrossBooks: false, isAvailableForRecords: true)],
            categories: [LedgerRecurringCategorySnapshot(id: categoryID, bookID: bookID,
                kind: .expense, isArchived: false)])
    }

    static func date(_ year: Int, _ month: Int, _ day: Int, zone: String) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    static func localYMD(_ date: Date, calendar: Calendar) -> [Int] {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return [c.year!, c.month!, c.day!]
    }

    static func check(_ condition: @autoclosure () -> Bool, _ label: String) {
        assertions += 1
        guard condition() else {
            fputs("FAIL: \(label)\n", stderr)
            exit(1)
        }
    }

    static func expectError(_ label: String, operation: () throws -> Void) throws {
        do {
            try operation()
            assertions += 1
            fputs("FAIL: \(label) did not throw\n", stderr)
            exit(1)
        } catch is Failure {
            throw Failure(description: "internal test failure in \(label)")
        } catch {
            assertions += 1
        }
    }
}

struct Failure: Error { var description: String }
