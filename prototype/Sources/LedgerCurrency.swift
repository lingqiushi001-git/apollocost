import Foundation

public struct LedgerDisplayConversion: Equatable {
    public var amountMinor: Int64
    public var currencyCode: String
    public var rate: String
}

/// All values come from the posting snapshot, including reverse-priced credit repayments.
public struct LedgerTransferCalculation: Identifiable, Equatable {
    public let id: UUID
    public let sourceCurrency: String
    public let sourceMinor: Int64
    public let destinationCurrency: String
    public let destinationMinor: Int64
    public let accountChange: Int64
    public let accountCurrency: String
    public let lockedRate: String
    public let formula: String
    public let explanation: String

    public init?(_ entry: LedgerEntry, accountID: UUID, currency: String) {
        if entry.kind == .transfer {
            guard let leg = entry.foreignTransfer,
                  let from = entry.fromAccountID, let to = entry.toAccountID, from != to,
                  accountID == from || accountID == to else { return nil }
            id = entry.id
            sourceCurrency = leg.sourceCurrencyCode ?? entry.currencyCode
            sourceMinor = leg.sourceAmountMinor ?? entry.originalAmountMinor ?? entry.amountMinor
            destinationCurrency = leg.destinationCurrencyCode
            destinationMinor = leg.destinationAmountMinor
            accountCurrency = currency
            guard currency == (accountID == from ? sourceCurrency : destinationCurrency),
                  sourceMinor > 0, destinationMinor > 0 else { return nil }
            accountChange = accountID == from ? -sourceMinor : destinationMinor
            let reverse = leg.hasSourceSnapshot
            let input = reverse ? destinationMinor : sourceMinor
            let output = reverse ? sourceMinor : destinationMinor
            let inputCode = reverse ? destinationCurrency : sourceCurrency
            let outputCode = reverse ? sourceCurrency : destinationCurrency
            guard let rate = reverse ? leg.sourceRate : leg.destinationRate,
                  LedgerCurrency.convert(input, rate: rate) == output,
                  let multiplier = Decimal(string: rate, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
            lockedRate = rate
            let lhs = LedgerCurrency.display(input, code: inputCode)
            let rhs = LedgerCurrency.display(output, code: outputCode)
            // Show division only for an exact reciprocal. Never recompute the posting with a rounded inverse.
            let inverse = Decimal(1) / multiplier
            if inputCode == "CNY", inverse * multiplier == 1, NSDecimalNumber(decimal: inverse).stringValue.count <= 10 {
                formula = "\(lhs) ÷ \(inverse) = \(rhs)"
            } else {
                formula = "\(lhs) × \(multiplier) = \(rhs)"
            }
            var lines = ["转出 \(LedgerCurrency.display(sourceMinor, code: sourceCurrency)) → 转入 \(LedgerCurrency.display(destinationMinor, code: destinationCurrency))",
                         "锁定汇率 1 \(inputCode) = \(rate) \(outputCode)", formula]
            if reverse { lines.append("按还款金额反算转出账户扣款。") }
            if sourceCurrency != "CNY", destinationCurrency != "CNY", let base = entry.exchangeRate {
                lines.append("账本折算 \(lhs) × \(base) = \(LedgerCurrency.display(entry.amountMinor, code: "CNY"))")
            }
            lines.append("按交易时的汇率快照折算，分别四舍五入到分。")
            explanation = lines.joined(separator: "\n")
            return
        }

        guard entry.accountID == accountID, [.expense, .income, .refund].contains(entry.kind) else { return nil }

        if entry.kind == .refund, let fx = entry.importedRefundFX {
            guard fx.sourceAmountMinor > 0 else { return nil }
            let change: Int64
            if let posting = entry.thirdCurrencyRefundPosting, posting.accountCurrency == currency {
                change = posting.roundedAccountMinor
            } else if currency == fx.sourceCurrencyCode {
                change = fx.sourceAmountMinor
            } else if currency == "CNY" {
                change = entry.amountMinor
            } else {
                return nil
            }
            id = entry.id
            sourceCurrency = fx.sourceCurrencyCode
            sourceMinor = fx.sourceAmountMinor
            destinationCurrency = "CNY"
            destinationMinor = entry.amountMinor
            accountCurrency = currency
            accountChange = change
            lockedRate = fx.rateToCNY
            let lhs = LedgerCurrency.display(fx.sourceAmountMinor, code: fx.sourceCurrencyCode)
            let rhs = LedgerCurrency.display(entry.amountMinor, code: "CNY")
            formula = "\(lhs) × \(fx.rateToCNY) = \(rhs)"
            var lines = ["外币退款 \(lhs) → 折算本位币 \(rhs)", "锁定汇率 1 \(fx.sourceCurrencyCode) = \(fx.rateToCNY) CNY", formula]
            if let posting = entry.thirdCurrencyRefundPosting {
                lines.append("第三币种账户入账 \(LedgerCurrency.display(posting.roundedAccountMinor, code: posting.accountCurrency))（1 \(posting.accountCurrency) = \(posting.accountRateToCNY) CNY）")
            }
            lines.append("按退款时的汇率快照折算，历史账单不随新汇率变化。")
            explanation = lines.joined(separator: "\n")
            return
        }

        if entry.kind == .refund, let cross = entry.crossCurrencyRefund {
            let change: Int64
            if let posting = entry.thirdCurrencyRefundPosting, posting.accountCurrency == currency {
                change = posting.roundedAccountMinor
            } else if currency == entry.currencyCode && entry.currencyCode != "CNY" {
                change = entry.originalAmountMinor ?? cross.roundedTargetMinor
            } else if currency == "CNY" {
                change = entry.amountMinor
            } else {
                return nil
            }
            id = entry.id
            sourceCurrency = cross.sourceCurrency
            sourceMinor = cross.sourceMinor
            destinationCurrency = cross.targetCurrency
            destinationMinor = cross.roundedTargetMinor
            accountCurrency = currency
            accountChange = change
            let isTargetCNY = cross.targetCurrency == "CNY"
            lockedRate = isTargetCNY ? cross.sourceRateToCNY : cross.targetRateToCNY
            let lhs = LedgerCurrency.display(cross.sourceMinor, code: cross.sourceCurrency)
            let rhs = LedgerCurrency.display(cross.roundedTargetMinor, code: cross.targetCurrency)
            if isTargetCNY {
                formula = "\(lhs) × \(cross.sourceRateToCNY) = \(rhs)"
            } else if cross.sourceCurrency == "CNY" {
                formula = "\(lhs) ÷ \(cross.targetRateToCNY) ≈ \(rhs)"
            } else {
                formula = "\(lhs) × \(cross.sourceRateToCNY) ÷ \(cross.targetRateToCNY) ≈ \(rhs)"
            }
            var lines = ["跨币退款 \(lhs) → 冲抵原支出币种 \(rhs)", formula]
            if cross.sourceCurrency != "CNY" {
                lines.append("源币报价：1 \(cross.sourceCurrency) = \(cross.sourceRateToCNY) CNY")
            }
            if cross.targetCurrency != "CNY" {
                lines.append("目标币报价：1 \(cross.targetCurrency) = \(cross.targetRateToCNY) CNY（本位币折算 \(LedgerCurrency.display(cross.baseMinor, code: "CNY"))）")
            }
            if let posting = entry.thirdCurrencyRefundPosting {
                lines.append("到账账户（\(posting.accountCurrency)）入账 \(LedgerCurrency.display(posting.roundedAccountMinor, code: posting.accountCurrency))（1 \(posting.accountCurrency) = \(posting.accountRateToCNY) CNY）")
            }
            lines.append("按退款时的汇率快照折算，历史账单不随新汇率变化。")
            explanation = lines.joined(separator: "\n")
            return
        }

        guard entry.currencyCode != "CNY",
              let original = entry.originalAmountMinor, original > 0,
              let rate = entry.exchangeRate else { return nil }
        let signedOriginal = original - (entry.originalDiscountMinor ?? 0)
        let change: Int64
        if currency == entry.currencyCode {
            change = entry.kind == .expense ? -signedOriginal : signedOriginal
        } else if currency == "CNY" {
            let base = entry.kind == .expense ? entry.expensePaidMinor : entry.amountMinor
            change = entry.kind == .expense ? -base : base
        } else {
            return nil
        }
        id = entry.id
        sourceCurrency = entry.currencyCode
        sourceMinor = original
        destinationCurrency = "CNY"
        destinationMinor = entry.amountMinor
        accountCurrency = currency
        accountChange = change
        lockedRate = rate
        let lhs = LedgerCurrency.display(original, code: entry.currencyCode)
        let rhs = LedgerCurrency.display(entry.amountMinor, code: "CNY")
        formula = "\(lhs) × \(rate) = \(rhs)"
        let kindLabel = entry.kind == .refund ? "外币退款" : entry.kind == .income ? "外币收入" : "外币支出"
        explanation = [
            "\(kindLabel) \(lhs) → 折算本位币 \(rhs)",
            "锁定汇率 1 \(entry.currencyCode) = \(rate) CNY",
            formula,
            "按交易时的汇率快照折算，历史账单不随新汇率变化。"
        ].joined(separator: "\n")
    }
}

public enum LedgerCurrency {
    public static let codes = LedgerRateValidation.codes
    public static func name(_ code: String) -> String {
        ["CNY": "人民币", "USD": "美元", "HKD": "港币", "GBP": "英镑"][code] ?? code
    }
    public static func symbol(_ code: String) -> String {
        ["CNY": "¥", "USD": "$", "HKD": "HK$", "GBP": "£"][code] ?? code
    }
    public static func convert(_ minor: Int64, rate text: String) -> Int64? {
        LedgerRateValidation.convert(minor, rate: text)
    }
    public static func convertSigned(_ minor: Int64, rate text: String) -> Int64? {
        guard convert(0, rate: text) == 0, var multiplier = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        var amount = Decimal(minor), result = Decimal(), rounded = Decimal()
        guard NSDecimalMultiply(&result, &amount, &multiplier, .plain) == .noError else { return nil }
        NSDecimalRound(&rounded, &result, 0, .plain)
        guard rounded >= Decimal(Int64.min), rounded <= Decimal(Int64.max) else { return nil }
        return NSDecimalNumber(decimal: rounded).int64Value
    }

    public static func isValidCustomRate(_ rate: String, for code: String) -> Bool {
        LedgerRateValidation.isValidCustomRate(rate, for: code)
    }
    public static func reciprocalRate(_ text: String) -> String? {
        guard convert(0, rate: text) == 0, var divisor = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        var one = Decimal(1), result = Decimal()
        let status = NSDecimalDivide(&result, &one, &divisor, .plain)
        guard status == .noError || status == .lossOfPrecision else { return nil }
        var rounded = Decimal()
        NSDecimalRound(&rounded, &result, 8, .plain)
        return roundedRate(NSDecimalNumber(decimal: rounded).stringValue, precision: 8)
    }
    public static func isObservedForeignCashPair(_ from: String, _ to: String) -> Bool {
        (from == "HKD" && to == "GBP") || (from == "GBP" && to == "HKD")
    }
    public static func supportsObservedCashTransfer(_ from: String, _ to: String) -> Bool {
        (from == "CNY" && ["USD", "HKD", "GBP"].contains(to)) ||
        (["USD", "HKD", "GBP"].contains(from) && to == "CNY") || isObservedForeignCashPair(from, to)
    }
    public static func crossRate(sourceBaseRate: String, destinationBaseRate: String) -> String? {
        // Base quotes supplied by the local cache are rounded. Preserve the
        // computed snapshot; do not invent hidden precision from a reference UI.
        guard convert(0, rate: sourceBaseRate) == 0, convert(0, rate: destinationBaseRate) == 0,
              var source = Decimal(string: sourceBaseRate, locale: Locale(identifier: "en_US_POSIX")),
              var destination = Decimal(string: destinationBaseRate, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        var result = Decimal()
        let status = NSDecimalDivide(&result, &source, &destination, .plain)
        guard status == .noError || status == .lossOfPrecision else { return nil }
        var rounded = Decimal()
        NSDecimalRound(&rounded, &result, 8, .plain)
        return roundedRate(NSDecimalNumber(decimal: rounded).stringValue, precision: 8)
    }
    public static func display(_ minor: Int64, code: String) -> String {
        Money.display(minor).replacingOccurrences(of: "¥", with: symbol(code))
    }
    public static func displayEntryAmount(_ entry: LedgerEntry) -> String {
        if let cross = entry.crossCurrencyRefund, cross.roundedTargetMinor == 0 {
            return display(cross.sourceMinor, code: cross.sourceCurrency)
        }
        if let original = entry.originalAmountMinor { return display(original, code: entry.currencyCode) }
        return display(entry.amountMinor, code: entry.kind == .balanceAdjustment ? entry.currencyCode : "CNY")
    }
    // DZ: source detail compares the record currency to the current book,
    // global search currency, or the selected account's currency. It does not
    // hide the quote merely because an amount was edited.
    public static func displayConversion(_ entry: LedgerEntry, to comparisonCode: String) -> LedgerDisplayConversion? {
        guard codes.contains(comparisonCode), entry.currencyCode != comparisonCode else { return nil }
        if let leg = entry.foreignTransfer, leg.destinationCurrencyCode == comparisonCode,
           convert(0, rate: leg.destinationRate) == 0 {
            return LedgerDisplayConversion(amountMinor: leg.destinationAmountMinor, currencyCode: comparisonCode, rate: leg.destinationRate)
        }
        if let leg = entry.foreignTransfer, leg.hasSourceSnapshot,
           leg.sourceCurrencyCode == comparisonCode, let native = leg.sourceAmountMinor, native > 0,
           let rate = leg.sourceRate, convert(entry.amountMinor, rate: rate) == native {
            return LedgerDisplayConversion(amountMinor: native, currencyCode: comparisonCode, rate: rate)
        }
        if comparisonCode == "CNY", entry.originalAmountMinor != nil,
           let rate = entry.exchangeRate, convert(0, rate: rate) == 0 {
            return LedgerDisplayConversion(amountMinor: entry.amountMinor, currencyCode: comparisonCode, rate: rate)
        }
        return nil
    }
    public static func displayEntryFee(_ entry: LedgerEntry) -> String {
        if let original = entry.originalFeeMinor { return display(original, code: entry.currencyCode) }
        return Money.display(entry.feeMinor)
    }
    public static func displayEntryDiscount(_ entry: LedgerEntry) -> String {
        if let original = entry.originalDiscountMinor { return display(original, code: entry.currencyCode) }
        return Money.display(entry.discountMinor)
    }
    public static func displayEntryExpensePaid(_ entry: LedgerEntry) -> String {
        if entry.foreignExpensePaidMinor != nil, let gross = entry.originalAmountMinor,
           let discount = entry.originalDiscountMinor {
            return display(gross - discount, code: entry.currencyCode)
        }
        return Money.display(entry.expensePaidMinor)
    }
    /// Local accounting references. Bill dates determine priority, so editing
    /// an old note cannot promote its quote. The list is rebuilt from this book.
    public static func offlineReferenceRate(_ code: String, bookID: UUID, entries: [LedgerEntry],
                                     accounts: [LedgerAccount], now: Date) -> String? {
        guard codes.contains(code) else { return nil }
        if code == "CNY" { return "1.00000000" }
        let historical = entries.filter {
            $0.bookID == bookID && $0.currencyCode == code && $0.date <= now
        }.sorted {
            $0.date == $1.date ? $0.id.uuidString < $1.id.uuidString : $0.date > $1.date
        }
        for entry in historical {
            if let original = entry.originalAmountMinor, original > 0, entry.amountMinor > 0,
               let rate = entry.exchangeRate, rate.utf8.count <= 32,
               convert(original, rate: rate) == entry.amountMinor {
                return rate
            }
        }
        let localAccounts = accounts.filter {
            $0.bookID == bookID && $0.currencyCode == code && !$0.isArchived && !$0.isHidden
        }.sorted {
            $0.sortOrder == $1.sortOrder ? $0.id.uuidString < $1.id.uuidString : $0.sortOrder < $1.sortOrder
        }
        for account in localAccounts {
            if let rate = account.assetValuationRate, rate.utf8.count <= 32,
               convert(1, rate: rate) != nil {
                return rate
            }
        }
        return nil
    }

    public static func roundedRate(_ text: String, precision: Int) -> String? {
        guard (6...10).contains(precision), convert(0, rate: text) == 0,
              var value = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        var rounded = Decimal()
        NSDecimalRound(&rounded, &value, precision, .plain)
        guard rounded > 0 else { return nil }
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.minimumFractionDigits = precision
        formatter.maximumFractionDigits = precision
        guard let formatted = formatter.string(from: NSDecimalNumber(decimal: rounded)), convert(0, rate: formatted) == 0 else { return nil }
        return formatted
    }
    public static func rate(original: Int64, converted: Int64, precision: Int = 8) -> String? {
        guard original > 0, converted > 0, (6...10).contains(precision) else { return nil }
        var a = Decimal(converted), b = Decimal(original), value = Decimal(), rounded = Decimal()
        let status = NSDecimalDivide(&value, &a, &b, .plain)
        guard status == .noError || status == .lossOfPrecision else { return nil }
        NSDecimalRound(&rounded, &value, precision, .plain)
        let text = NSDecimalNumber(decimal: rounded).stringValue
        guard convert(original, rate: text) == converted else { return nil }
        return text
    }

    /// Searches 8...10 decimal places for a rate where `convert(original, rate:) == converted`.
    public static func exactRate(original: Int64, converted: Int64) -> String? {
        guard original > 0, converted > 0 else { return nil }
        for precision in 8...10 {
            guard let candidate = rate(original: original, converted: converted, precision: precision) else { continue }
            if let formatted = roundedRate(candidate, precision: precision),
               convert(original, rate: formatted) == converted {
                return formatted
            }
            return candidate
        }
        return nil
    }

    /// Computes formatted `numerator / denominator` at `precision` decimal places without requiring exact minor-unit roundtrip.
    public static func roundedRatio(numerator: Int64, denominator: Int64, precision: Int = 8) -> String? {
        guard numerator > 0, denominator > 0, (6...10).contains(precision) else { return nil }
        var a = Decimal(numerator), b = Decimal(denominator), value = Decimal(), rounded = Decimal()
        let status = NSDecimalDivide(&value, &a, &b, .plain)
        guard status == .noError || status == .lossOfPrecision else { return nil }
        NSDecimalRound(&rounded, &value, precision, .plain)
        return roundedRate(NSDecimalNumber(decimal: rounded).stringValue, precision: precision)
    }

    /// Derives the implied foreign-to-CNY reference quote (`1 Foreign = X CNY`) from entered source and target amounts.
    public static func baseRateToCNY(fromCurrency: String, toCurrency: String,
                                     sourceMinor: Int64, targetMinor: Int64,
                                     sourceBaseRate: String? = nil) -> (currencyCode: String, rateToCNY: String)? {
        guard fromCurrency != toCurrency, sourceMinor > 0, targetMinor > 0,
              codes.contains(fromCurrency), codes.contains(toCurrency) else { return nil }
        if fromCurrency != "CNY" && toCurrency == "CNY" {
            guard let rate = exactRate(original: sourceMinor, converted: targetMinor)
                    ?? roundedRatio(numerator: targetMinor, denominator: sourceMinor),
                  isValidCustomRate(rate, for: fromCurrency) else { return nil }
            return (fromCurrency, rate)
        }
        if fromCurrency == "CNY" && toCurrency != "CNY" {
            guard let rate = exactRate(original: targetMinor, converted: sourceMinor)
                    ?? roundedRatio(numerator: sourceMinor, denominator: targetMinor),
                  isValidCustomRate(rate, for: toCurrency) else { return nil }
            return (toCurrency, rate)
        }
        let trimmedSourceBase = sourceBaseRate?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmedSourceBase.isEmpty, convert(0, rate: trimmedSourceBase) == 0,
              var sourceMultiplier = Decimal(string: trimmedSourceBase, locale: Locale(identifier: "en_US_POSIX")) else {
            return nil
        }
        var src = Decimal(sourceMinor), cnyTotal = Decimal(), dst = Decimal(targetMinor), rawRate = Decimal(), rounded = Decimal()
        guard NSDecimalMultiply(&cnyTotal, &src, &sourceMultiplier, .plain) == .noError else { return nil }
        let status = NSDecimalDivide(&rawRate, &cnyTotal, &dst, .plain)
        guard status == .noError || status == .lossOfPrecision else { return nil }
        NSDecimalRound(&rounded, &rawRate, 8, .plain)
        guard let formatted = roundedRate(NSDecimalNumber(decimal: rounded).stringValue, precision: 8),
              isValidCustomRate(formatted, for: toCurrency) else { return nil }
        return (toCurrency, formatted)
    }
}

extension LedgerEntry {
    // CN: USD2 less USD1 posts round(USD1 * rate), not the difference
    // between two independently rounded base-currency components.
    public var foreignExpensePaidMinor: Int64? {
        guard kind == .expense, currencyCode == "USD", let gross = originalAmountMinor,
              let discount = originalDiscountMinor, gross > 0, discount > 0, discount <= gross,
              let rate = exchangeRate, LedgerCurrency.convert(gross, rate: rate) == amountMinor,
              LedgerCurrency.convert(discount, rate: rate) == discountMinor else { return nil }
        return LedgerCurrency.convert(gross - discount, rate: rate)
    }
    public var expensePaidMinor: Int64 { foreignExpensePaidMinor ?? max(0, amountMinor - discountMinor) }
}

public enum LedgerAccountValuation {
    public static func supportsObservedTransferEndpoints(from: LedgerAccount, to: LedgerAccount) -> Bool {
        if from.kind == .cash && to.kind == .cash {
            return LedgerCurrency.supportsObservedCashTransfer(from.currencyCode, to.currencyCode)
        }
        if supportsObservedCreditRepayment(from: from, to: to) { return true }
        // Original Mac samples confirm CNY savings cards with HKD and USD cash in both directions.
        let bank = from.kind == .bank ? from : to
        let cash = from.kind == .cash ? from : to
        return bank.kind == .bank && bank.displayType.title == "储蓄卡" && bank.currencyCode == "CNY" &&
            cash.kind == .cash && ["HKD", "USD"].contains(cash.currencyCode)
    }
    public static func supportsObservedCreditRepayment(from: LedgerAccount, to: LedgerAccount) -> Bool {
        from.kind == .cash && from.currencyCode == "HKD" && to.kind == .credit &&
            to.currencyCode == "CNY" && to.displayType.title == "信用卡"
    }
    public static func baseMinor(_ native: Int64, account: LedgerAccount) -> Int64? {
        if account.currencyCode == "CNY" || native == 0 { return native }
        return LedgerCurrency.convertSigned(native, rate: account.assetValuationRate ?? "")
    }
    // Native account movements use original cents; statistics retain base cents.
    public static func nativeOrdinaryAmount(_ entry: LedgerEntry, account: LedgerAccount) -> Int64? {
        if let fx = entry.importedRefundFX {
            guard entry.kind == .refund, entry.currencyCode == "CNY", entry.accountID == account.id,
                  account.currencyCode != "CNY",
                  fx.sourceAmountMinor > 0, LedgerCurrency.convert(fx.sourceAmountMinor, rate: fx.rateToCNY) == entry.amountMinor,
                  entry.originalAmountMinor == nil, entry.exchangeRate == nil, entry.sourceExpenseID != nil,
                  entry.fromAccountID == nil, entry.toAccountID == nil, entry.feeMinor == 0, entry.feeAccountID == nil,
                  entry.discountMinor == 0, entry.discountAccountID == nil, !entry.isSplitGroupMember,
                  entry.relatedLoanAccountID == nil, !entry.isReimbursable, entry.reimbursementStatus == .none,
                  entry.reimbursementAmountMinor == 0, !entry.isReimbursementAdjustment else { return nil }
            if let posting = entry.thirdCurrencyRefundPosting {
                guard posting.accountCurrency == account.currencyCode, let conversion = fx.conversionToCNY,
                      posting.isValid(refund: conversion, supportedCurrencies: LedgerCurrency.codes) else { return nil }
                return posting.roundedAccountMinor
            }
            guard account.currencyCode == fx.sourceCurrencyCode else { return nil }
            return fx.sourceAmountMinor
        }
        guard account.currencyCode != "CNY", [.expense, .income, .refund].contains(entry.kind),
              entry.accountID == account.id,
              let original = entry.originalAmountMinor,
              (original > 0 || (original == 0 && entry.kind == .refund && entry.thirdCurrencyRefundPosting != nil && entry.crossCurrencyRefund != nil)),
              let rate = entry.exchangeRate,
              (entry.currencyCode == account.currencyCode || entry.thirdCurrencyRefundPosting?.accountCurrency == account.currencyCode),
              (LedgerCurrency.convert(original, rate: rate) == entry.amountMinor ||
               (entry.crossCurrencyRefund.map { $0.isValid(supportedCurrencies: LedgerCurrency.codes) && $0.targetCurrency == entry.currencyCode && $0.targetRateToCNY == rate && $0.roundedTargetMinor == original && $0.baseMinor == entry.amountMinor } == true)), entry.amountMinor > 0,
              entry.fromAccountID == nil, entry.toAccountID == nil, entry.feeMinor == 0,
              entry.feeAccountID == nil, entry.discountMinor == 0, entry.discountAccountID == nil,
              !entry.isSplitGroupMember,
              (entry.kind == .refund ? entry.sourceExpenseID != nil : entry.sourceExpenseID == nil),
              entry.relatedLoanAccountID == nil,
              !entry.isReimbursable, entry.reimbursementStatus == .none, entry.reimbursementAmountMinor == 0,
              !entry.isReimbursementAdjustment else { return nil }
        if let posting = entry.thirdCurrencyRefundPosting {
            guard let cross = entry.crossCurrencyRefund, posting.accountCurrency == account.currencyCode,
                  posting.isValid(refund: cross, supportedCurrencies: LedgerCurrency.codes) else { return nil }
            return posting.roundedAccountMinor
        }
        return original
    }
    // CG/CX/DW/DZ: CNY and the three observed foreign cash currencies.
    // Both retain independent account valuation and a saved rate snapshot.
    public static func nativeTransferAmount(_ entry: LedgerEntry, account: LedgerAccount) -> Int64? {
        guard let transfer = entry.foreignTransfer, entry.kind == .transfer,
              account.kind == .cash, account.currencyCode != "CNY", LedgerCurrency.codes.contains(account.currencyCode),
              entry.fromAccountID != nil, entry.fromAccountID != entry.toAccountID,
              entry.amountMinor > 0, transfer.destinationAmountMinor > 0,
              entry.accountID == nil, entry.feeMinor == 0, entry.feeAccountID == nil,
              entry.discountMinor == 0, entry.discountAccountID == nil, entry.originalFeeMinor == nil, entry.originalDiscountMinor == nil,
              !entry.isSplitGroupMember, entry.attachmentPaths.isEmpty, entry.location == nil,
              entry.sourceExpenseID == nil, entry.relatedLoanAccountID == nil,
              !entry.isReimbursable, entry.reimbursementStatus == .none, entry.reimbursementAmountMinor == 0,
              entry.reimbursementBatchID == nil, entry.reimbursementAllocations == nil, entry.reimbursementSettled == nil,
              entry.reimbursementAdjustmentReceiptID == nil, entry.refundIncomeExcluded == nil,
              !entry.excludeFromIncomeExpense, !entry.excludeFromBudget else { return nil }
        if transfer.hasSourceSnapshot {
            guard entry.currencyCode == "CNY", entry.originalAmountMinor == nil, entry.exchangeRate == nil,
                  transfer.destinationCurrencyCode == "CNY", transfer.destinationAmountMinor == entry.amountMinor,
                  transfer.destinationRate == "1.00000000", transfer.sourceCurrencyCode == "HKD",
                  account.id == entry.fromAccountID, account.currencyCode == "HKD",
                  let sourceAmount = transfer.sourceAmountMinor, sourceAmount > 0, let sourceRate = transfer.sourceRate,
                  LedgerCurrency.convert(entry.amountMinor, rate: sourceRate) == sourceAmount else { return nil }
            return sourceAmount
        }
        if account.id == entry.toAccountID, transfer.destinationCurrencyCode == account.currencyCode,
           entry.currencyCode == "CNY", entry.originalAmountMinor == nil, entry.exchangeRate == nil,
           LedgerCurrency.convert(entry.amountMinor, rate: transfer.destinationRate) == transfer.destinationAmountMinor {
            return transfer.destinationAmountMinor
        }
        if account.id == entry.fromAccountID, transfer.destinationCurrencyCode == "CNY",
           entry.currencyCode == account.currencyCode, let original = entry.originalAmountMinor, original > 0,
           entry.exchangeRate == transfer.destinationRate, transfer.destinationAmountMinor == entry.amountMinor,
           LedgerCurrency.convert(original, rate: transfer.destinationRate) == entry.amountMinor {
            return original
        }
        // EE: only the two runtime-observed HKD/GBP cash directions. Base
        // valuation and the independently rounded destination leg stay distinct.
        if LedgerCurrency.isObservedForeignCashPair(entry.currencyCode, transfer.destinationCurrencyCode),
           let original = entry.originalAmountMinor, original > 0, let baseRate = entry.exchangeRate,
           LedgerCurrency.convert(original, rate: baseRate) == entry.amountMinor,
           LedgerCurrency.convert(original, rate: transfer.destinationRate) == transfer.destinationAmountMinor {
            if account.id == entry.fromAccountID, account.currencyCode == entry.currencyCode { return original }
            if account.id == entry.toAccountID, account.currencyCode == transfer.destinationCurrencyCode { return transfer.destinationAmountMinor }
        }
        return nil
    }
    public static func nativePostingAmount(_ entry: LedgerEntry, account: LedgerAccount) -> Int64? {
        nativeOrdinaryAmount(entry, account: account) ?? nativeTransferAmount(entry, account: account)
    }
    // CR establishes nominal conversion. The posting account remains the
    // transfer endpoint that originally paid the fee.
    static func supportsBatchCashTransfer(_ entry: LedgerEntry, in document: LedgerDocument,
                                          requiresSelectableAccounts: Bool = true) -> Bool {
        func supportedAccount(_ account: LedgerAccount) -> Bool {
            guard account.kind == .cash, account.currencyCode == "CNY", account.bookID == entry.bookID else { return false }
            return !requiresSelectableAccounts || (!account.isArchived && !account.isHidden && account.selectableForRecords != false)
        }
        guard entry.kind == .transfer, entry.amountMinor > 0, entry.feeMinor >= 0,
              ["CNY", "USD"].contains(entry.currencyCode), entry.accountID == nil,
              let source = document.accounts.first(where: { $0.id == entry.fromAccountID }),
              let destination = document.accounts.first(where: { $0.id == entry.toAccountID }), source.id != destination.id,
              supportedAccount(source), supportedAccount(destination),
              entry.feeMinor > 0 ? (entry.feeAccountID == source.id || entry.feeAccountID == destination.id)
                  : entry.feeAccountID == nil,
              entry.discountMinor == 0, entry.discountAccountID == nil,
              entry.originalDiscountMinor == nil, entry.foreignTransfer == nil, entry.categoryID == nil,
              document.books.contains(where: { $0.id == entry.bookID && $0.currencyCode == "CNY" }),
              !entry.isSplitGroupMember, entry.tagIDs.isEmpty, entry.attachmentPaths.isEmpty, entry.location == nil,
              entry.sourceExpenseID == nil, entry.relatedLoanAccountID == nil,
              !entry.isReimbursable, entry.reimbursementStatus == .none, entry.reimbursementAmountMinor == 0,
              entry.reimbursementBatchID == nil, entry.reimbursementAllocations == nil, entry.reimbursementSettled == nil,
              !entry.isReimbursementAdjustment, !entry.excludeFromIncomeExpense, !entry.excludeFromBudget,
              !document.entries.contains(where: {
                  $0.bookID == entry.bookID && ($0.sourceExpenseID == entry.id || $0.claimSourceIDs.contains(entry.id))
              }) else { return false }
        if entry.currencyCode == "CNY" {
            return entry.feeMinor > 0 && entry.originalAmountMinor == nil && entry.originalFeeMinor == nil && entry.exchangeRate == nil
        }
        guard document.schemaVersion >= 11, let nominal = entry.originalAmountMinor, nominal > 0,
              let rate = entry.exchangeRate,
              LedgerCurrency.convert(nominal, rate: rate) == entry.amountMinor else { return false }
        if entry.feeMinor == 0 { return entry.originalFeeMinor == nil }
        guard let fee = entry.originalFeeMinor, fee > 0 else { return false }
        return LedgerCurrency.convert(fee, rate: rate) == entry.feeMinor
    }
    // An executed transfer can outlive its recurring plan.
    private static func supportsRecurringTransferAmounts(_ entry: LedgerEntry, in document: LedgerDocument) -> Bool {
        guard document.schemaVersion >= LedgerRecurringDomain.foreignTransferSchemaVersion,
              entry.kind == .transfer, entry.accountID == nil, entry.foreignTransfer == nil,
              LedgerCurrency.codes.contains(entry.currencyCode), entry.currencyCode != "CNY",
              let nominal = entry.originalAmountMinor, nominal > 0, let rate = entry.exchangeRate,
              LedgerCurrency.convert(nominal, rate: rate) == entry.amountMinor, entry.amountMinor > 0,
              entry.fromAccountID != entry.toAccountID,
              (entry.originalDiscountMinor ?? 0) <= nominal else { return false }
        let extras = [(entry.originalFeeMinor, entry.feeMinor, entry.feeAccountID),
                      (entry.originalDiscountMinor, entry.discountMinor, entry.discountAccountID)]
        for (original, amount, accountID) in extras {
            if let original {
                guard original > 0, amount > 0, accountID != nil,
                      LedgerCurrency.convert(original, rate: rate) == amount else { return false }
            } else if amount != 0 || accountID != nil {
                return false
            }
        }
        let roles = [entry.fromAccountID, entry.toAccountID, entry.feeAccountID, entry.discountAccountID].compactMap { $0 }
        let accounts = LedgerRecurringLedger.context(in: document, activeBookID: entry.bookID).accounts
        return roles.allSatisfy { id in
            accounts.contains { $0.id == id && $0.bookID == entry.bookID && $0.currencyCode == "CNY" &&
                $0.kind.isSupportedOrdinaryAccount && !$0.isSharedAcrossBooks }
        }
    }

    static func validationError(in document: LedgerDocument) -> String? {
        for entry in document.entries where entry.originalFeeMinor != nil || (entry.kind == .transfer && entry.currencyCode != "CNY" && entry.feeMinor > 0) {
            if supportsRecurringTransferAmounts(entry, in: document) { continue }
            guard supportsBatchCashTransfer(entry, in: document, requiresSelectableAccounts: false),
                  entry.currencyCode == "USD" else {
                return "外币手续费的原币金额、汇率或现金账户关联不完整，已停止写入。"
            }
        }
        for entry in document.entries where entry.originalDiscountMinor != nil {
            if supportsRecurringTransferAmounts(entry, in: document) { continue }
            // The batch checks that each referenced file is readable. Reopening
            // the ledger checks references without touching attachment files.
            let tags = Set(entry.tagIDs)
            let validTags = tags.count == entry.tagIDs.count && tags.allSatisfy { id in
                document.tags.contains { $0.id == id && $0.isAvailable(in: entry.bookID) }
            }
            let images = Set(entry.attachmentPaths)
            let validImages = images.count == entry.attachmentPaths.count &&
                images.count <= LedgerImageStorage.maximumAttachmentCount && images.allSatisfy { path in
                    let parts = path.split(separator: "/", omittingEmptySubsequences: false)
                    return parts.count == 2 && parts.first == "attachments" &&
                        parts.last != "" && parts.last != "." && !path.contains("..")
                }
            guard document.schemaVersion >= 10, entry.foreignExpensePaidMinor != nil,
                  let account = document.accounts.first(where: { $0.id == entry.accountID }),
                  account.kind == .cash, account.currencyCode == "CNY", entry.discountAccountID == account.id,
                  account.bookID == entry.bookID || account.sharedAcrossBooks == true || entry.retainsPosting(to: account.id),
                  document.books.contains(where: { $0.id == entry.bookID && $0.currencyCode == "CNY" }),
                  entry.fromAccountID == nil, entry.toAccountID == nil, entry.feeMinor == 0, entry.feeAccountID == nil,
                  !entry.isSplitGroupMember, validTags, validImages,
                  images.isEmpty || account.bookID == entry.bookID, entry.location == nil,
                  entry.sourceExpenseID == nil, entry.relatedLoanAccountID == nil,
                  !entry.isReimbursable, entry.reimbursementStatus == .none, entry.reimbursementAmountMinor == 0,
                  entry.reimbursementBatchID == nil, entry.reimbursementAllocations == nil, entry.reimbursementSettled == nil,
                  !entry.isReimbursementAdjustment, !entry.excludeFromIncomeExpense, !entry.excludeFromBudget,
                  !document.entries.contains(where: {
                      $0.bookID == entry.bookID && ($0.sourceExpenseID == entry.id || $0.claimSourceIDs.contains(entry.id))
                  }) else {
                return "外币优惠的原币金额、汇率或现金账户关联不完整，已停止写入。"
            }
        }
        for entry in document.entries where entry.foreignTransfer != nil {
            let tagIDs = Set(entry.tagIDs)
            guard document.schemaVersion >= 9,
                  tagIDs.count == entry.tagIDs.count,
                  tagIDs.allSatisfy({ id in document.tags.contains { $0.id == id && $0.isAvailable(in: entry.bookID) } }),
                  entry.foreignTransfer?.hasSourceSnapshot != true || document.schemaVersion >= 12,
                  let source = document.accounts.first(where: { $0.id == entry.fromAccountID }),
                  source.bookID == entry.bookID || source.sharedAcrossBooks == true,
                  let destination = document.accounts.first(where: { $0.id == entry.toAccountID }),
                  supportsObservedTransferEndpoints(from: source, to: destination),
                  entry.foreignTransfer?.hasSourceSnapshot != true || supportsObservedCreditRepayment(from: source, to: destination),
                  (source.currencyCode == "CNY" && nativeTransferAmount(entry, account: destination) != nil) ||
                  (destination.currencyCode == "CNY" && nativeTransferAmount(entry, account: source) != nil) ||
                  (LedgerCurrency.isObservedForeignCashPair(source.currencyCode, destination.currencyCode) &&
                   nativeTransferAmount(entry, account: source) != nil && nativeTransferAmount(entry, account: destination) != nil),
                  destination.bookID == entry.bookID || destination.sharedAcrossBooks == true,
                  document.books.contains(where: { $0.id == entry.bookID && $0.currencyCode == "CNY" }),
                  !document.entries.contains(where: { $0.sourceExpenseID == entry.id || $0.claimSourceIDs.contains(entry.id) }) else {
                return "跨币种转账的原币金额、汇率或账户关联不完整，已停止写入。"
            }
        }

        for account in document.accounts {
            guard LedgerCurrency.codes.contains(account.currencyCode), account.openingCurrencyCode.map(LedgerCurrency.codes.contains) ?? true else { return "账户币种无法识别。" }
            if account.currencyCode == "CNY" { continue }
            let rows = document.entries.filter { entry in
                [entry.accountID, entry.fromAccountID, entry.toAccountID, entry.feeAccountID, entry.discountAccountID].contains(account.id)
            }
            guard account.kind != .credit, account.kind != .loan,
                  rows.allSatisfy({ $0.kind == .balanceAdjustment || nativePostingAmount($0, account: account) != nil }) else { return "外币账户包含尚未支持换算的交易，已停止写入。" }
            if account.nativeOpeningBalanceMinor == 0 && rows.isEmpty { continue }
            guard let rate = account.assetValuationRate, LedgerCurrency.convert(0, rate: rate) == 0,
                  baseMinor(account.nativeOpeningBalanceMinor, account: account) != nil else { return "外币账户缺少有效换算汇率或金额超出范围，已停止写入。" }
            let nativeResets = rows.filter { $0.kind == .balanceAdjustment && $0.accountID == account.id && $0.currencyCode == account.currencyCode }
            guard nativeResets.allSatisfy({ baseMinor($0.amountMinor, account: account) != nil }) else { return "外币账户余额换算超出支持范围，已停止写入。" }
        }
        return nil
    }
}
