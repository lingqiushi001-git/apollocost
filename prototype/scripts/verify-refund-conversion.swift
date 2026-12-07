import Foundation

@main struct RefundConversionChecks {
    static func main() {
        var count = 0
        func check(_ ok: Bool, _ message: String) { guard ok else { fatalError(message) }; count += 1 }
        let cross = LedgerRefundConversion.convert(sourceMinor: 2, sourceRate: "7.20", targetRate: "0.85")
        check(cross?.roundedTargetMinor == 17, "avoid intermediate CNY rounding")
        check(cross?.targetMinorDecimal.hasPrefix("16.941176470588") == true, "retain unrounded target precision")
        let repeating = LedgerRefundConversion.convert(sourceMinor: 100, sourceRate: "1", targetRate: "3")
        check(repeating?.roundedTargetMinor == 33 && repeating?.targetMinorDecimal.hasPrefix("33.333333333333") == true, "retain recurring decimal")
        check(LedgerRefundConversion.convert(sourceMinor: 1, sourceRate: "1", targetRate: "2")?.roundedTargetMinor == 1, "round half minor unit once")
        check(LedgerRefundConversion.convert(sourceMinor: 100, sourceRate: "7.2", targetRate: "7.2")?.roundedTargetMinor == 100, "identity rate")
        check(LedgerRefundConversion.convert(sourceMinor: 0, sourceRate: "1", targetRate: "1") == nil, "reject zero amount")
        check(LedgerRefundConversion.convert(sourceMinor: -1, sourceRate: "1", targetRate: "1") == nil, "reject negative amount")
        for invalid in ["", "0", "-1", "NaN", "1e3", "1,2", "1.12345678901"] {
            check(LedgerRefundConversion.convert(sourceMinor: 100, sourceRate: invalid, targetRate: "1") == nil, "reject source rate " + invalid)
            check(LedgerRefundConversion.convert(sourceMinor: 100, sourceRate: "1", targetRate: invalid) == nil, "reject target rate " + invalid)
        }
        check(LedgerRefundConversion.convert(sourceMinor: Int64.max, sourceRate: "2", targetRate: "1") == nil, "reject target integer overflow")
        check(LedgerRefundConversion.convert(sourceMinor: 1, sourceRate: "0.0000000001", targetRate: "1") == nil, "reject positive conversion that rounds to zero")
        let currencies = ["CNY", "USD", "HKD", "GBP"]
        let snapshot = LedgerRefundConversionSnapshot.make(sourceCurrency: "GBP", targetCurrency: "USD", sourceMinor: 100,
            sourceRateToCNY: "9", targetRateToCNY: "7.2", supportedCurrencies: currencies)
        check(snapshot?.conversion.roundedTargetMinor == 125 && snapshot?.baseMinor == 900, "snapshot captures target and CNY amounts")
        let data = try! JSONEncoder().encode(snapshot!)
        let decoded = try! JSONDecoder().decode(LedgerRefundConversionSnapshot.self, from: data)
        check(decoded.isValid(supportedCurrencies: currencies), "snapshot remains verifiable after encoding and decoding")
        var object = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
        object["baseMinor"] = 901
        let corrupted = try! JSONDecoder().decode(LedgerRefundConversionSnapshot.self, from: JSONSerialization.data(withJSONObject: object))
        check(!corrupted.isValid(supportedCurrencies: currencies), "tampered base amount is rejected")
        object["baseMinor"] = 900
        object["targetMinorDecimal"] = "125.0001"
        let corruptedDecimal = try! JSONDecoder().decode(LedgerRefundConversionSnapshot.self, from: JSONSerialization.data(withJSONObject: object))
        check(!corruptedDecimal.isValid(supportedCurrencies: currencies), "tampered unrounded amount is rejected")
        check(LedgerRefundConversionSnapshot.make(sourceCurrency: "CNY", targetCurrency: "USD", sourceMinor: 100, sourceRateToCNY: "2", targetRateToCNY: "7.2", supportedCurrencies: currencies) == nil, "CNY source quote must equal one")
        check(LedgerRefundConversionSnapshot.make(sourceCurrency: "GBP", targetCurrency: "CNY", sourceMinor: 100, sourceRateToCNY: "9", targetRateToCNY: "2", supportedCurrencies: currencies) == nil, "CNY target quote must equal one")
        check(LedgerRefundConversionSnapshot.make(sourceCurrency: "XYZ", targetCurrency: "USD", sourceMinor: 100, sourceRateToCNY: "1", targetRateToCNY: "7.2", supportedCurrencies: currencies) == nil, "unknown currency is rejected")
        check(LedgerRefundConversionSnapshot.make(sourceCurrency: "USD", targetCurrency: "USD", sourceMinor: 100, sourceRateToCNY: "7.2", targetRateToCNY: "7.2", supportedCurrencies: currencies) == nil, "same currency does not create cross-currency snapshot")
        let cnyRefund = LedgerRefundConversionSnapshot.make(sourceCurrency: "CNY", targetCurrency: "USD", sourceMinor: 100,
            sourceRateToCNY: "1", targetRateToCNY: "7.2", supportedCurrencies: currencies)!
        let gbpPosting = LedgerRefundAccountPostingSnapshot.make(refund: cnyRefund, accountCurrency: "GBP", accountRateToCNY: "9", supportedCurrencies: currencies)
        check(gbpPosting?.roundedAccountMinor == 11 && gbpPosting?.accountMinorDecimal.hasPrefix("11.111111111111") == true, "third-currency account uses direct unrounded quote")
        let postingData = try! JSONEncoder().encode(gbpPosting!)
        let postingReload = try! JSONDecoder().decode(LedgerRefundAccountPostingSnapshot.self, from: postingData)
        check(postingReload.isValid(refund: cnyRefund, supportedCurrencies: currencies), "account posting snapshot survives encoding and validates")
        var badPosting = try! JSONSerialization.jsonObject(with: postingData) as! [String: Any]
        badPosting["roundedAccountMinor"] = 12
        let invalidPosting = try! JSONDecoder().decode(LedgerRefundAccountPostingSnapshot.self, from: JSONSerialization.data(withJSONObject: badPosting))
        check(!invalidPosting.isValid(refund: cnyRefund, supportedCurrencies: currencies), "tampered account amount is rejected")
        check(LedgerRefundAccountPostingSnapshot.make(refund: cnyRefund, accountCurrency: "USD", accountRateToCNY: "7.2", supportedCurrencies: currencies) == nil, "target currency does not need a separate posting snapshot")
        check(LedgerRefundAccountPostingSnapshot.make(refund: cnyRefund, accountCurrency: "GBP", accountRateToCNY: "0", supportedCurrencies: currencies) == nil, "invalid account quote rejects")
        let gbpRefund = LedgerRefundConversionSnapshot.make(sourceCurrency: "GBP", targetCurrency: "USD", sourceMinor: 100,
            sourceRateToCNY: "9.00", targetRateToCNY: "7.20", supportedCurrencies: currencies)!
        check(LedgerRefundAccountPostingSnapshot.make(refund: gbpRefund, accountCurrency: "GBP", accountRateToCNY: "9", supportedCurrencies: currencies)?.roundedAccountMinor == 100, "same source and account currency preserve source minor units")
        check(LedgerRefundAccountPostingSnapshot.make(refund: gbpRefund, accountCurrency: "GBP", accountRateToCNY: "9.1", supportedCurrencies: currencies) == nil, "same currency cannot use contradictory rate")
        print("PASS: \(count) refund conversion checks")
    }
}
