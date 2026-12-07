import Foundation

/// A calculation primitive only: it does not select rates or modify a ledger.
/// Rates are each expressed as CNY per unit of the named currency.
public struct LedgerRefundConversion: Equatable {
    public let targetMinorDecimal: String
    public let roundedTargetMinor: Int64

    public static func convert(sourceMinor: Int64, sourceRate: String, targetRate: String, allowZero: Bool = false) -> Self? {
        func rate(_ text: String) -> Decimal? {
            let parts = text.split(separator: ".", omittingEmptySubsequences: false)
            guard text.utf8.count <= 32, (1...2).contains(parts.count), !parts[0].isEmpty,
                  parts.allSatisfy({ $0.allSatisfy { $0 >= "0" && $0 <= "9" } }),
                  parts.count == 1 || (!parts[1].isEmpty && parts[1].count <= 10),
                  let value = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")), value > 0 else { return nil }
            return value
        }
        guard sourceMinor > 0, var source = rate(sourceRate), var target = rate(targetRate) else { return nil }
        var amount = Decimal(sourceMinor), numerator = Decimal(), result = Decimal(), rounded = Decimal()
        guard NSDecimalMultiply(&numerator, &amount, &source, .plain) == .noError else { return nil }
        let status = NSDecimalDivide(&result, &numerator, &target, .plain)
        guard status == .noError || status == .lossOfPrecision, result > 0 else { return nil }
        NSDecimalRound(&rounded, &result, 0, .plain)
        guard (rounded > 0 || (allowZero && rounded == 0)), rounded <= Decimal(Int64.max) else { return nil }
        return Self(targetMinorDecimal: NSDecimalNumber(decimal: result).stringValue,
                    roundedTargetMinor: NSDecimalNumber(decimal: rounded).int64Value)
    }
}

/// Captures both quotes and the unrounded result so a later read can verify
/// the same calculation without consulting mutable preferences.
public struct LedgerRefundConversionSnapshot: Codable, Equatable {
    public let sourceCurrency: String
    public let targetCurrency: String
    public let sourceMinor: Int64
    public let sourceRateToCNY: String
    public let targetRateToCNY: String
    public let targetMinorDecimal: String
    public let roundedTargetMinor: Int64
    public let baseMinor: Int64

    public var conversion: LedgerRefundConversion {
        LedgerRefundConversion(targetMinorDecimal: targetMinorDecimal, roundedTargetMinor: roundedTargetMinor)
    }

    public static func make(sourceCurrency: String, targetCurrency: String, sourceMinor: Int64,
                     sourceRateToCNY: String, targetRateToCNY: String,
                     supportedCurrencies: [String]) -> Self? {
        guard sourceCurrency != targetCurrency, supportedCurrencies.contains(sourceCurrency),
              supportedCurrencies.contains(targetCurrency),
              sourceCurrency != "CNY" || Decimal(string: sourceRateToCNY, locale: Locale(identifier: "en_US_POSIX")) == 1,
              targetCurrency != "CNY" || Decimal(string: targetRateToCNY, locale: Locale(identifier: "en_US_POSIX")) == 1,
              let converted = LedgerRefundConversion.convert(sourceMinor: sourceMinor, sourceRate: sourceRateToCNY, targetRate: targetRateToCNY, allowZero: true),
              let base = LedgerRefundConversion.convert(sourceMinor: sourceMinor, sourceRate: sourceRateToCNY, targetRate: "1") else { return nil }
        return Self(sourceCurrency: sourceCurrency, targetCurrency: targetCurrency, sourceMinor: sourceMinor,
                    sourceRateToCNY: sourceRateToCNY, targetRateToCNY: targetRateToCNY,
                    targetMinorDecimal: converted.targetMinorDecimal, roundedTargetMinor: converted.roundedTargetMinor,
                    baseMinor: base.roundedTargetMinor)
    }

    public func isValid(supportedCurrencies: [String]) -> Bool {
        Self.make(sourceCurrency: sourceCurrency, targetCurrency: targetCurrency, sourceMinor: sourceMinor,
                  sourceRateToCNY: sourceRateToCNY, targetRateToCNY: targetRateToCNY,
                  supportedCurrencies: supportedCurrencies) == self
    }
}

/// Additional original-to-account quote for a third-currency destination.
public struct LedgerRefundAccountPostingSnapshot: Codable, Equatable {
    public let accountCurrency: String
    public let accountRateToCNY: String
    public let accountMinorDecimal: String
    public let roundedAccountMinor: Int64

    public static func make(refund: LedgerRefundConversionSnapshot, accountCurrency: String,
                     accountRateToCNY: String, supportedCurrencies: [String]) -> Self? {
        guard refund.isValid(supportedCurrencies: supportedCurrencies),
              supportedCurrencies.contains(accountCurrency), accountCurrency != "CNY",
              accountCurrency != refund.targetCurrency,
              let result = LedgerRefundConversion.convert(sourceMinor: refund.sourceMinor,
                  sourceRate: refund.sourceRateToCNY, targetRate: accountRateToCNY),
              accountCurrency != refund.sourceCurrency ||
                  Decimal(string: accountRateToCNY, locale: Locale(identifier: "en_US_POSIX")) ==
                  Decimal(string: refund.sourceRateToCNY, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        return Self(accountCurrency: accountCurrency, accountRateToCNY: accountRateToCNY,
                    accountMinorDecimal: result.targetMinorDecimal, roundedAccountMinor: result.roundedTargetMinor)
    }

    public func isValid(refund: LedgerRefundConversionSnapshot, supportedCurrencies: [String]) -> Bool {
        Self.make(refund: refund, accountCurrency: accountCurrency, accountRateToCNY: accountRateToCNY,
                  supportedCurrencies: supportedCurrencies) == self
    }
}
