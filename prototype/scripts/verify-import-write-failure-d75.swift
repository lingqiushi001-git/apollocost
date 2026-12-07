import Foundation

@main struct ImportWriteFailureCheck {
    @MainActor static func main() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("ApolloImportFailure-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        var doc = LedgerDocument.starter()
        let book = doc.books[0].id
        let account = doc.accounts[0].id
        let accountName = doc.accounts[0].name
        guard !accountName.contains(","), !accountName.contains("\n") else { fatalError("unexpected synthetic account name") }
        doc.accounts[0].openingBalanceMinor = 10_000
        let url = root.appendingPathComponent("ledger.json")
        try LedgerPersistence(fileURL: url).save(doc)
        let prefsURL = root.appendingPathComponent("ledger.preferences.json")
        let prefs = try LedgerFilePreferences(fileURL: prefsURL)
        guard prefs.set(book.uuidString, forKey: LedgerLocalPreferenceSnapshot.activeBookIDKey) else { fatalError("cannot set isolated active book") }
        let store = LedgerStore(fileURL: url, preferences: prefs)
        let before = try Data(contentsOf: url)
        let priorEntries = store.entries
        let priorBalance = store.balanceMinor(for: account)
        let priorHistory = store.importHistory
        let csv = "日期,类型,金额,一级分类,二级分类,账户1,账户2,备注,货币,标签\n2026年11月15日 12:00:00,支出,1.11,服饰,,\(accountName),,合成失败样本甲,CNY,\n2026年11月15日 12:01:00,支出,2.22,服饰,,\(accountName),,合成失败样本乙,CNY,\n"
        let preview = await store.previewCSVImport(data: Data(csv.replacingOccurrences(of: "\n", with: "\r\n").utf8), fileName: "合成失败恢复.csv")
        guard preview.canCommit && preview.stagedEntries.count == 2 else { fatalError("synthetic preview unexpectedly rejected: \(preview.errors)") }
        let parked = root.appendingPathComponent("parked-ledger.json")
        try fm.moveItem(at: url, to: parked)
        try fm.createDirectory(at: url, withIntermediateDirectories: false)
        guard let failure = store.commitCSVImport(preview) else { fatalError("commit unexpectedly succeeded while ledger path is a directory") }
        guard (try Data(contentsOf: parked)) == before, store.entries == priorEntries,
              store.balanceMinor(for: account) == priorBalance, store.importHistory == priorHistory else { fatalError("failed commit published partial state") }
        print("PASS: occupied ledger path rejected both-row commit; parked bytes, entries, balance and history unchanged; error=\(failure)")
        try fm.removeItem(at: url)
        try fm.moveItem(at: parked, to: url)
        guard store.commitCSVImport(preview) == nil else { fatalError("unchanged original could not retry") }
        guard store.entries.count == priorEntries.count + 2, store.balanceMinor(for: account) == priorBalance - 333,
              store.importHistory.count == priorHistory.count + 1 else { fatalError("retry did not commit exactly two rows") }
        let committed = try Data(contentsOf: url)
        guard store.commitCSVImport(preview) != nil, (try Data(contentsOf: url)) == committed else { fatalError("same preview committed twice") }
        let reopened = LedgerStore(fileURL: url, preferences: try LedgerFilePreferences(fileURL: prefsURL))
        guard reopened.entries.count == priorEntries.count + 2, reopened.balanceMinor(for: account) == priorBalance - 333,
              reopened.importHistory.count == priorHistory.count + 1 else { fatalError("reopen did not retain retry") }
        print("PASS: restored original committed exactly two rows once; duplicate rejected and entries, balance, history survived Store reopen")
    }
}
