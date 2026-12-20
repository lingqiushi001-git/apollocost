import Foundation

/// Presentation choices only. Never changes source records, financial engines or account scope.
public struct LedgerReimbursementDisplayOptions: Equatable, Sendable {
    public let showsReceipts: Bool
    public let pendingAllDates: Bool

    public init(showsReceipts: Bool? = nil, pendingAllDates: Bool? = nil) {
        self.showsReceipts = showsReceipts ?? true
        self.pendingAllDates = pendingAllDates ?? false
    }

    /// Source type4/state2 maps to real reimbursement receipts. Unknown or broken
    /// relationships remain inspectable; difference-income projections stay visible.
    public func showsOrdinaryEntry(_ entry: LedgerEntry, in entries: [LedgerEntry]) -> Bool {
        guard !showsReceipts, entry.isReimbursementReceipt, !entry.isReimbursementAdjustment else { return true }
        let sourceIDs = entry.claimSourceIDs
        guard !sourceIDs.isEmpty, sourceIDs.allSatisfy({ id in
            entries.contains { $0.id == id && $0.kind == .expense && $0.bookID == entry.bookID }
        }) else { return true }
        return false
    }

    public func searchRows(_ rows: [LedgerSearchResultRow], in entries: [LedgerEntry],
                           presentsIncomeComponents: Bool) -> [LedgerSearchResultRow] {
        guard !showsReceipts, !presentsIncomeComponents else { return rows }
        return rows.filter { $0.refundIncomeAmount != nil || showsOrdinaryEntry($0.entry, in: entries) }
    }

    /// Batch actions may select only currently rendered canonical records.
    public static func batchSelectableIdentities(in visibleRows: [LedgerSearchResultRow]) -> Set<LedgerSearchEntryIdentity> {
        Set(visibleRows.filter { $0.refundIncomeAmount == nil && LedgerSearchEngine.isBatchSelectable($0.entry) }.map(\.identity))
    }

    /// The caller supplies already-scoped pending expenses and its existing amount
    /// calculation. Only the time domain changes; no amount formula is duplicated.
    func pendingTotal(_ candidates: [LedgerEntry], period: DateInterval,
                      amount: (LedgerEntry) -> Int64?) -> Int64? {
        guard period.start.timeIntervalSinceReferenceDate.isFinite,
              period.end.timeIntervalSinceReferenceDate.isFinite, period.start < period.end else { return nil }
        var result: Int64 = 0
        for entry in candidates where pendingAllDates || (entry.accountingDate >= period.start && entry.accountingDate < period.end) {
            guard entry.accountingDate.timeIntervalSinceReferenceDate.isFinite,
                  let value = amount(entry), value >= 0 else { return nil }
            let next = result.addingReportingOverflow(value)
            guard !next.overflow else { return nil }; result = next.partialValue
        }
        return result
    }

    /// Reuses the existing statistics engine unchanged. Only this pending amount
    /// is consumed; other totals, source IDs, category data and drilldowns stay intact.
    public func statisticsPending(document: LedgerDocument, scope: LedgerSearchFilter,
                           period: DateInterval, showsHidden: Bool) -> Int64? {
        guard scope.validationMessage == nil, period.start.timeIntervalSinceReferenceDate.isFinite,
              period.end.timeIntervalSinceReferenceDate.isFinite, period.start < period.end else { return nil }
        var projectionPeriod = period
        if pendingAllDates {
            var allDatesScope = scope; allDatesScope.time = .all; allDatesScope.start = nil; allDatesScope.end = nil
            let scoped = LedgerSearchEngine.filter(document, using: allDatesScope, asOf: period.start, showsHidden: showsHidden)
            guard scoped.allSatisfy({ $0.date.timeIntervalSinceReferenceDate.isFinite }) else { return nil }
            guard let first = scoped.map(\.accountingDate).min(), let last = scoped.map(\.accountingDate).max() else { return 0 }
            // An exclusive next representable instant includes the latest date
            // without inventing a calendar window or adding a fixed 86400 seconds.
            let upper = last.timeIntervalSinceReferenceDate.nextUp
            guard upper.isFinite else { return nil }
            projectionPeriod = DateInterval(start: first, end: Date(timeIntervalSinceReferenceDate: upper))
        }
        // Keep the engine's actual pending/refund arithmetic while avoiding an
        // unrelated ordinary-income/category overflow invalidating this lone metric.
        // This is a transient value copy, never a persisted/Store document change.
        var pendingDocument = document
        let pendingIDs = Set(document.entries.filter {
            $0.kind == .expense && $0.isReimbursable && ![.completed, .closed, .refunded].contains($0.reimbursementStatus)
        }.map(\.id))
        pendingDocument.entries = document.entries.filter {
            pendingIDs.contains($0.id) || ($0.kind == .refund && $0.sourceExpenseID.map(pendingIDs.contains) == true)
        }
        return LedgerStatisticsEngine.snapshot(document: pendingDocument, scope: scope, period: projectionPeriod,
            groupsParents: false, showsHidden: showsHidden)?.pending
    }

    static func partialDifferenceText(_ minor: Int64) -> String {
        (Decimal(minor) / 100).formatted(.number.precision(.fractionLength(2)))
    }

    static func eligible(_ entry: LedgerEntry, entries: [LedgerEntry]) -> Int64 {
        let paid = entry.expensePaidMinor
        if let applied = LedgerRefundIncome.preciseAppliedBaseMinor(for: entry, in: entries, matching: { _ in true }) {
            return paid - min(paid, applied)
        }
        let refund = entries.lazy.filter {
            $0.kind == .refund && $0.sourceExpenseID == entry.id && $0.bookID == entry.bookID
        }.reduce(Int64(0)) { total, row in
            total + min(max(0, row.amountMinor), paid - total)
        }
        return paid - refund
    }

    public static func remaining(_ entry: LedgerEntry, entries: [LedgerEntry]) -> Int64 {
        if entry.isSettledReimbursement || entry.reimbursementStatus == .refunded { return 0 }
        let eligible = eligible(entry, entries: entries)
        return max(0, eligible - min(eligible, entry.reimbursementAmountMinor))
    }

    public static func managementTotalMinor(for rows: [LedgerEntry], completed: Bool, in entries: [LedgerEntry]) -> Int64? {
        var total: Int64 = 0
        for row in rows {
            let value = completed ? row.reimbursementAmountMinor : remaining(row, entries: entries)
            guard value >= 0 else { return nil }
            let (next, overflow) = total.addingReportingOverflow(value)
            guard !overflow else { return nil }
            total = next
        }
        return total
    }

    static func matchesManagementRow(_ entry: LedgerEntry, completed: Bool, query: String,
                                     remaining: () -> Int64) -> Bool {
        guard entry.kind == .expense, entry.isReimbursable else { return false }
        let settled = entry.isSettledReimbursement
        guard completed ? settled : (!settled && remaining() > 0) else { return false }
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayedAmount = completed ? entry.reimbursementAmountMinor : remaining()
        let searchable = [entry.category, entry.note, Money.inputString(entry.amountMinor),
                          Money.display(entry.amountMinor), Money.inputString(displayedAmount),
                          Money.display(displayedAmount)].joined(separator: " ")
        return query.isEmpty || searchable.localizedCaseInsensitiveContains(query)
    }

    public static func managementRows(in document: LedgerDocument, bookIDs: Set<UUID>, completed: Bool,
                               query: String, showsHidden: Bool, includesArchivedBooks: Bool = false) -> [LedgerEntry] {
        let available = bookIDs.intersection(document.books.filter { includesArchivedBooks || !$0.isArchived }.map(\.id))
        let hidden = Set(document.accounts.filter(\.isHidden).map(\.id))
        return document.entries.filter { entry in
            guard entry.bookID.map(available.contains) == true,
                  showsHidden || LedgerSearchEngine.accountIDs(entry).isDisjoint(with: hidden) else { return false }
            return matchesManagementRow(entry, completed: completed, query: query,
                remaining: { remaining(entry, entries: document.entries) })
        }.sorted { $0.date == $1.date ? $0.id.uuidString < $1.id.uuidString : $0.date > $1.date }
    }

    /// Legacy scope preflight retained for the existing single-book policy checks.
    /// Empty scope means all available books, never implicitly the active book.
    static func supportsCurrentBookManagement(requestedBookIDs: Set<UUID>, availableBookIDs: Set<UUID>,
                                              activeBookID: UUID?) -> Bool {
        guard let activeBookID else { return false }
        let requested = requestedBookIDs.isEmpty ? availableBookIDs : requestedBookIDs
        return requested == [activeBookID] && availableBookIDs.contains(activeBookID)
    }

    static func canCommit(openingBookID: UUID?, activeBookID: UUID?) -> Bool {
        guard let openingBookID else { return false }
        return openingBookID == activeBookID
    }
}

#if canImport(SwiftUI)
import SwiftUI
private struct LedgerReimbursementDisplayKey: EnvironmentKey {
    static let defaultValue = LedgerReimbursementDisplayOptions()
}
extension EnvironmentValues {
    var ledgerReimbursementDisplay: LedgerReimbursementDisplayOptions {
        get { self[LedgerReimbursementDisplayKey.self] }
        set { self[LedgerReimbursementDisplayKey.self] = newValue }
    }
}
#endif
