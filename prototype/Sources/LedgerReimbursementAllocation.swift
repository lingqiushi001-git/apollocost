import Foundation

/// Frozen sort keys and amounts, always stored in chronological, then UUID order.
public struct LedgerReimbursementAllocationSnapshot: Codable, Equatable, Sendable {
    public struct Line: Codable, Equatable, Sendable {
        public let sourceID: UUID
        public let sourceSecond: Int64
        public let eligibleMinor: Int64
        public let receivedMinor: Int64
        public let principalMinor: Int64
        public let overageMinor: Int64
    }

    public struct Revision: Codable, Equatable, Sendable {
        public let algorithmRevision: Int
        public let policy: BatchReimbursementAllocationPolicy
        public let remainderPolicy: ReimbursementRemainderPolicy
        public let receivedMinor: Int64
        public let lines: [Line]
        public let adjustmentID: UUID?
    }

    public let current: Revision
    public let history: [Revision]
    public let priorReceiptIDs: [UUID]
    public var algorithmRevision: Int { current.algorithmRevision }
    public var policy: BatchReimbursementAllocationPolicy { current.policy }
    public var lines: [Line] { current.lines }
    public var overageMinor: Int64 { lines.last?.overageMinor ?? 0 }

    init(plan: ReimbursementAllocation, remainder: ReimbursementRemainderPolicy,
         adjustmentID: UUID?, priorReceiptIDs: [UUID], replacing previous: Self? = nil) {
        current = Revision(algorithmRevision: 1, policy: plan.policy, remainderPolicy: remainder,
                           receivedMinor: plan.amount, lines: plan.lines, adjustmentID: adjustmentID)
        history = previous.map { $0.history + [$0.current] } ?? []
        self.priorReceiptIDs = priorReceiptIDs
    }

    func matches(_ receipt: LedgerEntry) -> Bool {
        let sources = receipt.claimSourceIDs
        guard receipt.isSingleSourceReimbursementReceipt || receipt.isGroupedReimbursementReceipt,
              receipt.amountMinor == current.receivedMinor, !receipt.isReimbursementAdjustment,
              let anchor = receipt.sourceExpenseID, sources.contains(anchor),
              Set(priorReceiptIDs).count == priorReceiptIDs.count, !priorReceiptIDs.contains(receipt.id),
              lines.count == sources.count else { return false }
        if let allocations = receipt.reimbursementAllocations {
            guard receipt.reimbursementBatchID != nil, allocations.count == lines.count,
                  current.remainderPolicy == .closeRemainder,
                  lines.allSatisfy({ allocations[$0.sourceID.uuidString] == $0.receivedMinor }) else { return false }
        }
        return (history + [current]).enumerated().allSatisfy { index, revision in
            guard revision.algorithmRevision == 1, revision.policy == policy,
                  revision.remainderPolicy == current.remainderPolicy,
                  revision.receivedMinor > 0, Set(revision.lines.map(\.sourceID)) == sources else { return false }
            let inputs = revision.lines.map { ReimbursementAllocation.Input(id: $0.sourceID, second: $0.sourceSecond, eligible: $0.eligibleMinor) }
            return ReimbursementAllocation(inputs, amount: revision.receivedMinor, policy: policy, editing: index > 0)?.lines == revision.lines
        }
    }
}

struct ReimbursementAllocation {
    struct Input {
        let id: UUID
        let second: Int64
        let eligible: Int64

        static func chronological(_ a: Self, _ b: Self) -> Bool {
            a.second == b.second ? a.id.uuidString < b.id.uuidString : a.second < b.second
        }
    }

    let policy: BatchReimbursementAllocationPolicy
    let amount: Int64
    let lines: [LedgerReimbursementAllocationSnapshot.Line]
    var cash: [String: Int64] { Dictionary(uniqueKeysWithValues: lines.map { ($0.sourceID.uuidString, $0.receivedMinor) }) }

    init?(_ inputs: [Input], amount: Int64, policy: BatchReimbursementAllocationPolicy, editing: Bool = false) {
        guard amount >= 0, (!inputs.isEmpty || amount == 0), Set(inputs.map(\.id)).count == inputs.count else { return nil }
        let rows = inputs.sorted(by: Input.chronological)
        var total: Int64 = 0
        for row in rows {
            let next = total.addingReportingOverflow(row.eligible)
            // A refund can exhaust an existing receipt source. Retain its zero cash key on revision.
            guard row.eligible > 0 || (editing && row.eligible == 0), !next.overflow else { return nil }
            total = next.partialValue
        }
        var shares = Array(repeating: Int64(0), count: rows.count)
        var remaining = min(amount, total)
        if amount >= total {
            shares = rows.map(\.eligible)
            remaining = 0
        } else if policy.mode == .fifo {
            let indices = rows.indices.sorted { i, j in
                let a = policy.dimension == .date ? rows[i].second : rows[i].eligible
                let b = policy.dimension == .date ? rows[j].second : rows[j].eligible
                // Canonical indices already break ties by ascending second and UUID.
                return a == b ? i < j : (policy.order == .ascending ? a < b : a > b)
            }
            for i in indices {
                shares[i] = min(remaining, rows[i].eligible)
                remaining -= shares[i]
            }
        } else {
            let denominator = UInt64(total)
            var residues = [(index: Int, value: UInt64)]()
            for i in rows.indices {
                // Two nonnegative Int64s fit exactly in 126 bits. The high-word
                // check also prevents dividingFullWidth from trapping on overflow.
                let product = UInt64(amount).multipliedFullWidth(by: UInt64(rows[i].eligible))
                guard product.high < denominator else { return nil }
                let (q, t) = denominator.dividingFullWidth(product)
                guard let share = Int64(exactly: q), share <= remaining else { return nil }
                shares[i] = share
                remaining -= share
                if t > 0 && share < rows[i].eligible { residues.append((i, t)) }
            }
            residues.sort { $0.value == $1.value ? $0.index < $1.index : $0.value > $1.value }
            for residue in residues {
                if remaining == 0 { break }
                shares[residue.index] += 1 // strictly below capacity
                remaining -= 1
            }
        }
        guard remaining == 0 else { return nil }
        var unassigned = amount
        var result = [LedgerReimbursementAllocationSnapshot.Line]()
        for i in rows.indices {
            guard shares[i] >= 0, shares[i] <= rows[i].eligible else { return nil }
            let excess = i == rows.count - 1 ? max(0, amount - total) : 0
            let cash = shares[i].addingReportingOverflow(excess)
            guard !cash.overflow, cash.partialValue <= unassigned else { return nil }
            unassigned -= cash.partialValue
            result.append(.init(sourceID: rows[i].id, sourceSecond: rows[i].second,
                                eligibleMinor: rows[i].eligible, receivedMinor: cash.partialValue,
                                principalMinor: shares[i], overageMinor: excess))
        }
        guard unassigned == 0 else { return nil }
        self.lines = result
        self.amount = amount
        self.policy = policy
    }
}

public extension BatchReimbursementAllocationPolicy {
    var ruleDescription: String {
        if mode == .proportional { return "等比例 · 按待报金额分摊" }
        if dimension == .date { return order == .ascending ? "先进先出 · 时间从早到晚" : "先进先出 · 时间从晚到早" }
        return order == .ascending ? "先进先出 · 待报金额从小到大" : "先进先出 · 待报金额从大到小"
    }

    var example: String {
        let inputs = [ReimbursementAllocation.Input(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, second: 0, eligible: 1000),
                      ReimbursementAllocation.Input(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, second: 1, eligible: 200)]
        guard let plan = ReimbursementAllocation(inputs, amount: 900, policy: self) else { return "" }
        return "¥12（早 ¥10 + 晚 ¥2）实收 ¥9 → " +
            plan.lines.map { "¥" + Money.inputString($0.receivedMinor) }.joined(separator: " / ")
    }
}

extension LedgerReimbursementAllocationSnapshot {
    static func validate(_ document: LedgerDocument) throws {
        let receipts = document.entries.filter { $0.reimbursementAllocationSnapshot != nil }
        guard !receipts.isEmpty else { return }
        let byID = Dictionary(grouping: document.entries, by: \.id)
        for receipt in receipts {
            guard document.schemaVersion >= LedgerDocument.wave2RulesSchemaVersion,
                  let snapshot = receipt.reimbursementAllocationSnapshot, snapshot.matches(receipt),
                  let book = receipt.bookID, byID[receipt.id]?.count == 1,
                  snapshot.lines.allSatisfy({ line in
                      guard let rows = byID[line.sourceID], rows.count == 1, let source = rows.first else { return false }
                      return source.bookID == book && source.kind == .expense && source.isReimbursable
                  }), snapshot.priorReceiptIDs.allSatisfy({ id in
                      guard let prior = byID[id]?.first else { return false }
                      return prior.bookID == book && !prior.claimSourceIDs.isDisjoint(with: receipt.claimSourceIDs)
                          && prior.reimbursementAllocationSnapshot?.priorReceiptIDs.contains(receipt.id) != true
                  }) else { throw CocoaError(.fileReadCorruptFile) }
        }
    }

    static func validateTransition(from old: LedgerDocument, to next: LedgerDocument) throws {
        guard old.schemaVersion >= LedgerDocument.wave2RulesSchemaVersion else { return }
        let byID = Dictionary(grouping: next.entries, by: \.id)
        for row in old.entries {
            guard let before = row.reimbursementAllocationSnapshot, let receipt = byID[row.id]?.first else { continue }
            guard let after = receipt.reimbursementAllocationSnapshot else { throw CocoaError(.fileWriteUnknown) }
            if row.amountMinor == receipt.amountMinor {
                guard before == after else { throw CocoaError(.fileWriteUnknown) }
            } else {
                guard after.history == before.history + [before.current],
                      before.priorReceiptIDs == after.priorReceiptIDs else { throw CocoaError(.fileWriteUnknown) }
            }
        }
    }
}
