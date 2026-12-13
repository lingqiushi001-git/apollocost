import Foundation
import CryptoKit
import Testing
@testable import ApolloCostCore

@MainActor
@Suite("Wave 2 R12 导入决策及撤销")
struct Wave2R12ImportTests {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("R12-\(UUID())")
    var url: URL { root.appendingPathComponent("ledger.json") }
    let csv = "日期,类型,金额,一级分类,二级分类,账户1,账户2,备注,货币,标签"
    let expense = "2026年11月15日 12:00:00,支出,10,服饰,,现金,,店,CNY,"
    let wx = "交易时间,交易类型,交易对方,商品,收/支,金额,支付方式,状态,交易单号"
    let payment = "2026-11-15 12:00:00,服饰,店,商品,支出,¥10,现金,支付成功,"
    let refund = "2026-11-16 12:00:00,服饰-退款,店,商品,收入,¥2,现金,退款成功,R"
    func cleanup() { try? FileManager.default.removeItem(at: root) }
    func data(_ lines: [String]) -> Data { Data(lines.joined(separator: "\n").utf8) }
    func wechat(_ store: LedgerStore, _ ids: [String]) async -> LedgerCSVImportPreview {
        await store.reviewImport(data: data([wx] + ids.map { payment + $0 }), fileName: "合成.csv", isWechat: true)
    }

    @Test func d1PhysicalLinesHashAndCanonicalFields() async throws {
        defer { cleanup() }
        let store = try LedgerStartup.openLocalStore(at: url)
        for isWechat in [false, true] {
            var hashes = Set<String>(), fingerprints = Set<String>()
            for eol in [["\n","\n","\n"], ["\r\n","\r\n","\r\n"], ["\r","\r","\r"], ["\r\n","\r","\n"]] {
                for bom in ["", "\u{feff}"] {
                    let base = isWechat ? payment + "A" : expense
                    let first = base.replacingOccurrences(of: "店", with: "\"\u{feff}甲\u{feff}\"\"乙\(eol[1])丙\"")
                    let last = isWechat ? payment + "B" : expense
                    let raw = Data((bom + (isWechat ? wx : csv) + eol[0] + first + eol[2] + last).utf8)
                    let strict = await store.previewFileImport(data: raw, fileName: "合成.csv", isWechat: isWechat, prepareOrdinary: isWechat)
                    let review = await store.reviewImport(data: raw, fileName: "合成.csv", isWechat: isWechat)
                    #expect(strict.canCommit && review.canCommit)
                    #expect(strict.rows == review.rows)
                    #expect(review.rows.map(\.logicalIndex) == [1, 2])
                    #expect(review.rows.map(\.rowNumber) == [2, 4])
                    #expect(review.rows.map(\.endLine) == [3, 4])
                    #expect(review.rows.first?.note == "\u{feff}甲\u{feff}\"乙\n丙")
                    #expect(strict.sourceHash == review.sourceHash && review.sourceHash == SHA256.hash(data: raw).map { String(format: "%02x",$0) }.joined())
                    hashes.insert(review.sourceHash)
                    fingerprints.insert(try #require(review.rows.first?.fingerprint))
                }
            }
            #expect(hashes.count == 8 && fingerprints.count == 1)
        }
        let bad = await store.previewCSVImport(data: Data(("\u{feff}\u{feff}" + csv + "\n" + expense).utf8), fileName: "双签名.csv")
        #expect(!bad.canSubmitReview)
    }

    @Test(arguments: [LedgerImportDecision.skipDuplicates, .importAll])
    func d2OverlapAndCancellation(_ choice: LedgerImportDecision) async throws {
        defer { cleanup() }
        let store = try LedgerStartup.openLocalStore(at: url)
        let original = await wechat(store, ["0"])
        try #require(store.commitCSVImport(original) == nil)
        let account = try #require(store.entries.first?.accountID)
        let before = store.balanceMinor(for: account)
        let bytes = try Data(contentsOf: url)
        let skipped = (payment + "0").replacingOccurrences(of: "现金", with: "待建账户").replacingOccurrences(of: "服饰", with: "待建分类")
        let raw = data([wx, skipped] + (1..<100).map { payment + String($0) })
        let p = await store.previewWechatImportForCommit(data: raw, fileName: "百笔.csv")
        #expect(p.validCount == 100 && p.duplicateRowCount == 1 && p.stagedEntries.count == 100)
        #expect(!p.canCommit && p.canSubmitReview && store.commitCSVImport(p) != nil)
        #expect(try Data(contentsOf: url) == bytes)
        #expect(store.entries.count == 1 && store.balanceMinor(for: account) == before)
        let all = choice == .importAll
        #expect(p.impact(choice).contains(all ? "-1000" : "-990"))
        #expect(store.submitImport(p, decision: choice) == nil)
        #expect(store.entries.count == (all ? 101 : 100))
        #expect(store.balanceMinor(for: account) == before - 99_000)
        #expect(store.accounts.contains { $0.name == "待建账户" } == all)
        #expect(store.categories.contains { $0.name == "待建分类" } == all)
        let batch = try #require(store.importHistory.first { $0.id == p.batchID })
        #expect(batch.entryIDs.count == (all ? 100 : 99))
        #expect(batch.duplicateIndices == [1])
        #expect(store.deleteImportHistory(batch, deleteBills: true) == nil)
        #expect(store.entries.count == 1 && store.balanceMinor(for: account) == before)
    }

    @Test func d3StrongPriorityAndSourceConflict() async throws {
        defer { cleanup() }
        let store = try LedgerStartup.openLocalStore(at: url)
        let first = await wechat(store, ["A","A","A","B"])
        #expect(first.duplicateRowCount == 2 && first.rows.last?.similarityHint != nil)
        #expect(store.submitImport(first, decision: .skipDuplicates) == nil)
        let p = await wechat(store, ["A","A","A"])
        #expect(p.duplicateRowCount == 3 && p.readyCount == 0 && p.canSubmitReview)
        #expect(p.duplicateSummary.contains("重合 2"))
        let weak = await store.previewCSVImport(data: data([csv, expense]), fileName: "模板.csv")
        #expect(weak.duplicateRowCount == 1 && weak.rows.first?.duplicateCandidate?.existingBillCount == 2)
        for changed in [payment.replacingOccurrences(of: "¥10", with: "¥11"), payment.replacingOccurrences(of: "12:00", with: "13:00"),
                        payment.replacingOccurrences(of: "支出", with: "收入").replacingOccurrences(of: "支付成功", with: "收款成功")] {
            let bad = await store.previewWechatImportForCommit(data: data([wx, changed + "A"]), fileName: "冲突.csv")
            #expect(!bad.canSubmitReview && bad.validCount == 0 && store.submitImport(bad, decision: .importAll) != nil)
        }
        let invalid = await store.reviewImport(data: data([wx, payment + "A"]), fileName: "复核.csv", isWechat: true, options: {
            var options = LedgerImportReviewOptions(); options.accountIDs[2] = UUID(); return options
        }())
        #expect(!invalid.canSubmitReview && invalid.duplicateRowCount == 0)
        #expect(store.entries.count == 2)
    }

    @Test func d4IdempotenceReplicaAndTombstone() async throws {
        defer { cleanup() }
        let store = try LedgerStartup.openLocalStore(at: url)
        let one = await wechat(store, ["long-012345678901234567890123456789"])
        try #require(store.submitImport(one) == nil)
        let original = try #require(store.importHistory.first)
        let replay = await wechat(store, ["long-012345678901234567890123456789"])
        let before = try Data(contentsOf: url)
        #expect(store.submitImport(replay, decision: .skipDuplicates) == "没有新记录")
        var forged = replay
        forged.sourceTransactionIDs = []
        #expect(store.submitImport(forged, decision: .importAll) != nil)
        #expect(try Data(contentsOf: url) == before)
        try #require(store.submitImport(replay, decision: .importAll) == nil)
        let saved = try Data(contentsOf: url)
        #expect(!String(decoding: saved, as: UTF8.self).contains("012345678901234567890123456789"))
        let reopened = try LedgerStartup.openLocalStore(at: url)
        #expect(reopened.submitImport(replay, decision: .importAll) == nil)
        #expect(reopened.submitImport(replay, decision: .skipDuplicates) != nil)
        #expect(try Data(contentsOf: url) == saved)
        let copy = try #require(reopened.importHistory.first { $0.id != original.id })
        let mapping = try #require(copy.rowMappings?.first)
        #expect(mapping.collisionCounter == 0 && mapping.isForcedReplica)
        #expect(mapping.actualEntryID == LedgerImportDigest.replicaID(bookID: original.bookID, batchID: copy.id,
            original: original.entryIDs[0], index: 1, counter: 0))
        #expect(mapping.actualEntryID.uuid.6 >> 4 == 8 && mapping.actualEntryID.uuid.8 >> 6 == 2)
        #expect(reopened.deleteImportHistory(original, deleteBills: true) == nil)
        #expect(reopened.deleteImportHistory(copy, deleteBills: false) == nil)
        let draft = reopened.makeDraft(kind: .expense, editing: mapping.actualEntryID)
        draft.note = "编辑后保留来源"
        #expect(reopened.save(draft) == nil)
        let reimported = await wechat(reopened, ["long-012345678901234567890123456789"])
        #expect(reimported.duplicateRowCount == 1)
        #expect(reopened.submitImport(reimported, decision: .importAll) == nil)
        #expect(Set(reopened.entries.map(\.id)).count == 2 && !reopened.entries.contains { $0.id == original.entryIDs[0] })
        reopened.pendingDeleteID = mapping.actualEntryID
        reopened.deletePendingEntry()
        reopened.pendingDeleteID = reopened.entries.first?.id
        reopened.deletePendingEntry()
        let restored = await wechat(reopened, ["long-012345678901234567890123456789"])
        #expect(restored.duplicateRowCount == 0 && restored.canSubmitReview)
    }

    @Test func d4CollisionBoundAndReservedIDs() throws {
        var doc = LedgerDocument.starter()
        let book = doc.books[0].id, batch = UUID(), key = UUID()
        func candidate(_ offset: Int) -> UUID {
            LedgerImportDigest.replicaID(bookID: book, batchID: batch, original: key, index: 1, counter: offset)
        }
        func allocate() throws -> [(id: UUID, counter: Int?)] {
            try LedgerImportHistory.allocate(originals: [(key, 1), (candidate(1), 2)], wechat: true, book: book, batch: batch, document: doc)
        }
        doc.importHistory = [.init(id: UUID(), bookID: book, fileName: "保留.csv", sourceType: "csv", createdAt: Date(), entryIDs: [key])]
        doc.entries = [LedgerEntry(id: candidate(0), date: Date(), kind: .expense, amountMinor: 1, category: "餐饮", note: "", bookID: book)]
        let ids = try allocate()
        #expect(ids.first?.counter == 2 && ids.last?.id == candidate(1))
        doc.importHistory = [.init(id: UUID(), bookID: book, fileName: "保留.csv", sourceType: "csv", createdAt: Date(),
                                   entryIDs: [key] + (2..<16).map(candidate))]
        #expect(throws: LedgerImportFailure.self) { try allocate() }
    }

    @Test(arguments: [false, true])
    func d5RebindOrCopyAndUndo(_ isWechat: Bool) async throws {
        defer { cleanup() }
        let store = try LedgerStartup.openLocalStore(at: url)
        let seed = await wechat(store, ["A"])
        try #require(store.submitImport(seed) == nil)
        let source = try #require(store.entries.first)
        let raw = isWechat ? data([wx, payment + "A", refund]) :
            data([csv + ",账单ID", expense + ",1", "2026年11月16日 12:00:00,退款,2,,,现金,,退,CNY,,1"])
        func preview() async -> LedgerCSVImportPreview {
            let p = await store.reviewImport(data: raw, fileName: "退款.csv", isWechat: isWechat)
            guard isWechat else { return p }
            var options = LedgerImportReviewOptions().bound(to: p)
            options.refundSources[3] = source.id
            return await store.reviewImport(data: raw, fileName: "退款.csv", isWechat: true, options: options)
        }
        let skip = await preview()
        try #require(skip.canSubmitReview && skip.duplicateRowCount == 1 && skip.rebindHints.count == 1)
        let before = try Data(contentsOf: url)
        #expect(store.submitImport(skip, decision: .skipDuplicates) != nil)
        #expect(try Data(contentsOf: url) == before)
        try #require(store.submitImport(skip, decision: .skipDuplicates, confirmRebinding: true) == nil)
        #expect(store.remainingRefundMinor(for: source.id) == 800)
        let partial = try #require(store.importHistory.first { $0.id == skip.batchID })
        #expect(store.deleteImportHistory(partial, deleteBills: true) == nil)
        #expect(store.remainingRefundMinor(for: source.id) == 1000 && store.entries == [source])
        let full = await preview()
        try #require(store.submitImport(full, decision: .importAll) == nil)
        let copied = try #require(store.entries.first { $0.kind == .expense && $0.id != source.id })
        #expect(store.entries.first { $0.kind == .refund }?.sourceExpenseID == copied.id)
        #expect(store.remainingRefundMinor(for: source.id) == 1000)
        let ambiguousData = data([csv + ",账单ID", expense + ",1", "2026年11月16日 12:00:00,退款,1,,,现金,,新退,CNY,,1"])
        let ambiguous = await store.previewCSVImport(data: ambiguousData, fileName: "歧义.csv")
        #expect(store.submitImport(ambiguous, decision: .skipDuplicates, confirmRebinding: true) != nil)
        #expect(store.entries.count == 3)
        let batch = try #require(store.importHistory.first { $0.id == full.batchID })
        #expect(store.deleteImportHistory(batch, deleteBills: true) == nil)
        #expect(store.entries == [source])
    }

    @Test func d5CrossBookSourceRefused() async throws {
        defer { cleanup() }
        var doc = LedgerDocument.starter()
        let other = LedgerBook(name: "其他账本")
        doc.books.append(other)
        doc.accounts[0].sharedAcrossBooks = true
        doc.categories += LedgerDocument.defaultCategories(bookID: other.id)
        let store = try LedgerStartup.openLocalStore(at: url) { doc }
        let p = await wechat(store, ["A"])
        try #require(store.submitImport(p) == nil)
        let source = try #require(store.entries.first)
        store.selectBook(other.id)
        let hit = await wechat(store, ["A"])
        #expect(hit.duplicateRowCount == 1 && hit.rows.first?.duplicateCandidate?.crossBook == true)
        let raw = data([wx, refund])
        let unbound = await store.reviewImport(data: raw, fileName: "退款.csv", isWechat: true)
        var options = LedgerImportReviewOptions().bound(to: unbound)
        options.refundSources[2] = source.id
        let invalid = await store.reviewImport(data: raw, fileName: "退款.csv", isWechat: true, options: options)
        #expect(!invalid.canSubmitReview && store.submitImport(invalid, decision: .importAll) != nil)
        #expect(store.entries.isEmpty)
    }

    @Test func d6GroupedTransactionFailureRecoveryAndUndo() async throws {
        defer { cleanup() }
        let store = try LedgerStartup.openLocalStore(at: url)
        let p = await wechat(store, (0..<5001).map(String.init))
        try #require(p.canCommit && p.validCount == 5001)
        let fm = FileManager.default
        let parked = root.appendingPathComponent("parked")
        try fm.moveItem(at: url, to: parked)
        try fm.createDirectory(at: url, withIntermediateDirectories: false)
        #expect(store.submitImport(p) != nil)
        #expect(store.entries.isEmpty && store.importHistory.isEmpty)
        try fm.removeItem(at: url)
        try fm.moveItem(at: parked, to: url)
        try #require(store.submitImport(p) == nil)
        let reopened = try LedgerStartup.openLocalStore(at: url)
        let parts = reopened.importHistory
        #expect(parts.map { $0.entryIDs.count }.sorted() == [1,5000])
        #expect(parts.allSatisfy { $0.operationID == p.batchID })
        #expect(reopened.importOperations.count == 1 && Set(reopened.entries.map(\.id)).count == 5001)
        var partial = reopened.storedDocument
        partial.importHistory?.removeLast()
        #expect(throws: (any Error).self) { try LedgerImportHistory.validate(partial) }
        let last = try #require(parts.first { $0.entryIDs.count == 1 })
        #expect(last.rowMappings?.first?.logicalIndex == 5001)
        #expect(reopened.deleteImportHistory(last, deleteBills: true) == nil)
        #expect(reopened.entries.isEmpty && reopened.importHistory.isEmpty)
        let final = try LedgerStartup.openLocalStore(at: url)
        #expect(final.entries.isEmpty && final.importHistory.isEmpty)
    }

    @Test func d6FileAndRateRevision() async throws {
        defer { cleanup() }
        let store = try LedgerStartup.openLocalStore(at: url)
        let first = await wechat(store, ["A"])
        let other = await wechat(store, ["B"])
        #expect(store.submitImport(first) != nil)
        #expect(store.setCustomRate("7.12", for: "USD") == nil)
        #expect(store.submitImport(other) != nil)
        #expect(store.entries.isEmpty && store.importHistory.isEmpty)
    }

    @Test(arguments: [LedgerImportDecision.skipDuplicates, .importAll])
    func d7WorkbookDecisionsAndBackup(_ choice: LedgerImportDecision) async throws {
        defer { cleanup() }
        let store = try LedgerStartup.openLocalStore(at: url)
        let second = Template.transaction.replacingOccurrences(of: "2\"", with: "3\"")
        let raw = try Template.data(rows: Template.heading + Template.transaction + second)
        let p = await store.reviewImport(data: raw, fileName: "合成.xlsx", isWechat: false)
        try #require(p.validCount == 2 && p.duplicateRowCount == 1)
        try #require(store.submitImport(p, decision: choice) == nil)
        #expect(store.entries.count == (choice == .importAll ? 2 : 1))
        let record = try #require(store.importHistory.first)
        #expect(record.sourceType == "xlsx" && record.sourceHash == p.sourceHash)
        var bad = store.storedDocument
        bad.importHistory?[0].rowMappings?[0].isForcedReplica = true
        #expect(throws: (any Error).self) { try LedgerImportHistory.validate(bad) }
        let backup = root.appendingPathComponent("backup.json")
        try #require(store.exportBackup(to: backup) == nil)
        let restored = root.appendingPathComponent("copy")
        try LedgerBackupRestore.restoreCopy(from: backup, to: restored)
        let doc = try LedgerPersistence(fileURL: restored.appendingPathComponent("ledger.json")).loadOrSeed(allowSeeding: false)
        #expect(doc.importHistory == [record] && doc.schemaVersion == 45)
        #expect(store.deleteImportHistory(record, deleteBills: true) == nil && store.entries.isEmpty)
    }
}

extension Wave2R12ImportTests {
    @Test func d3WeakOverlapAndInvalidStrongGroup() async throws {
        defer { cleanup() }
        let store = try LedgerStartup.openLocalStore(at: url)
        let seed = await store.previewCSVImport(data: data([csv, expense]), fileName: "模板.csv")
        try #require(store.commitCSVImport(seed) == nil)
        let weak = await wechat(store, ["A"])
        #expect(weak.duplicateRowCount == 1 && weak.rows.first?.duplicateCandidate?.strong == false)
        let mixed = await store.previewCSVImport(data: data([csv,expense,expense,expense]), fileName: "多行.csv")
        #expect(mixed.duplicateRowCount == 3 && mixed.duplicateSummary.contains("重合 2"))
        let changed = payment.replacingOccurrences(of: "¥10", with: "¥9")
        let conflict = await store.previewWechatImportForCommit(data: data([wx, payment + "X", changed + "X", payment + "X"]), fileName: "冲突.csv")
        #expect(conflict.validCount == 0 && conflict.duplicateRowCount == 0)
        #expect(store.submitImport(conflict, decision: .importAll) != nil)
        #expect(store.entries.count == 1)
    }

    @Test func d4FileReplicasStrictTransitionAndBackupGuard() async throws {
        defer { cleanup() }
        let store = try LedgerStartup.openLocalStore(at: url)
        let before = store.storedDocument
        let p = await wechat(store, ["A", "A", "A"])
        try #require(store.submitImport(p, decision: .importAll) == nil)
        let doc = store.storedDocument
        let batch = try #require(doc.importHistory?.first)
        let rows = try #require(batch.rowMappings)
        #expect(rows.map(\.isForcedReplica) == [false, true, true])
        #expect(Set(batch.entryIDs).count == 3 && rows[0].actualEntryID == LedgerWechatFile.candidateEntryID("A"))
        #expect(Set(doc.entries.compactMap(\.importSourceKey)) == [rows[0].actualEntryID.uuidString])
        var tampered = doc
        tampered.entries[1].amountMinor += 1
        #expect(throws: (any Error).self) {
            try LedgerImportHistory.validateTransition(from: before, to: tampered, action: .append(batch.id))
        }
        let encoder = JSONEncoder()
        let bytes = try encoder.encode(doc)
        var object = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        object["schemaVersion"] = 44
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(LedgerDocument.self, from: JSONSerialization.data(withJSONObject: object))
        }
        tampered = doc
        tampered.importHistory?[0].decision = .skipDuplicates
        let damaged = LedgerBackupDocument(format: "ApolloCostBackup", schemaVersion: 3, createdAt: Date(),
                                            ledger: tampered, filters: [], templates: [])
        let destination = root.appendingPathComponent("damaged.json")
        #expect(throws: (any Error).self) { try LedgerBackupExporter.write(damaged, to: destination) }
        #expect(!FileManager.default.fileExists(atPath: destination.path))
        #expect(store.deleteImportHistory(batch, deleteBills: true) == nil)
        #expect(store.entries.isEmpty && store.submitImport(p, decision: .importAll) != nil)
    }

    @Test func d4DeletedOriginalReservedButNotEvidence() async throws {
        defer { cleanup() }
        let store = try LedgerStartup.openLocalStore(at: url)
        let first = await wechat(store, ["A"])
        try #require(store.submitImport(first) == nil)
        let old = try #require(store.importHistory.first)
        store.pendingDeleteID = old.entryIDs[0]
        store.deletePendingEntry()
        #expect(store.entries.isEmpty)
        let p = await wechat(store, ["A"])
        #expect(p.duplicateRowCount == 0 && p.canCommit)
        try #require(store.submitImport(p) == nil)
        let replacement = try #require(store.entries.first)
        #expect(replacement.id != old.entryIDs[0] && replacement.importSourceKey == old.entryIDs[0].uuidString)
        #expect(store.deleteImportHistory(old, deleteBills: true) == nil)
        #expect(store.entries == [replacement])
    }

    @Test func d6FullHistoryRejectsBeforePublishing() async throws {
        defer { cleanup() }
        var ledger = LedgerDocument.starter()
        ledger.schemaVersion = 45
        ledger.screenshotImportReceipts = []
        let book = ledger.books[0].id
        let created = Date(timeIntervalSince1970: 1_780_000_000)
        ledger.importHistory = (0..<10_000).map { _ in
            LedgerImportHistory(id: UUID(), bookID: book, fileName: "占位.csv", sourceType: "csv", createdAt: created, entryIDs: [UUID()])
        }
        let store = try LedgerStartup.openLocalStore(at: url) { ledger }
        let before = try Data(contentsOf: url)
        let p = await wechat(store, ["A"])
        #expect(store.submitImport(p)?.contains("容量不足") == true)
        #expect(store.entries.isEmpty && store.importHistory.count == 10_000)
        #expect(try Data(contentsOf: url) == before)
    }
}

extension Wave2R12ImportTests {
    @Test func d7SourceKeyStaysWithOriginalDuringSplitEdit() async throws {
        defer { cleanup() }
        let store = try LedgerStartup.openLocalStore(at: url)
        let p = await wechat(store, ["ORIGINAL"])
        try #require(store.submitImport(p) == nil)
        let source = try #require(store.entries.first)
        let book = try #require(store.activeBookID)
        let batch = try #require(store.importHistory.first)
        let template = LedgerRecordTemplate(bookID: book, name: "副本", source: source)
        #expect(template.entry.importSourceKey == nil)
        let draft = store.makeDraft(kind: .expense, editing: source.id)
        let second = try #require(store.accounts.first { $0.id != source.accountID })
        let lines = [EntrySplitDraft(accountID: source.accountID, amountText: "6"),
                     EntrySplitDraft(accountID: second.id, amountText: "4")]
        try #require(draft.applySplitPayment(lines, total: 1000) == nil)
        try #require(store.save(draft) == nil)
        let reopened = try LedgerStartup.openLocalStore(at: url)
        #expect(reopened.entries.count == 2)
        #expect(reopened.entries.filter { $0.importSourceKey != nil }.map(\.id) == [source.id])
        #expect(reopened.deleteImportHistory(batch, deleteBills: true) != nil)
        #expect(reopened.entries.count == 2)
    }
}
