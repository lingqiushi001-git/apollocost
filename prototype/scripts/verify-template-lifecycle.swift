import Foundation

@main struct TemplateLifecycleCheck {
    @MainActor static func main() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ApolloCostTemplateLifecycle-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        if CommandLine.arguments.contains("--application") {
            try verifyApplication(at: root)
            return
        }
        if CommandLine.arguments.contains("--draft-conflicts") {
            try verifyDraftConflicts(at: root)
            return
        }

        var checks = 0
        func expect(_ value: @autoclosure () -> Bool, _ name: String) {
            guard value() else { fputs("FAIL: \(name)\n", stderr); exit(1) }
            checks += 1
        }
        func fixture(_ name: String, _ document: LedgerDocument) throws -> (LedgerStore, URL) {
            let url = root.appendingPathComponent(name + ".json")
            try LedgerPersistence(fileURL: url).save(document)
            return (LedgerStore(fileURL: url), url)
        }
        func expenseDraft(_ store: LedgerStore, accountID: UUID, category: LedgerCategory, amount: String = "1") -> EntryDraft {
            let draft = store.makeDraft(kind: .expense)
            draft.accountID = accountID
            draft.category = category.name
            draft.amountText = amount
            draft.note = "虚构模板备注"
            return draft
        }

        var document = LedgerDocument.starter()
        let bookID = document.books[0].id
        let accountA = document.accounts[0]
        let accountB = document.accounts[1]
        let clothing = document.categories.first { $0.bookID == bookID && $0.kind == .expense && $0.name == "服饰" }!
        let wage = document.categories.first { $0.bookID == bookID && $0.kind == .income && $0.name == "工资" }!
        let tag = LedgerTag(bookID: bookID, name: "模板生命周期测试")
        document.tags.append(tag)
        let original = LedgerEntry(date: Date(), kind: .income, amountMinor: 500, accountID: accountA.id,
                                   category: wage.name, note: "原始虚构账单", bookID: bookID,
                                   categoryID: wage.id)
        document.entries = [original]
        let (store, ledgerURL) = try fixture("lifecycle", document)
        let ledgerBefore = try Data(contentsOf: ledgerURL)

        let draft = expenseDraft(store, accountID: accountA.id, category: clothing)
        draft.tagIDs = [tag.id]
        draft.excludeFromBudget = true
        expect(store.saveRecordTemplate(draft: draft, name: "  衣物  ") == nil, "create a template from a draft without posting a transaction")
        expect(store.entries.count == 1 && (try? Data(contentsOf: ledgerURL)) == ledgerBefore, "template creation leaves ledger bytes and entries unchanged")
        let created = store.currentBookTemplates.first!
        let templateID = created.id
        let innerEntryID = created.entry.id
        let createdAt = created.createdAt
        expect(created.name == "衣物" && created.entry.amountMinor == 100 && created.entry.accountID == accountA.id && created.entry.tagIDs == [tag.id] && created.entry.excludeFromBudget, "new template snapshots amount, account, category, tag, and flags")

        let edit = store.makeDraftForTemplateEditing(templateID)
        expect(edit != nil && edit?.editingEntryID == nil && edit?.amountText == "1" && edit?.tagIDs == [tag.id], "template edit creates a detached draft with restored fields")
        edit?.amountText = "2.35"
        edit?.note = "更新后的虚构备注"
        expect(store.saveRecordTemplate(draft: edit!, name: "衣物月度", editingID: templateID) == nil, "update and rename a template")
        let updated = store.currentBookTemplates.first!
        expect(store.currentBookTemplates.count == 1 && updated.id == templateID && updated.createdAt == createdAt && updated.entry.id == innerEntryID, "template update preserves row identity and creation time")
        expect(updated.name == "衣物月度" && updated.entry.amountMinor == 235 && updated.entry.note == "更新后的虚构备注" && updated.entry.tagIDs == [tag.id], "template update changes requested values without dropping references")
        expect(store.entries.count == 1 && (try? Data(contentsOf: ledgerURL)) == ledgerBefore, "template edit does not write or alter bills")

        let reloaded = LedgerStore(fileURL: ledgerURL)
        let restored = reloaded.makeDraftFromTemplate(templateID)
        expect(restored?.editingEntryID == nil && restored?.amountText == "2.35" && restored?.accountID == accountA.id && restored?.tagIDs == [tag.id], "reloaded template opens a fresh ordinary-entry draft")
        expect(reloaded.makeDraftForTemplateEditing(templateID)?.editingEntryID == nil, "reloaded template can be edited without binding to a real entry")

        let transfer = store.makeDraft(kind: .transfer)
        transfer.fromAccountID = nil
        transfer.toAccountID = accountB.id
        transfer.amountText = "3"
        transfer.category = "账户互转"
        expect(store.saveRecordTemplate(draft: transfer, name: "外部转入") == nil, "ordinary external transfer side can be templated")
        let transferTemplate = store.currentBookTemplates.first { $0.name == "外部转入" }!
        let transferDraft = store.makeDraftFromTemplate(transferTemplate.id)
        expect(transferDraft != nil && transferDraft?.fromAccountID == nil && transferDraft?.toAccountID == accountB.id, "an intentional external transfer endpoint remains nil")

        let income = store.makeDraft(kind: .income)
        income.accountID = accountA.id; income.category = wage.name; income.amountText = "4"
        expect(store.saveRecordTemplate(draft: income, name: "收入模板") == nil, "ordinary CNY income is supported")
        let incomeTemplate = store.currentBookTemplates.first { $0.name == "收入模板" }!
        expect(store.makeDraftFromTemplate(incomeTemplate.id)?.category == wage.name, "income category and account can be restored")
        let sameAccountTransfer = store.makeDraft(kind: .transfer)
        sameAccountTransfer.fromAccountID = accountA.id; sameAccountTransfer.toAccountID = accountA.id
        sameAccountTransfer.amountText = "1"; sameAccountTransfer.category = "账户互转"
        expect(store.saveRecordTemplate(draft: sameAccountTransfer, name: "同账户转账") == nil, "template behavior preserves the store's permitted same-account transfer rule")

        let crossBook = try fixture("cross-book", document)
        let crossDraft = expenseDraft(crossBook.0, accountID: accountA.id, category: clothing)
        expect(crossBook.0.saveRecordTemplate(draft: crossDraft, name: "当前账本模板") == nil, "prepare a template for cross-book isolation")
        let foreignTemplateID = crossBook.0.currentBookTemplates[0].id
        expect(crossBook.0.addBook(name: "第二虚构账本") == nil && crossBook.0.currentBookTemplates.isEmpty, "switching books hides another book's templates")
        let foreignEdit = crossBook.0.makeDraftForTemplateEditing(foreignTemplateID) ?? crossBook.0.makeDraft(kind: .expense)
        expect(crossBook.0.saveRecordTemplate(draft: foreignEdit, name: "跨账本覆盖", editingID: foreignTemplateID) != nil, "editing a template from another book is rejected")
        expect(crossBook.0.deleteRecordTemplate(foreignTemplateID) != nil, "deleting a template from another book is rejected")

        let failed = try fixture("write-failure", document)
        let failedTemplateURL = failed.1.deletingPathExtension().appendingPathExtension("templates.json")
        try FileManager.default.createDirectory(at: failedTemplateURL, withIntermediateDirectories: true)
        let failedDraft = expenseDraft(failed.0, accountID: accountA.id, category: clothing)
        expect(failed.0.saveRecordTemplate(draft: failedDraft, name: "不可写模板") != nil && failed.0.currentBookTemplates.isEmpty, "failed atomic write does not publish a new template")
        expect(failed.0.entries.count == 1 && (try? Data(contentsOf: failed.1)) == (try? Data(contentsOf: ledgerURL)), "failed template write leaves ledger unchanged")

        let failedUpdate = try fixture("update-write-failure", document)
        let beforeUpdateDraft = expenseDraft(failedUpdate.0, accountID: accountA.id, category: clothing)
        expect(failedUpdate.0.saveRecordTemplate(draft: beforeUpdateDraft, name: "保存前名称") == nil, "prepare a saved template for update failure")
        let beforeUpdate = failedUpdate.0.currentBookTemplates[0]
        let updateSidecar = failedUpdate.1.deletingPathExtension().appendingPathExtension("templates.json")
        try FileManager.default.removeItem(at: updateSidecar)
        try FileManager.default.createDirectory(at: updateSidecar, withIntermediateDirectories: true)
        let updateDraft = failedUpdate.0.makeDraftForTemplateEditing(beforeUpdate.id)!
        updateDraft.amountText = "9"
        expect(failedUpdate.0.saveRecordTemplate(draft: updateDraft, name: "不应发布", editingID: beforeUpdate.id) != nil, "failed update write returns an error")
        expect(failedUpdate.0.currentBookTemplates.count == 1 && failedUpdate.0.currentBookTemplates[0].name == beforeUpdate.name && failedUpdate.0.currentBookTemplates[0].entry.amountMinor == beforeUpdate.entry.amountMinor, "failed update leaves the published template untouched")
        expect((try? Data(contentsOf: failedUpdate.1)) == (try? Data(contentsOf: ledgerURL)), "failed update does not write the ledger")

        let invalid = try fixture("invalid-sidecar", document)
        let invalidTemplateURL = invalid.1.deletingPathExtension().appendingPathExtension("templates.json")
        let invalidBytes = Data("{invalid json".utf8)
        try invalidBytes.write(to: invalidTemplateURL)
        let invalidStore = LedgerStore(fileURL: invalid.1)
        let invalidDraft = expenseDraft(invalidStore, accountID: accountA.id, category: clothing)
        expect(invalidStore.saveRecordTemplate(draft: invalidDraft, name: "不应保存") != nil && invalidStore.deleteRecordTemplate(UUID()) != nil, "invalid sidecar blocks template mutations")
        expect(invalidStore.currentBookTemplates.isEmpty && (try? Data(contentsOf: invalidTemplateURL)) == invalidBytes, "invalid sidecar is preserved without partial publication")

        let stale = try fixture("stale-reference", document)
        let staleDraft = expenseDraft(stale.0, accountID: accountA.id, category: clothing)
        staleDraft.tagIDs = [tag.id]
        expect(stale.0.saveRecordTemplate(draft: staleDraft, name: "引用边界") == nil, "prepare a template for copy-validity checks")
        var staleTemplates = stale.0.savedRecordTemplates
        staleTemplates[0].entry.tagIDs = [UUID()]
        let staleTemplateURL = stale.1.deletingPathExtension().appendingPathExtension("templates.json")
        let staleEncoder = JSONEncoder(); staleEncoder.dateEncodingStrategy = .iso8601
        try staleEncoder.encode(staleTemplates).write(to: staleTemplateURL, options: .atomic)
        let staleStore = LedgerStore(fileURL: stale.1)
        expect(staleStore.makeDraftFromTemplate(staleTemplates[0].id) == nil && staleStore.makeDraftForTemplateEditing(staleTemplates[0].id) == nil, "template with an unavailable tag is neither copied nor edited")
        expect(staleStore.saveRecordTemplate(draft: expenseDraft(staleStore, accountID: accountA.id, category: clothing), name: "覆盖失效", editingID: staleTemplates[0].id) != nil, "editing refuses to silently drop an unavailable tag reference")
        expect(staleStore.deleteRecordTemplate(staleTemplates[0].id) == nil && staleStore.currentBookTemplates.isEmpty, "invalid reference can be removed without rewriting a ledger entry")

        expect(store.deleteUnusedTag(tag.id) != nil && store.deleteUnusedCategory(clothing.id) != nil, "active templates retain their tag and category references")
        expect(store.deleteRecordTemplate(templateID) == nil, "delete a template in its owning book")
        expect(store.deleteUnusedTag(tag.id) == nil && store.deleteUnusedCategory(clothing.id) == nil, "deleting a template releases its tag and category references")
        expect(store.entries.count == 1 && store.entries[0].id == original.id, "template deletion never removes its original bill")

        print("PASS: \(checks) template lifecycle checks")
    }

    @MainActor private static func verifyDraftConflicts(at root: URL) throws {
        let path = root.appendingPathComponent("ledger.json")
        let templatePath = path.deletingPathExtension().appendingPathExtension("templates.json")
        var seed = LedgerDocument.starter()
        let firstBook = seed.books[0]
        let secondBook = LedgerBook(name: "虚构模板乙账")
        seed.books.append(secondBook)
        seed.categories += LedgerDocument.defaultCategories(bookID: secondBook.id)
        try LedgerPersistence(fileURL: path).save(seed)
        let storage = try LedgerFilePreferences(fileURL: root.appendingPathComponent("ledger.preferences.json"))
        let store = LedgerStore(fileURL: path, preferences: storage)
        var count = 0
        func expect(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
            guard try condition() else {
                throw NSError(domain: "TemplateDraftConflicts", code: 1,
                    userInfo: [NSLocalizedDescriptionKey: message])
            }
            count += 1
        }

        func newDraft(_ amount: String) -> EntryDraft {
            let draft = store.makeDraftForNewRecordTemplate()!
            draft.accountID = nil
            draft.amountText = amount
            draft.category = "餐饮"
            draft.note = "虚构草稿"
            return draft
        }

        store.selectBook(firstBook.id)
        let ledgerA = try Data(contentsOf: path)
        let ledgerBefore = try LedgerPersistence(fileURL: path).loadOrSeed()
        try expect(store.saveRecordTemplate(draft: newDraft("1"), name: "虚构原模板") == nil, "create source template")
        let original = store.currentBookTemplates[0]
        let firstEdit = store.makeDraftForTemplateEditing(original.id)!
        let staleEdit = store.makeDraftForTemplateEditing(original.id)!
        firstEdit.amountText = "2.35"
        firstEdit.note = "虚构先提交备注"
        try expect(store.saveRecordTemplate(draft: firstEdit, name: "虚构先提交", editingID: original.id) == nil,
                   "first editor can save")
        let winner = store.currentBookTemplates[0]
        let winnerBytes = try Data(contentsOf: templatePath)
        staleEdit.amountText = "9"
        try expect(store.saveRecordTemplate(draft: staleEdit, name: "虚构滞后", editingID: original.id)?.contains("其他窗口") == true,
                   "a second editor cannot overwrite a template changed in the same shared store")
        try expect(try store.currentBookTemplates[0] == winner && Data(contentsOf: templatePath) == winnerBytes,
                   "failed update preserves the winning row and exact file")
        try expect(store.deleteRecordTemplate(original.id, expected: original)?.contains("其他窗口") == true,
                   "a pre-existing confirmation cannot delete an updated template")
        try expect(try Data(contentsOf: templatePath) == winnerBytes, "stale confirmation leaves template bytes untouched")
        try expect(store.saveRecordTemplate(draft: staleEdit, name: "虚构误新增") != nil && store.currentBookTemplates.count == 1,
                   "an edit draft cannot fall back to creating a template")
        try expect(try Data(contentsOf: path) == ledgerA, "all edit and delete conflicts leave book A's ledger bytes unchanged")

        let draftA = newDraft("4.52")
        store.selectBook(secondBook.id)
        let ledgerB = try Data(contentsOf: path)
        try expect(store.currentBookTemplates.isEmpty, "second book initially has no templates")
        try expect(store.saveRecordTemplate(draft: draftA, name: "虚构甲账待存")?.contains("所属账本") == true,
                   "a new draft cannot follow the shared active book into another book")
        try expect(try Data(contentsOf: templatePath) == winnerBytes && store.currentBookTemplates.isEmpty,
                   "rejected cross-book save writes neither book")
        try expect(store.saveRecordTemplate(draft: newDraft("6.12"), name: "虚构乙账独立") == nil,
                   "book B can still save its own template")
        try expect(try Data(contentsOf: path) == ledgerB, "book B template creation leaves the ledger file untouched")
        let bookBTemplates = store.currentBookTemplates
        store.selectBook(firstBook.id)
        let returnedLedgerA = try Data(contentsOf: path)
        try expect(store.saveRecordTemplate(draft: draftA, name: "虚构甲账待存") == nil,
                   "original draft retains its active amount when returning to book A")
        let freshEdit = store.makeDraftForTemplateEditing(winner.id)!
        try expect(store.saveRecordTemplate(draft: newDraft("7"), name: "虚构其他模板") == nil,
                   "an unrelated template can be saved while an editor is open")
        freshEdit.amountText = "3.21"
        try expect(store.saveRecordTemplate(draft: freshEdit, name: "虚构重开编辑", editingID: winner.id) == nil,
                   "an unrelated write does not invalidate an unchanged template editor")
        let current = store.currentBookTemplates.first { $0.id == winner.id }!
        try expect(current.createdAt == original.createdAt && current.entry.id == original.entry.id && current.entry.amountMinor == 321,
                   "the reopened edit retains record identity and saves the new amount")
        try expect(store.deleteRecordTemplate(current.id, expected: current) == nil, "a current confirmation deletes the selected row")
        try expect(store.saveRecordTemplate(draft: freshEdit, name: "虚构重建已删条目", editingID: current.id) != nil,
                   "a draft cannot recreate its deleted row")
        try expect(try Data(contentsOf: path) == returnedLedgerA, "all template writes after returning to book A leave ledger bytes unchanged")
        let reloaded = LedgerStore(fileURL: path, preferences: storage)
        try expect(reloaded.currentBookTemplates.contains { $0.name == "虚构甲账待存" && $0.entry.amountMinor == 452 }
                   && reloaded.currentBookTemplates.allSatisfy { $0.id != current.id },
                   "reopening book A retains saved templates and does not resurrect a deleted row")
        reloaded.selectBook(secondBook.id)
        try expect(reloaded.currentBookTemplates.count == 1 && reloaded.currentBookTemplates[0].id == bookBTemplates[0].id
                   && reloaded.currentBookTemplates[0].entry.amountMinor == 612, "book B retains its original isolated amount and identity")
        // Book navigation may reorder physical collections in the existing ledger format.
        let ledgerAfter = try LedgerPersistence(fileURL: path).loadOrSeed()
        try expect(ledgerAfter.books == ledgerBefore.books
                   && ledgerAfter.entries == ledgerBefore.entries
                   && ledgerAfter.accounts.sorted { $0.id.uuidString < $1.id.uuidString } ==
                      ledgerBefore.accounts.sorted { $0.id.uuidString < $1.id.uuidString }
                   && ledgerAfter.categories.sorted { $0.id.uuidString < $1.id.uuidString } ==
                      ledgerBefore.categories.sorted { $0.id.uuidString < $1.id.uuidString },
                   "both books' ledger objects and balances survive management and book navigation")
        print("PASS: \(count) isolated template draft conflict checks")
    }

    @MainActor private static func verifyApplication(at root: URL) throws {
        let path = root.appendingPathComponent("ledger.json")
        var seed = LedgerDocument.starter()
        let book = seed.books[0]
        let first = seed.accounts[0]
        let second = seed.accounts[1]
        let wage = seed.categories.first { $0.kind == .income && $0.name == "工资" }!
        let tag = LedgerTag(bookID: book.id, name: "虚构模板标签")
        seed.tags = [tag]
        try LedgerPersistence(fileURL: path).save(seed)
        let suite = "ApolloCost.TemplateApplication." + UUID().uuidString
        let preferences = UserDefaults(suiteName: suite)!
        defer { preferences.removePersistentDomain(forName: suite) }
        let store = LedgerStore(fileURL: path, preferences: preferences)
        let date = Date(timeIntervalSince1970: 1_795_126_400)
        func require(_ condition: @autoclosure () throws -> Bool, _ reason: String) throws {
            guard try condition() else {
                throw NSError(domain: "TemplateApplication", code: 1, userInfo: [NSLocalizedDescriptionKey: reason])
            }
            print("PASS \(reason)")
        }

        let incomeTemplate = store.makeDraft(kind: .income)
        incomeTemplate.selectCategory(wage)
        incomeTemplate.accountID = first.id
        incomeTemplate.amountText = "5.20"
        incomeTemplate.note = "虚构收入备注"
        incomeTemplate.tagIDs = [tag.id]
        try require(store.saveRecordTemplate(draft: incomeTemplate, name: "虚构收入模板") == nil,
                    "create the fictional income template with a nonempty note")
        let transferTemplate = store.makeDraft(kind: .transfer)
        transferTemplate.fromAccountID = first.id
        transferTemplate.toAccountID = second.id
        transferTemplate.amountText = "3.40"
        transferTemplate.feeText = "0.15"
        transferTemplate.feeAccountID = first.id
        transferTemplate.note = "虚构转账备注"
        try require(store.saveRecordTemplate(draft: transferTemplate, name: "虚构转账模板") == nil,
                    "create the fictional transfer template with a note and fee")
        let templateURL = path.deletingPathExtension().appendingPathExtension("templates.json")
        let templateBytes = try Data(contentsOf: templateURL)
        let incomeID = store.currentBookTemplates.first { $0.entry.kind == .income }!.id
        let transferID = store.currentBookTemplates.first { $0.entry.kind == .transfer }!.id
        store.saveCategory(id: wage.id, name: "虚构工资新名", kind: .income)
        let unopened = try Data(contentsOf: path)
        let income = store.makeDraftFromTemplate(incomeID)
        try require(income?.category == "虚构工资新名" && income?.selectedCategoryID == wage.id &&
                    income?.editingEntryID == nil && income?.note == "虚构收入备注",
                    "a renamed valid category opens by identity with its current name and saved note")
        try require(try Data(contentsOf: path) == unopened && store.entries.isEmpty,
                    "applying a template to an unsaved draft leaves the ledger unchanged")

        store.saveCategory(id: wage.id, name: "虚构工资最终名", kind: .income)
        store.saveCategory(id: nil, name: "虚构工资新名", kind: .income)
        income!.targetBookID = book.id
        income!.date = date
        try require(store.save(income!) == nil, "the open draft saves after the original category is renamed again")
        let postedIncome = store.entries.first { $0.kind == .income }!
        try require(postedIncome.categoryID == wage.id && postedIncome.category == "虚构工资最终名" &&
                    postedIncome.note == "虚构收入备注" && postedIncome.tagIDs == [tag.id] &&
                    postedIncome.bookID == book.id && postedIncome.date == date && postedIncome.amountMinor == 520,
                    "income saves using the original category ID, current name, and template fields")
        try require(store.categories.filter { $0.name == "虚构工资新名" }.map(\.id) != [wage.id],
                    "reusing an old category name does not retarget the template")

        let transfer = store.makeDraftFromTemplate(transferID)
        try require(transfer?.note == "虚构转账备注" && transfer?.feeText == "0.15" &&
                    transfer?.fromAccountID == first.id && transfer?.toAccountID == second.id,
                    "the transfer draft opens with saved endpoints, fee and note")
        transfer!.targetBookID = book.id
        transfer!.date = date
        try require(store.save(transfer!) == nil, "the transfer template posts a real independent entry")
        let opened = LedgerStore(fileURL: path, preferences: preferences)
        let postedTransfer = opened.entries.first { $0.kind == .transfer }!
        try require(opened.entries.count == 2 && postedTransfer.id != postedIncome.id &&
                    postedTransfer.amountMinor == 340 && postedTransfer.feeMinor == 15 &&
                    postedTransfer.note == "虚构转账备注" && postedTransfer.feeAccountID == first.id,
                    "reopening preserves exactly two posted bills and the transfer fee")
        try require(opened.balanceMinor(for: first.id) == first.openingBalanceMinor + 165 &&
                    opened.balanceMinor(for: second.id) == second.openingBalanceMinor + 340,
                    "reopened balances include the income, transfer and correct fee")
        try require(try Data(contentsOf: templateURL) == templateBytes, "applying and posting do not rewrite either template")
        let editable = opened.makeDraftForTemplateEditing(incomeID)
        try require(editable?.category == "虚构工资最终名" && editable?.selectedCategoryID == wage.id,
                    "editing an older template resolves the current taxonomy by stable ID")
        let archiveDraft = opened.makeDraftFromTemplate(incomeID)!
        opened.setCategoryArchived(wage.id, archived: true)
        let archivedLedger = try Data(contentsOf: path)
        try require(opened.makeDraftFromTemplate(incomeID) == nil && opened.save(archiveDraft) != nil &&
                    (try Data(contentsOf: path)) == archivedLedger,
                    "archiving the selected category blocks old and new drafts without sending them to a same-name row")
    }
}
