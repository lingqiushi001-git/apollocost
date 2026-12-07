import Foundation

@main @MainActor enum BookPresetChecks {
    static func main() throws {
        var checks = 0
        func check(_ condition: @autoclosure () -> Bool, _ message: String) {
            guard condition() else { fatalError(message) }
            checks += 1
        }
        let catalog = URL(fileURLWithPath: CommandLine.arguments[1])
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("apollocost-presets-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let sourceBook = LedgerBook(name: "实验原账本")
        let account = LedgerAccount(name: "实验现金", openingBalanceMinor: 10000, bookID: sourceBook.id, kind: .cash)
        let category = LedgerCategory(bookID: sourceBook.id, name: "实验收入", kind: .income)
        let entry = LedgerEntry(date: Date(timeIntervalSince1970: 1794500000), kind: .income, amountMinor: 100, accountID: account.id, category: category.name, note: "独立虚构数据", bookID: sourceBook.id, categoryID: category.id)
        let initial = LedgerDocument(schemaVersion: 5, books: [sourceBook], accounts: [account], categories: [category], tags: [], entries: [entry])
        for index in ReferenceBookPresets.titles.indices {
            let path = root.appendingPathComponent("book-\(index).json")
            try LedgerPersistence(fileURL: path).save(initial)
            let store = LedgerStore(fileURL: path)
            let seedID = UUID()
            let seed = ReferenceBookPresets.categories(index: index, bookID: seedID, sourceURL: catalog)!
            check(!seed.isEmpty && seed.allSatisfy { $0.bookID == seedID }, "preset scope")
            check(Set(seed.map(\.id)).count == seed.count && seed.allSatisfy { child in child.parentID == nil || seed.contains { $0.id == child.parentID && $0.kind == child.kind } }, "preset hierarchy")
            check(seed.count == (index == 0 ? 60 : ReferenceBookPresets.counts[index]), "source preset category count")
            check(store.addBook(name: ReferenceBookPresets.titles[index], categoryPreset: { ReferenceBookPresets.categories(index: index, bookID: $0, sourceURL: catalog)! }) == nil, "create selected book type")
            let created = store.activeBookID!
            let persisted = try LedgerPersistence(fileURL: path).loadOrSeed()
            check(persisted.categories.filter { $0.bookID == created }.count == seed.count, "persist selected preset")
            check(persisted.entries == initial.entries && persisted.accounts == initial.accounts && persisted.categories.contains(category), "new book preserves existing accounting")
            check(store.entries.isEmpty && store.accounts.isEmpty && store.totalBalanceMinor == 0, "new book has independent empty ledger")
        }
        let path = root.appendingPathComponent("invalid.json")
        try LedgerPersistence(fileURL: path).save(initial)
        let store = LedgerStore(fileURL: path)
        for variant in ["empty", "wrong-book", "missing-parent", "wrong-kind", "duplicate-id"] {
            let bytes = try Data(contentsOf: path)
            let error = store.addBook(name: "实验无效分类", categoryPreset: { bookID in
                var row = LedgerCategory(bookID: bookID, name: "测试", kind: .expense)
                switch variant {
                case "empty": return []
                case "wrong-book": row.bookID = sourceBook.id
                case "missing-parent": row.parentID = UUID()
                case "wrong-kind": row.kind = .refund
                case "duplicate-id": return [row, row]
                default: break
                }
                return [row]
            })
            check(error != nil && (try? Data(contentsOf: path)) == bytes && store.books.count == 1, "invalid preset cannot write: " + variant)
        }
        check(ReferenceBookPresets.categories(index: 99, bookID: UUID(), sourceURL: catalog) == nil, "unknown preset fails")
        check(ReferenceBookPresets.categories(index: 0, bookID: UUID(), sourceURL: root.appendingPathComponent("missing.plist")) == nil, "missing catalog does not silently use another preset")
        print("PASS: \(checks) isolated book preset checks")
    }
}
