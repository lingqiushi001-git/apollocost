import Foundation

/// Isolated search-string policy. Retained raw strings are limited to ordinary
/// CNY records. Lookup also supports canonical principals of posted transfers.
enum LedgerPriceSearchPolicy {
    enum Kind: String, Codable, Sendable {
        case expense, income, transfer
    }

    struct Context: Codable, Equatable, Sendable {
        var kind: Kind
        var currencyCode: String = "CNY"
        var amountMinor: Int64
        var discountMinor: Int64 = 0
    }

    enum Provenance: Equatable, Sendable {
        /// The host supplies a captured/retained price string, not UI formatting.
        case trustedRaw
        /// Historical records have no recoverable original lexical form.
        case canonicalMissingRaw
        /// An alleged raw representation failed syntax or amount binding.
        case canonicalRejectedRaw
    }

    struct ResolvedPrice: Equatable, Sendable {
        let text: String
        let provenance: Provenance
    }

    struct Query: Equatable, Sendable {
        let normalized: String
        let exactCandidates: [String]
    }

    static let maximumTextLength = 64

    /// Match exactly the branch strings proven at source 0x10045e04c/0x10045e068.
    /// This is one amount alternative; the host retains its text OR and all
    /// independent book/account/date/minimum/maximum predicates.
    static func matches(_ price: ResolvedPrice, query: Query, fuzzy: Bool) -> Bool {
        fuzzy ? price.text.contains(query.normalized) : query.exactCandidates.contains(price.text)
    }

    /// Source Scanner.scanFloat + isAtEnd gates the exact candidate array only
    /// (0x10004e458/0x10045c074), not the fuzzy normalization branch. Its Float
    /// is only an acceptance flag; never use it as a price value.
    static func query(_ raw: String, locale: Locale = .current) -> Query? {
        guard !raw.isEmpty, raw.utf8.count <= maximumTextLength else { return nil }
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.groupingSeparator = ""
        formatter.decimalSeparator = "."
        formatter.numberStyle = .decimal
        guard let number = formatter.number(from: raw.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 16
        formatter.minimumIntegerDigits = 1
        guard let normalized = formatter.string(from: number), !normalized.isEmpty,
              normalized.utf8.count <= maximumTextLength else { return nil }
        let scanner = Scanner(string: raw)
        let isPureFloat = scanner.scanFloat() != nil && scanner.isAtEnd
        return Query(normalized: normalized, exactCandidates: isPureFloat ? exactVariants(normalized) : [])
    }

    /// Source limit6 adds a decimal point when absent, then one zero per round.
    /// It produces seven equal-value lexical forms, never 12 -> 120.
    static func exactVariants(_ normalized: String) -> [String] {
        guard !normalized.isEmpty, normalized.utf8.count <= maximumTextLength else { return [] }
        var value = normalized.hasSuffix(".") ? String(normalized.dropLast()) : normalized
        guard !value.isEmpty else { return [] }
        var values = [value]
        if !value.contains(".") { value += "." }
        for _ in 0..<6 { value += "0"; values.append(value) }
        return values
    }

    /// A raw price is already the stored/net source price, not gross editor text.
    /// It must bind exactly to the known minor amount. Nil never gets upgraded
    /// to trustedRaw: fallback remains visibly typed as local compatibility.
    static func resolve(context: Context, trustedRawPriceText: String?) -> ResolvedPrice? {
        guard let priceMinor = priceMinor(context) else { return nil }
        if let raw = trustedRawPriceText, parseMinor(raw) == priceMinor {
            return ResolvedPrice(text: raw, provenance: .trustedRaw)
        }
        return ResolvedPrice(text: canonical(priceMinor), provenance: trustedRawPriceText == nil ? .canonicalMissingRaw : .canonicalRejectedRaw)
    }

    static func resolveTransferPrincipal(_ minor: Int64) -> ResolvedPrice? {
        guard minor >= 0 else { return nil }
        return ResolvedPrice(text: canonical(minor), provenance: .canonicalMissingRaw)
    }

    /// Prospective adapter for a host's actually captured input only. This does
    /// not observe a UI setter, infer capture provenance, or persist anything.
    /// Financial acceptance must precede this metadata-only operation.
    static func captureInput(context: Context, rawAmountText: String) -> ResolvedPrice? {
        guard let expected = priceMinor(context), let gross = sourceInput(rawAmountText),
              parseMinor(gross) == context.amountMinor else { return nil }
        let price: String
        if context.kind == .expense && context.discountMinor > 0 {
            guard let net = subtractDecimalStrings(gross, canonical(context.discountMinor)) else { return nil }
            price = net
        } else { price = gross }
        guard parseMinor(price) == expected else { return nil }
        return ResolvedPrice(text: price, provenance: .trustedRaw)
    }

    /// Proven source ordinary writer cleanup: comma/ASCII plus/minus removed;
    /// lone dot becomes zero, ending dot removed, leading dot receives zero.
    /// This preserves lexical zeros; it is never a financial input validator.
    static func sourceInput(_ raw: String) -> String? {
        guard !raw.isEmpty, raw.utf8.count <= maximumTextLength else { return nil }
        var value = raw.replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "+", with: "").replacingOccurrences(of: "-", with: "")
        if value == "." { value = "0" }
        if value.hasSuffix(".") { value.removeLast() }
        if value.hasPrefix(".") { value = "0" + value }
        guard parseMinor(value) != nil else { return nil }
        return value
    }

    /// Bounded valid-CNY subset of source NSString category implementation
    /// 0x10008cae8: remove commas, literal empty/"0" RHS returns unchanged LHS;
    /// otherwise NSDecimalNumber subtraction -> stringValue, with no formatter.
    /// Invalid/negative/unsupported precision is rejected here rather than
    /// emulating the source's NaN fallback outside this adapter's contract.
    static func subtractDecimalStrings(_ lhs: String, _ rhs: String) -> String? {
        guard lhs.utf8.count <= maximumTextLength, rhs.utf8.count <= maximumTextLength else { return nil }
        var left = lhs.replacingOccurrences(of: ",", with: "")
        let right = rhs.replacingOccurrences(of: ",", with: "")
        if left.isEmpty { left = "0" }
        guard let leftMinor = parseMinor(left) else { return nil }
        if right.isEmpty || right == "0" { return left }
        guard let rightMinor = parseMinor(right), leftMinor >= rightMinor else { return nil }
        let decimalLocale = Locale(identifier: "en_US_POSIX")
        let a = NSDecimalNumber(string: left, locale: decimalLocale)
        let b = NSDecimalNumber(string: right, locale: decimalLocale)
        guard a != .notANumber, b != .notANumber else { return nil }
        let text = a.subtracting(b).stringValue
        let expected = leftMinor.subtractingReportingOverflow(rightMinor)
        guard !expected.overflow, parseMinor(text) == expected.partialValue else { return nil }
        return text
    }

    /// Exact nonnegative two-minor-unit parser. Additional fractional zeros are
    /// accepted only as lexical padding; real third-place precision is refused.
    /// It never round-trips Int64 through Double/Float/NumberFormatter.
    static func parseMinor(_ text: String) -> Int64? {
        let bytes = Array(text.utf8)
        guard !bytes.isEmpty, bytes.count <= maximumTextLength,
              bytes.allSatisfy({ (48...57).contains($0) || $0 == 46 }) else { return nil }
        let parts = bytes.split(separator: 46, omittingEmptySubsequences: false)
        guard parts.count <= 2, let integral = parts.first, !integral.isEmpty else { return nil }
        let fraction = parts.count == 2 ? Array(parts[1]) : []
        guard parts.count == 1 || !fraction.isEmpty,
              fraction.dropFirst(2).allSatisfy({ $0 == 48 }) else { return nil }
        var whole: UInt64 = 0
        for digit in integral {
            let mul = whole.multipliedReportingOverflow(by: 10)
            guard !mul.overflow else { return nil }
            let add = mul.partialValue.addingReportingOverflow(UInt64(digit - 48))
            guard !add.overflow else { return nil }
            whole = add.partialValue
        }
        let cents = (fraction.first.map { UInt64($0 - 48) } ?? 0) * 10 + (fraction.count > 1 ? UInt64(fraction[1] - 48) : 0)
        let mul = whole.multipliedReportingOverflow(by: 100)
        guard !mul.overflow else { return nil }
        let total = mul.partialValue.addingReportingOverflow(cents)
        guard !total.overflow, total.partialValue <= UInt64(Int64.max) else { return nil }
        return Int64(total.partialValue)
    }

    /// Explicit fixed local canonical policy for missing/unusable legacy raw:
    /// no grouping, no currency/direction symbols, only meaningful cents.
    private static func canonical(_ minor: Int64) -> String {
        let value = UInt64(minor)
        let whole = String(value / 100), cents = value % 100
        guard cents != 0 else { return whole }
        let fraction = cents < 10 ? "0" + String(cents) : String(cents)
        return whole + "." + (fraction.hasSuffix("0") ? String(fraction.dropLast()) : fraction)
    }

    private static func priceMinor(_ context: Context) -> Int64? {
        guard context.currencyCode == "CNY", context.amountMinor >= 0, context.discountMinor >= 0,
              context.discountMinor <= context.amountMinor else { return nil }
        switch context.kind {
        case .expense:
            let net = context.amountMinor.subtractingReportingOverflow(context.discountMinor)
            return net.overflow ? nil : net.partialValue
        case .income: return context.discountMinor == 0 ? context.amountMinor : nil
        case .transfer: return context.amountMinor
        }
    }
}

/// Optional search metadata, bound to the persisted amount and its price basis.
struct LedgerPriceSearchRepresentation: Codable, Equatable, Sendable {
    static let schemaVersion = 27
    let formatVersion: Int
    let text: String
    let context: LedgerPriceSearchPolicy.Context

    static func capture(_ input: String, context: LedgerPriceSearchPolicy.Context) -> Self? {
        guard let price = LedgerPriceSearchPolicy.captureInput(context: context, rawAmountText: input) else { return nil }
        return Self(formatVersion: 1, text: price.text, context: context)
    }

    func matches(_ current: LedgerPriceSearchPolicy.Context?) -> Bool {
        formatVersion == 1 && context == current &&
            LedgerPriceSearchPolicy.resolve(context: context, trustedRawPriceText: text)?.provenance == .trustedRaw
    }
}

extension LedgerEntry {
    /// The stored lexical form can survive a temporary reimbursement flag,
    /// but it is not used for searching while that flag is enabled.
    var retainedSearchPriceContext: LedgerPriceSearchPolicy.Context? {
        guard let priceKind = LedgerPriceSearchPolicy.Kind(rawValue: kind.rawValue),
              currencyCode == "CNY", originalAmountMinor == nil, foreignTransfer == nil,
              splitLines.isEmpty, sourceExpenseID == nil,
              !isReimbursementReceipt, !isReimbursementAdjustment, relatedLoanAccountID == nil,
              installmentPlanID == nil, installmentTermID == nil, installmentComponent == nil,
              retainedInstallmentContext == nil, !isRecurringOwned, externalRequestID == nil else { return nil }
        return .init(kind: priceKind, currencyCode: currencyCode, amountMinor: amountMinor,
                     discountMinor: kind == .expense ? discountMinor : 0)
    }

    var searchPriceContext: LedgerPriceSearchPolicy.Context? {
        isReimbursable ? nil : retainedSearchPriceContext
    }

    var resolvedSearchPrice: LedgerPriceSearchPolicy.ResolvedPrice? {
        if kind == .transfer, relatedLoanAccountID == nil, isRecurringOwned || originalAmountMinor != nil {
            return LedgerPriceSearchPolicy.resolveTransferPrincipal(originalAmountMinor ?? amountMinor)
        }
        guard let context = searchPriceContext else { return nil }
        let stored = priceSearchRepresentation.flatMap { $0.matches(context) ? $0.text : nil }
        return LedgerPriceSearchPolicy.resolve(context: context, trustedRawPriceText: stored)
    }
}
