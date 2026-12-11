import Foundation
import Combine

@main @MainActor enum BatchBoundaryChecks {
    static func main() throws {
        var count = 0
        func check(_ value: @autoclosure () -> Bool, _ message: String) {
            precondition(value(), message); count += 1
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("apollocost-batch-boundaries-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        if CommandLine.arguments.contains("--book-scope") {
            try checkBookScope(in: root)
            return
        }
        if CommandLine.arguments.contains("--search-selection") {
            checkSearchSelection()
            return
        }
        if CommandLine.arguments.contains("--batch-write-selection") {
            try checkBatchWriteSelection(in: root)
            return
        }
        if CommandLine.arguments.contains("--related-book-scope") {
            try checkRelatedBookScope(in: root)
            return
        }
        if CommandLine.arguments.contains("--detail-book-scope") {
            try checkDetailBookScope(in: root)
            return
        }
        if CommandLine.arguments.contains("--window-detail-scope") {
            try checkWindowDetailScope(in: root)
            return
        }
        if CommandLine.arguments.contains("--move-category-scope") {
            try checkMoveCategoryScope(in: root)
            return
        }
        if CommandLine.arguments.contains("--batch-persistence-scope") {
            try checkBatchPersistenceScope(in: root)
            return
        }
        if CommandLine.arguments.contains("--batch-metadata-scope") {
            try checkBatchMetadataScope(in: root)
            return
        }
        let date = Date(timeIntervalSince1970: 1794686400)
        let book = LedgerBook(name: "实验边界甲"), other = LedgerBook(name: "实验边界乙")
        let income = LedgerCategory(bookID: book.id, name: "实验收入", kind: .income)
        let expense = LedgerCategory(bookID: book.id, name: "实验支出", kind: .expense)
        var from = LedgerAccount(name: "实验原账户", openingBalanceMinor: 0, bookID: book.id)
        var to = LedgerAccount(name: "实验目标账户", openingBalanceMinor: Int64.max - 50, bookID: book.id)
        from.includesInAssets = false; to.includesInAssets = false
        let keep = LedgerEntry(date: date, kind: .income, amountMinor: 7, category: "实验保留", note: "实验其他账本保留", bookID: other.id)
        let row = LedgerEntry(date: date, kind: .income, amountMinor: 100, accountID: from.id, category: income.name, note: "实验转入上限", bookID: book.id, categoryID: income.id)
        let dormant = LedgerAccount(name: "实验未使用美元零账户", openingBalanceMinor: 0, bookID: book.id, currencyCode: "USD")
        let seed = LedgerDocument(books: [book, other], accounts: [from, to, dormant], categories: [income, expense], tags: [], entries: [row, keep])
        func prepare(_ name: String, _ value: LedgerDocument) throws -> (LedgerStore, URL, LedgerDocument) {
            let path = root.appendingPathComponent(name + ".json")
            try LedgerPersistence(fileURL: path).save(value)
            let baseline = try LedgerPersistence(fileURL: path).loadOrSeed()
            let store = LedgerStore(fileURL: path); store.selectBook(book.id)
            check(store.storageMessage == nil, name + " loads without changing fixture")
            return (store, path, baseline)
        }
        let (accountStore, accountPath, _) = try prepare("account-overflow", seed)
        let accountBytes = try Data(contentsOf: accountPath), accountRows = accountStore.entries
        var accountPublications = 0
        let accountObserver = accountStore.$entries.dropFirst().sink { _ in accountPublications += 1 }
        defer { accountObserver.cancel() }
        if CommandLine.arguments.contains("--probe-before-fix") {
            let error = accountStore.batchUpdateAccount(entryIDs: [row.id], accountID: to.id)
            let after = try LedgerPersistence(fileURL: accountPath).loadOrSeed()
            print("BEFORE-FIX batch account overflow accepted=\(error == nil), unsafe target posting persisted=\(after.entries.first(where: { $0.id == row.id })?.accountID == to.id), bytes changed=\((try Data(contentsOf: accountPath)) != accountBytes)")
            return
        }
        check(accountStore.batchUpdateAccount(entryIDs: [row.id], accountID: to.id) != nil, "account overflow rejected")
        check((try? Data(contentsOf: accountPath)) == accountBytes && accountStore.entries == accountRows, "account overflow no publish or write")
        check(accountPublications == 0, "invalid account state is never published to observers")
        let debit = LedgerEntry(date: date, kind: .expense, amountMinor: 100, accountID: from.id, category: expense.name, note: "实验转出下限", bookID: book.id, categoryID: expense.id)
        var under = seed; under.entries = [debit, keep]; under.accounts[1].openingBalanceMinor = -Int64.max + 50
        let (underStore, underPath, _) = try prepare("account-underflow", under)
        let underBytes = try Data(contentsOf: underPath), underRows = underStore.entries
        check(underStore.batchUpdateAccount(entryIDs: [debit.id], accountID: to.id) != nil, "account underflow rejected")
        check((try? Data(contentsOf: underPath)) == underBytes && underStore.entries == underRows, "underflow rollback exact")
        var dates = seed; dates.accounts[0].openingBalanceDate = date; dates.accounts[0].openingBalanceMinor = Int64.max - 50
        dates.accounts[1].openingBalanceMinor = 0; dates.entries[0].date = date.addingTimeInterval(-86400)
        let (dateStore, datePath, _) = try prepare("date-baseline", dates)
        let dateBytes = try Data(contentsOf: datePath), dateRows = dateStore.entries
        var datePublications = 0
        let dateObserver = dateStore.$entries.dropFirst().sink { _ in datePublications += 1 }
        defer { dateObserver.cancel() }
        check(dateStore.batchUpdateDate(entryIDs: [row.id], date: date.addingTimeInterval(86400)) != nil, "moving event across opening date cannot overflow cash")
        check((try? Data(contentsOf: datePath)) == dateBytes && dateStore.entries == dateRows, "date overflow restores date and updatedAt exactly")
        check(datePublications == 0, "invalid date state is never published to observers")
        // Final balance is representable; the new event order alone crosses the limit.
        var chronology = seed; chronology.accounts[0].openingBalanceMinor = Int64.max - 50; chronology.accounts[1].openingBalanceMinor = 0
        var first = debit; first.date = date
        var second = row; second.date = date.addingTimeInterval(10)
        chronology.entries = [first, second, keep]
        let (chronologyStore, chronologyPath, _) = try prepare("date-chronology", chronology)
        let chronologyBytes = try Data(contentsOf: chronologyPath), chronologyRows = chronologyStore.entries
        check(chronologyStore.batchUpdateDate(entryIDs: [row.id], date: date.addingTimeInterval(-10)) != nil, "intermediate overflow rejected even if final cash fits")
        check((try? Data(contentsOf: chronologyPath)) == chronologyBytes && chronologyStore.entries == chronologyRows, "chronology rejection no partial write")
        let (deleteStore, deletePath, _) = try prepare("delete-offset", chronology)
        let deleteBytes = try Data(contentsOf: deletePath), deleteRows = deleteStore.entries
        var deletePublications = 0
        let deleteObserver = deleteStore.$entries.dropFirst().sink { _ in deletePublications += 1 }
        defer { deleteObserver.cancel() }
        check(deleteStore.batchDeleteRecords(entryIDs: [debit.id]) != nil, "deleting offset cannot leave overflowed balance")
        check((try? Data(contentsOf: deletePath)) == deleteBytes && deleteStore.entries == deleteRows, "delete failure retains every row")
        check(deletePublications == 0, "invalid deletion state is never published to observers")
        var valid = seed; valid.accounts[1].openingBalanceMinor = 1000
        let (validStore, validPath, validBaseline) = try prepare("valid-batch", valid)
        check(validStore.batchUpdateAccount(entryIDs: [row.id], accountID: to.id) == nil && validStore.balanceMinor(for: to.id) == 1100, "ordinary account batch still works")
        check(validStore.accounts.first(where: { $0.id == dormant.id }) == dormant && validStore.assetBalanceMinor(for: dormant.id) == 0, "unused zero foreign account needs no quote and remains untouched")
        check(validStore.batchUpdateDate(entryIDs: [row.id], date: date.addingTimeInterval(60)) == nil, "ordinary date batch still works")
        let reloaded = LedgerStore(fileURL: validPath); reloaded.selectBook(book.id)
        check(reloaded.storageMessage == nil && reloaded.entries.first?.accountID == to.id && reloaded.entries.first?.date == date.addingTimeInterval(60), "saved valid account/date reload")
        let beforeDelete = try LedgerPersistence(fileURL: validPath).loadOrSeed()
        check(beforeDelete.accounts == validBaseline.accounts && beforeDelete.categories == validBaseline.categories && beforeDelete.books == validBaseline.books && beforeDelete.tags == validBaseline.tags && beforeDelete.entries.contains(keep), "metadata and other book row exact")
        check(reloaded.batchDeleteRecords(entryIDs: [row.id]) == nil && reloaded.entries.isEmpty && reloaded.balanceMinor(for: to.id) == 1000, "ordinary delete still works")
        // Even a legacy duplicate identifier must not widen an active-book mutation.
        var duplicate = valid; duplicate.entries[1].id = row.id
        let (duplicateStore, duplicatePath, duplicateBaseline) = try prepare("legacy-duplicate-outside-book", duplicate)
        let outside = duplicateBaseline.entries.first { $0.bookID == other.id }!
        func outsideUnchanged() -> Bool {
            (try? LedgerPersistence(fileURL: duplicatePath).loadOrSeed().entries.first { $0.bookID == other.id }) == outside
        }
        check(duplicateStore.batchUpdateAccount(entryIDs: [row.id], accountID: to.id) == nil && outsideUnchanged(), "account batch cannot touch same identifier in another book")
        check(duplicateStore.batchUpdateDate(entryIDs: [row.id], date: date.addingTimeInterval(120)) == nil && outsideUnchanged(), "date batch cannot touch same identifier in another book")
        check(duplicateStore.batchDeleteRecords(entryIDs: [row.id]) == nil && duplicateStore.entries.isEmpty && outsideUnchanged(), "delete batch cannot remove same identifier in another book")
        var exact = valid; exact.accounts[1].openingBalanceMinor = Int64.max - 100
        let (exactStore, _, _) = try prepare("exact-max", exact)
        check(exactStore.batchUpdateAccount(entryIDs: [row.id], accountID: to.id) == nil && exactStore.balanceMinor(for: to.id) == Int64.max, "exact representable maximum allowed")
        var minimum = under; minimum.accounts[1].openingBalanceMinor = -Int64.max + 100
        let (minimumStore, _, _) = try prepare("exact-min", minimum)
        check(minimumStore.batchUpdateAccount(entryIDs: [debit.id], accountID: to.id) == nil && minimumStore.balanceMinor(for: to.id) == -Int64.max, "exact supported minimum allowed")
        // New category must use the same checked sparse-order rule as reparenting.
        var categorySeed = valid; categorySeed.categories[0].sortOrder = Int.max
        let (categoryStore, categoryPath, categoryBaseline) = try prepare("category-order-max", categorySeed)
        let categoryBytes = try Data(contentsOf: categoryPath)
        categoryStore.saveCategory(id: nil, name: "实验新增根", kind: .income)
        check(categoryStore.taxonomyMessage == "分类顺序超出支持范围。", "new category overflow reports error without crash")
        check((try? Data(contentsOf: categoryPath)) == categoryBytes && categoryStore.categories == categoryBaseline.categories, "category overflow no append or write")
        categoryStore.saveCategory(id: income.id, name: "实验改名仍可用", kind: .income)
        check(categoryStore.taxonomyMessage == "分类已更新。" && categoryStore.categories.first(where: { $0.id == income.id })?.sortOrder == Int.max, "rename at maximum requires no new slot")
        var parentSeed = valid
        let child = LedgerCategory(bookID: book.id, name: "实验子类", kind: .expense, parentID: expense.id, sortOrder: Int.max)
        parentSeed.categories.append(child)
        let (childStore, childPath, _) = try prepare("child-order-max", parentSeed)
        let childBytes = try Data(contentsOf: childPath), childCategories = childStore.categories
        childStore.saveCategory(id: nil, name: "实验新增子", kind: .expense, parentID: expense.id)
        check(childStore.taxonomyMessage == "分类顺序超出支持范围。" && (try? Data(contentsOf: childPath)) == childBytes && childStore.categories == childCategories, "child append also rejects overflow atomically")
        childStore.saveCategory(id: nil, name: "实验新增根可用", kind: .expense)
        check(childStore.taxonomyMessage == "分类已添加。" && childStore.categories.contains(where: { $0.name == "实验新增根可用" && $0.parentID == nil && $0.sortOrder == expense.sortOrder + 1 }), "child maximum does not block independent root sibling scope")
        print("PASS: \(count) isolated category and batch monetary boundary checks")
    }

    private static func checkSearchSelection() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let book = UUID()
        let otherBook = UUID()
        let entry = LedgerEntry(date: date, kind: .expense, amountMinor: 100,
                                category: "虚构支出", note: "", bookID: book)
        var outsideEntry = entry
        outsideEntry.bookID = otherBook
        let local = LedgerSearchResultRow(entry: entry, refundIncomeAmount: nil)
        let outside = LedgerSearchResultRow(entry: outsideEntry, refundIncomeAmount: nil)
        let projected = LedgerSearchResultRow(entry: entry, refundIncomeAmount: 25)
        precondition(Set([local.id, outside.id, projected.id]).count == 3)
        precondition(LedgerReimbursementDisplayOptions.batchSelectableIdentities(in: [local, outside, projected])
                     == [local.identity, outside.identity])
        precondition(LedgerReimbursementDisplayOptions.batchSelectableIdentities(in: [projected]).isEmpty)
        precondition(LedgerSearchEngine.batchWriteIDs([local.identity], activeBookID: book) == [entry.id])
        precondition(LedgerSearchEngine.batchWriteIDs([outside.identity], activeBookID: book) == nil)
        precondition(LedgerSearchEngine.batchWriteIDs([local.identity, outside.identity], activeBookID: book) == nil)
        precondition(LedgerSearchEngine.batchWriteIDs([local.identity], activeBookID: otherBook) == nil)
        precondition(LedgerSearchEngine.batchWriteIDs([local.identity], activeBookID: nil) == nil)
        print("PASS: 8 isolated search batch selection checks")
    }

    private static func checkBatchWriteSelection(in root: URL) throws {
        var count = 0
        func check(_ condition: Bool, _ message: String) {
            precondition(condition, message)
            count += 1
        }
        let book = LedgerBook(name: "虚构批量甲")
        let otherBook = LedgerBook(name: "虚构批量乙")
        let category = LedgerCategory(bookID: book.id, name: "虚构支出", kind: .expense)
        let account = LedgerAccount(name: "虚构批量现金", openingBalanceMinor: 10_000, bookID: book.id)
        let date = Date(timeIntervalSince1970: 1794686400)
        func expense(_ note: String, amount: Int64) -> LedgerEntry {
            LedgerEntry(date: date, kind: .expense, amountMinor: amount, accountID: account.id,
                category: category.name, note: note, bookID: book.id, categoryID: category.id)
        }
        let first = expense("虚构成组甲", amount: 100)
        let second = expense("虚构成组乙", amount: 200)
        let unrelated = expense("虚构独立", amount: 300)
        let identities: Set<LedgerSearchEntryIdentity> = [LedgerSearchEntryIdentity(first), LedgerSearchEntryIdentity(second)]
        let ids: Set<UUID> = [first.id, second.id]
        let seed = LedgerDocument(books: [book, otherBook], accounts: [account], categories: [category],
            tags: [], entries: [first, second, unrelated])
        func makeStore(_ name: String) throws -> (LedgerStore, URL) {
            let path = root.appendingPathComponent(name + ".json")
            try LedgerPersistence(fileURL: path).save(seed)
            let store = LedgerStore(fileURL: path)
            store.selectBook(book.id)
            return (store, path)
        }
        func visible(in store: LedgerStore) -> Set<LedgerSearchEntryIdentity> {
            let matching = store.entries.filter { $0.note.hasPrefix("虚构成组") }.map(LedgerSearchEntryIdentity.init)
            return identities.intersection(matching)
        }
        let (old, oldPath) = try makeStore("old-selection")
        check(old.batchUpdateNotes(entryIDs: [second.id], note: "另一虚构窗口移出筛选") == nil, "other window updates")
        let oldIDs = LedgerSearchEngine.batchWriteIDs(visible(in: old), activeBookID: old.activeBookID)
        check(oldIDs == [first.id], "old live intersection silently narrows a two-record confirmation")
        check(old.batchDeleteRecords(entryIDs: oldIDs!) == nil, "old submission deletes remaining subset")
        let oldDocument = try LedgerPersistence(fileURL: oldPath).loadOrSeed()
        check(!oldDocument.entries.contains { $0.id == first.id } && oldDocument.entries.contains { $0.id == second.id }, "old partial deletion actually persists")

        let (store, path) = try makeStore("pinned-selection")
        let snapshot = LedgerSearchBatchSelection(identities: identities, activeBookID: book.id, entries: store.entries, includesRelated: false)!
        func verified(_ visible: Set<LedgerSearchEntryIdentity> = identities, entries: [LedgerEntry]? = nil, bookID: UUID? = book.id) -> Set<UUID>? {
            snapshot.writeIDs(visibleSelection: visible, activeBookID: bookID, entries: entries ?? store.entries)
        }
        check(snapshot.count == 2 && verified() == ids, "unchanged confirmation has two original records")
        check(verified(entries: Array(store.entries.reversed())) == ids, "safe if results reorder")
        check(verified(identities.union([LedgerSearchEntryIdentity(unrelated)])) == nil, "reject selection growth")
        check(verified(bookID: otherBook.id) == nil && verified(bookID: nil) == nil, "reject different or unavailable active book")
        check(verified(entries: store.entries.filter { $0.id != first.id }) == nil, "reject record removed")
        check(verified(entries: store.entries + [first]) == nil, "reject ambiguous identifier within same book")
        var external = first
        external.bookID = otherBook.id
        check(verified(entries: store.entries + [external]) == ids, "same identifier in a different book never becomes a write target")
        check(store.batchUpdateNotes(entryIDs: [unrelated.id], note: "虚构其他记录更新") == nil, "unrelated write saves")
        check(verified() == ids, "unrelated write does not block")
        check(store.batchUpdateNotes(entryIDs: [second.id], note: "虚构成组乙已更新") == nil, "change within filter saves")
        check(verified(visible(in: store)) == nil && visible(in: store) == identities, "detect new version despite still matching filter")
        check(store.batchUpdateNotes(entryIDs: [second.id], note: "另一虚构窗口移出筛选") == nil, "move out of filter")
        let otherWindowBytes = try Data(contentsOf: path)
        check(verified(visible(in: store)) == nil && visible(in: store).count == 1, "refuse to delete the remaining subset")
        check(try Data(contentsOf: path) == otherWindowBytes, "rejected action writes nothing")
        let freshVisible = visible(in: store)
        let fresh = LedgerSearchBatchSelection(identities: freshVisible, activeBookID: book.id, entries: store.entries, includesRelated: false)!
        let freshIDs = fresh.writeIDs(visibleSelection: freshVisible, activeBookID: book.id, entries: store.entries)!
        check(freshIDs == [first.id] && store.batchUpdateNotes(entryIDs: freshIDs, note: "重新核对后的操作") == nil, "fresh operation applies intended selection once")

        let selected: Set<LedgerSearchEntryIdentity> = [LedgerSearchEntryIdentity(first)]
        var refund = LedgerEntry(date: date, kind: .refund, amountMinor: 20, accountID: account.id,
            sourceExpenseID: first.id, category: "虚构退款", note: "", bookID: book.id)
        let beforeRefund = LedgerSearchBatchSelection(identities: selected, activeBookID: book.id, entries: seed.entries, includesRelated: true)!
        check(beforeRefund.writeIDs(visibleSelection: selected, activeBookID: book.id, entries: seed.entries + [refund]) == nil, "new linked refund invalidates pending book move")
        let refundRows = seed.entries + [refund]
        let withRefund = LedgerSearchBatchSelection(identities: selected, activeBookID: book.id, entries: refundRows, includesRelated: true)!
        refund.amountMinor = 21
        check(withRefund.writeIDs(visibleSelection: selected, activeBookID: book.id, entries: seed.entries + [refund]) == nil, "linked refund amount changes result")
        check(withRefund.writeIDs(visibleSelection: selected, activeBookID: book.id, entries: seed.entries) == nil, "missing linked refund invalidates pending move")
        var receipt = LedgerEntry(date: date, kind: .income, amountMinor: 100,
            sourceExpenseID: first.id, category: "虚构报销", note: "", bookID: book.id)
        receipt.reimbursementAllocations = [first.id.uuidString: 50, second.id.uuidString: 50]
        var difference = expense("虚构报销差额", amount: 10)
        difference.reimbursementAdjustmentReceiptID = receipt.id
        let graph = seed.entries + [receipt, difference]
        let closure = LedgerSearchBatchSelection(identities: selected, activeBookID: book.id, entries: graph, includesRelated: true)!
        check(closure.writeIDs(visibleSelection: selected, activeBookID: book.id, entries: graph) == [first.id], "snapshot checks related records while passing only selected ID to domain operation")
        var changedPeer = second
        changedPeer.amountMinor += 1
        check(closure.writeIDs(visibleSelection: selected, activeBookID: book.id, entries: graph.filter { $0.id != second.id } + [changedPeer]) == nil, "other source in the same reimbursement changes result")
        difference.note = "虚构差额更新"
        check(closure.writeIDs(visibleSelection: selected, activeBookID: book.id, entries: graph.filter { $0.id != difference.id } + [difference]) == nil, "indirect reimbursement adjustment changes result")
        print("PASS: \(count) isolated batch confirmation checks, including old partial deletion reproduction")
    }

    private static func checkDetailBookScope(in root: URL) throws {
        var count = 0
        func require(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
            guard try condition() else {
                throw NSError(domain: "DetailBookScope", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
            }
            count += 1
        }
        let first = LedgerBook(name: "虚构详情甲")
        let second = LedgerBook(name: "虚构详情乙", sortOrder: 1)
        var archived = LedgerBook(name: "虚构归档账本", sortOrder: 2)
        archived.isArchived = true
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let local = LedgerEntry(date: date, kind: .expense, amountMinor: 400,
            category: "虚构甲餐饮", note: "虚构甲详情", bookID: first.id)
        let peer = LedgerEntry(id: local.id, date: date, kind: .expense, amountMinor: 2_000,
            category: "虚构乙餐饮", note: "虚构乙详情", bookID: second.id)
        var unavailable = peer
        unavailable.bookID = archived.id
        let path = root.appendingPathComponent("detail-book.json")
        try LedgerPersistence(fileURL: path).save(LedgerDocument(
            books: [first, second, archived], accounts: [], categories: [], tags: [], entries: [local, peer, unavailable]))
        let suite = "ApolloCost.DetailBookScope." + UUID().uuidString
        let prefs = UserDefaults(suiteName: suite)!
        defer { prefs.removePersistentDomain(forName: suite) }
        prefs.set(first.id.uuidString, forKey: LedgerLocalPreferenceSnapshot.activeBookIDKey)
        let store = LedgerStore(fileURL: path, preferences: prefs)
        let localID = LedgerSearchEntryIdentity(local)
        let peerID = LedgerSearchEntryIdentity(peer)
        try require(peerID.resolveUnique(in: [local, peer])?.amountMinor == 2_000, "Resolution includes account book")
        try require(peerID.resolveUnique(in: [local, peer, peer]) == nil, "Duplicate rows within a book are ambiguous")
        try require(LedgerSearchEntryIdentity(bookID: nil, entryID: peer.id).resolveUnique(in: [peer]) == nil,
            "Unowned identity cannot open a detail")
        try require(store.entryInActiveBook(for: peerID) == nil && store.entryInActiveBook(for: localID)?.amountMinor == 400,
            "Active detail scope never substitutes a peer")
        try require(!store.openEntryBook(for: LedgerSearchEntryIdentity(unavailable)) && store.activeBookID == first.id,
            "Archived owning book cannot open its details")
        try require(store.openEntryBook(for: peerID) && store.entryInActiveBook(for: peerID)?.amountMinor == 2_000,
            "Healthy book switch shows the exact destination")
        try require(store.entryInActiveBook(for: localID) == nil, "Changing books invalidates old detail commits")
        try require(store.openEntryBook(for: localID) && store.activeBookID == first.id, "Return can resolve the original book")
        let externalBytes = try Data(contentsOf: path) + Data([0x0A])
        try externalBytes.write(to: path, options: .atomic)
        try require(!store.openEntryBook(for: peerID) && store.activeBookID == first.id &&
            store.entryInActiveBook(for: peerID) == nil, "Failed book switch cannot show the active book's same-number detail")
        try require(try Data(contentsOf: path) == externalBytes, "Failed detail opening never overwrites a newer revision")
        print("PASS: \(count) isolated detail book identity checks")
    }

    private static func checkWindowDetailScope(in root: URL) throws {
        var count = 0
        func check(_ condition: @autoclosure () -> Bool, _ message: String) {
            precondition(condition(), message)
            count += 1
        }

        let a = LedgerBook(name: "虚构窗口甲")
        let b = LedgerBook(name: "虚构窗口乙", sortOrder: 1)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let first = LedgerEntry(date: date, kind: .expense, amountMinor: 400,
            category: "虚构支出", note: "虚构甲详情", bookID: a.id)
        let second = LedgerEntry(id: first.id, date: date, kind: .expense, amountMinor: 2_000,
            category: "虚构支出", note: "虚构乙详情", bookID: b.id)
        let path = root.appendingPathComponent("window-detail.json")
        try LedgerPersistence(fileURL: path).save(LedgerDocument(
            books: [a, b], accounts: [], categories: [], tags: [], entries: [first, second]))
        let suite = "ApolloCost.WindowDetailScope." + UUID().uuidString
        let preferences = UserDefaults(suiteName: suite)!
        defer { preferences.removePersistentDomain(forName: suite) }
        preferences.set(a.id.uuidString, forKey: LedgerLocalPreferenceSnapshot.activeBookIDKey)
        let store = LedgerStore(fileURL: path, preferences: preferences)

        check(store.activeDetailIdentity(for: second) == nil, "Foreign row cannot open a local detail")
        let firstRoute = store.activeDetailIdentity(for: first)
        check(firstRoute == LedgerSearchEntryIdentity(first), "Local detail route captures its book")
        store.selectBook(b.id)
        check(store.activeBookID == b.id && firstRoute.flatMap { store.entryInActiveBook(for: $0) } == nil,
              "Book change invalidates reads and commits for the prior route")
        check(store.activeDetailIdentity(for: first) == nil, "A delayed click cannot reopen a stale detail after switching books")
        let secondRoute = store.activeDetailIdentity(for: second)
        check(secondRoute == LedgerSearchEntryIdentity(second) && secondRoute != firstRoute,
              "Same number in another book has its own sheet identity")
        store.activeSheet = .accounts
        store.selectBook(a.id)
        check(store.activeDetailIdentity(for: first) == firstRoute && store.activeSheet?.id == LedgerSheet.accounts.id,
              "Resolving another window's detail does not change shared sheets")
        let reopened = try LedgerPersistence(fileURL: path).loadOrSeed()
        check(reopened.entries.count == 2 && LedgerSearchEntryIdentity(first).resolveUnique(in: reopened.entries) == first
            && LedgerSearchEntryIdentity(second).resolveUnique(in: reopened.entries) == second, "Switching and showing details preserve both ledger entries")
        print("PASS: \(count) isolated window detail scope checks")
    }

    private static func checkMoveCategoryScope(in root: URL) throws {
        var count = 0
        func check(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
            guard try condition() else {
                throw NSError(domain: "MoveCategoryScope", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
            }
            count += 1
        }

        let source = LedgerBook(name: "虚构迁移甲")
        let target = LedgerBook(name: "虚构迁移乙", sortOrder: 1)
        var archived = LedgerBook(name: "虚构已归档", sortOrder: 2)
        archived.isArchived = true
        let sourceCategory = LedgerCategory(bookID: source.id, name: "虚构同名", kind: .expense)
        let targetCategory = LedgerCategory(bookID: target.id, name: sourceCategory.name, kind: .expense)
        let targetExtra = LedgerCategory(bookID: target.id, name: "虚构目标备用", kind: .expense, sortOrder: 1)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let sourceEntry = LedgerEntry(date: date, kind: .expense, amountMinor: 1234,
            category: sourceCategory.name, note: "虚构移动样本", bookID: source.id, categoryID: sourceCategory.id)
        let otherEntry = LedgerEntry(date: date, kind: .expense, amountMinor: 250,
            category: targetCategory.name, note: "虚构目标旧流水", bookID: target.id, categoryID: targetCategory.id)
        let path = root.appendingPathComponent("move-category.json")
        try LedgerPersistence(fileURL: path).save(LedgerDocument(books: [source, target, archived], accounts: [],
            categories: [sourceCategory, targetCategory, targetExtra], tags: [], entries: [sourceEntry, otherEntry]))
        let suite = "ApolloCost.MoveCategoryScope." + UUID().uuidString
        let preferences = UserDefaults(suiteName: suite)!
        defer { preferences.removePersistentDomain(forName: suite) }
        preferences.set(source.id.uuidString, forKey: LedgerLocalPreferenceSnapshot.activeBookIDKey)
        let store = LedgerStore(fileURL: path, preferences: preferences)

        store.saveCategory(id: nil, name: "虚构目标新分类", kind: .expense, bookID: target.id)
        guard let added = store.categories(in: target.id).first(where: { $0.name == "虚构目标新分类" }) else {
            throw NSError(domain: "MoveCategoryScope", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: store.taxonomyMessage ?? "Missing target category"])
        }
        try check(added.bookID == target.id && store.activeBookID == source.id && store.entries == [sourceEntry],
                  "Creating a target category preserves active book and source")
        try check(store.categories == [sourceCategory] &&
                  preferences.string(forKey: LedgerLocalPreferenceSnapshot.activeBookIDKey) == source.id.uuidString,
                  "Active categories and selected-book preference remain unchanged")
        store.saveCategory(id: nil, name: "虚构目标新分类", kind: .expense, bookID: target.id)
        try check(store.taxonomyMessage?.contains("同名") == true, "Duplicate target category is rejected")
        store.saveCategory(id: nil, name: "虚构错误子类", kind: .expense, parentID: sourceCategory.id, bookID: target.id)
        try check(store.taxonomyMessage?.contains("子分类只能") == true, "A source parent cannot be used in target taxonomy")
        store.saveCategory(id: targetCategory.id, name: "虚构目标改名", kind: .expense, bookID: target.id)
        try check(store.searchDocument.entries.first { $0.id == otherEntry.id }?.category == "虚构目标改名" &&
                  store.entries == [sourceEntry], "Renaming only updates matching history in the target book")
        try check(store.recolorCategories([added.id], colorHex: "#CC7733", bookID: target.id) == nil &&
                  store.categories(in: target.id).first { $0.id == added.id }?.colorHex == "#CC7733",
                  "Target recoloring uses the target identifiers")
        try check(store.saveCategoryOrder([added.id, targetExtra.id, targetCategory.id], kind: .expense, parentID: nil, bookID: target.id) == nil &&
                  store.categories(in: target.id).sorted { $0.sortOrder < $1.sortOrder }.map(\.id) == [added.id, targetExtra.id, targetCategory.id],
                  "Sorting uses the target book's siblings")
        try check(store.archiveCategories([targetExtra.id], bookID: target.id) == nil &&
                  store.categories(in: target.id).first { $0.id == targetExtra.id }?.isArchived == true &&
                  store.archiveCategories([targetExtra.id], archived: false, bookID: target.id) == nil,
                  "Archive and restore stay in the target")
        try check(store.deleteUnusedCategory(targetExtra.id, bookID: target.id) == nil &&
                  store.categories(in: target.id).allSatisfy { $0.id != targetExtra.id } &&
                  store.deleteUnusedCategory(targetCategory.id, bookID: target.id) != nil,
                  "Deletion protects target history")
        let package = #"{"version":1,"categories":[{"name":"虚构本机导入","kind":"expense"}]}"#
        try check(store.importLocalCategories(package, expectedBookID: target.id) != nil &&
                  store.importLocalCategories(package, expectedBookID: target.id, categoryBookID: target.id) == nil &&
                  store.categories(in: target.id).contains { $0.name == "虚构本机导入" },
                  "Import requires the owning scoped panel")
        store.saveCategory(id: nil, name: "虚构不可写", kind: .expense, bookID: archived.id)
        try check(store.categories(in: archived.id).isEmpty, "Archived target rejects writes")
        try check(store.migrateCategoryRecords([targetCategory.id], to: added.id, bookID: target.id) == nil &&
                  store.searchDocument.entries.first { $0.id == otherEntry.id }?.categoryID == added.id && store.entries == [sourceEntry],
                  "Target category maintenance cannot move a source entry")
        // Moving a bill is a distinct, explicit action after the category exists.
        try check(store.moveEntry(sourceEntry.id, to: target.id, categoryID: added.id) == nil, "Explicit bill move uses the newly created target category")
        let reopened = LedgerStore(fileURL: path, preferences: preferences)
        try check(reopened.searchDocument.entries.filter { $0.id == sourceEntry.id }.count == 1 &&
                  reopened.entries.first { $0.id == sourceEntry.id }?.categoryID == added.id &&
                  reopened.entries.first { $0.id == sourceEntry.id }?.amountMinor == 1234, "Reopen preserves the single moved amount and category")
        let external = try Data(contentsOf: path) + Data([0x0A])
        try external.write(to: path, options: .atomic)
        reopened.saveCategory(id: nil, name: "虚构竞态分类", kind: .expense, bookID: source.id)
        try check(try Data(contentsOf: path) == external &&
                  reopened.categories(in: source.id).allSatisfy { $0.name != "虚构竞态分类" },
                  "Stale scoped writes leave the newer file and UI unchanged")
        print("PASS: \(count) isolated move-category scope checks")
    }

    private static func checkRelatedBookScope(in root: URL) throws {
        var count = 0
        func require(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
            guard try condition() else {
                throw NSError(domain: "RelatedBookScope", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
            }
            count += 1
        }

        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let primary = LedgerBook(name: "虚构改币甲", createdAt: date)
        let peer = LedgerBook(name: "虚构关联乙", createdAt: date, sortOrder: 1)
        let cash = LedgerAccount(name: "虚构甲现金", openingBalanceMinor: 10_000, bookID: primary.id)
        let peerCash = LedgerAccount(name: "虚构乙现金", openingBalanceMinor: 4_000, bookID: peer.id)
        let expense = LedgerCategory(bookID: primary.id, name: "虚构甲餐饮", kind: .expense)
        let peerExpense = LedgerCategory(bookID: peer.id, name: "虚构乙餐饮", kind: .expense)
        let refundCategory = LedgerCategory(bookID: peer.id, name: "虚构乙退款", kind: .refund)
        let receiptCategory = LedgerCategory(bookID: peer.id, name: "虚构乙报销", kind: .income)
        let a = LedgerEntry(date: date, kind: .expense, amountMinor: 250, accountID: cash.id,
            category: expense.name, note: "虚构甲普通一", bookID: primary.id, categoryID: expense.id,
            createdAt: date, updatedAt: date)
        let b = LedgerEntry(date: date, kind: .expense, amountMinor: 200, accountID: cash.id,
            category: expense.name, note: "虚构甲普通二", bookID: primary.id, categoryID: expense.id,
            createdAt: date, updatedAt: date)
        let refunded = LedgerEntry(id: a.id, date: date, kind: .expense, amountMinor: 625, accountID: peerCash.id,
            category: peerExpense.name, note: "虚构乙原支出", bookID: peer.id, categoryID: peerExpense.id,
            createdAt: date, updatedAt: date)
        let refund = LedgerEntry(date: date, kind: .refund, amountMinor: 75, accountID: peerCash.id, sourceExpenseID: refunded.id,
            category: refundCategory.name, note: "虚构乙退款", bookID: peer.id, categoryID: refundCategory.id,
            createdAt: date, updatedAt: date)
        var claimed = LedgerEntry(id: b.id, date: date, kind: .expense, amountMinor: 500, accountID: peerCash.id,
            category: peerExpense.name, note: "虚构乙已报销支出", bookID: peer.id, categoryID: peerExpense.id,
            isReimbursable: true, reimbursementStatus: .completed, createdAt: date, updatedAt: date)
        claimed.reimbursementAmountMinor = 500
        let receipt = LedgerEntry(date: date, kind: .income, amountMinor: 500, accountID: peerCash.id,
            sourceExpenseID: claimed.id, category: receiptCategory.name, note: "虚构乙报销凭证",
            bookID: peer.id, categoryID: receiptCategory.id, createdAt: date, updatedAt: date)
        let document = LedgerDocument(books: [primary, peer], accounts: [cash, peerCash],
            categories: [expense, peerExpense, refundCategory, receiptCategory], tags: [],
            entries: [a, b, refunded, refund, claimed, receipt])
        let path = root.appendingPathComponent("other-book-links.json")
        let persistence = LedgerPersistence(fileURL: path)
        try persistence.save(document)
        let suite = "ApolloCost.BatchRelationshipScope." + UUID().uuidString
        let prefs = UserDefaults(suiteName: suite)!
        defer { prefs.removePersistentDomain(forName: suite) }
        prefs.set(primary.id.uuidString, forKey: LedgerLocalPreferenceSnapshot.activeBookIDKey)
        let store = LedgerStore(fileURL: path, preferences: prefs)
        let baseline = try persistence.loadOrSeed()
        let selected: Set<UUID> = [a.id, b.id]

        try require(store.batchUpdateCurrency(entryIDs: selected, currencyCode: "USD", rate: "7.20") == nil,
            "Unrelated refund and reimbursement with the same IDs do not block this book's batch")
        let edited = try persistence.loadOrSeed()
        let converted = edited.entries.filter { $0.bookID == primary.id }
        try require(converted.count == 2 && converted.allSatisfy { $0.currencyCode == "USD" && $0.exchangeRate == "7.20" } &&
            Set(converted.map { $0.amountMinor }) == [1_440, 1_800], "Both eligible expenses are converted once")
        try require(store.balanceMinor(for: cash.id) == 6_760, "Only the converted base amounts debit the primary cash account")
        try require(edited.entries.filter { $0.bookID == peer.id } == baseline.entries.filter { $0.bookID == peer.id },
            "The other book's expenses, refund and reimbursement stay exact")
        let editedAccounts = edited.accounts.sorted { $0.id.uuidString < $1.id.uuidString }
        let baselineAccounts = baseline.accounts.sorted { $0.id.uuidString < $1.id.uuidString }
        try require(editedAccounts == baselineAccounts, "Account definitions remain unchanged")
        let reopened = LedgerStore(fileURL: path, preferences: prefs)
        try require(reopened.balanceMinor(for: cash.id) == 6_760, "Reopen retains the converted account balance")
        reopened.selectBook(peer.id)
        try require(reopened.balanceMinor(for: peerCash.id) == 3_450, "Peer balance still includes its own refund and reimbursement")
        let peerBefore = try Data(contentsOf: path)
        try require(reopened.batchUpdateCurrency(entryIDs: selected, currencyCode: "USD", rate: "7.20")?.contains("关联记录") == true,
            "The same IDs are blocked when they refer to real dependencies in the active book")
        try require(try Data(contentsOf: path) == peerBefore, "Rejection leaves the entire file exact")
        print("PASS: \(count) isolated batch related-book checks")
    }

    private static func checkBatchPersistenceScope(in root: URL) throws {
        var count = 0
        func check(_ value: Bool, _ reason: String) {
            guard value else { fatalError(reason) }
            count += 1
        }
        let date = Date(timeIntervalSince1970: 1_795_482_000)
        let book = LedgerBook(name: "虚构批量写入甲", createdAt: date)
        let foreign = LedgerBook(name: "虚构批量写入乙", createdAt: date)
        let cash = LedgerAccount(name: "虚构转出", openingBalanceMinor: 20_000, bookID: book.id)
        let target = LedgerAccount(name: "虚构转入", openingBalanceMinor: 20_000, bookID: book.id)
        let foreignCash = LedgerAccount(name: "虚构乙现金", openingBalanceMinor: 30_000, bookID: foreign.id)
        let category = LedgerCategory(bookID: book.id, name: "虚构餐饮", kind: .expense)
        let row = LedgerEntry(date: date, kind: .expense, amountMinor: 200, accountID: cash.id, category: category.name,
            note: "虚构所选支出", bookID: book.id, categoryID: category.id, createdAt: date, updatedAt: date)
        let transfer = LedgerEntry(date: date, kind: .transfer, amountMinor: 400, fromAccountID: cash.id,
            toAccountID: target.id, feeMinor: 25, feeAccountID: cash.id, category: "账户互转",
            note: "虚构所选手续费", bookID: book.id, createdAt: date, updatedAt: date)
        let other = LedgerEntry(id: transfer.id, date: date, kind: .income, amountMinor: 55, accountID: foreignCash.id,
            category: "虚构乙收入", note: "虚构乙账同号", bookID: foreign.id, createdAt: date, updatedAt: date)
        let history = LedgerEntry(date: date, kind: .expense, amountMinor: 100, accountID: cash.id, category: category.name,
            note: "虚构历史报销", bookID: book.id, categoryID: category.id, isReimbursable: true,
            reimbursementStatus: .pending, createdAt: date, updatedAt: date)
        let refund = LedgerEntry(date: date, kind: .refund, amountMinor: 100, accountID: cash.id, sourceExpenseID: history.id,
            category: "虚构历史退款", note: "虚构旧退款", bookID: book.id, createdAt: date, updatedAt: date)
        let original = LedgerDocument(books: [book, foreign], accounts: [cash, target, foreignCash],
            categories: [category], tags: [], entries: [history, other, row, refund, transfer])
        func fixture(_ name: String) throws -> (LedgerStore, LedgerPersistence, URL) {
            let path = root.appendingPathComponent(name + ".json")
            let persistence = LedgerPersistence(fileURL: path)
            try persistence.save(original)
            let store = LedgerStore(fileURL: path)
            store.selectBook(book.id)
            return (store, persistence, path)
        }
        func displaysDerivedRefund(_ store: LedgerStore) -> Bool {
            store.entries.first { $0.id == history.id }?.reimbursementStatus == .refunded
        }
        let selected: Set<UUID> = [row.id, transfer.id]
        let (currency, currencyDisk, currencyPath) = try fixture("currency")
        check(displaysDerivedRefund(currency), "fixture displays a derived status different from the raw historical row")
        check(currency.batchUpdateCurrency(entryIDs: selected, currencyCode: "USD", rate: "7.20") == nil,
            "mixed fee transfer and expense convert together")
        let converted = try currencyDisk.loadOrSeed()
        check(converted.entries.map(\.id) == original.entries.map(\.id) &&
              converted.entries[0] == history && converted.entries[1] == other && converted.entries[3] == refund,
            "batch currency must preserve unrelated reimbursement fields, duplicate ID in the other book, and historic order")
        check(converted.entries[2].amountMinor == 1_440 && converted.entries[2].originalAmountMinor == 200 &&
              converted.entries[4].amountMinor == 2_880 && converted.entries[4].feeMinor == 180 &&
              currency.balanceMinor(for: cash.id) == 15_500 && currency.balanceMinor(for: target.id) == 22_880,
            "converted principal, fee and both account balances are correct")
        check(displaysDerivedRefund(currency), "currency save preserves the UI's derived refund status")
        let convertedBytes = try Data(contentsOf: currencyPath)
        check(currency.batchUpdateCurrency(entryIDs: selected, currencyCode: "USD", rate: "9.00") == nil &&
              (try? Data(contentsOf: currencyPath)) == convertedBytes,
            "same-currency batch is an exact no-op")
        check(currency.batchUpdateCurrency(entryIDs: selected, currencyCode: "CNY", rate: "1") == nil,
            "reverse conversion succeeds")
        let returned = try currencyDisk.loadOrSeed()
        var returnedRows = returned.entries
        returnedRows[2].updatedAt = row.updatedAt
        returnedRows[4].updatedAt = transfer.updatedAt
        check(returnedRows == original.entries && currency.balanceMinor(for: cash.id) == 19_375,
            "round trip restores exact row values and order apart from edit timestamps")
        let currencyReloaded = LedgerStore(fileURL: currencyPath)
        currencyReloaded.selectBook(book.id)
        check(displaysDerivedRefund(currencyReloaded) &&
              currencyReloaded.balanceMinor(for: cash.id) == 19_375,
            "reopening preserves repayment projection and cash")

        let (account, accountDisk, _) = try fixture("account")
        check(account.batchUpdateAccount(entryIDs: [row.id], accountID: target.id) == nil, "move a plain expense to the other cash account")
        let moved = try accountDisk.loadOrSeed()
        var expectedMoved = original.entries
        expectedMoved[2].accountID = target.id
        expectedMoved[2].updatedAt = moved.entries[2].updatedAt
        check(moved.entries == expectedMoved && displaysDerivedRefund(account) &&
              account.balanceMinor(for: cash.id) == 19_575 && account.balanceMinor(for: target.id) == 20_200,
            "only the selected account field and timestamp change, with correct post-move balances")

        let (dates, datesDisk, _) = try fixture("date")
        let next = date.addingTimeInterval(86_400)
        check(dates.batchUpdateDate(entryIDs: selected, date: next) == nil, "date edit succeeds for both selected rows")
        let rescheduled = try datesDisk.loadOrSeed()
        var expectedDates = original.entries
        for index in [2, 4] {
            expectedDates[index].date = next
            expectedDates[index].updatedAt = rescheduled.entries[index].updatedAt
        }
        check(rescheduled.entries == expectedDates && displaysDerivedRefund(dates) &&
              dates.balanceMinor(for: cash.id, asOf: date.addingTimeInterval(60)) == 20_000,
            "date edit preserves other rows, the other book's same-ID row, and the current balance cutoff")
        for saved in [converted, returned, moved, rescheduled] {
            check(saved.books == original.books && saved.accounts == original.accounts &&
                  saved.categories == original.categories && saved.tags == original.tags,
                "a batch field edit leaves ledger definitions intact")
        }
        print("PASS: \(count) targeted batch persistence scope checks")
    }

    private static func checkBatchMetadataScope(in root: URL) throws {
        var count = 0
        func check(_ condition: Bool, _ reason: String) {
            guard condition else { fatalError(reason) }
            count += 1
        }
        let date = Date(timeIntervalSince1970: 1_795_482_000)
        let book = LedgerBook(name: "虚构甲记录", createdAt: date)
        let otherBook = LedgerBook(name: "虚构乙记录", createdAt: date, sortOrder: 1)
        let cash = LedgerAccount(name: "虚构甲现金", openingBalanceMinor: 10_000, bookID: book.id)
        let second = LedgerAccount(name: "虚构甲备用", openingBalanceMinor: 10_000, bookID: book.id)
        let foreign = LedgerAccount(name: "虚构乙现金", openingBalanceMinor: 20_000, bookID: otherBook.id)
        let previousCategory = LedgerCategory(bookID: book.id, name: "虚构旧分类", kind: .expense)
        let target = LedgerCategory(bookID: book.id, name: "虚构新分类", kind: .expense)
        let tagA = LedgerTag(bookID: book.id, name: "虚构红")
        let tagB = LedgerTag(bookID: book.id, name: "虚构蓝", sortOrder: 1)
        let otherTag = LedgerTag(bookID: otherBook.id, name: "虚构乙标签")
        let row = LedgerEntry(date: date, kind: .expense, amountMinor: 200, accountID: cash.id,
            category: previousCategory.name, note: "虚构目标支出", bookID: book.id, categoryID: previousCategory.id,
            createdAt: date, updatedAt: date)
        let parts = [LedgerSplitLine(accountID: cash.id, categoryID: previousCategory.id, category: previousCategory.name, amountMinor: 100),
                     LedgerSplitLine(accountID: second.id, categoryID: previousCategory.id, category: previousCategory.name, amountMinor: 200)]
        let split = LedgerEntry(date: date, kind: .expense, amountMinor: 300, category: previousCategory.name,
            note: "虚构目标组合", bookID: book.id, categoryID: previousCategory.id, splitLines: parts,
            createdAt: date, updatedAt: date)
        let archivedExpense = LedgerEntry(date: date, kind: .expense, amountMinor: 100, accountID: cash.id,
            category: previousCategory.name, note: "虚构历史原值", bookID: book.id, categoryID: previousCategory.id,
            isReimbursable: true, reimbursementStatus: .pending, createdAt: date, updatedAt: date)
        let refund = LedgerEntry(date: date, kind: .refund, amountMinor: 100, accountID: cash.id,
            sourceExpenseID: archivedExpense.id, category: "虚构退款", note: "虚构全额退款",
            bookID: book.id, createdAt: date, updatedAt: date)
        let outside = LedgerEntry(id: row.id, date: date, kind: .income, amountMinor: 55, accountID: foreign.id,
            category: "虚构乙收入", note: "虚构乙同号", bookID: otherBook.id, createdAt: date, updatedAt: date)
        let seed = LedgerDocument(books: [book, otherBook], accounts: [cash, second, foreign],
            categories: [previousCategory, target], tags: [tagA, tagB, otherTag],
            entries: [archivedExpense, outside, row, refund, split])
        let path = root.appendingPathComponent("batch-fields.json")
        let disk = LedgerPersistence(fileURL: path)
        try disk.save(seed)
        let store = LedgerStore(fileURL: path)
        store.selectBook(book.id)
        let ids: Set<UUID> = [row.id, split.id]
        func showsRefund(_ store: LedgerStore) -> Bool {
            store.entries.first { $0.id == archivedExpense.id }?.reimbursementStatus == .refunded
        }
        check(showsRefund(store), "baseline UI projects refunded status onto an old pending row")
        var expected = seed.entries
        func verify(_ label: String, _ modify: (inout LedgerEntry) -> Void) throws {
            let saved = try disk.loadOrSeed()
            check(saved.entries.count == expected.count, label + " preserves row count")
            for i in expected.indices where expected[i].bookID == book.id && ids.contains(expected[i].id) {
                modify(&expected[i])
                expected[i].updatedAt = saved.entries[i].updatedAt
            }
            check(saved.entries == expected && showsRefund(store), label + " preserves all other fields, order, and display")
        }

        check(store.batchUpdateNotes(entryIDs: ids, note: "  虚构批注  ") == nil, "batch note save")
        try verify("batch notes") { $0.note = "虚构批注" }
        check(store.batchUpdateCategory(entryIDs: ids, categoryID: target.id) == nil, "batch category save")
        try verify("batch category") {
            $0.categoryID = target.id
            $0.category = target.name
            for i in $0.splitLines.indices {
                $0.splitLines[i].categoryID = target.id
                $0.splitLines[i].category = target.name
            }
        }
        check(store.batchUpdateTag(entryIDs: ids, tagID: tagA.id, adding: true) == nil, "batch single tag save")
        try verify("single tag") { $0.tagIDs = [tagA.id] }
        check(store.batchUpdateTags(entryIDs: ids, tagIDs: [tagA.id, tagB.id], adding: true) == nil, "batch add tags")
        try verify("multiple tags") { $0.tagIDs = [tagA.id, tagB.id] }
        check(store.batchUpdateTags(entryIDs: ids, tagIDs: [tagA.id], adding: false) == nil, "batch remove tag")
        try verify("tag removal") { $0.tagIDs = [tagB.id] }
        check(store.batchUpdateExclusions(entryIDs: ids, excludeIncomeExpense: true, excludeBudget: nil) == nil,
            "batch exclusions save")
        try verify("exclusions") { $0.excludeFromIncomeExpense = true }
        check(store.batchMarkRecords(entryIDs: ids, excludeIncomeExpense: false, excludeBudget: true, pendingReimbursement: true) == nil,
            "batch markings save")
        try verify("markings") {
            $0.excludeFromBudget = true
            $0.isReimbursable = true
            $0.reimbursementStatus = .pending
        }
        let beforeInvalid = try Data(contentsOf: path)
        check(store.batchUpdateTags(entryIDs: ids, tagIDs: [otherTag.id], adding: true) != nil &&
              (try? Data(contentsOf: path)) == beforeInvalid, "invalid tag writes zero bytes")
        check(store.batchDeleteRecords(entryIDs: [row.id]) == nil, "batch delete selected record")
        expected.removeAll { $0.id == row.id && $0.bookID == book.id }
        let afterDelete = try disk.loadOrSeed()
        check(afterDelete.entries == expected && showsRefund(store) && afterDelete.entries.contains(outside),
            "only selected identity is deleted while historic fields and other book remain exact")
        check(afterDelete.books == seed.books && afterDelete.accounts == seed.accounts &&
              afterDelete.categories == seed.categories && afterDelete.tags == seed.tags,
            "ledger definitions remain exact after batch workflow")
        let reopened = LedgerStore(fileURL: path)
        reopened.selectBook(book.id)
        check(showsRefund(reopened) && reopened.balanceMinor(for: cash.id) == 9_900 &&
              reopened.balanceMinor(for: second.id) == 9_800,
            "reopening preserves expected balances and live reimbursement projection")
        let stale = LedgerStore(fileURL: path)
        stale.selectBook(book.id)
        let beforeStale = stale.entries
        var stalePublications = 0
        let observer = stale.$entries.dropFirst().sink { _ in stalePublications += 1 }
        defer { observer.cancel() }
        check(reopened.batchUpdateNotes(entryIDs: [split.id], note: "虚构先提交") == nil,
            "a second store commits the newer note")
        let winner = try Data(contentsOf: path)
        check(stale.batchUpdateNotes(entryIDs: [split.id], note: "虚构旧草稿") != nil &&
              (try? Data(contentsOf: path)) == winner &&
              stale.entries == beforeStale && stalePublications == 0,
            "stale metadata write preserves the newer bytes and publishes no intermediate records")
        print("PASS: \(count) targeted batch metadata scope checks")
    }

    private static func checkBookScope(in root: URL) throws {
        var checks = 0
        func require(_ condition: @autoclosure () throws -> Bool, _ label: String) throws {
            guard try condition() else {
                throw NSError(domain: "BatchBookScope", code: 1, userInfo: [NSLocalizedDescriptionKey: label])
            }
            checks += 1
            print("PASS: \(label)")
        }

        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let source = LedgerBook(name: "虚构编辑账本", createdAt: date)
        let other = LedgerBook(name: "虚构隔离账本", createdAt: date, sortOrder: 1)
        let cash = LedgerAccount(name: "虚构现金", openingBalanceMinor: 5_000, bookID: source.id)
        let receiving = LedgerAccount(name: "虚构收款账户", openingBalanceMinor: 2_000, bookID: source.id, sortOrder: 1)
        var disabled = LedgerAccount(name: "虚构不参与记账账户", openingBalanceMinor: 1_000, bookID: source.id, sortOrder: 2)
        disabled.selectableForRecords = false
        let outsideCash = LedgerAccount(name: "虚构隔离现金", openingBalanceMinor: 4_000, bookID: other.id)
        let expense = LedgerCategory(bookID: source.id, name: "虚构餐饮", kind: .expense)
        let outsideCategory = LedgerCategory(bookID: other.id, name: expense.name, kind: .expense)
        let row = LedgerEntry(date: date, kind: .expense, amountMinor: 250, accountID: cash.id,
                              category: expense.name, note: "虚构选中支出", bookID: source.id, categoryID: expense.id)
        let outside = LedgerEntry(id: row.id, date: date, kind: .expense, amountMinor: 625, accountID: outsideCash.id,
                                  category: outsideCategory.name, note: "虚构隔离支出", bookID: other.id, categoryID: outsideCategory.id)
        let suiteName = "ApolloCost.BatchBookScope." + UUID().uuidString
        let preferences = UserDefaults(suiteName: suiteName)!
        defer { preferences.removePersistentDomain(forName: suiteName) }

        func fixture(_ name: String, rows: [LedgerEntry], extraCategories: [LedgerCategory] = []) throws
            -> (LedgerStore, LedgerPersistence, URL) {
            let directory = root.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let path = directory.appendingPathComponent("ledger.json")
            let persistence = LedgerPersistence(fileURL: path)
            try persistence.save(LedgerDocument(books: [source, other], accounts: [cash, receiving, disabled, outsideCash],
                                                categories: [expense, outsideCategory] + extraCategories, tags: [], entries: rows))
            let store = LedgerStore(fileURL: path, preferences: preferences)
            store.selectBook(source.id)
            return (store, persistence, path)
        }

        let (store, persistence, path) = try fixture("same-id-different-book", rows: [outside, row])
        let initialBytes = try Data(contentsOf: path)
        try require(!store.selectableAccounts().contains { $0.id == disabled.id } &&
                    store.batchUpdateAccount(entryIDs: [row.id], accountID: disabled.id) != nil &&
                    (try Data(contentsOf: path)) == initialBytes, "batch account writes enforce the chooser's disabled-account restriction")
        try require(store.batchUpdateCurrency(entryIDs: [row.id], currencyCode: "USD", rate: "7.20") == nil,
                    "ordinary conversion succeeds in the active book")
        let converted = try persistence.loadOrSeed()
        let convertedRow = converted.entries.first { $0.bookID == source.id }
        try require(convertedRow?.amountMinor == 1_800 && convertedRow?.originalAmountMinor == 250 &&
                    convertedRow?.currencyCode == "USD" && store.balanceMinor(for: cash.id) == 3_200,
                    "only the selected bill converts USD 2.50 to CNY 18.00")
        try require(converted.entries.first { $0.bookID == other.id } == outside,
                    "another book's bill with the same ID remains exact")
        let reopened = LedgerStore(fileURL: path, preferences: preferences)
        reopened.selectBook(source.id)
        try require(reopened.entries == converted.entries.filter { $0.bookID == source.id },
                    "reopening retains the correctly scoped conversion")

        let fee = LedgerEntry(id: row.id, date: date, kind: .transfer, amountMinor: 200, fromAccountID: cash.id,
                              toAccountID: receiving.id, feeMinor: 25, feeAccountID: cash.id,
                              category: "账户互转", note: "虚构带手续费转账", bookID: source.id)
        let (feeStore, feePersistence, _) = try fixture("fee-duplicate", rows: [outside, fee])
        try require(feeStore.batchUpdateCurrency(entryIDs: [fee.id], currencyCode: "USD", rate: "7.20") == nil,
                    "fee conversion targets the selected transfer")
        let feeResult = try feePersistence.loadOrSeed()
        let changedFee = feeResult.entries.first { $0.bookID == source.id }
        try require(changedFee?.amountMinor == 1_440 && changedFee?.feeMinor == 180 &&
                    changedFee?.originalAmountMinor == 200 && changedFee?.originalFeeMinor == 25 &&
                    feeStore.balanceMinor(for: cash.id) == 3_380 && feeStore.balanceMinor(for: receiving.id) == 3_440 &&
                    feeResult.entries.first { $0.bookID == other.id } == outside,
                    "foreign fee and both cash balances are correct and the outside bill stays exact")

        let (conflict, _, conflictPath) = try fixture("move-conflict", rows: [outside, row])
        let conflictBytes = try Data(contentsOf: conflictPath)
        let beforeFiles = try FileManager.default.contentsOfDirectory(atPath: conflictPath.deletingLastPathComponent().path).sorted()
        try require(conflict.batchMoveRecords(entryIDs: [row.id], to: other.id)?.contains("编号") == true,
                    "batch move rejects an ambiguous identifier")
        try require(conflict.moveEntry(row.id, to: other.id, categoryID: outsideCategory.id)?.contains("编号") == true,
                    "the bill detail move also rejects an ambiguous identifier")
        let edit = conflict.makeDraft(kind: .expense, editing: row.id)
        edit.targetBookID = other.id
        edit.selectCategory(outsideCategory)
        try require(conflict.save(edit)?.contains("编号") == true, "a cross-book edit draft blocks the same conflict")
        let afterFiles = try FileManager.default.contentsOfDirectory(atPath: conflictPath.deletingLastPathComponent().path).sorted()
        try require((try Data(contentsOf: conflictPath)) == conflictBytes && afterFiles == beforeFiles &&
                    conflict.activeBookID == source.id && conflict.accounts.contains { $0.id == cash.id && $0.sharedAcrossBooks != true },
                    "conflicts leave bytes, active book, private account scope and directory contents intact")

        let refundCategory = LedgerCategory(bookID: source.id, name: "虚构退款", kind: .refund)
        let refund = LedgerEntry(date: date, kind: .refund, amountMinor: 75, accountID: cash.id,
                                 sourceExpenseID: row.id, category: refundCategory.name, note: "虚构退款",
                                 bookID: source.id, categoryID: refundCategory.id)
        var outsideCopy = outside
        outsideCopy.id = refund.id
        let (linked, _, linkedPath) = try fixture("linked-refund-conflict", rows: [row, refund, outsideCopy], extraCategories: [refundCategory])
        let linkedBytes = try Data(contentsOf: linkedPath)
        try require(linked.batchMoveRecords(entryIDs: [row.id], to: other.id)?.contains("编号") == true &&
                    (try Data(contentsOf: linkedPath)) == linkedBytes && linked.activeBookID == source.id,
                    "batch move also checks identities of refunds included with the selected original expense")

        var duplicateWithinBook = row
        duplicateWithinBook.note = "虚构本账本重复行"
        let (missing, _, missingPath) = try fixture("duplicate-masked-missing", rows: [row, duplicateWithinBook])
        let missingBytes = try Data(contentsOf: missingPath)
        try require(missing.batchUpdateNotes(entryIDs: [row.id, UUID()], note: "不应写入")?.contains("重复") == true &&
                    (try Data(contentsOf: missingPath)) == missingBytes,
                    "two rows sharing one ID cannot disguise a missing selection with the same row count")
        print("PASS: \(checks) isolated batch book-scope and identity checks")
    }
}
