import Foundation
@main struct EditingChecks {
    @MainActor static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("apollocost-editing-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        if CommandLine.arguments.contains("--repeat-eligibility") {
            try checkRepeatEligibility(in: root)
            return
        }
        var count = 0
        func check(_ value: Bool, _ label: String) { precondition(value, label); count += 1 }
        var document = LedgerDocument.starter()
        document.accounts = Array(document.accounts.prefix(2))
        for i in document.accounts.indices { document.accounts[i].openingBalanceMinor = 10000 }
        document.entries = []
        let book = document.books[0].id, a = document.accounts[0].id, b = document.accounts[1].id
        let clothes = document.categories.first { $0.kind == .expense && $0.name == "服饰" }!
        let referenceDate = ISO8601DateFormatter().date(from: "2026-11-11T20:00:00Z")!
        let path = root.appendingPathComponent("simple.json")
        try LedgerPersistence(fileURL: path).save(document)
        let store = LedgerStore(fileURL: path)
        let expense = store.makeDraft(kind: .expense)
        expense.accountID = a; expense.amountText = "10"; expense.category = clothes.name; expense.date = referenceDate; expense.note = "fictional conversion"
        check(store.save(expense) == nil, "setup expense saves")
        let original = store.entries.first!
        let income = store.makeDraft(kind: .expense, editing: original.id)
        income.kind = .income; income.category = "工资"
        check(store.save(income) == nil, "simple expense can change to income")
        check(store.balanceMinor(for: a) == 11000 && store.entries.count == 1 && store.entries[0].id == original.id, "conversion reverses old debit and credits once without duplication")
        check(store.entries[0].createdAt == original.createdAt && store.entries[0].date == referenceDate && store.entries[0].note == original.note, "conversion preserves identity and nonfinancial fields")
        let transfer = store.makeDraft(kind: .income, editing: original.id)
        transfer.changeRecordKind(to: .transfer)
        transfer.fromAccountID = a; transfer.toAccountID = b; transfer.category = "账户互转"
        check(store.save(transfer) == nil, "simple income can change to an explicit transfer")
        check(store.balanceMinor(for: a) == 9000 && store.balanceMinor(for: b) == 11000, "transfer reverses old income before applying both account legs")
        check(store.entries.count == 1 && store.entries[0].accountID == nil && store.entries[0].id == original.id, "transfer clears stale single-account metadata without duplication")
        let transferStats = store.incomeExpenseStatistics(from: Date.distantPast, to: Date.distantFuture)
        check(transferStats.income == 0 && transferStats.expense == 0, "converted transfer no longer inflates income or expense")
        let expenseAgain = store.makeDraft(kind: .transfer, editing: original.id)
        expenseAgain.changeRecordKind(to: .expense); expenseAgain.accountID = a; expenseAgain.category = clothes.name
        check(store.save(expenseAgain) == nil, "simple transfer can change to expense with explicit account")
        check(store.balanceMinor(for: a) == 9000 && store.balanceMinor(for: b) == 10000 && store.entries[0].fromAccountID == nil && store.entries[0].toAccountID == nil && store.entries[0].feeAccountID == nil, "expense clears both old transfer legs and reverses prior destination credit")
        let beforeInvalid = try Data(contentsOf: path)
        let invalidTransfer = store.makeDraft(kind: .expense, editing: original.id)
        invalidTransfer.changeRecordKind(to: .transfer); invalidTransfer.fromAccountID = nil; invalidTransfer.toAccountID = nil
        check(store.save(invalidTransfer) != nil && (try? Data(contentsOf: path)) == beforeInvalid, "incomplete conversion writes nothing")
        let nonzeroToZero = store.makeDraft(kind: .expense, editing: original.id); nonzeroToZero.amountText = "0"
        check(store.save(nonzeroToZero) == nil && store.balanceMinor(for: a) == 10000 && store.entries[0].id == original.id, "explicit zero edit reverses old debit without replacing identity")
        nonzeroToZero.amountText = "10"
        check(store.save(nonzeroToZero) == nil && store.balanceMinor(for: a) == 9000, "positive amount can be restored after zero edit")
        let newZero = store.makeDraft(kind: .expense); newZero.amountText = "0"; newZero.accountID = a
        check(store.save(newZero) == nil && store.balanceMinor(for: a) == 9000 && store.entries.count == 2, "new explicit zero expense saves without balance changes")
        store.pendingDeleteID = store.entries.first { $0.id != original.id }!.id; store.deletePendingEntry()
        let newZeroIncome = store.makeDraft(kind: .income); newZeroIncome.amountText = "0"; newZeroIncome.accountID = a
        check(store.save(newZeroIncome) == nil && store.balanceMinor(for: a) == 9000 && store.entries.count == 2, "new explicit zero income saves without balance changes")
        store.pendingDeleteID = store.entries.first { $0.id != original.id }!.id; store.deletePendingEntry()
        let newZeroTransfer = store.makeDraft(kind: .transfer); newZeroTransfer.amountText = "0"; newZeroTransfer.fromAccountID = a; newZeroTransfer.toAccountID = b
        check(store.save(newZeroTransfer) == nil && store.balanceMinor(for: a) == 9000 && store.balanceMinor(for: b) == 10000 && store.entries.count == 2, "zero transfer with explicit legs saves without moving either balance")
        store.pendingDeleteID = store.entries.first { $0.id != original.id }!.id; store.deletePendingEntry()
        let emptyBytes = try Data(contentsOf: path)
        let emptyAmount = store.makeDraft(kind: .expense); emptyAmount.amountText = ""
        check(store.save(emptyAmount) != nil && (try? Data(contentsOf: path)) == emptyBytes, "core API rejects absent amount; only deliberate visible UI zero is normalized")
        let zeroNoAccount = store.makeDraft(kind: .expense); zeroNoAccount.amountText = "0"; zeroNoAccount.accountID = nil
        check(store.save(zeroNoAccount) != nil && (try? Data(contentsOf: path)) == emptyBytes, "zero expense still requires a valid account")

        var zeroDocument = document
        let zeroEntry = LedgerEntry(date: referenceDate, kind: .expense, amountMinor: 0, accountID: a, category: clothes.name, note: "legacy fictional zero", bookID: book, categoryID: clothes.id)
        zeroDocument.entries = [zeroEntry]
        let zeroPath = root.appendingPathComponent("legacy-zero.json")
        try LedgerPersistence(fileURL: zeroPath).save(zeroDocument)
        let zeroStore = LedgerStore(fileURL: zeroPath)
        let zeroEdit = zeroStore.makeDraft(kind: .expense, editing: zeroEntry.id); zeroEdit.note = "legacy zero metadata edited"
        check(zeroStore.save(zeroEdit) == nil, "existing zero allows same-kind metadata editing")
        check(zeroStore.entries[0].amountMinor == 0 && zeroStore.entries[0].id == zeroEntry.id && zeroStore.balanceMinor(for: a) == 10000 && zeroStore.entries[0].note == zeroEdit.note, "legacy zero metadata changes preserve amount, ID and balance")
        zeroEdit.changeRecordKind(to: .income); zeroEdit.category = "工资"
        check(zeroStore.save(zeroEdit) == nil && zeroStore.entries.count == 1 && zeroStore.entries[0].id == zeroEntry.id && zeroStore.entries[0].kind == .income && zeroStore.balanceMinor(for: a) == 10000, "ordinary zero conversion preserves identity and balance")

        func rejectsConversion(_ label: String, source: LedgerEntry, linked: [LedgerEntry] = []) throws {
            var fixture = document; fixture.entries = [source] + linked
            let file = root.appendingPathComponent(label + ".json")
            try LedgerPersistence(fileURL: file).save(fixture)
            let guarded = LedgerStore(fileURL: file), bytes = try Data(contentsOf: file)
            let unchangedEntries = guarded.entries
            let edit = guarded.makeDraft(kind: source.kind, editing: source.id)
            edit.changeRecordKind(to: .income); edit.category = "工资"; edit.accountID = a
            check(guarded.save(edit) != nil && (try? Data(contentsOf: file)) == bytes && guarded.entries == unchangedEntries, label + " cannot silently discard financial metadata")
        }
        var discounted = original; discounted.discountMinor = 100; discounted.discountAccountID = a
        try rejectsConversion("discount", source: discounted)
        var reimbursable = original; reimbursable.isReimbursable = true; reimbursable.reimbursementStatus = .pending
        try rejectsConversion("reimbursement", source: reimbursable)
        var foreign = original; foreign.currencyCode = "USD"; foreign.originalAmountMinor = 100; foreign.exchangeRate = "10"
        try rejectsConversion("foreign", source: foreign)
        var split = original
        split.splitLines = [LedgerSplitLine(accountID: a, categoryID: clothes.id, category: clothes.name, amountMinor: 500), LedgerSplitLine(accountID: b, categoryID: clothes.id, category: clothes.name, amountMinor: 500)]
        try rejectsConversion("split", source: split)
        let refund = LedgerEntry(date: referenceDate, kind: .refund, amountMinor: 100, accountID: a, sourceExpenseID: original.id, category: "退款", note: "fictional linked refund", bookID: book)
        try rejectsConversion("linked-refund", source: original, linked: [refund])
        let feeTransfer = LedgerEntry(date: referenceDate, kind: .transfer, amountMinor: 1000, fromAccountID: a, toAccountID: b, feeMinor: 50, feeAccountID: a, category: "账户互转", note: "fictional fee", bookID: book)
        try rejectsConversion("fee", source: feeTransfer)

        let localDraft = EntryDraft(kind: .expense, accounts: document.accounts)
        localDraft.amountText = "10"; localDraft.note = "draft only"; localDraft.date = referenceDate; localDraft.discountText = "1"; localDraft.discountAccountID = a
        localDraft.changeRecordKind(to: .transfer)
        check(localDraft.discountText == "1" && localDraft.discountAccountID == a && localDraft.amountText == "10", "compatible draft discount and amount survive tab changes")
        localDraft.changeRecordKind(to: .income)
        check(localDraft.discountText == "0" && localDraft.discountAccountID == nil && localDraft.feeText == "0" && localDraft.note == "draft only" && localDraft.date == referenceDate, "income clears incompatible money fields while preserving note/date")
        let reloaded = LedgerStore(fileURL: path)
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601; encoder.outputFormatting = .sortedKeys
        let samePersistedEntries = try encoder.encode(reloaded.entries) == encoder.encode(store.entries)
        check(samePersistedEntries && reloaded.balanceMinor(for: a) == store.balanceMinor(for: a) && reloaded.balanceMinor(for: b) == store.balanceMinor(for: b), "conversions survive reload with identical persisted entries and balances")
        let continueEdit = store.makeDraft(kind: .expense, editing: original.id)
        continueEdit.amountText = "12"; continueEdit.note = "edited before next"
        continueEdit.tagIDs = []; continueEdit.imageSelection = []
        check(store.saveAndPrepareNext(continueEdit) == nil, "edited save-next succeeds")
        check(store.entries.count == 1 && store.entries[0].id == original.id && store.entries[0].amountMinor == 1200 && store.balanceMinor(for: a) == 8800, "edited save-next updates once and reverses previous amount")
        check(continueEdit.editingEntryID == nil && continueEdit.amountText.isEmpty && continueEdit.note.isEmpty && continueEdit.imageSelection == nil, "next draft clears editing identity, note, amount and attachment selection")
        check(continueEdit.date == referenceDate && continueEdit.accountID == a && continueEdit.category == clothes.name, "edited next draft retains observed date, account and category")
        let afterContinue = try Data(contentsOf: path)
        check(store.saveAndPrepareNext(continueEdit) != nil && store.entries.count == 1 && (try? Data(contentsOf: path)) == afterContinue, "blank next draft cannot duplicate edited entry")
        continueEdit.amountText = "3"; continueEdit.note = "independent next"
        check(store.save(continueEdit) == nil && store.entries.count == 2 && Set(store.entries.map(\.id)).count == 2 && store.balanceMinor(for: a) == 8500, "filled next draft creates a distinct entry once")
        check(store.entries.first { $0.id == original.id }?.note == "edited before next", "new continuation leaves edited record unchanged")
        let failurePath = root.appendingPathComponent("edit-continue-failure.json")
        try LedgerPersistence(fileURL: failurePath).save(zeroDocument)
        let failureStore = LedgerStore(fileURL: failurePath)
        let failureEdit = failureStore.makeDraft(kind: .expense, editing: zeroEntry.id)
        failureEdit.note = "preserve on failure"
        try FileManager.default.removeItem(at: failurePath)
        try FileManager.default.createDirectory(at: failurePath, withIntermediateDirectories: false)
        check(failureStore.saveAndPrepareNext(failureEdit) != nil && failureEdit.editingEntryID == zeroEntry.id && failureEdit.note == "preserve on failure" && failureEdit.date == referenceDate && failureStore.entries[0].note == zeroEntry.note, "failed edited save-next retains draft identity and input with no committed mutation")
        let extraPath = root.appendingPathComponent("extra-account-defaults.json")
        var extraDocument = document; extraDocument.entries = []
        try LedgerPersistence(fileURL: extraPath).save(extraDocument)
        let extraStore = LedgerStore(fileURL: extraPath)
        let extra = extraStore.makeDraft(kind: .transfer)
        extra.fromAccountID = a; extra.toAccountID = b; extra.feeAccountID = nil; extra.discountAccountID = nil
        check(extra.extraAmountAccountIDs(isFee: true) == [a, b] && extra.defaultExtraAmountAccountID(isFee: true) == b && extra.defaultExtraAmountAccountID(isFee: false) == b, "two-leg fee and discount panels offer the transaction accounts and default to destination")
        extra.toAccountID = nil
        check(extra.extraAmountAccountIDs(isFee: true) == [a] && extra.defaultExtraAmountAccountID(isFee: true) == a, "source-only fee defaults to its sole account")
        extra.fromAccountID = nil; extra.toAccountID = b
        check(extra.extraAmountAccountIDs(isFee: false) == [b] && extra.defaultExtraAmountAccountID(isFee: false) == b, "destination-only discount defaults to its sole account")
        extra.fromAccountID = a
        extra.amountText = "1"
        check(extra.applyExtraAmount("0.34", accountID: extra.defaultExtraAmountAccountID(isFee: true), isFee: true) == nil && extra.applyExtraAmount("0.12", accountID: extra.defaultExtraAmountAccountID(isFee: false), isFee: false) == nil && extraStore.save(extra) == nil, "default fee and discount account selections save a valid transfer")
        check(extraStore.balanceMinor(for: a) == 9900 && extraStore.balanceMinor(for: b) == 10078 && extraStore.entries.count == 1, "destination fee and discount affect only the destination balance once")
        extra.feeAccountID = a
        check(extra.defaultExtraAmountAccountID(isFee: true) == a && extra.defaultExtraAmountAccountID(isFee: false) == b, "explicit fee choice is independent of discount choice")
        // EC: inline transfer amounts use the source, retain live child choices,
        // and explicit zero removes the child account metadata atomically.
        let inlinePath = root.appendingPathComponent("inline-transfer-footer.json")
        var inlineDocument = document
        inlineDocument.entries = []
        inlineDocument.accounts[0].openingBalanceMinor = 99800
        inlineDocument.accounts[1].openingBalanceMinor = 50300
        try LedgerPersistence(fileURL: inlinePath).save(inlineDocument)
        let inlineStore = LedgerStore(fileURL: inlinePath)
        let parent = inlineStore.makeDraft(kind: .transfer)
        parent.fromAccountID = a; parent.toAccountID = b; parent.amountText = "2"
        parent.date = referenceDate; parent.note = "fictional EC inline transfer"
        check(inlineStore.save(parent) == nil, "inline source fixture parent saves")
        let parentID = inlineStore.entries[0].id
        let inline = inlineStore.makeDraft(kind: .transfer, editing: parentID)
        check(inline.applyInlineTransferExtraAmount("0.10", isFee: true) == nil && inline.feeAccountID == a, "first inline fee defaults to source")
        check(inline.applyInlineTransferExtraAmount("0.20", isFee: false) == nil && inline.discountAccountID == a && inline.amountText == "2" && inline.feeText == "0.1", "first inline discount defaults to source and preserves principal and fee")
        check(inlineStore.save(inline) == nil && inlineStore.balanceMinor(for: a) == 99610 && inlineStore.balanceMinor(for: b) == 50500, "EC inline source-only fees and discount match original balances")
        let inlineStats = inlineStore.incomeExpenseStatistics(from: .distantPast, to: .distantFuture)
        check(inlineStats.expense == 10 && inlineStats.income == 20, "EC derived amounts count once as expense and income")
        let inlineBytes = try Data(contentsOf: inlinePath)
        check(inline.applyInlineTransferExtraAmount("bad", isFee: true) != nil && inline.feeText == "0.1" && inline.feeAccountID == a && (try? Data(contentsOf: inlinePath)) == inlineBytes, "invalid inline input leaves draft and persistence unchanged")
        inline.feeAccountID = b; inline.discountAccountID = b
        check(inline.applyInlineTransferExtraAmount("0.11", isFee: true) == nil && inline.applyInlineTransferExtraAmount("0.21", isFee: false) == nil && inline.feeAccountID == b && inline.discountAccountID == b, "existing positive derived child accounts survive inline edits")
        check(inlineStore.save(inline) == nil && inlineStore.balanceMinor(for: a) == 99600 && inlineStore.balanceMinor(for: b) == 50510, "retained destination children post once to their existing account")
        check(inline.applyInlineTransferExtraAmount("0", isFee: true) == nil && inline.applyInlineTransferExtraAmount("0", isFee: false) == nil && inline.feeAccountID == nil && inline.discountAccountID == nil, "explicit zero removes both draft child accounts")
        check(inlineStore.save(inline) == nil && inlineStore.entries[0].feeAccountID == nil && inlineStore.entries[0].discountAccountID == nil && inlineStore.entries[0].feeMinor == 0 && inlineStore.entries[0].discountMinor == 0 && inlineStore.balanceMinor(for: a) == 99600 && inlineStore.balanceMinor(for: b) == 50500, "cleared children persist no stale fee or discount account and reverse their postings")
        let clearedReload = LedgerStore(fileURL: inlinePath)
        let nextInline = clearedReload.makeDraft(kind: .transfer, editing: parentID)
        check(nextInline.applyInlineTransferExtraAmount("0.10", isFee: true) == nil && nextInline.applyInlineTransferExtraAmount("0.20", isFee: false) == nil && nextInline.feeAccountID == a && nextInline.discountAccountID == a, "positive input after zero and reload defaults to source again")
        let noSource = EntryDraft(kind: .transfer, accounts: [])
        noSource.toAccountID = b
        check(noSource.applyInlineTransferExtraAmount("1", isFee: true) != nil && noSource.feeAccountID == nil && Money.parseMinorUnits(noSource.feeText) == 0, "missing source cannot silently choose a destination account")
        let wrongKind = EntryDraft(kind: .expense, accounts: document.accounts)
        check(wrongKind.applyInlineTransferExtraAmount("1", isFee: false) != nil, "inline transfer policy cannot modify other entry kinds")
        inlineStore.pendingDeleteID = parentID; inlineStore.deletePendingEntry()
        check(inlineStore.entries.isEmpty && inlineStore.balanceMinor(for: a) == 99800 && inlineStore.balanceMinor(for: b) == 50300 && inlineStore.accounts == inlineDocument.accounts, "only-new parent cleanup restores EC balances and accounts")
        print("PASS: \(count) isolated entry editing checks")
    }

    @MainActor private static func checkRepeatEligibility(in root: URL) throws {
        var checks = 0
        func require(_ condition: @autoclosure () throws -> Bool, _ label: String) throws {
            guard try condition() else {
                throw NSError(domain: "RepeatRecordEligibility", code: 1, userInfo: [NSLocalizedDescriptionKey: label])
            }
            checks += 1
            print("PASS: \(label)")
        }

        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let book = LedgerBook(name: "虚构连续记账", createdAt: date)
        var unavailable = LedgerAccount(name: "虚构已停用账户", openingBalanceMinor: 1_000, bookID: book.id)
        unavailable.selectableForRecords = false
        let hidden = LedgerAccount(name: "虚构隐藏账户", openingBalanceMinor: 2_000,
                                   bookID: book.id, isHidden: true, sortOrder: 1)
        var usd = LedgerAccount(name: "虚构美元账户", openingBalanceMinor: 3_000,
                               bookID: book.id, currencyCode: "USD", sortOrder: 2)
        usd.assetValuationRate = "7.20"
        let cash = LedgerAccount(name: "虚构人民币账户", openingBalanceMinor: 4_000,
                                 bookID: book.id, sortOrder: 3)
        let defaultCategory = LedgerCategory(bookID: book.id, name: "日常", kind: .expense)
        let legacyMatchingName = LedgerCategory(bookID: book.id, name: "虚构旧同名分类", kind: .expense, sortOrder: 1)
        let chosen = LedgerCategory(bookID: book.id, name: legacyMatchingName.name, kind: .expense,
                                    sortOrder: 2)
        let archived = LedgerCategory(bookID: book.id, name: legacyMatchingName.name, kind: .expense,
                                      isArchived: true, sortOrder: 3)
        let suite = "ApolloCost.RepeatRecordEligibility." + UUID().uuidString
        let preferences = UserDefaults(suiteName: suite)!
        defer { preferences.removePersistentDomain(forName: suite) }

        func existing(account: LedgerAccount, category: LedgerCategory) -> LedgerEntry {
            LedgerEntry(date: date, kind: .expense, amountMinor: 100, accountID: account.id, category: category.name,
                        note: "虚构旧记录", bookID: book.id, categoryID: category.id)
        }
        func fixture(_ name: String, row: LedgerEntry, accounts: [LedgerAccount]) throws -> (LedgerStore, URL) {
            let directory = root.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let path = directory.appendingPathComponent("ledger.json")
            try LedgerPersistence(fileURL: path).save(LedgerDocument(books: [book], accounts: accounts,
                categories: [defaultCategory, legacyMatchingName, chosen, archived], tags: [], entries: [row]))
            let store = LedgerStore(fileURL: path, preferences: preferences)
            store.selectBook(book.id)
            return (store, path)
        }

        let accountChoices = [unavailable, hidden, usd, cash]
        let source = existing(account: unavailable, category: chosen)
        let (store, path) = try fixture("disabled-old-account", row: source, accounts: accountChoices)
        store.setShowsHiddenAccountsAndBills(true)
        let edit = store.makeDraft(kind: .expense, editing: source.id)
        try require(edit.accountID == unavailable.id && edit.selectedCategoryID == chosen.id,
                    "the edit keeps the exact historical account and category identities")
        edit.note = "虚构已更新记录"
        try require(store.saveAndPrepareNext(edit, defaultAccountID: unavailable.id, allowsHiddenAccounts: false) == nil,
                    "editing a historical bill using its now disabled account still saves")
        try require(store.entries.count == 1 && store.entries.first?.categoryID == chosen.id &&
                    store.balanceMinor(for: unavailable.id) == 900,
                    "the edit does not move the original bill to a namesake category or new account")
        try require(edit.editingEntryID == nil && edit.amountText.isEmpty && edit.note.isEmpty && edit.date == date &&
                    edit.selectedCategoryID == chosen.id, "the next independent draft retains the available category ID and date")
        try require(edit.accountID == usd.id && edit.discountAccountID == usd.id && edit.currencyCode == "USD" &&
                    edit.exchangeRate == "7.20", "the new draft falls back to the visible selectable USD account and reloads its quote")
        edit.amountText = "2.00"
        try require(store.save(edit) == nil && store.entries.count == 2 &&
                    store.entries.contains { $0.id != source.id && $0.categoryID == chosen.id &&
                        $0.accountID == usd.id && $0.currencyCode == "USD" && $0.originalAmountMinor == 200 &&
                        $0.amountMinor == 1_440 },
                    "the next record posts exactly once in its own currency and the retained category")
        let reopened = LedgerStore(fileURL: path, preferences: preferences)
        try require(reopened.entries.count == 2 && reopened.balanceMinor(for: unavailable.id) == 900 &&
                    reopened.balanceMinor(for: usd.id) == 2_800, "both account balances and the two records survive reopening")

        let hiddenRow = existing(account: hidden, category: chosen)
        let (hiddenOff, _) = try fixture("record-hidden-off", row: hiddenRow, accounts: accountChoices)
        hiddenOff.setShowsHiddenAccountsAndBills(true)
        let withoutHidden = hiddenOff.makeDraft(kind: .expense, editing: hiddenRow.id)
        try require(hiddenOff.saveAndPrepareNext(withoutHidden, allowsHiddenAccounts: false) == nil &&
                    withoutHidden.accountID == usd.id, "showing hidden accounts on the overview does not override the record chooser")
        let (hiddenOn, _) = try fixture("record-hidden-on", row: hiddenRow, accounts: accountChoices)
        hiddenOn.setShowsHiddenAccountsAndBills(false)
        let withHidden = hiddenOn.makeDraft(kind: .expense, editing: hiddenRow.id)
        try require(hiddenOn.saveAndPrepareNext(withHidden, defaultAccountID: cash.id, allowsHiddenAccounts: true) == nil &&
                    withHidden.accountID == hidden.id && withHidden.discountAccountID == hidden.id && withHidden.currencyCode == nil,
                    "editing can keep an eligible hidden CNY account without inheriting an unrelated default or USD")

        let archivedRow = existing(account: cash, category: archived)
        let (archivedStore, archivedPath) = try fixture("archived-category", row: archivedRow, accounts: accountChoices)
        let archivedEdit = archivedStore.makeDraft(kind: .expense, editing: archivedRow.id)
        try require(archivedStore.saveAndPrepareNext(archivedEdit) == nil &&
                    archivedStore.entries.first?.categoryID == archived.id && archivedEdit.selectedCategoryID == defaultCategory.id,
                    "the historical archived category stays on its bill while the next draft uses the current default")
        let archivedBytes = try Data(contentsOf: archivedPath)
        archivedEdit.amountText = "0.50"
        archivedEdit.selectCategory(archived)
        try require(archivedStore.save(archivedEdit) != nil && (try Data(contentsOf: archivedPath)) == archivedBytes,
                    "a new bill still cannot be assigned to an archived category")

        let (withoutEligible, _) = try fixture("no-selectable-account", row: source, accounts: [unavailable])
        let noAccountDraft = withoutEligible.makeDraft(kind: .expense, editing: source.id)
        try require(withoutEligible.saveAndPrepareNext(noAccountDraft) == nil && noAccountDraft.accountID == nil &&
                    withoutEligible.entries.count == 1, "when no new account is eligible the next draft is unassigned")
        print("PASS: \(checks) isolated repeat record eligibility and identity checks")
    }
}
