import Foundation

@main
struct VerifyExternalEntryURLGC {
    static var assertions = 0
    static let requestID = "00000000-0000-0000-0000-000000000101"
    static let bookID = "00000000-0000-0000-0000-000000000102"
    static let accountID = "00000000-0000-0000-0000-000000000103"
    static let otherAccountID = "00000000-0000-0000-0000-000000000104"
    static let categoryID = "00000000-0000-0000-0000-000000000105"
    static let base = "apollocost-validation://quick_record"

    static func main() throws {
        try run("blank/default") { try testBlankAndDefaultScheme() }
        try run("valid examples") { try testValidExpenseIncomeAndTransfer() }
        try run("route/query") { try testRouteAndQueryStrictness() }
        try run("amounts") { try testAmountBounds() }
        try run("dates/notes") { try testDateAndNoteBounds() }
        print("PASS: \(assertions) assertions across 5 external-entry URL groups")
    }

    static func testBlankAndDefaultScheme() throws {
        let blank = try LedgerExternalEntryRequest.parse("apollocost://quick_record")
        check(blank.requestID == nil, "blank quick_record has no request id")
        check(blank.kind == .expense, "blank quick_record defaults to expense")
        check(blank.bookID == nil && blank.amountMinor == nil && blank.date == nil, "blank route keeps references, amount and date nil")
        check(blank.accountID == nil && blank.fromAccountID == nil && blank.toAccountID == nil && blank.categoryID == nil,
              "blank route has no account or category selection")
        check(blank.note.isEmpty && blank.currencyCode == "CNY", "blank route defaults note and currency")
        let uppercaseScheme = try LedgerExternalEntryRequest.parse("APOLLOCOST://QUICK_RECORD")
        check(uppercaseScheme == blank, "scheme and route host compare case-insensitively")
        try reject("blank query is not an empty route", base + "?")
        try rejectWithDefault("default parser does not accept the isolated validation scheme", base)
        print("PASS: empty route, preserved nil date, default CNY and explicit scheme override")
    }

    static func testValidExpenseIncomeAndTransfer() throws {
        let expenseURL = base + "?v=1&request_id=\(requestID)&kind=expense&book_id=\(bookID)&amount=12.01&date=2026-11-16T12:30:00-08:00&account_id=\(accountID)&category_id=\(categoryID)&note=Caf%C3%A9%20%26%20tea"
        let expense = try parse(expenseURL)
        check(expense.requestID == UUID(uuidString: requestID), "prefill request id is retained")
        check(expense.kind == .expense && expense.bookID == UUID(uuidString: bookID), "expense kind and book reference parse")
        check(expense.amountMinor == 1_201, "decimal amount becomes checked integer minor units")
        check(expense.date != nil, "offset date parses")
        let expected = try parseISODate("2026-11-16T12:30:00-08:00")
        check(expense.date == expected, "date offset is interpreted as an absolute instant")
        check(expense.accountID == UUID(uuidString: accountID) && expense.categoryID == UUID(uuidString: categoryID),
              "expense account and category UUIDs parse")
        check(expense.fromAccountID == nil && expense.toAccountID == nil, "expense has no transfer endpoints")
        check(expense.note == "Café & tea" && expense.currencyCode == "CNY", "percent-encoded UTF-8 note and default currency")

        let income = try parse(base + "?v=1&request_id=\(requestID)&kind=income&amount=0.01")
        check(income.kind == .income && income.amountMinor == 1, "income and one-cent amount parse")
        check(income.date == nil && income.bookID == nil, "omitted incoming date and book remain nil")

        let transfer = try parse(base + "?v=1&request_id=\(requestID)&kind=transfer&amount=1&from_account_id=\(accountID)")
        check(transfer.kind == .transfer && transfer.amountMinor == 100, "transfer requires and parses amount")
        check(transfer.fromAccountID == UUID(uuidString: accountID) && transfer.toAccountID == nil,
              "single transfer endpoint remains explicit and the other stays nil")
        check(transfer.accountID == nil && transfer.categoryID == nil, "transfer does not reuse ordinary account/category fields")
        let twoEnded = try parse(base + "?v=1&request_id=\(requestID)&kind=transfer&amount=1&from_account_id=\(accountID)&to_account_id=\(otherAccountID)")
        check(twoEnded.fromAccountID != twoEnded.toAccountID && twoEnded.toAccountID == UUID(uuidString: otherAccountID),
              "two-ended transfer with distinct IDs parses")
        print("PASS: expense, income, one-ended transfer and decoded references")
    }

    static func testRouteAndQueryStrictness() throws {
        try reject("wrong expected scheme", "other://quick_record")
        try reject("wrong host", "apollocost-validation://other")
        try reject("encoded route host is not canonical", "apollocost-validation://quick%5Frecord")
        try reject("path is forbidden", base + "/entry")
        try reject("userinfo is forbidden", "apollocost-validation://user@quick_record")
        try reject("port is forbidden", "apollocost-validation://quick_record:80")
        try reject("fragment is forbidden", base + "#draft")
        try reject("backslash route is forbidden", "apollocost-validation://quick_record\\entry")
        try reject("unknown parameter", prefill + "&fee=1")
        try reject("duplicate request id", prefill + "&request_id=\(requestID)")
        try reject("repeated amount parameter", prefill + "&amount=1&amount=2")
        try reject("encoded parameter key is not in exact whitelist", base + "?%76=1&request_id=\(requestID)")
        try reject("version is required", base + "?request_id=\(requestID)")
        try reject("unknown version", base + "?v=2&request_id=\(requestID)")
        try reject("request id is required for prefill", base + "?v=1")
        try reject("request id must be a UUID", base + "?v=1&request_id=123")
        try reject("kind is allowlisted", prefill + "&kind=refund")
        try reject("only CNY is supported", prefill + "&currency=USD")
        try reject("malformed percent escape", prefill + "&note=bad%2")
        try reject("non-UTF8 percent sequence", prefill + "&note=%FF")
        try reject("empty parameter segment", prefill + "&&note=x")
        try reject("parameter requires equals", base + "?v&request_id=\(requestID)")
        try reject("unencoded raw whitespace is rejected", prefill + "&note=hello there")
        try reject("transfer requires an amount", base + "?v=1&request_id=\(requestID)&kind=transfer&from_account_id=\(accountID)")
        try reject("transfer requires at least one endpoint", base + "?v=1&request_id=\(requestID)&kind=transfer&amount=1")
        try reject("transfer endpoints must differ", base + "?v=1&request_id=\(requestID)&kind=transfer&amount=1&from_account_id=\(accountID)&to_account_id=\(accountID)")
        try reject("transfer rejects ordinary account parameter", base + "?v=1&request_id=\(requestID)&kind=transfer&amount=1&from_account_id=\(accountID)&account_id=\(otherAccountID)")
        try reject("transfer rejects category parameter", base + "?v=1&request_id=\(requestID)&kind=transfer&amount=1&to_account_id=\(accountID)&category_id=\(categoryID)")
        try reject("expense rejects transfer endpoints", prefill + "&from_account_id=\(accountID)")
        try reject("income rejects transfer endpoints", prefill + "&kind=income&to_account_id=\(accountID)")
        try reject("malformed optional UUID", prefill + "&book_id=not-a-uuid")
        try reject("currency is case-sensitive canonical CNY", prefill + "&currency=cny")
        let tooLong = base + "?v=1&request_id=\(requestID)&note=" + String(repeating: "x", count: 8 * 1024)
        try reject("URL byte limit", tooLong)
        print("PASS: route constraints, strict allowlist, duplicate detection and transfer semantics")
    }

    static func testAmountBounds() throws {
        let cases: [(String, Int64)] = [
            ("1", 100), ("1.2", 120), ("1.20", 120), ("0002.05", 205), ("0.01", 1)
        ]
        for (text, expected) in cases {
            let request = try parse(prefill + "&amount=\(text)")
            check(request.amountMinor == expected, "amount \(text) maps to \(expected) minor units")
        }
        for bad in ["", "0", "0.00", "-1", "+1", "1,000", ".5", "1.", "1.234", "１２", "92233720368547758.08"] {
            try reject("invalid amount \(bad)", prefill + "&amount=\(bad)")
        }
        let maximumRepresentable = try parse(prefill + "&amount=92233720368547758.07")
        check(maximumRepresentable.amountMinor == Int64.max, "maximum representable amount parses without overflow")
        print("PASS: ASCII decimal amounts, precision, positivity and Int64 limits")
    }

    static func testDateAndNoteBounds() throws {
        try reject("date requires explicit UTC offset", prefill + "&date=2026-11-16T12:30:00")
        try reject("date requires full seconds", prefill + "&date=2026-11-16T12:30-08:00")
        try reject("invalid calendar date", prefill + "&date=2026-02-30T12:30:00Z")
        try reject("date earlier than 1900", prefill + "&date=1899-12-31T23:59:59Z")
        try reject("date later than 2100", prefill + "&date=2101-01-01T00:00:00Z")
        try reject("invalid timezone offset", prefill + "&date=2026-11-16T12:30:00+25:00")
        let fractional = try parse(prefill + "&date=2026-11-16T12:30:00.123-08:00")
        check(fractional.date != nil, "fractional-second date with offset parses")
        let exactLimit = try parse(prefill + "&note=" + String(repeating: "a", count: 1_000))
        check(exactLimit.note.count == 1_000, "1000-character note is accepted")
        try reject("note over 1000 characters", prefill + "&note=" + String(repeating: "a", count: 1_001))
        try reject("NUL in note", prefill + "&note=%00")
        print("PASS: offset dates, date range and note length/content bounds")
    }

    static var prefill: String { base + "?v=1&request_id=\(requestID)" }

    static func parse(_ raw: String) throws -> LedgerExternalEntryRequest {
        try LedgerExternalEntryRequest.parse(raw, expectedScheme: "apollocost-validation")
    }

    static func reject(_ label: String, _ raw: String) throws {
        do {
            _ = try parse(raw)
            fatalError("FAIL: expected rejection: \(label)")
        } catch let error as LedgerExternalEntryURLError {
            check(!error.localizedDescription.isEmpty, "\(label) returns a visible error")
        }
    }

    static func rejectWithDefault(_ label: String, _ raw: String) throws {
        do {
            _ = try LedgerExternalEntryRequest.parse(raw)
            fatalError("FAIL: expected rejection: \(label)")
        } catch let error as LedgerExternalEntryURLError {
            check(!error.localizedDescription.isEmpty, "\(label) returns a visible error")
        }
    }

    static func parseISODate(_ value: String) throws -> Date {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        guard let date = formatter.date(from: value) else { throw LedgerExternalEntryURLError.invalid("fixture date invalid") }
        return date
    }

    static func check(_ condition: Bool, _ label: String) {
        assertions += 1
        guard condition else { fatalError("FAIL: \(label)") }
    }

    static func run(_ name: String, _ body: () throws -> Void) throws {
        do { try body() }
        catch {
            FileHandle.standardError.write(Data("FAIL GROUP \(name): \(error)\n".utf8))
            throw error
        }
    }

}
