import Foundation

@main @MainActor enum CategoryManagementChecks {
    static func main() throws {
        var checks = 0
        func check(_ value: @autoclosure () -> Bool, _ message: String) { guard value() else { fatalError(message) }; checks += 1 }
        let rootURL = FileManager.default.temporaryDirectory.appendingPathComponent("apollocost-category-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }
        let path = rootURL.appendingPathComponent("fictional.json")
        if CommandLine.arguments.contains("--split-migration") {
            try checkSplitMigration(at: path)
            return
        }
        let now = ISO8601DateFormatter().date(from: "2026-11-12T20:00:00Z")!
        var book = LedgerBook(name: "实验分类甲", createdAt: now)
        let other = LedgerBook(name: "实验分类乙", createdAt: now)
        let parent = LedgerCategory(bookID: book.id, name: "餐饮", kind: .expense)
        let child = LedgerCategory(bookID: book.id, name: "三餐", kind: .expense, parentID: parent.id)
        let transport = LedgerCategory(bookID: book.id, name: "交通", kind: .expense, sortOrder: 1)
        let unused = LedgerCategory(bookID: book.id, name: "虚构待删", kind: .expense, sortOrder: 2)
        let unusedChild = LedgerCategory(bookID: book.id, name: "虚构待删子", kind: .expense, parentID: unused.id)
        let foreign = LedgerCategory(bookID: other.id, name: "另账分类", kind: .expense)
        let account = LedgerAccount(name: "实验账户", openingBalanceMinor: 10000, bookID: book.id)
        let entry = LedgerEntry(date: now, kind: .expense, amountMinor: 1200, accountID: account.id, category: child.name, note: "虚构分类检验", bookID: book.id, categoryID: child.id)
        let split = LedgerEntry(date: now, kind: .expense, amountMinor: 200, category: "多分类", note: "虚构拆分", bookID: book.id, splitLines: [LedgerSplitLine(accountID: account.id, categoryID: child.id, category: child.name, amountMinor: 200)])
        let legacy = LedgerEntry(date: now, kind: .expense, amountMinor: 100, accountID: account.id, category: transport.name, note: "旧格式虚构", bookID: book.id)
        book.categoryBudgets = [LedgerCategoryBudget(categoryID: unusedChild.id, amountMinor: 100)]
        book.periodBudgets = [LedgerPeriodBudget(cycle: .month, periodKey: "2026-11-01", totalMinor: 1000, categories: [LedgerCategoryBudget(categoryID: unused.id, amountMinor: 100)], excludedCategoryIDs: [unusedChild.id])]
        let document = LedgerDocument(schemaVersion: 5, books: [book,other], accounts: [account], categories: [parent,child,transport,unused,unusedChild,foreign], tags: [], entries: [entry,split,legacy])
        try LedgerPersistence(fileURL: path).save(document)
        let store = LedgerStore(fileURL: path); store.selectBook(book.id)
        let balance = store.balanceMinor(for: account.id)
        store.saveCategory(id: child.id, name: "虚构午餐", kind: .expense, parentID: parent.id, symbolName: "food_17", colorHex: "#FF8D27")
        check(store.taxonomyMessage == "分类已更新。", "category rename succeeds")
        check(store.entries.first { $0.id == entry.id }?.category == "虚构午餐" && store.entries.first { $0.id == split.id }?.splitLines.first?.category == "虚构午餐", "rename updates both direct and split-line names")
        check(store.balanceMinor(for: account.id) == balance, "rename preserves balance")
        let afterRename = try LedgerPersistence(fileURL: path).loadOrSeed()
        check(afterRename.entries.allSatisfy { current in document.entries.contains { old in old.id == current.id && old.amountMinor == current.amountMinor && old.date == current.date && old.accountID == current.accountID && old.splitLines.map(\.amountMinor) == current.splitLines.map(\.amountMinor) } }, "rename preserves money, dates and account endpoints")
        store.saveCategory(id: child.id, name: "虚构午餐", kind: .expense, parentID: transport.id, symbolName: "food_17", colorHex: "#FF8D27")
        check(store.categories.first { $0.id == child.id }?.parentID == transport.id && store.categories.first { $0.id == child.id }?.sortOrder == 0, "reparent appends existing category to target siblings")
        let hierarchyReload = LedgerStore(fileURL: path);hierarchyReload.selectBook(book.id)
        check(hierarchyReload.categories.first { $0.id == child.id }?.parentID == transport.id, "hierarchy change survives reload")
        check(store.entries == afterRename.entries && store.accounts == afterRename.accounts && store.activeBook?.categoryBudgets == book.categoryBudgets, "hierarchy change retains financial records accounts and budget identity")
        let rootOrder = store.categories.filter { $0.parentID == nil && $0.kind == .expense }.map(\.sortOrder).max()!
        store.saveCategory(id: child.id, name: "虚构午餐", kind: .expense, symbolName: "food_17", colorHex: "#FF8D27")
        check(store.categories.first { $0.id == child.id }?.parentID == nil && store.categories.first { $0.id == child.id }?.sortOrder == rootOrder + 1, "promotion appends after existing primary categories")
        let promotedBytes = try Data(contentsOf: path)
        store.saveCategory(id: child.id, name: "虚构午餐", kind: .expense, parentID: child.id, symbolName: "food_17", colorHex: "#FF8D27")
        check((try? Data(contentsOf: path)) == promotedBytes, "self-parent cycle rejected with no write")
        store.saveCategory(id: child.id, name: "虚构午餐", kind: .expense, parentID: parent.id, symbolName: "food_17", colorHex: "#FF8D27")
        let hierarchyRestored = try LedgerPersistence(fileURL: path).loadOrSeed()
        let hierarchyEncoder = JSONEncoder();hierarchyEncoder.outputFormatting = .sortedKeys
        let hierarchyRestoredBytes = try hierarchyEncoder.encode(hierarchyRestored), hierarchyOriginalBytes = try hierarchyEncoder.encode(afterRename)
        check(hierarchyRestoredBytes == hierarchyOriginalBytes, "reparent promotion roundtrip restores complete document exactly")
        check(store.balanceMinor(for: account.id) == balance, "hierarchy changes never alter account balance")
        let colorBefore = try Data(contentsOf: path)
        check(store.recolorCategories([parent.id, child.id], colorHex: "#53AFF0") == nil, "selected primary and child recolor together")
        let colored = try LedgerPersistence(fileURL: path).loadOrSeed()
        check(colored.categories.filter { [parent.id,child.id].contains($0.id) }.allSatisfy { $0.colorHex == "#53AFF0" } && colored.entries == afterRename.entries && colored.accounts == afterRename.accounts, "recolor only changes selected metadata, never financial records")
        let coloredBytes = try Data(contentsOf: path)
        check(store.recolorCategories([parent.id, foreign.id], colorHex: "#123456") != nil && (try? Data(contentsOf: path)) == coloredBytes, "foreign member rejects complete color transaction")
        check(store.recolorCategories([parent.id], colorHex: "#XYZXYZ") != nil && (try? Data(contentsOf: path)) == coloredBytes, "invalid color rejected without write")
        check(store.recolorCategories([], colorHex: "#123456") != nil && (try? Data(contentsOf: path)) == coloredBytes, "empty color selection rejected")
        check(store.recolorCategories([parent.id, child.id], colorHex: "#53AFF0") == nil && (try? Data(contentsOf: path)) == coloredBytes, "no-op recolor is byte-preserving")
        check(store.recolorCategories([parent.id], colorHex: parent.colorHex) == nil && store.recolorCategories([child.id], colorHex: "#FF8D27") == nil && (try? Data(contentsOf: path)) == colorBefore, "restoring colors restores complete document bytes")
        let stable = try Data(contentsOf: path)
        store.saveCategory(id: parent.id, name: parent.name, kind: .expense, parentID: transport.id)
        check(store.taxonomyMessage == "已有二级分类的一级分类不能调整为二级分类。" && (try? Data(contentsOf: path)) == stable, "third hierarchy level rejected without write")
        store.saveCategory(id: foreign.id, name: "不可跨账", kind: .expense)
        check(store.taxonomyMessage == "找不到当前账本中的分类。" && (try? Data(contentsOf: path)) == stable, "foreign identity cannot create a local replacement")
        store.saveCategory(id: UUID(), name: "未知分类", kind: .expense)
        check((try? Data(contentsOf: path)) == stable, "unknown edit identity cannot append")
        store.saveCategory(id: child.id, name: " ", kind: .expense, parentID: parent.id)
        check((try? Data(contentsOf: path)) == stable, "blank rename rejected")
        store.saveCategory(id: child.id, name: transport.name, kind: .expense, parentID: parent.id)
        check((try? Data(contentsOf: path)) == stable, "duplicate rename rejected")
        check(store.deleteUnusedCategory(parent.id) != nil && (try? Data(contentsOf: path)) == stable, "referenced parent and child cannot be deleted")
        check(store.deleteUnusedCategory(transport.id) != nil && (try? Data(contentsOf: path)) == stable, "legacy name-only reference also protects category")
        check(store.deleteUnusedCategory(foreign.id) != nil && (try? Data(contentsOf: path)) == stable, "foreign category deletion rejected")
        store.setCategoryArchived(parent.id, archived: true)
        check(store.categories.first { $0.id == parent.id }?.isArchived == true && store.categories.first { $0.id == child.id }?.isArchived == true, "parent archival includes descendants")
        let archivedBytes = try Data(contentsOf: path)
        store.setCategoryArchived(child.id, archived: false)
        check((try? Data(contentsOf: path)) == archivedBytes, "cannot restore child under archived parent")
        store.setCategoryArchived(parent.id, archived: false)
        check(store.categories.first { $0.id == parent.id }?.isArchived == false && store.categories.first { $0.id == child.id }?.isArchived == false && store.balanceMinor(for: account.id) == balance, "restore retains original accounting")
        let unusedBefore = try Data(contentsOf: path)
        check(store.deleteUnusedCategory(unused.id) == "已包含二级分类，无法删除" && (try? Data(contentsOf: path)) == unusedBefore, "source-observed unused child blocks primary deletion without writes")
        check(store.deleteUnusedCategory(unusedChild.id) == nil, "unused child can be deleted separately")
        check(store.categories.contains { $0.id == unused.id }, "child deletion retains its primary category")
        check(store.deleteUnusedCategory(unused.id) == nil, "primary deletion succeeds after unused child removed")
        let deleted = try LedgerPersistence(fileURL: path).loadOrSeed()
        check(!deleted.categories.contains { [unused.id,unusedChild.id].contains($0.id) }, "both unused identities removed")
        check(deleted.books.first { $0.id == book.id }?.categoryBudgets?.isEmpty == true && deleted.books.first { $0.id == book.id }?.periodBudgets?.first?.categories.isEmpty == true && deleted.books.first { $0.id == book.id }?.periodBudgets?.first?.excludedCategoryIDs?.isEmpty == true, "deleted identities removed from all budget snapshots")
        check(Dictionary(uniqueKeysWithValues: deleted.entries.map { ($0.id,$0) }) == Dictionary(uniqueKeysWithValues: afterRename.entries.map { ($0.id,$0) }) && deleted.accounts == document.accounts && deleted.books.first { $0.id == other.id } == other, "delete leaves finance and other book metadata unchanged")
        store.saveCategory(id: nil, name: "筛选保留", kind: .expense)
        let retained = store.categories.first { $0.name == "筛选保留" }!
        check(store.saveFilter(LedgerFilterPreset(bookID: book.id, name: "虚构方案", categoryID: retained.id)) == nil, "fictional saved filter")
        let filterBytes = try Data(contentsOf: path)
        check(store.deleteUnusedCategory(retained.id) != nil && (try? Data(contentsOf: path)) == filterBytes, "saved filter protects referenced identity")
        let sortPath = rootURL.appendingPathComponent("sort-fiction.json");var sortSeed = document
        for i in sortSeed.categories.indices { if sortSeed.categories[i].id == parent.id { sortSeed.categories[i].sortOrder = 100 };if sortSeed.categories[i].id == transport.id { sortSeed.categories[i].sortOrder = 300 };if sortSeed.categories[i].id == unused.id { sortSeed.categories[i].sortOrder = 900 } }
        try LedgerPersistence(fileURL: sortPath).save(sortSeed);let sorter = LedgerStore(fileURL: sortPath);sorter.selectBook(book.id)
        let sortBytes = try Data(contentsOf: sortPath)
        check(sorter.saveCategoryOrder([parent.id,transport.id,unused.id], kind: .expense, parentID: nil) == nil && (try? Data(contentsOf: sortPath)) == sortBytes, "no-op sorting preserves exact original file")
        check(sorter.saveCategoryOrder([unused.id,transport.id,parent.id], kind: .expense, parentID: nil) == nil, "root category drag order commits atomically")
        check(sorter.categories.filter { $0.parentID == nil }.sorted { $0.sortOrder < $1.sortOrder }.map(\.id) == [unused.id,transport.id,parent.id] && sorter.categories.first { $0.id == parent.id }?.sortOrder == 900, "requested order reuses original sparse slots")
        let sortReload = LedgerStore(fileURL: sortPath);sortReload.selectBook(book.id)
        check(sortReload.categories.filter { $0.parentID == nil }.sorted { $0.sortOrder < $1.sortOrder }.map(\.id) == [unused.id,transport.id,parent.id], "category order persists after restart")
        let writtenSort = try Data(contentsOf: sortPath)
        check(sorter.saveCategoryOrder([unused.id,unused.id,parent.id], kind: .expense, parentID: nil) != nil && sorter.saveCategoryOrder([foreign.id,transport.id,parent.id], kind: .expense, parentID: nil) != nil && sorter.saveCategoryOrder([child.id], kind: .expense, parentID: nil) != nil && (try? Data(contentsOf: sortPath)) == writtenSort, "duplicate foreign and different-level category order rejected without writes")
        check(sorter.saveCategoryOrder([parent.id,transport.id,unused.id], kind: .expense, parentID: nil) == nil, "reverse move restores requested original order")
        let sortRestored = try LedgerPersistence(fileURL: sortPath).loadOrSeed()
        check(Dictionary(uniqueKeysWithValues: sortRestored.categories.map { ($0.id,$0) }) == Dictionary(uniqueKeysWithValues: sortSeed.categories.map { ($0.id,$0) }) && sortRestored.entries == sortSeed.entries && sortRestored.accounts == sortSeed.accounts && sortRestored.books == sortSeed.books, "restore preserves child foreign category and all finance objects exactly")
        let sortFailureCategories = sorter.categories
        try FileManager.default.removeItem(at: sortPath);try FileManager.default.createDirectory(at: sortPath, withIntermediateDirectories: false)
        check(sorter.saveCategoryOrder([unused.id,transport.id,parent.id], kind: .expense, parentID: nil) != nil && sorter.categories == sortFailureCategories, "failed category reorder never publishes new positions")

        let bulkPath = rootURL.appendingPathComponent("bulk-fiction.json")
        var bulkSeed = document
        let splitIndex = bulkSeed.entries.firstIndex { $0.id == split.id }!
        bulkSeed.entries[splitIndex].amountMinor = 300
        bulkSeed.entries[splitIndex].splitLines.append(LedgerSplitLine(accountID: account.id, categoryID: transport.id, category: transport.name, amountMinor: 100))
        try LedgerPersistence(fileURL: bulkPath).save(bulkSeed)
        let bulk = LedgerStore(fileURL: bulkPath);bulk.selectBook(book.id)
        var bulkBaseline = try Data(contentsOf: bulkPath)
        let bulkBalance = bulk.balanceMinor(for: account.id)
        check(bulk.archiveCategories([unused.id]) == nil && bulk.categories.filter { [unused.id,unusedChild.id].contains($0.id) }.allSatisfy(\.isArchived), "bulk archive expands a selected parent to its children")
        let bulkArchived = try Data(contentsOf: bulkPath)
        check(bulk.archiveCategories([unused.id, foreign.id]) != nil && (try? Data(contentsOf: bulkPath)) == bulkArchived, "foreign member rejects whole archive transaction")
        check(bulk.archiveCategories([unused.id], archived: false) == nil, "bulk restore completes")
        let bulkRestored = try LedgerPersistence(fileURL: bulkPath).loadOrSeed()
        check(Dictionary(uniqueKeysWithValues: bulkRestored.categories.map { ($0.id,$0) }) == Dictionary(uniqueKeysWithValues: bulkSeed.categories.map { ($0.id,$0) }) && bulkRestored.entries == bulkSeed.entries && bulkRestored.accounts == bulkSeed.accounts && Dictionary(uniqueKeysWithValues: bulkRestored.books.map { ($0.id,$0) }) == Dictionary(uniqueKeysWithValues: bulkSeed.books.map { ($0.id,$0) }), "bulk restore preserves every original object; persistence may reorder book arrays")
        bulkBaseline = try Data(contentsOf: bulkPath)
        check(bulk.deleteUnusedCategories([unused.id]) != nil && (try? Data(contentsOf: bulkPath)) == bulkBaseline, "unselected child protects parent in bulk delete")
        check(bulk.deleteUnusedCategories([unused.id,foreign.id]) != nil && (try? Data(contentsOf: bulkPath)) == bulkBaseline, "foreign selection rejects complete bulk deletion")
        check(bulk.deleteUnusedCategories([unused.id,parent.id,child.id]) != nil && (try? Data(contentsOf: bulkPath)) == bulkBaseline, "referenced member prevents partial deletion of unused peers")
        check(bulk.migrateCategoryRecords([child.id], to: transport.id) == nil, "category migration commits direct and selected split references")
        let migrated = try LedgerPersistence(fileURL: bulkPath).loadOrSeed()
        check(migrated.entries.first { $0.id == entry.id }?.categoryID == transport.id && migrated.entries.first { $0.id == split.id }?.splitLines.first?.categoryID == transport.id, "migration updates the exact selected category identities")
        check(migrated.entries.first { $0.id == split.id }?.splitLines.last == bulkSeed.entries[splitIndex].splitLines.last && Dictionary(uniqueKeysWithValues: migrated.categories.map { ($0.id,$0) }) == Dictionary(uniqueKeysWithValues: bulkSeed.categories.map { ($0.id,$0) }) && migrated.accounts == bulkSeed.accounts && bulk.balanceMinor(for: account.id) == bulkBalance, "migration preserves other split lines categories accounts and balance")
        check(zip(migrated.entries,bulkSeed.entries).allSatisfy { current,old in current.id == old.id && current.amountMinor == old.amountMinor && current.date == old.date && current.accountID == old.accountID && current.splitLines.map(\.amountMinor) == old.splitLines.map(\.amountMinor) && current.sourceExpenseID == old.sourceExpenseID }, "migration retains all money dates source links and endpoints")
        let migratedBytes = try Data(contentsOf: bulkPath)
        check(bulk.migrateCategoryRecords([foreign.id], to: transport.id) != nil && (try? Data(contentsOf: bulkPath)) == migratedBytes, "foreign source migration rejects without mutation")
        check(bulk.migrateCategoryRecords([child.id], to: transport.id) == nil && (try? Data(contentsOf: bulkPath)) == migratedBytes, "repeat empty migration is byte preserving")
        check(bulk.deleteUnusedCategories([unused.id,unusedChild.id]) == nil, "selected unused parent and child delete atomically")
        let bulkDeleted = try LedgerPersistence(fileURL: bulkPath).loadOrSeed()
        check(!bulkDeleted.categories.contains { [unused.id,unusedChild.id].contains($0.id) } && bulkDeleted.entries == migrated.entries && bulk.balanceMinor(for: account.id) == bulkBalance, "bulk deletion retains complete financial records")
        check(bulkDeleted.books.first { $0.id == book.id }?.categoryBudgets?.isEmpty == true && bulkDeleted.books.first { $0.id == book.id }?.periodBudgets?.first?.excludedCategoryIDs?.isEmpty == true, "bulk deletion removes stale budget references")
        let bulkBeforeFailure = bulk.categories, bulkEntriesBeforeFailure = bulk.entries
        try FileManager.default.removeItem(at: bulkPath);try FileManager.default.createDirectory(at: bulkPath, withIntermediateDirectories: false)
        check(bulk.archiveCategories([parent.id]) != nil && bulk.categories == bulkBeforeFailure, "failed bulk archive restores all published categories")
        check(bulk.migrateCategoryRecords([transport.id], to: parent.id) != nil && bulk.entries == bulkEntriesBeforeFailure, "failed migration restores complete direct and split records")
        check(bulk.deleteUnusedCategories([child.id]) != nil && bulk.categories == bulkBeforeFailure, "failed bulk delete publishes no removal")

        let preflightPath = rootURL.appendingPathComponent("delete-preflight-fiction.json")
        try LedgerPersistence(fileURL: preflightPath).save(document)
        let preflight = LedgerStore(fileURL: preflightPath);preflight.selectBook(book.id)
        let preflightBytes = try Data(contentsOf: preflightPath)
        check(preflight.categoryDeletionError([parent.id,child.id,transport.id,unused.id,unusedChild.id]) == "请至少保留一个类型" && (try? Data(contentsOf: preflightPath)) == preflightBytes, "batch deletion retains at least one primary type before any confirmation")
        check(preflight.categoryDeletionError([unused.id]) == "请先选中一级分类下的全部二级分类" && (try? Data(contentsOf: preflightPath)) == preflightBytes, "missing child selection is rejected before a delete prompt")
        check(preflight.categoryDeletionError([parent.id,child.id]) == "选择的分类中有账单，请先迁移账单后删除" && (try? Data(contentsOf: preflightPath)) == preflightBytes, "referenced selection rejects without code confirmation or mutation")
        preflight.setCategoryArchived(unusedChild.id, archived: true)
        let preflightArchivedBytes = try Data(contentsOf: preflightPath)
        check(preflight.categoryDeletionError([unused.id]) == "该分类下存在已归档的二级分类，无法删除，是否执行归档操作？" && (try? Data(contentsOf: preflightPath)) == preflightArchivedBytes, "archived child routes to archive alternative without deleting objects")
        check(preflight.deleteUnusedCategories([unused.id,unusedChild.id]) != nil && (try? Data(contentsOf: preflightPath)) == preflightArchivedBytes, "direct API cannot bypass the archived-child delete protection")

        let legacySplitPath = rootURL.appendingPathComponent("legacy-split-fiction.json")
        var legacySplitSeed = document
        let legacySplit = LedgerEntry(date: now, kind: .expense, amountMinor: 200, category: "多分类", note: "虚构旧格式拆分", bookID: book.id, splitLines: [LedgerSplitLine(accountID: account.id, category: unusedChild.name, amountMinor: 200)])
        legacySplitSeed.entries.append(legacySplit);try LedgerPersistence(fileURL: legacySplitPath).save(legacySplitSeed)
        let legacySplitStore = LedgerStore(fileURL: legacySplitPath);legacySplitStore.selectBook(book.id)
        let legacySplitBytes = try Data(contentsOf: legacySplitPath)
        check(legacySplitStore.deleteUnusedCategory(unusedChild.id) != nil && (try? Data(contentsOf: legacySplitPath)) == legacySplitBytes, "name-only legacy split reference protects single category deletion")
        check(legacySplitStore.deleteUnusedCategories([unused.id,unusedChild.id]) != nil && (try? Data(contentsOf: legacySplitPath)) == legacySplitBytes, "name-only legacy split reference blocks whole bulk deletion")
        check(legacySplitStore.migrateCategoryRecords([unusedChild.id], to: transport.id) == nil && legacySplitStore.entries.first { $0.id == legacySplit.id }?.splitLines.first?.categoryID == transport.id && legacySplitStore.entries.first { $0.id == legacySplit.id }?.splitLines.first?.amountMinor == 200, "legacy split migration assigns destination identity without altering amount")

        let beforeFailure = store.categories
        try FileManager.default.removeItem(at: path); try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false)
        store.saveCategory(id: retained.id, name: "不应发布", kind: .expense)
        check(store.categories == beforeFailure, "failed rename rolls back published model")
        check(store.deleteUnusedCategory(retained.id) != nil && store.categories == beforeFailure, "failed deletion cannot publish")
        check(store.recolorCategories([retained.id], colorHex: "#135790") != nil && store.categories == beforeFailure, "failed color save rolls back every selected category")
        print("PASS: \(checks) isolated category management checks")
    }

    private static func checkSplitMigration(at path: URL) throws {
        func require(_ condition: @autoclosure () throws -> Bool, _ label: String) throws {
            guard try condition() else {
                throw NSError(domain: "CategoryMigrationCheck", code: 1, userInfo: [NSLocalizedDescriptionKey: label])
            }
            print("PASS: \(label)")
        }

        let book = LedgerBook(name: "虚构组合付款账本")
        let other = LedgerBook(name: "虚构对照账本", sortOrder: 1)
        let first = LedgerAccount(name: "虚构付款 A", openingBalanceMinor: 1_000, bookID: book.id)
        let second = LedgerAccount(name: "虚构付款 B", openingBalanceMinor: 2_000, bookID: book.id)
        let outside = LedgerAccount(name: "虚构对照账户", openingBalanceMinor: 3_000, bookID: other.id)
        let source = LedgerCategory(bookID: book.id, name: "虚构待迁分类", kind: .expense)
        let destination = LedgerCategory(bookID: book.id, name: "虚构目标分类", kind: .expense)
        let outsideCategory = LedgerCategory(bookID: other.id, name: source.name, kind: .expense)
        let unchanged = LedgerEntry(date: Date(timeIntervalSince1970: 1_700_000_000), kind: .expense, amountMinor: 125,
                                    accountID: outside.id, category: outsideCategory.name, note: "虚构对照流水",
                                    bookID: other.id, categoryID: outsideCategory.id)
        let persistence = LedgerPersistence(fileURL: path)
        try persistence.save(LedgerDocument(books: [book, other], accounts: [first, second, outside],
                                             categories: [source, destination, outsideCategory], tags: [], entries: [unchanged]))
        let suite = "ApolloCost.SplitCategoryMigration." + UUID().uuidString
        let preferences = UserDefaults(suiteName: suite)!
        defer { preferences.removePersistentDomain(forName: suite) }
        let store = LedgerStore(fileURL: path, preferences: preferences)
        store.selectBook(book.id)
        let draft = store.makeDraft(kind: .expense)
        draft.selectCategory(source)
        draft.amountText = "3.75"
        draft.isSplitPayment = true
        draft.splitLines = [.init(accountID: first.id, amountText: "1.50"), .init(accountID: second.id, amountText: "2.25")]
        try require(store.save(draft) == nil, "a two-account split can be saved through the record form")
        let saved = try persistence.loadOrSeed()
        let original = saved.entries.first { $0.bookID == book.id }!
        try require(original.categoryID == source.id && original.splitLines.map(\.categoryID) == [source.id, source.id],
                    "a real split payment uses its category on the bill and both allocations")
        try require(store.migrateCategoryRecords([source.id], to: destination.id) == nil, "category migration commits")
        var expected = original
        expected.categoryID = destination.id
        expected.category = destination.name
        for index in expected.splitLines.indices {
            expected.splitLines[index].categoryID = destination.id
            expected.splitLines[index].category = destination.name
        }
        let migrated = try persistence.loadOrSeed()
        try require(migrated.entries.first { $0.id == original.id } == expected,
                    "migration updates the main bill and each allocation while preserving all other fields")
        try require(migrated.entries.first { $0.id == unchanged.id } == unchanged && migrated.accounts == saved.accounts &&
                    store.balanceMinor(for: first.id) == 850 && store.balanceMinor(for: second.id) == 1_775,
                    "both split balances and the other book are unchanged by migration")
        let migratedBytes = try Data(contentsOf: path)
        try require(store.migrateCategoryRecords([source.id], to: destination.id) == nil &&
                    (try Data(contentsOf: path)) == migratedBytes, "repeating the same migration performs no write")
        try require(store.categoryDeletionError([source.id]) == nil && store.deleteUnusedCategories([source.id]) == nil,
                    "the old category can be deleted after all references have moved")
        let reopened = LedgerStore(fileURL: path, preferences: preferences)
        reopened.selectBook(book.id)
        try require(reopened.entries == [expected] && !reopened.categories.contains { $0.id == source.id },
                    "restart retains the migrated split and does not restore its old category")
        let backup = path.deletingLastPathComponent().appendingPathComponent("fictional-split-backup.json")
        try require(reopened.exportBackup(to: backup) == nil &&
                    (try LedgerBackupRestore.prepare(backup)).preview.warnings.isEmpty,
                    "the migrated bill and its allocations pass complete backup preflight")
    }
}
