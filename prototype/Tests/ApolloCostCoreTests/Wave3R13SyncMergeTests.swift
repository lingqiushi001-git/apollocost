import Foundation
import Testing
@testable import ApolloCostCore

@MainActor
@Suite("Wave 3A R13 双端离线合并")
struct Wave3R13SyncMergeTests {
    private typealias Merge = LedgerRecurringSyncMerge
    private typealias Domain = LedgerRecurringDomain
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("R13-merge-\(UUID())")
    private func url(_ label: String) -> URL { root.appendingPathComponent("\(label)/ledger.json") }
    private func cleanup() { try? FileManager.default.removeItem(at: root) }
    private func date(_ day: String, _ time: String = "09:00") -> Date {
        ISO8601DateFormatter().date(from: "\(day)T\(time):00+08:00")!
    }
    private var start: Date { date("2026-11-01", "00:00") }
    private var nov: Date { date("2026-11-01") }
    private var dec: Date { date("2026-12-01") }
    private var jan: Date { date("2027-01-01") }
    private func saved(_ error: String?, sourceLocation: SourceLocation = #_sourceLocation) throws {
        try #require(error == nil, Comment(rawValue: error ?? ""), sourceLocation: sourceLocation)
    }

    private func baseline(books count: Int = 1, opening: Date = .distantPast,
                          foreign: Bool = false, transfer: Bool = false) throws -> (LedgerDocument, [LedgerRecurringPlanDraft]) {
        let books = (0..<count).map { LedgerBook(name: "合成账本\($0)", createdAt: start, sortOrder: $0) }
        let accounts = books.flatMap { book in
            (0..<(transfer ? 4 : 1)).map { i in
                LedgerAccount(name: "现金\(i)", openingBalanceMinor: 50_000, bookID: book.id, openingBalanceDate: opening)
            }
        }
        let categories = books.map { LedgerCategory(bookID: $0.id, name: "订阅", kind: .expense) }
        let seed = try LedgerStartup.openLocalStore(at: url("seed-\(UUID())")) {
            LedgerDocument(schemaVersion: 45, books: books, accounts: accounts, categories: categories, tags: [], entries: [])
        }
        var drafts: [LedgerRecurringPlanDraft] = []
        for (i, book) in books.enumerated() {
            seed.selectBook(book.id)
            let ids = accounts.filter { $0.bookID == book.id }.map(\.id)
            var draft = LedgerRecurringPlanDraft(bookID: book.id, name: "订阅", kind: transfer ? .transfer : .expense,
                accountID: transfer ? nil : ids[0], categoryID: transfer ? nil : categories[i].id,
                amountMinor: foreign ? 700 : Int64(100 * (i + 1)), startAt: start, totalOccurrences: 4,
                timeZoneIdentifier: "Asia/Shanghai", rule: .monthly(everyMonths: 1, monthDays: [1], includesLastDay: false))
            if foreign { draft.foreignAmount = .init(currencyCode: "USD", originalMinor: 100, exchangeRate: "7.00") }
            if transfer {
                draft.transfer = .init(fromAccountID: ids[0], toAccountID: ids[1], feeMinor: 5, feeAccountID: ids[2],
                                       discountMinor: 3, discountAccountID: ids[3])
            }
            try saved(seed.createRecurringPlan(draft, now: start))
            drafts.append(draft)
        }
        return (seed.storedDocument, drafts)
    }

    private func device(_ document: LedgerDocument, _ label: String = UUID().uuidString) throws -> LedgerStore {
        let store = try LedgerStartup.openLocalStore(at: url(label)) { document }
        for book in document.books {
            store.selectBook(book.id)
            try saved(store.setAutomaticRecurringExecution(true, bookID: book.id))
        }
        return store
    }

    private func merged(_ result: LedgerRecurringSyncMergeResult) throws -> (LedgerDocument, [LedgerRecurringSyncMergeAudit]) {
        switch result {
        case let .merged(doc, audits):
            try LedgerRecurringLedger.validate(doc)
            #expect(LedgerAccountValuation.validationError(in: doc) == nil)
            #expect(doc.schemaVersion == 45)
            #expect(Set(doc.entries.map(\.id)).count == doc.entries.count)
            return (doc, audits)
        case let .conflict(issues, _, _):
            throw LedgerRecurringDomainError.invalid("意外合并冲突 \(issues)")
        }
    }

    private func conflict(_ a: LedgerDocument, _ b: LedgerDocument, _ reason: LedgerRecurringSyncConflict.Reason,
                          tombstones: Set<UUID> = [], calendar: Calendar? = nil,
                          sourceLocation: SourceLocation = #_sourceLocation) throws {
        let result = try Merge.merge(local: a, remote: b, deletedPlanTombstones: tombstones, calendar: calendar)
        guard case let .conflict(issues, left, right) = result else {
            Issue.record("冲突未隔离 \(reason)", sourceLocation: sourceLocation)
            return
        }
        #expect(issues.first?.reason == reason, sourceLocation: sourceLocation)
        #expect(left == a && right == b, sourceLocation: sourceLocation)
        try LedgerRecurringLedger.validate(left)
        try LedgerRecurringLedger.validate(right)
    }

    @Test func m1SymmetricOfflineDeduplicationAuditAndReopen() throws {
        defer { cleanup() }
        let (base, _) = try baseline()
        let a = try device(base, "A"), b = try device(base, "B")
        let later = dec.addingTimeInterval(300)
        #expect(a.runDueRecurringPlans(now: dec) == 2)
        #expect(b.runDueRecurringPlans(now: later) == 2)
        let (doc, audits) = try merged(Merge.merge(local: a.storedDocument, remote: b.storedDocument))
        let plan = try #require(doc.recurringPlans?.first)
        #expect(plan.completedCount == 2 && doc.entries.count == 2 && plan.updatedAt == later)
        #expect(plan.occurrences.map(\.scheduledDayKey) == ["20261101", "20261201"])
        #expect(a.entries.map(\.id) == b.entries.map(\.id))
        for (occ, entry) in zip(plan.occurrences, doc.entries) {
            #expect(occ.id == Domain.identity(planID: plan.id, dayKey: occ.scheduledDayKey))
            #expect(entry.id == Domain.identity(planID: plan.id, dayKey: occ.scheduledDayKey, entry: true))
            #expect(occ.id.uuid.6 >> 4 == 8 && entry.id.uuid.6 >> 4 == 8)
            #expect(occ.entryID == entry.id && entry.createdAt == dec && entry.updatedAt == dec)
        }
        #expect(audits.count == 2 && audits.allSatisfy {
            $0.localPostedAt == dec && $0.remotePostedAt == later && $0.chosenPostedAt == dec && $0.source == .local
        })
        _ = try device(doc, "merged")
        let reopened = try LedgerStartup.openLocalStore(at: url("merged"))
        try LedgerRecurringLedger.validate(reopened.storedDocument)
        #expect(reopened.storedDocument == doc)
        #expect(reopened.balanceMinor(for: base.accounts[0].id) == 49_800)
        #expect(reopened.runDueRecurringPlans(now: later) == 0)
    }

    @Test func m2AsymmetricProgressCommutativeAndIdempotent() throws {
        defer { cleanup() }
        let (base, _) = try baseline()
        let a = try device(base), b = try device(base)
        #expect(a.runDueRecurringPlans(now: dec) == 2)
        #expect(b.runDueRecurringPlans(now: jan) == 3)
        let (ab, audits) = try merged(Merge.merge(local: a.storedDocument, remote: b.storedDocument))
        let (ba, _) = try merged(Merge.merge(local: b.storedDocument, remote: a.storedDocument))
        #expect(ab == ba && ab.entries.count == 3)
        #expect(audits.last?.localPostedAt == nil && audits.last?.source == .remote)
        let plan = try #require(ab.recurringPlans?.first)
        #expect(plan.completedCount == 3 && plan.nextDueAt == date("2027-02-01", "00:00"))
        #expect(plan.pendingOccurrenceID == Domain.identity(planID: plan.id, dayKey: "20270201"))
        #expect(plan.occurrences.map(\.sequence) == [1, 2, 3])
        for doc in [ab, ba] {
            let store = try device(doc)
            #expect(store.balanceMinor(for: base.accounts[0].id) == 49_700)
        }
        for peer in [a.storedDocument, b.storedDocument, ab] {
            let (again, _) = try merged(Merge.merge(local: ab, remote: peer))
            #expect(again == ab)
        }
    }

    @Test func m3AuthorizedBooksScopedMergeAndV3BackupRestore() throws {
        defer { cleanup() }
        let (base, drafts) = try baseline(books: 2)
        let a = try device(base), b = try device(base)
        #expect(a.runDueRecurringPlans(now: dec) == 4)
        #expect(b.runDueRecurringPlans(now: jan) == 6)
        let (partial, _) = try merged(Merge.merge(local: a.storedDocument, remote: b.storedDocument, planIDs: [drafts[0].id]))
        #expect(partial.recurringPlans?.map(\.completedCount) == [3, 2])
        #expect(partial.entries.filter { $0.bookID == drafts[1].bookID } == a.storedDocument.entries.filter { $0.bookID == drafts[1].bookID })
        let (doc, _) = try merged(Merge.merge(local: a.storedDocument, remote: b.storedDocument))
        let store = try device(doc)
        #expect(doc.entries.count == 6 && doc.recurringPlans?.map(\.completedCount) == [3, 3])
        for d in drafts {
            let rows = doc.entries.filter { $0.bookID == d.bookID }
            #expect(rows.count == 3 && rows.allSatisfy { $0.accountID == d.accountID && $0.recurringPlanID == d.id })
            #expect(store.balanceMinor(for: d.accountID!, in: d.bookID) == 50_000 - 3 * d.amountMinor)
        }
        let backup = root.appendingPathComponent("complete.json")
        try saved(store.exportBackup(to: backup))
        #expect(try LedgerBackupInspector.read(backup).schemaVersion == 3)
        let copy = root.appendingPathComponent("restored")
        try LedgerBackupRestore.restoreCopy(from: backup, to: copy)
        let restored = try LedgerStartup.openLocalStore(at: url("restored"))
        try LedgerRecurringLedger.validate(restored.storedDocument)
        #expect(LedgerAccountValuation.validationError(in: restored.storedDocument) == nil)
        #expect(restored.storedDocument == doc)
        #expect(restored.runDueRecurringPlans(now: date("2027-02-01")) == 0)
    }

    private func skip(_ store: LedgerStore, _ id: UUID, through time: Date) throws {
        try saved(store.setRecurringPlanPaused(id, paused: true, now: start))
        try saved(store.setRecurringPlanPaused(id, paused: false, now: time, mode: .skipToNextFuture))
    }

    @Test func m4InterleavedMonotoneChainAndIrreconcilableOrder() throws {
        defer { cleanup() }
        let (base, drafts) = try baseline()
        let a = try device(base), b = try device(base)
        let times = [nov, dec, jan]
        for (i, time) in times.enumerated() {
            #expect(a.runDueRecurringPlans(now: time.addingTimeInterval(i == 1 ? 300 : 0)) == 1)
            #expect(b.runDueRecurringPlans(now: time.addingTimeInterval(i == 0 ? 300 : 0)) == 1)
        }
        let (doc, audits) = try merged(Merge.merge(local: a.storedDocument, remote: b.storedDocument))
        let plan = try #require(doc.recurringPlans?.first)
        try Domain.validateGraph([plan], context: LedgerRecurringLedger.context(in: doc))
        #expect(plan.occurrences.map(\.postedAt) == times)
        #expect(doc.entries.map(\.createdAt) == times && doc.entries.map(\.updatedAt) == times)
        #expect(audits.map(\.source) == [.local, .remote, .both])
        #expect(audits.map(\.localPostedAt) == a.entries.map(\.createdAt))
        #expect(audits.map(\.remotePostedAt) == b.entries.map(\.createdAt))

        // Both histories are valid. The only November candidate was posted
        // after the only December candidate on the device that skipped November.
        let c = try device(base), d = try device(base)
        let id = drafts[0].id
        try skip(c, id, through: nov)
        #expect(c.runDueRecurringPlans(now: dec) == 1)
        let token = try #require(d.currentRecurringPlans.first?.pendingOccurrenceID)
        try saved(d.postRecurringOccurrence(planID: id, capturedOccurrenceID: token, now: dec.addingTimeInterval(60)))
        try conflict(c.storedDocument, d.storedDocument, .nonMonotonic)
        var forged = doc
        forged.recurringPlans?[0].occurrences[0].postedAt = jan
        forged.entries[0].createdAt = jan
        forged.entries[0].updatedAt = jan
        #expect(throws: (any Error).self) { try Merge.merge(local: doc, remote: forged) }
        #expect(throws: (any Error).self) { try Merge.merge(local: forged, remote: doc) }
    }

    @Test func m5ForeignExecutionRateConflictKeepsBothCandidates() throws {
        defer { cleanup() }
        let (base, _) = try baseline(foreign: true)
        let a = try device(base, "A"), b = try device(base, "B")
        try saved(b.setCustomRate("8.00", for: "USD"))
        #expect(a.runDueRecurringPlans(now: nov) == 1)
        #expect(b.runDueRecurringPlans(now: nov) == 1)
        #expect(a.entries[0].amountMinor == 700 && b.entries[0].amountMinor == 800)
        #expect(a.entries[0].exchangeRate == "7.00" && b.entries[0].exchangeRate == "8.00")
        #expect(a.entries[0].id == b.entries[0].id)
        let before = try ["A", "B"].map { try Data(contentsOf: url($0)) }
        try conflict(a.storedDocument, b.storedDocument, .exchangeRate)
        let after = try ["A", "B"].map { try Data(contentsOf: url($0)) }
        #expect(before == after)
        #expect(a.entries.count == 1 && b.entries.count == 1)
        var differentRow = a.storedDocument
        differentRow.entries[0].category = "另一分类快照"
        try conflict(a.storedDocument, differentRow, .entryContent)
        var native = a.storedDocument
        native.accounts[0].currencyCode = "USD"
        native.accounts[0].openingCurrencyCode = "USD"
        native.accounts[0].assetValuationRate = "7.00"
        try conflict(a.storedDocument, native, .accountCurrency(accountID: native.accounts[0].id))
        var invalid = a.storedDocument
        invalid.accounts[0].openingCurrencyCode = "INVALID"
        let error = try #require(LedgerAccountValuation.validationError(in: invalid))
        try conflict(invalid, a.storedDocument, .invalidValuation(error))
    }

    @Test func m6PlanRevisionAndIndependentDefinitionDivergence() throws {
        defer { cleanup() }
        let (base, drafts) = try baseline(books: 2)
        let a = try device(base), b = try device(base)
        // Leave one plan mergeable before the conflicting plan in UUID order.
        var edit = try #require(drafts.max { $0.id.uuidString < $1.id.uuidString })
        a.selectBook(edit.bookID)
        edit.note = "修改计划"
        try saved(a.updateRecurringPlan(edit, now: nov))
        #expect(a.runDueRecurringPlans(now: nov) == 2)
        #expect(b.runDueRecurringPlans(now: dec) == 4)
        #expect(a.currentRecurringPlans.first?.semanticRevision == 1)
        #expect(b.storedDocument.recurringPlans?.allSatisfy { $0.semanticRevision == 0 } == true)
        try conflict(a.storedDocument, b.storedDocument, .semanticRevision)
        var sameRevision = b.storedDocument
        let index = try #require(sameRevision.recurringPlans?.firstIndex { $0.id == edit.id })
        sameRevision.recurringPlans?[index].semanticRevision = 1
        try conflict(a.storedDocument, sameRevision, .planDefinition)
    }

    @Test func m7SkippedMonthsVersusOfflinePostingsAndSharedResume() throws {
        defer { cleanup() }
        let (base, drafts) = try baseline()
        let a = try device(base), b = try device(base)
        try skip(a, drafts[0].id, through: dec)
        #expect(a.currentRecurringPlans.first?.skippedPeriods?.first?.skippedCount == 2)
        #expect(b.runDueRecurringPlans(now: dec) == 2)
        try conflict(a.storedDocument, b.storedDocument, .skippedPeriods)
        let c = try device(a.storedDocument)
        #expect(c.runDueRecurringPlans(now: jan) == 1)
        let (doc, _) = try merged(Merge.merge(local: a.storedDocument, remote: c.storedDocument))
        let plan = try #require(doc.recurringPlans?.first)
        #expect(plan.completedCount == 1 && plan.consumedCount == 3 && plan.updatedAt == jan)
        #expect(plan.nextDueAt == date("2027-02-01", "00:00"))
        #expect(plan.pendingOccurrenceID == Domain.identity(planID: plan.id, dayKey: "20270201"))
        #expect(plan.skippedPeriods == a.currentRecurringPlans.first?.skippedPeriods)
        let (skipped, _) = try merged(Merge.merge(local: a.storedDocument, remote: a.storedDocument))
        #expect(skipped == a.storedDocument)
        #expect(c.runDueRecurringPlans(now: date("2027-02-01")) == 1)
        let (finished, _) = try merged(Merge.merge(local: doc, remote: c.storedDocument))
        let exhausted = try #require(finished.recurringPlans?.first)
        #expect(exhausted.consumedCount == 4 && exhausted.completedCount == 2)
        #expect(exhausted.nextDueAt == nil && exhausted.pendingOccurrenceID == nil)
    }

    @Test func m8SameDayOpeningCutoffAndAllTransferRoles() throws {
        defer { cleanup() }
        let cutoff = date("2026-11-01", "10:00")
        let cal = try Domain.calendar(timeZoneIdentifier: "Asia/Shanghai")
        let (base, _) = try baseline(opening: cutoff)
        let a = try device(base), b = try device(base)
        #expect(a.runDueRecurringPlans(now: nov) == 1)
        #expect(b.runDueRecurringPlans(now: date("2026-11-01", "11:00")) == 1)
        let account = base.accounts[0]
        #expect(a.assetDisplayActualBalance(account, in: a.storedDocument, asOf: nil, calendar: cal) == 50_000)
        #expect(b.assetDisplayActualBalance(account, in: b.storedDocument, asOf: nil, calendar: cal) == 49_900)
        try conflict(a.storedDocument, b.storedDocument, .openingCutoff(accountID: account.id))
        try conflict(b.storedDocument, a.storedDocument, .openingCutoff(accountID: account.id), calendar: cal)

        let (transfer, _) = try baseline(transfer: true)
        let early = try device(transfer), exact = try device(transfer)
        #expect(early.runDueRecurringPlans(now: nov) == 1)
        #expect(exact.runDueRecurringPlans(now: cutoff) == 1)
        for index in transfer.accounts.indices {
            var left = early.storedDocument, right = exact.storedDocument
            left.accounts[index].openingBalanceDate = cutoff
            right.accounts[index].openingBalanceDate = cutoff
            try conflict(left, right, .openingCutoff(accountID: transfer.accounts[index].id))
        }
    }

    @Test func m9DeletionTombstoneBlocksReplayAndKeepsDetachedHistory() throws {
        defer { cleanup() }
        let (base, drafts) = try baseline()
        let id = drafts[0].id
        let a = try device(base), b = try device(base)
        try saved(a.deleteRecurringPlan(id))
        for (left, right) in [(a.storedDocument, base), (base, a.storedDocument), (base, base)] {
            let (doc, audits) = try merged(Merge.merge(local: left, remote: right, deletedPlanTombstones: [id]))
            #expect(doc.recurringPlans?.isEmpty == true && doc.entries.isEmpty && audits.isEmpty)
        }
        #expect(b.runDueRecurringPlans(now: nov) == 1)
        try conflict(a.storedDocument, b.storedDocument, .deletedPlanReplay, tombstones: [id])
        try conflict(b.storedDocument, a.storedDocument, .deletedPlanReplay)
        #expect(a.entries.isEmpty && b.entries.count == 1)

        let deleted = try device(b.storedDocument)
        try saved(deleted.deleteRecurringPlan(id))
        let (kept, _) = try merged(Merge.merge(local: b.storedDocument, remote: deleted.storedDocument,
                                              deletedPlanTombstones: [id]))
        #expect(kept == deleted.storedDocument && kept.entries.count == 1)
        #expect(!kept.entries[0].isRecurringOwned && kept.entries[0].id == b.entries[0].id)
        #expect(b.runDueRecurringPlans(now: dec) == 1)
        try conflict(kept, b.storedDocument, .deletedPlanReplay, tombstones: [id])
    }
}
