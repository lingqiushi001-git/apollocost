import Foundation
import Darwin

final class InMemoryPreferences: LedgerPreferenceStorage {
    var values: [String: Any] = [:]
    var lastErrorMessage: String? { nil }
    func object(forKey key: String) -> Any? { values[key] }
    func apply(updates: [String: Any], removing: Set<String>) -> Bool {
        for key in removing { values.removeValue(forKey: key) }
        for (key, value) in updates { values[key] = value }
        return true
    }
}

@main @MainActor enum SameDayOpeningRegression {
    static func main() throws {
        guard CommandLine.arguments.count == 2 else { print("usage: verify fixture.json"); exit(2) }
        let source = URL(fileURLWithPath: CommandLine.arguments[1])
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("apollo-cutoff-regression-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let path = scratch.appendingPathComponent("ledger.json")
        try FileManager.default.copyItem(at: source, to: path)
        let store = LedgerStore(fileURL: path, preferences: InMemoryPreferences())
        let book = UUID(uuidString:"9AA296BC-D516-4B0C-8D92-2609A2C40162")!
        let sourceID = UUID(uuidString:"A76E8382-8638-46DB-8468-F3F0A5E2C270")!
        let targetID = UUID(uuidString:"EE365A4F-0016-4D1E-AED0-AFB794442938")!
        let transferID = UUID(uuidString:"79BB23C7-040C-41BE-847D-6C843D0F6691")!
        store.selectBook(book)
        guard store.storageMessage == nil,
              let target = store.accounts.first(where: { $0.id == targetID }),
              let transfer = store.entries.first(where: { $0.id == transferID }) else {
            print("FAIL fixture did not load: \(store.storageMessage ?? "missing target or transfer")"); exit(2)
        }
        let rows = store.accountLedgerRows(targetID).filter { $0.entry.id == transferID }
        let targetBalance = store.balanceMinor(for: targetID)
        let sourceBalance = store.balanceMinor(for: sourceID)
        print("fixture opening=\(target.openingBalanceDate) transferDate=\(transfer.date) transferCreated=\(transfer.createdAt)")
        print("sourceCNY=\(sourceBalance) targetUSD=\(targetBalance) targetRows=\(rows.count) rowChange=\(rows.first?.change.map(String.init) ?? "nil") rowBalance=\(rows.first.map { String($0.balance) } ?? "nil")")
        var failures = 0
        func check(_ ok: Bool, _ label: String) { print("\(ok ? "PASS" : "FAIL") \(label)"); if !ok { failures += 1 } }
        check(transfer.foreignTransfer?.destinationAmountMinor == 100, "persisted destination is USD1")
        check(sourceBalance == 6034, "source account debits CNY8")
        check(targetBalance == 100, "destination account credits persisted USD1")
        check(rows.count == 1 && rows.first?.change == 100 && rows.first?.balance == 100, "destination row change and balance agree")
        let opts = LedgerAssetOwnerOptions(isMultiBookEnabled: true)
        check(store.assetDisplayBalanceMinor(for: targetID, options: opts) == 100, "asset display native balance includes same-day posting")
        check(store.assetDisplayBaseBalanceMinor(for: targetID, options: opts) == 800, "asset display converts USD1 at saved valuation")
        let displayRows = store.assetDisplayLedgerRows(for: targetID, options: opts).filter { $0.entry.id == transferID }
        check(displayRows.count == 1 && displayRows.first?.change == 100 && displayRows.first?.balance == 100, "asset display row agrees with native balance")
        let open = target.openingBalanceDate
        let dayAfter = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: open))!
        check(store.balanceMinor(for: targetID, asOf: open.addingTimeInterval(30)) == 0, "as-of after opening before entry excludes future recording")
        check(store.balanceMinor(for: targetID, asOf: transfer.createdAt.addingTimeInterval(1)) == 100, "as-of after recorded entry includes it")
        check(store.balanceMinor(for: targetID, asOf: dayAfter) == 100, "next-day cutoff includes same-day entry")
        let original = try LedgerPersistence(fileURL: source).loadOrSeed()
        func variant(_ name: String, mutate: (inout LedgerDocument, Int, Int) -> Void) throws -> LedgerStore {
            var doc = original
            guard let ai = doc.accounts.firstIndex(where: { $0.id == targetID }),
                  let ei = doc.entries.firstIndex(where: { $0.id == transferID }) else { fatalError("fixture missing") }
            mutate(&doc, ai, ei)
            let variantPath = scratch.appendingPathComponent(name + ".json")
            try LedgerPersistence(fileURL: variantPath).save(doc)
            let result = LedgerStore(fileURL: variantPath, preferences: InMemoryPreferences())
            result.selectBook(book)
            guard result.storageMessage == nil else { fatalError("variant \(name) failed: \(result.storageMessage!)") }
            return result
        }
        let nonzero = try variant("nonzero") { doc, ai, _ in doc.accounts[ai].openingBalanceMinor = 500 }
        check(nonzero.balanceMinor(for: targetID) == 600, "nonzero opening plus post-opening same-day USD1")
        check(nonzero.balanceMinor(for: targetID, asOf: open.addingTimeInterval(30)) == 500, "nonzero opening as-of before recording")
        let prior = try variant("prior-recorded") { doc, _, ei in
            doc.entries[ei].createdAt = open.addingTimeInterval(-60)
            doc.entries[ei].date = open.addingTimeInterval(10)
        }
        check(prior.balanceMinor(for: targetID) == 0, "same-day transaction already recorded before opening is excluded")
        let earlierDay = try variant("earlier-day") { doc, _, ei in doc.entries[ei].date = open.addingTimeInterval(-86400) }
        check(earlierDay.balanceMinor(for: targetID) == 0, "previous-day transaction remains excluded even if recorded later")
        let reset = try variant("reset-before-record") { doc, _, _ in
            let resetAt = open.addingTimeInterval(30)
            doc.entries.append(LedgerEntry(date: resetAt, kind: .balanceAdjustment, amountMinor: 200,
                accountID: targetID, category: "余额调整", note: "合成重置", bookID: book,
                currencyCode: "USD", createdAt: resetAt, updatedAt: resetAt))
        }
        check(reset.balanceMinor(for: targetID) == 300, "same-day entry recorded after balance reset adds to reset amount")
        let resetRows = reset.accountLedgerRows(targetID)
        check(resetRows.first(where: { $0.entry.id == transferID })?.balance == 300, "ledger ordering respects same-day reset before later recording")
        let reopened = LedgerStore(fileURL: path, preferences: InMemoryPreferences()); reopened.selectBook(book)
        check(reopened.balanceMinor(for: targetID) == 100, "reopen preserves corrected destination balance")
        let now = Date()
        let opening = now.addingTimeInterval(-60)
        if Calendar.current.isDate(now, inSameDayAs: opening) {
            let overflowBook = LedgerBook(name: "合成溢出账本")
            let overflowSource = LedgerAccount(name: "合成来源", openingBalanceMinor: 0, bookID: overflowBook.id)
            let overflowTarget = LedgerAccount(name: "合成上限目标", openingBalanceMinor: Int64.max,
                bookID: overflowBook.id, openingBalanceDate: opening)
            let transferCategory = LedgerCategory(bookID: overflowBook.id, name: "转账", kind: .transfer)
            let overflowDoc = LedgerDocument(books: [overflowBook], accounts: [overflowSource, overflowTarget],
                categories: [transferCategory], tags: [], entries: [])
            let overflowPath = scratch.appendingPathComponent("overflow.json")
            try LedgerPersistence(fileURL: overflowPath).save(overflowDoc)
            let overflowStore = LedgerStore(fileURL: overflowPath, preferences: InMemoryPreferences())
            overflowStore.selectBook(overflowBook.id)
            let oldBytes = try Data(contentsOf: overflowPath)
            let draft = overflowStore.makeDraft(kind: .transfer)
            draft.fromAccountID = overflowSource.id; draft.toAccountID = overflowTarget.id
            draft.amountText = "0.01"; draft.date = Calendar.current.startOfDay(for: now)
            draft.category = transferCategory.name; draft.note = "合成溢出拒写"
            let error = overflowStore.save(draft)
            let afterBytes = try Data(contentsOf: overflowPath)
            check(error != nil && oldBytes == afterBytes, "same-day target overflow rejects atomically without disk change")
        } else { print("SKIP overflow fixture crosses midnight") }
        print("\(failures) failure(s); fixture isolated; source unchanged")
        if failures != 0 { exit(1) }
    }
}
