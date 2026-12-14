import Foundation

public struct LedgerRecurringSyncMergeAudit: Equatable {
    public enum Source: Equatable { case local, remote, both }

    public let planID: UUID
    public let scheduledDayKey: String
    public let localPostedAt: Date?
    public let remotePostedAt: Date?
    public let chosenPostedAt: Date
    public let source: Source
}

public struct LedgerRecurringSyncConflict: Error, Equatable {
    public enum Reason: Equatable {
        case semanticRevision, planDefinition, skippedPeriods, scheduleGap, nonMonotonic
        case exchangeRate, entryContent, accountCurrency(accountID: UUID), openingCutoff(accountID: UUID)
        case deletedPlanReplay
        case invalidGraph(String), invalidValuation(String)
    }

    public let planID: UUID?
    public let scheduledDayKey: String?
    public let reason: Reason

    init(_ reason: Reason, planID: UUID? = nil, day: String? = nil) {
        self.planID = planID
        self.scheduledDayKey = day
        self.reason = reason
    }
}

public enum LedgerRecurringSyncMergeResult {
    case merged(document: LedgerDocument, audits: [LedgerRecurringSyncMergeAudit])
    case conflict(conflicts: [LedgerRecurringSyncConflict], localCandidate: LedgerDocument, remoteCandidate: LedgerDocument)
}

/// Offline rehearsal against a shared ledger baseline. Only selected recurring
/// plans and their owned entries participate. Everything else stays local.
public enum LedgerRecurringSyncMerge {
    private typealias Domain = LedgerRecurringDomain
    private typealias Conflict = LedgerRecurringSyncConflict

    private struct Snapshot {
        let plans: [UUID: LedgerRecurringPlan]
        let entries: [UUID: LedgerEntry]
        let accounts: [UUID: LedgerAccount]

        init(_ document: LedgerDocument) throws {
            plans = Dictionary(uniqueKeysWithValues: LedgerRecurringLedger.plans(in: document).map { ($0.id, $0) })
            entries = Dictionary(document.entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            accounts = Dictionary(document.accounts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            guard entries.count == document.entries.count, accounts.count == document.accounts.count else {
                throw LedgerRecurringDomainError.invalid("流水或账户编号重复。")
            }
        }
    }

    public static func merge(
        local: LedgerDocument, remote: LedgerDocument,
        planIDs: Set<UUID>? = nil, deletedPlanTombstones: Set<UUID> = [],
        calendar: Calendar? = nil
    ) throws -> LedgerRecurringSyncMergeResult {
        try LedgerRecurringLedger.validate(local)
        try LedgerRecurringLedger.validate(remote)
        let a = try Snapshot(local)
        let b = try Snapshot(remote)
        let ids = planIDs ?? Set(a.plans.keys).union(b.plans.keys)
        var plans = a.plans
        var entries = a.entries
        var audits: [LedgerRecurringSyncMergeAudit] = []

        func conflict(_ issue: Conflict) -> LedgerRecurringSyncMergeResult {
            .conflict(conflicts: [issue], localCandidate: local, remoteCandidate: remote)
        }

        for id in ids.sorted(by: { $0.uuidString < $1.uuidString }) {
            let left = a.plans[id], right = b.plans[id]
            guard let existing = left ?? right else { continue }
            do {
                // Without a common ancestor, a one-sided posting could be a
                // replay after deletion. Require evidence of retained history.
                if deletedPlanTombstones.contains(id) || ((left == nil || right == nil) && existing.completedCount > 0) {
                    try removeDeletedPlan(id, local: a, remote: b, entries: &entries)
                    plans[id] = nil
                } else if let left, let right {
                    plans[id] = try mergePlan(left, right, local: a, remote: b, calendar: calendar,
                                              entries: &entries, audits: &audits)
                } else {
                    // A new plan with no postings and no tombstone.
                    plans[id] = existing
                }
            } catch let issue as Conflict {
                return conflict(issue)
            } catch {
                return conflict(Conflict(.invalidGraph(error.localizedDescription), planID: id))
            }
        }

        var merged = local
        // Keep existing row order (including ordinary rows with tied timestamps).
        let orderedPlans = LedgerRecurringLedger.plans(in: local).compactMap { plans[$0.id] }
            + LedgerRecurringLedger.plans(in: remote).filter { a.plans[$0.id] == nil && plans[$0.id] != nil }
        if local.recurringPlans != nil || !orderedPlans.isEmpty { merged.recurringPlans = orderedPlans }
        merged.entries = local.entries.compactMap { entries[$0.id] }
            + remote.entries.filter { a.entries[$0.id] == nil }.compactMap { entries[$0.id] }

        do { try LedgerRecurringLedger.validate(merged) }
        catch { return conflict(Conflict(.invalidGraph(error.localizedDescription))) }
        if let error = LedgerAccountValuation.validationError(in: merged) {
            return conflict(Conflict(.invalidValuation(error)))
        }
        return .merged(document: merged, audits: audits)
    }

    private static func removeDeletedPlan(
        _ id: UUID, local: Snapshot, remote: Snapshot, entries: inout [UUID: LedgerEntry]
    ) throws {
        // Store deletion keeps past rows and clears exactly these three markers.
        func detached(_ entry: LedgerEntry?) -> LedgerEntry? {
            var row = entry
            if row?.recurringPlanID == id {
                row?.recurringPlanID = nil
                row?.recurringOccurrenceID = nil
                row?.recurringDayKey = nil
            }
            return row
        }
        let history = (local.plans[id]?.occurrences ?? []) + (remote.plans[id]?.occurrences ?? [])
        for occurrence in history {
            let key = occurrence.entryID
            guard let retained = detached(local.entries[key]), retained == detached(remote.entries[key]) else {
                throw Conflict(.deletedPlanReplay, planID: id, day: occurrence.scheduledDayKey)
            }
            entries[key] = retained
        }
    }

    private static func sameDefinition(_ a: LedgerRecurringPlan, _ b: LedgerRecurringPlan) -> Bool {
        a.bookID == b.bookID && a.name == b.name && a.kind == b.kind &&
        a.accountID == b.accountID && a.categoryID == b.categoryID && a.amountMinor == b.amountMinor &&
        a.note == b.note && a.startAt == b.startAt && a.endDate == b.endDate &&
        a.effectiveRule == b.effectiveRule && a.executionLimit == b.executionLimit &&
        a.timeZoneIdentifier == b.timeZoneIdentifier && a.isReimbursable == b.isReimbursable &&
        a.excludeFromIncomeExpense == b.excludeFromIncomeExpense && a.excludeFromBudget == b.excludeFromBudget &&
        a.tagIDs == b.tagIDs && a.foreignAmount == b.foreignAmount && a.transfer == b.transfer &&
        a.createdAt == b.createdAt && a.isPaused == b.isPaused
    }

    private static func mergePlan(
        _ a: LedgerRecurringPlan, _ b: LedgerRecurringPlan, local: Snapshot, remote: Snapshot,
        calendar: Calendar?, entries: inout [UUID: LedgerEntry], audits: inout [LedgerRecurringSyncMergeAudit]
    ) throws -> LedgerRecurringPlan {
        guard a.semanticRevision == b.semanticRevision else { throw Conflict(.semanticRevision, planID: a.id) }
        guard sameDefinition(a, b) else { throw Conflict(.planDefinition, planID: a.id) }
        let schedule = try Domain.calendar(timeZoneIdentifier: a.timeZoneIdentifier)
        let left = Dictionary(uniqueKeysWithValues: a.occurrences.map { ($0.scheduledDayKey, $0) })
        let right = Dictionary(uniqueKeysWithValues: b.occurrences.map { ($0.scheduledDayKey, $0) })
        var plan = a
        plan.occurrences = []
        var previous = plan.createdAt
        for day in Set(left.keys).union(right.keys).sorted() {
            let l = left[day], r = right[day]
            // An earlier feasible finish can only relax the next lower bound.
            // With identical validated skips, both candidates already lie in
            // the same window between resume times. No backtracking is needed.
            let candidates = [l, r].compactMap { $0 }.filter { $0.postedAt >= max(previous, $0.scheduledAt) }
            guard var chosen = candidates.min(by: {
                ($0.postedAt, $0.rateSource?.rawValue ?? "") < ($1.postedAt, $1.rateSource?.rawValue ?? "")
            }) else { throw Conflict(.nonMonotonic, planID: a.id, day: day) }
            if let l, let r, l.executionExchangeRate != r.executionExchangeRate {
                throw Conflict(.exchangeRate, planID: a.id, day: day)
            }
            chosen.sequence = plan.occurrences.count + 1
            plan.occurrences.append(chosen)
            previous = chosen.postedAt
        }
        guard a.skippedPeriods == b.skippedPeriods else { throw Conflict(.skippedPeriods, planID: a.id) }
        for chosen in plan.occurrences {
            let day = chosen.scheduledDayKey
            let l = left[day], r = right[day]
            guard (l?.sequence ?? chosen.sequence) == chosen.sequence,
                  (r?.sequence ?? chosen.sequence) == chosen.sequence else {
                throw Conflict(.scheduleGap, planID: a.id, day: day)
            }
            entries[chosen.entryID] = try mergedEntry(chosen, planID: a.id, local: local, remote: remote,
                                                      calendar: calendar ?? schedule)
            let source: LedgerRecurringSyncMergeAudit.Source = l?.postedAt == r?.postedAt ? .both :
                (chosen.postedAt == l?.postedAt ? .local : .remote)
            audits.append(.init(planID: a.id, scheduledDayKey: day, localPostedAt: l?.postedAt,
                                remotePostedAt: r?.postedAt, chosenPostedAt: chosen.postedAt, source: source))
        }

        // The validated histories are prefixes of the same schedule. Advance
        // from the last consumed day, including trailing skips. Final graph
        // validation replays every scheduled day and every resume boundary.
        let lastSkip = plan.skippedPeriods?.last
        let lastPost = plan.occurrences.last
        plan.updatedAt = max(a.updatedAt, b.updatedAt, lastPost?.postedAt ?? plan.createdAt,
                             lastSkip?.resumedAt ?? plan.createdAt)
        let lastDue = [lastPost?.scheduledAt, lastSkip?.lastDueAt].compactMap { $0 }.max()
        if let lastDue {
            plan.nextDueAt = try Domain.following(plan, after: lastDue, consumed: plan.consumedCount, calendar: schedule)
        } else {
            plan.nextDueAt = try Domain.firstScheduledDate(rule: plan.effectiveRule, startAt: plan.startAt,
                                                          endDate: plan.endDate, calendar: schedule)
        }
        plan.pendingOccurrenceID = plan.nextDueAt.map {
            Domain.identity(planID: plan.id, dayKey: Domain.dayKey($0, calendar: schedule))
        }
        return plan
    }

    private static func mergedEntry(
        _ occurrence: LedgerRecurringOccurrence, planID: UUID,
        local: Snapshot, remote: Snapshot, calendar: Calendar
    ) throws -> LedgerEntry {
        let left = local.entries[occurrence.entryID], right = remote.entries[occurrence.entryID]
        let day = occurrence.scheduledDayKey
        guard let a = left ?? right, let b = right ?? left else {
            throw Conflict(.entryContent, planID: planID, day: day)
        }
        // Compare the entire persisted row except the two execution timestamps.
        var row = a
        row.createdAt = b.createdAt
        row.updatedAt = b.updatedAt
        guard row == b else { throw Conflict(.entryContent, planID: planID, day: day) }

        // Mirror LedgerStore.accountPostingDate for every posting role. Test
        // both clocks against both snapshots, also for a one-sided suffix.
        let posting = row.accountingDate(in: calendar)
        func counts(_ time: Date, _ account: LedgerAccount) -> Bool {
            let sameDay = calendar.isDate(posting, inSameDayAs: account.openingBalanceDate)
            return (sameDay ? time : posting) >= account.openingBalanceDate
        }
        for id in row.referencedAccountIDs.sorted(by: { $0.uuidString < $1.uuidString }) {
            guard let x = local.accounts[id], let y = remote.accounts[id], x.currencyCode == y.currencyCode else {
                throw Conflict(.accountCurrency(accountID: id), planID: planID, day: day)
            }
            let included = counts(a.createdAt, x)
            guard counts(b.createdAt, x) == included, counts(a.createdAt, y) == included,
                  counts(b.createdAt, y) == included else {
                throw Conflict(.openingCutoff(accountID: id), planID: planID, day: day)
            }
        }
        row.createdAt = occurrence.postedAt
        row.updatedAt = occurrence.postedAt
        return row
    }
}
