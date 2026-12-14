import Foundation

/// Pure calendar background policy. Values stay in the existing ledger's minor
/// units; it does not normalize against other cells or change accounting data.
public struct LedgerCalendarCellDisplay: Equatable, Sendable {
    public enum BackgroundRole: Equatable, Sendable {
        case base
        case theme
        case expense
        case income
    }

    public let backgroundRole: BackgroundRole
    /// A zero value for `.base` means no colored overlay; the view keeps its
    /// existing base color and opacity.
    public let alpha: Double
    public let noFlow: Bool

    public init(expenseMinor: Int64, incomeMinor: Int64, usesHeatmap: Bool,
                isSelected: Bool, isOutsideMonth: Bool = false) {
        noFlow = expenseMinor == 0 && incomeMinor == 0
        if usesHeatmap && isSelected {
            backgroundRole = .theme
            alpha = 0.35
            return
        }
        guard usesHeatmap, !isOutsideMonth, !noFlow,
              expenseMinor.magnitude != incomeMinor.magnitude else {
            backgroundRole = .base
            alpha = 0
            return
        }

        let expense = expenseMinor.magnitude
        let income = incomeMinor.magnitude
        let difference = expense > income ? expense - income : income - expense
        backgroundRole = expense > income ? .expense : .income

        // The source thresholds are 500/1000 in its major-money semantics.
        // Adapting them to this ledger's 100 minor units per major unit yields
        // 50_000/100_000; source boundary pixels have not been runtime-paired.
        if difference > 100_000 { alpha = 0.40 }
        else if difference > 50_000 { alpha = 0.20 }
        else { alpha = 0.15 }
    }
}
