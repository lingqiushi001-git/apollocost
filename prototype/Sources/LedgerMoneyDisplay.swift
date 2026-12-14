import Foundation
import SwiftUI

/// UI text only. Never use these strings as input, persisted notes, or export values.
public struct LedgerMoneyDisplayOptions: Equatable, Sendable {
    public let minimumFractionDigits: Int
    public let usesGroupingSeparator: Bool
    public let showsDirectionSigns: Bool

    public init(minimumFractionDigits: Int = 2, usesGroupingSeparator: Bool = true, showsDirectionSigns: Bool = true) {
        self.minimumFractionDigits = min(5, max(0, minimumFractionDigits))
        self.usesGroupingSeparator = usesGroupingSeparator
        self.showsDirectionSigns = showsDirectionSigns
    }

    public func amount(_ minor: Int64, directionRequested: String = "") -> String {
        currency(minor, code: "CNY", directionRequested: directionRequested)
    }

    public func currency(_ minor: Int64, code: String, directionRequested: String = "") -> String {
        let magnitude = minor.magnitude
        let cents = magnitude % 100
        let fraction = (cents < 10 ? "0" : "") + String(cents)
        let rendered = formatCurrency(integer: String(magnitude / 100), fraction: fraction, negative: minor < 0, code: code)
        return minor == 0 ? rendered : direction(directionRequested, amount: rendered)
    }

    public func aggregateAmount(_ minor: Decimal) -> String {
        let parts = NSDecimalNumber(decimal: abs(minor) / 100).stringValue.split(separator: ".")
        let fraction = parts.count == 2 ? String(parts[1]) : ""
        return formatCurrency(integer: String(parts[0]), fraction: fraction, negative: minor < 0, code: "CNY")
    }

    private func formatCurrency(integer: String, fraction: String, negative: Bool, code: String) -> String {
        var fraction = fraction
        while fraction.count > minimumFractionDigits && fraction.last == "0" { fraction.removeLast() }
        while fraction.count < minimumFractionDigits { fraction.append("0") }
        let numeric = grouped(integer) + (fraction.isEmpty ? "" : "." + fraction)
        return (negative ? "-" : "") + LedgerCurrency.symbol(code) + numeric
    }

    public func microRefundExplanation(_ entry: LedgerEntry) -> String? {
        guard let cross = entry.crossCurrencyRefund, cross.roundedTargetMinor == 0 else { return nil }
        return "原退款 " + currency(cross.sourceMinor, code: cross.sourceCurrency) +
               " · 折算不足 " + currency(1, code: cross.targetCurrency)
    }

    public func entryAmount(_ entry: LedgerEntry, directionRequested: String = "") -> String {
        if let cross = entry.crossCurrencyRefund, cross.roundedTargetMinor == 0 {
            return currency(cross.sourceMinor, code: cross.sourceCurrency, directionRequested: directionRequested)
        }
        if let original = entry.originalAmountMinor {
            return currency(original, code: entry.currencyCode, directionRequested: directionRequested)
        }
        return currency(entry.amountMinor, code: entry.kind == .balanceAdjustment ? entry.currencyCode : "CNY", directionRequested: directionRequested)
    }

    public func entryFee(_ entry: LedgerEntry, directionRequested: String = "") -> String {
        if let original = entry.originalFeeMinor {
            return currency(original, code: entry.currencyCode, directionRequested: directionRequested)
        }
        return amount(entry.feeMinor, directionRequested: directionRequested)
    }

    public func entryDiscount(_ entry: LedgerEntry, directionRequested: String = "") -> String {
        if let original = entry.originalDiscountMinor {
            return currency(original, code: entry.currencyCode, directionRequested: directionRequested)
        }
        return amount(entry.discountMinor, directionRequested: directionRequested)
    }

    public func entryPaid(_ entry: LedgerEntry, directionRequested: String = "") -> String {
        // Keep the existing displayEntryExpensePaid selection; do not derive a rate.
        if entry.foreignExpensePaidMinor != nil, let gross = entry.originalAmountMinor,
           let discount = entry.originalDiscountMinor {
            return currency(gross - discount, code: entry.currencyCode, directionRequested: directionRequested)
        }
        return amount(entry.expensePaidMinor, directionRequested: directionRequested)
    }

    /// Controls only an explicit, pre-existing transaction direction prefix.
    public func direction(_ requested: String, amount: String) -> String {
        guard amount.contains(where: { "123456789".contains($0) }) else {
            if amount.contains("0"), let sign = amount.first, ["-", "−", "+"].contains(sign) {
                return String(amount.dropFirst())
            }
            return amount
        }
        guard showsDirectionSigns, ["+", "-", "−"].contains(requested),
              !amount.hasPrefix("-"), !amount.hasPrefix("−") else { return amount }
        return requested + amount
    }

    /// UI adapter for generated legacy subtitles, never arbitrary notes or inputs.
    /// Currency-bearing tokens only; numerical signs remain part of their values.
    public func amountText(in text: String) -> String {
        let pattern = #"(?<![A-Za-z0-9])([-−]?)(HK\$|¥|\$|£)((?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d{1,5})?)(?![\d.,A-Za-z])"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        var result = text
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let signRange = Range(match.range(at: 1), in: text),
                  let symbolRange = Range(match.range(at: 2), in: text),
                  let numberRange = Range(match.range(at: 3), in: text) else { continue }
            let code: String
            switch text[symbolRange] {
            case "¥": code = "CNY"
            case "$": code = "USD"
            case "HK$": code = "HKD"
            case "£": code = "GBP"
            default: continue
            }
            let sign = String(text[signRange])
            let number = String(text[numberRange])
            let rendered: String
            if let minor = Self.legacyMinor(number, negative: !sign.isEmpty) {
                let value = currency(minor, code: code)
                rendered = sign == "−" && value.hasPrefix("-") ? "−" + value.dropFirst() : value
            } else if let value = preciseLegacyAmount(number, sign: sign, code: code) {
                rendered = value
            } else { continue }
            // Original ranges stay valid while replacements proceed right-to-left.
            guard let replacementRange = Range(match.range, in: result) else { continue }
            result.replaceSubrange(replacementRange, with: rendered)
        }
        return result
    }

    private func grouped(_ integer: String) -> String {
        guard usesGroupingSeparator else { return integer }
        var groups: [String] = []
        var end = integer.endIndex
        while end > integer.startIndex {
            let start = integer.index(end, offsetBy: -3, limitedBy: integer.startIndex) ?? integer.startIndex
            groups.append(String(integer[start..<end]))
            end = start
        }
        return groups.reversed().joined(separator: ",")
    }

    private static func legacyMinor(_ text: String, negative: Bool) -> Int64? {
        let pieces = text.replacingOccurrences(of: ",", with: "").split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(pieces.count), let whole = UInt64(pieces[0]) else { return nil }
        let fraction = pieces.count == 2 ? String(pieces[1]) : ""
        guard fraction.count <= 5, fraction.dropFirst(2).allSatisfy({ $0 == "0" }) else { return nil }
        let centText = String(fraction.prefix(2))
        guard let cents = UInt64(centText.isEmpty ? "0" : centText.count == 1 ? centText + "0" : centText) else { return nil }
        let scaled = whole.multipliedReportingOverflow(by: 100)
        let total = scaled.partialValue.addingReportingOverflow(cents)
        guard !scaled.overflow, !total.overflow else { return nil }
        if negative {
            let minimumMagnitude = Int64.min.magnitude
            guard total.partialValue <= minimumMagnitude else { return nil }
            return total.partialValue == minimumMagnitude ? Int64.min : -Int64(total.partialValue)
        }
        guard total.partialValue <= UInt64(Int64.max) else { return nil }
        return Int64(total.partialValue)
    }

    /// Existing read-only plan captions can carry genuine milles. Keep their
    /// decimal digits as text; never round or reinterpret them as stored cents.
    private func preciseLegacyAmount(_ text: String, sign: String, code: String) -> String? {
        let pieces = text.replacingOccurrences(of: ",", with: "").split(separator: ".", omittingEmptySubsequences: false)
        guard pieces.count == 2,
              pieces[0].utf8.allSatisfy({ (48...57).contains($0) }),
              pieces[1].utf8.allSatisfy({ (48...57).contains($0) }),
              (3...5).contains(pieces[1].count),
              pieces[1].dropFirst(2).contains(where: { $0 != "0" }) else { return nil }
        let trimmedWhole = pieces[0].drop(while: { $0 == "0" })
        let whole = trimmedWhole.isEmpty ? "0" : String(trimmedWhole)
        let limitWhole = "92233720368547758"
        guard whole.count < limitWhole.count || (whole.count == limitWhole.count && whole <= limitWhole) else { return nil }
        let fraction = String(pieces[1])
        if whole == limitWhole {
            let padded = fraction + String(repeating: "0", count: 5 - fraction.count)
            guard padded <= (sign.isEmpty ? "07000" : "08000") else { return nil }
        }
        var shownFraction = fraction
        while shownFraction.count > minimumFractionDigits && shownFraction.last == "0" { shownFraction.removeLast() }
        while shownFraction.count < minimumFractionDigits { shownFraction.append("0") }
        return sign + LedgerCurrency.symbol(code) + grouped(whole) + "." + shownFraction
    }
}

private struct LedgerMoneyDisplayEnvironmentKey: EnvironmentKey {
    static let defaultValue = LedgerMoneyDisplayOptions()
}

extension EnvironmentValues {
    public var ledgerMoneyDisplay: LedgerMoneyDisplayOptions {
        get { self[LedgerMoneyDisplayEnvironmentKey.self] }
        set { self[LedgerMoneyDisplayEnvironmentKey.self] = newValue }
    }
}
