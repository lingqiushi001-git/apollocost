import Foundation

public enum LedgerAssetMetric: String, CaseIterable {
    case net = "净资产", assets = "总资产", debt = "总负债"
    public var chartTitle: String { rawValue + "趋势图" }
}

/// Display order only. Stable identifiers never enter the statistics engine or ledger.
public enum LedgerStatisticsSection: String, CaseIterable, Identifiable {
    case incomeExpense, categories, billSummary, flowTrend, assetTrend, transfers, reimbursements
    public var id: String { rawValue }
    public static let defaultOrder = allCases.map(\.rawValue)

    public var title: String {
        switch self {
        case .incomeExpense: return "收支统计"
        case .categories: return "分类统计"
        case .billSummary: return "账单汇总"
        case .flowTrend: return "消费趋势"
        case .assetTrend: return "资产趋势"
        case .transfers: return "流转统计"
        case .reimbursements: return "报销统计"
        }
    }

    public static func normalized(_ order: [String]) -> [String] {
        let supported = Set(defaultOrder)
        var seen: Set<String> = []
        return order.filter { supported.contains($0) && seen.insert($0).inserted }
            + defaultOrder.filter { !seen.contains($0) }
    }

    public static func moving(_ order: [String], id: String, by offset: Int) -> [String] {
        var result = normalized(order)
        guard let index = result.firstIndex(of: id) else { return result }
        let (destination, overflow) = index.addingReportingOverflow(offset)
        guard !overflow, result.indices.contains(destination) else { return result }
        result.swapAt(index, destination)
        return result
    }
}

/// Display-only statistics choices. The host injects scoped local preferences;
/// this value never filters source entries or changes financial aggregation.
public struct LedgerStatisticsDisplayOptions: Equatable, Sendable {
    public let allowsCustomStatisticsRange: Bool
    public let showsNonConsumptionPeriods: Bool

    public init(allowsCustomStatisticsRange: Bool = true,
         showsNonConsumptionPeriods: Bool = false) {
        self.allowsCustomStatisticsRange = allowsCustomStatisticsRange
        self.showsNonConsumptionPeriods = showsNonConsumptionPeriods
    }

    /// Hides only new all/custom choices, without resetting an existing range.
    public func allowsRangeChoice(_ isRange: Bool) -> Bool {
        !isRange || allowsCustomStatisticsRange
    }

    /// Activity means source economic records in either flow, not a nonzero net.
    /// A failed snapshot is unknown; keep its elapsed placeholder visible.
    public func showsSummaryPeriod(begin: Date, hasIncomeOrExpense: Bool?, now: Date) -> Bool {
        if hasIncomeOrExpense == true { return true }
        guard begin <= now else { return false }
        guard let hasIncomeOrExpense else { return true }
        return hasIncomeOrExpense || showsNonConsumptionPeriods
    }

    /// Category averages use this category's existing period values. The source
    /// filters nonzero values when off; when on, the existing elapsed-period
    /// boundary is the bounded local adaptation, not a bill-count denominator.
    public func categoryAverageDivisor(periodStarts: [Date], categoryAmounts: [Int64], now: Date) -> Int {
        let elapsed = periodStarts.filter { $0 <= now }.count
        // Mismatched arrays cannot identify category activity safely. Retain
        // only the known elapsed boundary, including a real zero when all future.
        guard periodStarts.count == categoryAmounts.count else { return elapsed }
        return showsNonConsumptionPeriods ? elapsed : categoryAmounts.filter { $0 != 0 }.count
    }

    /// An absent/invalid denominator displays zero, matching the source guard.
    /// Positive divisors cannot grow the magnitude, so Int64 endpoints remain
    /// representable in exact minor units without Double.
    public static func roundedCategoryAverage(_ amount: Int64, divisor: Int) -> Int64 {
        guard divisor > 0 else { return 0 }
        var decimal = Decimal(amount) / Decimal(divisor), rounded = Decimal()
        NSDecimalRound(&rounded, &decimal, 0, .plain)
        return NSDecimalNumber(decimal: rounded).int64Value
    }
}

#if canImport(SwiftUI)
import SwiftUI

private struct LedgerStatisticsDisplayEnvironmentKey: EnvironmentKey {
    static let defaultValue = LedgerStatisticsDisplayOptions()
}

extension EnvironmentValues {
    public var ledgerStatisticsDisplay: LedgerStatisticsDisplayOptions {
        get { self[LedgerStatisticsDisplayEnvironmentKey.self] }
        set { self[LedgerStatisticsDisplayEnvironmentKey.self] = newValue }
    }
}
#endif
