import Foundation
import Testing
@testable import ApolloCostCore

@MainActor
@Suite("Wave 3A R05 离线凭证与可核销余量")
struct Wave3R05SyncMergeTests {
    private typealias Merge = LedgerReimbursementSyncMerge
    private typealias Reason = LedgerReimbursementSyncConflict.Reason
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("R05-sync-\(UUID())")
    private let date = Date(timeIntervalSince1970: 1_770_000_000)
    private let proportional = BatchReimbursementAllocationPolicy(mode: .proportional)
    private let descending = BatchReimbursementAllocationPolicy(order: .descending)

    private func cleanup() { try? FileManager.default.removeItem(at: root) }

    private func fixture(split: Bool = false) -> LedgerDocument {
        let book = LedgerBook(name: "合成出差", createdAt: date)
        let category = LedgerCategory(bookID: book.id, name: "交通", kind: .expense)
        let accounts = (0..<3).map {
            LedgerAccount(name: "合成账户\($0)", openingBalanceMinor: 10_000, bookID: book.id, sortOrder: $0)
        }
        let group = UUID()
        let rows = [1000, 200, 1000, 200].enumerated().map { i, amount in
            var row = LedgerEntry(date: date.addingTimeInterval(split && i < 2 ? -60 : Double(i - 60)),
                                  kind: .expense, amountMinor: Int64(amount), accountID: accounts[i % 2].id,
                                  category: category.name, note: "", bookID: book.id, categoryID: category.id,
                                  isReimbursable: true, reimbursementStatus: .pending)
            if split && i < 2 { row.splitGroupID = group; row.splitLineIndex = i }
            return row
        }
        return LedgerDocument(schemaVersion: 45, books: [book], accounts: accounts,
                              categories: [category], tags: [], entries: rows)
    }

    private func open(_ document: LedgerDocument) throws -> LedgerStore {
        let url = root.appendingPathComponent("\(UUID())/ledger.json")
        return try LedgerStartup.openLocalStore(at: url) { document }
    }

    private func persisted(_ store: LedgerStore) throws -> LedgerDocument {
        try LedgerPersistence(fileURL: store.fileURL).loadOrSeed()
    }

    private func ok(_ error: String?) throws { try #require(error == nil, "\(error ?? "")") }

    @discardableResult
    private func claim(_ store: LedgerStore, _ ids: Set<UUID>, _ cash: Int64, keep: Bool = false) throws -> LedgerEntry {
        let selection = try #require(store.captureReimbursementSelection(expenseIDs: ids, completed: false))
        let before = Set(store.entries.map(\.id))
        try ok(store.registerReimbursement(confirming: selection, amountText: Money.inputString(cash),
            accountID: store.accounts[2].id, date: date, note: "", remainderPolicy: keep ? .keepPending : .closeRemainder))
        return try #require(store.entries.first { $0.isReimbursementReceipt && !before.contains($0.id) })
    }

    private func edit(_ store: LedgerStore, _ receipt: LedgerEntry, _ cash: Int64) throws {
        let selection = try #require(store.captureReimbursementSelection(expenseIDs: receipt.claimSourceIDs, completed: true))
        try ok(store.updateReplicaReimbursementReceipt(receiptID: receipt.id, amountText: Money.inputString(cash),
            accountID: receipt.accountID, date: date, note: "", expectedSelection: selection))
    }

    private func merged(_ result: LedgerReimbursementSyncMergeResult) throws -> LedgerDocument {
        switch result {
        case let .merged(doc, audits):
            #expect(doc.schemaVersion == 45 && LedgerDocument.currentSchemaVersion == 45)
            #expect(Set(audits.map(\.sourceID)).count == audits.count)
            #expect(Set(audits.flatMap(\.receiptIDs)) == Set(doc.entries.filter(\.isReimbursementReceipt).map(\.id)))
            #expect(Set(audits.flatMap(\.adjustmentIDs)) == Set(doc.entries.filter(\.isReimbursementAdjustment).map(\.id)))
            try LedgerReimbursementAllocationSnapshot.validate(doc)
            try LedgerSplitGroup.validate(doc.entries)
            try LedgerRecurringLedger.validate(doc)
            try LedgerRetainedAccountPostings.validate(doc)
            try LedgerImportedRefundSnapshots.validate(doc)
            #expect(LedgerAccountValuation.validationError(in: doc) == nil)
            return doc
        case let .conflict(issues, _, _): throw try #require(issues.first)
        }
    }

    private func conflict(_ base: LedgerDocument?, _ a: LedgerDocument, _ b: LedgerDocument,
                          _ reason: Reason, tombstones: Set<UUID> = [],
                          location: SourceLocation = #_sourceLocation) {
        for (x, y) in [(a, b), (b, a)] {
            let result = Merge.merge(baseline: base, local: x, remote: y, deletedEntryTombstones: tombstones)
            guard case let .conflict(issues, left, right) = result else {
                Issue.record("未隔离 \(reason)", sourceLocation: location)
                continue
            }
            #expect(issues.first?.reason == reason, sourceLocation: location)
            #expect(left == x && right == y, sourceLocation: location)
        }
    }

    private func check(_ store: LedgerStore, _ doc: LedgerDocument, balances: [Int64]) throws {
        #expect(store.accountDocumentFitsAssetTotals(doc))
        #expect(store.accounts.map { store.balanceMinor(for: $0.id) } == balances)
        #expect(try persisted(store) == doc)
        for source in doc.entries where source.isReimbursable {
            let row = try #require(store.entries.first { $0.id == source.id })
            #expect(row == source)
            #expect(store.remainingReimbursementMinor(for: row.id) == 0)
            #expect(row.reimbursementStatus == .completed && row.reimbursementAmountMinor == row.amountMinor)
        }
        for receipt in doc.entries where receipt.isReimbursementReceipt {
            #expect(store.entries.contains(receipt))
            #expect(store.captureReimbursementSelection(expenseIDs: receipt.claimSourceIDs, completed: true) != nil)
        }
    }

    @Test func r1DisjointPoliciesCommuteReplayAndReopen() throws {
        defer { cleanup() }
        let base = fixture(), ids = base.entries.map(\.id)
        let a = try open(base), b = try open(base)
        try ok(a.updateBatchReimbursementAllocationPolicy(proportional))
        try ok(b.updateBatchReimbursementAllocationPolicy(descending))
        let x = try claim(a, [ids[0], ids[1]], 900)
        let y = try claim(b, [ids[2], ids[3]], 900)
        #expect(x.reimbursementAllocationSnapshot?.lines.map(\.receivedMinor) == [750, 150])
        #expect(y.reimbursementAllocationSnapshot?.lines.map(\.receivedMinor) == [700, 200])
        let left = try persisted(a), right = try persisted(b)
        let doc = try merged(Merge.merge(baseline: base, local: left, remote: right))
        #expect(try merged(Merge.merge(baseline: base, local: right, remote: left)) == doc)
        #expect(try merged(Merge.merge(local: right, remote: left)) == doc)
        for side in [left, right, doc] {
            #expect(try merged(Merge.merge(baseline: base, local: side, remote: doc)) == doc)
            #expect(try merged(Merge.merge(local: doc, remote: side)) == doc)
        }
        for receipt in [x, y] {
            let copy = try #require(doc.entries.first { $0.id == receipt.id })
            #expect(copy.reimbursementAllocationSnapshot == receipt.reimbursementAllocationSnapshot)
            #expect(copy.reimbursementAllocations == receipt.reimbursementAllocations)
            let adjustment = try #require(doc.entries.first { $0.id == copy.reimbursementAllocationSnapshot?.current.adjustmentID })
            #expect(adjustment.amountMinor == 300 && adjustment.kind == .expense)
        }
        for (store, policy) in [(a, proportional), (b, descending)] {
            let file = LedgerPersistence(fileURL: store.fileURL)
            _ = try file.loadOrSeed()
            try file.save(doc)
            let reopened = try LedgerStartup.openLocalStore(at: store.fileURL)
            try check(reopened, doc, balances: [8000, 9600, 11800])
            #expect(reopened.batchReimbursementAllocationPolicy == policy)
        }
    }

    @Test func r2ConcurrentPartialClaimsAboveAndBelowRemainingNeverWrite() throws {
        defer { cleanup() }
        let base = fixture(), id = base.entries[0].id
        for (cash, reason) in [(700, Reason.eligibleRemainderExceeded), (300, .concurrentClaimOnSameSource)] {
            let a = try open(base), b = try open(base)
            try claim(a, [id], 400, keep: true)
            try claim(b, [id], Int64(cash), keep: true)
            let before = try [a, b].map { try Data(contentsOf: $0.fileURL) }
            conflict(base, a.searchDocument, b.searchDocument, reason)
            conflict(nil, a.searchDocument, b.searchDocument, reason)
            #expect(try [a, b].map { try Data(contentsOf: $0.fileURL) } == before)
        }
        // Each new claim fits the remaining 600. Together they exceed it
        // while still falling below the original 1000.
        let seed = try open(base)
        try claim(seed, [id], 400, keep: true)
        let partial = try persisted(seed)
        let a = try open(partial), b = try open(partial)
        try claim(a, [id], 350, keep: true)
        try claim(b, [id], 300, keep: true)
        conflict(partial, a.searchDocument, b.searchDocument, .eligibleRemainderExceeded)
    }

    @Test func r3KeepPendingVsCloseRemainder() throws {
        defer { cleanup() }
        let base = fixture(), id = base.entries[0].id
        let a = try open(base), b = try open(base)
        try claim(a, [id], 400, keep: true)
        try claim(b, [id], 400)
        #expect(a.remainingReimbursementMinor(for: id) == 600 && b.remainingReimbursementMinor(for: id) == 0)
        conflict(base, a.searchDocument, b.searchDocument, .remainderPolicyDivergence)
    }

    @Test func r4RefundRepriceOrToggleVsOfflineClaim() throws {
        defer { cleanup() }
        let base = fixture(), source = base.entries[0]
        let offline = try open(base)
        try claim(offline, [source.id], 900)
        let refund = try open(base), reprice = try open(base), toggle = try open(base)
        try ok(refund.recordRefund(confirming: source, amountText: "2", currencyCode: "CNY",
                                   accountID: base.accounts[0].id, date: date, note: ""))
        let draft = reprice.makeDraft(kind: .expense, editing: source.id)
        draft.amountText = "7"
        try ok(reprice.save(draft))
        try ok(toggle.setPendingReimbursement(false, confirming: source, expectedRemainingMinor: 1000))
        #expect(refund.remainingReimbursementMinor(for: source.id) == 800)
        #expect(reprice.remainingReimbursementMinor(for: source.id) == 700)
        for store in [refund, reprice, toggle] {
            conflict(base, store.searchDocument, offline.searchDocument, .sourceEligibleDivergence)
        }
        let settled = try persisted(offline)
        let returned = try open(settled), revised = try open(settled)
        let closed = try #require(returned.entries.first { $0.id == source.id })
        try ok(returned.recordRefund(confirming: closed, amountText: "3", currencyCode: "CNY",
                                     accountID: base.accounts[0].id, date: date, note: ""))
        try edit(revised, #require(revised.entries.first { $0.isReimbursementReceipt }), 800)
        conflict(settled, returned.searchDocument, revised.searchDocument, .sourceEligibleDivergence)
        let repriced = try persisted(returned)
        let replay = try merged(Merge.merge(local: repriced, remote: repriced))
        #expect(replay.entries.first { $0.isReimbursementAdjustment }?.amountMinor == 200)
        #expect(replay.entries.first { $0.isReimbursementReceipt }?.reimbursementAllocationSnapshot ==
                settled.entries.first { $0.isReimbursementReceipt }?.reimbursementAllocationSnapshot)
    }

    @Test func r5PriorCancellationRevisionAndConcurrentEdits() throws {
        defer { cleanup() }
        let seed = try open(fixture()), id = seed.entries[0].id
        let first = try claim(seed, [id], 400, keep: true)
        let base = try persisted(seed)
        let cancel = try open(base), change = try open(base), next = try open(base)
        try ok(cancel.cancelReplicaReimbursement(expenseIDs: [id]))
        try edit(change, first, 500)
        let second = try claim(next, [id], 300, keep: true)
        #expect(second.reimbursementAllocationSnapshot?.priorReceiptIDs == [first.id])
        for store in [cancel, change] {
            conflict(base, store.searchDocument, next.searchDocument, .receiptDependencyConflict)
        }
        conflict(base, cancel.searchDocument, next.searchDocument, .receiptDependencyConflict, tombstones: [first.id])
        conflict(nil, base, next.searchDocument, .receiptDependencyConflict, tombstones: [first.id])
        let undone = try merged(Merge.merge(baseline: base, local: base, remote: cancel.searchDocument,
                                            deletedEntryTombstones: [first.id]))
        #expect(undone.entries.allSatisfy { !$0.isReimbursementReceipt && !$0.isReimbursementAdjustment })
        #expect(try merged(Merge.merge(baseline: base, local: undone, remote: base,
                                      deletedEntryTombstones: [first.id])) == undone)
        let other = try open(base)
        try edit(other, first, 600)
        conflict(base, change.searchDocument, other.searchDocument, .receiptRevisionDivergence)
        let doc = try merged(Merge.merge(baseline: base, local: base, remote: next.searchDocument))
        let reopened = try open(doc)
        #expect(reopened.remainingReimbursementMinor(for: id) == 300)
        try ok(reopened.cancelReplicaReimbursement(expenseIDs: [id]))
        #expect(reopened.remainingReimbursementMinor(for: id) == 600)
        #expect(reopened.entries.filter(\.isReimbursementReceipt).map(\.id) == [first.id])
    }

    @Test func r6SplitChildrenMixedWithOrdinarySourcesSurviveV3Restore() throws {
        defer { cleanup() }
        let base = fixture(split: true), ids = base.entries.map(\.id)
        let a = try open(base), b = try open(base)
        try ok(a.updateBatchReimbursementAllocationPolicy(proportional))
        let x = try claim(a, [ids[0], ids[2]], 1600)
        let y = try claim(b, [ids[1], ids[3]], 500)
        let doc = try merged(Merge.merge(baseline: base, local: persisted(a), remote: persisted(b)))
        #expect(doc.entries.filter(\.isSplitGroupMember).map(\.id) == Array(ids.prefix(2)))
        for receipt in [x, y] {
            #expect(doc.entries.first { $0.id == receipt.id }?.reimbursementAllocationSnapshot == receipt.reimbursementAllocationSnapshot)
        }
        let differences = doc.entries.filter(\.isReimbursementAdjustment)
        #expect(differences.count == 2)
        #expect(differences.contains { $0.kind == .expense && $0.amountMinor == 400 })
        #expect(differences.contains { $0.kind == .income && $0.amountMinor == 100 })
        let store = try open(doc), backup = root.appendingPathComponent("full.json")
        let copy = root.appendingPathComponent("copy")
        try check(store, doc, balances: [8000, 9600, 12100])
        try ok(store.exportBackup(to: backup))
        #expect(try LedgerBackupInspector.preview(backup).backupSchemaVersion == 3)
        try LedgerBackupRestore.restoreCopy(from: backup, to: copy)
        let restored = try LedgerStartup.openLocalStore(at: copy.appendingPathComponent("ledger.json"))
        try check(restored, doc, balances: [8000, 9600, 12100])
        try check(LedgerStartup.openLocalStore(at: restored.fileURL), doc, balances: [8000, 9600, 12100])
    }

    @Test func r7IncompleteClosureOrBrokenSnapshotNeverEntersLedger() throws {
        defer { cleanup() }
        let base = fixture(), ids = base.entries.map(\.id)
        let a = try open(base), b = try open(base)
        let receipt = try claim(b, [ids[0], ids[1]], 900)
        let before = try [a, b].map { try Data(contentsOf: $0.fileURL) }
        let good = try persisted(b)
        let index = try #require(good.entries.firstIndex { $0.id == receipt.id })
        let diff = try #require(good.entries.firstIndex { $0.isReimbursementAdjustment })
        let other = try open(base)
        let wrong = try claim(other, [ids[0], ids[1]], 800)
        let snapshot = try #require(receipt.reimbursementAllocationSnapshot)
        let inputs = snapshot.lines.map {
            ReimbursementAllocation.Input(id: $0.sourceID, second: $0.sourceSecond, eligible: $0.eligibleMinor)
        }
        let plan = try #require(ReimbursementAllocation(inputs, amount: 900, policy: snapshot.policy))
        let unlinked = LedgerReimbursementAllocationSnapshot(plan: plan, remainder: .closeRemainder,
                                                            adjustmentID: nil, priorReceiptIDs: [])
        let mutations: [(inout [LedgerEntry]) -> Void] = [
            { $0.remove(at: 1) }, { $0.remove(at: diff) }, { $0.remove(at: index) },
            { rows in var duplicate = rows[diff]; duplicate.id = UUID(); rows.append(duplicate) },
            { $0[diff].reimbursementAdjustmentReceiptID = UUID() },
            { $0[index].reimbursementAllocationSnapshot = nil },
            { $0[index].reimbursementAllocationSnapshot = wrong.reimbursementAllocationSnapshot },
            { $0[index].reimbursementAllocationSnapshot = unlinked },
            { $0[index].reimbursementAllocations?[ids[0].uuidString] = 1 },
            { $0[diff].amountMinor += 1 }, { $0[diff].id = UUID() },
            { $0[1].reimbursementAmountMinor = 0 }, { $0[1].reimbursementStatus = .pending },
            { $0[0].reimbursementSettled = nil }, { $0[0].reimbursementBatchID = nil }
        ]
        for mutate in mutations {
            var bad = good
            mutate(&bad.entries)
            conflict(base, base, bad, .incompleteClaimClosure)
            conflict(bad, good, good, .incompleteClaimClosure)
        }
        #expect(try [a, b].map { try Data(contentsOf: $0.fileURL) } == before)
        #expect(try persisted(a) == base)
        #expect(try persisted(b) == good)
    }

    @Test func r1DisjointRevisionsKeepHistoryAndRejectPostingDrift() throws {
        defer { cleanup() }
        let seed = try open(fixture()), ids = seed.entries.map(\.id)
        let x = try claim(seed, [ids[0]], 400, keep: true)
        let y = try claim(seed, [ids[2]], 700)
        let base = try persisted(seed)
        let a = try open(base), b = try open(base)
        try edit(a, x, 500)
        try edit(b, y, 800)
        let left = try persisted(a), right = try persisted(b)
        let doc = try merged(Merge.merge(baseline: base, local: left, remote: right))
        #expect(try merged(Merge.merge(baseline: base, local: right, remote: left)) == doc)
        for receipt in [x, y] {
            let snapshot = try #require(receipt.reimbursementAllocationSnapshot)
            #expect(doc.entries.first { $0.id == receipt.id }?.reimbursementAllocationSnapshot?.history == [snapshot.current])
        }
        #expect(doc.entries.first { $0.isReimbursementAdjustment }?.amountMinor == 200)
        let mutations: [(inout LedgerAccount) -> Void] = [
            { $0.openingBalanceMinor += 1 }, { $0.openingBalanceDate = date },
            { $0.currencyCode = "USD" }, { $0.bookID = UUID() }
        ]
        for mutate in mutations {
            var bad = right
            mutate(&bad.accounts[2])
            conflict(base, left, bad, .accountDivergence(base.accounts[2].id))
        }
    }
}
