import Foundation

@main @MainActor enum OverpaidClaimMoveChecks {
    static func main() throws {
        var checks = 0
        func check(_ value: @autoclosure () -> Bool, _ label: String) { precondition(value(), label); checks += 1 }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("apollocost-overpaid-move-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = LedgerBook(name: "实验多报源"), target = LedgerBook(name: "实验多报目标"), other = LedgerBook(name: "实验保持原样")
        let a = LedgerAccount(name: "实验垫付", openingBalanceMinor: 10000, bookID: source.id)
        let b = LedgerAccount(name: "实验到账", openingBalanceMinor: 0, bookID: source.id)
        let targetCash = LedgerAccount(name: "实验目标普通账户", openingBalanceMinor: 0, bookID: target.id)
        let dining = LedgerCategory(bookID: source.id, name: "餐饮", kind: .expense)
        let ordinarySource = LedgerCategory(bookID: source.id, name: "报销收入", kind: .income)
        let ordinaryTarget = LedgerCategory(bookID: target.id, name: "报销收入", kind: .income)
        let otherCategory = LedgerCategory(bookID: other.id, name: "实验收入", kind: .income)
        let date = Date(timeIntervalSinceNow: -3600)
        let expense = LedgerEntry(date: date, kind: .expense, amountMinor: 1000, accountID: a.id, category: dining.name,
                                  note: "实验BH原支出", bookID: source.id, categoryID: dining.id,
                                  isReimbursable: true, reimbursementStatus: .pending)
        let untouched = LedgerEntry(date: date, kind: .income, amountMinor: 777, category: otherCategory.name,
                                    note: "实验不可变记录", bookID: other.id, categoryID: otherCategory.id)
        let seed = LedgerDocument(books: [source, target, other], accounts: [a, b, targetCash],
                                  categories: [dining, ordinarySource, ordinaryTarget, otherCategory], tags: [], entries: [expense, untouched])
        for sameAccount in [true, false] {
            let path = root.appendingPathComponent(sameAccount ? "same.json" : "different.json")
            try LedgerPersistence(fileURL: path).save(seed)
            let store = LedgerStore(fileURL: path); store.selectBook(source.id)
            let endpoint = sameAccount ? a.id : b.id
            check(store.applyReimbursement(expenseID: expense.id, amountText: "12", date: Date(timeIntervalSinceNow: -1800),
                                           accountID: endpoint, remainderPolicy: .closeRemainder,
                                           note: "实验BH到账", splitsPendingRemainder: true) == nil, "BH direct12 on source10")
            let before = try LedgerPersistence(fileURL: path).loadOrSeed()
            let parent = before.entries.first { $0.id == expense.id }!
            let receipt = before.entries.first { $0.isClaimIncome(for: parent.id) }!
            let difference = before.entries.first { $0.reimbursementAdjustmentReceiptID == receipt.id }!
            let ids: Set<UUID> = [parent.id, receipt.id, difference.id]
            let systemCategory = before.categories.first { $0.id == receipt.categoryID }!
            check(parent.amountMinor == 1000 && parent.reimbursementAmountMinor == 1000 && parent.reimbursementSettled == true, "principal and applied amount remain10")
            check(receipt.amountMinor == 1200 && difference.kind == .income && difference.amountMinor == 200 && difference.accountID == endpoint, "overpaid difference follows receipt endpoint")
            check(systemCategory.isReimbursementSystemCategory == true && systemCategory.id != ordinarySource.id, "explicit system origin never steals user same-name category")
            check(store.ordinaryEntryCategories.contains { $0.id == ordinarySource.id } && !store.ordinaryEntryCategories.contains { $0.id == systemCategory.id }, "ordinary picker keeps user same-name and excludes only marked system")
            check(before.categories.first { $0.id == ordinarySource.id } == ordinarySource, "user category metadata unchanged")
            check(store.batchMoveRecords(entryIDs: [parent.id], to: target.id) == nil, "parent-only forward carries overpaid closure")
            let moved = try LedgerPersistence(fileURL: path).loadOrSeed()
            let rows = moved.entries.filter { ids.contains($0.id) }
            check(rows.count == 3 && rows.allSatisfy { $0.bookID == target.id } && moved.entries.count == before.entries.count, "exact3 original IDs and no duplicates")
            for original in [parent, receipt, difference] {
                let actual = rows.first { $0.id == original.id }!
                var expected = original; expected.bookID = target.id; expected.categoryID = actual.categoryID; expected.category = actual.category; expected.updatedAt = actual.updatedAt
                expected.retainAccountPostings(original.referencedAccountIDs.intersection(Set([a.id, b.id])))
                check(actual == expected, "all financial/link/date/note fields and retained source accounts preserved")
            }
            let targetReceipt = rows.first { $0.id == receipt.id }!, targetDifference = rows.first { $0.id == difference.id }!
            check(targetReceipt.categoryID == targetDifference.categoryID && targetReceipt.categoryID != ordinaryTarget.id, "receipt/difference use same system target category, not user category")
            check(moved.categories.first { $0.id == targetReceipt.categoryID }?.isReimbursementSystemCategory == true, "system origin survives missing-target copy")
            check(store.ordinaryEntryCategories.contains { $0.id == ordinaryTarget.id } && !store.ordinaryEntryCategories.contains { $0.id == targetReceipt.categoryID }, "target ordinary category presentation stays separate")
            check(moved.entries.first { $0.id == untouched.id } == before.entries.first { $0.id == untouched.id } && moved.books == before.books && moved.tags == before.tags, "other book entry/books/tags untouched")
            check(store.balanceMinor(for: a.id, in: source.id) == (sameAccount ? 10200 : 9000) && store.balanceMinor(for: b.id, in: source.id) == (sameAccount ? 0 : 1200), "move never repeats cash or counts difference as cash")
            let summary = LedgerSearchEngine.summary(rows, document: moved)!
            check(summary.expense == 0 && summary.income == 200 && summary.reimbursed == 1000 && summary.reimbursementIncome == 1200, "BH summary income2 settled10 receipt12")
            let reopened = LedgerStore(fileURL: path); reopened.selectBook(target.id)
            check(reopened.entries.filter { ids.contains($0.id) }.count == 3 && reopened.reimbursementOverviewTotals.reimbursed == 1000 && reopened.reimbursementOverviewTotals.income == 1200, "real store reload retains complete closure")
            check(reopened.batchMoveRecords(entryIDs: [parent.id], to: source.id) == nil, "parent-only reverse")
            let returned = try LedgerPersistence(fileURL: path).loadOrSeed()
            for original in [parent, receipt, difference] {
                let actual = returned.entries.first { $0.id == original.id }!
                var expected = original; expected.updatedAt = actual.updatedAt
                check(actual == expected, "roundtrip restores original category ID and financial metadata")
            }
            let noteDraft = reopened.makeDraft(kind: .income, editing: difference.id); noteDraft.note = "实验差额修改备注"
            check(reopened.save(noteDraft) == nil && reopened.entries.first { $0.id == difference.id }?.categoryID == difference.categoryID && reopened.categories.first { $0.id == difference.categoryID }?.isReimbursementSystemCategory == true, "editing difference note preserves explicit system identity beside user same-name")
            check(reopened.cancelReplicaReimbursement(expenseIDs: [parent.id]) == nil && !reopened.entries.contains { $0.id == receipt.id || $0.id == difference.id } && reopened.balanceMinor(for: a.id, in: source.id) == 9000 && reopened.balanceMinor(for: b.id, in: source.id) == 0, "cancel removes receipt/difference once and restores pending cash")
            if !sameAccount {
                var legacyClaim = before
                legacyClaim.categories.removeAll { $0.id == ordinarySource.id || $0.id == ordinaryTarget.id }
                for i in legacyClaim.categories.indices where legacyClaim.categories[i].id == receipt.categoryID { legacyClaim.categories[i].isReimbursementSystemCategory = nil }
                let lf = root.appendingPathComponent("legacy-claim.json"); try LedgerPersistence(fileURL: lf).save(legacyClaim)
                let legacyStore = LedgerStore(fileURL: lf); legacyStore.selectBook(source.id)
                check(legacyStore.updateReplicaReimbursementReceipt(receiptID: receipt.id, amountText: "14", accountID: endpoint, date: receipt.date, note: receipt.note) == nil && legacyStore.entries.first { $0.id == difference.id }?.categoryID == receipt.categoryID, "legacy receipt edits retain existing classification identity")
                check(legacyStore.categories.first { $0.id == receipt.categoryID }?.isReimbursementSystemCategory == nil && legacyStore.ordinaryEntryCategories.contains { $0.id == receipt.categoryID }, "legacy name alone never becomes a hidden system marker")
                check(legacyStore.batchMoveRecords(entryIDs: [parent.id], to: target.id) == nil && legacyStore.batchMoveRecords(entryIDs: [parent.id], to: source.id) == nil, "unambiguous legacy closure still migrates and returns")
                for mode in ["missing", "duplicate", "amount", "kind", "source-account", "category", "cross-book", "foreign", "child", "group", "refund", "receipt-only", "difference-only"] {
                    var bad = before
                    let r = bad.entries.firstIndex { $0.id == receipt.id }!, d = bad.entries.firstIndex { $0.id == difference.id }!
                    switch mode {
                    case "missing": bad.entries.remove(at: d)
                    case "duplicate": var copy = difference; copy.id = UUID(); bad.entries.append(copy)
                    case "amount": bad.entries[d].amountMinor = 201
                    case "kind": bad.entries[d].kind = .expense
                    case "source-account": bad.entries[d].accountID = a.id
                    case "category": bad.entries[d].categoryID = ordinarySource.id
                    case "cross-book": bad.entries[d].bookID = other.id
                    case "foreign": bad.entries[d].currencyCode = "USD"; bad.entries[d].originalAmountMinor = 20; bad.entries[d].exchangeRate = "10"
                    case "child": bad.entries.append(LedgerEntry(date: date, kind: .refund, amountMinor: 1, sourceExpenseID: difference.id, category: "退款", note: "实验关联", bookID: source.id))
                    case "group": bad.entries[r].reimbursementBatchID = UUID(); bad.entries[r].reimbursementAllocations = [parent.id.uuidString: 1200]
                    case "refund": bad.entries.append(LedgerEntry(date: date, kind: .refund, amountMinor: 1, sourceExpenseID: parent.id, category: "退款", note: "实验退款", bookID: source.id))
                    default: break
                    }
                    let f = root.appendingPathComponent(mode + ".json")
                    if ["group"].contains(mode) {
                        do { try LedgerPersistence(fileURL: f).save(bad); preconditionFailure(mode) }
                        catch CocoaError.fileReadCorruptFile {
                            check(!FileManager.default.fileExists(atPath: f.path), "reject invalid v45 receipt: " + mode)
                        }
                        continue
                    }
                    try LedgerPersistence(fileURL: f).save(bad)
                    let blocked = LedgerStore(fileURL: f); blocked.selectBook(source.id); let bytes = try Data(contentsOf: f)
                    let selected: Set<UUID> = [mode == "receipt-only" ? receipt.id : mode == "difference-only" ? difference.id : parent.id]
                    check(blocked.batchMoveRecords(entryIDs: selected, to: target.id) != nil && (try? Data(contentsOf: f)) == bytes, "malformed/unsupported closure no write: " + mode)
                }
                let f = root.appendingPathComponent("failure.json"); try LedgerPersistence(fileURL: f).save(before)
                let failing = LedgerStore(fileURL: f); failing.selectBook(source.id); let prior = failing.searchDocument
                try FileManager.default.removeItem(at: f); try FileManager.default.createDirectory(at: f, withIntermediateDirectories: false)
                check(failing.batchMoveRecords(entryIDs: [parent.id], to: target.id) != nil && failing.searchDocument.entries == prior.entries && failing.searchDocument.categories == prior.categories && failing.searchDocument.accounts == prior.accounts, "persistence failure publishes no partial closure or categories")
            }
        }
        let legacy = LedgerCategory(bookID: source.id, name: "报销收入", kind: .income)
        let encoded = try JSONEncoder().encode(legacy)
        check(!String(decoding: encoded, as: UTF8.self).contains("isReimbursementSystemCategory"), "nil provenance omitted for backwards-compatible ordinary category")
        let decodedLegacy = try JSONDecoder().decode(LedgerCategory.self, from: encoded)
        check(decodedLegacy.isOrdinaryEntryCategory, "legacy missing provenance never hidden by name")
        let f = root.appendingPathComponent("ordinary-create.json"); try LedgerPersistence(fileURL: f).save(seed)
        let ordinaryStore = LedgerStore(fileURL: f); ordinaryStore.selectBook(target.id)
        let ordinaryDraft = ordinaryStore.makeDraft(kind: .income); ordinaryDraft.category = ordinaryTarget.name; ordinaryDraft.amountText = "1"; ordinaryDraft.accountID = targetCash.id; ordinaryDraft.note = "实验普通收入"
        check(ordinaryStore.save(ordinaryDraft) == nil && ordinaryStore.entries.first { $0.note == ordinaryDraft.note }?.categoryID == ordinaryTarget.id, "ordinary save selects user same-name category identity")
        var onlySystemSeed = seed; onlySystemSeed.categories.removeAll { $0.id == ordinarySource.id }
        let sf = root.appendingPathComponent("create-beside-system.json"); try LedgerPersistence(fileURL: sf).save(onlySystemSeed)
        let userStore = LedgerStore(fileURL: sf); userStore.selectBook(source.id)
        check(userStore.applyReimbursement(expenseID: expense.id, amountText: "12", date: Date(timeIntervalSinceNow: -1800), accountID: b.id, remainderPolicy: .closeRemainder, note: "实验来源标记", splitsPendingRemainder: true) == nil, "create only explicit system category")
        let systemID = userStore.categories.first { $0.isReimbursementSystemCategory == true }!.id
        userStore.saveCategory(id: nil, name: "报销收入", kind: .income)
        check(userStore.taxonomyMessage == "分类已添加。" && userStore.ordinaryEntryCategories.contains { $0.name == "报销收入" } && userStore.entries.first { $0.isClaimIncome(for: expense.id) }?.categoryID == systemID, "ordinary same-name creation allowed without changing receipt classification")
        let safeBytes = try Data(contentsOf: sf)
        userStore.saveCategory(id: systemID, name: "实验误编辑系统分类", kind: .income)
        check(userStore.taxonomyMessage != "分类已更新。" && (try? Data(contentsOf: sf)) == safeBytes, "ordinary category API cannot edit system category")
        let beforeCopy = try LedgerPersistence(fileURL: sf).loadOrSeed()
        check(userStore.copyBook(source.id) == nil, "copy book with both system and ordinary same-name classifications")
        let afterCopy = try LedgerPersistence(fileURL: sf).loadOrSeed()
        let copiedBook = afterCopy.books.first { book in !beforeCopy.books.contains { $0.id == book.id } }!
        let copiedCategories = afterCopy.categories.filter { $0.bookID == copiedBook.id }
        check(afterCopy.entries == beforeCopy.entries && afterCopy.accounts == beforeCopy.accounts && afterCopy.tags == beforeCopy.tags, "classification-only copy leaves records and cash accounts untouched")
        check(copiedCategories.count == beforeCopy.categories.filter { $0.bookID == source.id }.count && copiedCategories.filter { $0.isReimbursementSystemCategory == true }.count == 1, "book copy retains explicit system-category provenance")
        check(beforeCopy.categories.allSatisfy { original in afterCopy.categories.contains(original) }, "book copy preserves every original classification")
        let reopenedCopy = LedgerStore(fileURL: sf); reopenedCopy.selectBook(copiedBook.id)
        check(reopenedCopy.ordinaryEntryCategories.filter { $0.name == "报销收入" }.count == 1 && !reopenedCopy.ordinaryEntryCategories.contains { $0.isReimbursementSystemCategory == true }, "copied book reload keeps ordinary same-name visible and system category hidden")
        print("PASS: \(checks) isolated overpaid-claim migration and system-category provenance checks")
    }
}
