import Foundation
import SwiftUI

/// Pure UI policy. It does not read preferences or change accounting/category data.
public struct LedgerAppearanceOptions: Equatable, Sendable {
    public let incomeExpenseColorMode: Int
    public let colorsBillAmounts: Bool
    public let categoryStatisticsIconColorMode: Int

    // Legacy local documents displayed orange/blue and colored bill amounts.
    // These compatibility values differ from the source app's missing-key defaults.
    public init(incomeExpenseColorMode: Int = 2, colorsBillAmounts: Bool = true,
         categoryStatisticsIconColorMode: Int = 0) {
        self.incomeExpenseColorMode = (0...2).contains(incomeExpenseColorMode) ? incomeExpenseColorMode : 2
        self.colorsBillAmounts = colorsBillAmounts
        self.categoryStatisticsIconColorMode = (0...1).contains(categoryStatisticsIconColorMode) ? categoryStatisticsIconColorMode : 0
    }

    public var expenseColor: Color {
        switch incomeExpenseColorMode {
        case 0: return Self.color(0xF06554)
        case 1: return Self.color(0x42C470)
        default: return Self.color(0xFF8521)
        }
    }

    public var incomeColor: Color {
        switch incomeExpenseColorMode {
        case 0: return Self.color(0x42C470)
        case 1: return Self.color(0xF06554)
        default: return Self.color(0x2196F3)
        }
    }

    /// Applies only to a bill's primary amount, not its icon, chart, or summary.
    /// `.primary` is the local neutral role; source neutral RGB is not yet paired.
    public func billAmountColor(_ role: Color) -> Color {
        colorsBillAmounts ? role : .primary
    }

    /// Resolves a statistics icon's background. Pie arcs and progress bars retain
    /// their own colors. Callers keep emoji/color images in original rendering mode.
    public func categoryIconColor(for category: LedgerCategory?, fallback: Color) -> Color {
        guard categoryStatisticsIconColorMode == 1, let category,
              let rgb = Self.categoryRGB(category.colorHex) else { return fallback }
        return Self.color(rgb)
    }

    public func categoryIconColor(categoryID: UUID?, categories: [LedgerCategory], fallback: Color) -> Color {
        guard let categoryID else { return fallback }
        return categoryIconColor(for: categories.first { $0.id == categoryID }, fallback: fallback)
    }

    private static func categoryRGB(_ hex: String) -> UInt32? {
        let digits = hex.hasPrefix("#") ? hex.dropFirst() : Substring(hex)
        guard digits.utf8.count == 6,
              digits.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }),
              let value = UInt32(digits, radix: 16), value != 0x808080 else { return nil }
        return value
    }

    private static func color(_ rgb: UInt32) -> Color {
        Color(.sRGB, red: Double((rgb >> 16) & 255) / 255,
              green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255,
              opacity: 1)
    }
}

private struct LedgerAppearanceEnvironmentKey: EnvironmentKey {
    static let defaultValue = LedgerAppearanceOptions()
}

extension EnvironmentValues {
    public var ledgerAppearance: LedgerAppearanceOptions {
        get { self[LedgerAppearanceEnvironmentKey.self] }
        set { self[LedgerAppearanceEnvironmentKey.self] = newValue }
    }
}
