import Foundation
import Testing
@testable import ApolloCostCore

@MainActor
@Suite("Wave 2 R06 同级组合付款")
struct Wave2R06SplitGroupTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("R06-\(UUID())")
    private let date = Date(timeIntervalSince1970: 1_770_000_000)
    private var later: Date { date.addingTimeInterval(120) }
    private func cleanup() { try? FileManager.default.removeItem(at: root) }

    private func fixture(pending: Bool = false, shared: Bool = true, third: Bool = false) throws -> LedgerStore {
        let book = LedgerBook(name: "日常"), other = LedgerBook(name: "旅行", sortOrder: 1)
        let category = LedgerCategory(bookID: book.id, name: "餐饮", kind: .expense)
        let accounts = ["现金", "卡", "备用"].enumerated().map { index, name in
            var account = LedgerAccount(name: name, openingBalanceMinor: 0, bookID: book.id, sortOrder: index)
            account.sharedAcrossBooks = shared
            return account
        }
        let url = root.appendingPathComponent(UUID().uuidString).appendingPathComponent("ledger.json")
        let store = try LedgerStartup.openLocalStore(at: url) {
            LedgerDocument(books: [book, other], accounts: accounts, categories: [category], tags: [], entries: [])
        }
        let draft = store.makeDraft(kind: .expense)
        draft.date = date
        draft.selectCategory(category)
        draft.isReimbursable = pending
        var lines = [EntrySplitDraft(accountID: accounts[0].id, amountText: "60", discountText: "5"),
                     EntrySplitDraft(accountID: accounts[1].id, amountText: "40")]
        if third { lines.append(.init(accountID: accounts[2].id, amountText: "10")) }
        try ok(draft.applySplitPayment(lines, total: third ? 11000 : 10000))
        try ok(store.save(draft))
        return store
    }

    private func ok(_ error: String?) throws { try #require(error == nil, "\(error ?? "")") }
    private func row(_ store: LedgerStore, _ index: Int) throws -> LedgerEntry {
        try #require(store.entries.first { $0.splitLineIndex == index })
    }
    private func refund(_ s: LedgerStore, _ index: Int, _ amount: String, to account: Int) throws -> LedgerEntry {
        let before = Set(s.entries.map(\.id))
        try ok(s.recordRefund(confirming: row(s, index), amountText: amount, currencyCode: "CNY",
                              accountID: s.accounts[account].id, date: later, note: "退货"))
        return try #require(s.entries.first { !before.contains($0.id) && $0.kind == .refund })
    }
    private func claim(_ s: LedgerStore, _ ids: Set<UUID>, _ amount: String, keep: Bool = false) throws -> LedgerEntry {
        let selection = try #require(s.captureReimbursementSelection(expenseIDs: ids, completed: false))
        let before = Set(s.entries.map(\.id))
        try ok(s.registerReimbursement(confirming: selection, amountText: amount, accountID: s.accounts[2].id,
                                       date: later, note: "", remainderPolicy: keep ? .keepPending : .closeRemainder))
        return try #require(s.entries.first { $0.isReimbursementReceipt && !before.contains($0.id) })
    }

    @Test func g1SeparatePostingsAndPortableBackup() throws {
        defer { cleanup() }
        let s = try fixture()
        let a = try row(s, 0), b = try row(s, 1)
        #expect(a.splitGroupID != nil && a.splitGroupID == b.splitGroupID && a.id != b.id)
        #expect(s.entries.count == 2 && s.entries.allSatisfy { $0.kind == .expense })
        #expect(s.entries.map(\.expensePaidMinor) == [5500, 4000])
        let reopened = try LedgerStartup.openLocalStore(at: s.fileURL)
        #expect(reopened.searchDocument.schemaVersion == 45)
        #expect(reopened.splitSummary(for: a)?.paid == 9500)
        #expect(reopened.balanceMinor(for: s.accounts[0].id) == -5500)
        #expect(reopened.balanceMinor(for: s.accounts[1].id) == -4000)
        let excel = root.appendingPathComponent("分户.xlsx")
        try ok(reopened.exportExcel(to: excel))
        let xml = try LedgerZipArchive.readEntry(named: "xl/worksheets/sheet1.xml", from: Data(contentsOf: excel), maxBytes: 50000)
        let sheet = String(decoding: xml, as: UTF8.self)
        #expect(sheet.components(separatedBy: "<row").count == 4)
        #expect(sheet.contains(a.id.uuidString) && sheet.contains(b.id.uuidString))
        let backup = root.appendingPathComponent("backup.json"), restored = root.appendingPathComponent("copy")
        try ok(reopened.exportBackup(to: backup))
        let prepared = try LedgerBackupRestore.prepare(backup)
        #expect(prepared.preview.backupSchemaVersion == 3 && prepared.preview.warnings.isEmpty)
        try LedgerBackupRestore.restoreCopy(prepared, to: restored)
        let copy = try LedgerStartup.openLocalStore(at: restored.appendingPathComponent("ledger.json"))
        #expect(copy.entries == reopened.entries)
        #expect(copy.balanceMinor(for: s.accounts[1].id) == -4000)
    }

    @Test func g2RefundsReversalAndRepricing() throws {
        defer { cleanup() }
        let s = try fixture()
        let a = try row(s, 0), b = try row(s, 1)
        let first = try refund(s, 0, "10", to: 0)
        let second = try refund(s, 0, "5", to: 2)
        let third = try refund(s, 1, "3", to: 1)
        #expect(first.sourceExpenseID == a.id && second.sourceExpenseID == a.id && third.sourceExpenseID == b.id)
        #expect(s.splitSummary(for: a)?.net == 7700)
        #expect(s.budgetSpentMinor(for: date) == 7700)
        s.pendingDeleteID = second.id
        s.deletePendingEntry()
        #expect(s.splitSummary(for: a)?.net == 8200)
        #expect(s.balanceMinor(for: s.accounts[2].id) == 0)
        let draft = s.makeDraft(kind: .expense, editing: b.id)
        var lines = draft.splitLines
        lines[0].amountText = "12"
        try ok(draft.applySplitPayment(lines, total: 5200))
        #expect(s.splitPaymentImpact(lines)?.contains(Money.display(300)) == true)
        #expect(s.splitSummary(for: a)?.net == 8200)
        try ok(s.save(draft))
        let snapshot = try #require(LedgerStatisticsEngine.snapshot(document: s.searchDocument, scope: .init(),
            period: LedgerStatisticsPeriod.range(start: date, end: later), groupsParents: false))
        #expect(snapshot.expense == 3700 && snapshot.refundIncome == 300)
        #expect(snapshot.expenseCategories.map(\.amount) == [3700])
        #expect(s.budgetSpentMinor(for: date) == 3700)
        #expect(s.receiptSummary(for: date).expenseMinor == 3700)
        #expect(s.receiptSummary(for: date).incomeMinor == 300)
        #expect(s.splitSummary(for: a)?.net == 3700)
        #expect(s.splitSummary(for: a)?.refunded == 1300)
        #expect(s.splitSummary(for: a)?.refundIncome == 300)
    }

    @Test func g3IndependentPendingAndRepeatedReceipts() throws {
        defer { cleanup() }
        let s = try fixture()
        let a = try row(s, 0), b = try row(s, 1)
        try ok(s.setPendingReimbursement(true, confirming: a, expectedRemainingMinor: 5500))
        let first = try claim(s, [a.id], "20", keep: true)
        #expect(first.sourceExpenseID == a.id && first.reimbursementAllocations == nil)
        #expect(try row(s, 0).amountMinor == 6000)
        #expect(try row(s, 1) == b)
        #expect(s.remainingReimbursementMinor(for: a.id) == 3500)
        let second = try claim(s, [a.id], "35")
        s.pendingDeleteID = first.id
        s.deletePendingEntry()
        #expect(s.entries.contains(first) && s.entries.contains(second))
        try ok(s.cancelReplicaReimbursement(expenseIDs: [a.id]))
        #expect(s.remainingReimbursementMinor(for: a.id) == 3500 && s.entries.contains(first))
        let stale = try #require(s.captureReimbursementSelection(expenseIDs: [a.id], completed: false))
        _ = try refund(s, 0, "1", to: 1)
        let bytes = try Data(contentsOf: s.fileURL)
        #expect(s.registerReimbursement(confirming: stale, amountText: "1", accountID: a.accountID,
            date: later, note: "", remainderPolicy: .keepPending) != nil)
        #expect(try Data(contentsOf: s.fileURL) == bytes)
        let edit = s.makeDraft(kind: .expense, editing: a.id)
        var lines = edit.splitLines
        lines[0].amountText = "15"
        try ok(edit.applySplitPayment(lines, total: 5500))
        #expect(s.splitPaymentImpact(lines)?.contains(Money.display(1100)) == true)
        #expect(s.save(edit) != nil)
        #expect(try Data(contentsOf: s.fileURL) == bytes)
        let preview = try #require(s.expenseEditPreview(edit))
        try ok(s.save(edit, confirming: preview))
        #expect(s.entries.first { $0.reimbursementAdjustmentReceiptID == first.id }?.amountMinor == 1100)
        #expect(s.balanceMinor(for: s.accounts[2].id) == 2000)
    }

    @Test func g3MixedSourcesUseFrozenBatchPolicy() throws {
        defer { cleanup() }
        for policy in [BatchReimbursementAllocationPolicy(), .init(mode: .proportional)] {
            let s = try fixture(pending: true)
            let draft = s.makeDraft(kind: .expense)
            draft.date = date.addingTimeInterval(-1)
            draft.amountText = "5"; draft.isReimbursable = true; draft.selectCategory(s.categories[0])
            try ok(s.save(draft))
            let plain = try #require(s.entries.first { !$0.isSplitGroupMember })
            let sources = Set(s.entries.map(\.id))
            try ok(s.updateBatchReimbursementAllocationPolicy(policy))
            let receipt = try claim(s, sources, "50")
            #expect(receipt.claimSourceIDs == sources && receipt.reimbursementAllocationSnapshot?.policy == policy)
            #expect(receipt.claimAmount(for: plain.id) == (policy.mode == .fifo ? 500 : 250))
            #expect(receipt.reimbursementAllocations?.values.reduce(0, +) == 5000)
            #expect(s.entries.filter(\.isReimbursementAdjustment).map(\.amountMinor) == [5000])
            let bytes = try Data(contentsOf: s.fileURL)
            let id = try row(s, 0).id
            #expect(s.batchMoveRecords(entryIDs: [id], to: s.books[1].id)?.contains("整组") == true)
            #expect(s.batchMoveRecords(entryIDs: sources.subtracting([plain.id]), to: s.books[1].id)?.contains("跨组") == true)
            #expect(try Data(contentsOf: s.fileURL) == bytes)
            try ok(s.cancelReplicaReimbursement(expenseIDs: sources))
            #expect(s.entries.count == 3 && s.entries.allSatisfy { $0.reimbursementStatus == .pending })
        }
    }

    @Test func g4EditAndValidateBothDirections() throws {
        defer { cleanup() }
        let s = try fixture()
        let a = try row(s, 0), b = try row(s, 1)
        let draft = s.makeDraft(kind: .expense, editing: b.id)
        draft.note = "聚餐"; draft.excludeFromBudget = true
        draft.date = date.addingTimeInterval(-100)
        try ok(draft.applySplitPayment(draft.splitLines.reversed(), total: 10000))
        try ok(s.save(draft))
        #expect(try row(s, 0).id == b.id)
        #expect(try row(s, 1).id == a.id)
        #expect(s.entries.allSatisfy { $0.note == "聚餐" && $0.date == draft.date && $0.excludeFromBudget })
        let wrong = s.makeDraft(kind: .expense, editing: a.id)
        wrong.discountAccountID = b.accountID
        #expect(s.save(wrong) != nil)
        let bad: [(inout [LedgerEntry]) -> Void] = [
            { $0.removeLast() }, { $0[0].splitLineIndex = 2 }, { $0[0].splitLineIndex = nil },
            { $0[1].splitGroupID = nil }, { $0[0].accountID = a.accountID },
            { $0[1].note = "不同" }, { $0[1].tagIDs = [UUID()] }, { $0[1].attachmentPaths = ["image"] },
            { $0[0].discountMinor = 1; $0[0].discountAccountID = b.accountID },
            { $0[1].discountAccountID = b.accountID }, { $0[1].amountMinor = 0 },
            { $0[0].kind = .income }, { $0[0].currencyCode = "USD" }, { $0[0].recurringPlanID = UUID() },
            { $0.append(LedgerEntry(date: later, kind: .refund, amountMinor: 1, sourceExpenseID: a.id,
                                    category: "退款", note: "", bookID: s.books[1].id)) },
            { $0[1].installmentPlanID = UUID() }, { $0[0].sourceExpenseID = a.splitGroupID }
        ]
        let bytes = try Data(contentsOf: s.fileURL)
        for mutate in bad {
            var doc = s.searchDocument
            mutate(&doc.entries)
            #expect(throws: DecodingError.self) { try LedgerPersistence(fileURL: s.fileURL).save(doc) }
            let encoded = try JSONEncoder().encode(doc)
            #expect(throws: DecodingError.self) { try JSONDecoder().decode(LedgerDocument.self, from: encoded) }
        }
        #expect(try Data(contentsOf: s.fileURL) == bytes)
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(a)) as? [String: Any])
        #expect(object["splitLines"] == nil)
        object["splitLines"] = [["amountMinor": 1]]
        let old = try JSONSerialization.data(withJSONObject: object)
        do {
            _ = try JSONDecoder().decode(LedgerEntry.self, from: old)
            Issue.record("旧分行未被拒读")
        } catch DecodingError.dataCorrupted { }
        _ = try refund(s, 1, "1", to: 0)
        let invalid = s.makeDraft(kind: .expense, editing: b.id)
        invalid.date = later.addingTimeInterval(1)
        #expect(s.save(invalid) != nil)
        invalid.date = date
        try ok(invalid.applySplitPayment([invalid.splitLines[0]], total: 4000))
        #expect(s.save(invalid) != nil)
        let one = s.makeDraft(kind: .expense, editing: b.id)
        try ok(one.applySplitPayment([one.splitLines[1]], total: 6000))
        try ok(s.save(one))
        #expect(s.entries.first { $0.id == a.id }?.isSplitGroupMember == false)
        #expect(!s.entries.contains { $0.id == b.id })
    }

    @Test func g4ChangeAccountAndInsertWithoutBreakingReferences() throws {
        defer { cleanup() }
        let s = try fixture()
        let a = try row(s, 0), b = try row(s, 1)
        let refund = try refund(s, 0, "5", to: 1)
        let draft = s.makeDraft(kind: .expense, editing: b.id)
        var lines = draft.splitLines
        lines[0].accountID = s.accounts[2].id
        lines.insert(.init(accountID: a.accountID, amountText: "10"), at: 1)
        try ok(draft.applySplitPayment(lines, total: 11000))
        try ok(s.save(draft))
        let updated = try row(s, 0), inserted = try row(s, 1)
        #expect(updated.id == a.id && updated.discountAccountID == s.accounts[2].id)
        #expect(inserted.id != a.id && inserted.id != b.id && inserted.splitGroupID == a.splitGroupID)
        #expect(try row(s, 2).id == b.id)
        #expect(s.entries.contains(refund) && s.refundedMinor(for: updated.id) == 500)
        #expect(s.balanceMinor(for: s.accounts[0].id) == -1000)
        #expect(s.balanceMinor(for: s.accounts[2].id) == -5500)
        let remaining = s.makeDraft(kind: .expense, editing: updated.id)
        remaining.removeSplitLine(inserted.id)
        remaining.removeSplitLine(b.id)
        try ok(remaining.applySplitPayment(remaining.splitLines, total: 6000))
        try ok(s.save(remaining))
        #expect(s.entries.count == 2 && s.entries.first { $0.id == a.id }?.isSplitGroupMember == false)
        #expect(s.entries.contains(refund))
    }

    @Test func g5MoveCompleteClosureOrReject() throws {
        defer { cleanup() }
        for shared in [false, true] {
            let s = try fixture(pending: true, shared: shared)
            let a = try row(s, 0), b = try row(s, 1)
            _ = try refund(s, 0, "5", to: 1)
            _ = try claim(s, [a.id], "10", keep: true)
            _ = try claim(s, [a.id, b.id], "60")
            let before = Set(s.entries.map(\.id))
            #expect(before.count == 6)
            let bytes = try Data(contentsOf: s.fileURL)
            let current = try row(s, 0)
            #expect(s.deleteSplitPayment(confirming: current, entireGroup: false) != nil)
            #expect(s.deleteSplitPayment(confirming: current, entireGroup: true) != nil)
            let target = s.books[1].id
            let error = s.batchMoveRecords(entryIDs: [a.id, b.id], to: target)
            if shared {
                try ok(error)
                let moved = try LedgerPersistence(fileURL: s.fileURL).loadOrSeed()
                #expect(Set(moved.entries.map(\.id)) == before && moved.entries.allSatisfy { $0.bookID == target })
                #expect(s.balanceMinor(for: s.accounts[2].id) == 7000)
            } else {
                #expect(error?.contains("私有账户") == true)
                #expect(try Data(contentsOf: s.fileURL) == bytes)
            }
        }
    }

    @Test func g5TransferImagesAndCollectOnlyFinalReference() throws {
        defer { cleanup() }
        for whole in [false, true] {
            let s = try fixture(third: true)
            let folder = s.fileURL.deletingLastPathComponent()
            let path = "attachments/\(UUID()).png"
            let file = folder.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([1, 2, 3]).write(to: file)
            var doc = s.searchDocument
            doc.entries[0].attachmentPaths = [path]
            var independent = doc.entries[0]
            independent.id = UUID(); independent.splitGroupID = nil; independent.splitLineIndex = nil
            if whole { doc.entries.append(independent) }
            try LedgerPersistence(fileURL: s.fileURL).save(doc)
            let opened = try LedgerStartup.openLocalStore(at: s.fileURL)
            let last = try row(opened, 2)
            try ok(opened.deleteSplitPayment(confirming: row(opened, 0), entireGroup: whole))
            #expect(FileManager.default.fileExists(atPath: file.path))
            if !whole {
                #expect(try row(opened, 0).attachmentPaths == [path])
                #expect(try row(opened, 1).id == last.id)
                try ok(opened.deleteSplitPayment(confirming: row(opened, 0), entireGroup: false))
            }
            let survivor = try #require(opened.entries.first)
            #expect(opened.entries.count == 1 && survivor.id == (whole ? independent.id : last.id))
            #expect(survivor.splitGroupID == nil && survivor.splitLineIndex == nil && survivor.attachmentPaths == [path])
            opened.pendingDeleteID = survivor.id
            opened.deletePendingEntry()
            #expect(!FileManager.default.fileExists(atPath: file.path))
        }
    }

    @Test func g6SearchTemplateAndPartialBatch() throws {
        defer { cleanup() }
        let s = try fixture()
        let a = try row(s, 0), b = try row(s, 1)
        let id = try #require(a.splitGroupID)
        let group = try #require(LedgerSplitGroup.projections(matching: s.overviewEntries, in: s.entries)[id])
        #expect(group.net == 9500 && group.net == group.members.reduce(0) { $0 + $1.expensePaidMinor })
        let doc = s.searchDocument
        let matches = LedgerSearchEngine.filter(doc, using: .init(accountIDs: [s.accounts[0].id]), asOf: later)
        let hit = try #require(LedgerSplitGroup.projections(matching: matches, in: doc.entries)[id])
        #expect(hit.hitLabel.contains("1/2") && hit.members == [a] && hit.net == 5500)
        #expect(LedgerSearchEngine.summary(matches, document: doc)?.expense == 5500)
        var hidden = doc
        hidden.accounts[1].isHidden = true
        for query in ["100", "95"] {
            #expect(LedgerSearchEngine.filter(doc, using: .init(query: query), asOf: later).count == 2)
            #expect(LedgerSearchEngine.filter(hidden, using: .init(query: query), asOf: later).isEmpty)
        }
        #expect(LedgerSearchEngine.filter(hidden, using: .init(), asOf: later) == [a])
        let bytes = try Data(contentsOf: s.fileURL)
        #expect(s.batchUpdateNotes(entryIDs: [b.id], note: "漏选")?.contains("整组") == true)
        #expect(s.batchUpdateAccount(entryIDs: [a.id, b.id], accountID: s.accounts[2].id) != nil)
        #expect(s.batchUpdateCurrency(entryIDs: [a.id, b.id], currencyCode: "USD", rate: "7") != nil)
        #expect(try Data(contentsOf: s.fileURL) == bytes)
        try ok(s.batchUpdateNotes(entryIDs: [a.id, b.id], note: "同步"))
        _ = try refund(s, 0, "5", to: 2)
        try ok(s.saveRecordTemplate(entryID: b.id, name: "组合模板"))
        let template = try #require(s.currentBookTemplates.first)
        #expect(template.splitLines.count == 2 && !template.entry.isSplitGroupMember)
        let draft = try #require(s.makeDraftFromTemplate(template.id))
        try ok(s.save(draft))
        let copy = s.entries.filter { $0.isSplitGroupMember && $0.splitGroupID != id }
        #expect(copy.count == 2 && Set(copy.compactMap(\.splitGroupID)).count == 1)
        #expect(Set(copy.map(\.id)).isDisjoint(with: [a.id, b.id]))
        #expect(copy.allSatisfy { s.refundedMinor(for: $0.id) == 0 && $0.reimbursementBatchID == nil })
    }
}
