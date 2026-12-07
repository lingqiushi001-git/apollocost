import Foundation

@main struct RecordPreferenceCheck {
    @MainActor static func main() throws {
        let suite = "ApolloCostRecordPreferenceCheck-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        var count = 0
        func expect(_ value: Bool, _ title: String) {
            guard value else { fputs("FAIL: \(title)\n", stderr); exit(1) }
            count += 1
        }
        let preferences = RecordPreferences(defaults: defaults)
        expect(preferences.values.visibleOptions == ["账户", "标签", "手续费", "优惠"] && preferences.keys[14] == "删除", "reference default options and keyboard")
        for descending in [false, true] { for position in ["键盘右下", "键盘左下", "键盘右上"] {
            preferences.values.descendingNumbers = descending; preferences.values.deletePosition = position
            expect(preferences.keys.count == 16 && Set(preferences.keys).count == 16 && Set(preferences.keys.filter { Int($0) != nil }) == Set((0...9).map(String.init)), "keyboard settings preserve each number and action once")
        } }
        preferences.values.showsMultiply = false
        expect(preferences.keys.contains("+") && preferences.keys.contains("−") && !preferences.keys.contains("+ ×"), "operator visibility has matching keys")
        preferences.values.preciseTime = true
        expect(RecordPreferences(defaults: defaults).values.preciseTime, "settings survive fresh preference object")

        var document = LedgerDocument.starter()
        let book = document.books[0].id, a = document.accounts[0].id, b = document.accounts[1].id
        document.entries = [
            LedgerEntry(date: Date(timeIntervalSinceNow: -60), kind: .expense, amountMinor: 100, accountID: a, category: "餐饮", note: "虚构午餐", bookID: book),
            LedgerEntry(date: Date(), kind: .expense, amountMinor: 200, accountID: b, category: "服饰", note: "虚构服饰", bookID: book)]
        let url = root.appendingPathComponent("ledger.json")
        try LedgerPersistence(fileURL: url).save(document)
        let store = LedgerStore(fileURL: url), before = try Data(contentsOf: url)
        expect(preferences.recommendedAccount(store, kind: .expense, category: "餐饮", fallback: a) == b, "last account recommendation")
        preferences.values.recommendsCategoryAccount = true
        expect(preferences.recommendedAccount(store, kind: .expense, category: "餐饮", fallback: b) == a, "category recommendation before last record")
        preferences.values.expenseAccounts[book.uuidString] = b.uuidString
        expect(preferences.recommendedAccount(store, kind: .expense, category: "餐饮", fallback: a) == b, "explicit preferred account has priority")
        preferences.values.expenseAccounts[UUID().uuidString] = a.uuidString
        expect(preferences.recommendedAccount(store, kind: .expense, category: "餐饮", fallback: a) == b, "another book preference cannot override active book")
        expect(preferences.suggestedRemarks(store, query: "午餐") == ["虚构午餐"], "remark query stays within active store records")
        preferences.values.automaticRemarks = false
        expect(preferences.suggestedRemarks(store, query: "").isEmpty, "disabled automatic remark selection")
        expect(try Data(contentsOf: url) == before, "preferences do not post or edit bills")
        document.accounts[1].isHidden = true
        try LedgerPersistence(fileURL: url).save(document)
        let hidden = LedgerStore(fileURL: url)
        let priorVisibility = hidden.showsHiddenAccountsAndBills
        hidden.setShowsHiddenAccountsAndBills(false)
        preferences.values.automaticRemarks = true
        expect(preferences.suggestedRemarks(hidden, query: "服饰").isEmpty, "hidden bills cannot disclose remark suggestions")
        hidden.setShowsHiddenAccountsAndBills(priorVisibility)
        expect(preferences.recommendedAccount(hidden, kind: .expense, category: "餐饮", fallback: a) == a, "hidden preferred account is unavailable by default")
        preferences.values.allowsHiddenAccounts = true
        expect(preferences.recommendedAccount(hidden, kind: .expense, category: "餐饮", fallback: a) == b, "hidden account choice is explicit and local to record preferences")
        document.accounts[1].isArchived = true
        try LedgerPersistence(fileURL: url).save(document)
        expect(!preferences.accountChoices(LedgerStore(fileURL: url)).contains(where: { $0.id == b }), "archived accounts remain unavailable")

        document.accounts[1].isArchived = false
        document.accounts[1].selectableForRecords = false
        try LedgerPersistence(fileURL: url).save(document)
        let disabled = LedgerStore(fileURL: url)
        expect(!preferences.accountChoices(disabled).contains(where: { $0.id == b }), "disabled account excluded even with hidden-account permission")
        expect(preferences.accountChoices(disabled, selectedID: b).contains(where: { $0.id == b }), "disabled historical selection remains available for editing")
        expect(preferences.recommendedAccount(disabled, kind: .expense, category: "餐饮", fallback: b) == a, "recommendations cannot override disabled record choice")

        var malformed = RecordPreferenceValues()
        malformed.visibleOptions = ["未知", "标签", "标签"]; malformed.deletePosition = "未知"
        defaults.set(try JSONEncoder().encode(malformed), forKey: "ApolloCost.recordPreferences.v1")
        let cleaned = RecordPreferences(defaults: defaults)
        expect(cleaned.values.visibleOptions == ["标签"] && cleaned.values.deletePosition == "键盘右下", "invalid stored preferences are normalized")
        print("PASS: \(count) isolated record preference checks")
    }
}
