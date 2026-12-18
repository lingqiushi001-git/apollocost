import Foundation

public struct LedgerReimbursementSyncConflict: Error, Equatable {
    public enum Reason: Equatable {
        case concurrentClaimOnSameSource, eligibleRemainderExceeded, remainderPolicyDivergence
        case sourceEligibleDivergence, receiptDependencyConflict, receiptRevisionDivergence
        case incompleteClaimClosure, accountDivergence(UUID), invalidGraph(String), invalidValuation(String)
    }

    public let reason: Reason
    public let sourceID: UUID?
    public let receiptID: UUID?

    fileprivate init(_ reason: Reason, sourceID: UUID? = nil, receiptID: UUID? = nil) {
        self.reason = reason
        self.sourceID = sourceID
        self.receiptID = receiptID
    }
}

public struct LedgerReimbursementSyncMergeAudit: Equatable {
    public let sourceID: UUID
    public let receiptIDs: [UUID]
    public let adjustmentIDs: Set<UUID>
    public let removedReceiptIDs: Set<UUID>
    public let remainingMinor: Int64
}

public enum LedgerReimbursementSyncMergeResult {
    case merged(document: LedgerDocument, audits: [LedgerReimbursementSyncMergeAudit])
    case conflict(conflicts: [LedgerReimbursementSyncConflict], localCandidate: LedgerDocument, remoteCandidate: LedgerDocument)
}

/// A claim includes its statistical difference, even when a source received zero cash.
private struct Claim: Equatable {
    let receipt: LedgerEntry
    let adjustment: LedgerEntry?
    var id: UUID { receipt.id }
    var prior: [UUID] { receipt.reimbursementAllocationSnapshot?.priorReceiptIDs ?? [] }
    var keepsPending: Bool { receipt.reimbursementAllocationSnapshot?.current.remainderPolicy == .keepPending }
    var records: [LedgerEntry] { [receipt] + [adjustment].compactMap { $0 } }
}

private struct ClaimGraph {
    typealias Conflict = LedgerReimbursementSyncConflict
    let rows: [UUID: LedgerEntry]
    let accounts: [UUID: LedgerAccount]
    let books: [UUID: LedgerBook]
    let categories: [UUID: LedgerCategory]
    var chains: [UUID: [Claim]] = [:]
    var refunds: [UUID: [LedgerEntry]] = [:]
    var eligible: [UUID: Int64] = [:]

    init(_ document: LedgerDocument) throws {
        func index<T: Identifiable>(_ values: [T]) throws -> [UUID: T] where T.ID == UUID {
            var result = [UUID: T]()
            for value in values {
                guard result.updateValue(value, forKey: value.id) == nil else {
                    throw Conflict(.invalidGraph("账本、账户、分类或流水编号重复"))
                }
            }
            return result
        }
        rows = try index(document.entries)
        accounts = try index(document.accounts)
        books = try index(document.books)
        categories = try index(document.categories)
        guard (1...LedgerDocument.currentSchemaVersion).contains(document.schemaVersion),
              document.schemaVersion >= LedgerDocument.wave2RulesSchemaVersion ||
                !document.entries.contains(where: \.isSplitGroupMember) else {
            throw Conflict(.invalidGraph("账本版本无效"))
        }
        do { try LedgerReimbursementAllocationSnapshot.validate(document) }
        catch { throw Conflict(.incompleteClaimClosure) }
        try LedgerSplitGroup.validate(document.entries)
        try LedgerInstallmentLedger.validate(document)
        try LedgerRecurringLedger.validate(document)
        try LedgerRetainedAccountPostings.validate(document)
        try LedgerImportedRefundSnapshots.validate(document)

        var differences = [UUID: LedgerEntry]()
        var batches = Set<UUID>()
        for row in document.entries {
            guard let book = row.bookID, books[book] != nil else { throw Conflict(.invalidGraph("流水缺少账本")) }
            for id in row.referencedAccountIDs {
                guard let account = accounts[id], let owner = account.bookID, books[owner] != nil,
                      owner == book || account.sharedAcrossBooks == true || row.retainsPosting(to: id)
                else { throw Conflict(.accountDivergence(id)) }
            }
            let invalid = Conflict(.incompleteClaimClosure, receiptID: row.reimbursementAdjustmentReceiptID ?? row.id)
            if !row.isReimbursable {
                guard row.reimbursementStatus == .none, row.reimbursementAmountMinor == 0,
                      row.reimbursementSettled != true, row.reimbursementBatchID == nil || row.isReimbursementReceipt
                else { throw invalid }
            } else {
                guard row.kind == .expense, row.amountMinor >= 0, row.discountMinor >= 0,
                      row.discountMinor <= row.amountMinor else { throw invalid }
            }
            guard row.reimbursementAllocations == nil || row.isReimbursementReceipt,
                  row.sourceExpenseID == nil || row.isReimbursementReceipt || row.kind == .refund else { throw invalid }
            if row.kind == .refund {
                guard let id = row.sourceExpenseID, let source = rows[id], source.kind == .expense,
                      !source.isReimbursementAdjustment, source.bookID == book, row.amountMinor > 0, row.accountID != nil,
                      LedgerSplitGroup.isValidPersistedRefundDate(refundDate: row.date, sourceDate: source.date)
                else { throw invalid }
                refunds[id, default: []].append(row)
            }
            if let id = row.reimbursementAdjustmentReceiptID {
                guard let receipt = rows[id], receipt.isReimbursementReceipt, receipt.bookID == book,
                      !row.isReimbursable, row.sourceExpenseID == nil, !row.isReimbursementReceipt,
                      differences.updateValue(row, forKey: id) == nil else { throw invalid }
            }
            if row.isReimbursementReceipt || row.isReimbursementAdjustment {
                guard row.amountMinor > 0, row.fromAccountID == nil, row.toAccountID == nil,
                      row.feeMinor == 0, row.feeAccountID == nil, row.discountMinor == 0, row.discountAccountID == nil,
                      row.relatedLoanAccountID == nil, row.originalAmountMinor == nil, row.exchangeRate == nil,
                      !row.isRecurringOwned, !row.isInstallmentOwned, !row.isSplitGroupMember,
                      row.currencyCode == books[book]?.currencyCode else { throw invalid }
                let category = row.categoryID.flatMap { categories[$0] }
                if row.categoryID != nil {
                    guard category?.bookID == book, category?.kind == row.kind else { throw invalid }
                }
                if row.isReimbursementReceipt {
                    guard let snapshot = row.reimbursementAllocationSnapshot, category?.isReimbursementSystemCategory == true,
                          snapshot.lines.allSatisfy({ line in
                              guard let source = rows[line.sourceID] else { return false }
                              return Int64(exactly: source.date.timeIntervalSince1970.rounded(.down)) == line.sourceSecond
                          })
                    else { throw invalid }
                    // Check the record made at each revision, separately from
                    // the live difference after subsequent refunds or repricing.
                    for revision in snapshot.history + [snapshot.current] {
                        let difference = revision.lines.contains {
                            $0.overageMinor > 0 || (revision.remainderPolicy == .closeRemainder && $0.principalMinor < $0.eligibleMinor)
                        }
                        guard difference == (revision.adjustmentID != nil) else { throw invalid }
                    }
                    if let id = row.accountID {
                        guard let account = accounts[id], account.currencyCode == "CNY",
                              account.kind != .credit, account.kind != .loan else { throw Conflict(.accountDivergence(id)) }
                    }
                    if let batch = row.reimbursementBatchID, !batches.insert(batch).inserted { throw invalid }
                }
            }
        }
        let claims = document.entries.filter(\.isReimbursementReceipt).map { Claim(receipt: $0, adjustment: differences[$0.id]) }
        for claim in claims {
            for id in claim.receipt.claimSourceIDs { chains[id, default: []].append(claim) }
        }
        try replay(document.entries, claims: claims)
        if let error = LedgerAccountValuation.validationError(in: document) { throw Conflict(.invalidValuation(error)) }
    }

    /// Replay current principal against net cost. Later refunds can change the
    /// statistical difference but must never redistribute frozen cash shares.
    private mutating func replay(_ entries: [LedgerEntry], claims: [Claim]) throws {
        var applied = [UUID: Int64]()
        for source in entries where source.isReimbursable {
            let id = source.id
            let invalid = Conflict(.incompleteClaimClosure, sourceID: id)
            let chain = (chains[id] ?? []).sorted { $0.prior.count < $1.prior.count }
            if !chain.isEmpty {
                guard !source.isInstallmentOwned, !source.isRecurringOwned else { throw invalid }
                chains[id] = chain
            }
            let net = LedgerReimbursementDisplayOptions.eligible(source, entries: refunds[id] ?? [])
            eligible[id] = net
            var left = net, closed = false
            var seen = Set<UUID>()
            for claim in chain {
                let prior = Set(claim.prior.filter { rows[$0]?.isClaimIncome(for: id) == true })
                guard !closed, prior == seen, claim.receipt.date >= source.date else { throw invalid }
                seen.insert(claim.id)
                closed = !claim.keepsPending
                let principal = closed ? left : min(left, claim.receipt.claimAmount(for: id))
                let sum = applied[claim.id, default: 0].addingReportingOverflow(principal)
                guard !sum.overflow else { throw invalid }
                applied[claim.id] = sum.partialValue
                left -= principal
            }
            let status: ReimbursementStatus
            if net == 0 && refunds[id] != nil { status = .refunded }
            else if left == 0 { status = .completed }
            else { status = left == net ? .pending : .partial }
            guard source.reimbursementAmountMinor == net - left, source.reimbursementStatus == status,
                  (source.reimbursementSettled == true) == closed,
                  source.reimbursementBatchID == chain.last?.receipt.reimbursementBatchID else { throw invalid }
        }
        for claim in claims {
            let receipt = claim.receipt
            let invalid = Conflict(.incompleteClaimClosure, receiptID: claim.id)
            guard let principal = applied[claim.id] else { throw invalid }
            if let expected = receipt.reimbursementAllocationSnapshot?.current.adjustmentID,
               claim.adjustment?.id != expected { throw invalid }
            let delta = receipt.amountMinor - principal
            if delta == 0 {
                guard claim.adjustment == nil else { throw invalid }
                continue
            }
            let singleShort = delta < 0 && receipt.isSingleSourceReimbursementReceipt
            let anchor = singleShort ? receipt.sourceExpenseID.flatMap { rows[$0] } : receipt
            guard let adjustment = claim.adjustment, adjustment.kind == (delta < 0 ? .expense : .income),
                  adjustment.amountMinor == abs(delta), adjustment.accountID == anchor?.accountID,
                  adjustment.categoryID.flatMap({ categories[$0] })?.isReimbursementSystemCategory == true
                    || (singleShort && adjustment.categoryID == anchor?.categoryID)
            else { throw invalid }
        }
    }

    func checkPosting(_ row: LedgerEntry, against other: Self) throws {
        guard let book = row.bookID, let owner = books[book], owner.currencyCode == other.books[book]?.currencyCode
        else { throw Conflict(.sourceEligibleDivergence) }
        for id in row.referencedAccountIDs {
            guard let a = accounts[id], let b = other.accounts[id], a.bookID == b.bookID, a.kind == b.kind,
                  a.currencyCode == b.currencyCode, a.openingBalanceMinor == b.openingBalanceMinor,
                  a.nativeOpeningBalanceMinor == b.nativeOpeningBalanceMinor,
                  a.openingBalanceDate == b.openingBalanceDate,
                  b.bookID == book || b.sharedAcrossBooks == true || row.retainsPosting(to: id)
            else { throw Conflict(.accountDivergence(id)) }
        }
    }
}

/// Offline R05 only. Source edits, refunds and account settings are inputs,
/// never imported as a side effect of adopting a receipt.
public enum LedgerReimbursementSyncMerge {
    private typealias Conflict = LedgerReimbursementSyncConflict

    public static func merge(
        baseline: LedgerDocument? = nil, local: LedgerDocument, remote: LedgerDocument,
        deletedEntryTombstones: Set<UUID> = []
    ) -> LedgerReimbursementSyncMergeResult {
        do {
            let base = try baseline.map(ClaimGraph.init)
            let a = try ClaimGraph(local), b = try ClaimGraph(remote)
            let graphs = [base, a, b].compactMap { $0 }
            let ids = Set(graphs.flatMap { $0.chains.keys })
            // A cancellation also reverses the old posting. Check both sets
            // of endpoints before selecting any replacement records.
            for (side, other) in [(a, b), (b, a)] {
                for row in side.rows.values where row.isReimbursementReceipt || row.isReimbursementAdjustment {
                    try side.checkPosting(row, against: other)
                }
            }
            var candidate = local
            var records = [UUID: LedgerEntry]()
            var categories = [UUID: LedgerCategory]()
            var audits = [LedgerReimbursementSyncMergeAudit]()
            var sources = [UUID: LedgerEntry]()
            for id in ids.sorted(by: { $0.uuidString < $1.uuidString }) {
                guard let left = a.rows[id], let right = b.rows[id],
                      sourceFacts(left) == sourceFacts(right),
                      (a.refunds[id] ?? []).sorted(by: byID) == (b.refunds[id] ?? []).sorted(by: byID),
                      !deletedEntryTombstones.contains(id)
                else { throw Conflict(.sourceEligibleDivergence, sourceID: id) }
                try a.checkPosting(left, against: b)
                for refund in a.refunds[id] ?? [] {
                    guard !deletedEntryTombstones.contains(refund.id) else {
                        throw Conflict(.sourceEligibleDivergence, sourceID: id)
                    }
                    try a.checkPosting(refund, against: b)
                }
                let original = base?.chains[id] ?? []
                let x = a.chains[id] ?? [], y = b.chains[id] ?? []
                let selected = try resolve(id, original: base == nil ? nil : original, left: x, right: y,
                                           eligible: a.eligible[id] ?? 0)
                let source = selected == x ? left : right
                sources[id] = source
                for claim in selected {
                    for row in claim.records {
                        guard !deletedEntryTombstones.contains(row.id) else {
                            throw Conflict(.receiptDependencyConflict, sourceID: id, receiptID: claim.id)
                        }
                        guard records[row.id] == nil || records[row.id] == row else {
                            throw Conflict(.receiptRevisionDivergence, sourceID: id, receiptID: claim.id)
                        }
                        records[row.id] = row
                        if let key = row.categoryID, let category = a.categories[key] ?? b.categories[key] {
                            guard b.categories[key] == nil || b.categories[key] == category else {
                                throw Conflict(.incompleteClaimClosure, receiptID: claim.id)
                            }
                            categories[key] = category
                        }
                    }
                }
                let removed = Set((original + x + y).map(\.id)).subtracting(selected.map(\.id))
                audits.append(.init(sourceID: id, receiptIDs: selected.map(\.id),
                                    adjustmentIDs: Set(selected.compactMap { $0.adjustment?.id }),
                                    removedReceiptIDs: removed,
                                    remainingMinor: (a.eligible[id] ?? 0) - source.reimbursementAmountMinor))
            }
            // Do not let a receipt ID replace an unrelated record, even on cancellation.
            for graph in graphs {
                for row in graph.rows.values where row.isReimbursementReceipt || row.isReimbursementAdjustment {
                    for other in graphs {
                        guard let existing = other.rows[row.id] else { continue }
                        guard row.claimSourceIDs == existing.claimSourceIDs,
                              row.reimbursementBatchID == existing.reimbursementBatchID,
                              row.reimbursementAdjustmentReceiptID == existing.reimbursementAdjustmentReceiptID else {
                            throw Conflict(.receiptRevisionDivergence, receiptID: row.id)
                        }
                    }
                }
            }
            // Independent devices can create different system category IDs.
            // Preserve those references and canonicalize only the R05 records.
            candidate.entries = local.entries.filter { !$0.isReimbursementReceipt && !$0.isReimbursementAdjustment }
                .map { sources[$0.id] ?? $0 } + records.values.sorted(by: byID)
            let system = categories.filter { $0.value.isReimbursementSystemCategory == true }
            candidate.categories = local.categories.filter { system[$0.id] == nil } + system.values.sorted { $0.id.uuidString < $1.id.uuidString }
            candidate.requireAllocationSchema()
            _ = try ClaimGraph(candidate)
            do {
                if let baseline {
                    try LedgerReimbursementAllocationSnapshot.validateTransition(from: baseline, to: candidate)
                }
                try LedgerReimbursementAllocationSnapshot.validateTransition(from: local, to: candidate)
                try LedgerReimbursementAllocationSnapshot.validateTransition(from: remote, to: candidate)
            } catch { throw Conflict(.receiptRevisionDivergence) }
            return .merged(document: candidate, audits: audits)
        } catch {
            let issue = error as? Conflict ?? Conflict(.invalidGraph(error.localizedDescription))
            return .conflict(conflicts: [issue], localCandidate: local, remoteCandidate: remote)
        }
    }

    private static func byID(_ a: LedgerEntry, _ b: LedgerEntry) -> Bool { a.id.uuidString < b.id.uuidString }

    private static func sourceFacts(_ source: LedgerEntry) -> LedgerEntry {
        var row = source
        row.updatedAt = row.createdAt
        row.reimbursementAmountMinor = 0
        row.reimbursementStatus = .none
        row.reimbursementBatchID = nil
        row.reimbursementSettled = nil
        return row
    }

    private static func resolve(_ id: UUID, original: [Claim]?, left: [Claim], right: [Claim],
                                eligible: Int64) throws -> [Claim] {
        if left == right { return left }
        if let original {
            if left == original { return right }
            if right == original { return left }
        } else {
            // Without a baseline only a verified dependency prefix proves replay.
            if left.starts(with: right) { return left }
            if right.starts(with: left) { return right }
        }
        let a = Dictionary(uniqueKeysWithValues: left.map { ($0.id, $0) })
        let b = Dictionary(uniqueKeysWithValues: right.map { ($0.id, $0) })
        for old in original ?? [] where a[old.id] != b[old.id] {
            if a[old.id] == nil || b[old.id] == nil || a[old.id] == old || b[old.id] == old {
                throw Conflict(.receiptDependencyConflict, sourceID: id, receiptID: old.id)
            }
            throw Conflict(.receiptRevisionDivergence, sourceID: id, receiptID: old.id)
        }
        var remaining = eligible
        for claim in left {
            guard let other = b[claim.id] else { continue }
            guard claim == other else {
                throw Conflict(.receiptRevisionDivergence, sourceID: id, receiptID: claim.id)
            }
            remaining -= min(remaining, claim.receipt.claimAmount(for: id))
        }
        let l = left.filter { b[$0.id] == nil }, r = right.filter { a[$0.id] == nil }
        if let x = l.first, let y = r.first, x.keepsPending != y.keepsPending {
            throw Conflict(.remainderPolicyDivergence, sourceID: id)
        }
        for claim in l + r {
            let cash = claim.receipt.claimAmount(for: id)
            guard cash <= remaining else { throw Conflict(.eligibleRemainderExceeded, sourceID: id) }
            remaining -= cash
        }
        throw Conflict(.concurrentClaimOnSameSource, sourceID: id)
    }
}
