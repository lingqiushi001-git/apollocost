import Foundation
import Testing
@testable import ApolloCostCore

@MainActor
@Suite("Wave 2 R05 批量报销分摊")
struct Wave2R05AllocationTests {
    typealias Policy = BatchReimbursementAllocationPolicy
    typealias Input = ReimbursementAllocation.Input
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("R05-" + UUID().uuidString)
    private let date = Date(timeIntervalSince1970: 1_770_000_000)
    private let policies: [Policy] = [.init(mode: .proportional), .init(), .init(order: .descending),
                                      .init(dimension: .eligibleAmount), .init(dimension: .eligibleAmount, order: .descending)]
    private func cleanup() { try? FileManager.default.removeItem(at: root) }
    private func id(_ i: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", i + 1))! }

    private func fixture(_ amounts: [Int64] = [1000, 200], sameSecond: Bool = false) throws -> LedgerStore {
        let book = LedgerBook(name: "出差"), other = LedgerBook(name: "旅行", sortOrder: 1)
        let account = LedgerAccount(name: "实收账户", openingBalanceMinor: 0, bookID: book.id)
        let category = LedgerCategory(bookID: book.id, name: "交通", kind: .expense)
        var rows = [LedgerEntry]()
        for (i, value) in amounts.enumerated() {
            let offset = sameSecond ? 0.9 - Double(i) / 10 : Double(i)
            var row = LedgerEntry(date: date.addingTimeInterval(offset - 60), kind: .expense, amountMinor: value,
                category: category.name, note: "来源 \(i)", bookID: book.id, categoryID: category.id,
                isReimbursable: true, reimbursementStatus: .pending)
            row.id = id(i)
            rows.append(row)
        }
        let url = root.appendingPathComponent(UUID().uuidString).appendingPathComponent("ledger.json")
        return try LedgerStartup.openLocalStore(at: url) {
            LedgerDocument(books: [book, other], accounts: [account], categories: [category], tags: [], entries: rows.shuffled())
        }
    }

    private func submit(_ store: LedgerStore, _ ids: Set<UUID>, _ cents: Int64, keep: Bool = false) throws -> LedgerEntry {
        let selection = try #require(store.captureReimbursementSelection(expenseIDs: ids, completed: false))
        let previous = Set(store.entries.map(\.id))
        let error = store.registerReimbursement(confirming: selection, amountText: Money.inputString(cents),
            accountID: store.accounts[0].id, date: date, note: "", remainderPolicy: keep ? .keepPending : .closeRemainder)
        try #require(error == nil, "\(error ?? "")")
        return try #require(store.entries.first { $0.isReimbursementReceipt && !previous.contains($0.id) })
    }

    @Test func a1TablesAndStableReopen() throws {
        defer { cleanup() }
        let cases: [([Int64], Int64, [[Int64]])] = [
            ([1000, 200], 900, [[750, 150], [900, 0], [700, 200], [700, 200], [900, 0]]),
            ([100, 100, 100], 2, [[1, 1, 0], [2, 0, 0], [2, 0, 0], [2, 0, 0], [2, 0, 0]])
        ]
        for (amounts, cash, outputs) in cases {
            for (policy, expected) in zip(policies, outputs) {
                let store = try fixture(amounts, sameSecond: amounts.count == 3)
                #expect(store.updateBatchReimbursementAllocationPolicy(policy) == nil)
                let ids = Set(amounts.indices.map(id))
                let selection = try #require(store.captureReimbursementSelection(expenseIDs: ids, completed: false))
                let preview = try #require(store.previewReimbursementAllocations(selection: selection, amountText: Money.inputString(cash)))
                #expect(preview.map(\.receivedMinor) == expected)
                #expect(preview.allSatisfy { $0.policy == policy && $0.selfPaidMinor == $0.eligibleMinor - $0.receivedMinor })
                let receipt = try submit(store, ids, cash)
                #expect(receipt.reimbursementAllocations?.count == amounts.count)
                #expect(amounts.indices.map { receipt.claimAmount(for: id($0)) } == expected)
                let reopened = try LedgerStartup.openLocalStore(at: store.fileURL)
                let copy = try #require(reopened.entries.first { $0.id == receipt.id })
                #expect(copy.reimbursementAllocationSnapshot == receipt.reimbursementAllocationSnapshot)
                #expect(copy.reimbursementAllocationSnapshot?.lines.map(\.receivedMinor) == expected)
                #expect(reopened.batchReimbursementAllocationPolicy == policy)
            }
        }
    }

    @Test func a2ExactRemaindersAndCheckedBoundaries() throws {
        defer { cleanup() }
        func inputs(_ values: [Int64]) -> [Input] {
            values.enumerated().map { Input(id: id($0.offset), second: Int64($0.offset), eligible: $0.element) }
        }
        func proportional(_ values: [Int64], _ cash: Int64) -> [Int64]? {
            ReimbursementAllocation(inputs(values).shuffled(), amount: cash, policy: policies[0])?.lines.map(\.receivedMinor)
        }
        #expect(proportional([101, 202, 303], 100) == [17, 33, 50])
        #expect(proportional([.max - 100, 100], .max - 1) == [.max - 101, 100])
        #expect(proportional([.max - 100, 100], 1) == [1, 0])
        #expect(proportional([.max, 1], 1) == nil)
        #expect(proportional([], 0) == [])
        #expect(proportional([], 1) == nil)
        #expect(proportional([0], 1) == nil)
        #expect(proportional([1], -1) == nil)
        let duplicate = inputs([1]) + inputs([2])
        #expect(ReimbursementAllocation(duplicate, amount: 2, policy: .init()) == nil)
        let tied = [Input(id: id(0), second: 2, eligible: 100), Input(id: id(1), second: 1, eligible: 100)]
        #expect(ReimbursementAllocation(tied, amount: 1, policy: policies[4])?.cash[id(1).uuidString] == 1)
        for _ in 0..<35 {
            let values = (0..<Int.random(in: 2...16)).map { _ in Int64.random(in: 1...1_000_000_000_000) }
            let sum = values.reduce(0, +), rows = inputs(values)
            for policy in policies {
                for amount in [1, sum - 1, Int64.random(in: 1...sum), sum] {
                    let plan = try #require(ReimbursementAllocation(rows.shuffled(), amount: amount, policy: policy))
                    #expect(plan.lines == ReimbursementAllocation(rows, amount: amount, policy: policy)?.lines)
                    #expect(plan.lines.allSatisfy { (0...$0.eligibleMinor).contains($0.receivedMinor) })
                    #expect(plan.lines.map(\.receivedMinor).reduce(0, +) == amount)
                }
            }
        }
        let store = try fixture([.max, 1])
        let before = try Data(contentsOf: store.fileURL), entries = store.entries
        #expect(store.captureReimbursementSelection(expenseIDs: [id(0), id(1)], completed: false) == nil)
        #expect(store.applyReplicaBatchReimbursement(expenseIDs: [id(0), id(1)], accountID: nil, date: date, amountText: "1") != nil)
        #expect(try Data(contentsOf: store.fileURL) == before)
        #expect(store.entries == entries)
    }

    @Test func a3OverageAndEdit() throws {
        defer { cleanup() }
        for policy in policies {
            let store = try fixture(), account = store.accounts[0].id
            #expect(store.updateBatchReimbursementAllocationPolicy(policy) == nil)
            let receipt = try submit(store, [id(0), id(1)], 1300)
            let frozen = try #require(receipt.reimbursementAllocationSnapshot)
            #expect(frozen.lines.map(\.receivedMinor) == [1000, 300])
            #expect(frozen.lines.map(\.principalMinor) == [1000, 200])
            #expect(frozen.lines.map(\.overageMinor) == [0, 100])
            let over = store.entries.filter(\.isReimbursementAdjustment)
            #expect(over.count == 1 && over[0].kind == .income && over[0].amountMinor == 100)
            #expect(store.balanceMinor(for: account) == 1300)
            #expect(store.updateReplicaReimbursementReceipt(receiptID: receipt.id, amountText: "9", accountID: account,
                                                           date: date, note: "") == nil)
            let under = store.entries.filter(\.isReimbursementAdjustment)
            #expect(under.count == 1 && under[0].kind == .expense && under[0].amountMinor == 300)
            #expect(store.balanceMinor(for: account) == 900)
            let revised = try #require(store.entries.first { $0.id == receipt.id }?.reimbursementAllocationSnapshot)
            #expect(revised.history == [frozen.current])
            #expect(revised.overageMinor == 0)
        }
    }

    @Test func a4SecondReceiptReversesOnlyItsOwnPrincipal() throws {
        defer { cleanup() }
        // Appendix C replaces manual combination inputs with independent sources.
        let store = try fixture([400, 300, 500, 200])
        let first = try submit(store, [id(0)], 250, keep: true)
        #expect(first.isSingleSourceReimbursementReceipt && first.reimbursementAllocations == nil)
        #expect(first.reimbursementAllocationSnapshot?.current.remainderPolicy == .keepPending)
        #expect(store.remainingReimbursementMinor(for: id(0)) == 150)
        _ = try submit(store, [id(1)], 300)
        #expect(store.updateBatchReimbursementAllocationPolicy(policies[0]) == nil)
        let group = try submit(store, [id(2), id(3)], 350)
        #expect(group.reimbursementAllocationSnapshot?.lines.map(\.receivedMinor) == [250, 100])
        #expect(store.balanceMinor(for: store.accounts[0].id) == 900)
        let second = try submit(store, [id(0)], 150)
        #expect(second.reimbursementAllocationSnapshot?.lines.first?.eligibleMinor == 150)
        #expect(store.entries.filter(\.isReimbursementAdjustment).map(\.amountMinor) == [350])
        #expect(store.cancelReplicaReimbursement(expenseIDs: [id(0)]) == nil)
        #expect(store.entries.contains(first) && !store.entries.contains(second))
        #expect(store.remainingReimbursementMinor(for: id(0)) == 150)
        #expect(store.balanceMinor(for: store.accounts[0].id) == 900)
        let last = try submit(store, [id(0)], 100)
        #expect(store.entries.first { $0.reimbursementAdjustmentReceiptID == last.id }?.amountMinor == 50)
        #expect(store.updateReplicaReimbursementReceipt(receiptID: last.id, amountText: "1.25", accountID: nil,
                                                       date: date, note: "") == nil)
        #expect(store.entries.first { $0.reimbursementAdjustmentReceiptID == last.id }?.amountMinor == 25)
    }

    @Test func a4PartialReceiptEditAndBatchRemainder() throws {
        defer { cleanup() }
        let store = try fixture([400, 100])
        let first = try submit(store, [id(0)], 200, keep: true)
        let account = store.accounts[0].id
        #expect(store.updateReplicaReimbursementReceipt(receiptID: first.id, amountText: "2.50", accountID: account,
                                                       date: date, note: "") == nil)
        #expect(store.remainingReimbursementMinor(for: id(0)) == 150)
        let final = try submit(store, [id(0), id(1)], 200)
        #expect(final.reimbursementAllocationSnapshot?.lines.map(\.eligibleMinor) == [150, 100])
        #expect(store.entries.filter(\.isReimbursementAdjustment).map(\.amountMinor) == [50])
        let oldBytes = try Data(contentsOf: store.fileURL)
        #expect(store.updateReplicaReimbursementReceipt(receiptID: first.id, amountText: "1", accountID: account,
                                                       date: date, note: "") != nil)
        #expect(try Data(contentsOf: store.fileURL) == oldBytes)
        let reopened = try LedgerStartup.openLocalStore(at: store.fileURL)
        #expect(reopened.cancelReplicaReimbursement(expenseIDs: [id(1)]) == nil)
        #expect(reopened.remainingReimbursementMinor(for: id(0)) == 150)
        #expect(reopened.remainingReimbursementMinor(for: id(1)) == 100)
        #expect(reopened.balanceMinor(for: account) == 250)
        #expect(reopened.entries.filter(\.isReimbursementReceipt).map(\.id) == [first.id])
    }

    @Test func a5MissingSnapshotUsesChronologicalFIFO() throws {
        defer { cleanup() }
        let store = try fixture()
        let receipt = try submit(store, [id(0), id(1)], 1200)
        var fixture = store.searchDocument
        let index = try #require(fixture.entries.firstIndex { $0.id == receipt.id })
        fixture.entries[index].reimbursementAllocationSnapshot = nil
        let url = root.appendingPathComponent("no-snapshot/ledger.json")
        let copy = try LedgerStartup.openLocalStore(at: url) { fixture }
        #expect(copy.updateBatchReimbursementAllocationPolicy(policies[0]) == nil)
        #expect(copy.updateReplicaReimbursementReceipt(receiptID: receipt.id, amountText: "9", accountID: nil,
                                                      date: date, note: "") == nil)
        let snapshot = try #require(copy.entries.first { $0.id == receipt.id }?.reimbursementAllocationSnapshot)
        #expect(snapshot.policy == Policy())
        #expect(snapshot.lines.map(\.receivedMinor) == [900, 0])
    }

    @Test func a5ImmutableHistoryAndRefund() throws {
        defer { cleanup() }
        let store = try fixture(), ids: Set<UUID> = [id(0), id(1)]
        #expect(store.updateBatchReimbursementAllocationPolicy(policies[0]) == nil)
        let receipt = try submit(store, ids, 900)
        let before = try Data(contentsOf: store.fileURL)
        let diff = try #require(store.entries.first { $0.isReimbursementAdjustment })
        #expect(store.updateBatchReimbursementAllocationPolicy(policies[2]) == nil)
        #expect(try Data(contentsOf: store.fileURL) == before)
        #expect(store.updateReplicaReimbursementReceipt(receiptID: receipt.id, amountText: "9", accountID: receipt.accountID,
                                                       date: date, note: "备注") == nil)
        #expect(store.entries.contains(diff))
        #expect(store.updateReplicaReimbursementReceipt(receiptID: receipt.id, amountText: "9", accountID: nil,
                                                       date: date.addingTimeInterval(1), note: "备注") == nil)
        let edited = try #require(store.entries.first { $0.id == receipt.id })
        #expect(edited.reimbursementAllocationSnapshot == receipt.reimbursementAllocationSnapshot)
        #expect(edited.reimbursementAllocations == receipt.reimbursementAllocations)
        let selection = try #require(store.captureReimbursementSelection(expenseIDs: ids, completed: true))
        let preview = try #require(store.previewReimbursementAllocations(selection: selection, amountText: "6", editing: edited))
        #expect(preview.map(\.receivedMinor) == [500, 100])
        #expect(store.updateReplicaReimbursementReceipt(receiptID: receipt.id, amountText: "6", accountID: nil,
                                                       date: date, note: "", expectedSelection: selection) == nil)
        let changed = try #require(store.entries.first { $0.id == receipt.id })
        #expect(changed.reimbursementAllocationSnapshot?.lines.map(\.receivedMinor) == [500, 100])
        let source = try #require(store.entries.first { $0.id == id(0) })
        #expect(store.recordRefund(confirming: source, amountText: "1", currencyCode: "CNY",
                                   accountID: store.accounts[0].id, date: date, note: "") == nil)
        #expect(store.entries.contains(changed))
        #expect(store.entries.filter(\.isReimbursementAdjustment).map(\.amountMinor) == [500])
        #expect(store.cancelReplicaReimbursement(expenseIDs: [id(1)]) == nil)
        #expect(!store.entries.contains { $0.isReimbursementAdjustment || $0.isReimbursementReceipt })
        #expect(store.remainingReimbursementMinor(for: id(0)) == 900)
    }

    @Test func a6PreferenceValidationBackupAndIsolation() throws {
        defer { cleanup() }
        let original = LedgerLocalPreferenceSnapshot()
        let decoded = try LedgerLocalPreferenceSnapshot.decode(original.encoded())
        #expect(decoded.recordPreferences.batchReimbursementAllocationMode == nil)
        #expect(decoded.recordPreferences.batchReimbursementAllocationPolicy == Policy())
        let store = try fixture()
        let keys: [WritableKeyPath<LedgerLocalPreferenceSnapshot.RecordValues, String?>] =
            [\.batchReimbursementAllocationMode, \.batchReimbursementFIFODimension, \.batchReimbursementFIFOOrder]
        for key in keys {
            var bad = original
            bad.recordPreferences[keyPath: key] = "unknown"
            #expect(throws: LedgerLocalPreferenceSnapshot.SnapshotError.self) { try bad.validate() }
            #expect(store.updateRecordPreferences { $0[keyPath: key] = "unknown" } != nil)
            #expect(store.batchReimbursementAllocationPolicy == Policy())
        }
        var rule = policies[4]
        rule.mode = .proportional
        #expect(store.updateBatchReimbursementAllocationPolicy(rule) == nil)
        let book = try #require(store.activeBookID)
        store.selectBook(store.books[1].id)
        #expect(store.batchReimbursementAllocationPolicy == rule)
        store.selectBook(book)
        let receipt = try submit(store, [id(0), id(1)], 900)
        let backup = root.appendingPathComponent("backup.json"), copy = root.appendingPathComponent("copy")
        let message = store.exportBackup(to: backup)
        try #require(message == nil, "\(message ?? "")")
        #expect(try LedgerBackupInspector.preview(backup).backupSchemaVersion == 3)
        try LedgerBackupRestore.restoreCopy(from: backup, to: copy)
        let restored = try LedgerStartup.openLocalStore(at: copy.appendingPathComponent("ledger.json"))
        #expect(restored.batchReimbursementAllocationPolicy == rule)
        #expect(restored.entries.first { $0.id == receipt.id }?.reimbursementAllocationSnapshot == receipt.reimbursementAllocationSnapshot)
        #expect(restored.updateBatchReimbursementAllocationPolicy(.init()) == nil)
        #expect(try LedgerStartup.openLocalStore(at: store.fileURL).batchReimbursementAllocationPolicy == rule)
    }

    @Test func a6FailedSavePreservesLastRuleAndInvalidDiskDataIsRejected() throws {
        defer { cleanup() }
        let store = try fixture()
        #expect(store.updateBatchReimbursementAllocationPolicy(policies[4]) == nil)
        let path = store.fileURL.deletingLastPathComponent().appendingPathComponent("ledger.preferences.json")
        let before = try Data(contentsOf: path)
        let failing = try LedgerFilePreferences(fileURL: path) { _, _ in throw CocoaError(.fileWriteUnknown) }
        let other = LedgerStore(fileURL: store.fileURL, preferences: failing)
        #expect(other.updateBatchReimbursementAllocationPolicy(policies[0]) != nil)
        #expect(other.batchReimbursementAllocationPolicy == policies[4])
        #expect(try Data(contentsOf: path) == before)
        var corrupt = try LedgerLocalPreferenceSnapshot.decode(before)
        corrupt.recordPreferences.batchReimbursementFIFOOrder = "invalid"
        let bytes = try JSONEncoder().encode(corrupt)
        try bytes.write(to: path)
        #expect(throws: LedgerLocalPreferenceSnapshot.SnapshotError.self) { _ = try LedgerFilePreferences(fileURL: path) }
        #expect(try Data(contentsOf: path) == bytes)
    }

    @Test func a6StaleRulesSourceAndBookAreRejected() throws {
        defer { cleanup() }
        let store = try fixture(), ids: Set<UUID> = [id(0), id(1)]
        func confirm(_ preview: LedgerStore.ReimbursementSelection) -> String? {
            store.registerReimbursement(confirming: preview, amountText: "9", accountID: nil, date: date,
                                        note: "", remainderPolicy: .closeRemainder)
        }
        let first = try #require(store.captureReimbursementSelection(expenseIDs: ids, completed: false))
        let before = try Data(contentsOf: store.fileURL)
        #expect(store.updateBatchReimbursementAllocationPolicy(policies[0]) == nil)
        #expect(store.previewReimbursementAllocations(selection: first, amountText: "9") == nil)
        #expect(confirm(first) != nil)
        let second = try #require(store.captureReimbursementSelection(expenseIDs: ids, completed: false))
        let book = try #require(store.activeBookID)
        store.selectBook(store.books[1].id)
        #expect(confirm(second) != nil)
        store.selectBook(book)
        #expect(try Data(contentsOf: store.fileURL) == before)
        let source = try #require(store.entries.first { $0.id == id(0) })
        #expect(store.recordRefund(confirming: source, amountText: "1", currencyCode: "CNY",
                                   accountID: store.accounts[0].id, date: date, note: "") == nil)
        let refunded = try Data(contentsOf: store.fileURL)
        #expect(confirm(second) != nil)
        let third = try #require(store.captureReimbursementSelection(expenseIDs: ids, completed: false))
        let other = try LedgerStartup.openLocalStore(at: store.fileURL)
        #expect(other.updateBatchReimbursementAllocationPolicy(policies[3]) == nil)
        #expect(confirm(third) != nil)
        #expect(try Data(contentsOf: store.fileURL) == refunded)
        #expect(!store.entries.contains { $0.isReimbursementReceipt })
    }

    @Test func schemaAndSnapshotWriteGuards() throws {
        defer { cleanup() }
        let store = try fixture()
        let receipt = try submit(store, [id(0), id(1)], 900)
        let ledger = try LedgerPersistence(fileURL: store.fileURL).loadOrSeed()
        #expect(ledger.schemaVersion == 45 && LedgerDocument.currentSchemaVersion == 45)
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        encoder.dateEncodingStrategy = .iso8601
        decoder.dateDecodingStrategy = .iso8601
        var invalid = ledger
        invalid.schemaVersion = 44
        let bytes = try encoder.encode(invalid)
        #expect(throws: DecodingError.self) { _ = try decoder.decode(LedgerDocument.self, from: bytes) }
        let before = try Data(contentsOf: store.fileURL)
        let index = try #require(ledger.entries.firstIndex { $0.id == receipt.id })
        let persistence = LedgerPersistence(fileURL: store.fileURL)
        invalid = ledger
        invalid.entries[index].reimbursementAllocationSnapshot = nil
        #expect(throws: (any Error).self) { try persistence.save(invalid) }
        invalid = ledger
        invalid.entries[index].reimbursementAllocations = [id(0).uuidString: 800, id(1).uuidString: 100]
        #expect(throws: (any Error).self) { try persistence.save(invalid) }
        invalid = ledger
        invalid.schemaVersion = 46
        #expect(throws: (any Error).self) { try persistence.save(invalid) }
        #expect(try Data(contentsOf: store.fileURL) == before)
        let future = root.appendingPathComponent("future.json")
        let futureBytes = try encoder.encode(invalid)
        try futureBytes.write(to: future)
        let newer = LedgerPersistence(fileURL: future)
        #expect(throws: (any Error).self) { _ = try newer.loadOrSeed() }
        #expect(throws: (any Error).self) { try newer.save(ledger) }
        #expect(try Data(contentsOf: future) == futureBytes)
    }
}
