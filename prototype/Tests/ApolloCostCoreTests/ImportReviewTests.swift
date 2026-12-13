import Foundation
import Testing
@testable import ApolloCostCore

@Suite
@MainActor
struct ImportReviewTests {
    private func ledgerURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("ImportReviewTests-" + UUID().uuidString)
            .appendingPathComponent("ledger.json")
    }

    @Test func templateMappingOverlapAndHistory() async throws {
        let url = ledgerURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = try LedgerStartup.openLocalStore(at: url)
        let account = try #require(store.selectableAccounts().first)
        let child = try #require(store.ordinaryEntryCategories.first { $0.kind == .expense && $0.parentID != nil })
        var options = LedgerImportReviewOptions()
        options.accountIDs = [2: account.id, 3: account.id]
        options.categoryIDs = [2: child.id, 3: child.id]
        let header = "日期,类型,金额,一级分类,二级分类,账户1,账户2,备注,货币,标签"
        let first = "2026年11月15日 12:00:00,支出,12.34,原始别名,,合成账户名,,甲,CNY,"
        let second = first.replacingOccurrences(of: "甲", with: "乙")
        func preview(_ rows: [String]) async -> LedgerCSVImportPreview {
            await store.reviewImport(data: Data(([header] + rows).joined(separator: "\n").utf8),
                                     fileName: "synthetic.csv", isWechat: false, options: options)
        }

        let duplicateFile = await preview([first, first])
        #expect(duplicateFile.readyCount == 1 && duplicateFile.duplicateRowCount == 1)
        let original = await preview([first])
        #expect(original.canSubmitReview)
        #expect(store.submitImport(original) == nil)
        #expect(store.entries.first?.accountID == account.id)
        #expect(store.entries.first?.categoryID == child.id)
        let overlapping = await preview([first, second])
        #expect(overlapping.duplicateRowCount == 1)
        #expect(overlapping.readyCount == 1)
        #expect(store.submitImport(overlapping, decision: .skipDuplicates) == nil)
        #expect(store.submitImport(overlapping) != nil)
        let secondBatch = try #require(store.importHistory.first { record in
            store.entries.contains { $0.note == "乙" && record.entryIDs.contains($0.id) }
        })
        #expect(store.deleteImportHistory(secondBatch, deleteBills: true) == nil)
        #expect(store.entries.map(\.note) == ["甲"])
        let remaining = try #require(store.importHistory.first)
        #expect(store.deleteImportHistory(remaining, deleteBills: false) == nil)
        let reopened = try LedgerStartup.openLocalStore(at: url)
        #expect(reopened.entries.count == 1)
        #expect(reopened.importHistory.isEmpty)
    }

    @Test func wechatOverlapUsesOriginalSourceIdentity() async throws {
        let url = ledgerURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = try LedgerStartup.openLocalStore(at: url)
        let header = "交易时间,交易类型,交易对方,商品,收/支,金额,支付方式,状态,交易单号"
        let body = "2026-11-15 12:00:00,服饰,合成店,商品,支出,¥12.34,现金,支付成功,"
        func preview(_ ids: [String]) async -> LedgerCSVImportPreview {
            let text = ([header] + ids.map { body + $0 }).joined(separator: "\n")
            return await store.reviewImport(data: Data(text.utf8), fileName: "synthetic-wechat.csv", isWechat: true)
        }
        let one = "1234567890123456789012346901", two = "1234567890123456789012346902"
        let first = await preview([one])
        #expect(store.submitImport(first) == nil)
        let overlap = await preview([one, two])
        #expect(overlap.duplicateRowCount == 1)
        #expect(store.submitImport(overlap, decision: .skipDuplicates) == nil)
        #expect(Set(store.entries.map(\.id)) == Set([one, two].compactMap(LedgerWechatFile.candidateEntryID)))
        let replay = await preview([one, two])
        #expect(replay.canSubmitReview)
        #expect(replay.duplicateRowCount == 2)

        let refund = "2026-11-16 12:00:00;服饰-退款;合成店;商品;收入;¥1.00;现金;退款成功;REFUND-1"
        let bytes = Data(("说明\n" + header.replacingOccurrences(of: ",", with: ";") + "\n" + refund).utf8)
        let unbound = await store.reviewImport(data: bytes, fileName: "refund.csv", isWechat: true)
        #expect(!unbound.canSubmitReview)
        let sourceID = try #require(LedgerWechatFile.candidateEntryID(one))
        var selection = LedgerImportReviewOptions().bound(to: unbound)
        selection.refundSources[3] = sourceID
        let wrong = await store.reviewImport(data: bytes + Data("\n".utf8), fileName: "refund.csv", isWechat: true, options: selection)
        #expect(!wrong.canSubmitReview)
        let bound = await store.reviewImport(data: bytes, fileName: "refund.csv", isWechat: true, options: selection)
        #expect(store.submitImport(bound) == nil)
        #expect(store.entries.first { $0.kind == .refund }?.sourceExpenseID == sourceID)
    }

    @Test func screenshotBatchWritesReceiptsAndEntriesAtomically() throws {
        let url = ledgerURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = try LedgerStartup.openLocalStore(at: url)
        let book = try #require(store.activeBookID)
        let account = try #require(store.selectableAccounts().first)
        let category = try #require(store.ordinaryEntryCategories.first { $0.kind == .expense && $0.parentID == nil })
        func row(_ identity: LedgerScreenshotRowIdentity) throws -> LedgerScreenshotRowPreview {
            try store.prepareScreenshotRow(identity, bookID: book, accountID: account.id, categoryID: category.id,
                kind: .expense, currency: "CNY", amountText: "1.23", dateText: "2026年11月15日 12:00:00", rateText: "")
        }
        let identity = LedgerScreenshotRowIdentity.manual(imageHash: String(repeating: "a", count: 64))
        let other = LedgerScreenshotRowIdentity(imageHash: String(repeating: "b", count: 64),
            recognitionHash: String(repeating: "c", count: 64), index: 0, count: 1)
        let a = try row(identity), b = try row(other)
        #expect(throws: (any Error).self) { try store.commitScreenshotRows([a, a], confirmedSimilarRows: [1]) }
        #expect(throws: (any Error).self) { try store.commitScreenshotRows([a, b], confirmedSimilarRows: []) }
        #expect(store.entries.isEmpty)
        #expect(store.screenshotRowStatus(identity, bookID: book) == .available)
        #expect(store.similarScreenshotRows([a, b]) == [1])
        try store.commitScreenshotRows([a, b], confirmedSimilarRows: [1])
        let reopened = try LedgerStartup.openLocalStore(at: url)
        #expect(reopened.entries.count == 2)
        #expect(reopened.screenshotRowStatus(identity, bookID: book) == .confirmed)
        #expect(reopened.screenshotRowStatus(other, bookID: book) == .confirmed)
        let before = try Data(contentsOf: url)
        #expect(throws: (any Error).self) { try reopened.commitScreenshotRows([a], confirmedSimilarRows: [0]) }
        let drift = LedgerScreenshotRowIdentity(imageHash: other.imageHash,
            recognitionHash: String(repeating: "d", count: 64), index: 0, count: 2)
        #expect(reopened.screenshotRowStatus(drift, bookID: book) == .layoutChanged)
        #expect(throws: (any Error).self) { try row(drift) }
        #expect(try Data(contentsOf: url) == before)
        #expect(reopened.importHistory.isEmpty)
    }
}
