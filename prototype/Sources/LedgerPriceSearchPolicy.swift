import Foundation

/// Isolated search-string policy. Retained raw strings are limited to ordinary
/// CNY records. Lookup also supports canonical principals of posted transfers.
extension LedgerPriceSearchPolicy {
    public enum Provenance: Equatable, Sendable {
        /// The host supplies a captured/retained price string, not UI formatting.
        case trustedRaw
        /// Historical records have no recoverable original lexical form.
        case canonicalMissingRaw
        /// An alleged raw representation failed syntax or amount binding.
        case canonicalRejectedRaw
    }

    public struct ResolvedPrice: Equatable, Sendable {
        public let text: String
        public let provenance: Provenance
    }

    public struct Query: Equatable, Sendable {
        public let normalized: String
        public let exactCandidates: [String]
    }

    /// Match exactly the branch strings proven at source 0x10045e04c/0x10045e068.
    /// This is one amount alternative; the host retains its text OR and all
    /// independent book/account/date/minimum/maximum predicates.
    public static func matches(_ price: ResolvedPrice, query: Query, fuzzy: Bool) -> Bool {
        fuzzy ? price.text.contains(query.normalized) : query.exactCandidates.contains(price.text)
    }

    /// Source Scanner.scanFloat + isAtEnd gates the exact candidate array only
    /// (0x10004e458/0x10045c074), not the fuzzy normalization branch. Its Float
    /// is only an acceptance flag; never use it as a price value.
    public static func query(_ raw: String, locale: Locale = .current) -> Query? {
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
    public static func exactVariants(_ normalized: String) -> [String] {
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
    public static func resolve(context: Context, trustedRawPriceText: String?) -> ResolvedPrice? {
        guard let priceMinor = priceMinor(context) else { return nil }
        if let raw = trustedRawPriceText, parseMinor(raw) == priceMinor {
            return ResolvedPrice(text: raw, provenance: .trustedRaw)
        }
        return ResolvedPrice(text: canonical(priceMinor), provenance: trustedRawPriceText == nil ? .canonicalMissingRaw : .canonicalRejectedRaw)
    }

    public static func resolveTransferPrincipal(_ minor: Int64) -> ResolvedPrice? {
        guard minor >= 0 else { return nil }
        return ResolvedPrice(text: canonical(minor), provenance: .canonicalMissingRaw)
    }

    /// Prospective adapter for a host's actually captured input only. This does
    /// not observe a UI setter, infer capture provenance, or persist anything.
    /// Financial acceptance must precede this metadata-only operation.
    public static func captureInput(context: Context, rawAmountText: String) -> ResolvedPrice? {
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
    public static func sourceInput(_ raw: String) -> String? {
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
    public static func subtractDecimalStrings(_ lhs: String, _ rhs: String) -> String? {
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

    /// Explicit fixed local canonical policy for missing/unusable legacy raw:
    /// no grouping, no currency/direction symbols, only meaningful cents.
    private static func canonical(_ minor: Int64) -> String {
        let value = UInt64(minor)
        let whole = String(value / 100), cents = value % 100
        guard cents != 0 else { return whole }
        let fraction = cents < 10 ? "0" + String(cents) : String(cents)
        return whole + "." + (fraction.hasSuffix("0") ? String(fraction.dropLast()) : fraction)
    }

}

extension LedgerPriceSearchRepresentation {
    public static func capture(_ input: String, context: LedgerPriceSearchPolicy.Context) -> Self? {
        guard let price = LedgerPriceSearchPolicy.captureInput(context: context, rawAmountText: input) else { return nil }
        return Self(formatVersion: 1, text: price.text, context: context)
    }
}

extension LedgerEntry {
    public var searchPriceContext: LedgerPriceSearchPolicy.Context? {
        isReimbursable ? nil : retainedSearchPriceContext
    }

    public var resolvedSearchPrice: LedgerPriceSearchPolicy.ResolvedPrice? {
        if kind == .transfer, relatedLoanAccountID == nil, isRecurringOwned || originalAmountMinor != nil {
            return LedgerPriceSearchPolicy.resolveTransferPrincipal(originalAmountMinor ?? amountMinor)
        }
        guard let context = searchPriceContext else { return nil }
        let stored = priceSearchRepresentation.flatMap { $0.matches(context) ? $0.text : nil }
        return LedgerPriceSearchPolicy.resolve(context: context, trustedRawPriceText: stored)
    }
}
