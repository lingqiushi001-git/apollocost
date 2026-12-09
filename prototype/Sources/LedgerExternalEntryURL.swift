import Foundation

enum LedgerExternalEntryKind: String, Equatable {
    case expense
    case income
    case transfer
}

enum LedgerExternalEntryURLError: Error, Equatable, CustomStringConvertible, LocalizedError {
    case invalid(String)

    var description: String {
        switch self {
        case .invalid(let message): return message
        }
    }

    var errorDescription: String? { description }
}

/// A parsed request for an in-memory confirmation draft only. Parsing never
/// selects a ledger, looks up references, writes persistence, or saves entries.
public struct LedgerExternalEntryRequest: Equatable {
    public internal(set) var requestID: UUID?
    var kind: LedgerExternalEntryKind
    var bookID: UUID?
    var amountMinor: Int64?
    var date: Date?
    var accountID: UUID?
    var fromAccountID: UUID?
    var toAccountID: UUID?
    var categoryID: UUID?
    var note: String
    var currencyCode: String

    static let maximumURLBytes = 8 * 1024
    static let maximumNoteCharacters = 1_000

    private static let parameterNames: Set<String> = [
        "v", "request_id", "kind", "book_id", "amount", "date", "account_id",
        "from_account_id", "to_account_id", "category_id", "currency", "note"
    ]

    /// Parses the owned `scheme://quick_record` route. An empty route creates
    /// an unprefilled expense request; any query-bearing route is versioned and
    /// identified so the caller can deduplicate it while the app is running.
    public static func parse(
        _ raw: String,
        expectedScheme: String = "apollocost"
    ) throws -> LedgerExternalEntryRequest {
        guard raw.utf8.count <= maximumURLBytes else {
            throw invalid("URL 超过 8 KiB 限制。")
        }
        guard isValidScheme(expectedScheme) else {
            throw invalid("预期的 URL scheme 无效。")
        }
        guard !raw.unicodeScalars.contains(where: {
            CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0)
        }), !raw.contains("#") else {
            throw invalid("URL 含未编码空白、控制字符或片段。")
        }
        guard let components = URLComponents(string: raw),
              let scheme = components.scheme,
              scheme.caseInsensitiveCompare(expectedScheme) == .orderedSame,
              components.host?.caseInsensitiveCompare("quick_record") == .orderedSame,
              components.percentEncodedHost?.caseInsensitiveCompare("quick_record") == .orderedSame,
              components.user == nil, components.password == nil, components.port == nil,
              components.path.isEmpty, components.fragment == nil else {
            throw invalid("URL 必须是当前应用的 quick_record 入口，且不能包含路径、凭据、端口或片段。")
        }

        guard let queryRange = raw.firstIndex(of: "?") else {
            return LedgerExternalEntryRequest(
                requestID: nil, kind: .expense, bookID: nil, amountMinor: nil, date: nil,
                accountID: nil, fromAccountID: nil, toAccountID: nil, categoryID: nil,
                note: "", currencyCode: "CNY"
            )
        }
        let query = raw[raw.index(after: queryRange)...]
        guard !query.isEmpty else { throw invalid("预填参数不能为空。") }
        let values = try parseQuery(String(query))
        guard values["v"] == "1" else {
            throw invalid("预填 URL 必须指定支持的版本 v=1。")
        }
        guard let requestIDText = values["request_id"], let requestID = parseUUID(requestIDText) else {
            throw invalid("预填 URL 必须包含有效的 request_id。")
        }

        let kindText = values["kind"] ?? LedgerExternalEntryKind.expense.rawValue
        guard let kind = LedgerExternalEntryKind(rawValue: kindText) else {
            throw invalid("kind 只支持 expense、income 或 transfer。")
        }
        let currencyCode = values["currency"] ?? "CNY"
        guard currencyCode == "CNY" else { throw invalid("目前只接受人民币 CNY。") }

        let bookID = try optionalUUID("book_id", in: values)
        let amountMinor: Int64?
        if let amount = values["amount"] {
            amountMinor = try parseAmount(amount)
        } else {
            amountMinor = nil
        }
        let date = try values["date"].map(parseDate)
        let accountID = try optionalUUID("account_id", in: values)
        let fromAccountID = try optionalUUID("from_account_id", in: values)
        let toAccountID = try optionalUUID("to_account_id", in: values)
        let categoryID = try optionalUUID("category_id", in: values)
        let note = values["note"] ?? ""
        guard note.count <= maximumNoteCharacters else {
            throw invalid("备注不能超过 1000 个字符。")
        }
        guard !note.unicodeScalars.contains(where: { $0.value == 0 }) else {
            throw invalid("备注不能包含空字符。")
        }

        switch kind {
        case .expense, .income:
            guard fromAccountID == nil, toAccountID == nil else {
                throw invalid("转账账户参数只适用于 transfer。")
            }
        case .transfer:
            guard accountID == nil, categoryID == nil else {
                throw invalid("转账预填不接受普通账户或分类参数。")
            }
            guard amountMinor != nil else { throw invalid("转账预填必须提供正金额。") }
            guard fromAccountID != nil || toAccountID != nil else {
                throw invalid("转账预填至少需要指定转出或转入账户。")
            }
            if let fromAccountID, let toAccountID, fromAccountID == toAccountID {
                throw invalid("转出账户和转入账户不能相同。")
            }
        }

        return LedgerExternalEntryRequest(
            requestID: requestID, kind: kind, bookID: bookID, amountMinor: amountMinor,
            date: date, accountID: accountID, fromAccountID: fromAccountID,
            toAccountID: toAccountID, categoryID: categoryID, note: note, currencyCode: currencyCode
        )
    }

    private static func parseQuery(_ query: String) throws -> [String: String] {
        var result: [String: String] = [:]
        for rawPair in query.split(separator: "&", omittingEmptySubsequences: false) {
            guard !rawPair.isEmpty else { throw invalid("URL 含空白参数项。") }
            let pairParts = rawPair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard pairParts.count == 2 else { throw invalid("每个 URL 参数都必须包含等号。") }
            let key = String(pairParts[0])
            guard parameterNames.contains(key) else { throw invalid("不支持 URL 参数：\(key)。") }
            guard result[key] == nil else { throw invalid("URL 参数重复：\(key)。") }
            let value = try decodeQueryValue(String(pairParts[1]))
            result[key] = value
        }
        return result
    }

    private static func decodeQueryValue(_ raw: String) throws -> String {
        let bytes = Array(raw.utf8)
        var index = 0
        while index < bytes.count {
            if bytes[index] == 0x25 { // %
                guard index + 2 < bytes.count, isHex(bytes[index + 1]), isHex(bytes[index + 2]) else {
                    throw invalid("URL 参数含不完整或非法的百分号编码。")
                }
                index += 3
            } else {
                index += 1
            }
        }
        guard let decoded = raw.removingPercentEncoding else {
            throw invalid("URL 参数不是有效的 UTF-8 文本。")
        }
        return decoded
    }

    private static func parseAmount(_ raw: String) throws -> Int64 {
        let parts = raw.split(separator: ".", omittingEmptySubsequences: false)
        guard (parts.count == 1 || parts.count == 2), !parts[0].isEmpty,
              parts.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (0x30...0x39).contains($0) } }) else {
            throw invalid("金额必须是正数形式的 ASCII 十进制数字，最多两位小数。")
        }
        if parts.count == 2, !(1...2).contains(parts[1].count) {
            throw invalid("金额最多只能有两位小数。")
        }
        guard let whole = Int64(parts[0]) else { throw invalid("金额超出支持范围。") }
        let (scaledWhole, multiplyOverflow) = whole.multipliedReportingOverflow(by: 100)
        guard !multiplyOverflow else { throw invalid("金额超出支持范围。") }
        var fraction: Int64 = 0
        if parts.count == 2 {
            guard let parsedFraction = Int64(parts[1]) else { throw invalid("金额小数格式无效。") }
            fraction = parts[1].count == 1 ? parsedFraction * 10 : parsedFraction
        }
        let (amountMinor, addOverflow) = scaledWhole.addingReportingOverflow(fraction)
        guard !addOverflow, amountMinor > 0 else { throw invalid("金额必须大于零且不能超出支持范围。") }
        return amountMinor
    }

    private static func parseDate(_ raw: String) throws -> Date {
        let pattern = #"^([0-9]{4})-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,9})?(Z|[+-][0-9]{2}:[0-9]{2})$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              regex.firstMatch(in: raw, range: NSRange(raw.startIndex..., in: raw)) != nil,
              let year = Int(raw.prefix(4)), (1900...2100).contains(year) else {
            throw invalid("日期必须是带时区偏移的 ISO 8601 日期时间，年份范围为 1900 至 2100。")
        }
        if !raw.hasSuffix("Z") {
            let zone = Array(raw.suffix(6))
            guard zone.count == 6, zone[0] == "+" || zone[0] == "-",
                  let offsetHour = Int(String(zone[1..<3])),
                  let offsetMinute = Int(String(zone[4..<6])),
                  offsetHour <= 14, offsetMinute <= 59,
                  offsetHour < 14 || offsetMinute == 0 else {
                throw invalid("日期时区偏移超出 ISO 8601 支持范围。")
            }
        }
        let characters = Array(raw)
        guard characters.count >= 20,
              let month = Int(String(characters[5..<7])),
              let day = Int(String(characters[8..<10])),
              let hour = Int(String(characters[11..<13])),
              let minute = Int(String(characters[14..<16])),
              let second = Int(String(characters[17..<19])) else {
            throw invalid("日期不是有效的 ISO 8601 日期时间。")
        }
        var utcCalendar = Calendar(identifier: .gregorian)
        utcCalendar.timeZone = TimeZone(secondsFromGMT: 0)!
        var localComponents = DateComponents()
        localComponents.calendar = utcCalendar
        localComponents.timeZone = utcCalendar.timeZone
        localComponents.year = year
        localComponents.month = month
        localComponents.day = day
        localComponents.hour = hour
        localComponents.minute = minute
        localComponents.second = second
        guard let validatedLocalDate = utcCalendar.date(from: localComponents) else {
            throw invalid("日期不是有效的 ISO 8601 日期时间。")
        }
        let roundTrip = utcCalendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: validatedLocalDate)
        guard roundTrip.year == year, roundTrip.month == month, roundTrip.day == day,
              roundTrip.hour == hour, roundTrip.minute == minute, roundTrip.second == second else {
            throw invalid("日期不是有效的 ISO 8601 日期时间。")
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let value = formatter.date(from: raw) { return value }
        formatter.formatOptions = [.withInternetDateTime]
        if let value = formatter.date(from: raw) { return value }
        throw invalid("日期不是有效的 ISO 8601 日期时间。")
    }

    private static func optionalUUID(_ key: String, in values: [String: String]) throws -> UUID? {
        guard let value = values[key] else { return nil }
        guard let parsed = parseUUID(value) else { throw invalid("\(key) 必须是标准 UUID。") }
        return parsed
    }

    private static func parseUUID(_ value: String) -> UUID? {
        let pattern = #"^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) != nil else { return nil }
        return UUID(uuidString: value)
    }

    private static func isValidScheme(_ value: String) -> Bool {
        let pattern = #"^[A-Za-z][A-Za-z0-9+.-]*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
        return regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) != nil
    }

    private static func isHex(_ byte: UInt8) -> Bool {
        (0x30...0x39).contains(byte) || (0x41...0x46).contains(byte) || (0x61...0x66).contains(byte)
    }

    private static func invalid(_ message: String) -> LedgerExternalEntryURLError {
        .invalid(message)
    }
}
