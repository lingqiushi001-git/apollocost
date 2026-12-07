import Foundation

enum ReceiptDisplay: String, CaseIterable, Identifiable {
    case all, expense, income
    var id: String { rawValue }
    var menuTitle: String { switch self { case .all: return "显示全部"; case .expense: return "仅显示支出"; case .income: return "仅显示收入" } }
    var buttonTitle: String { self == .all ? "显示收支" : menuTitle }
}

struct LedgerReceiptLine: Identifiable {
    let id: String
    let name: String
    let kind: EntryKind
    let amountMinor: Decimal
    let sourceIDs: Set<UUID>
    var count: Int { sourceIDs.count }
}

struct LedgerReceiptSummary {
    let lines: [LedgerReceiptLine]
    var recordCount: Int { lines.reduce(into: Set<UUID>()) { $0.formUnion($1.sourceIDs) }.count }
    var expenseMinor: Decimal { lines.filter { $0.kind == .expense }.reduce(0) { $0 + $1.amountMinor } }
    var incomeMinor: Decimal { lines.filter { $0.kind == .income }.reduce(0) { $0 + $1.amountMinor } }
    var balanceMinor: Decimal { incomeMinor - expenseMinor }
}

extension LedgerStore {
    // Only reads the active book. Refund attribution and transfer derivatives stay
    // in the existing accounting methods; no receipt action posts a new entry.
    func receiptSummary(for date: Date, display: ReceiptDisplay = .all, categoryID: UUID? = nil) -> LedgerReceiptSummary {
        guard let day = Calendar.current.dateInterval(of: .day, for: date) else { return LedgerReceiptSummary(lines: []) }
        let visible = overviewEntries.filter { !$0.excludeFromIncomeExpense && $0.date >= day.start && $0.date < day.end }
        var selectedCategories = Set(categoryID.map { [$0] } ?? [])
        if let categoryID { selectedCategories.formUnion(categories.filter { $0.parentID == categoryID }.map(\.id)) }
        func line(_ summary: CategoryExpenseSummary, kind: EntryKind) -> LedgerReceiptLine? {
            if categoryID != nil && !(summary.categoryID.map(selectedCategories.contains) ?? false) { return nil }
            let sourceIDs: Set<UUID>
            if ["transfer-fee", "transfer-discount", "refund-excess"].contains(summary.id) {
                sourceIDs = Set(sourcesForDerivedCategory(summary.id, from: day.start, to: day.end).map(\.id))
            } else {
                sourceIDs = Set(visible.filter { entry in
                    guard entry.kind == kind else { return false }
                    if let id = summary.categoryID { return entry.categoryID == id }
                    return summary.id == "name:" + entry.category
                }.map(\.id))
            }
            return LedgerReceiptLine(id: kind.rawValue + ":" + summary.id, name: summary.name, kind: kind, amountMinor: summary.exactAmount, sourceIDs: sourceIDs)
        }
        var result: [LedgerReceiptLine] = []
        if display != .income { result += expenseByCategory(from: day.start, to: day.end, includesTransferFees: true).compactMap { line($0, kind: .expense) } }
        if display != .expense { result += incomeByCategory(from: day.start, to: day.end).compactMap { line($0, kind: .income) } }
        return LedgerReceiptSummary(lines: result)
    }
}
