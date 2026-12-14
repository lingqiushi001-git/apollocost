import Foundation
import Testing
@testable import ApolloCostCore

@MainActor
@Suite("Wave 3A R06 付款组同步前置演练")
struct Wave3R06SyncMergeTests {
    private typealias Merge = LedgerSplitGroupSyncMerge
    private typealias Reason = LedgerSplitGroupSyncConflict.Reason
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("R06-sync-\(UUID())")
    private let date = Date(timeIntervalSince1970: 1_770_000_000)
    private var later: Date { date.addingTimeInterval(120) }
    private let groupID = UUID()
    private let path = "attachments/receipt.png"
    private func cleanup() { try? FileManager.default.removeItem(at: root) }

    private func fixture(image: Bool = false, pending: Bool = false) -> LedgerDocument {
        let book = LedgerBook(name: "合成日常"), other = LedgerBook(name: "合成旅行", sortOrder: 1)
        let categories = ["餐饮", "交通", "日用"].map { LedgerCategory(bookID: book.id, name: $0, kind: .expense) }
            + [LedgerCategory(bookID: other.id, name: "餐饮", kind: .expense)]
        let tags = ["聚会", "出差"].map { LedgerTag(bookID: book.id, name: $0) }
        let accounts = (0..<5).map { i in
            var account = LedgerAccount(name: "现金\(i)", openingBalanceMinor: 0, bookID: book.id, sortOrder: i)
            account.sharedAcrossBooks = true
            return account
        }
        var entries: [LedgerEntry] = []
        for (i, amount) in [6000, 4000, 1000].enumerated() {
            var row = LedgerEntry(date: date, kind: .expense, amountMinor: Int64(amount), accountID: accounts[i].id,
                                  category: categories[0].name, note: "", bookID: book.id, categoryID: categories[0].id,
                                  discountMinor: i == 0 ? 500 : 0, discountAccountID: i == 0 ? accounts[i].id : nil,
                                  isReimbursable: pending, reimbursementStatus: pending ? .pending : .none)
            row.splitGroupID = groupID
            row.splitLineIndex = i
            if image && i == 0 { row.attachmentPaths = [path] }
            entries.append(row)
        }
        return LedgerDocument(schemaVersion: 45, books: [book, other], accounts: accounts,
                              categories: categories, tags: tags, entries: entries)
    }

    private func open(_ doc: LedgerDocument) throws -> LedgerStore {
        let folder = root.appendingPathComponent(UUID().uuidString)
        if doc.entries.contains(where: { $0.attachmentPaths.contains(path) }) {
            let file = folder.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let pixel = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jh1sAAAAASUVORK5CYII="))
            try pixel.write(to: file)
        }
        return try LedgerStartup.openLocalStore(at: folder.appendingPathComponent("ledger.json")) { doc }
    }

    private func refund(_ row: LedgerEntry, _ amount: Int64) -> LedgerEntry {
        LedgerEntry(date: later, kind: .refund, amountMinor: amount, accountID: row.accountID,
                    sourceExpenseID: row.id, category: row.category, note: "退货", bookID: row.bookID,
                    categoryID: row.categoryID)
    }

    private func stats(_ doc: LedgerDocument) throws -> LedgerStatisticsSnapshot {
        try #require(LedgerStatisticsEngine.snapshot(document: doc, scope: .init(),
            period: LedgerStatisticsPeriod.range(start: date, end: later), groupsParents: false))
    }

    private func merged(_ result: LedgerSplitGroupSyncMergeResult, orphans: Set<String> = []) throws -> LedgerDocument {
        switch result {
        case let .merged(document, audits, paths):
            #expect(paths == orphans)
            #expect(audits.map(\.groupID) == [groupID])
            #expect(document.schemaVersion == 45)
            #expect(Set(document.entries.map(\.id)).count == document.entries.count)
            try LedgerSplitGroup.validate(document.entries)
            try LedgerReimbursementAllocationSnapshot.validate(document)
            try LedgerRecurringLedger.validate(document)
            #expect(LedgerAccountValuation.validationError(in: document) == nil)
            return document
        case let .conflict(issues, _, _):
            throw try #require(issues.first)
        }
    }

    private func conflict(_ base: LedgerDocument?, _ a: LedgerDocument, _ b: LedgerDocument, _ reason: Reason,
                          entries: Set<UUID> = [], groups: Set<UUID> = [],
                          sourceLocation: SourceLocation = #_sourceLocation) {
        for (x, y) in [(a, b), (b, a)] {
            let result = Merge.merge(baseline: base, local: x, remote: y,
                                     deletedEntryTombstones: entries, deletedGroupTombstones: groups)
            guard case let .conflict(issues, left, right) = result else {
                Issue.record("未隔离冲突 \(reason)", sourceLocation: sourceLocation)
                continue
            }
            #expect(issues.first?.reason == reason, sourceLocation: sourceLocation)
            #expect(issues.first?.groupID == groupID, sourceLocation: sourceLocation)
            #expect(left == x && right == y, sourceLocation: sourceLocation)
        }
    }

    @Test func s1OutOfOrderStagingAndAtomicRelease() throws {
        defer { cleanup() }
        let full = fixture(), m = full.entries
        var empty = full
        empty.entries = []
        let store = try open(empty)
        let bytes = try Data(contentsOf: store.fileURL)
        let manifest = LedgerSplitGroupSyncManifest(groupID: groupID, expectedMemberIDs: m.map(\.id))
        let receipt = refund(m[1], 300)
        var staging = LedgerSplitGroupSyncStaging()
        for (rows, links, missing) in [([m[2]], [], [m[0].id, m[1].id]),
                                      ([], [receipt], [m[0].id, m[1].id]), ([m[0]], [], [m[1].id])] {
            guard case let .pending(ids) = staging.ingest(manifest: manifest, members: rows,
                linkedEntries: links, into: empty) else { Issue.record("缺成员时提前释放"); return }
            #expect(ids == Set(missing))
            #expect(store.entries.isEmpty && store.accounts.allSatisfy { store.balanceMinor(for: $0.id) == 0 })
            let snapshot = try stats(store.searchDocument)
            #expect(snapshot.expense == 0 && snapshot.income == 0)
            #expect(store.budgetSpentMinor(for: date) == 0 && store.receiptSummary(for: date).expenseMinor == 0)
            try LedgerSplitGroup.validate(store.entries)
            #expect(try Data(contentsOf: store.fileURL) == bytes)
        }
        #expect(staging.pending[groupID]?.linkedEntries[receipt.id] == receipt)
        let inconsistent = LedgerSplitGroupSyncManifest(groupID: groupID, expectedMemberIDs: [m[0].id, m[2].id])
        guard case .conflict = staging.ingest(manifest: inconsistent, members: [], into: empty)
        else { Issue.record("同修订的残缺清单覆盖了待收成员"); return }
        guard case let .released(candidate) = staging.ingest(manifest: manifest, members: [m[1]], into: empty)
        else { Issue.record("完整组未释放"); return }
        #expect(staging.pending.isEmpty && candidate.entries == m + [receipt])
        #expect(try Data(contentsOf: store.fileURL) == bytes)
        try LedgerPersistence(fileURL: store.fileURL).save(candidate)
        let reopened = try LedgerStartup.openLocalStore(at: store.fileURL)
        #expect(full.accounts.map { reopened.balanceMinor(for: $0.id) } == [-5500, -3700, -1000, 0, 0])
        #expect(reopened.splitSummary(for: m[0])?.net == 10200)
        #expect(try stats(reopened.searchDocument).expense == 10200)
        guard case let .released(replayed) = staging.ingest(manifest: manifest, members: m,
            linkedEntries: [receipt], into: candidate) else { Issue.record("完整重放失败"); return }
        #expect(replayed == candidate)

        let invalid: [(inout [LedgerEntry]) -> Void] = [
            { $0[1].note = "不一致" }, { $0[1].accountID = m[0].accountID },
            { $0[1].splitLineIndex = 3 }, { $0[1].accountID = UUID() },
            { $0[1].discountMinor = 1; $0[1].discountAccountID = m[1].accountID },
            { rows in for i in rows.indices { rows[i].bookID = groupID } }
        ]
        for mutate in invalid {
            var rows = m
            mutate(&rows)
            guard case .conflict = staging.ingest(manifest: manifest, members: rows, into: empty)
            else { Issue.record("非法组被释放"); continue }
        }
        #expect(empty.entries.isEmpty)
    }

    @Test func s2SharedFieldsRequireAgreementOrOneSidedChange() throws {
        defer { cleanup() }
        let base = fixture(), store = try open(base)
        let bytes = try Data(contentsOf: store.fileURL)
        let edits: [(inout LedgerEntry, Int) -> Void] = [
            { $0.note = "备注\($1)" }, { $0.category = base.categories[$1].name; $0.categoryID = base.categories[$1].id },
            { $0.date = date.addingTimeInterval(Double($1)) }, { $0.tagIDs = [base.tags[$1 - 1].id] },
            { $0.location = .init(latitude: "31", longitude: "121", label: "地点\($1)") },
            { $0.excludeFromBudget = $1 == 1; $0.excludeFromIncomeExpense = $1 == 2 }
        ]
        for edit in edits {
            var a = base, b = base
            for i in base.entries.indices { edit(&a.entries[i], 1); edit(&b.entries[i], 2) }
            conflict(base, a, b, .sharedFieldDivergence)
            conflict(nil, a, b, .sharedFieldDivergence)
            for (x, y) in [(a, base), (base, a)] {
                let result = try merged(Merge.merge(baseline: base, local: x, remote: y))
                #expect(result.entries == a.entries)
            }
        }
        var local = base, remote = base
        let otherID = UUID()
        for row in base.entries {
            var other = row
            other.id = UUID()
            other.splitGroupID = otherID
            local.entries.append(other)
            other.note = "另一组的远端修改"
            remote.entries.append(other)
        }
        for i in base.entries.indices { remote.entries[i].note = "选定组" }
        let scoped = try merged(Merge.merge(baseline: base, local: local, remote: remote, groupIDs: [groupID]))
        #expect(scoped.entries.filter { $0.splitGroupID == otherID } == local.entries.filter { $0.splitGroupID == otherID })
        #expect(scoped.entries.filter { $0.splitGroupID == groupID }.map(\.note) == Array(repeating: "选定组", count: 3))
        #expect(try Data(contentsOf: store.fileURL) == bytes)
    }

    @Test func s3DeletionVersusRefundClaimAndTombstones() throws {
        defer { cleanup() }
        let base = fixture(pending: true), m = base.entries
        let deleting = try open(base), receiving = try open(base)
        try #require(deleting.deleteSplitPayment(confirming: m[2], entireGroup: false) == nil)
        var refunded = base
        refunded.entries.append(refund(m[2], 200))
        conflict(base, deleting.storedDocument, refunded, .deleteVsSettlement)
        conflict(base, base, refunded, .deleteVsSettlement, entries: [m[2].id])
        var revised = refunded
        revised.entries[3].amountMinor = 300
        conflict(refunded, deleting.storedDocument, revised, .deleteVsSettlement)

        let whole = try open(base)
        try #require(whole.deleteSplitPayment(confirming: m[0], entireGroup: true) == nil)
        let selection = try #require(receiving.captureReimbursementSelection(expenseIDs: [m[1].id], completed: false))
        try #require(receiving.registerReimbursement(confirming: selection, amountText: "40",
            accountID: m[1].accountID, date: later, note: "", remainderPolicy: .closeRemainder) == nil)
        #expect(receiving.entries.contains { $0.isClaimIncome(for: m[1].id) })
        let bytes = try Data(contentsOf: receiving.fileURL)
        conflict(base, whole.storedDocument, receiving.storedDocument, .deleteVsSettlement)
        conflict(base, base, receiving.storedDocument, .deleteVsSettlement, groups: [groupID])
        #expect(try Data(contentsOf: receiving.fileURL) == bytes)
        #expect(whole.entries.isEmpty)
    }

    @Test func s4AnchorHandoffDissolutionAndGlobalReferences() throws {
        defer { cleanup() }
        let base = fixture(image: true), m = base.entries
        let store = try open(base)
        let file = store.fileURL.deletingLastPathComponent().appendingPathComponent(path)
        let bytes = try Data(contentsOf: file)
        try #require(store.deleteSplitPayment(confirming: m[0], entireGroup: false) == nil)
        let pair = store.storedDocument
        for (x, y) in [(base, pair), (pair, base)] {
            let result = try merged(Merge.merge(baseline: base, local: x, remote: y))
            #expect(result.entries.map(\.id) == [m[1].id, m[2].id])
            #expect(result.entries.map(\.splitLineIndex) == [0, 1])
            #expect(result.entries.map(\.attachmentPaths) == [[path], []])
            let again = try merged(Merge.merge(baseline: base, local: result, remote: x))
            #expect(again.entries == result.entries)
        }
        let simulated = try merged(Merge.merge(baseline: base, local: base, remote: base,
                                                deletedEntryTombstones: [m[0].id]))
        #expect(simulated.entries[0].id == m[1].id && simulated.entries[0].attachmentPaths == [path])
        let next = try #require(store.entries.first { $0.splitLineIndex == 0 })
        try #require(store.deleteSplitPayment(confirming: next, entireGroup: false) == nil)
        let last = try merged(Merge.merge(baseline: pair, local: pair, remote: store.storedDocument))
        let row = try #require(last.entries.first)
        #expect(last.entries.count == 1 && row.id == m[2].id && row.attachmentPaths == [path])
        #expect(row.splitGroupID == nil && row.splitLineIndex == nil)
        #expect(try Data(contentsOf: file) == bytes)

        let deleteB = try open(base)
        try #require(deleteB.deleteSplitPayment(confirming: m[1], entireGroup: false) == nil)
        conflict(base, pair, deleteB.storedDocument, .memberDivergence)
        conflict(base, pair, base, .memberDivergence, entries: [m[1].id])
        conflict(base, deleteB.storedDocument, base, .memberDivergence, entries: [m[0].id])
        var missingHandoff = pair
        missingHandoff.entries[0].attachmentPaths = []
        let repaired = try merged(Merge.merge(baseline: base, local: base, remote: missingHandoff))
        #expect(repaired.entries == pair.entries)
        let replayed = try merged(Merge.merge(baseline: base, local: missingHandoff, remote: repaired))
        #expect(replayed.entries == pair.entries)
        var changed = base, refunded = base
        changed.entries[0].attachmentPaths = ["attachments/other.png"]
        refunded.entries.append(refund(m[0], 100))
        conflict(base, pair, changed, .attachmentDivergence)
        conflict(base, pair, refunded, .deleteVsSettlement)

        var shared = base, outside = m[0]
        outside.id = UUID()
        outside.splitGroupID = nil
        outside.splitLineIndex = nil
        shared.entries.append(outside)
        for doc in [shared, base] {
            var gone = doc
            gone.entries.removeAll { $0.isSplitGroupMember }
            let result = try merged(Merge.merge(baseline: doc, local: doc, remote: gone),
                                    orphans: doc == shared ? [] : [path])
            #expect(result.entries == gone.entries)
        }
        #expect(try Data(contentsOf: file) == bytes)
    }

    @Test func s5IndependentRefundsExcessIncomeSymmetryAndReplay() throws {
        defer { cleanup() }
        let base = fixture(), m = base.entries
        var a = base, b = base
        a.entries.append(refund(m[0], 3500))
        b.entries.append(refund(m[0], 2500))
        b.entries.append(refund(m[1], 600))
        let expectedIDs = Set((a.entries + b.entries).map(\.id))
        for (x, y) in [(a, b), (b, a)] {
            let result = try merged(Merge.merge(baseline: base, local: x, remote: y))
            #expect(Set(result.entries.map(\.id)) == expectedIDs && result.entries.count == 6)
            let store = try open(result)
            #expect(base.accounts.map { store.balanceMinor(for: $0.id) } == [500, -3400, -1000, 0, 0])
            let projection = try #require(LedgerSplitGroup.projections(matching: result.entries, in: result.entries)[groupID])
            #expect(projection.net == 4400 && projection.refunded == 6600 && projection.refundIncome == 500)
            let snapshot = try stats(result)
            #expect(snapshot.expense == projection.net && snapshot.refundIncome == projection.refundIncome)
            for original in [a, b] {
                let again = try merged(Merge.merge(baseline: base, local: result, remote: original))
                #expect(again.entries == result.entries)
            }
        }
        var collision = a
        collision.entries[3].amountMinor = 1
        conflict(base, a, collision, .settlementDivergence)
        var differentCutoff = b
        differentCutoff.accounts[0].openingBalanceDate = later
        conflict(base, a, differentCutoff, .accountDivergence(base.accounts[0].id))
    }

    @Test func s6ConcurrentAmountDiscountAccountAndOrder() {
        let base = fixture()
        let edits: [(inout [LedgerEntry], Int) -> Void] = [
            { $0[1].amountMinor += Int64($1) },
            { $0[0].discountMinor += Int64($1) },
            { $0[1].accountID = base.accounts[$1 + 2].id },
            { rows, i in rows[0].splitLineIndex = i; rows[i].splitLineIndex = 0 }
        ]
        for edit in edits {
            var a = base, b = base
            edit(&a.entries, 1)
            edit(&b.entries, 2)
            conflict(base, a, b, .memberDivergence)
        }
    }

    @Test func s7MoveVersusEditOrRefundInOriginalBook() throws {
        defer { cleanup() }
        let base = fixture(), device = try open(base)
        let target = base.books[1].id
        try #require(device.batchMoveRecords(entryIDs: Set(base.entries.map(\.id)), to: target) == nil)
        let moved = try LedgerPersistence(fileURL: device.fileURL).loadOrSeed()
        #expect(moved.entries.allSatisfy { $0.bookID == target })
        var edited = base, refunded = base
        for i in edited.entries.indices { edited.entries[i].note = "原账本修改" }
        refunded.entries.append(refund(base.entries[0], 100))
        conflict(base, moved, edited, .sharedFieldDivergence)
        conflict(base, moved, refunded, .crossBookDivergence)
        let result = try merged(Merge.merge(baseline: base, local: base, remote: moved))
        #expect(result.entries.allSatisfy { $0.bookID == target })
    }

    @Test func s8ReopenAndRestoreV3WithAttachmentAndRefunds() throws {
        defer { cleanup() }
        let base = fixture(image: true), device = try open(base)
        try #require(device.deleteSplitPayment(confirming: base.entries[0], entireGroup: false) == nil)
        let pair = try merged(Merge.merge(baseline: base, local: base, remote: device.storedDocument))
        var a = pair, b = pair
        a.entries.append(refund(pair.entries[0], 3000))
        b.entries.append(refund(pair.entries[0], 1500))
        let result = try merged(Merge.merge(baseline: pair, local: a, remote: b))
        try LedgerPersistence(fileURL: device.fileURL).save(result)
        let reopened = try LedgerStartup.openLocalStore(at: device.fileURL)
        let backup = root.appendingPathComponent("full.json"), restored = root.appendingPathComponent("restored")
        try #require(reopened.exportBackup(to: backup) == nil)
        let prepared = try LedgerBackupRestore.prepare(backup)
        #expect(prepared.preview.backupSchemaVersion == 3 && prepared.preview.ledgerSchemaVersion == 45)
        #expect(prepared.preview.attachmentCount == 1 && prepared.preview.warnings.isEmpty)
        try LedgerBackupRestore.restoreCopy(prepared, to: restored)
        let copy = try LedgerStartup.openLocalStore(at: restored.appendingPathComponent("ledger.json"))
        let originalFile = device.fileURL.deletingLastPathComponent().appendingPathComponent(path)
        #expect(try Data(contentsOf: restored.appendingPathComponent(path)) == Data(contentsOf: originalFile))
        #expect(copy.entries == reopened.entries && copy.entries.count == 4)
        #expect(Set(copy.entries.map(\.id)) == Set(result.entries.map(\.id)))
        let anchor = try #require(copy.entries.first { $0.splitLineIndex == 0 })
        #expect(anchor.id == base.entries[1].id && anchor.attachmentPaths == [path])
        #expect(copy.splitSummary(for: anchor)?.net == 1000 && copy.splitSummary(for: anchor)?.refundIncome == 500)
        #expect(base.accounts.map { copy.balanceMinor(for: $0.id) } == [0, 500, -1000, 0, 0])
        try LedgerSplitGroup.validate(copy.entries)
        try LedgerReimbursementAllocationSnapshot.validate(copy.searchDocument)
        try LedgerRecurringLedger.validate(copy.searchDocument)
        #expect(LedgerAccountValuation.validationError(in: copy.searchDocument) == nil)
    }
}
