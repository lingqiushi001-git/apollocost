import Foundation
import CryptoKit

public enum LedgerImportDecision: String, Codable, Sendable { case skipDuplicates, importAll }
public enum LedgerImportSubtype: String, Codable, Sendable { case template, xlsx, wechat }

public struct LedgerImportRowMapping: Equatable, Codable {
    public let sourceKey: String?
    public let fingerprint: String
    public let logicalIndex: Int
    public let originalCandidateID: UUID
    public let actualEntryID: UUID
    public let collisionCounter: Int?
    public internal(set) var isForcedReplica: Bool
}

struct LedgerImportContext {
    let subtype: LedgerImportSubtype
    let batchID: UUID
    let timeZoneID: String
    let rateRevision: Data?
    let rates: [String: String]
    let binding: String
    let duplicates: [Int]
}

struct LedgerImportFailure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum LedgerImportDigest {
    static func bytes(_ fields: [String]) -> SHA256.Digest {
        var buffer = Data()
        for field in fields {
            let bytes = field.precomposedStringWithCanonicalMapping.utf8
            withUnsafeBytes(of: UInt64(bytes.count).bigEndian) { buffer.append(contentsOf: $0) }
            buffer.append(contentsOf: bytes)
        }
        return SHA256.hash(data: buffer)
    }

    static func hash(_ fields: [String]) -> String {
        let digits = Array("0123456789abcdef".utf8)
        return String(decoding: bytes(fields).flatMap { [digits[Int($0 >> 4)], digits[Int($0 & 15)]] }, as: UTF8.self)
    }

    static func replicaID(bookID: UUID, batchID: UUID, original: UUID, index: Int, counter: Int) -> UUID {
        var b = Array(bytes(["ApolloCost.wechat.replica.v1", bookID.uuidString, batchID.uuidString,
                            original.uuidString, String(index), String(counter)]).prefix(16))
        b[6] = (b[6] & 15) | 0x80
        b[8] = (b[8] & 63) | 0x80
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7],
                           b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }

    static func decision(_ binding: String, batch: UUID, book: UUID, source: String, subtype: LedgerImportSubtype,
                         choice: LedgerImportDecision, count: Int, duplicates: [Int], mappings: [LedgerImportRowMapping]) -> String {
        var fields = [binding, batch.uuidString, book.uuidString, source, subtype.rawValue, choice.rawValue,
                      String(count), String(duplicates.count)]
        fields += duplicates.map(String.init)
        for row in mappings {
            fields += [row.sourceKey ?? "", row.fingerprint, String(row.logicalIndex),
                       row.originalCandidateID.uuidString, row.actualEntryID.uuidString,
                       String(row.collisionCounter ?? -1), String(row.isForcedReplica)]
        }
        return hash(fields)
    }
}

// Keep the canonical fields as well as their digest. A hash hit alone is insufficient.
private struct ImportFields: Hashable {
    let values: [String]
    let digest: String
    init(_ values: [String]) {
        self.values = values
        digest = LedgerImportDigest.hash(values)
    }
    func hash(into hasher: inout Hasher) { hasher.combine(digest) }
}

private struct ImportKeys {
    var keys: [UUID: String] = [:]

    init(accounts: [LedgerAccount] = [], categories: [LedgerCategory] = [], tags: [LedgerTag] = []) {
        // Staged UUIDs change on each parse. Compare the same business keys
        // before and after these objects become durable.
        for account in accounts {
            keys[account.id] = LedgerImportDigest.hash(["account", account.name.lowercased(), account.currencyCode])
        }
        for category in categories.sorted(by: { $0.parentID == nil && $1.parentID != nil }) {
            keys[category.id] = LedgerImportDigest.hash(["category", category.kind.rawValue, key(category.parentID), category.name])
        }
        for tag in tags { keys[tag.id] = LedgerImportDigest.hash(["tag", tag.name]) }
    }

    func key(_ id: UUID?) -> String { id.map { keys[$0] ?? $0.uuidString } ?? "" }

    func fields(_ entry: LedgerEntry, origin: String? = nil) -> ImportFields {
        let amount = entry.crossCurrencyRefund?.sourceMinor ?? entry.importedRefundFX?.sourceAmountMinor
            ?? entry.originalAmountMinor ?? entry.amountMinor
        let currency = entry.crossCurrencyRefund?.sourceCurrency ?? entry.importedRefundFX?.sourceCurrencyCode ?? entry.currencyCode
        let source = origin ?? entry.sourceExpenseID?.uuidString ?? ""
        var values = ["ApolloCost.fields.v1", entry.bookID?.uuidString ?? "", entry.kind.rawValue,
                      String(floor(entry.date.timeIntervalSince1970)), String(amount), currency,
                      key(entry.accountID), key(entry.fromAccountID), key(entry.toAccountID),
                      key(entry.categoryID), LedgerWechatFile.normalizedCSV(entry.note, stripBOM: false)]
        values += [String(entry.feeMinor), key(entry.feeAccountID), String(entry.discountMinor), key(entry.discountAccountID),
                   String(entry.isReimbursable), String(entry.excludeFromBudget), String(entry.excludeFromIncomeExpense),
                   String(entry.isSplitGroupMember), source]
        values += entry.tagIDs.map { key($0) }.sorted()
        return ImportFields(values)
    }
}

extension LedgerCSVImport {
    static func entryFingerprint(_ entry: LedgerEntry) -> String { ImportKeys().fields(entry).digest }

    // Persist the actual refund target. A provisional expense UUID is never
    // compared with a durable source when checking an edited batch.
    static func historyFingerprints(_ entries: [LedgerEntry], in document: LedgerDocument) -> [String] {
        let keys = ImportKeys(accounts: document.accounts, categories: document.categories, tags: document.tags)
        return entries.map { keys.fields($0).digest }
    }

    static func classify(snapshot: LedgerCSVImportSnapshot, token: String?, hash: String, fileName: String,
                         subtype: LedgerImportSubtype, rows input: [LedgerCSVImportRowPreview], entries: [Int: LedgerEntry],
                         accounts: [LedgerAccount], categories: [LedgerCategory], tags: [LedgerTag],
                         review: LedgerImportReviewOptions?, refundSources: [Int: UUID],
                         projection: Bool = false, readOnly: Bool = false) -> LedgerCSVImportPreview {
        var rows = input
        let lineIndices = Dictionary(uniqueKeysWithValues: rows.indices.map { (rows[$0].rowNumber, $0) })
        for i in rows.indices {
            rows[i].logicalIndex = i + 1
            if rows[i].endLine == 0 { rows[i].endLine = rows[i].rowNumber }
            rows[i].sourceIndex = rows[i].sourceRowNumber.flatMap { lineIndices[$0] }
            if entries[i] == nil && rows[i].errors.isEmpty { rows[i].errors.append("无法建立有效候选。") }
        }
        if !projection {
            match(&rows, entries: entries, document: snapshot.document, book: snapshot.bookID,
                  accounts: accounts, categories: categories, tags: tags)
        }
        let valid = rows.indices.filter { rows[$0].errors.isEmpty }
        let duplicates = valid.filter { rows[$0].duplicateCandidate != nil }.map { $0 + 1 }
        let candidates = readOnly ? [] : valid.compactMap { entries[$0] }
        let used = dependencies(candidates, accounts, categories, tags)
        var fields = [token ?? "", snapshot.timeZoneID, fileName, snapshot.rateRevision?.base64EncodedString() ?? ""]
        for mapping in [review?.accountIDs ?? [:], review?.destinationIDs ?? [:], review?.categoryIDs ?? [:], refundSources] {
            fields.append(String(mapping.count))
            for i in mapping.keys.sorted() { fields += [String(i), mapping[i]!.uuidString] }
        }
        for i in valid { fields += [String(i + 1), rows[i].fingerprint ?? "", entries[i]?.id.uuidString ?? ""] }
        let context = LedgerImportContext(subtype: subtype, batchID: snapshot.batchID, timeZoneID: snapshot.timeZoneID,
            rateRevision: snapshot.rateRevision, rates: snapshot.currencyRates, binding: LedgerImportDigest.hash(fields), duplicates: duplicates)
        var errors = rows.flatMap { row in row.errors.map { "第 \(row.rowNumber) 行：\($0)" } }
        if readOnly { errors.append("只读预览不可提交。") }
        return LedgerCSVImportPreview(fileName: fileName, bookID: snapshot.bookID, bookName: snapshot.bookName,
            rows: rows, errors: errors, duplicateRowCount: duplicates.count, newAccountNames: used.0.map(\.name),
            newExpenseCount: candidates.filter { $0.kind == .expense }.count, newIncomeCount: candidates.filter { $0.kind == .income }.count,
            snapshotToken: readOnly ? nil : token, sourceHash: hash, stagedAccounts: used.0, stagedCategories: used.1,
            stagedTags: used.2, stagedEntries: candidates, stagedRowNumbers: valid.map { rows[$0].rowNumber },
            sourceTransactionIDs: subtype == .wechat ? valid.compactMap { rows[$0].sourceTransactionID } : [], context: context)
    }

    static func dependencies(_ entries: [LedgerEntry], _ accounts: [LedgerAccount], _ categories: [LedgerCategory],
                             _ tags: [LedgerTag]) -> ([LedgerAccount], [LedgerCategory], [LedgerTag]) {
        let endpoints = Set(entries.flatMap { [$0.accountID, $0.fromAccountID, $0.toAccountID].compactMap { $0 } })
        let labels = Set(entries.flatMap(\.tagIDs))
        var used = Set(entries.compactMap(\.categoryID))
        for category in categories where used.contains(category.id) {
            if let parent = category.parentID { used.insert(parent) }
        }
        return (accounts.filter { endpoints.contains($0.id) }, categories.filter { used.contains($0.id) }, tags.filter { labels.contains($0.id) })
    }

    private static func sameFacts(_ lhs: LedgerEntry, _ rhs: LedgerEntry) -> Bool {
        lhs.kind == rhs.kind && lhs.currencyCode == rhs.currencyCode &&
        (lhs.originalAmountMinor ?? lhs.amountMinor) == (rhs.originalAmountMinor ?? rhs.amountMinor) &&
        floor(lhs.date.timeIntervalSince1970) == floor(rhs.date.timeIntervalSince1970)
    }

    static func match(_ rows: inout [LedgerCSVImportRowPreview], entries: [Int: LedgerEntry], document: LedgerDocument,
                      book: UUID, accounts: [LedgerAccount], categories: [LedgerCategory], tags: [LedgerTag]) {
        let keys = ImportKeys(accounts: document.accounts + accounts, categories: document.categories + categories, tags: document.tags + tags)
        var trusted: [UUID: String] = [:]
        for history in document.importHistory ?? [] {
            for row in history.rowMappings ?? [] { trusted[row.actualEntryID] = row.sourceKey }
        }
        let incoming = Set(entries.values.compactMap(\.importSourceKey))
        var strong: [String: [LedgerEntry]] = [:]
        let local = document.entries.filter { $0.bookID == book }
        for entry in document.entries {
            let key = entry.importSourceKey ?? trusted[entry.id] ?? (incoming.contains(entry.id.uuidString) ? entry.id.uuidString : nil)
            if let key {
                trusted[entry.id] = key
                strong[key, default: []].append(entry)
            }
        }
        let existing = Dictionary(grouping: local, by: { keys.fields($0) })
        let refundedBySource = local.reduce(into: [UUID: Decimal]()) { amounts, entry in
            if entry.kind == .refund, let id = entry.sourceExpenseID { amounts[id, default: 0] += Decimal(entry.amountMinor) }
        }
        let weak = Dictionary(grouping: local.filter { trusted[$0.id] == nil }, by: { keys.fields($0) })
        var firstStrong: [String: Int] = [:]
        var conflicts = Set<String>()
        for i in rows.indices where rows[i].errors.isEmpty {
            guard let entry = entries[i], let key = entry.importSourceKey else { continue }
            let hits = strong[key] ?? []
            let first = firstStrong[key]
            if hits.contains(where: { !sameFacts($0, entry) }) ||
                first.flatMap({ entries[$0] }).map({ !sameFacts($0, entry) }) == true {
                conflicts.insert(key)
                continue
            }
            if first == nil { firstStrong[key] = i }
            if first != nil || !hits.isEmpty {
                rows[i].duplicateCandidate = .init(firstOtherFileRow: first.map { rows[$0].rowNumber },
                    otherFileRowCount: first == nil ? 0 : 1, existingBillCount: hits.count,
                    strong: true, crossBook: hits.contains { $0.bookID != book }, matchID: hits.first?.id)
            }
        }
        for i in rows.indices {
            guard let key = entries[i]?.importSourceKey, conflicts.contains(key) else { continue }
            let cross = strong[key]?.contains { $0.bookID != book } == true ? "跨账本" : ""
            rows[i].errors.append("\(cross)同一交易单号的金额、方向或时间冲突，请核对来源。")
            rows[i].duplicateCandidate = nil
        }
        var representatives: [ImportFields: Int] = [:]
        var firstWeak: [ImportFields: Int] = [:]
        var targets: [Int: UUID] = [:]
        var origins: [Int: String] = [:]
        // Resolve expenses first, including forward references. Skipped rows
        // never enter the representative index.
        for refund in [false, true] {
            for i in rows.indices where rows[i].errors.isEmpty {
                guard let entry = entries[i], (entry.kind == .refund) == refund else { continue }
                let source = rows[i].sourceIndex
                if let source, !rows[source].errors.isEmpty {
                    rows[i].errors.append("关联的原消费无效。")
                    continue
                }
                let fields = keys.fields(entry, origin: source.flatMap { origins[$0] })
                rows[i].fingerprint = fields.digest
                let key = entry.importSourceKey
                let all = existing[fields] ?? []
                let hits = key == nil ? all : (weak[fields] ?? [])
                let first = representatives[fields]
                let similar = first.flatMap { entries[$0]?.importSourceKey }.map { $0 != key } == true ||
                    all.first.flatMap { trusted[$0.id] }.map { $0 != key } == true
                if key != nil && similar { rows[i].similarityHint = "字段相似，微信交易单号不同。" }
                let representative = key == nil ? first : nil
                let firstMatch = key == nil ? firstWeak[fields] : nil
                if key == nil && firstMatch == nil { firstWeak[fields] = i }
                if rows[i].duplicateCandidate == nil, !hits.isEmpty || representative != nil {
                    rows[i].duplicateCandidate = .init(firstOtherFileRow: firstMatch.map { rows[$0].rowNumber },
                        otherFileRowCount: firstMatch == nil ? 0 : 1, existingBillCount: hits.count, matchID: hits.first?.id)
                }
                if rows[i].duplicateCandidate == nil { representatives[fields] = i }
                if entry.kind == .expense {
                    let candidates = rows[i].duplicateCandidate?.strong == true ? (key.flatMap { strong[$0] } ?? []) : hits
                    origins[i] = candidates.count == 1 ? candidates[0].id.uuidString : (key ?? fields.digest)
                    if candidates.count == 1, let target = candidates.first, target.bookID == book, target.kind == .expense,
                       !target.isReimbursable, !target.isSplitGroupMember, !target.isRecurringOwned, !target.isInstallmentOwned, target.relatedLoanAccountID == nil, target.sourceExpenseID == nil,
                       target.categoryID == entry.categoryID, target.tagIDs == entry.tagIDs,
                       target.accountID == entry.accountID, target.feeMinor == 0, target.discountMinor == 0,
                       !target.excludeFromIncomeExpense, !target.excludeFromBudget, target.retainedInstallmentContext == nil {
                        targets[i] = target.id
                    } else if candidates.isEmpty, let first = firstStrong[key ?? ""] ?? representative,
                              rows[first].duplicateCandidate == nil {
                        targets[i] = entries[first]?.id
                    }
                }
                if let source, rows[source].duplicateCandidate != nil && rows[i].duplicateCandidate == nil {
                    rows[i].rebindID = targets[source]
                    if let id = targets[source] {
                        let expense = rows[source]
                        let refunded = refundedBySource[id] ?? 0
                        let currency = expense.currencyCode
                        rows[i].rebindHint = "第 \(rows[i].rowNumber) 行退款改绑至 \(id.uuidString) · \(expense.date?.formatted() ?? "") · \(expense.accountName) · 实付 \(currency) \(Decimal(expense.amountMinor ?? 0)/100) · 已退折合 ¥\(refunded/100)"
                    } else { rows[i].rebindHint = "第 \(rows[i].rowNumber) 行没有唯一同账本合法原消费，无法跳过原单。" }
                }
            }
        }
    }
}

extension LedgerCSVImportPreview {
    public var batchID: UUID? { context?.batchID }

    public var decisionTitle: String {
        duplicateRowCount == 0 ? "确认导入 \(validCount) 条" : "\(validCount) 条有效记录中，检测到 \(duplicateRowCount) 条可能重复"
    }

    public var duplicateSummary: String {
        let matches = rows.compactMap(\.duplicateCandidate)
        let ledger = matches.filter { $0.existingBillCount > 0 }.count
        let file = matches.filter { $0.firstOtherFileRow != nil }.count
        return "账本已有 \(ledger) 条，文件内重复 \(file) 条，其中重合 \(ledger + file - matches.count) 条。"
    }

    public var rebindHints: [String] { rows.compactMap(\.rebindHint) }
    public var hasAmbiguousRefund: Bool { rows.contains { $0.rebindHint != nil && $0.rebindID == nil } }

    public func impact(_ decision: LedgerImportDecision) -> String {
        let selected = zip(rows, stagedEntries).compactMap { row, entry in
            decision == .importAll || row.duplicateCandidate == nil ? entry : nil
        }
        let net = selected.reduce(Decimal.zero) { sum, entry in
            switch entry.kind {
            case .expense: return sum - Decimal(entry.amountMinor)
            case .income, .refund: return sum + Decimal(entry.amountMinor)
            default: return sum
            }
        }
        let count = LedgerCSVImport.dependencies(selected, stagedAccounts, stagedCategories, stagedTags).0.count
        return "净收支 ¥\(net / 100) · 新增账户 \(count) 个"
    }

    public func resultMessage(_ decision: LedgerImportDecision) -> String {
        let skipped = decision == .skipDuplicates ? duplicateRowCount : 0
        return "已导入 \(validCount - skipped) 条，跳过 \(skipped) 条，无效 \(rows.count - validCount) 条。"
    }

    func selection(in document: LedgerDocument, choice: LedgerImportDecision, confirmRebinding: Bool) throws
        -> (preview: Self, history: [LedgerImportHistory]) {
        let invalid = LedgerImportFailure("来源、映射或重复决策已变化，请重新预览。")
        guard canSubmitReview, let context, let bookID, rows.count == stagedEntries.count,
              stagedRowNumbers == rows.map(\.rowNumber), rows.allSatisfy({ $0.errors.isEmpty }),
              context.duplicates == rows.filter({ $0.duplicateCandidate != nil }).map(\.logicalIndex),
              context.duplicates.count == duplicateRowCount else { throw invalid }
        let wechat = context.subtype == .wechat
        guard sourceTransactionIDs == rows.compactMap(\.sourceTransactionID),
              sourceTransactionIDs.count == (wechat ? rows.count : 0) else { throw invalid }
        var verified = rows
        for i in rows.indices {
            let entry = stagedEntries[i]
            guard rows[i].logicalIndex == i + 1, wechat ?
                (LedgerWechatFile.candidateEntryID(sourceTransactionIDs[i]) == entry.id && entry.importSourceKey == entry.id.uuidString)
                : entry.importSourceKey == nil else { throw invalid }
            verified[i].duplicateCandidate = nil
            verified[i].similarityHint = nil
            verified[i].rebindID = nil
            verified[i].rebindHint = nil
            verified[i].fingerprint = nil
        }
        LedgerCSVImport.match(&verified, entries: Dictionary(uniqueKeysWithValues: stagedEntries.enumerated().map { ($0.offset, $0.element) }),
                              document: document, book: bookID, accounts: stagedAccounts, categories: stagedCategories, tags: stagedTags)
        guard verified == rows else { throw invalid }
        let indices = rows.indices.filter { choice == .importAll || rows[$0].duplicateCandidate == nil }
        guard !indices.isEmpty else { throw LedgerImportFailure("没有新记录") }
        guard (document.importHistory ?? []).count + (indices.count + 4999) / 5000 <= 10_000 else {
            throw LedgerImportFailure("导入历史容量不足，请先管理历史记录。")
        }
        let allocations = try LedgerImportHistory.allocate(originals: indices.map { (stagedEntries[$0].id, $0 + 1) },
            wechat: wechat, book: bookID, batch: context.batchID, document: document)
        var actual: [Int: UUID] = [:]
        for (i, allocation) in zip(indices, allocations) {
            actual[i] = allocation.id
        }
        var selected: [LedgerEntry] = []
        var totals: [UUID: Decimal] = [:]
        for i in indices {
            var entry = stagedEntries[i]
            guard let id = actual[i] else { throw invalid }
            entry.id = id
            if let source = rows[i].sourceIndex {
                if let target = actual[source] { entry.sourceExpenseID = target }
                else {
                    guard confirmRebinding, let target = rows[i].rebindID else {
                        throw LedgerImportFailure("请确认唯一同账本的原消费，存在歧义时不能改绑。")
                    }
                    entry.sourceExpenseID = target
                }
            }
            if wechat, let source = entry.sourceExpenseID { totals[source, default: 0] += Decimal(entry.amountMinor) }
            selected.append(entry)
        }
        if !totals.isEmpty {
            let sources = Dictionary(grouping: document.entries + selected, by: \.id)
            let prior = Dictionary(grouping: document.entries.filter { $0.kind == .refund }, by: \.sourceExpenseID)
            for (id, amount) in totals {
                let previous = prior[id] ?? []
                guard sources[id]?.count == 1, let source = sources[id]?.first,
                      source.kind == .expense, source.bookID == bookID,
                      previous.allSatisfy({ $0.bookID == bookID && $0.currencyCode == "CNY" && $0.importedRefundFX == nil &&
                          $0.crossCurrencyRefund == nil && $0.thirdCurrencyRefundPosting == nil }),
                      previous.reduce(amount, { $0 + Decimal($1.amountMinor) }) <= Decimal(source.amountMinor) else {
                    throw LedgerImportFailure("退款关联不唯一或累计超过剩余可退金额。")
                }
            }
        }
        let used = LedgerCSVImport.dependencies(selected, stagedAccounts, stagedCategories, stagedTags)
        var effective = document
        effective.accounts += used.0
        effective.categories += used.1
        effective.tags += used.2
        let fingerprints = LedgerCSVImport.historyFingerprints(selected, in: effective)
        let mappings = indices.enumerated().map { offset, i in
            let original = stagedEntries[i], allocation = allocations[offset]
            return LedgerImportRowMapping(sourceKey: original.importSourceKey, fingerprint: fingerprints[offset], logicalIndex: i + 1,
                originalCandidateID: original.id, actualEntryID: allocation.id, collisionCounter: allocation.counter,
                isForcedReplica: allocation.counter != nil)
        }
        let strict = Self(fileName: fileName, bookID: bookID, bookName: bookName, rows: indices.map { rows[$0] },
            errors: [], duplicateRowCount: 0, newAccountNames: used.0.map(\.name),
            newExpenseCount: selected.filter { $0.kind == .expense }.count, newIncomeCount: selected.filter { $0.kind == .income }.count,
            snapshotToken: snapshotToken, sourceHash: sourceHash, stagedAccounts: used.0, stagedCategories: used.1, stagedTags: used.2,
            stagedEntries: selected, stagedRowNumbers: indices.map { rows[$0].rowNumber },
            sourceTransactionIDs: wechat ? indices.map { sourceTransactionIDs[$0] } : [], context: context)
        let digest = LedgerImportDigest.decision(context.binding, batch: context.batchID, book: bookID, source: sourceHash,
            subtype: context.subtype, choice: choice, count: rows.count, duplicates: context.duplicates, mappings: mappings)
        let now = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
        let history = stride(from: 0, to: mappings.count, by: 5000).map { start -> LedgerImportHistory in
            let part = Array(mappings[start..<min(start + 5000, mappings.count)])
            return LedgerImportHistory(id: start == 0 ? context.batchID : UUID(), bookID: bookID, fileName: fileName,
                sourceType: context.subtype == .xlsx ? "xlsx" : "csv", createdAt: now, entryIDs: part.map(\.actualEntryID),
                sourceSubtype: context.subtype, sourceHash: sourceHash, decision: choice, validCount: rows.count,
                duplicateCount: duplicateRowCount, duplicateIndices: context.duplicates, rowMappings: part,
                operationID: mappings.count > 5000 ? context.batchID : nil, binding: context.binding, decisionDigest: digest)
        }
        return (strict, history)
    }
}

extension LedgerCSVImportRowPreview {
    public var wechatExpenseID: UUID? {
        guard kind == .expense, errors.isEmpty, let sourceTransactionID else { return nil }
        return LedgerWechatFile.candidateEntryID(sourceTransactionID)
    }
    public var lineLabel: String {
        endLine > rowNumber ? "第 \(rowNumber)–\(endLine) 行" : "第 \(rowNumber) 行"
    }
    public var comparisonLabel: String {
        "\(lineLabel) · \(date?.formatted() ?? "") · \(accountName) · \(currencyCode) \(Decimal(amountMinor ?? 0)/100)"
    }
}

extension LedgerStore {
    public var importOperations: [LedgerImportHistory] {
        importHistory.filter { $0.batchID == $0.id }
    }

    public func importRemovalSummary(_ batch: LedgerImportHistory) -> String {
        let parts = importHistory.filter { $0.batchID == batch.batchID }
        let ids = Set(parts.flatMap(\.entryIDs))
        let live = storedDocument.entries.filter { ids.contains($0.id) }
        let original = Dictionary(uniqueKeysWithValues: parts.flatMap { $0.rowMappings ?? [] }.map { ($0.actualEntryID, $0.fingerprint) })
        let current = LedgerCSVImport.historyFingerprints(live, in: storedDocument)
        let edited = zip(live, current).filter { entry, fingerprint in
            floor(entry.updatedAt.timeIntervalSince1970) > batch.createdAt.timeIntervalSince1970 ||
                original[entry.id].map { $0 != fingerprint } == true
        }.count
        return "本次共 \(ids.count) 笔，已删 \(ids.count - live.count) 笔，待删 \(live.count) 笔（含已编辑 \(edited) 笔）。"
    }
}

extension LedgerImportHistory {
    public var operationCount: Int {
        guard let validCount, let duplicateCount else { return entryIDs.count }
        return decision == .skipDuplicates ? validCount - duplicateCount : validCount
    }
}
