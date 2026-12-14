import Foundation

public enum ReceiptDisplay: String, CaseIterable, Identifiable {
    case all, expense, income
    public var id: String { rawValue }
    public var menuTitle: String { switch self { case .all: return "显示全部"; case .expense: return "仅显示支出"; case .income: return "仅显示收入" } }
    public var buttonTitle: String { self == .all ? "显示收支" : menuTitle }
}

public struct LedgerReceiptLine: Identifiable {
    public let id: String
    public let name: String
    public let kind: EntryKind
    public let amountMinor: Decimal
    public let sourceIDs: Set<UUID>

    public init(id: String, name: String, kind: EntryKind, amountMinor: Decimal, sourceIDs: Set<UUID>) {
        self.id = id
        self.name = name
        self.kind = kind
        self.amountMinor = amountMinor
        self.sourceIDs = sourceIDs
    }

    public var count: Int { sourceIDs.count }
}

public struct LedgerReceiptSummary {
    public let lines: [LedgerReceiptLine]

    public init(lines: [LedgerReceiptLine]) { self.lines = lines }

    public var recordCount: Int { lines.reduce(into: Set<UUID>()) { $0.formUnion($1.sourceIDs) }.count }
    public var expenseMinor: Decimal { lines.filter { $0.kind == .expense }.reduce(0) { $0 + $1.amountMinor } }
    public var incomeMinor: Decimal { lines.filter { $0.kind == .income }.reduce(0) { $0 + $1.amountMinor } }
    public var balanceMinor: Decimal { incomeMinor - expenseMinor }
}

extension LedgerStore {
    // Only reads the active book. Refund attribution and transfer derivatives stay
    // in the existing accounting methods; no receipt action posts a new entry.
    public func receiptSummary(for date: Date, display: ReceiptDisplay = .all, categoryID: UUID? = nil, calendar: Calendar = .current) -> LedgerReceiptSummary {
        guard let day = calendar.dateInterval(of: .day, for: date) else { return LedgerReceiptSummary(lines: []) }
        return receiptSummary(in: day, display: display, categoryID: categoryID, calendar: calendar)
    }

    public func receiptSummary(in interval: DateInterval, display: ReceiptDisplay = .all, categoryID: UUID? = nil, calendar: Calendar = .current) -> LedgerReceiptSummary {
        guard interval.duration > 0 else { return LedgerReceiptSummary(lines: []) }
        let visible = overviewEntries.filter { !$0.excludeFromIncomeExpense && $0.accountingDate(in: calendar) >= interval.start && $0.accountingDate(in: calendar) < interval.end }
        var selectedCategories = Set(categoryID.map { [$0] } ?? [])
        if let categoryID { selectedCategories.formUnion(categories.filter { $0.parentID == categoryID }.map(\.id)) }
        func line(_ summary: CategoryExpenseSummary, kind: EntryKind) -> LedgerReceiptLine? {
            if categoryID != nil && !(summary.categoryID.map(selectedCategories.contains) ?? false) { return nil }
            let sourceIDs: Set<UUID>
            if ["transfer-fee", "transfer-discount", "refund-excess"].contains(summary.id) {
                sourceIDs = Set(sourcesForDerivedCategory(summary.id, from: interval.start, to: interval.end, calendar: calendar).map(\.id))
            } else {
                sourceIDs = Set(visible.filter { entry in
                    guard entry.kind == kind, !entry.isReimbursable, !entry.isReimbursementReceipt else { return false }
                    if let id = summary.categoryID { return entry.categoryID == id }
                    return summary.id == "name:" + entry.category
                }.map(\.id))
            }
            return LedgerReceiptLine(id: kind.rawValue + ":" + summary.id, name: summary.name, kind: kind, amountMinor: summary.exactAmount, sourceIDs: sourceIDs)
        }
        var result: [LedgerReceiptLine] = []
        if display != .income { result += expenseByCategory(from: interval.start, to: interval.end, includesTransferFees: true, calendar: calendar).compactMap { line($0, kind: .expense) } }
        if display != .expense { result += incomeByCategory(from: interval.start, to: interval.end, calendar: calendar).compactMap { line($0, kind: .income) } }
        return LedgerReceiptSummary(lines: result)
    }
}
