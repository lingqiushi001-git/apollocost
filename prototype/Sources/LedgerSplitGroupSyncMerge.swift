import Foundation

/// Transport metadata only. Neither the manifest nor pending rows belong to the ledger schema.
public struct LedgerSplitGroupSyncManifest: Equatable {
    public let groupID: UUID
    public let expectedMemberIDs: [UUID]
    public let revision: Int
    public let deleted: Bool

    public init(groupID: UUID, expectedMemberIDs: [UUID], revision: Int = 0, deleted: Bool = false) {
        self.groupID = groupID
        self.expectedMemberIDs = expectedMemberIDs
        self.revision = revision
        self.deleted = deleted
    }
}

public struct LedgerSplitGroupSyncConflict: Error, Equatable {
    public enum Reason: Equatable {
        case invalidManifest, conflictingRecord(UUID)
        case sharedFieldDivergence, memberDivergence, deleteVsSettlement
        case settlementDivergence, crossBookDivergence, attachmentDivergence
        case accountDivergence(UUID), invalidGraph(String), invalidValuation(String)
    }

    public let groupID: UUID?
    public let reason: Reason

    fileprivate init(_ reason: Reason, groupID: UUID? = nil) {
        self.groupID = groupID
        self.reason = reason
    }

    fileprivate static func issue(_ error: Error, groupID: UUID?) -> Self {
        if let issue = error as? Self { return Self(issue.reason, groupID: issue.groupID ?? groupID) }
        if case DecodingError.dataCorrupted(let context) = error {
            return Self(.invalidGraph(context.debugDescription), groupID: groupID)
        }
        return Self(.invalidGraph(error.localizedDescription), groupID: groupID)
    }
}

private extension LedgerEntry {
    var settlementSources: Set<UUID> {
        claimSourceIDs.union(sourceExpenseID.map { [$0] } ?? [])
    }
}

/// Index only after checking uniqueness. An unresolved source would otherwise be
/// invisible to split-group validation, particularly after a group dissolves.
private struct SplitSyncGraph {
    typealias Conflict = LedgerSplitGroupSyncConflict
    let rows: [UUID: LedgerEntry]
    let groups: [UUID: [LedgerEntry]]
    let links: [UUID: [LedgerEntry]]
    let accounts: [UUID: LedgerAccount]
    let books: Set<UUID>

    init(_ document: LedgerDocument) throws {
        let entries = document.entries
        let rows = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let books = Set(document.books.map(\.id))
        let accounts = Dictionary(document.accounts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        guard rows.count == entries.count, books.count == document.books.count,
              accounts.count == document.accounts.count else {
            throw Conflict(.invalidGraph("流水、账本或账户编号重复"))
        }
        try LedgerSplitGroup.validate(entries)
        try LedgerReimbursementAllocationSnapshot.validate(document)
        try LedgerRecurringLedger.validate(document)
        try LedgerRetainedAccountPostings.validate(document)
        try LedgerImportedRefundSnapshots.validate(document)
        var groups: [UUID: [LedgerEntry]] = [:], links: [UUID: [LedgerEntry]] = [:]
        for row in entries {
            guard let book = row.bookID, books.contains(book),
                  row.referencedAccountIDs.allSatisfy({ id in
                      guard let account = accounts[id], let owner = account.bookID, books.contains(owner) else { return false }
                      return owner == book || account.sharedAcrossBooks == true || row.retainsPosting(to: id)
                  }) else { throw Conflict(.invalidGraph("流水的账本或账户引用无效")) }
            if let group = row.splitGroupID { groups[group, default: []].append(row) }
            if row.kind == .refund || row.isReimbursementReceipt {
                guard row.accountID != nil, row.amountMinor > 0, let source = row.sourceExpenseID,
                      row.kind == .refund || row.claimSourceIDs.contains(source) else {
                    throw Conflict(.invalidGraph("核销凭证缺少有效金额、账户或原支出"))
                }
            }
            for id in row.settlementSources {
                guard let expense = rows[id], expense.kind == .expense, expense.bookID == book,
                      row.kind == .refund || row.isReimbursementReceipt else {
                    throw Conflict(.invalidGraph("退款或报销来源缺失或跨本"))
                }
                links[id, default: []].append(row)
            }
            if let id = row.reimbursementAdjustmentReceiptID {
                guard let receipt = rows[id], receipt.isReimbursementReceipt, receipt.bookID == book else {
                    throw Conflict(.invalidGraph("报销差额缺少同账本收款凭证"))
                }
                links[id, default: []].append(row)
            }
        }
        if let error = LedgerAccountValuation.validationError(in: document) {
            throw Conflict(.invalidValuation(error))
        }
        self.rows = rows
        self.groups = groups
        self.links = links
        self.accounts = accounts
        self.books = books
    }

    /// Account settings are outside this merge. Both replicas must be able
    /// to post each selected row against the same starting balance and cutoff.
    func checkPosting(_ row: LedgerEntry, against other: Self) throws {
        guard let book = row.bookID, books.contains(book), other.books.contains(book) else {
            throw Conflict(.invalidGraph("两端缺少共同的入账账本"))
        }
        for id in row.referencedAccountIDs {
            guard let a = accounts[id], let b = other.accounts[id],
                  a.currencyCode == b.currencyCode, a.nativeOpeningBalanceMinor == b.nativeOpeningBalanceMinor,
                  a.openingBalanceDate == b.openingBalanceDate,
                  a.bookID == book || a.sharedAcrossBooks == true || row.retainsPosting(to: id),
                  b.bookID == book || b.sharedAcrossBooks == true || row.retainsPosting(to: id) else {
                throw Conflict(.accountDivergence(id))
            }
        }
    }
}

public struct LedgerSplitGroupSyncStaging {
    public struct Pending {
        public let manifest: LedgerSplitGroupSyncManifest
        public fileprivate(set) var members: [UUID: LedgerEntry] = [:]
        public fileprivate(set) var linkedEntries: [UUID: LedgerEntry] = [:]
    }

    public enum Result {
        case pending(missingMemberIDs: Set<UUID>)
        case released(document: LedgerDocument)
        case conflict(LedgerSplitGroupSyncConflict)
    }

    public private(set) var pending: [UUID: Pending] = [:]
    public init() {}

    /// Insert or replay identical records only. Changes to published groups,
    /// including tombstones, require the two-candidate merge below.
    public mutating func ingest(
        manifest: LedgerSplitGroupSyncManifest, members: [LedgerEntry] = [],
        linkedEntries: [LedgerEntry] = [], into document: LedgerDocument
    ) -> Result {
        let id = manifest.groupID
        let expected = Set(manifest.expectedMemberIDs)
        guard !manifest.deleted, manifest.revision >= 0, expected.count >= 2,
              expected.count == manifest.expectedMemberIDs.count, !expected.contains(id) else {
            return .conflict(.init(.invalidManifest, groupID: id))
        }
        var batch = pending[id] ?? Pending(manifest: manifest)
        if batch.manifest != manifest {
            guard manifest.revision > batch.manifest.revision else {
                return .conflict(.init(.invalidManifest, groupID: id))
            }
            batch = Pending(manifest: manifest)
        }
        for row in members {
            guard row.splitGroupID == id, expected.contains(row.id),
                  batch.members[row.id] == nil || batch.members[row.id] == row else {
                return .conflict(.init(.conflictingRecord(row.id), groupID: id))
            }
            batch.members[row.id] = row
        }
        for row in linkedEntries {
            guard !expected.contains(row.id), !row.isSplitGroupMember,
                  row.kind == .refund || row.isReimbursementReceipt,
                  !row.settlementSources.isDisjoint(with: expected),
                  batch.linkedEntries[row.id] == nil || batch.linkedEntries[row.id] == row else {
                return .conflict(.init(.conflictingRecord(row.id), groupID: id))
            }
            batch.linkedEntries[row.id] = row
        }
        let missing = expected.subtracting(batch.members.keys)
        guard missing.isEmpty else {
            pending[id] = batch
            return .pending(missingMemberIDs: missing)
        }

        let ordered = manifest.expectedMemberIDs.compactMap { batch.members[$0] }
        guard ordered.enumerated().allSatisfy({ $0.element.splitLineIndex == $0.offset }),
              !document.entries.contains(where: { $0.splitGroupID == id && !expected.contains($0.id) }) else {
            return .conflict(.init(.invalidManifest, groupID: id))
        }
        var candidate = document
        let existing = Dictionary(grouping: document.entries, by: \.id)
        for row in ordered + batch.linkedEntries.values.sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
            if let prior = existing[row.id] {
                guard prior == [row] else { return .conflict(.init(.conflictingRecord(row.id), groupID: id)) }
            } else {
                candidate.entries.append(row)
            }
        }
        candidate.requireAllocationSchema()
        do { _ = try SplitSyncGraph(candidate) }
        catch { return .conflict(.issue(error, groupID: id)) }
        pending[id] = nil
        return .released(document: candidate)
    }
}

public struct LedgerSplitGroupSyncMergeAudit: Equatable {
    public let groupID: UUID
    public let memberIDs: [UUID]
    public let removedMemberIDs: Set<UUID>
    public let linkedEntryIDs: Set<UUID>
}

public enum LedgerSplitGroupSyncMergeResult {
    case merged(document: LedgerDocument, audits: [LedgerSplitGroupSyncMergeAudit], orphanedAttachmentPaths: Set<String>)
    case conflict(conflicts: [LedgerSplitGroupSyncConflict], localCandidate: LedgerDocument, remoteCandidate: LedgerDocument)
}

/// Offline rehearsal. Only selected payment groups and their linked records
/// participate. Other entries and ledger settings remain local.
public enum LedgerSplitGroupSyncMerge {
    private typealias Conflict = LedgerSplitGroupSyncConflict
    private typealias Rows = [UUID: LedgerEntry]

    private struct Group {
        var members: [LedgerEntry] = []
        var linked: Rows = [:]
        var memberIDs: Set<UUID> { Set(members.map(\.id)) }
        var records: [LedgerEntry] { members + linked.values }

        init(_ graph: SplitSyncGraph?, id: UUID, knownIDs: Set<UUID>, detachable: Set<UUID> = []) throws {
            guard let graph else { return }
            // A lone survivor has lost both split markers. Never infer a
            // deletion from groupID alone or adopt an unrelated ordinary row.
            for key in knownIDs {
                guard let row = graph.rows[key] else { continue }
                guard row.kind == .expense, row.accountID != nil,
                      row.splitGroupID == id || (row.splitGroupID == nil && detachable.contains(key)) else {
                    throw Conflict(.conflictingRecord(key))
                }
                members.append(row)
                for entry in graph.links[key] ?? [] {
                    linked[entry.id] = entry
                    for adjustment in graph.links[entry.id] ?? [] { linked[adjustment.id] = adjustment }
                }
            }
            guard members.count <= 1 || members.allSatisfy({ $0.splitGroupID == id }) else {
                throw Conflict(.memberDivergence)
            }
            members.sort { ($0.splitLineIndex ?? 0) < ($1.splitLineIndex ?? 0) }
        }

        func hasChangedSettlement(for deleted: Set<UUID>, since base: Group) -> Bool {
            guard !deleted.isEmpty else { return false }
            return linked.values.contains { row in
                let receipt = row.reimbursementAdjustmentReceiptID.flatMap { linked[$0] } ?? row
                return !receipt.settlementSources.isDisjoint(with: deleted) && base.linked[row.id] != row
            }
        }

        mutating func normalize(removing ids: Set<UUID> = [], anchor: LedgerEntry?) throws {
            members.removeAll { ids.contains($0.id) }
            guard let first = members.first else { return }
            if let anchor, first.id != anchor.id, !memberIDs.contains(anchor.id) {
                guard first.attachmentPaths.isEmpty || first.attachmentPaths == anchor.attachmentPaths else {
                    throw Conflict(.attachmentDivergence)
                }
                members[0].attachmentPaths = anchor.attachmentPaths
            }
            for i in members.indices {
                if i != 0 { members[i].attachmentPaths = [] }
                members[i].splitLineIndex = members.count > 1 ? i : nil
                if members.count == 1 { members[i].splitGroupID = nil }
            }
        }
    }

    public static func merge(
        baseline: LedgerDocument? = nil, local: LedgerDocument, remote: LedgerDocument,
        groupIDs: Set<UUID>? = nil, deletedEntryTombstones: Set<UUID> = [],
        deletedGroupTombstones: Set<UUID> = []
    ) -> LedgerSplitGroupSyncMergeResult {
        var current: UUID?
        do {
            let base = try baseline.map(SplitSyncGraph.init)
            let a = try SplitSyncGraph(local), b = try SplitSyncGraph(remote)
            let graphs = [base, a, b].compactMap { $0 }
            let ids = groupIDs ?? Set(graphs.flatMap { $0.groups.keys })
            var result = a.rows
            var audits: [LedgerSplitGroupSyncMergeAudit] = []
            var paths = Set<String>()
            for id in ids.sorted(by: { $0.uuidString < $1.uuidString }) {
                current = id
                let keys = Set(graphs.flatMap { ($0.groups[id] ?? []).map(\.id) })
                guard !keys.isEmpty else { continue }
                let original = try Group(base, id: id, knownIDs: keys)
                let detachable = base == nil ? keys : original.memberIDs
                let left = try Group(a, id: id, knownIDs: keys, detachable: detachable)
                let right = try Group(b, id: id, knownIDs: keys, detachable: detachable)
                let linkedIDs = Set(original.linked.keys).union(left.linked.keys).union(right.linked.keys)
                // A reused voucher ID must not replace a record outside the selected closure.
                for (graph, group) in [(base, original), (a, left), (b, right)] {
                    for key in linkedIDs where graph?.rows[key] != group.linked[key] {
                        throw Conflict(.conflictingRecord(key))
                    }
                }
                let tombstones = deletedGroupTombstones.contains(id) ? keys : keys.intersection(deletedEntryTombstones)
                let merged = try resolve(original, left, right, tombstones: tombstones, hasBase: base != nil)
                for group in [original, left, right] {
                    for row in group.records { paths.formUnion(row.attachmentPaths) }
                }
                for key in keys.union(linkedIDs) { result[key] = nil }
                for row in merged.records {
                    try a.checkPosting(row, against: b)
                    result[row.id] = row
                }
                audits.append(.init(groupID: id, memberIDs: merged.members.map(\.id),
                                    removedMemberIDs: keys.subtracting(merged.memberIDs),
                                    linkedEntryIDs: Set(merged.linked.keys)))
            }
            var candidate = local
            candidate.entries = local.entries.compactMap { result[$0.id] }
                + remote.entries.filter { a.rows[$0.id] == nil }.compactMap { result[$0.id] }
            candidate.requireAllocationSchema()
            _ = try SplitSyncGraph(candidate)
            for row in candidate.entries { paths.subtract(row.attachmentPaths) }
            return .merged(document: candidate, audits: audits, orphanedAttachmentPaths: paths)
        } catch {
            return .conflict(conflicts: [.issue(error, groupID: current)], localCandidate: local, remoteCandidate: remote)
        }
    }

    /// A save timestamp is not a tie breaker for financial facts.
    private static func facts(_ rows: [LedgerEntry]) -> [LedgerEntry] {
        rows.map {
            var row = $0
            row.updatedAt = row.createdAt
            row.tagIDs = Array(Set(row.tagIDs)).sorted { $0.uuidString < $1.uuidString }
            return row
        }
    }

    private static func sameSharedFields(_ a: LedgerEntry, _ b: LedgerEntry) -> Bool {
        a.bookID == b.bookID && a.date == b.date && a.categoryID == b.categoryID &&
        a.category == b.category && a.note == b.note && Set(a.tagIDs) == Set(b.tagIDs) &&
        a.excludeFromBudget == b.excludeFromBudget && a.location == b.location &&
        a.excludeFromIncomeExpense == b.excludeFromIncomeExpense
    }

    private static func resolve(
        _ base: Group, _ left: Group, _ right: Group, tombstones: Set<UUID>, hasBase: Bool
    ) throws -> Group {
        let deletedLeft = (hasBase ? base : right).memberIDs.subtracting(left.memberIDs)
        let deletedRight = (hasBase ? base : left).memberIDs.subtracting(right.memberIDs)
        if right.hasChangedSettlement(for: deletedLeft.union(tombstones), since: base) ||
            left.hasChangedSettlement(for: deletedRight.union(tombstones), since: base) {
            throw Conflict(.deleteVsSettlement)
        }

        // Compare the same canonical handoff even if one replica has only
        // applied the member deletion. This also makes replay idempotent.
        var left = left, right = right
        let anchor = base.members.first
        if let anchor {
            if deletedLeft.contains(anchor.id) { try left.normalize(anchor: anchor) }
            if deletedRight.contains(anchor.id) { try right.normalize(anchor: anchor) }
        }
        let original = facts(base.members), a = facts(left.members), b = facts(right.members)
        if let x = a.first, let y = b.first, !sameSharedFields(x, y),
           original.first.map({ !sameSharedFields(x, $0) && !sameSharedFields(y, $0) }) ?? true {
            throw Conflict(.sharedFieldDivergence)
        }
        if let first = original.first {
            if (a.first?.bookID != first.bookID && !a.isEmpty && b.first?.bookID == first.bookID &&
                (b != original || right.linked != base.linked)) ||
               (b.first?.bookID != first.bookID && !b.isEmpty && a.first?.bookID == first.bookID &&
                (a != original || left.linked != base.linked)) {
                throw Conflict(.crossBookDivergence)
            }
            for (deleted, other) in [(deletedLeft, b), (deletedRight, a)] {
                if deleted.contains(first.id) || tombstones.contains(first.id),
                   let anchor = other.first(where: { $0.id == first.id }), anchor.attachmentPaths != first.attachmentPaths {
                    throw Conflict(.attachmentDivergence)
                }
                // A tombstone cannot silently override a different edit or a
                // handoff to the very member targeted by that tombstone.
                if other != original && other.contains(where: { tombstones.contains($0.id) }) {
                    throw Conflict(.memberDivergence)
                }
            }
        }

        var chosen: Group
        if a == b || (b == original && hasBase) {
            chosen = left
        } else if a == original && hasBase {
            chosen = right
        } else if !hasBase && !tombstones.isEmpty {
            var l = left, r = right
            let anchors = [a.first, b.first].compactMap { $0 }.filter { tombstones.contains($0.id) }
            guard Set(anchors.map(\.attachmentPaths)).count <= 1 else { throw Conflict(.attachmentDivergence) }
            let anchor = anchors.first
            try l.normalize(removing: tombstones, anchor: anchor)
            try r.normalize(removing: tombstones, anchor: anchor)
            guard facts(l.members) == facts(r.members) else { throw Conflict(.memberDivergence) }
            chosen = l
        } else {
            throw Conflict(.memberDivergence)
        }
        if !tombstones.isEmpty { try chosen.normalize(removing: tombstones, anchor: anchor ?? chosen.members.first) }
        chosen.linked = try mergeSettlements(base.linked, left.linked, right.linked)
        let removed = base.memberIDs.subtracting(chosen.memberIDs).union(tombstones)
        guard !chosen.linked.values.contains(where: { !$0.settlementSources.isDisjoint(with: removed) }) else {
            throw Conflict(.deleteVsSettlement)
        }
        return chosen
    }

    private static func mergeSettlements(_ base: Rows, _ a: Rows, _ b: Rows) throws -> Rows {
        if a == b || b == base { return a }
        if a == base { return b }
        // Only independent refund additions may be combined without a
        // reimbursement decision. Keep receipts and adjustments atomic.
        var rows = base
        for side in [a, b] {
            guard base.allSatisfy({ side[$0.key] == $0.value }) else { throw Conflict(.settlementDivergence) }
            for (key, row) in side where base[key] == nil {
                guard row.kind == .refund, rows[key] == nil || rows[key] == row else {
                    throw Conflict(.settlementDivergence)
                }
                rows[key] = row
            }
        }
        return rows
    }
}
