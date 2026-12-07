import Foundation
import CryptoKit

struct LedgerCSVImportDuplicateCandidate {
    let firstOtherFileRow: Int?
    let otherFileRowCount: Int
    let existingBillCount: Int

    var details: [String] {
        var reasons: [String] = []
        if let firstOtherFileRow {
            reasons.append("同一文件另有 \(otherFileRowCount) 行账单字段相同，首个匹配为第 \(firstOtherFileRow) 行。")
        }
        if existingBillCount > 0 {
            reasons.append("当前账本已有 \(existingBillCount) 笔账单字段相同。")
        }
        return reasons
    }
}

public struct LedgerImportReviewOptions: Sendable {
    public var accountIDs: [Int: UUID] = [:]
    public var destinationIDs: [Int: UUID] = [:]
    public var categoryIDs: [Int: UUID] = [:]
    public var refundSources: [Int: UUID] = [:]
    private var reviewedHash: String?
    private var reviewedBookID: UUID?
    public init() {}

    /// Tie edited fields to the exact file and target book shown during review.
    public func bound(to preview: LedgerCSVImportPreview) -> Self {
        var copy = self
        copy.reviewedHash = preview.sourceHash
        copy.reviewedBookID = preview.bookID
        return copy
    }

    fileprivate func matches(hash: String, book: UUID) -> Bool {
        if let reviewedHash { return hash == reviewedHash && book == reviewedBookID }
        return refundSources.isEmpty
    }

    fileprivate func apply(to fields: inout [String], row: Int, snapshot: LedgerCSVImportSnapshot) -> [String] {
        var issues: [String] = []
        for (column, mapping) in [(5, accountIDs), (6, destinationIDs)] {
            if let id = mapping[row] {
                if let account = snapshot.document.accounts.first(where: { $0.id == id && snapshot.availableAccountIDs.contains(id) }) {
                    fields[column] = account.name
                } else { issues.append("所选账户已失效，请重新映射。") }
            }
        }
        if let id = categoryIDs[row] {
            let categories = snapshot.document.categories.filter { $0.bookID == snapshot.bookID && !$0.isArchived }
            let category = categories.first { $0.id == id }
            let expectedKind: EntryKind? = fields[1] == "支出" ? .expense : fields[1] == "收入" ? .income : nil
            if category == nil || category?.kind != expectedKind || category?.isOrdinaryEntryCategory != true {
                issues.append("所选分类与账单类型不匹配或已失效。")
            }
            let parent = category?.parentID.flatMap { id in categories.first { $0.id == id } }
            fields[3] = parent?.name ?? category?.name ?? ""
            fields[4] = parent == nil ? "" : category?.name ?? ""
        }
        return issues
    }
}

public struct LedgerCSVImportRowPreview: Identifiable {
    public var id: Int { rowNumber }
    public var rowNumber: Int
    var kind: EntryKind?
    public let amountMinor: Int64?
    public let date: Date?
    public var categoryName: String
    public let accountName: String
    public let note: String
    public let isNewAccount: Bool
    public var errors: [String]
    public var kindName: String? { kind?.title }
    public var isTransfer: Bool { kind == .transfer }
    public var isIncome: Bool { kind == .income }
    public var duplicateExplanation: String? {
        guard let duplicateCandidate else { return nil }
        if sourceTransactionID != nil {
            return duplicateCandidate.existingBillCount > 0 ? "账本中已有此交易单号。" : "文件中已出现此交易单号。"
        }
        return duplicateCandidate.details.joined(separator: " ")
    }
    public internal(set) var isRefundCandidate = false
    var duplicateCandidate: LedgerCSVImportDuplicateCandidate? = nil
    public var currencyCode: String = "CNY"
    public internal(set) var exchangeRate: String? = nil
    public internal(set) var baseAmountMinor: Int64? = nil
    var destinationCurrencyCode: String? = nil
    var destinationAmountMinor: Int64? = nil
    var destinationRate: String? = nil
    var tagNames: [String] = []
    var sourceRowNumber: Int? = nil
    var sourceCurrencyCode: String? = nil
    var sourceAmountMinor: Int64? = nil
    var sourceRate: String? = nil
    var refundAccountCurrencyCode: String? = nil
    var refundAccountAmountMinor: Int64? = nil
    public var sourceHint: String? = nil
    public var sourceTransactionID: String? = nil
}

public struct LedgerCSVImportPreview: @unchecked Sendable {
    public let fileName: String
    public let bookID: UUID?
    public let bookName: String?
    public let rows: [LedgerCSVImportRowPreview]
    public let errors: [String]
    public let duplicateRowCount: Int
    public let newAccountNames: [String]
    let newExpenseCount: Int
    let newIncomeCount: Int
    let snapshotToken: String?
    let sourceHash: String
    let stagedAccounts: [LedgerAccount]
    let stagedCategories: [LedgerCategory]
    let stagedTags: [LedgerTag]
    let stagedEntries: [LedgerEntry]
    var stagedRowNumbers: [Int] = []
    var sourceTransactionIDs: [String] = []

    public var readyCount: Int { stagedEntries.count }
    public var canSubmitReview: Bool {
        snapshotToken != nil && errors.isEmpty && !stagedEntries.isEmpty &&
        stagedEntries.count == rows.filter { $0.duplicateCandidate == nil }.count
    }

    var reviewedSelection: Self {
        Self(fileName: fileName, bookID: bookID, bookName: bookName,
             rows: rows.filter { $0.duplicateCandidate == nil }, errors: errors, duplicateRowCount: 0,
             newAccountNames: newAccountNames, newExpenseCount: newExpenseCount, newIncomeCount: newIncomeCount,
             snapshotToken: snapshotToken, sourceHash: sourceHash, stagedAccounts: stagedAccounts,
             stagedCategories: stagedCategories, stagedTags: stagedTags, stagedEntries: stagedEntries,
             sourceTransactionIDs: sourceTransactionIDs)
    }

    var newTransferCount: Int { stagedEntries.filter { $0.kind == .transfer }.count }
    var newRefundCount: Int { stagedEntries.filter { $0.kind == .refund }.count }

    var dateTimePolicy: String {
        "日期按预览时的本机时区解析；夏令时回拨造成的重复本地时刻无法仅凭 CSV 区分。"
    }

    var canCommit: Bool {
        snapshotToken != nil && !rows.isEmpty && errors.isEmpty && duplicateRowCount == 0 && stagedEntries.count == rows.count
    }

    static func failure(fileName: String, bookID: UUID? = nil, bookName: String? = nil, message: String, sourceHash: String = "") -> LedgerCSVImportPreview {
        LedgerCSVImportPreview(fileName: fileName, bookID: bookID, bookName: bookName, rows: [], errors: [message], duplicateRowCount: 0,
                               newAccountNames: [], newExpenseCount: 0, newIncomeCount: 0, snapshotToken: nil,
                               sourceHash: sourceHash, stagedAccounts: [], stagedCategories: [], stagedTags: [], stagedEntries: [])
    }
}

// These immutable snapshots cross the actor boundary only as copied value graphs:
// LedgerDocument/Entry/Account/Category/Tag contain value types and Foundation values,
// with no mutable reference objects. The detached task never calls back into the store.
struct LedgerCSVImportSnapshot: @unchecked Sendable {
    let document: LedgerDocument
    let bookID: UUID
    let bookName: String
    let availableAccountIDs: Set<UUID>
    let showsHiddenAccounts: Bool
    let timeZoneID: String
    let currencyRates: [String: String]
    let ratePreferencesVerified: Bool
}

public enum LedgerCSVImport {
    public static let maximumFileBytes = 5 * 1024 * 1024
    public static let maximumRows = 5_000
    private static let maximumWechatRows = 8_000
    static let maximumFieldBytes = 16 * 1024
    static let maximumNoteBytes = 2 * 1024
    static let maximumNameCharacters = 60

    /// Builds a read-only projection by default; the opt-in ordinary path
    /// requires known success status and source identity before shared commit.
    static func makeWechatPreview(data: Data, fileName: String, snapshot: LedgerCSVImportSnapshot, handleTransfers: Bool = true, prepareOrdinary: Bool = false, refundSources: [Int: UUID] = [:], review: LedgerImportReviewOptions? = nil) -> LedgerCSVImportPreview {
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard review?.matches(hash: hash, book: snapshot.bookID) != false else {
            return .failure(fileName: fileName, bookID: snapshot.bookID, bookName: snapshot.bookName, message: "文件或账本已变化，请重新预览并选择映射。", sourceHash: hash)
        }
        let inspection: LedgerWechatFile.Inspection
        do { inspection = try LedgerWechatFile.inspect(data, detectHeaderDelimiter: review != nil) }
        catch { return .failure(fileName: fileName, bookID: snapshot.bookID, bookName: snapshot.bookName, message: error.localizedDescription, sourceHash: hash) }
        guard inspection.warnings.isEmpty else {
            return .failure(fileName: fileName, bookID: snapshot.bookID, bookName: snapshot.bookName,
                            message: inspection.warnings.joined(separator: " "), sourceHash: hash)
        }
        guard !inspection.candidates.isEmpty, inspection.candidates.count <= maximumWechatRows else {
            return .failure(fileName: fileName, bookID: snapshot.bookID, bookName: snapshot.bookName,
                            message: "微信账单没有交易行或超过 8000 行。", sourceHash: hash)
        }
        let sourceDates = ["yyyy-MM-dd HH:mm:ss", "yyyy/MM/dd HH:mm:ss", "yyyy年MM月dd日 HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy/MM/dd HH:mm", "yyyy-MM-dd", "yyyy/MM/dd", "yyyyMMdd", "MM/dd/yyyy HH:mm"].map { format in
            let formatter = ordinaryDateFormatter(timeZoneID: snapshot.timeZoneID)
            formatter.dateFormat = format
            return formatter
        }
        let targetDate = ordinaryDateFormatter(timeZoneID: snapshot.timeZoneID)
        func mappedDate(_ text: String) -> String {
            for sourceDate in sourceDates {
                if let date = sourceDate.date(from: text), sourceDate.string(from: date) == text {
                    return targetDate.string(from: date)
                }
            }
            if text.range(of: #"^[0-9]+(?:\.[0-9]+)?$"#, options: .regularExpression) != nil,
               let serial = Double(text), serial.isFinite, serial >= 1, serial < 74_000 {
                var calendar = Calendar(identifier: .gregorian)
                calendar.timeZone = TimeZone(identifier: snapshot.timeZoneID) ?? .current
                var base = DateComponents()
                base.calendar = calendar
                base.timeZone = calendar.timeZone
                base.year = 1899; base.month = 12; base.day = 30
                if let origin = calendar.date(from: base),
                   let day = calendar.date(byAdding: .day, value: Int(floor(serial)), to: origin),
                   let date = calendar.date(byAdding: .second, value: Int((serial.truncatingRemainder(dividingBy: 1) * 86_400).rounded()), to: day) {
                    return targetDate.string(from: date)
                }
            }
            return text
        }
        var mappingIssues: [Int: [String]] = [:]
        let mapped = inspection.candidates.map { candidate -> [String] in
            func value(_ index: Int) -> String { index < candidate.fields.count ? candidate.fields[index] : "" }
            let dateText = value(0).trimmingCharacters(in: .whitespacesAndNewlines)
            let date = mappedDate(dateText)
            let title = value(1)
            let special = title.contains("退款") || title.contains("转账") || title.contains("转入") || title.contains("转出") || title.contains("充值") || title.contains("提现")
            let transfer = LedgerWechatFile.observedTransferCandidate(title, directionText: value(4), fallback: value(6), enabled: handleTransfers)
            let directionKind = candidate.direction == .expense ? "支出" : candidate.direction == .income ? "收入" : "未识别"
            let kind = transfer != nil ? "转账" : (special && !title.contains("退款") ? "未识别" : directionKind)
            let amount = LedgerWechatFile.observedAmountText(value(5))
            let account = transfer?.from ?? (value(6) == "/" ? "零钱" : value(6))
            let destination = transfer?.to ?? ""
            let note = value(2).replacingOccurrences(of: "\"", with: "").replacingOccurrences(of: "/", with: "")
            let chosenCategory = refundSources[candidate.sourceLine].flatMap { id in snapshot.document.entries.first { $0.id == id }?.category }
            var fields = [date, kind, amount, chosenCategory ?? candidate.categoryQuery ?? "", "", account, destination, note, "CNY", ""]
            mappingIssues[candidate.sourceLine] = review?.apply(to: &fields, row: candidate.sourceLine, snapshot: snapshot)
            return fields
        }
        let template = makePreview(data: Data(), fileName: "wechat-projection.csv", snapshot: snapshot,
                                   preparedRows: [shippedHeader] + mapped, rowLimit: maximumWechatRows, detectFieldDuplicates: !prepareOrdinary)
        var rows = template.rows
        func originalLine(_ projectedLine: Int?) -> Int? {
            guard let projectedLine, (2..<(inspection.candidates.count + 2)).contains(projectedLine) else { return nil }
            return inspection.candidates[projectedLine - 2].sourceLine
        }
        let existingEntryIDs = Set(snapshot.document.entries.map(\.id))
        var accountNamesByDigits: [String: Set<String>] = [:]
        for account in snapshot.document.accounts where account.bookID == snapshot.bookID || account.sharedAcrossBooks == true {
            let digits = LedgerWechatFile.observedAccountDigits(account.name)
            if !digits.isEmpty { accountNamesByDigits[digits, default: []].insert(nameKey(account.name)) }
        }
        let existingNumberedAccounts = snapshot.document.accounts.compactMap { account -> (String, String)? in
            guard account.bookID == snapshot.bookID || account.sharedAcrossBooks == true else { return nil }
            let digits = LedgerWechatFile.observedAccountDigits(account.name)
            return (digits as NSString).length > 3 ? (nameKey(account.name), digits) : nil
        }
        for fields in mapped {
            for name in [fields[5], fields[6]] {
                let digits = LedgerWechatFile.observedAccountDigits(name)
                if !digits.isEmpty { accountNamesByDigits[digits, default: []].insert(nameKey(name)) }
            }
        }
        let occurrences = Dictionary(grouping: inspection.candidates, by: { LedgerWechatFile.candidateEntryID($0.rawID) })
        let conflictingIDs = Set(occurrences.compactMap { id, matches -> UUID? in
            guard let id, let first = matches.first, matches.dropFirst().contains(where: { $0.fields != first.fields }) else { return nil }
            return id
        })
        var resolvedRefunds: [Int: LedgerEntry] = [:]
        var selectedRefundTotals: [UUID: Decimal] = [:]
        for index in rows.indices where index < inspection.candidates.count {
            rows[index].rowNumber = inspection.candidates[index].sourceLine
            let originalTransactionID = inspection.candidates[index].rawID.trimmingCharacters(in: .whitespacesAndNewlines)
            rows[index].sourceTransactionID = originalTransactionID.isEmpty ? nil : originalTransactionID
            if inspection.candidates[index].fields.count > 1 && inspection.candidates[index].fields[1].contains("退款") {
                rows[index].isRefundCandidate = true
                rows[index].sourceHint = "疑似退款（待确认）"
            }
            rows[index].sourceRowNumber = originalLine(rows[index].sourceRowNumber)
            if let duplicate = rows[index].duplicateCandidate {
                rows[index].duplicateCandidate = LedgerCSVImportDuplicateCandidate(
                    firstOtherFileRow: originalLine(duplicate.firstOtherFileRow),
                    otherFileRowCount: duplicate.otherFileRowCount,
                    existingBillCount: duplicate.existingBillCount)
            }
            let candidate = inspection.candidates[index]
            if review != nil, let id = LedgerWechatFile.candidateEntryID(candidate.rawID) {
                let matching = occurrences[id] ?? []
                if conflictingIDs.contains(id) {
                    rows[index].errors.append("同一交易单号对应了不同字段，请核对原始文件。")
                } else if existingEntryIDs.contains(id) || matching.first?.sourceLine != candidate.sourceLine {
                    rows[index].duplicateCandidate = .init(firstOtherFileRow: matching.first { $0.sourceLine != candidate.sourceLine }?.sourceLine,
                        otherFileRowCount: matching.count - 1, existingBillCount: existingEntryIDs.contains(id) ? 1 : 0)
                    continue
                }
            }
            rows[index].errors += mappingIssues[candidate.sourceLine] ?? []
            let ordinaryReady = prepareOrdinary && candidate.fields.count > 1 && ["支付成功", "收款成功"].contains(candidate.rawStatus.trimmingCharacters(in: .whitespacesAndNewlines)) &&
                !["退款", "转账", "转入", "转出", "充值", "提现"].contains(where: { candidate.fields[1].contains($0) }) &&
                [.expense, .income].contains(rows[index].kind)
            let transferReady = prepareOrdinary && handleTransfers && rows[index].kind == .transfer &&
                ["转账成功", "充值成功", "提现成功"].contains(candidate.rawStatus.trimmingCharacters(in: .whitespacesAndNewlines)) &&
                !rows[index].isNewAccount && mapped[index][5] != mapped[index][6] &&
                [mapped[index][5], mapped[index][6]].allSatisfy { name in
                    snapshot.document.accounts.filter { nameKey($0.name) == nameKey(name) && snapshot.availableAccountIDs.contains($0.id) && $0.currencyCode == "CNY" }.count == 1
                }
            var refundReady = false
            if prepareOrdinary, let sourceID = refundSources[candidate.sourceLine] {
                if let source = snapshot.document.entries.first(where: { $0.id == sourceID }),
                   source.bookID == snapshot.bookID, source.kind == .expense, source.currencyCode == "CNY",
                   source.feeMinor == 0, source.discountMinor == 0, source.splitLines.isEmpty,
                   source.sourceExpenseID == nil, source.relatedLoanAccountID == nil, !source.isReimbursable,
                   source.installmentPlanID == nil, source.retainedInstallmentContext == nil, source.recurringPlanID == nil,
                   !source.excludeFromIncomeExpense, !source.excludeFromBudget,
                   candidate.fields.count > 1, candidate.fields[1].contains("退款"),
                   candidate.rawStatus.trimmingCharacters(in: .whitespacesAndNewlines) == "退款成功",
                   candidate.direction == .income,
                   let amount = rows[index].amountMinor, amount > 0,
                   let date = rows[index].date, date >= source.date,
                   let accountID = source.accountID,
                   snapshot.document.accounts.contains(where: { $0.id == accountID && $0.currencyCode == "CNY" && snapshot.availableAccountIDs.contains($0.id) && nameKey($0.name) == nameKey(mapped[index][5]) }) {
                    let linked = snapshot.document.entries.filter { $0.kind == .refund && $0.sourceExpenseID == sourceID }
                    let simple = linked.allSatisfy { $0.currencyCode == "CNY" && $0.crossCurrencyRefund == nil && $0.importedRefundFX == nil && $0.thirdCurrencyRefundPosting == nil }
                    let already = linked.reduce(Decimal(0)) { $0 + Decimal($1.amountMinor) }
                    let proposed = (selectedRefundTotals[sourceID] ?? 0) + Decimal(amount)
                    if simple && already + proposed <= Decimal(source.amountMinor) {
                        selectedRefundTotals[sourceID] = proposed
                        resolvedRefunds[index] = source
                        rows[index].kind = .refund
                        rows[index].categoryName = source.category
                        rows[index].sourceHint = "原消费：\(targetDate.string(from: source.date)) · \(source.note.isEmpty ? source.category : source.note) · \(source.id.uuidString)"
                        rows[index].tagNames = source.tagIDs.compactMap { id in snapshot.document.tags.first { $0.id == id }?.name }
                        refundReady = true
                    } else { rows[index].errors.append("退款累计超过剩余可退金额，或原消费含不支持的退款换算。") }
                } else { rows[index].errors.append("所选原消费、日期、到账账户或退款状态不符合当前支持范围。") }
            }
            rows[index].errors.append(contentsOf: candidate.issues.filter { issue in
                if review != nil, issue.hasPrefix("文件内第九列标识重复") { return false }
                if (ordinaryReady || refundReady) && issue == "交易状态与账务含义尚需核对。" { return false }
                if transferReady && ["交易状态与账务含义尚需核对。", "收支方向尚未识别，需人工确认。"].contains(issue) { return false }
                return true
            })
            if prepareOrdinary && !ordinaryReady && !transferReady && !refundReady { rows[index].errors.append("仅支持明确成功的普通收支或现有人民币双账户转账；其他行需人工核对。") }
            let accountNames = [mapped[index][5], mapped[index][6]]
            if accountNames.contains(where: { name in
                let digits = LedgerWechatFile.observedAccountDigits(name)
                return !digits.isEmpty && (accountNamesByDigits[digits]?.contains(where: { $0 != nameKey(name) }) ?? false)
            }) {
                rows[index].errors.append("存在数字编号相同但名称不同的账户，请核对。")
            }
            if accountNames.contains(where: { name in
                existingNumberedAccounts.contains { existingName, digits in
                    nameKey(name) != existingName && (name as NSString).contains(digits)
                }
            }) {
                rows[index].errors.append("导入账户名称包含已有账户编号，请核对。")
            }
            if let date = rows[index].date, date.timeIntervalSince1970 <= 0 {
                rows[index].errors.append("日期对应的时间不晚于 1970-01-01 00:00 UTC，请核对时区和原始日期。")
            }
            if let candidateID = LedgerWechatFile.candidateEntryID(inspection.candidates[index].rawID) {
                if existingEntryIDs.contains(candidateID) {
                    rows[index].errors.append("候选编号已存在，请核对现有账单。")
                }
            } else {
                rows[index].errors.append("交易编号为空，无法核对来源身份。")
            }
        }
        let projectionErrors = rows.isEmpty ? template.errors : []
        let included = rows.indices.filter { review == nil || rows[$0].duplicateCandidate == nil }
        let historyLimitErrors = review != nil && included.count > 5000 ? ["单个导入批次最多写入 5000 笔，请拆分文件。"] : []
        let errors = historyLimitErrors + inspection.warnings + projectionErrors + included.map { rows[$0] }.flatMap { row in
            row.errors.map { "第 \(row.rowNumber) 行：\($0)" } + (row.duplicateCandidate?.details.map { "第 \(row.rowNumber) 行：\($0)" } ?? [])
        } + (prepareOrdinary ? [] : ["微信账单暂不支持提交。"])
        var entries: [LedgerEntry] = prepareOrdinary ? [] : template.stagedEntries
        // Invalid projected rows never receive staged entries.
        let validProjected = template.stagedRowNumbers.map { $0 - 2 }
        let projected = Dictionary(uniqueKeysWithValues: zip(validProjected, template.stagedEntries))
        if prepareOrdinary && errors.isEmpty {
            for index in included {
                guard var entry = projected[index], let id = LedgerWechatFile.candidateEntryID(inspection.candidates[index].rawID) else { continue }
                entry.id = id
                if let source = resolvedRefunds[index] {
                    entry.kind = .refund
                    entry.sourceExpenseID = source.id
                    entry.categoryID = source.categoryID
                    entry.category = source.category
                    entry.tagIDs = source.tagIDs
                }
                entries.append(entry)
            }
        }
        let ready = prepareOrdinary && errors.isEmpty && entries.count == included.count
        let accountIDs = Set(entries.flatMap { [$0.accountID, $0.fromAccountID, $0.toAccountID].compactMap { $0 } })
        let accounts = template.stagedAccounts.filter { accountIDs.contains($0.id) }
        let usedTags = Set(entries.flatMap(\.tagIDs))
        var usedCategories = Set(entries.compactMap(\.categoryID))
        for category in template.stagedCategories.reversed() where usedCategories.contains(category.id) {
            if let parent = category.parentID { usedCategories.insert(parent) }
        }
        return LedgerCSVImportPreview(fileName: fileName, bookID: template.bookID, bookName: template.bookName,
            rows: rows, errors: errors, duplicateRowCount: rows.filter { $0.duplicateCandidate != nil }.count,
            newAccountNames: accounts.map(\.name), newExpenseCount: entries.filter { $0.kind == .expense }.count,
            newIncomeCount: entries.filter { $0.kind == .income }.count, snapshotToken: ready ? template.snapshotToken : nil, sourceHash: hash,
            stagedAccounts: ready ? accounts : [], stagedCategories: ready ? template.stagedCategories.filter { usedCategories.contains($0.id) } : [], stagedTags: ready ? template.stagedTags.filter { usedTags.contains($0.id) } : [], stagedEntries: ready ? entries : [], sourceTransactionIDs: ready ? included.map { inspection.candidates[$0].rawID } : [])
    }

    static func crossTransfer(amount: Int64, currency: String, from: LedgerAccount, to: LedgerAccount,
                              rates: [String: String]) -> (base: Int64, sourceRate: String?, leg: LedgerForeignTransfer)? {
        guard amount > 0, from.currencyCode != to.currencyCode,
              LedgerAccountValuation.supportsObservedTransferEndpoints(from: from, to: to) else { return nil }
        if currency == "CNY", LedgerAccountValuation.supportsObservedCreditRepayment(from: from, to: to),
           let baseRate = rates[from.currencyCode], let nativeRate = LedgerCurrency.reciprocalRate(baseRate),
           let native = LedgerCurrency.convert(amount, rate: nativeRate), native > 0 {
            return (amount, nil, LedgerForeignTransfer(destinationCurrencyCode: "CNY", destinationAmountMinor: amount,
                destinationRate: "1.00000000", sourceCurrencyCode: from.currencyCode, sourceAmountMinor: native, sourceRate: nativeRate))
        }
        guard currency == from.currencyCode else { return nil }
        let sourceRate = currency == "CNY" ? nil : rates[currency]
        let base: Int64
        if currency == "CNY" { base = amount }
        else if let sourceRate, let converted = LedgerCurrency.convert(amount, rate: sourceRate), converted > 0 { base = converted }
        else { return nil }
        let destinationRate: String?
        if to.currencyCode == "CNY" { destinationRate = sourceRate }
        else if currency == "CNY", let baseRate = rates[to.currencyCode] { destinationRate = LedgerCurrency.reciprocalRate(baseRate) }
        else if let sourceRate, let targetRate = rates[to.currencyCode] { destinationRate = LedgerCurrency.crossRate(sourceBaseRate: sourceRate, destinationBaseRate: targetRate) }
        else { destinationRate = nil }
        guard let destinationRate, let destination = LedgerCurrency.convert(amount, rate: destinationRate), destination > 0 else { return nil }
        return (base, sourceRate, LedgerForeignTransfer(destinationCurrencyCode: to.currencyCode,
                                                       destinationAmountMinor: destination, destinationRate: destinationRate))
    }

    private static let shippedHeader = ["日期", "类型", "金额", "一级分类", "二级分类", "账户1", "账户2", "备注", "货币", "标签"]

    static func oneOrdinaryRow(dateText: String, kind: String, amount: String,
                               category: String, account: String) -> Data {
        let row = [dateText, kind, amount, category, "", account, "", "", "CNY", ""]
            .map { value in "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
            .joined(separator: ",")
        return Data((shippedHeader.joined(separator: ",") + "\r\n" + row + "\r\n").utf8)
    }

    /// Use a version-8 UUID so selecting the same image again cannot create
    /// another bill under edited values or a different book.
    static func screenshotEntryID(sourceHash: String) -> UUID? {
        guard sourceHash.utf8.count == 64, sourceHash.utf8.allSatisfy({
            (48...57).contains($0) || (97...102).contains($0)
        }) else { return nil }
        var bytes = Array(SHA256.hash(data: Data(("ApolloCost.screenshot.v1:" + sourceHash).utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0f) | 0x80
        bytes[8] = (bytes[8] & 0x3f) | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    private struct ParseResult {
        let rows: [[String]]
        let error: String?
    }

    static func snapshotToken(document: LedgerDocument, bookID: UUID) -> String? {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            encoder.dateEncodingStrategy = .custom { date, encoder in
                var container = encoder.singleValueContainer()
                try container.encode(date.timeIntervalSince1970)
            }
            let bytes = try encoder.encode(document)
            let digest = SHA256.hash(data: Data(bookID.uuidString.utf8) + bytes)
            return digest.map { String(format: "%02x", $0) }.joined()
        } catch { return nil }
    }

    static func makePreview(data: Data, fileName: String, snapshot: LedgerCSVImportSnapshot, review: LedgerImportReviewOptions? = nil) -> LedgerCSVImportPreview {
        makePreview(data: data, fileName: fileName, snapshot: snapshot, preparedRows: nil, rowLimit: maximumRows, review: review)
    }

    private static func makePreview(data: Data, fileName: String, snapshot: LedgerCSVImportSnapshot,
                                    preparedRows: [[String]]?, rowLimit: Int, detectFieldDuplicates: Bool = true, review: LedgerImportReviewOptions? = nil) -> LedgerCSVImportPreview {
        let sourceHash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let bookID = snapshot.bookID
        guard let book = snapshot.document.books.first(where: { $0.id == bookID && !$0.isArchived }) else {
            return .failure(fileName: fileName, bookID: bookID, bookName: snapshot.bookName, message: "目标账本不存在或已归档。", sourceHash: sourceHash)
        }
        let isWorkbook = fileName.lowercased().hasSuffix(".xlsx")
        let format = isWorkbook ? "XLSX" : "CSV"
        func failure(_ message: String) -> LedgerCSVImportPreview {
            .failure(fileName: fileName, bookID: bookID, bookName: book.name, message: message, sourceHash: sourceHash)
        }
        guard review?.matches(hash: sourceHash, book: bookID) != false else {
            return failure("文件或账本已变化，请重新预览并选择映射。")
        }
        guard book.currencyCode == "CNY" else { return failure("\(format) 导入目前仅支持人民币账本。") }
        guard isWorkbook || fileName.lowercased().hasSuffix(".csv") else { return failure("请选择 CSV 或 XLSX 文件。") }
        guard data.count <= maximumFileBytes else { return failure("\(format) 文件超过 5 MiB 上限。") }

        let rows: [[String]]
        if let preparedRows {
            rows = preparedRows
        } else if isWorkbook {
            do { rows = try LedgerWorkbookImport.rows(from: data) }
            catch { return failure(error.localizedDescription) }
        } else {
            let parsed = parseRFC4180(data, allowsLF: review != nil)
            if let message = parsed.error { return failure(message) }
            rows = parsed.rows
        }
        guard let header = rows.first else { return failure("\(format) 缺少表头。") }
        let idColumns = header.indices.filter { index in
            let normalized = header[index].components(separatedBy: .whitespacesAndNewlines).joined().uppercased()
            return ["账单ID", "帳單ID", "BILLID"].contains(normalized)
        }
        guard idColumns.count <= 1 else { return failure("\(format) 只能包含一个账单 ID 列。") }
        let idColumn = idColumns.first
        var baseHeader = header
        if let idColumn { baseHeader.remove(at: idColumn) }
        guard baseHeader == shippedHeader else {
            return failure("\(format) 表头必须包含 iCost 模板 10 列，可额外添加一个账单 ID 列。")
        }
        let sourceRows = Array(rows.dropFirst())
        func normalizedBillID(_ raw: String) -> String {
            let text = raw.replacingOccurrences(of: "\"", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            if text.range(of: #"^[0-9]+\.0+$"#, options: .regularExpression) != nil {
                return String(text.prefix(while: { $0 != "." }))
            }
            return text
        }
        var seenExpenseIDs = Set<String>()
        if let idColumn {
            for row in sourceRows where row.count == header.count {
                var fields = row
                let id = normalizedBillID(fields.remove(at: idColumn))
                let kind = fields[1].trimmingCharacters(in: .whitespacesAndNewlines)
                if kind == "支出" && !id.isEmpty && !seenExpenseIDs.insert(id).inserted {
                    return failure("存在重复的支出账单 ID：\(id)，请修改后重新导入。")
                }
            }
        }
        guard !sourceRows.isEmpty else { return failure("\(format) 中没有可导入的数据行。") }
        guard sourceRows.count <= rowLimit else { return failure("\(format) 数据行超过 \(rowLimit) 行上限。") }

        guard let token = snapshotToken(document: snapshot.document, bookID: bookID) else {
            return .failure(fileName: fileName, bookID: bookID, bookName: book.name, message: "无法生成账本快照标识，请重新打开账本后重试。", sourceHash: sourceHash)
        }

        let allAccounts = snapshot.document.accounts
        let visibleAccounts = allAccounts.filter { snapshot.availableAccountIDs.contains($0.id) }
        let activeAccounts = allAccounts.filter { $0.bookID == bookID || $0.sharedAcrossBooks == true }
        let categories = snapshot.document.categories.filter { $0.bookID == bookID }
        let existingEntries = snapshot.document.entries.filter { $0.bookID == bookID }
        let existingMatches = existingEntries.reduce(into: [String: Int]()) { counts, entry in
            counts[entryFingerprint(entry), default: 0] += 1
        }
        let activeAccountKeys = Dictionary(grouping: activeAccounts, by: { nameKey($0.name) })
        let allAccountKeys = Dictionary(grouping: allAccounts, by: { nameKey($0.name) })
        let selectableIDs = Set(visibleAccounts.map(\.id))
        let availableTags = snapshot.document.tags.filter { $0.isAvailable(in: bookID) }
        let formatter = ordinaryDateFormatter(timeZoneID: snapshot.timeZoneID)

        var newAccountsByKey: [String: LedgerAccount] = [:]
        var orderedNewAccounts: [LedgerAccount] = []
        var newCategories: [LedgerCategory] = []
        var newTags: [LedgerTag] = []
        var validRows: [(rowNumber: Int, entry: LedgerEntry, fingerprint: String)] = []
        var fileMatches = [String: [Int]]()
        var previews: [LedgerCSVImportRowPreview] = []

        let nextSortValue = (allAccounts.map(\.sortOrder).max() ?? -1).addingReportingOverflow(1)
        for (offset, rawFields) in sourceRows.enumerated() {
            let rowNumber = offset + 2
            var fields = rawFields
            var rowErrors: [String] = []
            func addError(_ message: String) { if !rowErrors.contains(message) { rowErrors.append(message) } }
            guard fields.count == header.count else {
                previews.append(LedgerCSVImportRowPreview(rowNumber: rowNumber, kind: nil, amountMinor: nil, date: nil,
                    categoryName: "", accountName: "", note: "", isNewAccount: false,
                    errors: ["应有 \(header.count) 列，实际为 \(fields.count) 列。"]))
                continue
            }
            if let idColumn { fields.remove(at: idColumn) }
            rowErrors += review?.apply(to: &fields, row: rowNumber, snapshot: snapshot) ?? []

            let dateText = fields[0].trimmingCharacters(in: .whitespacesAndNewlines)
            let typeText = fields[1].trimmingCharacters(in: .whitespacesAndNewlines)
            let rawAmountText = fields[2].trimmingCharacters(in: .whitespacesAndNewlines)
            let isUnlinkedRefund = typeText == "退款" || typeText.lowercased() == "refund"
            // The observed original refund parser removes these characters
            // before scanning. Other transaction kinds keep their strict syntax.
            let amountText = isUnlinkedRefund
                ? rawAmountText.components(separatedBy: CharacterSet(charactersIn: "¥￥$€£+-,，\" ")).joined()
                : rawAmountText
            let categoryName = isUnlinkedRefund ? "退款" : fields[3].trimmingCharacters(in: .whitespacesAndNewlines)
            let secondaryCategory = isUnlinkedRefund ? "" : fields[4].trimmingCharacters(in: .whitespacesAndNewlines)
            let accountName = fields[5].trimmingCharacters(in: .whitespacesAndNewlines)
            let secondaryAccount = fields[6].trimmingCharacters(in: .whitespacesAndNewlines)
            let note = fields[7]
            let currencyInput = fields[8].trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            let currency = currencyInput.isEmpty ? "CNY" : currencyInput
            let tagsText = fields[9].trimmingCharacters(in: .whitespacesAndNewlines)

            let kind: EntryKind?
            switch typeText {
            case "支出": kind = .expense
            case "收入": kind = .income
            case "转账": kind = .transfer
            case "退款": kind = .income
            case _ where typeText.lowercased() == "refund": kind = .income
            default: kind = nil; addError("类型必须为“支出”、“收入”、“转账”或“退款”。")
            }

            let date = formatter.date(from: dateText)
            if date == nil || date.map({ formatter.string(from: $0) != dateText }) == true {
                addError("日期格式必须为 yyyy年MM月dd日 HH:mm:ss，且日期有效。")
            } else if let date, !(1900...2100).contains(formatter.calendar.component(.year, from: date)) {
                addError("日期必须位于 1900 至 2100 年。")
            }

            let amount: Int64?
            if amountText.range(of: #"^\d+(?:\.\d{1,2})?$"#, options: .regularExpression) == nil {
                amount = nil; addError("金额必须是最多两位小数的非负数字，不接受千位分隔符。")
            } else {
                amount = Money.parseMinorUnits(amountText)
                if amount == nil { addError("金额超出可用范围。") }
                else if amount == 0 { addError("金额必须大于 0。") }
            }

            if kind != .transfer && categoryName.isEmpty { addError("一级分类不能为空。") }
            var rate: String?
            var baseAmount = amount
            if currency != "CNY" {
                baseAmount = nil
                if !snapshot.ratePreferencesVerified { addError("无法安全校验与账本同目录的汇率设置。") }
                if !LedgerCurrency.codes.contains(currency) { addError("不支持此外币。") }
                else if let candidate = snapshot.currencyRates[currency], let amount,
                        let converted = LedgerCurrency.convert(amount, rate: candidate), converted > 0 {
                    rate = candidate; baseAmount = converted
                } else { addError("外币缺少有效的本机汇率，无法安全换算。") }
            }
            if kind != .transfer && !secondaryAccount.isEmpty { addError("普通账单不能填写账户2。") }
            if kind == .transfer && accountName.isEmpty && secondaryAccount.isEmpty { addError("转账两端不能同时为空。") }
            if secondaryAccount.count > maximumNameCharacters { addError("账户2名称不能超过 60 个字。") }
            if note.utf8.count > maximumNoteBytes { addError("备注不能超过 2 KiB。") }
            if categoryName.count > maximumNameCharacters { addError("一级分类名称不能超过 60 个字。") }
            if secondaryCategory.count > maximumNameCharacters { addError("二级分类名称不能超过 60 个字。") }
            if accountName.count > maximumNameCharacters { addError("账户名称不能超过 60 个字。") }
            if kind != .transfer && accountName.isEmpty { addError("账户1不能为空；当前不推断外部账户语义。") }

            func resolveAccount(_ accountName: String) -> (LedgerAccount?, Bool) {
                var account: LedgerAccount?
                var isNewAccount = false
                if !accountName.isEmpty && accountName.count <= maximumNameCharacters {
                    let key = nameKey(accountName)
                    let candidates = activeAccountKeys[key] ?? []
                    if candidates.count > 1 {
                        addError("本账本中存在多个同名账户，无法确定导入去向。")
                    } else if let matched = candidates.first {
                        account = matched
                        let nativeAccountAllowed = ((kind == .transfer && matched.kind == .cash) ||
                            (kind != .transfer && ((currency != "CNY" && matched.currencyCode == currency) || isUnlinkedRefund) && matched.kind != .credit && matched.kind != .loan)) &&
                            matched.currencyCode != "CNY" &&
                            LedgerCurrency.convert(0, rate: matched.assetValuationRate ?? "") == 0
                        if matched.isArchived || matched.selectableForRecords == false ||
                            (matched.currencyCode != "CNY" && !nativeAccountAllowed) || !selectableIDs.contains(matched.id) {
                            addError("匹配账户已归档、不可用于记账、币种不符或当前隐藏，请先处理账户后重试。")
                        }
                    } else if !(allAccountKeys[key] ?? []).isEmpty {
                        addError("同名账户位于其他账本或不可见范围，不能自动复用或新建。")
                    } else if let planned = newAccountsByKey[key] {
                        account = planned; isNewAccount = true
                    } else if nextSortValue.overflow {
                        addError("账户排序数据已超出可用范围，无法创建未知账户。")
                    } else {
                        if let type = LedgerAccountType.find("其他资产") {
                            let index = orderedNewAccounts.count
                            let order = nextSortValue.partialValue.addingReportingOverflow(index)
                            if order.overflow {
                                addError("新增账户排序数据已超出可用范围。")
                            } else {
                                var created = LedgerAccount(name: accountName, openingBalanceMinor: 0, bookID: bookID,
                                                            kind: type.kind, currencyCode: "CNY", openingBalanceDate: .distantPast,
                                                            sortOrder: order.partialValue)
                                created.typeIdentifier = type.id
                                newAccountsByKey[key] = created
                                orderedNewAccounts.append(created)
                                account = created; isNewAccount = true
                            }
                        } else {
                            addError("本机未找到“其他资产”账户类型，无法创建未知账户。")
                        }
                    }
                }

                return (account, isNewAccount)
            }
            let (account, isNewAccount) = resolveAccount(accountName)
            let (destinationAccount, isNewDestination) = kind == .transfer ? resolveAccount(secondaryAccount) : (nil, false)

            func resolveCategory(_ name: String, kind: EntryKind, parentID: UUID?) -> LedgerCategory? {
                let all = categories + newCategories
                let matches = all.filter { $0.kind == kind && $0.name == name && $0.parentID == parentID }
                if matches.count > 1 || matches.contains(where: { $0.isArchived || !$0.isOrdinaryEntryCategory }) {
                    addError("分类同名、已归档或不可用于普通账单，请先处理。")
                    return nil
                }
                if let match = matches.first { return match }
                if parentID == nil && all.contains(where: { $0.kind == kind && $0.name == name && $0.parentID != nil }) {
                    addError("一级分类名称与现有二级分类冲突，请先处理。")
                    return nil
                }
                let order = (all.map(\.sortOrder).max() ?? -1).addingReportingOverflow(1)
                guard !order.overflow else { addError("分类排序超出可用范围。"); return nil }
                let created = LedgerCategory(bookID: bookID, name: name, kind: kind, parentID: parentID, sortOrder: order.partialValue)
                newCategories.append(created)
                return created
            }
            var selectedCategory: LedgerCategory?
            if let kind, kind != .transfer, !categoryName.isEmpty, categoryName.count <= maximumNameCharacters, secondaryCategory.count <= maximumNameCharacters,
               let parent = resolveCategory(categoryName, kind: kind, parentID: nil) {
                selectedCategory = secondaryCategory.isEmpty ? parent : resolveCategory(secondaryCategory, kind: kind, parentID: parent.id)
            }
            var selectedTagIDs: [UUID] = []
            for name in tagsText.split(separator: "#", omittingEmptySubsequences: true).map({ String($0).trimmingCharacters(in: .whitespacesAndNewlines) }).filter({ !$0.isEmpty }) {
                guard name.count <= maximumNameCharacters else { addError("标签名称不能超过 60 个字。"); continue }
                let matches = (availableTags + newTags).filter { $0.name == name }
                if matches.count > 1 || matches.contains(where: { $0.isArchived == true }) { addError("标签同名或已归档，请先处理。"); continue }
                let tag: LedgerTag
                if let existing = matches.first { tag = existing }
                else {
                    let order = ((snapshot.document.tags + newTags).map(\.sortOrder).max() ?? -1).addingReportingOverflow(1)
                    guard !order.overflow else { addError("标签排序超出可用范围。"); continue }
                    tag = LedgerTag(bookID: bookID, name: name, sortOrder: order.partialValue)
                    newTags.append(tag)
                }
                if !selectedTagIDs.contains(tag.id) { selectedTagIDs.append(tag.id) }
            }

            var crossLeg: LedgerForeignTransfer?
            if review != nil, kind == .transfer, let account, account.id == destinationAccount?.id {
                addError("转出与转入账户须不同。")
            }
            if kind == .transfer {
                let isCrossCurrency = account != nil && destinationAccount != nil && account?.currencyCode != destinationAccount?.currencyCode
                if isCrossCurrency, let from = account, let to = destinationAccount, let amount {
                    if !snapshot.ratePreferencesVerified { addError("无法安全校验与账本同目录的汇率设置。") }
                    if let cross = crossTransfer(amount: amount, currency: currency, from: from, to: to, rates: snapshot.currencyRates) {
                        baseAmount = cross.base; rate = cross.sourceRate; crossLeg = cross.leg
                    } else { addError("跨币种账户、计价币种或本机汇率不支持此转账。") }
                } else if currency != "CNY" || account?.currencyCode != nil && account?.currencyCode != "CNY" || destinationAccount?.currencyCode != nil && destinationAccount?.currencyCode != "CNY" {
                    addError("外币转账需要支持的两个不同币种本地账户。")
                }
            }

            if let kind, let date, let amount, let baseAmount, rowErrors.isEmpty,
               kind == .transfer ? (account != nil || destinationAccount != nil) : (account != nil && selectedCategory != nil) {
                var candidateEntry = LedgerEntry(date: date, kind: kind, amountMinor: baseAmount,
                    accountID: kind == .transfer ? nil : account?.id,
                    fromAccountID: kind == .transfer ? account?.id : nil,
                    toAccountID: kind == .transfer ? destinationAccount?.id : nil,
                    category: kind == .transfer ? "账户互转" : selectedCategory!.name,
                    note: note, bookID: bookID, categoryID: kind == .transfer ? nil : selectedCategory?.id,
                    currencyCode: currency, exchangeRate: rate,
                    originalAmountMinor: currency == "CNY" ? nil : amount)
                candidateEntry.tagIDs = selectedTagIDs
                candidateEntry.foreignTransfer = crossLeg
                let fingerprint = entryFingerprint(candidateEntry)
                validRows.append((rowNumber, candidateEntry, fingerprint))
                fileMatches[fingerprint, default: []].append(rowNumber)
            }
            previews.append(LedgerCSVImportRowPreview(rowNumber: rowNumber, kind: kind, amountMinor: amount,
                date: date, categoryName: categoryName, accountName: kind == .transfer ? "\(accountName.isEmpty ? "外部账户" : accountName) → \(secondaryAccount.isEmpty ? "外部账户" : secondaryAccount)" : accountName, note: note,
                isNewAccount: isNewAccount || isNewDestination, errors: rowErrors,
                currencyCode: currency, exchangeRate: rate, baseAmountMinor: baseAmount,
                destinationCurrencyCode: crossLeg?.destinationCurrencyCode, destinationAmountMinor: crossLeg?.destinationAmountMinor,
                destinationRate: crossLeg?.destinationRate,
                tagNames: selectedTagIDs.compactMap { id in (availableTags + newTags).first { $0.id == id }?.name },
                sourceCurrencyCode: crossLeg?.sourceCurrencyCode, sourceAmountMinor: crossLeg?.sourceAmountMinor, sourceRate: crossLeg?.sourceRate))

        }

        // Resolve source references after reading every row, so file order does not
        // silently change which expense a refund refers to.
        if let idColumn {
            var expenseByID: [String: (entry: LedgerEntry, rowNumber: Int)] = [:]
            for row in validRows where row.entry.kind == .expense {
                let raw = sourceRows[row.rowNumber - 2]
                let key = normalizedBillID(raw[idColumn])
                if !key.isEmpty { expenseByID[key] = (row.entry, row.rowNumber) }
            }
            for index in validRows.indices {
                let rowNumber = validRows[index].rowNumber
                let raw = sourceRows[rowNumber - 2]
                var base = raw
                let key = normalizedBillID(base.remove(at: idColumn))
                let type = base[1].trimmingCharacters(in: .whitespacesAndNewlines)
                guard type == "退款" || type.lowercased() == "refund", let matched = expenseByID[key] else { continue }
                let source = matched.entry
                let refundCurrency = validRows[index].entry.currencyCode
                if source.currencyCode != "CNY" && source.currencyCode != refundCurrency {
                    let entry = validRows[index].entry
                    let sourceAmount = refundCurrency == "CNY" ? entry.amountMinor : entry.originalAmountMinor
                    let refundRate = refundCurrency == "CNY" ? "1" : entry.exchangeRate
                    guard let accountID = entry.accountID,
                          let destinationAccount = (allAccounts + orderedNewAccounts).first(where: { $0.id == accountID }),
                          let sourceAmount, let refundRate, let expenseRate = source.exchangeRate,
                          let cross = LedgerRefundConversionSnapshot.make(sourceCurrency: refundCurrency,
                              targetCurrency: source.currencyCode, sourceMinor: sourceAmount,
                              sourceRateToCNY: refundRate, targetRateToCNY: expenseRate,
                              supportedCurrencies: LedgerCurrency.codes), cross.baseMinor == entry.amountMinor else {
                        previews[rowNumber - 2].errors.append("不同币种退款需要可用到账账户及有效汇率。")
                        continue
                    }
                    if destinationAccount.currencyCode == source.currencyCode && cross.roundedTargetMinor == 0 {
                        previews[rowNumber - 2].errors.append("退款折算后不足到账账户最小金额，无法安全入账。")
                        continue
                    }
                    if destinationAccount.currencyCode != "CNY" && destinationAccount.currencyCode != source.currencyCode {
                        guard let accountRate = snapshot.currencyRates[destinationAccount.currencyCode],
                              let posting = LedgerRefundAccountPostingSnapshot.make(refund: cross, accountCurrency: destinationAccount.currencyCode,
                                  accountRateToCNY: accountRate, supportedCurrencies: LedgerCurrency.codes) else {
                            previews[rowNumber - 2].errors.append("到账币种汇率无效或金额不足最小单位。")
                            continue
                        }
                        validRows[index].entry.thirdCurrencyRefundPosting = posting
                    }
                    validRows[index].entry.crossCurrencyRefund = cross
                    validRows[index].entry.currencyCode = source.currencyCode
                    validRows[index].entry.exchangeRate = expenseRate
                    validRows[index].entry.originalAmountMinor = cross.roundedTargetMinor
                }
                if source.currencyCode == "CNY" && refundCurrency != "CNY" {
                    let entry = validRows[index].entry
                    guard let accountID = entry.accountID,
                          let destinationAccount = (allAccounts + orderedNewAccounts).first(where: { $0.id == accountID }),
                          (destinationAccount.currencyCode == "CNY" || (destinationAccount.kind != .credit && destinationAccount.kind != .loan)),
                          let original = entry.originalAmountMinor, let rate = entry.exchangeRate,
                          LedgerCurrency.convert(original, rate: rate) == entry.amountMinor else {
                        previews[rowNumber - 2].errors.append("外币关联退款需要可用普通账户及有效汇率。")
                        continue
                    }
                    let fx = LedgerImportedRefundFX(sourceCurrencyCode: entry.currencyCode, sourceAmountMinor: original, rateToCNY: rate)
                    if destinationAccount.currencyCode != "CNY" && destinationAccount.currencyCode != entry.currencyCode {
                        guard let conversion = fx.conversionToCNY, let accountRate = snapshot.currencyRates[destinationAccount.currencyCode],
                              let posting = LedgerRefundAccountPostingSnapshot.make(refund: conversion, accountCurrency: destinationAccount.currencyCode,
                                  accountRateToCNY: accountRate, supportedCurrencies: LedgerCurrency.codes) else {
                            previews[rowNumber - 2].errors.append("到账币种汇率无效或金额不足最小单位。")
                            continue
                        }
                        validRows[index].entry.thirdCurrencyRefundPosting = posting
                    }
                    validRows[index].entry.importedRefundFX = fx
                    validRows[index].entry.currencyCode = "CNY"
                    validRows[index].entry.exchangeRate = nil
                    validRows[index].entry.originalAmountMinor = nil
                }
                validRows[index].entry.kind = .refund
                validRows[index].entry.sourceExpenseID = source.id
                validRows[index].entry.categoryID = source.categoryID
                validRows[index].entry.category = source.category
                validRows[index].entry.tagIDs = source.tagIDs
                validRows[index].fingerprint = entryFingerprint(validRows[index].entry)
                previews[rowNumber - 2].kind = .refund
                previews[rowNumber - 2].categoryName = source.category
                previews[rowNumber - 2].sourceRowNumber = matched.rowNumber
                previews[rowNumber - 2].tagNames = source.tagIDs.compactMap { id in (availableTags + newTags).first { $0.id == id }?.name }
            }
            fileMatches.removeAll()
            for row in validRows { fileMatches[row.fingerprint, default: []].append(row.rowNumber) }
        }

        // Refund account validation is deferred until a linked expense can
        // establish the target currency; unlinked mismatches still fail closed.
        for row in validRows where row.entry.kind != .transfer {
            if let accountID = row.entry.accountID,
               let account = (allAccounts + orderedNewAccounts).first(where: { $0.id == accountID }),
               account.currencyCode != "CNY", account.currencyCode != row.entry.currencyCode,
               row.entry.thirdCurrencyRefundPosting?.accountCurrency != account.currencyCode,
               row.entry.importedRefundFX?.sourceCurrencyCode != account.currencyCode {
                previews[row.rowNumber - 2].errors.append("到账外币账户须与关联支出的币种一致。")
            }
        }

        for row in validRows where row.entry.kind == .refund {
            guard let accountID = row.entry.accountID,
                  let account = (allAccounts + orderedNewAccounts).first(where: { $0.id == accountID }),
                  account.currencyCode != "CNY",
                  let amount = LedgerAccountValuation.nativeOrdinaryAmount(row.entry, account: account) else { continue }
            previews[row.rowNumber - 2].refundAccountCurrencyCode = account.currencyCode
            previews[row.rowNumber - 2].refundAccountAmountMinor = amount
        }

        // Resolve groups after parsing so both the first row and every later
        // identical row stay visible for review. No row is inferred to be first-party.
        var stagedEntries: [LedgerEntry] = []
        var stagedRowNumbers: [Int] = []
        var duplicateRowCount = 0
        for row in validRows {
            let group = fileMatches[row.fingerprint] ?? []
            let existing = existingMatches[row.fingerprint] ?? 0
            let repeatedInFile = group.count > 1 && (review == nil || group.first != row.rowNumber)
            if detectFieldDuplicates && (repeatedInFile || existing > 0) {
                duplicateRowCount += 1
                previews[row.rowNumber - 2].duplicateCandidate = LedgerCSVImportDuplicateCandidate(
                    firstOtherFileRow: group.first { $0 != row.rowNumber }, otherFileRowCount: group.count - 1,
                    existingBillCount: existing)
            } else {
                stagedEntries.append(row.entry)
                stagedRowNumbers.append(row.rowNumber)
            }
        }
        if review != nil {
            let kept = Set(stagedEntries.map(\.id))
            for row in validRows where row.entry.sourceExpenseID.map({ !kept.contains($0) }) == true && previews[row.rowNumber - 2].duplicateCandidate == nil {
                previews[row.rowNumber - 2].errors.append("关联的原消费已被跳过，请核对退款来源。")
            }
        }
        let stagedAccountIDs = Set(stagedEntries.flatMap { [$0.accountID, $0.fromAccountID, $0.toAccountID].compactMap { $0 } })
        let usedNewAccounts = orderedNewAccounts.filter { stagedAccountIDs.contains($0.id) }
        var usedCategoryIDs = Set(stagedEntries.compactMap(\.categoryID))
        for category in newCategories.reversed() where usedCategoryIDs.contains(category.id) {
            if let parentID = category.parentID { usedCategoryIDs.insert(parentID) }
        }
        let usedCategories = newCategories.filter { usedCategoryIDs.contains($0.id) }
        let usedTagIDs = Set(stagedEntries.flatMap(\.tagIDs))
        let usedTags = newTags.filter { usedTagIDs.contains($0.id) }
        let errors = previews.flatMap { row in
            var messages = row.errors.map { "第 \(row.rowNumber) 行：\($0)" }
            if review == nil, let candidate = row.duplicateCandidate {
                messages.append("第 \(row.rowNumber) 行待人工辨别，已阻止重复导入。" + candidate.details.joined())
            }
            return messages
        }
        return LedgerCSVImportPreview(fileName: fileName, bookID: bookID, bookName: book.name, rows: previews,
            errors: errors, duplicateRowCount: duplicateRowCount, newAccountNames: usedNewAccounts.map(\.name),
            newExpenseCount: stagedEntries.filter { $0.kind == .expense }.count,
            newIncomeCount: stagedEntries.filter { $0.kind == .income }.count,
            snapshotToken: token, sourceHash: sourceHash, stagedAccounts: usedNewAccounts, stagedCategories: usedCategories, stagedTags: usedTags, stagedEntries: stagedEntries, stagedRowNumbers: stagedRowNumbers)
    }

    private static func nameKey(_ value: String) -> String { value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    public static func ordinaryDateFormatter(timeZoneID: String) -> DateFormatter {
        let timeZone = TimeZone(identifier: timeZoneID) ?? TimeZone.current
        let formatter = DateFormatter()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy年MM月dd日 HH:mm:ss"
        formatter.isLenient = false
        return formatter
    }

    static func entryFingerprint(_ entry: LedgerEntry) -> String {
        let dateBits = entry.date.timeIntervalSince1970.bitPattern
        let refundSource: String
        let fingerprintAmount: Int64
        let fingerprintCurrency: String
        if let cross = entry.crossCurrencyRefund {
            refundSource = cross.sourceCurrency + ":" + String(cross.sourceMinor)
            fingerprintAmount = cross.sourceMinor
            fingerprintCurrency = cross.sourceCurrency
        } else if let foreign = entry.importedRefundFX {
            refundSource = foreign.sourceCurrencyCode + ":" + String(foreign.sourceAmountMinor)
            fingerprintAmount = foreign.sourceAmountMinor
            fingerprintCurrency = foreign.sourceCurrencyCode
        } else {
            refundSource = ""
            fingerprintAmount = entry.originalAmountMinor ?? entry.amountMinor
            fingerprintCurrency = entry.currencyCode
        }
        return [entry.bookID?.uuidString ?? "", entry.kind.rawValue, String(dateBits), String(fingerprintAmount),
                entry.categoryID?.uuidString ?? "", entry.accountID?.uuidString ?? "", entry.fromAccountID?.uuidString ?? "", entry.toAccountID?.uuidString ?? "", fingerprintCurrency,
                entry.note, entry.tagIDs.map(\.uuidString).sorted().joined(separator: ","), String(entry.discountMinor),
                String(entry.feeMinor), entry.isReimbursable ? "1" : "0", entry.excludeFromBudget ? "1" : "0",
                entry.excludeFromIncomeExpense ? "1" : "0", entry.splitLines.isEmpty ? "0" : "1", refundSource].joined(separator: "|")
    }

    private static func parseRFC4180(_ data: Data, allowsLF: Bool = false) -> ParseResult {
        guard data.count <= maximumFileBytes else { return ParseResult(rows: [], error: "CSV 文件超过 5 MiB 上限。") }
        guard String(data: data, encoding: .utf8) != nil else { return ParseResult(rows: [], error: "CSV 必须使用有效 UTF-8 编码。") }
        var bytes = Array(data)
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes.removeFirst(3) }
        guard !bytes.isEmpty else { return ParseResult(rows: [], error: "CSV 文件为空。") }

        var records: [[String]] = []
        var row: [String] = []
        var field: [UInt8] = []
        var inQuotes = false
        var afterQuote = false
        var recordStarted = false
        var index = 0

        func fieldString(_ data: [UInt8]) -> String? { String(bytes: data, encoding: .utf8) }
        func addByte(_ byte: UInt8) throws {
            field.append(byte)
            if field.count > maximumFieldBytes { throw NSError(domain: "ApolloCost.CSV", code: 1, userInfo: [NSLocalizedDescriptionKey: "CSV 单元格超过 16 KiB 上限。"] ) }
        }
        func finishField() throws {
            guard let value = fieldString(field) else { throw NSError(domain: "ApolloCost.CSV", code: 2, userInfo: [NSLocalizedDescriptionKey: "CSV 单元格不是有效 UTF-8。"] ) }
            guard row.count < shippedHeader.count + 1 else { throw NSError(domain: "ApolloCost.CSV", code: 3, userInfo: [NSLocalizedDescriptionKey: "CSV 数据列超过允许的 11 列。"] ) }
            row.append(value); field.removeAll(keepingCapacity: true); afterQuote = false; recordStarted = true
        }
        func finishRecord() throws {
            try finishField()
            records.append(row); row.removeAll(keepingCapacity: true); recordStarted = false
            guard records.count <= maximumRows + 1 else { throw NSError(domain: "ApolloCost.CSV", code: 4, userInfo: [NSLocalizedDescriptionKey: "CSV 数据行超过 5000 行上限。"] ) }
        }

        do {
            while index < bytes.count {
                let byte = bytes[index]
                if inQuotes {
                    if byte == 0x22 {
                        if index + 1 < bytes.count && bytes[index + 1] == 0x22 {
                            try addByte(0x22); index += 2; continue
                        }
                        inQuotes = false; afterQuote = true; index += 1; continue
                    }
                    if byte == 0x0D {
                        guard index + 1 < bytes.count && bytes[index + 1] == 0x0A else { throw csvError("带引号字段中的换行必须为 CRLF。") }
                        try addByte(0x0D); try addByte(0x0A); index += 2; continue
                    }
                    if byte == 0x0A && !allowsLF { throw csvError("带引号字段中的换行必须为 CRLF。") }
                    try addByte(byte); index += 1; continue
                }

                if afterQuote {
                    if allowsLF && byte == 0x0A { try finishRecord(); index += 1; continue }
                    if byte == 0x2C { try finishField(); index += 1; continue }
                    if byte == 0x0D {
                        guard index + 1 < bytes.count && bytes[index + 1] == 0x0A else { throw csvError("CSV 行尾必须使用 CRLF。") }
                        try finishRecord(); index += 2; continue
                    }
                    throw csvError("双引号结束后只能接逗号、CRLF 或文件结尾。")
                }

                if byte == 0x22 {
                    guard field.isEmpty else { throw csvError("未加引号字段中出现双引号。") }
                    inQuotes = true; recordStarted = true; index += 1; continue
                }
                if byte == 0x2C { try finishField(); index += 1; continue }
                if byte == 0x0D {
                    guard index + 1 < bytes.count && bytes[index + 1] == 0x0A else { throw csvError("CSV 行尾必须使用 CRLF。") }
                    try finishRecord(); index += 2; continue
                }
                if byte == 0x0A {
                    guard allowsLF else { throw csvError("CSV 行尾必须使用 CRLF。") }
                    try finishRecord(); index += 1; continue
                }
                try addByte(byte); recordStarted = true; index += 1
            }
            guard !inQuotes else { throw csvError("CSV 引号未闭合。") }
            if recordStarted || !row.isEmpty || !field.isEmpty || afterQuote { try finishRecord() }
            return ParseResult(rows: records, error: nil)
        } catch {
            return ParseResult(rows: [], error: error.localizedDescription)
        }
    }

    private static func csvError(_ message: String) -> NSError {
        NSError(domain: "ApolloCost.CSV", code: 5, userInfo: [NSLocalizedDescriptionKey: message])
    }
}

private final class WorkbookXMLNode {
    private enum Content {
        case text(String)
        case element(WorkbookXMLNode)
    }

    let localName: String
    let uri: String?
    let attributes: [String: String]
    private var content: [Content] = []
    private var pendingText = ""

    init(localName: String, uri: String?, attributes: [String: String]) {
        self.localName = localName
        self.uri = uri
        self.attributes = attributes
    }

    func appendText(_ text: String) { pendingText += text }

    func appendChild(_ child: WorkbookXMLNode) {
        if !pendingText.isEmpty {
            content.append(.text(pendingText))
            pendingText = ""
        }
        content.append(.element(child))
    }

    func elements(named name: String) -> [WorkbookXMLNode] {
        content.compactMap { item in
            guard case .element(let child) = item, child.localName == name, child.uri == uri else { return nil }
            return child
        }
    }

    var stringValue: String {
        var text = ""
        appendStringValue(to: &text)
        return text
    }

    private func appendStringValue(to text: inout String) {
        for item in content {
            switch item {
            case .text(let value): text += value
            case .element(let child): child.appendStringValue(to: &text)
            }
        }
        text += pendingText
    }
}

private final class WorkbookXMLParserDelegate: NSObject, XMLParserDelegate {
    private var stack: [WorkbookXMLNode] = []
    private(set) var root: WorkbookXMLNode?
    private var elementCount = 0
    private(set) var aborted = false

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName: String?, attributes attributeDict: [String: String]) {
        // Bound the object graph as well as the inflated XML bytes. A full template
        // with 5,001 rows of 11 inline-string cells needs fewer than 175,000 nodes.
        elementCount += 1
        guard elementCount <= 500_000, stack.count < 128, root == nil || !stack.isEmpty else {
            aborted = true
            parser.abortParsing()
            return
        }
        let element = WorkbookXMLNode(localName: elementName, uri: namespaceURI, attributes: attributeDict)
        if let parent = stack.last {
            parent.appendChild(element)
        } else {
            root = element
        }
        stack.append(element)
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        _ = stack.popLast()
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { stack.last?.appendText(string) }

    func parser(_ parser: XMLParser, foundCDATA data: Data) {
        guard let text = String(data: data, encoding: .utf8) else { aborted = true; parser.abortParsing(); return }
        stack.last?.appendText(text)
    }
}

public enum LedgerWorkbookImport {
    private static let spreadsheetNamespaces: Set<String> = [
        "http://schemas.openxmlformats.org/spreadsheetml/2006/main",
        "http://purl.oclc.org/ooxml/spreadsheetml/main"
    ]
    private static let relationshipNamespace = "http://schemas.openxmlformats.org/package/2006/relationships"
    private static let maximumPartBytes = 12 * 1024 * 1024

    public static func rows(from data: Data) throws -> [[String]] {
        guard data.count <= LedgerCSVImport.maximumFileBytes else { throw error("XLSX 文件超过 5 MiB 上限。") }
        let workbook = try readPart("xl/workbook.xml", from: data)
        let relationships = try readPart("xl/_rels/workbook.xml.rels", from: data)
        guard workbook.localName == "workbook", spreadsheetNamespaces.contains(workbook.uri ?? ""),
              relationships.localName == "Relationships", relationships.uri == relationshipNamespace else {
            throw error("无法识别 Excel 工作簿结构。")
        }
        let sheets = workbook.elements(named: "sheets").flatMap { $0.elements(named: "sheet") }
        guard sheets.count == 1, let sheet = sheets.first,
              sheet.attributes["state"].map({ $0 == "visible" }) ?? true,
              let sheetID = sheet.attributes.first(where: { $0.key.split(separator: ":").last == "id" })?.value else {
            throw error("XLSX 必须只包含一张可见的模板工作表。")
        }
        let uses1904: Bool
        switch workbook.elements(named: "workbookPr").first?.attributes["date1904"] {
        case nil, "0", "false": uses1904 = false
        case "1", "true": uses1904 = true
        default: throw error("无法识别 XLSX 日期系统。")
        }
        let links = relationships.elements(named: "Relationship")
        let sheetPart = try partPath(in: links.filter { $0.attributes["Id"] == sheetID },
                                     kind: "worksheet")
        let sharedLinks = links.filter { isRelationship($0, kind: "sharedStrings") }
        let shared: [String]
        if sharedLinks.isEmpty {
            shared = []
        } else {
            let root = try readPart(partPath(in: sharedLinks, kind: "sharedStrings"), from: data)
            guard root.localName == "sst", spreadsheetNamespaces.contains(root.uri ?? "") else {
                throw error("无法识别 XLSX 文本数据。")
            }
            shared = root.elements(named: "si").map(stringContent)
        }

        let worksheet = try readPart(sheetPart, from: data)
        let tables = worksheet.elements(named: "sheetData")
        guard worksheet.localName == "worksheet", spreadsheetNamespaces.contains(worksheet.uri ?? ""),
              tables.count == 1 else {
            throw error("无法识别 XLSX 工作表数据。")
        }

        var rows: [[String]] = []
        var totalBytes = 0
        let physicalRows = tables[0].elements(named: "row")
        for row in physicalRows {
            // The header may add one bill-ID column. Later rows use the
            // header's width so unexpected data beyond it is still rejected.
            var fields = Array(repeating: "", count: rows.first?.count ?? 11)
            var previousColumn = -1
            guard let number = row.attributes["r"].flatMap(Int.init),
                  number == rows.count + 1 else {
                throw error("XLSX 数据必须从第 1 行连续填写。")
            }
            guard number <= LedgerCSVImport.maximumRows + 1 else {
                throw error("XLSX 数据行超过 5000 行上限。")
            }
            for cell in row.elements(named: "c") {
                guard let reference = cell.attributes["r"],
                      let first = reference.utf8.first, (65...75).contains(first),
                      Int(first) - 65 < fields.count,
                      String(reference.dropFirst()) == String(number), Int(first) - 65 > previousColumn else {
                    throw error("XLSX 第 \(number) 行包含模板外的列或无效单元格。")
                }
                let column = Int(first) - 65
                previousColumn = column
                let dateColumn = rows.first?.firstIndex(of: "日期") ?? 0
                let value = try readValue(cell, shared: shared, isDate: number > 1 && column == dateColumn, uses1904: uses1904)
                let bytes = value.utf8.count
                guard bytes <= LedgerCSVImport.maximumFieldBytes else {
                    throw error("XLSX 单元格超过 16 KiB 上限。")
                }
                totalBytes += bytes
                guard totalBytes <= LedgerCSVImport.maximumFileBytes else {
                    throw error("XLSX 展开的单元格文本超过 5 MiB 上限。")
                }
                fields[column] = value
            }
            if rows.isEmpty && fields.last?.isEmpty == true { fields.removeLast() }
            rows.append(fields)
        }
        while rows.last?.allSatisfy(\.isEmpty) == true { rows.removeLast() }
        return rows
    }

    private static func readValue(_ cell: WorkbookXMLNode, shared: [String], isDate: Bool, uses1904: Bool) throws -> String {
        guard cell.elements(named: "f").isEmpty else { throw error("XLSX 含有公式。请将公式替换为值后再导入。") }
        let raw = cell.elements(named: "v").first?.stringValue ?? ""
        switch cell.attributes["t"] {
        case nil, "n":
            return isDate && !raw.isEmpty ? try dateText(raw, uses1904: uses1904) : raw
        case "inlineStr":
            return cell.elements(named: "is").first.map(stringContent) ?? ""
        case "s":
            guard let index = Int(raw), shared.indices.contains(index) else { throw error("XLSX 单元格的文本引用无效。") }
            return shared[index]
        default:
            throw error("XLSX 含有不支持的单元格类型。请填写文本、数字或普通 Excel 日期。")
        }
    }

    private static func dateText(_ serial: String, uses1904: Bool) throws -> String {
        guard let number = Double(serial), number.isFinite, number >= (uses1904 ? 0 : 1), number < 74_000 else {
            throw error("XLSX 日期超出可导入范围。")
        }
        let seconds = Int((number * 86_400).rounded())
        if !uses1904, seconds / 86_400 == 60 { throw error("XLSX 包含无效的 1900 年 2 月 29 日。") }
        // Use UTC to decode Excel wall-clock components. The ledger then interprets
        // those same components using its existing local-time policy.
        let formatter = LedgerCSVImport.ordinaryDateFormatter(timeZoneID: "UTC")
        let origin = uses1904 ? "1904年01月01日 00:00:00" : "1899年12月31日 00:00:00"
        guard let epoch = formatter.date(from: origin) else { throw error("无法读取 XLSX 日期。") }
        let corrected = !uses1904 && seconds / 86_400 > 60 ? seconds - 86_400 : seconds
        return formatter.string(from: epoch.addingTimeInterval(Double(corrected)))
    }

    private static func stringContent(_ node: WorkbookXMLNode) -> String {
        node.elements(named: "t").map(\.stringValue).joined()
            + node.elements(named: "r").flatMap { $0.elements(named: "t") }.map(\.stringValue).joined()
    }

    private static func isRelationship(_ element: WorkbookXMLNode, kind: String) -> Bool {
        guard let type = element.attributes["Type"] else { return false }
        return type == "http://schemas.openxmlformats.org/officeDocument/2006/relationships/\(kind)"
            || type == "http://purl.oclc.org/ooxml/officeDocument/relationships/\(kind)"
    }

    private static func partPath(in links: [WorkbookXMLNode], kind: String) throws -> String {
        guard links.count == 1, let link = links.first, isRelationship(link, kind: kind),
              link.attributes["TargetMode"].map({ $0 == "Internal" }) ?? true,
              let target = link.attributes["Target"] else {
            throw error("XLSX 工作簿的内部文件引用无效。")
        }
        let path = target.hasPrefix("/") ? String(target.dropFirst()) : "xl/" + target
        guard path.hasPrefix("xl/"), path.utf8.count <= 250, path.hasSuffix(".xml"),
              path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy({ segment in
                  !segment.isEmpty && segment != "." && segment != ".." && segment.utf8.allSatisfy {
                      (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45, 46, 95].contains($0)
                  }
              }) else { throw error("XLSX 工作簿的内部文件路径不受支持。") }
        return path
    }

    private static func readPart(_ member: String, from archiveData: Data) throws -> WorkbookXMLNode {
        let unreadable = "无法读取 XLSX 工作簿。请检查文件是否损坏或加密。"
        let bytes: Data
        do {
            bytes = try LedgerZipArchive.readEntry(named: member, from: archiveData, maxBytes: maximumPartBytes)
        } catch let failure as NSError where failure.domain == LedgerZipArchive.errorDomain
            && failure.code == LedgerZipArchive.ErrorCode.sizeLimit.rawValue {
            throw error("XLSX 内部文件超过读取上限。")
        } catch {
            throw Self.error(unreadable)
        }
        guard !bytes.contains(0), bytes.range(of: Data("<!DOCTYPE".utf8)) == nil,
              String(data: bytes, encoding: .utf8) != nil else {
            throw error(unreadable)
        }
        let delegate = WorkbookXMLParserDelegate()
        let parser = XMLParser(data: bytes)
        parser.delegate = delegate
        parser.shouldProcessNamespaces = true
        parser.shouldReportNamespacePrefixes = false
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        guard parser.parse(), !delegate.aborted, parser.parserError == nil, let root = delegate.root else { throw error(unreadable) }
        return root
    }

    private static func error(_ message: String) -> NSError {
        NSError(domain: "ApolloCost.WorkbookImport", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
