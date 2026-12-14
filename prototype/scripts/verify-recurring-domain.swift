import Foundation

@main
struct VerifyRecurringDomain {
    static var assertionCount = 0
    static let bookID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    static let otherBookID = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
    static let accountID = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!
    static let categoryID = UUID(uuidString: "00000000-0000-0000-0000-000000000004")!
    static let utc = "Etc/UTC"

    static func main() throws {
        try testSourceSampleAndDatePrecision()
        try testPauseResumeAndEdit()
        try testManualPostAndIdempotence()
        try testFailedPostDoesNotConsumeOccurrence()
        try testEndDateAndFinishedCount()
        try testTimeZonesAndDST()
        try testInvalidInputsAndBounds()
        try testGraphValidation()
        print("PASS: \(assertionCount) assertions across 8 recurring domain groups")
    }

    static func testSourceSampleAndDatePrecision() throws {
        let start = zonedDate(2026, 12, 16, 0, 30, zone: "America/Los_Angeles")
        let now = zonedDate(2026, 11, 16, 0, 30, zone: "America/Los_Angeles")
            .addingTimeInterval(0.789)
        let plan = try create(startAt: start.addingTimeInterval(0.456), now: now, count: 2,
                              name: " 实验周期FV-20261116 ", zone: "America/Los_Angeles")
        check(plan.name == "实验周期FV-20261116", "trim plan name")
        check(plan.kind == .expense && plan.amountMinor == 100, "only source-confirmed ordinary expense shape")
        check(plan.intervalDays == 1 && plan.totalOccurrences == 2 && plan.remainingCount == 2,
              "FL/FV sample is daily with two remaining")
        let laCalendar = try LedgerRecurringDomain.calendar(timeZoneIdentifier: "America/Los_Angeles")
        check(plan.startAt == laCalendar.startOfDay(for: start) && plan.nextDueAt == plan.startAt,
              "23:xx selected date canonicalizes to the saved timezone's date-only boundary")
        check(plan.createdAt == floorDate(now) && plan.updatedAt == floorDate(now),
              "fractional create timestamps normalize to ISO8601 persistence precision")
        check(plan.occurrences.isEmpty && plan.pendingOccurrenceID != nil,
              "creating a schedule creates no occurrence and reserves no ledger entry")
        check(plan.remainingCount == 2 && !plan.isPaused && !plan.isFinished,
              "initial plan is active with source-confirmed remaining count")
        check(plan.timeZoneIdentifier == "America/Los_Angeles", "creation timezone is retained")
        try LedgerRecurringDomain.validateGraph([plan], context: context())
        print("PASS: FL/FV sample shape, no automatic occurrence, and fractional date normalization")
    }

    static func testPauseResumeAndEdit() throws {
        let now = zonedDate(2026, 11, 16, 8, 0, zone: utc)
        let plan = try create(startAt: zonedDate(2026, 12, 16, 0, 30, zone: utc), now: now,
                              count: 2, name: "实验周期", zone: utc)
        let original = plan
        let paused = try LedgerRecurringDomain.pause(
            planID: plan.id, plans: [plan], context: context(), now: now.addingTimeInterval(10)
        )[0]
        check(paused.isPaused, "pause updates pause state")
        check(paused.nextDueAt == original.nextDueAt && paused.pendingOccurrenceID == original.pendingOccurrenceID,
              "pause leaves next due and captured occurrence unchanged")
        check(paused.remainingCount == original.remainingCount && paused.occurrences == original.occurrences,
              "pause does not consume a count or create a posting")

        let resumed = try LedgerRecurringDomain.resume(
            planID: plan.id, plans: [paused], context: context(), now: now.addingTimeInterval(20)
        )[0]
        check(!resumed.isPaused, "resume clears pause state")
        check(resumed.nextDueAt == original.nextDueAt && resumed.pendingOccurrenceID == original.pendingOccurrenceID,
              "resume preserves the original next due and occurrence token")
        check(resumed.remainingCount == 2, "resume keeps count")

        let edited = try LedgerRecurringDomain.editUnexecutedPlan(
            planID: plan.id, name: "  修改后的周期 ", amountMinor: 200, plans: [resumed],
            context: context(), now: now.addingTimeInterval(30.789)
        )[0]
        check(edited.id == original.id && edited.createdAt == original.createdAt,
              "edit preserves plan identity and creation time")
        check(edited.name == "修改后的周期" && edited.amountMinor == 200,
              "unexecuted plan edit saves the tested name and amount fields")
        check(edited.nextDueAt == original.nextDueAt && edited.pendingOccurrenceID == original.pendingOccurrenceID && edited.semanticRevision == original.semanticRevision + 1,
              "edit preserves due date but increments the confirmation revision")
        let oldToken = try unwrap(original.pendingOccurrenceID, "pre-edit token")
        _ = try expectError("confirmation token captured before edit", matching: { if case .staleOccurrence = $0 { return true }; return false }) {
            _ = try LedgerRecurringDomain.postNext(
                planID: plan.id, capturedOccurrenceID: oldToken, plans: [edited], context: context(),
                now: zonedDate(2026, 12, 16, 0, 1, zone: utc)
            )
        }
        let newToken = try unwrap(edited.pendingOccurrenceID, "post-edit token")
        let postedEdited = try LedgerRecurringDomain.postNext(
            planID: plan.id, capturedOccurrenceID: newToken, capturedRevision: edited.semanticRevision, plans: [edited], context: context(),
            now: zonedDate(2026, 12, 16, 0, 1, zone: utc)
        )
        check(postedEdited.occurrence?.id == newToken && postedEdited.plans[0].amountMinor == 200,
              "only the refreshed confirmation can execute the edited amount")
        check(edited.updatedAt == floorDate(now.addingTimeInterval(30.789)), "edit update time uses persisted precision")
        check(plan == original, "pause, resume, and edit return candidates without mutating input")
        print("PASS: pause/resume preserve schedule; edit invalidates stale confirmation")
    }

    static func testManualPostAndIdempotence() throws {
        let now = zonedDate(2026, 12, 16, 0, 30, zone: utc)
        let plan = try create(startAt: now, now: now.addingTimeInterval(-86_400), count: 3, zone: utc)
        let token = try unwrap(plan.pendingOccurrenceID, "initial occurrence token")

        let beforeDue = try expectError("not due", matching: { if case .notDue = $0 { return true }; return false }) {
            _ = try LedgerRecurringDomain.postNext(
                planID: plan.id, capturedOccurrenceID: token, plans: [plan], context: context(),
                now: now.addingTimeInterval(-86_400)
            )
        }
        check(beforeDue != nil && plan.occurrences.isEmpty && plan.remainingCount == 3,
              "not-due request does not create a posting or consume count")

        let expectedEntryID = LedgerRecurringDomain.identity(planID: plan.id, dayKey: "20261216", entry: true)
        let expectedNextToken = LedgerRecurringDomain.identity(planID: plan.id, dayKey: "20261217")
        let justAfterMidnight = try LedgerRecurringDomain.postNext(
            planID: plan.id, capturedOccurrenceID: token, plans: [plan], context: context(),
            now: zonedDate(2026, 12, 16, 0, 1, zone: utc)
        )
        check(justAfterMidnight.occurrence?.scheduledAt == plan.startAt
              && justAfterMidnight.occurrence?.postedAt == zonedDate(2026, 12, 16, 0, 1, zone: utc),
              "date-only schedule is due at 00:01 on its local start date")
        check(justAfterMidnight.occurrence?.entryID == expectedEntryID,
              "deterministically derived generated row identity is preserved for strict transition revalidation")
        check(justAfterMidnight.plans[0].pendingOccurrenceID == expectedNextToken,
              "deterministically derived next confirmation token is preserved for deterministic revalidation")
        _ = try expectError("reused occurrence token is rejected", matching: {
            if case .duplicateIdentifier("执行记录") = $0 { return true }; return false
        }) {
            var forged = justAfterMidnight.plans
            forged[0].pendingOccurrenceID = token
            try LedgerRecurringDomain.validateGraph(forged, context: context())
        }
        let two = try LedgerRecurringDomain.postNext(planID: plan.id, capturedOccurrenceID: expectedNextToken,
            plans: justAfterMidnight.plans, context: context(), now: zonedDate(2026, 12, 17, 0, 1, zone: utc))
        _ = try expectError("reused generated entry identity is rejected", matching: {
            if case .duplicateIdentifier("周期流水") = $0 { return true }; return false
        }) {
            var forged = two.plans
            forged[0].occurrences[1].entryID = expectedEntryID
            try LedgerRecurringDomain.validateGraph(forged, context: context())
        }

        let latePostTime = now.addingTimeInterval(3 * 86_400 + 60.789)
        let posted = try LedgerRecurringDomain.postNext(
            planID: plan.id, capturedOccurrenceID: token, plans: [plan], context: context(), now: latePostTime
        )
        let occurrence = try unwrap(posted.occurrence, "posted occurrence")
        check(!posted.wasIdempotentNoOp && posted.plans[0].occurrences.count == 1,
              "one manual request creates one occurrence")
        check(occurrence.id == token && occurrence.sequence == 1 && occurrence.scheduledAt == plan.startAt,
              "posting retains captured identity and scheduled date")
        check(occurrence.postedAt == floorDate(latePostTime) && occurrence.entryID != plan.id,
              "posting timestamp is normalized and returns a stable candidate entry ID")
        check(posted.plans[0].remainingCount == 2, "successful candidate decrements remaining count once")
        check(posted.plans[0].nextDueAt == plan.startAt.addingTimeInterval(86_400),
              "next date advances from scheduled date rather than late manual posting time")

        let retry = try LedgerRecurringDomain.postNext(
            planID: plan.id, capturedOccurrenceID: token, plans: posted.plans, context: context(),
            now: latePostTime.addingTimeInterval(1)
        )
        check(retry.wasIdempotentNoOp && retry.occurrence == occurrence,
              "retry of a posted occurrence is an explicit idempotent no-op")
        check(retry.plans == posted.plans && retry.plans[0].remainingCount == 2,
              "idempotent retry changes neither plan nor count")

        let secondToken = try unwrap(posted.plans[0].pendingOccurrenceID, "second occurrence token")
        let second = try LedgerRecurringDomain.postNext(
            planID: plan.id, capturedOccurrenceID: secondToken, plans: posted.plans,
            context: context(), now: latePostTime
        )
        check(!second.wasIdempotentNoOp && second.plans[0].occurrences.count == 2,
              "late catch-up still requires a second explicit call")
        check(second.plans[0].occurrences[1].scheduledAt == plan.startAt.addingTimeInterval(86_400),
              "second manual action processes the next oldest due date")
        check(second.plans[0].remainingCount == 1 && second.plans[0].nextDueAt == plan.startAt.addingTimeInterval(2 * 86_400),
              "one call advances exactly one scheduled occurrence")
        let thirdToken = try unwrap(second.plans[0].pendingOccurrenceID, "third occurrence token")
        let third = try LedgerRecurringDomain.postNext(
            planID: plan.id, capturedOccurrenceID: thirdToken, plans: second.plans,
            context: context(), now: latePostTime
        )
        check(third.plans[0].remainingCount == 0 && third.plans[0].isFinished
              && third.plans[0].nextDueAt == nil && third.plans[0].pendingOccurrenceID == nil,
              "finite plan clears due token only after the final successful occurrence")
        print("PASS: manual single occurrence, late one-by-one processing, and duplicate idempotency")
    }

    static func testFailedPostDoesNotConsumeOccurrence() throws {
        let due = zonedDate(2026, 12, 16, 0, 30, zone: utc)
        let plan = try create(startAt: due, now: due.addingTimeInterval(-86_400), count: 2, zone: utc)
        let token = try unwrap(plan.pendingOccurrenceID, "occurrence token")
        let paused = try LedgerRecurringDomain.pause(
            planID: plan.id, plans: [plan], context: context(), now: due.addingTimeInterval(-3_600)
        )
        let pausedSnapshot = paused
        _ = try expectError("paused plan", matching: { if case .paused = $0 { return true }; return false }) {
            _ = try LedgerRecurringDomain.postNext(
                planID: plan.id, capturedOccurrenceID: token, plans: paused, context: context(), now: due
            )
        }
        check(paused == pausedSnapshot && paused[0].remainingCount == 2,
              "paused execution failure leaves source candidate and count unchanged")
        _ = try expectError("clock moved backward", matching: { if case .invalid = $0 { return true }; return false }) {
            _ = try LedgerRecurringDomain.resume(
                planID: plan.id, plans: paused, context: context(), now: due.addingTimeInterval(-7_200)
            )
        }
        check(paused == pausedSnapshot, "backward mutation time leaves paused candidate unchanged")

        let active = try LedgerRecurringDomain.resume(
            planID: plan.id, plans: paused, context: context(), now: due.addingTimeInterval(-1)
        )
        let before = active
        _ = try expectError("stale occurrence token", matching: { if case .staleOccurrence = $0 { return true }; return false }) {
            _ = try LedgerRecurringDomain.postNext(
                planID: plan.id, capturedOccurrenceID: UUID(), plans: active, context: context(), now: due
            )
        }
        check(active == before && active[0].remainingCount == 2,
              "stale token failure does not mutate arrays or decrement count")

        let crossBook = context(activeBookID: otherBookID, bookIDs: [bookID, otherBookID])
        _ = try expectError("wrong active book", matching: { if case .reference = $0 { return true }; return false }) {
            _ = try LedgerRecurringDomain.postNext(
                planID: plan.id, capturedOccurrenceID: token, plans: active, context: crossBook, now: due
            )
        }
        check(active[0].remainingCount == 2 && active[0].occurrences.isEmpty,
              "cross-book failure preserves the original plan")

        let englishError = try captureError {
            _ = try LedgerRecurringDomain.postNext(
                planID: plan.id, capturedOccurrenceID: token, plans: paused, context: context(), now: due
            )
        }
        check((englishError as? LocalizedError)?.errorDescription == "该周期已暂停，不能执行。",
              "domain errors expose a specific Chinese LocalizedError description")
        print("PASS: paused, stale, wrong-book and localized failures are non-mutating")
    }

    static func testEndDateAndFinishedCount() throws {
        let start = zonedDate(2026, 12, 16, 8, 0, zone: utc)
        let end = zonedDate(2026, 12, 17, 22, 0, zone: utc)
        let plan = try create(startAt: start, now: start.addingTimeInterval(-86_400), count: 4,
                              endDate: end, zone: utc)
        check(plan.endDate == zonedDate(2026, 12, 17, 0, 0, zone: utc), "end date canonicalizes to local day start")
        let firstToken = try unwrap(plan.pendingOccurrenceID, "first end-boundary occurrence")
        let first = try LedgerRecurringDomain.postNext(
            planID: plan.id, capturedOccurrenceID: firstToken, plans: [plan], context: context(), now: start
        )
        check(first.plans[0].nextDueAt == zonedDate(2026, 12, 17, 0, 0, zone: utc),
              "schedule includes the end date local day")
        let secondToken = try unwrap(first.plans[0].pendingOccurrenceID, "second end-boundary occurrence")
        let second = try LedgerRecurringDomain.postNext(
            planID: plan.id, capturedOccurrenceID: secondToken, plans: first.plans,
            context: context(), now: zonedDate(2026, 12, 17, 0, 1, zone: utc)
        )
        check(second.plans[0].nextDueAt == nil && second.plans[0].pendingOccurrenceID == nil,
              "plan stops after the inclusive end date")
        check(second.plans[0].remainingCount == 2 && second.plans[0].isFinished,
              "end boundary finishes the plan without falsely consuming unused count")

        _ = try expectError("end before start", matching: { if case .invalid = $0 { return true }; return false }) {
            _ = try create(startAt: start, now: start, count: 2,
                           endDate: zonedDate(2026, 12, 15, 0, 0, zone: utc), zone: utc)
        }
        _ = try expectError("start outside end day", matching: { if case .invalid = $0 { return true }; return false }) {
            _ = try create(startAt: zonedDate(2026, 12, 17, 8, 0, zone: utc), now: start,
                           count: 2, endDate: start, zone: utc)
        }
        print("PASS: inclusive date-only end boundary and remaining-count completion semantics")
    }

    static func testTimeZonesAndDST() throws {
        let laStart = zonedDate(2026, 3, 7, 0, 30, zone: "America/Los_Angeles")
        let laPlan = try create(startAt: laStart, now: zonedDate(2026, 3, 1, 0, 30, zone: "America/Los_Angeles"),
                                count: 3, zone: "America/Los_Angeles")
        let laNextDay = try advanceTwice(laPlan, postTimeOffset: 1)
        let laDates = [laPlan.startAt, laNextDay.plans[0].occurrences.last!.scheduledAt,
                       laNextDay.plans[0].nextDueAt!]
        let laCalendar = try LedgerRecurringDomain.calendar(timeZoneIdentifier: "America/Los_Angeles")
        check(laDates.map { localComponents($0, calendar: laCalendar) } == [
            [2026, 3, 7, 0, 0], [2026, 3, 8, 0, 0], [2026, 3, 9, 0, 0]
        ], "Los Angeles spring DST schedule preserves local date and wall-clock time")
        check(laDates[2].timeIntervalSince(laDates[1]) == 23 * 3_600,
              "daily recurrence uses local calendar day, not a fixed 24-hour duration")

        let fallStart = zonedDate(2026, 10, 31, 0, 30, zone: "America/Los_Angeles")
        let fallPlan = try create(startAt: fallStart,
                                  now: zonedDate(2026, 10, 1, 0, 30, zone: "America/Los_Angeles"),
                                  count: 3, zone: "America/Los_Angeles")
        let fallAdvance = try advanceTwice(fallPlan, postTimeOffset: 1)
        let fallDates = [fallPlan.startAt, fallAdvance.plans[0].occurrences.last!.scheduledAt,
                         fallAdvance.plans[0].nextDueAt!]
        check(fallDates.map { localComponents($0, calendar: laCalendar) } == [
            [2026, 10, 31, 0, 0], [2026, 11, 1, 0, 0], [2026, 11, 2, 0, 0]
        ], "Los Angeles fall DST schedule retains local wall-clock time")
        check(fallDates[2].timeIntervalSince(fallDates[1]) == 25 * 3_600,
              "fall DST recurrence is a local calendar day, not fixed duration")

        let tokyoStart = zonedDate(2026, 12, 30, 0, 30, zone: "Asia/Tokyo")
        let tokyoPlan = try create(startAt: tokyoStart,
                                   now: zonedDate(2026, 12, 1, 0, 30, zone: "Asia/Tokyo"),
                                   count: 3, zone: "Asia/Tokyo")
        let tokyoCalendar = try LedgerRecurringDomain.calendar(timeZoneIdentifier: "Asia/Tokyo")
        let tokyoSecond = try advanceTwice(tokyoPlan, postTimeOffset: 1)
        check(localComponents(tokyoSecond.plans[0].occurrences[1].scheduledAt, calendar: tokyoCalendar)
              == [2026, 12, 31, 0, 0], "second timezone advances by its own local day")
        check(localComponents(tokyoSecond.plans[0].nextDueAt!, calendar: tokyoCalendar)
              == [2027, 1, 1, 0, 0], "local daily schedule crosses the year boundary")

        let apiaStart = zonedDate(2011, 12, 29, 23, 45, zone: "Pacific/Apia")
        let apiaPlan = try create(startAt: apiaStart,
                                  now: zonedDate(2011, 12, 1, 12, 0, zone: "Pacific/Apia"),
                                  count: 3, zone: "Pacific/Apia")
        let apiaCalendar = try LedgerRecurringDomain.calendar(timeZoneIdentifier: "Pacific/Apia")
        check(apiaPlan.startAt == apiaCalendar.startOfDay(for: apiaStart),
              "extreme timezone date begins at the first valid instant of its local date")
        let apiaNext = try advanceTwice(apiaPlan, postTimeOffset: 60)
        check(apiaNext.plans[0].occurrences[1].scheduledAt > apiaNext.plans[0].occurrences[0].scheduledAt
              && apiaNext.plans[0].nextDueAt! > apiaNext.plans[0].occurrences[1].scheduledAt,
              "a timezone that skipped a local midnight still advances monotonically without duplicate dates")
        check(Array(localComponents(apiaNext.plans[0].nextDueAt!, calendar: apiaCalendar)[3...4]) == [0, 0],
              "extreme timezone schedule retains date-only boundaries")
        print("PASS: timezone-anchored spring/fall DST, cross-year progression and extreme timezone date boundaries")
    }

    static func testInvalidInputsAndBounds() throws {
        let start = zonedDate(2026, 12, 16, 0, 30, zone: utc)
        func reject(_ label: String, matching predicate: (LedgerRecurringDomainError) -> Bool = {
            if case .invalid = $0 { return true }; return false
        }, mutate: (inout LedgerRecurringPlanDraft) -> Void) throws {
            var draft = makeDraft(startAt: start)
            mutate(&draft)
            _ = try expectError(label, matching: predicate) {
                _ = try LedgerRecurringDomain.makePlan(from: draft, context: context(), existingPlans: [], now: start)
            }
        }
        try reject("zero occurrence count") { $0.totalOccurrences = 0 }
        try reject("negative occurrence count") { $0.totalOccurrences = -1 }
        try reject("occurrence cap") { $0.totalOccurrences = LedgerRecurringDomain.maximumOccurrenceCount + 1 }
        try reject("non-daily interval") { $0.intervalDays = 2 }
        try reject("zero amount") { $0.amountMinor = 0 }
        try reject("negative amount") { $0.amountMinor = -1 }
        try reject("empty name") { $0.name = " \n" }
        try reject("overlong name") { $0.name = String(repeating: "x", count: LedgerRecurringDomain.maximumNameLength + 1) }
        try reject("unknown timezone") { $0.timeZoneIdentifier = "No/Such_Time_Zone" }
        try reject("date before supported range") { $0.startAt = zonedDate(1899, 12, 31, 0, 30, zone: utc) }
        try reject("date after supported range") { $0.startAt = zonedDate(2101, 1, 1, 0, 30, zone: utc) }
        try reject("daily sequence over supported bound") {
            $0.startAt = zonedDate(2100, 12, 31, 0, 30, zone: utc)
            $0.totalOccurrences = 2
        }
        try reject("invalid fractional infinity date") { $0.startAt = Date(timeIntervalSince1970: .infinity) }
        try reject("cross-book account", matching: { if case .reference = $0 { return true }; return false }) {
            $0.accountID = UUID(uuidString: "00000000-0000-0000-0000-000000000099")!
        }
        try reject("non-CNY account", matching: { if case .reference = $0 { return true }; return false }) {
            $0.accountID = UUID(uuidString: "00000000-0000-0000-0000-000000000005")!
        }
        try reject("credit card account", matching: { if case .reference = $0 { return true }; return false }) {
            $0.accountID = UUID(uuidString: "00000000-0000-0000-0000-000000000007")!
        }
        try reject("loan account", matching: { if case .reference = $0 { return true }; return false }) {
            $0.accountID = UUID(uuidString: "00000000-0000-0000-0000-000000000008")!
        }
        try reject("unavailable account", matching: { if case .reference = $0 { return true }; return false }) {
            $0.accountID = UUID(uuidString: "00000000-0000-0000-0000-000000000009")!
        }
        try reject("shared account", matching: { if case .reference = $0 { return true }; return false }) {
            $0.accountID = UUID(uuidString: "00000000-0000-0000-0000-000000000010")!
        }
        try reject("income category", matching: { if case .reference = $0 { return true }; return false }) {
            $0.categoryID = UUID(uuidString: "00000000-0000-0000-0000-000000000006")!
        }
        let existingPlan = try create(startAt: start, now: start, count: 2, zone: utc)
        var duplicateDraft = makeDraft(startAt: start)
        duplicateDraft.id = existingPlan.id
        _ = try expectError("duplicate plan identity", matching: { if case .duplicateIdentifier("周期计划") = $0 { return true }; return false }) {
            _ = try LedgerRecurringDomain.makePlan(from: duplicateDraft, context: context(),
                                                   existingPlans: [existingPlan], now: start)
        }

        let maxAmountDraft = makeDraft(startAt: start, amount: Int64.max)
        let maxAmountPlan = try LedgerRecurringDomain.makePlan(from: maxAmountDraft, context: context(),
                                                               existingPlans: [], now: start)
        check(maxAmountPlan.amountMinor == Int64.max,
              "domain preserves any positive value representable by the ledger integer; Store valuation owns aggregate overflow checks")
        let fractionalNow = start.addingTimeInterval(0.999)
        let normalized = try create(startAt: start, now: fractionalNow, count: 1, zone: utc)
        check(normalized.createdAt == floorDate(fractionalNow) && normalized.updatedAt == floorDate(fractionalNow),
              "no fractional seconds survive plan creation")
        print("PASS: input, timezone, active-owner, count, amount and calendar bounds")
    }

    static func testGraphValidation() throws {
        let start = zonedDate(2026, 12, 16, 0, 30, zone: utc)
        let plan = try create(startAt: start, now: start.addingTimeInterval(-86_400), count: 2, zone: utc)
        try LedgerRecurringDomain.validateGraph([plan], context: context())

        var duplicate = plan
        duplicate.id = UUID()
        _ = try expectError("duplicate occurrence identity across plans", matching: { if case .duplicateIdentifier("执行记录") = $0 { return true }; return false }) {
            var first = plan
            var second = duplicate
            let occurrence = LedgerRecurringOccurrence(id: UUID(uuidString: "00000000-0000-0000-0000-000000000010")!,
                                                       sequence: 1, scheduledAt: start, scheduledDayKey: "20261216", postedAt: start,
                                                       entryID: UUID(uuidString: "00000000-0000-0000-0000-000000000011")!)
            first.occurrences = [occurrence]
            second.occurrences = [occurrence]
            first.nextDueAt = start.addingTimeInterval(86_400)
            first.pendingOccurrenceID = UUID()
            second.nextDueAt = start.addingTimeInterval(86_400)
            second.pendingOccurrenceID = UUID()
            try LedgerRecurringDomain.validateGraph([first, second], context: context())
        }

        let posted = try LedgerRecurringDomain.postNext(
            planID: plan.id, capturedOccurrenceID: plan.pendingOccurrenceID!, plans: [plan],
            context: context(), now: start
        )
        var reusedTokenPlan = plan
        reusedTokenPlan.id = UUID()
        reusedTokenPlan.pendingOccurrenceID = posted.occurrence!.id
        _ = try expectError("pending token collides with a prior occurrence in another plan",
                            matching: { if case .duplicateIdentifier("执行记录") = $0 { return true }; return false }) {
            try LedgerRecurringDomain.validateGraph([posted.plans[0], reusedTokenPlan], context: context())
        }
        var orphaned = posted.plans[0]
        orphaned.pendingOccurrenceID = nil
        _ = try expectError("next due without token", matching: { if case .reference = $0 { return true }; return false }) {
            try LedgerRecurringDomain.validateGraph([orphaned], context: context())
        }
        var wrongSequence = posted.plans[0]
        wrongSequence.occurrences[0].sequence = 2
        _ = try expectError("non-contiguous history", matching: { if case .reference = $0 { return true }; return false }) {
            try LedgerRecurringDomain.validateGraph([wrongSequence], context: context())
        }
        var wrongEntryID = posted.plans[0]
        wrongEntryID.occurrences[0].entryID = UUID()
        _ = try expectError("random entry ID cannot replace the deterministic ID", matching: { if case .reference = $0 { return true }; return false }) {
            try LedgerRecurringDomain.validateGraph([wrongEntryID], context: context())
        }
        check(wrongEntryID.occurrences[0].entryID != posted.plans[0].occurrences[0].entryID,
              "pure domain tracks stable entry IDs without depending on LedgerEntry implementation")
        _ = try expectError("edit after execution", matching: { if case .editedAfterExecution = $0 { return true }; return false }) {
            _ = try LedgerRecurringDomain.editUnexecutedPlan(
                planID: plan.id, name: "changed", amountMinor: 200, plans: posted.plans,
                context: context(), now: start.addingTimeInterval(1)
            )
        }
        let latePlan = try create(startAt: start, now: zonedDate(2026, 12, 1, 0, 0, zone: utc), count: 3, zone: utc)
        let lateFirst = try LedgerRecurringDomain.postNext(
            planID: latePlan.id, capturedOccurrenceID: latePlan.pendingOccurrenceID!, plans: [latePlan],
            context: context(), now: zonedDate(2026, 12, 19, 9, 0, zone: utc)
        )
        let lateSecond = try LedgerRecurringDomain.postNext(
            planID: latePlan.id, capturedOccurrenceID: lateFirst.plans[0].pendingOccurrenceID!, plans: lateFirst.plans,
            context: context(), now: zonedDate(2026, 12, 20, 9, 0, zone: utc)
        )
        var outOfOrderPosting = lateSecond.plans[0]
        outOfOrderPosting.occurrences[1].postedAt = zonedDate(2026, 12, 17, 12, 0, zone: utc)
        _ = try expectError("posted history moves backward", matching: { if case .reference = $0 { return true }; return false }) {
            try LedgerRecurringDomain.validateGraph([outOfOrderPosting], context: context())
        }
        var postingAfterUpdatedAt = lateSecond.plans[0]
        postingAfterUpdatedAt.occurrences[1].postedAt = postingAfterUpdatedAt.updatedAt.addingTimeInterval(60)
        _ = try expectError("posted history after plan update time", matching: { if case .reference = $0 { return true }; return false }) {
            try LedgerRecurringDomain.validateGraph([postingAfterUpdatedAt], context: context())
        }
        check(plan.occurrences.isEmpty && plan.remainingCount == 2,
              "failed graph/edit candidates leave original plan values untouched")
        print("PASS: graph identity, stale relationship, chronological posting bounds, edit-after-execution boundary")
    }

    static func advanceTwice(_ original: LedgerRecurringPlan, postTimeOffset: TimeInterval) throws -> LedgerRecurringPostResult {
        let firstToken = try unwrap(original.pendingOccurrenceID, "first token for DST sequence")
        let firstDue = try unwrap(original.nextDueAt, "first due for DST sequence")
        let first = try LedgerRecurringDomain.postNext(
            planID: original.id, capturedOccurrenceID: firstToken, plans: [original], context: context(),
            now: firstDue.addingTimeInterval(postTimeOffset)
        )
        let secondToken = try unwrap(first.plans[0].pendingOccurrenceID, "second token for DST sequence")
        let secondDue = try unwrap(first.plans[0].nextDueAt, "second due for DST sequence")
        return try LedgerRecurringDomain.postNext(
            planID: original.id, capturedOccurrenceID: secondToken, plans: first.plans, context: context(),
            now: secondDue.addingTimeInterval(postTimeOffset)
        )
    }

    static func create(
        startAt: Date,
        now: Date,
        count: Int,
        endDate: Date? = nil,
        name: String = "实验周期",
        amount: Int64 = 100,
        zone: String = utc
    ) throws -> LedgerRecurringPlan {
        try LedgerRecurringDomain.makePlan(
            from: makeDraft(startAt: startAt, endDate: endDate, count: count, name: name, amount: amount, zone: zone),
            context: context(), existingPlans: [], now: now
        )
    }

    static func makeDraft(
        startAt: Date,
        endDate: Date? = nil,
        count: Int = 2,
        name: String = "实验周期",
        amount: Int64 = 100,
        zone: String = utc
    ) -> LedgerRecurringPlanDraft {
        LedgerRecurringPlanDraft(
            bookID: bookID, name: name, accountID: accountID, categoryID: categoryID,
            amountMinor: amount, startAt: startAt, endDate: endDate,
            totalOccurrences: count, timeZoneIdentifier: zone
        )
    }

    static func context(activeBookID: UUID = bookID, bookIDs: Set<UUID> = [bookID]) -> LedgerRecurringContext {
        var accounts = [LedgerRecurringAccountSnapshot(id: accountID, bookID: bookID,
                                                       kind: .cash,
                                                       currencyCode: "CNY", isSharedAcrossBooks: false,
                                                       isAvailableForRecords: true)]
        accounts.append(LedgerRecurringAccountSnapshot(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000005")!, bookID: bookID, kind: .bank,
            currencyCode: "USD", isSharedAcrossBooks: false, isAvailableForRecords: true
        ))
        accounts.append(LedgerRecurringAccountSnapshot(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000007")!, bookID: bookID, kind: .creditCard,
            currencyCode: "CNY", isSharedAcrossBooks: false, isAvailableForRecords: true
        ))
        accounts.append(LedgerRecurringAccountSnapshot(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000008")!, bookID: bookID, kind: .loan,
            currencyCode: "CNY", isSharedAcrossBooks: false, isAvailableForRecords: true
        ))
        accounts.append(LedgerRecurringAccountSnapshot(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000009")!, bookID: bookID, kind: .otherAsset,
            currencyCode: "CNY", isSharedAcrossBooks: false, isAvailableForRecords: false
        ))
        accounts.append(LedgerRecurringAccountSnapshot(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000010")!, bookID: bookID, kind: .cash,
            currencyCode: "CNY", isSharedAcrossBooks: true, isAvailableForRecords: true
        ))
        let categories = [
            LedgerRecurringCategorySnapshot(id: categoryID, bookID: bookID, kind: .expense, isArchived: false),
            LedgerRecurringCategorySnapshot(id: UUID(uuidString: "00000000-0000-0000-0000-000000000006")!,
                                            bookID: bookID, kind: .income, isArchived: false)
        ]
        return LedgerRecurringContext(activeBookID: activeBookID, bookIDs: bookIDs,
                                      accounts: accounts, categories: categories)
    }

    static func zonedDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int, zone: String) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    static func floorDate(_ value: Date) -> Date {
        Date(timeIntervalSince1970: floor(value.timeIntervalSince1970))
    }

    static func localComponents(_ value: Date, calendar: Calendar) -> [Int] {
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: value)
        return [c.year!, c.month!, c.day!, c.hour!, c.minute!]
    }

    static func check(_ condition: @autoclosure () -> Bool, _ label: String) {
        assertionCount += 1
        guard condition() else {
            fputs("FAIL: \(label)\n", stderr)
            exit(1)
        }
    }

    @discardableResult
    static func expectError(
        _ label: String,
        matching predicate: (LedgerRecurringDomainError) -> Bool,
        operation: () throws -> Void
    ) throws -> LedgerRecurringDomainError? {
        do {
            try operation()
            assertionCount += 1
            fputs("FAIL: \(label) did not throw\n", stderr)
            exit(1)
        } catch let error as LedgerRecurringDomainError {
            assertionCount += 1
            guard predicate(error) else {
                fputs("FAIL: \(label) threw unexpected error: \(error)\n", stderr)
                exit(1)
            }
            return error
        }
    }

    static func captureError(_ operation: () throws -> Void) throws -> Error {
        do {
            try operation()
            assertionCount += 1
            fputs("FAIL: expected an error\n", stderr)
            exit(1)
        } catch {
            assertionCount += 1
            return error
        }
    }

    static func unwrap<T>(_ value: T?, _ label: String) throws -> T {
        assertionCount += 1
        guard let value else {
            fputs("FAIL: missing \(label)\n", stderr)
            exit(1)
        }
        return value
    }
}
