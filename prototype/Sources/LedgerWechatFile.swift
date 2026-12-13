import Foundation
import CryptoKit

/// Isolated input decoder for future WeChat import. It does not interpret or commit transactions.
public enum LedgerWechatFile {
    static func boundRefundSources(_ sources: [Int: UUID], selectedSourceHash: String?, actualSourceHash: String) -> [Int: UUID] {
        guard let selectedSourceHash, selectedSourceHash == actualSourceHash else { return [:] }
        return sources
    }

    /// Mirrors the observed decimal-digit extraction only, not account matching.
    static func observedAccountDigits(_ text: String) -> String {
        text.components(separatedBy: CharacterSet.decimalDigits.inverted).joined()
    }

    /// Local observed text cleanup; callers must separately validate the amount.
    static func observedAmountText(_ raw: String) -> String {
        String(raw.filter { !",\"¥+-￥".contains($0) })
    }

    /// Candidate-only identity; this does not assert iCost's conflict policy.
    static func candidateEntryID(_ rawID: String) -> UUID? {
        let id = rawID.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
        guard !id.isEmpty else { return nil }
        var bytes = Array(SHA256.hash(data: Data(("ApolloCost.wechat.v1:" + id).utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0f) | 0x80
        bytes[8] = (bytes[8] & 0x3f) | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }
    struct Result {
        let rows: [[String]]
        let sourceLines: [Int]
        let encoding: String
    }

    enum ReadError: LocalizedError {
        case tooLarge, invalidEncoding, malformed, tooManyRows, fieldTooLarge

        var errorDescription: String? {
            switch self {
            case .tooLarge: return "文件超过 5 MB 上限。"
            case .invalidEncoding: return "无法识别文件编码，请使用支持的 CSV 编码。"
            case .malformed: return "文件格式或交易时间表头无效，请检查文件内容。"
            case .tooManyRows: return "文件行数超过上限。"
            case .fieldTooLarge: return "文件中的字段过长或列数过多。"
            }
        }
    }

    struct LocatedRecords {
        let headerLine: Int?
        let rows: [[String]]
        let sourceLines: [Int]
    }

    /// Mirrors the observed header search only; missing headers must be handled by the caller.
    static func locateRecords(_ input: Result) -> LocatedRecords {
        let index = input.rows.indices.last { input.rows[$0].first?.contains("交易时间") == true }
        let start = index.map { $0 + 1 } ?? 0
        return LocatedRecords(headerLine: index.map { input.sourceLines[$0] },
                              rows: Array(input.rows.dropFirst(start)),
                              sourceLines: Array(input.sourceLines.dropFirst(start)))
    }

    /// Local x86 category-query parameter only; final category lookup remains unverified.
    static func observedCategoryQuery(_ title: String) -> String {
        for match in ["二维码收款", "扫二维码付款", "亲属卡交易", "微信红包", "转账"] {
            if title.contains(match) { return match }
        }
        for match in ["-退款", "退款-", "退款一", "一退款"] {
            if title.contains(match) { return "" }
        }
        for match in ["群收款", "零钱充值", "零钱提现"] {
            if title.contains(match) { return match }
        }
        return title
    }

    /// Candidate mapping of the observed account-name split. Branch entry and
    /// the original application's account lookup still require verification.
    static func observedTransferAccounts(_ title: String, fallback: String) -> (from: String, to: String)? {
        guard !title.contains("退款") else { return nil }
        var from = ""
        var to = ""
        if title.contains("转入") {
            let parts = title.replacingOccurrences(of: "转入", with: "").components(separatedBy: "-")
            to = parts.first ?? ""
            from = parts.count > 1 ? parts[1] : ""
        } else if title.contains("充值") {
            to = title.components(separatedBy: "充值").first ?? ""
        } else if title.contains("提现") {
            from = title.components(separatedBy: "提现").first ?? ""
        } else if title.contains("转出") {
            let parts = title.replacingOccurrences(of: "转出", with: "").components(separatedBy: "-")
            from = parts.first ?? ""
            to = parts.count > 1 ? parts[1] : ""
        } else {
            return nil
        }
        if from.isEmpty && !to.isEmpty { from = fallback }
        else if to.isEmpty && !from.isEmpty { to = fallback }
        return (from, to)
    }

    static func observedTransferCandidate(_ title: String, directionText: String, fallback: String, enabled: Bool = true) -> (from: String, to: String)? {
        guard enabled, !directionText.contains("支出"), !directionText.contains("收入") else { return nil }
        return observedTransferAccounts(title, fallback: fallback)
    }

    public enum Direction { case expense, income, unknown }
    public struct Candidate {
        public let sourceLine: Int
        public let endLine: Int
        public let fields: [String]
        public let direction: Direction
        public let rawAmount: String
        public let rawID: String
        public let rawStatus: String
        public let categoryQuery: String?
        public let issues: [String]
    }

    /// Extracts evidence for review; it never creates ledger entries.
    static func candidates(_ input: Result) throws -> [Candidate] {
        let records = locateRecords(input)
        guard records.headerLine != nil else { throw ReadError.malformed }
        var idLines: [String: [Int]] = [:]
        for (fields, line) in zip(records.rows, records.sourceLines) where fields.count > 8 {
            let id = fields[8].trimmingCharacters(in: .whitespacesAndNewlines)
            if !id.isEmpty { idLines[id, default: []].append(line) }
        }
        return zip(records.rows, records.sourceLines).map { fields, line in
            func value(_ index: Int) -> String { index < fields.count ? fields[index] : "" }
            var issues: [String] = []
            if fields.count < 9 { issues.append("交易行少于九列，无法安全识别。") }
            let directionText = value(4)
            let expense = directionText.contains("支出")
            let income = directionText.contains("收入")
            let direction: Direction = expense == income ? .unknown : (expense ? .expense : .income)
            if direction == .unknown { issues.append("收支方向尚未识别，需人工确认。") }
            let rawAmount = value(5).trimmingCharacters(in: .whitespacesAndNewlines)
            let amount = observedAmountText(rawAmount)
            if rawAmount.contains(where: { ",\"+-".contains($0) }) {
                issues.append("金额含符号或分隔符，需人工核对。")
            }
            if amount.range(of: #"^[0-9]+(?:\.[0-9]{1,2})?$"#, options: .regularExpression) == nil {
                issues.append("金额格式需人工核对。")
            }
            issues.append("交易状态与账务含义尚需核对。")
            let id = value(8).trimmingCharacters(in: .whitespacesAndNewlines)
            if let lines = idLines[id], lines.count > 1, let other = lines.first(where: { $0 != line }) {
                issues.append("文件内第九列标识重复，另一个匹配为第 \(other) 行，请人工核对。")
            }
            return Candidate(sourceLine: line, endLine: line + fields.reduce(0) { $0 + $1.utf8.filter { $0 == 10 }.count }, fields: fields, direction: direction,
                             rawAmount: value(5), rawID: value(8), rawStatus: value(7),
                             categoryQuery: direction == .unknown ? nil : observedCategoryQuery(value(1)), issues: issues)
        }
    }

    public struct Inspection {
        public let sourceHash: String
        public let encoding: String
        public let delimiter: Character
        public let headerLine: Int
        public let header: [String]
        public let warnings: [String]
        public let candidates: [Candidate]
    }

    /// Read-only inspection; callers must not interpret this as permission to commit.
    public static func inspect(_ data: Data, detectHeaderDelimiter: Bool = true) throws -> Inspection {
        guard data.count <= 5 * 1024 * 1024 else { throw ReadError.tooLarge }
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let parsed = try detectHeaderDelimiter ? readUsingHeader(data) : readAuto(data)
        let located = locateRecords(parsed.result)
        guard let headerLine = located.headerLine else { throw ReadError.malformed }
        let headerIndex = parsed.result.sourceLines.firstIndex(of: headerLine)!
        let header = parsed.result.rows[headerIndex]
        let expected = [(1, "类型"), (2, "对方"), (3, "商品"), (4, "收"),
                        (5, "金额"), (6, "支付"), (7, "状态"), (8, "交易")]
        let uncertain = header.count < 9 || expected.contains { index, text in
            index >= header.count || !header[index].contains(text)
        }
        let warnings = uncertain ? ["表头列名与候选格式不一致，字段含义需人工核对。"] : []
        return Inspection(sourceHash: hash,
                          encoding: parsed.result.encoding, delimiter: parsed.delimiter,
                          headerLine: headerLine, header: header, warnings: warnings, candidates: try candidates(parsed.result))
    }

    private static func readUsingHeader(_ data: Data) throws -> (result: Result, delimiter: Character) {
        guard data.count <= 5 * 1024 * 1024 else { throw ReadError.tooLarge }
        for delimiter: Character in [",", "\t", ";"] {
            guard let result = try? read(data, delimiter: delimiter),
                  result.rows.contains(where: { row in row.count >= 9 && row.first?.contains("交易时间") == true }) else { continue }
            return (result, delimiter)
        }
        return try readAuto(data)
    }

    /// Applies the observed x86 local fallback conditions, not a general delimiter detector.
    static func readAuto(_ data: Data) throws -> (result: Result, delimiter: Character) {
        var delimiter: Character = ","
        var result = try read(data, delimiter: delimiter)
        if result.rows.first?.first?.contains("\t") == true || result.rows.isEmpty {
            delimiter = "\t"
            result = try read(data, delimiter: delimiter)
        }
        if result.rows.allSatisfy({ $0.isEmpty }) {
            delimiter = ";"
            result = try read(data, delimiter: delimiter)
        }
        return (result, delimiter)
    }

    /// Normalize only the decoded copy. File hashes and byte limits use the original data.
    static func strictUTF8(_ data: Data) -> String? {
        let decoded = String(decoding: data, as: UTF8.self)
        return decoded.utf8.elementsEqual(data) ? decoded : nil
    }

    static func normalizedCSV(_ text: String, stripBOM: Bool = true) -> String {
        let scalars = text.unicodeScalars
        let body = stripBOM && scalars.first == "\u{feff}" ? String(scalars.dropFirst()) : text
        return body.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }

    static func read(_ data: Data, delimiter: Character) throws -> Result {
        guard data.count <= 5 * 1024 * 1024 else { throw ReadError.tooLarge }
        guard delimiter != "\"" && delimiter != "\r" && delimiter != "\n" && delimiter != "\r\n" && delimiter != "\0" else { throw ReadError.malformed }
        let choices: [(String.Encoding, String)] = [(.utf8, "UTF-8"), (String.Encoding(rawValue: 0x80000632), "GB18030"), (.utf16, "UTF-16")]
        var decoded: String?
        var encoding = ""
        for (candidate, name) in choices {
            if candidate == .utf16 && data.count % 2 != 0 { continue }
            let value = candidate == .utf8 ? strictUTF8(data) : String(data: data, encoding: candidate)
            if let value, !value.isEmpty, !value.contains("\0") {
                decoded = value
                encoding = name
                break
            }
        }
        guard let text = decoded else { throw ReadError.invalidEncoding }
        var rows: [[String]] = []
        var lines: [Int] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var afterQuote = false
        var started = false
        var line = 1
        var startLine = 1
        // Foundation consumes the UTF-16 signature itself.
        let chars = Array(normalizedCSV(text, stripBOM: encoding != "UTF-16").unicodeScalars)
        guard let separator = delimiter.unicodeScalars.first, delimiter.unicodeScalars.count == 1 else { throw ReadError.malformed }
        var i = 0
        func appendField() throws {
            guard field.utf8.count <= 16 * 1024, row.count < 100 else { throw ReadError.fieldTooLarge }
            row.append(field)
            field = ""
            afterQuote = false
        }
        func appendRow() throws {
            try appendField()
            guard rows.count < 10_000 else { throw ReadError.tooManyRows }
            rows.append(row)
            lines.append(startLine)
            row = []
            started = false
        }
        while i < chars.count {
            let c = chars[i]
            if quoted {
                if c == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" { field.append("\""); i += 2; continue }
                    quoted = false
                    afterQuote = true
                } else {
                    field.unicodeScalars.append(c)
                    if c == "\n" { line += 1 }
                }
            } else if c == separator {
                try appendField()
                started = true
            } else if c == "\n" {
                try appendRow()
                line += 1
                startLine = line
            } else if c == "\"" {
                guard field.isEmpty && !afterQuote else { throw ReadError.malformed }
                quoted = true
                started = true
            } else {
                guard !afterQuote else { throw ReadError.malformed }
                field.unicodeScalars.append(c)
                started = true
            }
            i += 1
        }
        guard !quoted else { throw ReadError.malformed }
        if started || !row.isEmpty || !field.isEmpty || afterQuote { try appendRow() }
        return Result(rows: rows, sourceLines: lines, encoding: encoding)
    }
}
