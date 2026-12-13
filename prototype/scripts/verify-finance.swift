import Foundation

@main struct Check {
    @MainActor static func main() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ApolloCostVerify-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var checks = 0
        func expect(_ value: @autoclosure () -> Bool, _ name: String) {
            guard value() else { fputs("FAIL: \(name)\n", stderr); exit(1) }
            checks += 1
        }
        func fixture(_ name: String, _ document: LedgerDocument) throws -> LedgerStore {
            let url = root.appendingPathComponent(name + ".json")
            try LedgerPersistence(fileURL: url).save(document)
            return LedgerStore(fileURL: url)
        }

        let legacyDir = root.appendingPathComponent("old-app", isDirectory: true)
        let installedDir = root.appendingPathComponent("installed-app", isDirectory: true)
        try FileManager.default.createDirectory(at: legacyDir, withIntermediateDirectories: true)
        let legacyURL = legacyDir.appendingPathComponent("ledger.json")
        let installedURL = installedDir.appendingPathComponent("ledger.json")
        let legacyBytes = Data("old ledger".utf8)
        let legacyFilters = Data("old filters".utf8)
        try legacyBytes.write(to: legacyURL)
        try legacyFilters.write(to: legacyDir.appendingPathComponent("ledger.filters.json"))
        try InstalledLedgerMigration.copyIfNeeded(from: legacyURL, to: installedURL)
        expect((try? Data(contentsOf: installedURL)) == legacyBytes && (try? Data(contentsOf: legacyURL)) == legacyBytes, "installation copies original ledger without modifying it")
        expect((try? Data(contentsOf: installedDir.appendingPathComponent("ledger.filters.json"))) == legacyFilters, "installation copies saved filters")
        try Data("installed ledger".utf8).write(to: installedURL)
        try InstalledLedgerMigration.copyIfNeeded(from: legacyURL, to: installedURL)
        expect((try? Data(contentsOf: installedURL)) == Data("installed ledger".utf8), "existing installed ledger is never overwritten")
        let conflictDir = root.appendingPathComponent("migration-conflict", isDirectory: true)
        try FileManager.default.createDirectory(at: conflictDir, withIntermediateDirectories: true)
        try Data("different filters".utf8).write(to: conflictDir.appendingPathComponent("ledger.filters.json"))
        var conflictRejected = false
        do { try InstalledLedgerMigration.copyIfNeeded(from: legacyURL, to: conflictDir.appendingPathComponent("ledger.json")) } catch { conflictRejected = true }
        expect(conflictRejected && !FileManager.default.fileExists(atPath: conflictDir.appendingPathComponent("ledger.json").path), "filter conflict blocks migration before creating ledger")

        var document = LedgerDocument.starter()
        var receiptDocument = document
        let receiptDay = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 11, hour: 12))!
        let receiptBook = document.books[0].id, receiptA = document.accounts[0].id, receiptB = document.accounts[1].id
        let receiptClothes = document.categories.first { $0.name == "服饰" && $0.kind == .expense }!
        let receiptSmoke = document.categories.first { $0.name == "烟酒" && $0.kind == .expense }!
        let receiptWage = document.categories.first { $0.name == "工资" && $0.kind == .income }!
        receiptDocument.entries = [
            LedgerEntry(date: receiptDay, kind: .expense, amountMinor: 525, accountID: receiptA, category: "服饰", note: "虚构", bookID: receiptBook, categoryID: receiptClothes.id),
            LedgerEntry(date: receiptDay, kind: .expense, amountMinor: 0, accountID: receiptA, category: "烟酒", note: "虚构旧零额样本", bookID: receiptBook, categoryID: receiptSmoke.id),
            LedgerEntry(date: receiptDay, kind: .income, amountMinor: 350, accountID: receiptA, category: "工资", note: "虚构", bookID: receiptBook, categoryID: receiptWage.id),
            LedgerEntry(date: receiptDay, kind: .transfer, amountMinor: 700, fromAccountID: receiptA, toAccountID: receiptB, feeMinor: 50, feeAccountID: receiptB, category: "转账", note: "虚构", bookID: receiptBook, discountMinor: 25, discountAccountID: receiptA)]
        let receiptStore = try fixture("receipt", receiptDocument)
        let receiptBytes = try Data(contentsOf: root.appendingPathComponent("receipt.json"))
        let receipt = receiptStore.receiptSummary(for: receiptDay)
        expect(receipt.expenseMinor == 575 && receipt.incomeMinor == 375 && receipt.balanceMinor == -200, "receipt uses real fees, discounts and net amounts")
        expect(receipt.recordCount == 4 && receipt.lines.count == 5, "derived fee and discount lines do not duplicate physical record count")
        expect(receipt.lines.contains { $0.name == "烟酒" && $0.count == 1 && $0.amountMinor == 0 }, "receipt keeps an existing zero amount visual record")
        let expenseReceipt = receiptStore.receiptSummary(for: receiptDay, display: .expense)
        expect(expenseReceipt.incomeMinor == 0 && expenseReceipt.expenseMinor == 575 && expenseReceipt.recordCount == 3, "expense receipt filter applies to lines and totals")
        let incomeReceipt = receiptStore.receiptSummary(for: receiptDay, display: .income)
        expect(incomeReceipt.incomeMinor == 375 && incomeReceipt.expenseMinor == 0 && incomeReceipt.recordCount == 2, "income receipt filter includes derived discount")
        let categoryReceipt = receiptStore.receiptSummary(for: receiptDay, categoryID: receiptClothes.id)
        expect(categoryReceipt.recordCount == 1 && categoryReceipt.expenseMinor == 525 && categoryReceipt.incomeMinor == 0, "receipt category filter cannot include unrelated derived amounts")
        expect(receiptStore.receiptSummary(for: Calendar.current.date(byAdding: .day, value: 1, to: receiptDay)!).recordCount == 0, "receipt future day is empty")
        let receiptBytesAfterFiltering = try Data(contentsOf: root.appendingPathComponent("receipt.json"))
        expect(receiptBytesAfterFiltering == receiptBytes, "receipt filtering does not write a bill")
        var receiptHidden = receiptDocument
        receiptHidden.accounts[1].isHidden = true
        let hiddenReceiptStore = try fixture("receipt-hidden", receiptHidden)
        let receiptVisibility = hiddenReceiptStore.showsHiddenAccountsAndBills
        hiddenReceiptStore.setShowsHiddenAccountsAndBills(false)
        expect(hiddenReceiptStore.receiptSummary(for: receiptDay).recordCount == 3 && hiddenReceiptStore.receiptSummary(for: receiptDay).expenseMinor == 525, "receipt follows hidden transfer account visibility")
        hiddenReceiptStore.setShowsHiddenAccountsAndBills(receiptVisibility)
        let elapsedAverage = receiptStore.incomeExpenseDailyAverage(for: receiptDay, asOf: receiptDay)
        expect(elapsedAverage.days == 11 && elapsedAverage.income == 34 && elapsedAverage.expense == 52 && elapsedAverage.balance == -18, "current month average uses elapsed calendar days and rounded cents")
        let completeAverage = receiptStore.incomeExpenseDailyAverage(for: receiptDay, asOf: Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 1))!)
        expect(completeAverage.days == 30 && completeAverage.income == 13 && completeAverage.expense == 19 && completeAverage.balance == -7, "completed month average uses whole month and rounds half cent")
        let futureAverage = receiptStore.incomeExpenseDailyAverage(for: receiptDay, asOf: Calendar.current.date(from: DateComponents(year: 2026, month: 10, day: 31))!)
        expect(futureAverage.days == 0 && futureAverage.income == 0 && futureAverage.expense == 0, "future month average has no elapsed days")
        let leapAverage = receiptStore.incomeExpenseDailyAverage(for: Calendar.current.date(from: DateComponents(year: 2028, month: 2, day: 1))!, asOf: Calendar.current.date(from: DateComponents(year: 2028, month: 3, day: 1))!)
        expect(leapAverage.days == 29, "average denominator includes leap day")
        let beforeReceiptDay = receiptStore.incomeExpenseDailyAverage(for: receiptDay, asOf: Calendar.current.date(byAdding: .day, value: -1, to: receiptDay)!)
        expect(beforeReceiptDay.days == 10 && beforeReceiptDay.income == 0 && beforeReceiptDay.expense == 0, "elapsed daily average excludes future-dated transactions")

        expect(document.categories.filter { $0.kind == .expense && $0.parentID == nil }.count == 25, "new book has the reference expense category grid")
        let seededFood = document.categories.first { $0.kind == .expense && $0.parentID == nil && $0.name == "餐饮" }!
        expect(document.categories.filter { $0.parentID == seededFood.id }.map(\.name) == ["三餐", "零食", "水果", "蔬菜"], "new default book seeds the shipped food child categories in order")
        expect(document.categories.filter { $0.kind == .expense && $0.parentID != nil }.count == 23 && document.categories.filter { $0.parentID != nil }.allSatisfy { item in document.categories.contains { $0.id == item.parentID && $0.kind == item.kind && $0.bookID == item.bookID } }, "default children have valid same-book and same-kind parents")
        expect(document.categories.filter { $0.kind == .income && $0.parentID == nil }.map(\.name) == ["工资", "奖金", "加班", "福利", "公积金", "红包", "兼职", "副业", "退税", "投资", "意外收入", "其他"], "new book has the ordered reference income category grid")
        let legacyTag = LedgerTag(bookID: document.books[0].id, name: "旧虚构标签")
        let decodedLegacyTag = try JSONDecoder().decode(LedgerTag.self, from: JSONEncoder().encode(legacyTag))
        expect(decodedLegacyTag.groupName == nil && decodedLegacyTag.id == legacyTag.id, "old ungrouped tags decode without changing their IDs")
        let groupedTagStore = try fixture("grouped-tags", document)
        groupedTagStore.tagNameDraft = "实验标签"; groupedTagStore.addTag(groupName: "  实验分组  ")
        expect(groupedTagStore.tags.first?.groupName == "实验分组" && groupedTagStore.entries.isEmpty, "tag group is trimmed and stored without posting a bill")
        expect(LedgerStore(fileURL: root.appendingPathComponent("grouped-tags.json")).tags.first?.groupName == "实验分组", "tag grouping survives ledger reload")
        var templateDoc = document
        let templateSource = LedgerEntry(date: Date(), kind: .expense, amountMinor: 1250, accountID: document.accounts[0].id, category: "餐饮", note: "虚构模板", bookID: document.books[0].id, categoryID: seededFood.id, excludeFromBudget: true, attachmentPaths: ["/tmp/fictional.png"], location: LedgerLocation(latitude: "0", longitude: "0", label: "fictional"))
        templateDoc.entries = [templateSource]
        let templateStore = try fixture("record-templates", templateDoc)
        let templateLedgerBefore = try Data(contentsOf: root.appendingPathComponent("record-templates.json"))
        expect(templateStore.saveRecordTemplate(entryID: templateSource.id, name: "  早餐  ") == nil && templateStore.currentBookTemplates.count == 1, "save record template without posting another bill")
        expect((try? Data(contentsOf: root.appendingPathComponent("record-templates.json"))) == templateLedgerBefore && templateStore.currentBookTemplates[0].entry.location == nil && templateStore.currentBookTemplates[0].entry.attachmentPaths.isEmpty, "saving a template preserves the ledger and omits source attachments and location")
        expect(templateStore.saveRecordTemplate(entryID: templateSource.id, name: "早餐") != nil && templateStore.currentBookTemplates.count == 1, "duplicate template name cannot overwrite an existing template")
        let reloadedTemplateStore = LedgerStore(fileURL: root.appendingPathComponent("record-templates.json"))
        let templateDraft = reloadedTemplateStore.makeDraftFromTemplate(templateStore.currentBookTemplates[0].id)
        expect(templateDraft?.editingEntryID == nil && templateDraft?.amountText == "12.5" && templateDraft?.excludeFromBudget == true && reloadedTemplateStore.entries.count == 1, "reloaded template creates an unsaved fresh draft with configured amount and flags")
        expect(reloadedTemplateStore.addBook(name: "模板隔离账本") == nil && reloadedTemplateStore.currentBookTemplates.isEmpty && reloadedTemplateStore.makeDraftFromTemplate(templateStore.currentBookTemplates[0].id) == nil, "template selection cannot cross books")
        let templateFailure = try fixture("template-write-failure", templateDoc)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("template-write-failure.templates.json"), withIntermediateDirectories: true)
        expect(templateFailure.saveRecordTemplate(entryID: templateSource.id, name: "失败样本") != nil && templateFailure.currentBookTemplates.isEmpty && templateFailure.entries.count == 1, "template persistence failure cannot publish a phantom template or change bills")
        var staleTemplateDoc = document
        let staleTransferSource = LedgerEntry(date: Date(), kind: .transfer, amountMinor: 1000, fromAccountID: document.accounts[0].id, toAccountID: document.accounts[1].id, category: "转账", note: "", bookID: document.books[0].id)
        staleTemplateDoc.entries = [staleTransferSource]
        let staleTemplateStore = try fixture("stale-transfer-template", staleTemplateDoc)
        expect(staleTemplateStore.saveRecordTemplate(entryID: staleTransferSource.id, name: "账户互转") == nil, "save transfer template with two explicitly selected accounts")
        let staleTemplateID = staleTemplateStore.currentBookTemplates[0].id
        let templateVisibility = staleTemplateStore.showsHiddenAccountsAndBills
        staleTemplateStore.setShowsHiddenAccountsAndBills(false)
        staleTemplateStore.setAccountHidden(document.accounts[0].id, hidden: true)
        expect(staleTemplateStore.makeDraftFromTemplate(staleTemplateID) == nil, "unavailable transfer source must never silently become an external inflow")
        staleTemplateStore.setShowsHiddenAccountsAndBills(templateVisibility)
        var externalTemplateDoc = document
        let externalTemplateSource = LedgerEntry(date: Date(), kind: .transfer, amountMinor: 1000, fromAccountID: nil, toAccountID: document.accounts[1].id, category: "转账", note: "", bookID: document.books[0].id)
        externalTemplateDoc.entries = [externalTemplateSource]
        let externalTemplateStore = try fixture("external-transfer-template", externalTemplateDoc)
        expect(externalTemplateStore.saveRecordTemplate(entryID: externalTemplateSource.id, name: "外部入账") == nil, "an explicitly external transfer can be saved as a template")
        let externalDraft = externalTemplateStore.makeDraftFromTemplate(externalTemplateStore.currentBookTemplates[0].id)
        expect(externalDraft != nil && externalDraft?.fromAccountID == nil && externalDraft?.toAccountID == document.accounts[1].id, "a deliberately external transfer side remains distinct from an unavailable account")
        var oversizedTemplateDoc = templateDoc
        oversizedTemplateDoc.entries[0].note = String(repeating: "x", count: 8 * 1024 * 1024)
        let oversizedTemplateStore = try fixture("oversized-record-template", oversizedTemplateDoc)
        expect(oversizedTemplateStore.saveRecordTemplate(entryID: templateSource.id, name: "超大备注") != nil && oversizedTemplateStore.currentBookTemplates.isEmpty && !FileManager.default.fileExists(atPath: root.appendingPathComponent("oversized-record-template.templates.json").path), "template file cannot be saved above the reload size limit")
        let nextCategoryStore = try fixture("next-category", document)
        let repeatExpense = nextCategoryStore.makeDraft(kind: .expense)
        repeatExpense.category = "餐饮"; repeatExpense.amountText = "1"
        expect(nextCategoryStore.saveAndPrepareNext(repeatExpense) == nil, "save and prepare next expense")
        expect(repeatExpense.category == "餐饮", "next expense selects a visible current-book category")
        let repeatIncome = nextCategoryStore.makeDraft(kind: .income)
        repeatIncome.category = "工资"; repeatIncome.amountText = "1"
        expect(nextCategoryStore.saveAndPrepareNext(repeatIncome) == nil, "save and prepare next income")
        expect(repeatIncome.category == "工资", "next income selects a visible current-book category")
        let bookID = document.books[0].id
        let a = document.accounts[0].id
        let b = document.accounts[1].id
        let extraDraft = EntryDraft(kind: .transfer, accounts: document.accounts)
        extraDraft.amountText = "50"
        expect(extraDraft.applyExtraAmount("1.25", accountID: b, isFee: true) == nil, "numeric fee panel commits its explicitly selected account")
        expect(extraDraft.feeText == "1.25" && extraDraft.feeAccountID == b && extraDraft.amountText == "50", "fee commit changes neither principal nor discount")
        expect(extraDraft.applyExtraAmount("0.50", accountID: a, isFee: false) == nil, "numeric discount panel commits its explicitly selected account")
        expect(extraDraft.discountText == "0.5" && extraDraft.discountAccountID == a && extraDraft.feeAccountID == b, "discount commit preserves distinct fee account")
        expect(extraDraft.applyExtraAmount("2", accountID: nil, isFee: true) != nil && extraDraft.feeText == "1.25" && extraDraft.feeAccountID == b, "missing fee account cannot partially overwrite an existing fee")
        expect(extraDraft.applyExtraAmount("bad", accountID: b, isFee: false) != nil && extraDraft.discountAccountID == a, "invalid discount cannot change its account")
        expect(extraDraft.applyExtraAmount("0", accountID: nil, isFee: true) == nil && extraDraft.feeText == "0", "fee can be cleared without choosing an account")
        var derivedVisibilityDoc = LedgerDocument.starter()
        let derivedTransfer = LedgerEntry(date: Date(), kind: .transfer, amountMinor: 10000, fromAccountID: derivedVisibilityDoc.accounts[0].id, toAccountID: derivedVisibilityDoc.accounts[1].id, feeMinor: 200, feeAccountID: derivedVisibilityDoc.accounts[0].id, category: "转账", note: "", bookID: derivedVisibilityDoc.books[0].id, discountMinor: 300, discountAccountID: derivedVisibilityDoc.accounts[1].id)
        derivedVisibilityDoc.entries = [derivedTransfer]
        let derivedMonth = Calendar.current.dateInterval(of: .month, for: Date())!
        let visibleDerivedStore = try fixture("derived-visible", derivedVisibilityDoc)
        expect(visibleDerivedStore.sourcesForDerivedCategory("transfer-discount", from: derivedMonth.start, to: derivedMonth.end).first?.amount == 300, "discount drilldown shows derived discount instead of transfer principal")
        derivedVisibilityDoc.accounts[0].isHidden = true
        let hiddenDerivedStore = try fixture("derived-hidden", derivedVisibilityDoc)
        let previousHiddenVisibility = hiddenDerivedStore.showsHiddenAccountsAndBills
        hiddenDerivedStore.setShowsHiddenAccountsAndBills(false)
        expect(hiddenDerivedStore.sourcesForDerivedCategory("transfer-fee", from: derivedMonth.start, to: derivedMonth.end).isEmpty && hiddenDerivedStore.sourcesForDerivedCategory("transfer-discount", from: derivedMonth.start, to: derivedMonth.end).isEmpty, "derived category drilldown respects hidden accounts")
        hiddenDerivedStore.setShowsHiddenAccountsAndBills(true)
        expect(hiddenDerivedStore.sourcesForDerivedCategory("transfer-discount", from: derivedMonth.start, to: derivedMonth.end).first?.amount == 300, "explicit hidden visibility restores derived source")
        hiddenDerivedStore.setShowsHiddenAccountsAndBills(previousHiddenVisibility)
        let past = Date(timeIntervalSinceNow: -86400)
        document.entries = [LedgerEntry(date: past, kind: .expense, amountMinor: 10_000, accountID: a, category: "日常", note: "", bookID: bookID)]
        let store = try fixture("balance", document)
        expect(store.balanceMinor(for: a) == 90_000, "existing expense affects opening balance")
        expect(store.balanceMinor(for: a, asOf: past.addingTimeInterval(-1)) == 100_000, "trend excludes a future expense at the historical cutoff")
        expect(store.balanceMinor(for: a, asOf: past.addingTimeInterval(1)) == 90_000, "trend includes an expense before the historical cutoff")
        let incomeBefore = store.currentMonthIncomeMinor
        let expenseBefore = store.currentMonthExpenseMinor
        expect(store.recordBalanceAdjustment(accountID: a, targetBalanceText: "1200", note: "对账") == nil, "record adjustment")
        let adjustmentID = store.entries.first(where: { $0.kind == .balanceAdjustment })!.id
        expect(store.balanceMinor(for: a) == 120_000, "target balance becomes baseline")
        expect(store.balanceMinor(for: a, asOf: past.addingTimeInterval(1)) == 90_000, "later adjustment does not rewrite earlier asset history")
        expect(store.balanceMinor(for: b) == 50_000, "other account unchanged")
        expect(store.currentMonthIncomeMinor == incomeBefore && store.currentMonthExpenseMinor == expenseBefore, "adjustment excluded from income and expense")
        let oldDraft = store.makeDraft(kind: .expense, defaultAccountID: a)
        oldDraft.amountText = "20"
        oldDraft.date = Date(timeIntervalSinceNow: -3600)
        expect(store.save(oldDraft) == nil, "backdated expense saved")
        expect(store.balanceMinor(for: a) == 120_000, "backdated expense does not change adjusted balance")
        let laterDraft = store.makeDraft(kind: .income, defaultAccountID: a)
        laterDraft.amountText = "50"
        laterDraft.date = Date(timeIntervalSinceNow: 120)
        expect(store.save(laterDraft) == nil, "later income saved")
        expect(store.balanceMinor(for: a) == 125_000, "later income accumulates")
        let reopened = LedgerStore(fileURL: root.appendingPathComponent("balance.json"))
        expect(reopened.balanceMinor(for: a) == 125_000, "balance persists after reopening")
        reopened.pendingDeleteID = adjustmentID
        reopened.deletePendingEntry()
        expect(reopened.balanceMinor(for: a) == 93_000, "deleting adjustment restores earlier calculation")
        let count = reopened.entries.count
        expect(reopened.recordBalanceAdjustment(accountID: b, targetBalanceText: "1.234", note: "") != nil, "invalid precision rejected")
        expect(reopened.entries.count == count, "invalid adjustment does not write")
        expect(reopened.recordBalanceAdjustment(accountID: b, targetBalanceText: "-10.50", note: "") == nil && reopened.balanceMinor(for: b) == -1_050, "negative target")
        expect(reopened.recordBalanceAdjustment(accountID: b, targetBalanceText: "0", note: "") == nil && reopened.balanceMinor(for: b) == 0, "zero target")
        reopened.accountNameDraft = "临时账户"
        reopened.accountOpeningBalanceDraft = "100"
        reopened.addAccount()
        let newAccount = reopened.accounts.first(where: { $0.name == "临时账户" })!
        let newAccountPastDraft = reopened.makeDraft(kind: .expense, defaultAccountID: newAccount.id)
        newAccountPastDraft.amountText = "10"
        newAccountPastDraft.date = Calendar.current.startOfDay(for: newAccount.openingBalanceDate).addingTimeInterval(-1)
        expect(reopened.save(newAccountPastDraft) == nil, "new account backdated expense saved")
        expect(reopened.balanceMinor(for: newAccount.id) == 10_000, "new account opening balance starts at creation")
        let reopenedAgain = LedgerStore(fileURL: root.appendingPathComponent("balance.json"))
        expect(reopenedAgain.balanceMinor(for: newAccount.id) == 10_000, "new account baseline survives reopening")

        var tied = LedgerDocument.starter()
        let tiedBook = tied.books[0].id
        let tiedAccount = tied.accounts[0].id
        let instant = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970) - 120)
        tied.entries = [
            LedgerEntry(date: instant, kind: .balanceAdjustment, amountMinor: 120_000, accountID: tiedAccount, category: "余额调整", note: "", bookID: tiedBook, createdAt: instant),
            LedgerEntry(date: instant, kind: .income, amountMinor: 5_000, accountID: tiedAccount, category: "其他收入", note: "", bookID: tiedBook, createdAt: instant)
        ]
        let tiedStore = try fixture("same-second", tied)
        expect(tiedStore.balanceMinor(for: tiedAccount) == 125_000, "same-second entries retain persisted order")

        var opening = LedgerDocument.starter()
        let openingBook = opening.books[0].id
        let openingAccount = opening.accounts[0].id
        opening.accounts[0].openingBalanceDate = Date(timeIntervalSinceNow: -172800)
        opening.entries = [
            LedgerEntry(date: Date(timeIntervalSinceNow: -259200), kind: .expense, amountMinor: 10_000, accountID: openingAccount, category: "日常", note: "", bookID: openingBook),
            LedgerEntry(date: Date(timeIntervalSinceNow: -86400), kind: .income, amountMinor: 5_000, accountID: openingAccount, category: "其他收入", note: "", bookID: openingBook)
        ]
        let openingStore = try fixture("opening", opening)
        expect(openingStore.balanceMinor(for: openingAccount) == 105_000, "opening balance date acts as baseline")

        var reimb = LedgerDocument.starter()
        let reimbBook = reimb.books[0].id
        let reimbAccount = reimb.accounts[0].id
        let source = LedgerEntry(date: Date(timeIntervalSinceNow: -120), kind: .expense, amountMinor: 10_000, accountID: reimbAccount, category: "日常", note: "", bookID: reimbBook, discountMinor: 1_000, discountAccountID: reimbAccount, isReimbursable: true, reimbursementStatus: .pending)
        reimb.entries = [source]
        let reimbStore = try fixture("reimbursement", reimb)
        expect(reimbStore.applyReimbursement(expenseID: source.id, amountText: "30", date: Date(timeIntervalSinceNow: -30), accountID: reimbAccount, remainderPolicy: .keepPending) == nil, "partial reimbursement saved")
        expect(reimbStore.remainingReimbursementMinor(for: source.id) == 6_000, "partial remainder uses paid amount")
        expect(reimbStore.applyReimbursement(expenseID: source.id, amountText: "70", date: Date(), accountID: reimbAccount, remainderPolicy: .keepPending) == nil, "over reimbursement saved")
        expect(reimbStore.balanceMinor(for: reimbAccount) == 101_000 && reimbStore.entries.first(where: { $0.id == source.id })?.reimbursementStatus == .completed, "over reimbursement credited and completed")
        let lastIncome = reimbStore.reimbursementIncomeEntries.first(where: { $0.amountMinor == 7_000 })!
        reimbStore.pendingDeleteID = lastIncome.id
        reimbStore.deletePendingEntry()
        expect(reimbStore.balanceMinor(for: reimbAccount) == 94_000 && reimbStore.remainingReimbursementMinor(for: source.id) == 6_000, "undo recalculates reimbursement")
        expect(reimbStore.applyReimbursement(expenseID: source.id, amountText: "40", date: Date(), accountID: reimbAccount, remainderPolicy: .closeRemainder) == nil, "partial reimbursement can close")
        expect(reimbStore.entries.first(where: { $0.id == source.id })?.reimbursementSettled == true && reimbStore.pendingReimbursementExpenses.isEmpty, "closed remainder leaves pending list")
        let closedRefund = reimbStore.makeDraft(kind: .refund, defaultAccountID: reimbAccount)
        closedRefund.amountText = "10"
        closedRefund.sourceExpenseID = source.id
        expect(reimbStore.save(closedRefund) == nil && reimbStore.entries.first(where: { $0.id == source.id })?.reimbursementSettled == true, "refund preserves manual close")
        reimbStore.pendingDeleteID = reimbStore.entries.first(where: { $0.kind == .refund && $0.sourceExpenseID == source.id })!.id
        reimbStore.deletePendingEntry()
        expect(reimbStore.entries.first(where: { $0.id == source.id })?.reimbursementSettled == true, "deleting refund preserves manual close")

        var overlap = LedgerDocument.starter()
        let overlapBook = overlap.books[0].id
        let overlapAccount = overlap.accounts[0].id
        let overlapSource = LedgerEntry(date: Date(timeIntervalSinceNow: -120), kind: .expense, amountMinor: 10_000, accountID: overlapAccount, category: "日常", note: "", bookID: overlapBook, discountMinor: 1_000, discountAccountID: overlapAccount, isReimbursable: true, reimbursementStatus: .pending)
        overlap.entries = [overlapSource]
        let overlapStore = try fixture("refund-reimbursement", overlap)
        let refund = overlapStore.makeDraft(kind: .refund, defaultAccountID: overlapAccount)
        refund.amountText = "20"
        refund.sourceExpenseID = overlapSource.id
        expect(overlapStore.save(refund) == nil, "refund for reimbursable expense saved")
        expect(overlapStore.remainingReimbursementMinor(for: overlapSource.id) == 7_000, "refund reduces pending reimbursement")
        expect(overlapStore.applyReimbursement(expenseID: overlapSource.id, amountText: "30", date: Date(), accountID: overlapAccount, remainderPolicy: .keepPending) == nil, "reimburse after refund")
        expect(overlapStore.remainingReimbursementMinor(for: overlapSource.id) == 4_000, "pending amount subtracts refund and reimbursement")
        expect(overlapStore.reimbursementOverviewTotals.pending == 4_000 && overlapStore.reimbursementOverviewTotals.reimbursed == 3_000 && overlapStore.reimbursementOverviewTotals.income == 3_000, "overview reimbursement separates remaining eligibility, applied amount and posted income")
        var hiddenReimbursementDoc = overlap; hiddenReimbursementDoc.accounts[0].isHidden = true
        let hiddenReimbursementStore = try fixture("overview-hidden-reimbursement", hiddenReimbursementDoc)
        let reimbursementVisibility = hiddenReimbursementStore.showsHiddenAccountsAndBills
        hiddenReimbursementStore.setShowsHiddenAccountsAndBills(false)
        expect(hiddenReimbursementStore.reimbursementOverviewTotals.pending == 0, "reimbursement card respects hidden-account visibility")
        hiddenReimbursementStore.setShowsHiddenAccountsAndBills(reimbursementVisibility)
        let refundID = overlapStore.entries.first(where: { $0.kind == .refund && $0.sourceExpenseID == overlapSource.id })!.id
        overlapStore.pendingDeleteID = refundID
        overlapStore.deletePendingEntry()
        expect(overlapStore.remainingReimbursementMinor(for: overlapSource.id) == 6_000, "deleting refund restores pending amount")
        let fullRefund = overlapStore.makeDraft(kind: .refund, defaultAccountID: overlapAccount)
        fullRefund.amountText = "60"
        fullRefund.sourceExpenseID = overlapSource.id
        expect(overlapStore.save(fullRefund) == nil, "refund covering remaining amount saved")
        expect(overlapStore.pendingReimbursementExpenses.isEmpty, "fully refunded remainder leaves pending list")
        let fullRefundID = overlapStore.entries.first(where: { $0.kind == .refund && $0.sourceExpenseID == overlapSource.id })!.id
        overlapStore.pendingDeleteID = fullRefundID
        overlapStore.deletePendingEntry()
        expect(overlapStore.remainingReimbursementMinor(for: overlapSource.id) == 6_000 && overlapStore.pendingReimbursementExpenses.contains(where: { $0.id == overlapSource.id }), "deleting full refund reopens pending amount")

        var legacy = LedgerDocument.starter()
        let legacyBook = legacy.books[0].id
        let legacyAccount = legacy.accounts[0].id
        let legacyExpense = LedgerEntry(date: Date(timeIntervalSinceNow: -120), kind: .expense, amountMinor: 9_000, accountID: legacyAccount, category: "日常", note: "", bookID: legacyBook, isReimbursable: true, reimbursementStatus: .pending)
        let legacyRefund = LedgerEntry(date: Date(timeIntervalSinceNow: -60), kind: .refund, amountMinor: 9_000, accountID: legacyAccount, sourceExpenseID: legacyExpense.id, category: "消费退款", note: "", bookID: legacyBook)
        legacy.entries = [legacyExpense, legacyRefund]
        let legacyStore = try fixture("legacy-refund", legacy)
        expect(legacyStore.entries.first(where: { $0.id == legacyExpense.id })?.reimbursementStatus == .refunded, "legacy full refund derives refunded status on load")
        legacyStore.pendingDeleteID = legacyRefund.id
        legacyStore.deletePendingEntry()
        expect(legacyStore.remainingReimbursementMinor(for: legacyExpense.id) == 9_000 && legacyStore.entries.first(where: { $0.id == legacyExpense.id })?.reimbursementStatus == .pending, "deleting full refund restores pending status")

        let otherExpense = overlapStore.makeDraft(kind: .expense, defaultAccountID: overlapAccount)
        otherExpense.amountText = "50"
        otherExpense.isReimbursable = true
        expect(overlapStore.save(otherExpense) == nil, "second reimbursable expense saved")
        let otherExpenseID = overlapStore.entries.first(where: { $0.kind == .expense && $0.id != overlapSource.id })!.id
        let movedRefund = overlapStore.makeDraft(kind: .refund, defaultAccountID: overlapAccount)
        movedRefund.amountText = "10"
        movedRefund.sourceExpenseID = overlapSource.id
        expect(overlapStore.save(movedRefund) == nil, "refund before reassignment saved")
        let movedRefundID = overlapStore.entries.first(where: { $0.kind == .refund && $0.sourceExpenseID == overlapSource.id })!.id
        let editingRefund = overlapStore.makeDraft(kind: .refund, editing: movedRefundID)
        editingRefund.sourceExpenseID = otherExpenseID
        expect(overlapStore.save(editingRefund) == nil, "refund reassignment saved")
        expect(overlapStore.remainingReimbursementMinor(for: overlapSource.id) == 6_000 && overlapStore.remainingReimbursementMinor(for: otherExpenseID) == 4_000, "refund reassignment refreshes both expenses")

        var reopenedFixture = LedgerDocument.starter()
        let reopenedBook = reopenedFixture.books[0].id
        let reopenedAccount = reopenedFixture.accounts[0].id
        let reopenedExpense = LedgerEntry(date: Date(timeIntervalSinceNow: -120), kind: .expense, amountMinor: 9_000, accountID: reopenedAccount, category: "日常", note: "", bookID: reopenedBook, isReimbursable: true, reimbursementStatus: .pending)
        reopenedFixture.entries = [reopenedExpense]
        let refundFirst = try fixture("refund-first", reopenedFixture)
        let firstRefund = refundFirst.makeDraft(kind: .refund, defaultAccountID: reopenedAccount)
        firstRefund.amountText = "20"
        firstRefund.sourceExpenseID = reopenedExpense.id
        expect(refundFirst.save(firstRefund) == nil, "refund before full reimbursement saved")
        expect(refundFirst.applyReimbursement(expenseID: reopenedExpense.id, amountText: "70", date: Date(), accountID: reopenedAccount, remainderPolicy: .keepPending) == nil, "net remainder reimbursed")
        refundFirst.pendingDeleteID = refundFirst.entries.first(where: { $0.kind == .refund })!.id
        refundFirst.deletePendingEntry()
        expect(refundFirst.remainingReimbursementMinor(for: reopenedExpense.id) == 0 && refundFirst.entries.contains { $0.isReimbursementAdjustment && $0.kind == .expense && $0.amountMinor == 2000 }, "reversing an earlier refund recomputes settled shortfall")

        let overageStore = try fixture("refund-overage", reopenedFixture)
        let overageRefund = overageStore.makeDraft(kind: .refund, defaultAccountID: reopenedAccount)
        overageRefund.amountText = "20"
        overageRefund.sourceExpenseID = reopenedExpense.id
        expect(overageStore.save(overageRefund) == nil, "refund before overage saved")
        expect(overageStore.applyReimbursement(expenseID: reopenedExpense.id, amountText: "80", date: Date(), accountID: reopenedAccount, remainderPolicy: .keepPending) == nil, "reimbursement over reduced eligibility saved")
        expect(overageStore.reimbursementIncomeEntries.first?.reimbursementAllocationSnapshot?.overageMinor == 1000, "snapshot freezes original overage")
        overageStore.pendingDeleteID = overageStore.entries.first(where: { $0.kind == .refund })!.id
        overageStore.deletePendingEntry()
        expect(overageStore.remainingReimbursementMinor(for: reopenedExpense.id) == 0 && overageStore.entries.contains { $0.isReimbursementAdjustment && $0.kind == .expense && $0.amountMinor == 1000 }, "deleting refund recalculates previously excess reimbursement")
        var assets = LedgerDocument.starter()
        let assetsBook = assets.books[0].id
        assets.accounts[1].openingBalanceMinor = -10_000
        assets.accounts.append(LedgerAccount(name: "信用账户", openingBalanceMinor: -30_000, bookID: assetsBook, kind: .credit))
        assets.accounts.append(LedgerAccount(name: "借贷账户", openingBalanceMinor: 20_000, bookID: assetsBook, kind: .loan))
        assets.accounts.append(LedgerAccount(name: "隐藏账户", openingBalanceMinor: 5_000, bookID: assetsBook, isHidden: true))
        assets.accounts.append(LedgerAccount(name: "已归档", openingBalanceMinor: -20_000, bookID: assetsBook, isArchived: true))
        let assetsStore = try fixture("asset-summary", assets)
        expect(assetsStore.totalAssetsMinor == 125_000, "positive balances count as assets including hidden")
        expect(assetsStore.totalLiabilitiesMinor == 60_000, "archived liabilities remain included until explicitly excluded")
        expect(assetsStore.totalBalanceMinor == 65_000, "net assets equal assets less liabilities")
        let historicalTotals = assetsStore.assetTotals(asOf: Date().addingTimeInterval(86400))
        expect(historicalTotals.assets == 125_000, "asset trend includes hidden assets like the summary cards")
        expect(historicalTotals.liabilities == 60_000, "asset trend retains archived liabilities like the summary cards")
        expect(historicalTotals.net == 65_000, "historical assets minus liabilities equals historical net assets")
        assetsStore.accountNameDraft = "测试信用卡"
        assetsStore.accountKindDraft = .credit
        assetsStore.accountOpeningBalanceDraft = "-25.00"
        assetsStore.addAccount()
        expect(assetsStore.accounts.first(where: { $0.name == "测试信用卡" })?.openingBalanceMinor == -2_500, "negative opening balance can be entered")
        expect(assetsStore.totalLiabilitiesMinor == 62_500 && assetsStore.totalBalanceMinor == 62_500, "negative opening balance affects liability and net assets")
        let creditID = assetsStore.accounts.first(where: { $0.name == "测试信用卡" })!.id
        let creditExpense = assetsStore.makeDraft(kind: .expense, defaultAccountID: creditID)
        creditExpense.amountText = "10"
        expect(assetsStore.save(creditExpense) == nil, "credit expense saved")
        expect(assetsStore.balanceMinor(for: creditID) == -3_500 && assetsStore.totalLiabilitiesMinor == 63_500, "credit expense increases liability")
        let repayment = assetsStore.makeDraft(kind: .transfer)
        repayment.amountText = "20"
        repayment.fromAccountID = assets.accounts[0].id
        repayment.toAccountID = creditID
        expect(assetsStore.save(repayment) == nil, "credit repayment transfer saved")
        expect(assetsStore.balanceMinor(for: creditID) == -1_500 && assetsStore.totalAssetsMinor == 123_000 && assetsStore.totalLiabilitiesMinor == 61_500 && assetsStore.totalBalanceMinor == 61_500, "repayment reduces assets and liability equally")
        let reopenedAssets = LedgerStore(fileURL: root.appendingPathComponent("asset-summary.json"))
        expect(reopenedAssets.totalAssetsMinor == 123_000 && reopenedAssets.totalLiabilitiesMinor == 61_500 && reopenedAssets.totalBalanceMinor == 61_500, "asset summary survives reopening")
        assetsStore.beginCreditSettings(creditID)
        assetsStore.creditLimitDraft = "1000.00"
        assetsStore.billingDayDraft = "15"
        assetsStore.dueDayDraft = "28"
        expect(assetsStore.saveCreditSettings() == nil, "credit settings saved")
        let configured = LedgerStore(fileURL: root.appendingPathComponent("asset-summary.json"))
        let configuredAccount = configured.accounts.first(where: { $0.id == creditID })!
        expect(configuredAccount.creditLimitMinor == 100_000 && configuredAccount.billingDay == 15 && configuredAccount.dueDay == 28, "credit settings persist")
        expect(configured.balanceMinor(for: creditID) == -1_500, "credit settings do not change balance")
        assetsStore.billingDayDraft = "32"
        expect(assetsStore.saveCreditSettings() != nil && assetsStore.accounts.first(where: { $0.id == creditID })?.billingDay == 15, "invalid billing day rejected without changes")
        assetsStore.billingDayDraft = "15"
        assetsStore.creditLimitDraft = "-1"
        expect(assetsStore.saveCreditSettings() != nil && assetsStore.accounts.first(where: { $0.id == creditID })?.creditLimitMinor == 100_000, "negative credit limit rejected")
        assetsStore.creditLimitDraft = "1.234"
        expect(assetsStore.saveCreditSettings() != nil && assetsStore.accounts.first(where: { $0.id == creditID })?.creditLimitMinor == 100_000, "credit limit precision rejected")
        assetsStore.creditLimitDraft = "1000"
        assetsStore.dueDayDraft = "0"
        expect(assetsStore.saveCreditSettings() != nil && assetsStore.accounts.first(where: { $0.id == creditID })?.dueDay == 28, "invalid due day rejected without changes")
        assetsStore.dueDayDraft = "31"
        expect(assetsStore.saveCreditSettings() == nil && assetsStore.accounts.first(where: { $0.id == creditID })?.dueDay == 31, "day 31 accepted as stored setting")
        assetsStore.creditLimitDraft = ""
        assetsStore.billingDayDraft = ""
        assetsStore.dueDayDraft = ""
        expect(assetsStore.saveCreditSettings() == nil && assetsStore.accounts.first(where: { $0.id == creditID })?.creditLimitMinor == nil && assetsStore.accounts.first(where: { $0.id == creditID })?.billingDay == nil && assetsStore.accounts.first(where: { $0.id == creditID })?.dueDay == nil, "credit settings can be cleared")
        let cleared = LedgerStore(fileURL: root.appendingPathComponent("asset-summary.json"))
        expect(cleared.accounts.first(where: { $0.id == creditID })?.creditLimitMinor == nil && cleared.accounts.first(where: { $0.id == creditID })?.dueDay == nil, "cleared credit settings persist")
        assetsStore.beginCreditSettings(assets.accounts[0].id)
        expect(assetsStore.saveCreditSettings() != nil, "non-credit account rejected")
        var creditFixture = LedgerDocument.starter()
        let creditBook = creditFixture.books[0].id
        let creditAccount = LedgerAccount(name: "额度测试", openingBalanceMinor: -40_000, bookID: creditBook, kind: .credit, creditLimitMinor: 100_000)
        let creditOverpaid = LedgerAccount(name: "溢缴款", openingBalanceMinor: 2_000, bookID: creditBook, kind: .credit, creditLimitMinor: 100_000)
        let creditOverLimit = LedgerAccount(name: "超额度", openingBalanceMinor: -120_000, bookID: creditBook, kind: .credit, creditLimitMinor: 100_000)
        let creditUnknown = LedgerAccount(name: "未设置额度", openingBalanceMinor: -10_000, bookID: creditBook, kind: .credit)
        let creditZero = LedgerAccount(name: "零额度", openingBalanceMinor: 0, bookID: creditBook, kind: .credit, creditLimitMinor: 0)
        let creditInvalid = LedgerAccount(name: "无效额度", openingBalanceMinor: 0, bookID: creditBook, kind: .credit, creditLimitMinor: -1)
        creditFixture.accounts += [creditAccount, creditOverpaid, creditOverLimit, creditUnknown, creditZero, creditInvalid]
        let creditStore = try fixture("credit-estimate", creditFixture)
        expect(creditStore.estimatedCreditAvailableMinor(for: creditAccount.id) == 60_000, "credit estimate subtracts outstanding balance")
        expect(creditStore.estimatedCreditAvailableMinor(for: creditOverpaid.id) == 102_000, "overpayment increases available credit without changing the limit")
        expect(creditStore.estimatedCreditAvailableMinor(for: creditOverLimit.id) == -20_000, "over-limit debt keeps negative available credit")
        expect(creditStore.estimatedCreditAvailableMinor(for: creditUnknown.id) == nil, "missing limit gives no estimate")
        expect(creditStore.estimatedCreditAvailableMinor(for: creditZero.id) == 0, "zero limit gives zero estimate")
        expect(creditStore.estimatedCreditAvailableMinor(for: creditInvalid.id) == nil, "invalid stored limit gives no estimate")
        expect(creditStore.estimatedCreditAvailableMinor(for: creditFixture.accounts[0].id) == nil, "ordinary account has no credit estimate")
        let estimatedExpense = creditStore.makeDraft(kind: .expense, defaultAccountID: creditAccount.id)
        estimatedExpense.amountText = "10"
        expect(creditStore.save(estimatedExpense) == nil && creditStore.estimatedCreditAvailableMinor(for: creditAccount.id) == 59_000, "spending reduces estimated credit")
        let estimatedRepayment = creditStore.makeDraft(kind: .transfer)
        estimatedRepayment.amountText = "20"
        estimatedRepayment.fromAccountID = creditFixture.accounts[0].id
        estimatedRepayment.toAccountID = creditAccount.id
        expect(creditStore.save(estimatedRepayment) == nil && creditStore.estimatedCreditAvailableMinor(for: creditAccount.id) == 61_000, "repayment restores estimated credit")
        let reopenedCredit = LedgerStore(fileURL: root.appendingPathComponent("credit-estimate.json"))
        expect(reopenedCredit.estimatedCreditAvailableMinor(for: creditAccount.id) == 61_000, "credit estimate survives reopening")
        var searchDoc = LedgerDocument.starter()
        let searchBook = searchDoc.books[0].id
        let searchA = searchDoc.accounts[0].id
        let searchB = searchDoc.accounts[1].id
        let extra = LedgerAccount(name: "优惠账户", openingBalanceMinor: 0, bookID: searchBook)
        searchDoc.accounts.append(extra)
        var searchCalendar = Calendar(identifier: .gregorian)
        searchCalendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let searchNow = searchCalendar.date(from: DateComponents(year: 2026, month: 10, day: 15, hour: 12))!
        let thisStart = searchCalendar.date(from: DateComponents(year: 2026, month: 10, day: 1))!
        let nextStart = searchCalendar.date(from: DateComponents(year: 2026, month: 11, day: 1))!
        let prior = searchCalendar.date(from: DateComponents(year: 2026, month: 9, day: 30, hour: 23))!
        let searchExpense = LedgerEntry(date: thisStart, kind: .expense, amountMinor: 3000, accountID: searchB, category: "餐饮", note: "茶", bookID: searchBook, discountMinor: 100, discountAccountID: extra.id)
        let searchTransfer = LedgerEntry(date: searchNow, kind: .transfer, amountMinor: 2000, fromAccountID: searchB, toAccountID: searchA, feeMinor: 100, feeAccountID: extra.id, category: "账户互转", note: "", bookID: searchBook)
        let previousEntry = LedgerEntry(date: prior, kind: .income, amountMinor: 1000, accountID: searchA, category: "收入", note: "", bookID: searchBook)
        let nextEntry = LedgerEntry(date: nextStart, kind: .income, amountMinor: 500, accountID: searchB, category: "收入", note: "", bookID: searchBook)
        searchDoc.entries = [searchExpense, searchTransfer, previousEntry, nextEntry]
        let searchStore = try fixture("search", searchDoc)
        func find(_ query: String = "", _ kind: EntryKind? = nil, _ account: UUID? = nil, _ period: EntryDateFilter = .all) -> [LedgerEntry] {
            searchStore.filterEntries(searchStore.entries, query: query, kind: kind, accountID: account, period: period, referenceDate: searchNow, calendar: searchCalendar)
        }
        expect(find().count == 4, "unfiltered entries retained")
        expect(find("茶", .expense, searchB, .currentMonth).map(\.id) == [searchExpense.id], "combined query kind split account and month")
        expect(find("优惠账户", nil, extra.id, .currentMonth).count == 2, "search includes discount and fee account names")
        expect(Set(find("", nil, extra.id).map(\.id)) == Set([searchExpense.id, searchTransfer.id]), "account includes discount and fee relations")
        expect(find("", nil, nil, .currentMonth).count == 2, "month includes start and excludes next month")
        expect(find("", nil, nil, .previousMonth).map(\.id) == [previousEntry.id], "previous month filter")
        expect(find("", nil, nil, .currentYear).count == 4, "year filter")
        expect(find("茶", .income).isEmpty, "filter conditions intersect")
        let zeroFee = LedgerEntry(date: searchNow, kind: .transfer, amountMinor: 100, fromAccountID: searchA, toAccountID: searchB, feeMinor: 0, feeAccountID: extra.id, category: "转账", note: "", bookID: searchBook)
        let zeroDiscount = LedgerEntry(date: searchNow, kind: .expense, amountMinor: 100, accountID: searchA, category: "日常", note: "", bookID: searchBook, discountMinor: 0, discountAccountID: extra.id)
        expect(searchStore.filterEntries([zeroFee, zeroDiscount], query: "", kind: nil, accountID: extra.id, period: .all).isEmpty, "zero fee or discount does not associate stale account")
        let rootCategory = LedgerCategory(bookID: searchBook, name: "餐饮", kind: .expense)
        let childCategory = LedgerCategory(bookID: searchBook, name: "茶饮", kind: .expense, parentID: rootCategory.id, isArchived: true)
        let searchTag = LedgerTag(bookID: searchBook, name: "旅行")
        var taggedExpense = searchExpense
        taggedExpense.categoryID = childCategory.id
        taggedExpense.tagIDs = [searchTag.id]
        let endOfDay = searchCalendar.date(from: DateComponents(year: 2026, month: 10, day: 1, hour: 23, minute: 59))!
        let sameDay = LedgerEntry(date: endOfDay, kind: .income, amountMinor: 100, accountID: searchA, category: "收入", note: "", bookID: searchBook)
        searchDoc.categories += [rootCategory, childCategory]
        searchDoc.tags.append(searchTag)
        searchDoc.entries = [taggedExpense, sameDay, previousEntry, nextEntry]
        let advanced = try fixture("advanced-search", searchDoc)
        func advancedFind(_ category: UUID? = nil, _ tag: UUID? = nil, _ start: Date? = nil, _ end: Date? = nil) -> [LedgerEntry] {
            advanced.filterEntries(advanced.entries, query: "", kind: nil, accountID: nil, period: .custom, categoryID: category, tagID: tag, customStart: start, customEnd: end, referenceDate: searchNow, calendar: searchCalendar)
        }
        expect(advancedFind(nil, nil, thisStart, thisStart).count == 2, "custom dates include the entire end day")
        expect(advancedFind(nil, nil, thisStart, prior).isEmpty, "reversed custom dates rejected")
        expect(advancedFind(nil, nil, nil, thisStart).isEmpty, "missing custom date rejected")
        expect(advancedFind(rootCategory.id, searchTag.id, thisStart, thisStart).map(\.id) == [taggedExpense.id], "parent category includes archived child and tag intersection")
        expect(advancedFind(childCategory.id, nil, thisStart, thisStart).map(\.id) == [taggedExpense.id], "child category exact match")
        expect(advancedFind(nil, UUID(), thisStart, thisStart).isEmpty, "unmatched tag excluded")
        var splitCategoryEntry = LedgerEntry(date: searchNow, kind: .expense, amountMinor: 100, accountID: searchA, category: "茶饮", note: "", bookID: searchBook, categoryID: childCategory.id)
        splitCategoryEntry.splitGroupID = UUID(); splitCategoryEntry.splitLineIndex = 0
        var sibling = splitCategoryEntry
        sibling.id = UUID(); sibling.accountID = searchB; sibling.splitLineIndex = 1
        expect(advanced.filterEntries([splitCategoryEntry], query: "", kind: nil, accountID: nil, period: .all, categoryID: rootCategory.id).count == 1, "category filter includes split line category")
        var dstCalendar = Calendar(identifier: .gregorian)
        dstCalendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let dstDay = dstCalendar.date(from: DateComponents(year: 2026, month: 3, day: 8))!
        let dstEnd = dstCalendar.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 23, minute: 59))!
        let dstNext = dstCalendar.date(from: DateComponents(year: 2026, month: 3, day: 9))!
        let dstEntry = LedgerEntry(date: dstEnd, kind: .income, amountMinor: 100, accountID: searchA, category: "收入", note: "", bookID: searchBook)
        let afterDST = LedgerEntry(date: dstNext, kind: .income, amountMinor: 100, accountID: searchA, category: "收入", note: "", bookID: searchBook)
        expect(advanced.filterEntries([dstEntry, afterDST], query: "", kind: nil, accountID: nil, period: .custom, customStart: dstDay, customEnd: dstDay, calendar: dstCalendar).map(\.id) == [dstEntry.id], "custom day respects daylight saving boundary")
        func amountFind(_ amount: String, kind: EntryKind? = nil, account: UUID? = nil, period: EntryDateFilter = .all) -> [LedgerEntry] {
            searchStore.filterEntries(searchStore.entries, query: "", kind: kind, accountID: account, period: period, amountQuery: amount, referenceDate: searchNow, calendar: searchCalendar)
        }
        expect(amountFind("30.00").map(\.id) == [searchExpense.id], "amount filter matches fixed decimal")
        expect(amountFind("0.00").count == 3, "amount substring matches multiple amounts")
        expect(amountFind(" 30 ", kind: .expense, account: searchB, period: .currentMonth).map(\.id) == [searchExpense.id], "amount filter combines with other conditions")
        expect(amountFind("30.001").isEmpty, "amount text with no matching precision returns empty")
        let negativeAdjustment = LedgerEntry(date: searchNow, kind: .balanceAdjustment, amountMinor: -1234, accountID: searchA, category: "余额调整", note: "", bookID: searchBook)
        expect(searchStore.filterEntries([negativeAdjustment], query: "", kind: nil, accountID: nil, period: .all, amountQuery: "-12.34").count == 1, "negative amount is searchable")
        let oneCent = LedgerEntry(date: searchNow, kind: .income, amountMinor: 1, accountID: searchA, category: "收入", note: "", bookID: searchBook)
        expect(searchStore.filterEntries([oneCent], query: "", kind: nil, accountID: nil, period: .all, amountQuery: "0.01").count == 1, "amount filter preserves leading zero cents")
        let extreme = LedgerEntry(date: searchNow, kind: .balanceAdjustment, amountMinor: Int64.min, accountID: searchA, category: "余额调整", note: "", bookID: searchBook)
        expect(searchStore.filterEntries([extreme], query: "", kind: nil, accountID: nil, period: .all, amountQuery: "-92233720368547758.08").count == 1, "amount filter handles minimum integer without overflow")
        expect(amountFind("").count == 4, "empty amount leaves entries unchanged")
        let preset = LedgerFilterPreset(bookID: searchBook, name: "旅行餐饮", query: "茶", amountQuery: "30", kind: .expense, accountID: searchB, period: .custom, categoryID: rootCategory.id, tagID: searchTag.id, customStart: thisStart, customEnd: thisStart)
        let sourceURL = root.appendingPathComponent("advanced-search.json")
        let ledgerBefore = try Data(contentsOf: sourceURL)
        expect(advanced.saveFilter(preset) == nil, "filter preset saved")
        let ledgerAfter = try Data(contentsOf: sourceURL)
        expect(ledgerAfter == ledgerBefore, "saving filter does not change ledger file")
        let filtersReopened = LedgerStore(fileURL: sourceURL)
        expect(filtersReopened.savedFilters.contains(preset), "filter preset survives reopening")
        let duplicate = LedgerFilterPreset(bookID: searchBook, name: "旅行餐饮")
        expect(advanced.saveFilter(duplicate) != nil && advanced.savedFilters.count == 1, "duplicate filter name rejected")
        var missingAccount = preset
        missingAccount.accountID = UUID()
        expect(advanced.validateFilter(missingAccount) != nil, "missing account does not apply filter")
        expect(advanced.deleteFilter(preset.id) == nil && advanced.savedFilters.isEmpty, "filter deleted")
        let filtersAfterDelete = LedgerStore(fileURL: sourceURL)
        expect(filtersAfterDelete.savedFilters.isEmpty, "filter deletion survives reopening")
        var badDates = preset
        badDates.name = "逆序"
        badDates.customStart = nextStart
        badDates.customEnd = thisStart
        expect(advanced.saveFilter(badDates) != nil, "reversed preset dates rejected")
        var missingCategory = preset
        missingCategory.categoryID = UUID()
        expect(advanced.validateFilter(missingCategory) != nil, "missing category is reported")
        var missingTag = preset
        missingTag.tagID = UUID()
        expect(advanced.validateFilter(missingTag) != nil, "missing tag is reported")
        expect(advanced.saveFilter(preset) == nil, "preset can be saved again")
        expect(advanced.addBook(name: "隔离账本") == nil, "second book created for filter isolation")
        expect(advanced.validateFilter(preset) != nil && advanced.deleteFilter(preset.id) != nil, "filter cannot be applied or deleted from another book")
        let secondBookID = advanced.activeBookID!
        let secondPreset = LedgerFilterPreset(bookID: secondBookID, name: "旅行餐饮")
        expect(advanced.saveFilter(secondPreset) == nil, "same preset name allowed in another book")
        advanced.selectBook(searchBook)
        expect(advanced.savedFilters.filter { $0.bookID == searchBook }.map(\.id) == [preset.id], "presets isolated by book")

        let protectedURL = root.appendingPathComponent("protected.json")
        try LedgerPersistence(fileURL: protectedURL).save(LedgerDocument.starter())
        let protectedFilterURL = root.appendingPathComponent("protected.filters.json")
        let unsupported = Data("{\"schemaVersion\":999,\"presets\":[]}".utf8)
        try unsupported.write(to: protectedFilterURL)
        let protectedStore = LedgerStore(fileURL: protectedURL)
        let blockedPreset = LedgerFilterPreset(bookID: protectedStore.activeBookID!, name: "保护检查")
        expect(protectedStore.saveFilter(blockedPreset) != nil, "unsupported preset version refuses writes")
        let protectedAfter = try Data(contentsOf: protectedFilterURL)
        expect(protectedAfter == unsupported, "unsupported preset file preserved")
        let batchIDs: Set<UUID> = [searchExpense.id, searchTransfer.id]
        let batchBalanceBefore = searchStore.balanceMinor(for: searchA)
        let batchCountBefore = searchStore.entries.count
        expect(searchStore.batchUpdateNotes(entryIDs: batchIDs, note: "  统一备注  ") == nil, "batch notes saved")
        expect(searchStore.entries.filter { batchIDs.contains($0.id) }.allSatisfy { $0.note == "统一备注" }, "all selected notes updated")
        expect(searchStore.balanceMinor(for: searchA) == batchBalanceBefore && searchStore.entries.count == batchCountBefore, "batch notes preserve accounting")
        let batchReload = LedgerStore(fileURL: root.appendingPathComponent("search.json"))
        expect(batchReload.entries.filter { batchIDs.contains($0.id) }.allSatisfy { $0.note == "统一备注" }, "batch notes persist")
        let priorNotes = overlapStore.entries.map { ($0.id, $0.note) }
        expect(overlapStore.batchUpdateNotes(entryIDs: [overlapSource.id, otherExpenseID], note: "不应保存") != nil, "linked expense blocks batch")
        expect(priorNotes.allSatisfy { id, note in overlapStore.entries.first(where: { $0.id == id })?.note == note }, "invalid batch changes nothing")
        expect(searchStore.batchUpdateNotes(entryIDs: [], note: "空") != nil, "empty batch rejected")
        expect(searchStore.batchUpdateNotes(entryIDs: [searchExpense.id, UUID()], note: "无效") != nil, "missing entry blocks batch")
        expect(searchStore.entries.first(where: { $0.id == searchExpense.id })?.note == "统一备注", "missing entry does not partially write")
        expect(searchStore.batchUpdateNotes(entryIDs: batchIDs, note: " ") == nil && searchStore.entries.filter { batchIDs.contains($0.id) }.allSatisfy { $0.note.isEmpty }, "blank note clears selected notes")
        let directRefundID = overlapStore.entries.first(where: { $0.kind == .refund })!.id
        let directReimbursementID = overlapStore.entries.first(where: { $0.kind == .income && $0.sourceExpenseID != nil })!.id
        expect(overlapStore.batchUpdateNotes(entryIDs: [directRefundID], note: "无效") != nil, "refund cannot be batch edited")
        expect(overlapStore.batchUpdateNotes(entryIDs: [directReimbursementID], note: "无效") != nil, "reimbursement income cannot be batch edited")
        expect(store.batchUpdateNotes(entryIDs: [adjustmentID], note: "无效") != nil, "balance adjustment cannot be batch edited")
        let failureStore = try fixture("batch-save-failure", searchDoc)
        let failureURL = root.appendingPathComponent("batch-save-failure.json")
        let failureOriginal = failureStore.entries.first(where: { $0.id == taggedExpense.id })!.note
        try FileManager.default.removeItem(at: failureURL)
        try FileManager.default.createDirectory(at: failureURL, withIntermediateDirectories: false)
        expect(failureStore.batchUpdateNotes(entryIDs: [taggedExpense.id], note: "失败回滚") != nil, "persistence failure reported")
        expect(failureStore.entries.first(where: { $0.id == taggedExpense.id })?.note == failureOriginal, "persistence failure rolls back in-memory notes")
        searchStore.tagNameDraft = "批量标签A"
        searchStore.addTag()
        searchStore.tagNameDraft = "批量标签B"
        searchStore.addTag()
        let batchTagA = searchStore.tags.first(where: { $0.name == "批量标签A" })!.id
        let batchTagB = searchStore.tags.first(where: { $0.name == "批量标签B" })!.id
        expect(searchStore.batchUpdateTag(entryIDs: batchIDs, tagID: batchTagA, adding: true) == nil, "batch add tag saved")
        expect(searchStore.entries.filter { batchIDs.contains($0.id) }.allSatisfy { $0.tagIDs.contains(batchTagA) }, "tag added to every selected entry")
        expect(searchStore.batchUpdateTag(entryIDs: batchIDs, tagID: batchTagA, adding: true) == nil && searchStore.entries.filter { batchIDs.contains($0.id) }.allSatisfy { $0.tagIDs.filter { $0 == batchTagA }.count == 1 }, "batch add tag is idempotent")
        expect(searchStore.batchUpdateTag(entryIDs: [searchExpense.id], tagID: batchTagB, adding: true) == nil, "second tag added")
        expect(searchStore.batchUpdateTag(entryIDs: batchIDs, tagID: batchTagA, adding: false) == nil, "batch remove tag saved")
        expect(searchStore.entries.first(where: { $0.id == searchExpense.id })?.tagIDs == [batchTagB] && searchStore.entries.first(where: { $0.id == searchTransfer.id })?.tagIDs.isEmpty == true, "removal preserves unrelated tags")
        expect(searchStore.batchUpdateTag(entryIDs: batchIDs, tagID: UUID(), adding: true) != nil && searchStore.entries.first(where: { $0.id == searchExpense.id })?.tagIDs == [batchTagB], "invalid tag causes no changes")
        overlapStore.tagNameDraft = "关联保护标签"
        overlapStore.addTag()
        let protectedTag = overlapStore.tags.first(where: { $0.name == "关联保护标签" })!.id
        expect(overlapStore.batchUpdateTag(entryIDs: [overlapSource.id, otherExpenseID], tagID: protectedTag, adding: true) != nil && overlapStore.entries.first(where: { $0.id == otherExpenseID })?.tagIDs.contains(protectedTag) == false, "linked entry blocks entire tag batch")
        let tagReload = LedgerStore(fileURL: root.appendingPathComponent("search.json"))
        expect(tagReload.entries.first(where: { $0.id == searchExpense.id })?.tagIDs == [batchTagB], "batch tag changes persist")
        expect(searchStore.balanceMinor(for: searchA) == batchBalanceBefore, "batch tag changes preserve account balance")
        expect(failureStore.batchUpdateTag(entryIDs: [taggedExpense.id], tagID: searchTag.id, adding: false) != nil, "tag batch persistence failure reported")
        expect(failureStore.entries.first(where: { $0.id == taggedExpense.id })?.tagIDs.contains(searchTag.id) == true, "tag batch failure rolls back")
        var categoryDoc = searchDoc
        let targetCategory = LedgerCategory(bookID: searchBook, name: "午餐", kind: .expense)
        categoryDoc.categories.append(targetCategory)
        categoryDoc.entries = [taggedExpense, splitCategoryEntry, sibling, previousEntry, searchTransfer]
        let categoryStore = try fixture("batch-category", categoryDoc)
        let categoryIDs: Set<UUID> = [taggedExpense.id, splitCategoryEntry.id, sibling.id]
        let categoryBalanceBefore = categoryStore.balanceMinor(for: searchA)
        expect(categoryStore.batchUpdateCategory(entryIDs: categoryIDs, categoryID: targetCategory.id) == nil, "batch category saved")
        expect(categoryStore.entries.filter { categoryIDs.contains($0.id) }.allSatisfy { $0.categoryID == targetCategory.id && $0.category == targetCategory.name }, "selected categories updated")
        expect(categoryStore.splitMembers(of: splitCategoryEntry).allSatisfy { $0.categoryID == targetCategory.id && $0.category == targetCategory.name } == true, "split line categories updated")
        expect(categoryStore.balanceMinor(for: searchA) == categoryBalanceBefore && categoryStore.entries.first(where: { $0.id == taggedExpense.id })?.tagIDs == [searchTag.id], "category edit preserves balances and tags")
        let categoryReload = LedgerStore(fileURL: root.appendingPathComponent("batch-category.json"))
        expect(categoryReload.entries.first(where: { $0.id == taggedExpense.id })?.categoryID == targetCategory.id, "batch category persists")
        expect(categoryStore.batchUpdateCategory(entryIDs: [taggedExpense.id, previousEntry.id], categoryID: targetCategory.id) != nil && categoryStore.entries.first(where: { $0.id == previousEntry.id })?.categoryID == previousEntry.categoryID, "mixed income and expense batch rejected")
        expect(categoryStore.batchUpdateCategory(entryIDs: [taggedExpense.id], categoryID: childCategory.id) != nil, "archived category rejected")
        expect(categoryStore.batchUpdateCategory(entryIDs: [searchTransfer.id], categoryID: targetCategory.id) != nil, "transfer category batch rejected")
        expect(categoryStore.batchUpdateCategory(entryIDs: [taggedExpense.id], categoryID: UUID()) != nil, "missing category rejected")
        let overlapCategory = overlapStore.categories.first(where: { $0.kind == .expense && !$0.isArchived })!.id
        expect(overlapStore.batchUpdateCategory(entryIDs: [overlapSource.id, otherExpenseID], categoryID: overlapCategory) != nil, "linked expense blocks category batch")
        let categoryFailure = try fixture("category-save-failure", categoryDoc)
        let categoryFailureURL = root.appendingPathComponent("category-save-failure.json")
        let originalCategory = categoryFailure.entries.first(where: { $0.id == taggedExpense.id })!.categoryID
        try FileManager.default.removeItem(at: categoryFailureURL)
        try FileManager.default.createDirectory(at: categoryFailureURL, withIntermediateDirectories: false)
        expect(categoryFailure.batchUpdateCategory(entryIDs: categoryIDs, categoryID: targetCategory.id) != nil, "category persistence failure reported")
        expect(categoryFailure.entries.first(where: { $0.id == taggedExpense.id })?.categoryID == originalCategory, "category failure rolls back")
        var flagDoc = LedgerDocument.starter()
        let flagBook = flagDoc.books[0].id
        let flagAccount = flagDoc.accounts[0].id
        let flagExpense = LedgerEntry(date: Date(), kind: .expense, amountMinor: 10000, accountID: flagAccount, category: "日常", note: "", bookID: flagBook)
        let flagIncome = LedgerEntry(date: Date(), kind: .income, amountMinor: 3000, accountID: flagAccount, category: "收入", note: "", bookID: flagBook)
        let flagTransfer = LedgerEntry(date: Date(), kind: .transfer, amountMinor: 100, fromAccountID: flagAccount, toAccountID: flagDoc.accounts[1].id, category: "转账", note: "", bookID: flagBook)
        flagDoc.entries = [flagExpense, flagIncome, flagTransfer]
        let flagStore = try fixture("batch-flags", flagDoc)
        let flagIDs: Set<UUID> = [flagExpense.id, flagIncome.id]
        let flagBalance = flagStore.balanceMinor(for: flagAccount)
        expect(flagStore.batchUpdateExclusions(entryIDs: flagIDs, excludeIncomeExpense: true, excludeBudget: nil) == nil, "batch exclude from income and expense saved")
        expect(flagStore.currentMonthExpenseMinor == 0 && flagStore.currentMonthIncomeMinor == 0 && flagStore.balanceMinor(for: flagAccount) == flagBalance, "exclusion changes statistics but not balance")
        expect(flagStore.entries.filter { flagIDs.contains($0.id) }.allSatisfy { !$0.excludeFromBudget }, "budget flag stays independent")
        expect(flagStore.batchUpdateExclusions(entryIDs: flagIDs, excludeIncomeExpense: nil, excludeBudget: true) == nil && flagStore.entries.filter { flagIDs.contains($0.id) }.allSatisfy { $0.excludeFromBudget && $0.excludeFromIncomeExpense }, "batch exclude from budget saved independently")
        expect(flagStore.batchUpdateExclusions(entryIDs: flagIDs, excludeIncomeExpense: false, excludeBudget: nil) == nil && flagStore.currentMonthExpenseMinor == 10000 && flagStore.currentMonthIncomeMinor == 3000 && flagStore.entries.filter { flagIDs.contains($0.id) }.allSatisfy { $0.excludeFromBudget }, "income expense inclusion restored independently")
        let flagReload = LedgerStore(fileURL: root.appendingPathComponent("batch-flags.json"))
        expect(flagReload.entries.filter { flagIDs.contains($0.id) }.allSatisfy { !$0.excludeFromIncomeExpense && $0.excludeFromBudget }, "batch flags survive reopening")
        expect(flagStore.batchUpdateExclusions(entryIDs: [flagExpense.id, flagTransfer.id], excludeIncomeExpense: true, excludeBudget: nil) != nil && flagStore.entries.first(where: { $0.id == flagExpense.id })?.excludeFromIncomeExpense == false, "mixed transfer batch rejected without changes")
        expect(flagStore.batchUpdateExclusions(entryIDs: flagIDs, excludeIncomeExpense: nil, excludeBudget: nil) != nil, "empty flag operation rejected")
        let flagFailure = try fixture("flag-save-failure", flagDoc)
        let flagFailureURL = root.appendingPathComponent("flag-save-failure.json")
        try FileManager.default.removeItem(at: flagFailureURL)
        try FileManager.default.createDirectory(at: flagFailureURL, withIntermediateDirectories: false)
        expect(flagFailure.batchUpdateExclusions(entryIDs: flagIDs, excludeIncomeExpense: true, excludeBudget: true) != nil && flagFailure.entries.first(where: { $0.id == flagExpense.id })?.excludeFromIncomeExpense == false, "flag persistence failure rolls back")
        let newDate = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970) - 86400)
        let flagCreated = flagStore.entries.first(where: { $0.id == flagExpense.id })!.createdAt
        expect(flagStore.batchUpdateDate(entryIDs: flagIDs, date: newDate) == nil, "batch date saved")
        expect(flagStore.entries.filter { flagIDs.contains($0.id) }.allSatisfy { $0.date == newDate } && flagStore.entries.first(where: { $0.id == flagTransfer.id })?.date != newDate, "batch date affects selected entries only")
        expect(flagStore.entries.first(where: { $0.id == flagExpense.id })?.createdAt == flagCreated, "batch date preserves creation timestamp")
        let dateReload = LedgerStore(fileURL: root.appendingPathComponent("batch-flags.json"))
        expect(dateReload.entries.filter { flagIDs.contains($0.id) }.allSatisfy { $0.date == newDate }, "batch date survives reopening")
        expect(overlapStore.batchUpdateDate(entryIDs: [overlapSource.id, otherExpenseID], date: newDate) != nil, "linked records reject batch date")
        expect(flagFailure.batchUpdateDate(entryIDs: flagIDs, date: newDate) != nil && flagFailure.entries.first(where: { $0.id == flagExpense.id })?.date != newDate, "batch date persistence failure rolls back")
        var dateDoc = LedgerDocument.starter()
        let dateBook = dateDoc.books[0].id
        let dateAccount = dateDoc.accounts[0].id
        let baseline = Date(timeIntervalSince1970: 1_700_000_000)
        dateDoc.accounts[0].openingBalanceDate = baseline
        let datedExpense = LedgerEntry(date: baseline.addingTimeInterval(3600), kind: .expense, amountMinor: 10000, accountID: dateAccount, category: "日常", note: "", bookID: dateBook)
        dateDoc.entries = [datedExpense]
        let dateStore = try fixture("batch-date-baseline", dateDoc)
        expect(dateStore.balanceMinor(for: dateAccount) == 90000, "expense after baseline affects balance")
        expect(dateStore.batchUpdateDate(entryIDs: [datedExpense.id], date: Calendar.current.startOfDay(for: baseline).addingTimeInterval(-1)) == nil && dateStore.balanceMinor(for: dateAccount) == 100000, "moving entry before baseline recalculates balance")
        var accountDoc = flagDoc
        let archivedTarget = LedgerAccount(name: "已归档账户", openingBalanceMinor: 0, bookID: flagBook, isArchived: true)
        let foreignTarget = LedgerAccount(name: "其他币种", openingBalanceMinor: 0, bookID: flagBook, currencyCode: "USD")
        accountDoc.accounts += [archivedTarget, foreignTarget]
        let accountStore = try fixture("batch-account", accountDoc)
        let targetAccount = flagDoc.accounts[1].id
        let netBefore = accountStore.totalBalanceMinor
        let statsBefore = (accountStore.currentMonthExpenseMinor, accountStore.currentMonthIncomeMinor)
        expect(accountStore.batchUpdateAccount(entryIDs: flagIDs, accountID: targetAccount) == nil, "batch account saved")
        expect(accountStore.entries.filter { flagIDs.contains($0.id) }.allSatisfy { $0.accountID == targetAccount }, "selected account changed")
        expect(accountStore.balanceMinor(for: flagAccount) == 99900 && accountStore.balanceMinor(for: targetAccount) == 43100 && accountStore.totalBalanceMinor == netBefore, "account balances recomputed")
        expect(accountStore.currentMonthExpenseMinor == statsBefore.0 && accountStore.currentMonthIncomeMinor == statsBefore.1, "account change preserves statistics")
        let accountReload = LedgerStore(fileURL: root.appendingPathComponent("batch-account.json"))
        expect(accountReload.entries.filter { flagIDs.contains($0.id) }.allSatisfy { $0.accountID == targetAccount }, "batch account survives reopening")
        expect(accountStore.batchUpdateAccount(entryIDs: [flagExpense.id, flagTransfer.id], accountID: flagAccount) != nil && accountStore.entries.first(where: { $0.id == flagExpense.id })?.accountID == targetAccount, "transfer blocks whole account batch")
        expect(categoryStore.batchUpdateAccount(entryIDs: [splitCategoryEntry.id], accountID: searchA) != nil, "split payment account batch rejected")
        expect(accountStore.batchUpdateAccount(entryIDs: flagIDs, accountID: archivedTarget.id) != nil, "archived target rejected")
        expect(accountStore.batchUpdateAccount(entryIDs: flagIDs, accountID: foreignTarget.id) != nil, "different currency target rejected")
        expect(accountStore.batchUpdateAccount(entryIDs: flagIDs, accountID: UUID()) != nil, "missing target rejected")
        let accountFailure = try fixture("account-save-failure", accountDoc)
        let accountFailureURL = root.appendingPathComponent("account-save-failure.json")
        try FileManager.default.removeItem(at: accountFailureURL)
        try FileManager.default.createDirectory(at: accountFailureURL, withIntermediateDirectories: false)
        expect(accountFailure.batchUpdateAccount(entryIDs: flagIDs, accountID: targetAccount) != nil && accountFailure.entries.first(where: { $0.id == flagExpense.id })?.accountID == flagAccount, "account persistence failure rolls back")
        var budgetDoc = LedgerDocument.starter()
        let budgetBook = budgetDoc.books[0].id
        let budgetAccount = budgetDoc.accounts[0].id
        let budgetNow = Date()
        let budgetExpense = LedgerEntry(date: budgetNow, kind: .expense, amountMinor: 10000, accountID: budgetAccount, category: "日常", note: "", bookID: budgetBook, discountMinor: 1000, discountAccountID: budgetAccount, excludeFromIncomeExpense: true)
        let excludedExpense = LedgerEntry(date: budgetNow, kind: .expense, amountMinor: 5000, accountID: budgetAccount, category: "日常", note: "", bookID: budgetBook, excludeFromBudget: true)
        let futureRefundDate = Calendar.current.date(byAdding: .month, value: 1, to: budgetNow)!
        let budgetRefund = LedgerEntry(date: futureRefundDate, kind: .refund, amountMinor: 2000, accountID: budgetAccount, sourceExpenseID: budgetExpense.id, category: "退款", note: "", bookID: budgetBook)
        let excludedRefund = LedgerEntry(date: budgetNow, kind: .refund, amountMinor: 1000, accountID: budgetAccount, sourceExpenseID: budgetExpense.id, category: "退款", note: "", bookID: budgetBook, excludeFromBudget: true)
        let budgetFee = LedgerEntry(date: budgetNow, kind: .transfer, amountMinor: 1000, fromAccountID: budgetAccount, toAccountID: budgetDoc.accounts[1].id, feeMinor: 500, feeAccountID: budgetAccount, category: "转账", note: "", bookID: budgetBook)
        let excludedFee = LedgerEntry(date: budgetNow, kind: .transfer, amountMinor: 1000, fromAccountID: budgetAccount, toAccountID: budgetDoc.accounts[1].id, feeMinor: 1000, feeAccountID: budgetAccount, category: "转账", note: "", bookID: budgetBook, excludeFromBudget: true)
        budgetDoc.entries = [budgetExpense, excludedExpense, budgetRefund, excludedRefund, budgetFee, excludedFee]
        let budgetStore = try fixture("monthly-budget", budgetDoc)
        var calendarTZ = Calendar(identifier: .gregorian)
        calendarTZ.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let march10 = calendarTZ.date(from: DateComponents(year: 2024, month: 3, day: 10, hour: 1, minute: 30))!
        let march10Late = calendarTZ.date(from: DateComponents(year: 2024, month: 3, day: 10, hour: 23, minute: 30))!
        let march11 = calendarTZ.date(from: DateComponents(year: 2024, month: 3, day: 11))!
        let april = calendarTZ.date(from: DateComponents(year: 2024, month: 4, day: 1))!
        var calendarDoc = LedgerDocument.starter()
        let calendarBook = calendarDoc.books[0].id
        let calendarAccount = calendarDoc.accounts[0].id
        let calendarExpense = LedgerEntry(date: march10, kind: .expense, amountMinor: 1000, accountID: calendarAccount, category: "测试", note: "", bookID: calendarBook)
        calendarDoc.entries = [calendarExpense,
            LedgerEntry(date: march10Late, kind: .income, amountMinor: 700, accountID: calendarAccount, category: "测试", note: "", bookID: calendarBook),
            LedgerEntry(date: march11, kind: .income, amountMinor: 200, accountID: calendarAccount, category: "测试", note: "", bookID: calendarBook),
            LedgerEntry(date: april, kind: .refund, amountMinor: 200, accountID: calendarAccount, sourceExpenseID: calendarExpense.id, category: "退款", note: "", bookID: calendarBook)]
        let calendarStore = try fixture("daily-statistics", calendarDoc)
        let marchDays = calendarStore.dailyIncomeExpenseSummaries(for: march10, calendar: calendarTZ)
        expect(marchDays.count == 31, "daily statistics cover every day in March")
        expect(marchDays[9].income == 700 && marchDays[9].expense == 800 && marchDays[9].end.timeIntervalSince(marchDays[9].start) == 23 * 3600, "DST day uses local calendar boundaries and attributed refund")
        expect(marchDays[10].income == 200 && marchDays[10].expense == 0, "day boundary keeps next day income separate")
        let leapDate = calendarTZ.date(from: DateComponents(year: 2024, month: 2, day: 15))!
        expect(calendarStore.dailyIncomeExpenseSummaries(for: leapDate, calendar: calendarTZ).count == 29, "daily statistics cover leap February")
        let day10Entries = calendarStore.entriesForCalendarDay(march10, calendar: calendarTZ)
        expect(day10Entries.count == 2 && day10Entries.contains(where: { $0.id == calendarExpense.id }), "calendar day shows transactions by actual local date")
        expect(calendarStore.entriesForCalendarDay(march11, calendar: calendarTZ).count == 1, "calendar day excludes entries before local midnight")
        expect(calendarStore.entriesForCalendarDay(april, calendar: calendarTZ).filter { $0.kind == .refund }.count == 1, "refund appears on its transaction day even when attributed earlier for statistics")
        var hiddenCalendarDoc = calendarDoc
        let hiddenCalendarAccount = LedgerAccount(name: "隐藏测试账户", openingBalanceMinor: 0, bookID: calendarBook, isHidden: true)
        hiddenCalendarDoc.accounts.append(hiddenCalendarAccount)
        let hiddenCalendarEntry = LedgerEntry(date: march10, kind: .expense, amountMinor: 300, accountID: hiddenCalendarAccount.id, category: "隐藏测试", note: "", bookID: calendarBook)
        hiddenCalendarDoc.entries.append(hiddenCalendarEntry)
        let hiddenCalendarStore = try fixture("daily-hidden-account", hiddenCalendarDoc)
        let hiddenCalendarDay = hiddenCalendarStore.dailyIncomeExpenseSummaries(for: march10, calendar: calendarTZ)[9]
        expect(hiddenCalendarStore.entriesForCalendarDay(march10, calendar: calendarTZ).contains(where: { $0.id == hiddenCalendarEntry.id }) == hiddenCalendarStore.showsHiddenAccountsAndBills, "calendar entries honor hidden-account preference")
        expect(hiddenCalendarDay.expense == (hiddenCalendarStore.showsHiddenAccountsAndBills ? 1100 : 800), "calendar statistics honor hidden-account preference")
        let statsMonth = Calendar.current.dateInterval(of: .month, for: budgetNow)!
        let monthStats = budgetStore.incomeExpenseStatistics(from: statsMonth.start, to: statsMonth.end)
        expect(monthStats.income == budgetStore.currentMonthIncomeMinor && monthStats.expense == budgetStore.currentMonthExpenseMinor, "range statistics agree with existing monthly totals")
        expect(monthStats.expense == 6500, "range statistics respect expense and fee exclusion independently of budget")
        let emptyStats = budgetStore.incomeExpenseStatistics(from: statsMonth.end, to: statsMonth.start)
        expect(emptyStats.income == 0 && emptyStats.expense == 0, "invalid interval has no statistics")
        let outsideStats = budgetStore.incomeExpenseStatistics(from: statsMonth.end, to: Calendar.current.date(byAdding: .month, value: 1, to: statsMonth.end)!)
        expect(outsideStats.income == 0 && outsideStats.expense == 0, "refund stays attributed to source expense period")
        var boundaryDoc = LedgerDocument.starter()
        let boundaryBook = boundaryDoc.books[0].id
        let boundaryAccount = boundaryDoc.accounts[0].id
        let boundaryExpense = LedgerEntry(date: statsMonth.start, kind: .expense, amountMinor: 1000, accountID: boundaryAccount, category: "测试", note: "", bookID: boundaryBook)
        boundaryDoc.entries = [boundaryExpense,
            LedgerEntry(date: statsMonth.end, kind: .income, amountMinor: 900, accountID: boundaryAccount, category: "测试", note: "", bookID: boundaryBook),
            LedgerEntry(date: statsMonth.end, kind: .refund, amountMinor: 1200, accountID: boundaryAccount, sourceExpenseID: boundaryExpense.id, category: "退款", note: "", bookID: boundaryBook)]
        let boundaryStore = try fixture("statistics-boundaries", boundaryDoc)
        let boundaryStats = boundaryStore.incomeExpenseStatistics(from: statsMonth.start, to: statsMonth.end)
        expect(boundaryStats.income == 0 && boundaryStats.expense == 0, "range excludes later excess income while retaining applied refund")
        let nextStats = boundaryStore.incomeExpenseStatistics(from: statsMonth.end, to: Calendar.current.date(byAdding: .month, value: 1, to: statsMonth.end)!)
        expect(nextStats.income == 1100 && nextStats.expense == 0, "next range includes direct income and excess refund at their actual date")
        let refundIncomeCategories = boundaryStore.incomeByCategory(from: statsMonth.start, to: statsMonth.end)
        expect(refundIncomeCategories.reduce(Int64(0)) { $0 + $1.amount } == boundaryStats.income && !refundIncomeCategories.contains(where: { $0.name == "退款收入" }), "excess refund reconciles income category detail")
        let excessSources = boundaryStore.sourcesForDerivedCategory("refund-excess", from: statsMonth.start, to: statsMonth.end)
        expect(excessSources.isEmpty, "original expense period has no later excess income sources")
        expect(boundaryStore.sourcesForDerivedCategory("refund-excess", from: statsMonth.end, to: Calendar.current.date(byAdding: .month, value: 1, to: statsMonth.end)!).first?.entry.id == boundaryDoc.entries[2].id, "refund month drilldown locates actual refund source")
        let nextIncomeCategories = boundaryStore.incomeByCategory(from: statsMonth.end, to: Calendar.current.date(byAdding: .month, value: 1, to: statsMonth.end)!)
        expect(nextIncomeCategories.reduce(Int64(0)) { $0 + $1.amount } == 1100 && nextIncomeCategories.contains(where: { $0.name == "退款收入" && $0.amount == 200 }), "income detail respects period and does not count refund twice")
        var incomeHierarchyDoc = boundaryDoc
        let incomeParent = LedgerCategory(bookID: boundaryBook, name: "收入来源", kind: .income)
        let incomeChild = LedgerCategory(bookID: boundaryBook, name: "奖金", kind: .income, parentID: incomeParent.id)
        incomeHierarchyDoc.categories += [incomeParent, incomeChild]
        incomeHierarchyDoc.entries.append(LedgerEntry(date: statsMonth.start, kind: .income, amountMinor: 500, accountID: boundaryAccount, category: incomeChild.name, note: "", bookID: boundaryBook, categoryID: incomeChild.id))
        let incomeHierarchyStore = try fixture("income-statistics-hierarchy", incomeHierarchyDoc)
        let parentIncome = incomeHierarchyStore.incomeByParentCategory(from: statsMonth.start, to: statsMonth.end)
        expect(parentIncome.first(where: { $0.categoryID == incomeParent.id })?.amount == 500, "income parent includes child category")
        expect(parentIncome.reduce(Int64(0)) { $0 + $1.amount } == 500 && !parentIncome.contains(where: { $0.name == "退款收入" }), "income grouping retains synthetic excess refunds")
        var trendCalendar = Calendar(identifier: .gregorian)
        trendCalendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let january = trendCalendar.date(from: DateComponents(year: 2024, month: 1, day: 31, hour: 12))!
        let crossYearTrend = boundaryStore.monthlyIncomeExpenseTrend(endingAt: january, count: 3, calendar: trendCalendar)
        let expectedMonths = [DateComponents(year: 2023, month: 11), DateComponents(year: 2023, month: 12), DateComponents(year: 2024, month: 1)]
        expect(crossYearTrend.count == 3 && zip(crossYearTrend, expectedMonths).allSatisfy { trendCalendar.dateComponents([.year, .month], from: $0.0.start) == $0.1 }, "monthly trend crosses year in calendar order")
        expect(boundaryStore.monthlyIncomeExpenseTrend(endingAt: january, count: 0, calendar: trendCalendar).isEmpty, "empty trend count is safe")
        let latestTrend = boundaryStore.monthlyIncomeExpenseTrend(endingAt: statsMonth.start, count: 2)
        expect(latestTrend.last?.income == boundaryStats.income && latestTrend.last?.expense == boundaryStats.expense, "trend matches selected month statistics and refunds")
        expect(latestTrend.last?.incomeChange == boundaryStats.income - (latestTrend.first?.income ?? 0), "monthly comparison uses preceding full month")
        expect(Money.percentChange(current: 15000, previous: 10000) == "+50%", "percentage comparison reports increase")
        expect(Money.percentChange(current: 0, previous: 10000) == "-100%", "percentage comparison reports full decrease")
        expect(Money.percentChange(current: 0, previous: 0) == nil && Money.percentChange(current: 100, previous: 0) == nil, "percentage comparison has no zero baseline")
        expect(Money.percentChange(current: 200, previous: 300) == "-33.3%", "percentage comparison rounds one decimal")
        expect(Money.percentChange(current: -1, previous: 100) == nil, "negative statistic amounts are rejected")
        expect(budgetStore.budgetSpentMinor(for: budgetNow) == 7500, "budget uses independent exclusion, discount, refund and fee")
        expect(budgetStore.budgetSpentMinor(for: futureRefundDate) == 0, "refund belongs to original expense month")
        expect(budgetStore.setMonthlyBudget(amountText: "300") == nil && budgetStore.activeBook?.monthlyBudgetMinor == 30000, "monthly budget saved")
        var budgetCalendar = Calendar(identifier: .gregorian)
        budgetCalendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let leapFirst = budgetCalendar.date(from: DateComponents(year: 2028, month: 2, day: 1))!
        let leapLast = budgetCalendar.date(from: DateComponents(year: 2028, month: 2, day: 29))!
        expect(budgetStore.dailyBudgetSuggestionMinor(for: leapFirst, calendar: budgetCalendar) == 1034, "daily suggestion includes today and floors cents in leap month")
        expect(budgetStore.dailyBudgetSuggestionMinor(for: leapLast, calendar: budgetCalendar) == 30000, "daily suggestion uses one remaining day at month end")
        expect(budgetStore.setMonthlyBudget(amountText: "1") == nil && budgetStore.dailyBudgetSuggestionMinor(for: budgetNow) == 0, "overspent daily suggestion is zero")
        expect(budgetStore.setMonthlyBudget(amountText: "") == nil && budgetStore.dailyBudgetSuggestionMinor(for: budgetNow) == nil, "daily suggestion absent without budget")
        expect(budgetStore.setMonthlyBudget(amountText: "300") == nil, "restore budget after daily suggestion checks")
        expect(budgetStore.setMonthlyBudget(amountText: "-1") != nil && budgetStore.activeBook?.monthlyBudgetMinor == 30000, "invalid budget rejected")
        let budgetReload = LedgerStore(fileURL: root.appendingPathComponent("monthly-budget.json"))
        expect(budgetReload.activeBook?.monthlyBudgetMinor == 30000 && budgetReload.budgetSpentMinor(for: budgetNow) == 7500, "budget persists")
        expect(budgetStore.addBook(name: "预算隔离") == nil && budgetStore.activeBook?.monthlyBudgetMinor == nil, "budget is isolated by book")
        budgetStore.selectBook(budgetBook)
        expect(budgetStore.activeBook?.monthlyBudgetMinor == 30000, "original book budget restored")
        expect(budgetStore.setMonthlyBudget(amountText: "1.234") != nil && budgetStore.activeBook?.monthlyBudgetMinor == 30000, "budget precision rejected without changes")
        expect(budgetStore.setMonthlyBudget(amountText: "0") == nil && budgetStore.activeBook?.monthlyBudgetMinor == 0, "zero budget can be set")
        expect(budgetStore.setMonthlyBudget(amountText: "") == nil && budgetStore.activeBook?.monthlyBudgetMinor == nil, "budget can be cleared")
        var excessBudgetDoc = budgetDoc
        excessBudgetDoc.entries.append(LedgerEntry(date: budgetNow, kind: .refund, amountMinor: 20000, accountID: budgetAccount, sourceExpenseID: budgetExpense.id, category: "退款", note: "", bookID: budgetBook))
        let excessBudgetStore = try fixture("budget-over-refund", excessBudgetDoc)
        expect(excessBudgetStore.budgetSpentMinor(for: budgetNow) == 500, "excess refund cannot make expense budget negative")
        let budgetFail = try fixture("budget-save-failure", budgetDoc)
        let budgetFailURL = root.appendingPathComponent("budget-save-failure.json")
        try FileManager.default.removeItem(at: budgetFailURL)
        try FileManager.default.createDirectory(at: budgetFailURL, withIntermediateDirectories: false)
        expect(budgetFail.setMonthlyBudget(amountText: "300") != nil && budgetFail.activeBook?.monthlyBudgetMinor == nil, "budget save failure rolls back")
        var legacyBudgetDoc = budgetDoc
        legacyBudgetDoc.schemaVersion = 3
        legacyBudgetDoc.accounts[1].kind = .cash
        let legacyBudgetURL = root.appendingPathComponent("budget-legacy.json")
        try LedgerPersistence(fileURL: legacyBudgetURL).save(legacyBudgetDoc)
        let legacyBudgetData = try Data(contentsOf: legacyBudgetURL)
        let legacyDecoder = JSONDecoder()
        legacyDecoder.dateDecodingStrategy = .iso8601
        let beforeMigration = try legacyDecoder.decode(LedgerDocument.self, from: legacyBudgetData)
        let migratedBudget = try LedgerPersistence(fileURL: legacyBudgetURL).loadOrSeed()
        expect(migratedBudget.schemaVersion == 5 && migratedBudget.accounts == beforeMigration.accounts && migratedBudget.entries == beforeMigration.entries && migratedBudget.categories == beforeMigration.categories, "version 3 migrates without changing existing data")
        let migrationBackups = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).filter { $0.lastPathComponent.hasPrefix("budget-legacy.pre-v3-") }
        let migrationBackupData = try migrationBackups.first.map { try Data(contentsOf: $0) }
        expect(migrationBackups.count == 1 && migrationBackupData == legacyBudgetData, "migration creates exact backup")
        var futureBudgetDoc = budgetDoc
        futureBudgetDoc.schemaVersion = LedgerDocument.currentSchemaVersion + 1
        let futureBudgetURL = root.appendingPathComponent("budget-future.json")
        let futureEncoder = JSONEncoder()
        futureEncoder.dateEncodingStrategy = .iso8601
        try futureEncoder.encode(futureBudgetDoc).write(to: futureBudgetURL)
        let futureBefore = try Data(contentsOf: futureBudgetURL)
        var futureRejected = false
        do { _ = try LedgerPersistence(fileURL: futureBudgetURL).loadOrSeed() } catch { futureRejected = true }
        let futureAfter = try Data(contentsOf: futureBudgetURL)
        expect(futureRejected && futureBefore == futureAfter, "newer ledger version is not modified")
        var priorBudgetDoc = budgetDoc
        priorBudgetDoc.schemaVersion = 4
        priorBudgetDoc.books[0].monthlyBudgetMinor = 30000
        let priorBudgetURL = root.appendingPathComponent("budget-v4.json")
        try LedgerPersistence(fileURL: priorBudgetURL).save(priorBudgetDoc)
        let priorBudgetData = try Data(contentsOf: priorBudgetURL)
        let priorBudgetMigrated = try LedgerPersistence(fileURL: priorBudgetURL).loadOrSeed()
        let priorBudgetBackups = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).filter { $0.lastPathComponent.hasPrefix("budget-v4.pre-v4-") }
        let priorBudgetBackupData = try priorBudgetBackups.first.map { try Data(contentsOf: $0) }
        expect(priorBudgetMigrated.schemaVersion == 5 && priorBudgetMigrated.books[0].monthlyBudgetMinor == 30000 && priorBudgetBackups.count == 1 && priorBudgetBackupData == priorBudgetData, "version 4 budget survives backed up migration")
        var categoryBudgetDoc = budgetDoc
        let budgetParent = LedgerCategory(bookID: budgetBook, name: "生活", kind: .expense)
        let budgetChild = LedgerCategory(bookID: budgetBook, name: "饮食", kind: .expense, parentID: budgetParent.id)
        let budgetOther = LedgerCategory(bookID: budgetBook, name: "交通", kind: .expense)
        let budgetArchived = LedgerCategory(bookID: budgetBook, name: "旧分类", kind: .expense, isArchived: true)
        categoryBudgetDoc.categories += [budgetParent, budgetChild, budgetOther, budgetArchived]
        var categorizedExpense = budgetExpense
        categorizedExpense.categoryID = budgetChild.id
        categorizedExpense.category = budgetChild.name
        let otherBudgetExpense = LedgerEntry(date: budgetNow, kind: .expense, amountMinor: 4000, accountID: budgetAccount, category: budgetOther.name, note: "", bookID: budgetBook, categoryID: budgetOther.id)
        categoryBudgetDoc.entries = categoryBudgetDoc.entries.map { $0.id == budgetExpense.id ? categorizedExpense : $0 }
        categoryBudgetDoc.entries.append(otherBudgetExpense)
        let categoryBudgetStore = try fixture("category-budget", categoryBudgetDoc)
        let categoryStatistics = categoryBudgetStore.expenseByCategory(from: statsMonth.start, to: statsMonth.end)
        expect(categoryStatistics.first(where: { $0.categoryID == budgetOther.id })?.amount == 4000, "category statistics include counted expense by category")
        expect(!categoryStatistics.contains(where: { $0.categoryID == budgetChild.id }), "category statistics honor income expense exclusions")
        expect(categoryStatistics.reduce(Int64(0)) { $0 + $1.amount } == 9000, "category expense excludes transfer fees")
        let completeCategories = categoryBudgetStore.expenseByCategory(from: statsMonth.start, to: statsMonth.end, includesTransferFees: true)
        expect(completeCategories.reduce(Int64(0)) { $0 + $1.amount } == categoryBudgetStore.incomeExpenseStatistics(from: statsMonth.start, to: statsMonth.end).expense, "home category total includes counted transfer fees and matches expense card")
        expect(categoryBudgetStore.expenseByParentCategory(from: statsMonth.start, to: statsMonth.end, includesTransferFees: true).reduce(Int64(0)) { $0 + $1.amount } == completeCategories.reduce(Int64(0)) { $0 + $1.amount }, "parent grouping preserves fee category and total")
        let feeSources = categoryBudgetStore.sourcesForDerivedCategory("transfer-fee", from: statsMonth.start, to: statsMonth.end)
        expect(feeSources.reduce(Int64(0)) { $0 + $1.amount } == completeCategories.first { $0.id == "transfer-fee" }?.amount && feeSources.allSatisfy { $0.amount == $0.entry.feeMinor && $0.amount > 0 }, "fee drilldown contains only counted fees and displays fee rather than principal")
        var hierarchyDoc = categoryBudgetDoc
        hierarchyDoc.entries = hierarchyDoc.entries.map { entry in
            var updated = entry
            if updated.id == budgetExpense.id { updated.excludeFromIncomeExpense = false }
            return updated
        }
        let hierarchyStore = try fixture("statistics-hierarchy", hierarchyDoc)
        let parentStats = hierarchyStore.expenseByParentCategory(from: statsMonth.start, to: statsMonth.end)
        expect(parentStats.first(where: { $0.categoryID == budgetParent.id })?.amount == 6000, "parent category includes child spending net of refunds")
        expect(parentStats.first(where: { $0.categoryID == budgetOther.id })?.amount == 4000, "unrelated parent remains separate")
        expect(parentStats.reduce(Int64(0)) { $0 + $1.amount } == 15000, "parent aggregation neither duplicates children nor fees")
        expect(categoryBudgetStore.categoryBudgetSpentMinor(categoryID: budgetParent.id, for: budgetNow) == 7000, "parent category budget includes child expense and refund")
        expect(categoryBudgetStore.categoryBudgetSpentMinor(categoryID: budgetChild.id, for: budgetNow) == 7000, "child category budget matches child expense")
        expect(categoryBudgetStore.categoryBudgetSpentMinor(categoryID: budgetOther.id, for: budgetNow) == 4000, "other category budget stays independent")
        expect(categoryBudgetStore.budgetSpentMinor(for: budgetNow) == 11500, "total budget includes fee and category spend")
        expect(categoryBudgetStore.setCategoryBudget(categoryID: budgetParent.id, amountText: "100") == nil, "parent category budget saved")
        expect(categoryBudgetStore.setCategoryBudget(categoryID: budgetChild.id, amountText: "50") == nil, "child category budget saved independently")
        let categoryBudgetReload = LedgerStore(fileURL: root.appendingPathComponent("category-budget.json"))
        expect(categoryBudgetReload.activeBook?.categoryBudgets?.first(where: { $0.categoryID == budgetParent.id })?.amountMinor == 10000 && categoryBudgetReload.activeBook?.categoryBudgets?.first(where: { $0.categoryID == budgetChild.id })?.amountMinor == 5000, "category budgets persist")
        expect(categoryBudgetStore.setCategoryBudget(categoryID: budgetParent.id, amountText: "-1") != nil && categoryBudgetStore.activeBook?.categoryBudgets?.first(where: { $0.categoryID == budgetParent.id })?.amountMinor == 10000, "invalid category budget rejected")
        expect(categoryBudgetStore.setCategoryBudget(categoryID: budgetArchived.id, amountText: "10") != nil, "new budget for archived category rejected")
        expect(categoryBudgetStore.setCategoryBudget(categoryID: budgetParent.id, amountText: "") == nil && categoryBudgetStore.activeBook?.categoryBudgets?.contains(where: { $0.categoryID == budgetParent.id }) == false && categoryBudgetStore.activeBook?.categoryBudgets?.contains(where: { $0.categoryID == budgetChild.id }) == true, "category budget clearing preserves others")
        let categoryBudgetFail = try fixture("category-budget-failure", categoryBudgetDoc)
        let categoryBudgetFailURL = root.appendingPathComponent("category-budget-failure.json")
        try FileManager.default.removeItem(at: categoryBudgetFailURL)
        try FileManager.default.createDirectory(at: categoryBudgetFailURL, withIntermediateDirectories: false)
        expect(categoryBudgetFail.setCategoryBudget(categoryID: budgetParent.id, amountText: "100") != nil && categoryBudgetFail.activeBook?.categoryBudgets == nil, "category budget save failure rolls back")
        var orphanBudgetDoc = categoryBudgetDoc
        let missingBudgetID = UUID()
        orphanBudgetDoc.books[0].categoryBudgets = [LedgerCategoryBudget(categoryID: missingBudgetID, amountMinor: 1000), LedgerCategoryBudget(categoryID: budgetArchived.id, amountMinor: 2000)]
        let orphanBudgetStore = try fixture("category-budget-orphan", orphanBudgetDoc)
        expect(orphanBudgetStore.setCategoryBudget(categoryID: missingBudgetID, amountText: "") == nil && orphanBudgetStore.activeBook?.categoryBudgets?.contains(where: { $0.categoryID == missingBudgetID }) == false, "missing category budget can be removed")
        expect(orphanBudgetStore.setCategoryBudget(categoryID: budgetArchived.id, amountText: "") == nil && (orphanBudgetStore.activeBook?.categoryBudgets ?? []).isEmpty, "archived category budget can be removed")
        let continueStore = try fixture("save-and-continue", LedgerDocument.starter())
        let backupStore = try fixture("backup-export", LedgerDocument.starter())
        for (index, fee, discount, feeSide, discountSide, expectedA, expectedB) in [
            (1, "0", "0", 0, 0, Int64(80_000), Int64(70_000)),
            (2, "2", "0", 0, 0, Int64(79_800), Int64(70_000)),
            (3, "0", "3", 0, 1, Int64(80_000), Int64(70_300)),
            (4, "2", "3", 1, 0, Int64(80_300), Int64(69_800))
        ] {
            let doc = LedgerDocument.starter()
            let store = try fixture("icost-transfer-\(index)", doc)
            let draft = store.makeDraft(kind: .transfer)
            draft.amountText = "200"
            draft.fromAccountID = doc.accounts[0].id
            draft.toAccountID = doc.accounts[1].id
            draft.feeText = fee
            draft.discountText = discount
            draft.feeAccountID = doc.accounts[feeSide].id
            draft.discountAccountID = doc.accounts[discountSide].id
            expect(store.save(draft) == nil, "iCost T0\(index) transfer saves")
            expect(store.balanceMinor(for: doc.accounts[0].id) == expectedA && store.balanceMinor(for: doc.accounts[1].id) == expectedB, "iCost T0\(index) fixture balances match")
            let period = Calendar.current.dateInterval(of: .month, for: draft.date)!
            let totals = store.incomeExpenseStatistics(from: period.start, to: period.end)
            let expectedFee = Int64(fee)! * 100
            let expectedDiscount = Int64(discount)! * 100
            expect(totals.income == expectedDiscount && totals.expense == expectedFee, "transfer discount counts as income and fee as expense")
            let categories = store.incomeByCategory(from: period.start, to: period.end)
            expect(categories.reduce(Int64(0)) { $0 + $1.amount } == expectedDiscount, "transfer discount income reconciles with categories")
            let trend = store.monthlyIncomeExpenseTrend(endingAt: draft.date, count: 1)
            expect(trend.first?.income == expectedDiscount && trend.first?.expense == expectedFee, "transfer totals reconcile with monthly trend")
            expect(store.budgetSpentMinor(for: draft.date) == expectedFee, "transfer discount does not change expense budget")
        }
        do {
            var doc = LedgerDocument.starter()
            let transfer = LedgerEntry(date: Date(), kind: .transfer, amountMinor: 10_000, fromAccountID: doc.accounts[0].id, toAccountID: doc.accounts[1].id, feeMinor: 200, feeAccountID: doc.accounts[0].id, category: "转账", note: "", bookID: doc.books[0].id, discountMinor: 300, discountAccountID: doc.accounts[1].id, excludeFromIncomeExpense: true)
            doc.entries = [transfer]
            let store = try fixture("transfer-excluded-discount", doc)
            let period = Calendar.current.dateInterval(of: .month, for: transfer.date)!
            let totals = store.incomeExpenseStatistics(from: period.start, to: period.end)
            expect(totals.income == 0 && totals.expense == 0 && store.incomeByCategory(from: period.start, to: period.end).isEmpty, "excluded transfer has no counted fee or discount")
            expect(store.balanceMinor(for: doc.accounts[0].id) == 89_800 && store.balanceMinor(for: doc.accounts[1].id) == 60_300, "statistics exclusion preserves transfer and discount balances")
        }
        do {
            let doc = LedgerDocument.starter()
            let store = try fixture("transfer-discount-lifecycle", doc)
            let draft = store.makeDraft(kind: .transfer)
            draft.amountText = "200"; draft.fromAccountID = doc.accounts[0].id; draft.toAccountID = doc.accounts[1].id
            draft.feeText = "2"; draft.feeAccountID = doc.accounts[0].id
            draft.discountText = "3"; draft.discountAccountID = doc.accounts[1].id
            expect(store.save(draft) == nil, "transfer with discount saves for lifecycle check")
            let id = store.entries.first(where: { $0.kind == .transfer })!.id
            let edit = store.makeDraft(kind: .transfer, editing: id)
            edit.discountText = "5"; edit.discountAccountID = doc.accounts[0].id
            expect(store.save(edit) == nil, "transfer discount can be edited and reassigned")
            let period = Calendar.current.dateInterval(of: .month, for: edit.date)!
            let reloaded = LedgerStore(fileURL: root.appendingPathComponent("transfer-discount-lifecycle.json"))
            let totals = reloaded.incomeExpenseStatistics(from: period.start, to: period.end)
            expect(reloaded.balanceMinor(for: doc.accounts[0].id) == 80_300 && reloaded.balanceMinor(for: doc.accounts[1].id) == 70_000 && totals.income == 500 && totals.expense == 200, "edited discount account and statistics persist on reload")
            reloaded.pendingDeleteID = id; reloaded.deletePendingEntry()
            let after = reloaded.incomeExpenseStatistics(from: period.start, to: period.end)
            expect(reloaded.balanceMinor(for: doc.accounts[0].id) == 100_000 && reloaded.balanceMinor(for: doc.accounts[1].id) == 50_000 && after.income == 0 && after.expense == 0, "deleting transfer reverses principal fee and discount statistics")
        }
        do {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
            let dec = calendar.date(from: DateComponents(year: 2025, month: 12, day: 31, hour: 23, minute: 59))!
            let jan = calendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 0, minute: 1))!
            let janStart = calendar.startOfDay(for: jan)
            let decStart = calendar.date(from: DateComponents(year: 2025, month: 12, day: 1))!
            let febStart = calendar.date(from: DateComponents(year: 2026, month: 2, day: 1))!
            var doc = LedgerDocument.starter()
            doc.entries = [
                LedgerEntry(date: dec, kind: .transfer, amountMinor: 1000, fromAccountID: doc.accounts[0].id, toAccountID: doc.accounts[1].id, feeMinor: 100, feeAccountID: doc.accounts[0].id, category: "转账", note: "", bookID: doc.books[0].id, discountMinor: 200, discountAccountID: doc.accounts[1].id),
                LedgerEntry(date: jan, kind: .transfer, amountMinor: 2000, fromAccountID: doc.accounts[1].id, toAccountID: doc.accounts[0].id, feeMinor: 300, feeAccountID: doc.accounts[1].id, category: "转账", note: "", bookID: doc.books[0].id, discountMinor: 400, discountAccountID: doc.accounts[0].id)
            ]
            let store = try fixture("transfer-discount-year-boundary", doc)
            let december = store.incomeExpenseStatistics(from: decStart, to: janStart)
            let january = store.incomeExpenseStatistics(from: janStart, to: febStart)
            expect(december.income == 200 && december.expense == 100 && january.income == 400 && january.expense == 300, "transfer discount and fee respect year boundary")
            let days = store.dailyIncomeExpenseSummaries(for: jan, calendar: calendar)
            expect(days.first?.income == 400 && days.first?.expense == 300, "daily totals attribute transfer discount to local day")
            let trend = store.monthlyIncomeExpenseTrend(endingAt: jan, count: 2, calendar: calendar)
            expect(trend.count == 2 && trend[0].income == 200 && trend[1].income == 400, "monthly trend preserves transfer discount across year")
            let parentCategories = store.incomeByParentCategory(from: janStart, to: febStart)
            expect(parentCategories.reduce(Int64(0)) { $0 + $1.amount } == january.income, "parent income category reconciles transfer discount")
        }
        do {
            let doc = LedgerDocument.starter()
            let store = try fixture("icost-transfer-edit", doc)
            let draft = store.makeDraft(kind: .transfer)
            draft.amountText = "200"; draft.fromAccountID = doc.accounts[0].id; draft.toAccountID = doc.accounts[1].id
            expect(store.save(draft) == nil, "iCost T05 initial transfer saves")
            let id = store.entries.first(where: { $0.kind == .transfer })!.id
            let edit = store.makeDraft(kind: .transfer, editing: id)
            edit.amountText = "300"
            expect(store.save(edit) == nil && store.balanceMinor(for: doc.accounts[0].id) == 70_000 && store.balanceMinor(for: doc.accounts[1].id) == 80_000, "iCost T05 edit replaces original balances")
        }
        do {
            let doc = LedgerDocument.starter()
            let store = try fixture("icost-transfer-delete", doc)
            let draft = store.makeDraft(kind: .transfer)
            draft.amountText = "200"; draft.fromAccountID = doc.accounts[0].id; draft.toAccountID = doc.accounts[1].id
            draft.feeText = "2"; draft.feeAccountID = doc.accounts[0].id
            expect(store.save(draft) == nil, "iCost T06 transfer and fee save")
            store.pendingDeleteID = store.entries.first(where: { $0.kind == .transfer })!.id
            store.deletePendingEntry()
            expect(store.balanceMinor(for: doc.accounts[0].id) == 100_000 && store.balanceMinor(for: doc.accounts[1].id) == 50_000, "iCost T06 deleting transfer rolls back fee and principal")
        }
        for (name, from, to, expectedA, expectedB) in [
            ("same", true, true, Int64(100_000), Int64(50_000)),
            ("external-out", true, false, Int64(99_900), Int64(50_000)),
            ("external-in", false, true, Int64(100_100), Int64(50_000))
        ] {
            let doc = LedgerDocument.starter()
            let store = try fixture("icost-transfer-\(name)", doc)
            let draft = store.makeDraft(kind: .transfer)
            draft.amountText = "1"
            draft.fromAccountID = from ? doc.accounts[0].id : nil
            draft.toAccountID = to ? doc.accounts[0].id : nil
            expect((store.save(draft) == nil) == (name != "same"), "T07/T08 \(name) enforces distinct transfer endpoints")
            expect(store.balanceMinor(for: doc.accounts[0].id) == expectedA && store.balanceMinor(for: doc.accounts[1].id) == expectedB, "iCost T07/T08 \(name) balances match")
        }
        for (name, discount, refunds, destination, expectedA, expectedB, expense, income) in [
            ("R01", Int64(0), ["40"], 0, Int64(94_000), Int64(50_000), Int64(6_000), Int64(0)),
            ("R02", Int64(0), ["100"], 0, Int64(100_000), Int64(50_000), Int64(0), Int64(0)),
            ("R03", Int64(0), ["40"], 1, Int64(90_000), Int64(54_000), Int64(6_000), Int64(0)),
            ("R04", Int64(0), ["40", "60"], 0, Int64(100_000), Int64(50_000), Int64(0), Int64(0)),
            ("R05", Int64(0), ["101"], 0, Int64(100_100), Int64(50_000), Int64(0), Int64(100)),
            ("R06a", Int64(1000), ["90"], 0, Int64(100_000), Int64(50_000), Int64(0), Int64(0)),
            ("R06b", Int64(1000), ["100"], 0, Int64(101_000), Int64(50_000), Int64(0), Int64(1000))
        ] {
            var doc = LedgerDocument.starter()
            let source = LedgerEntry(date: Date(timeIntervalSinceNow: -60), kind: .expense, amountMinor: 10_000, accountID: doc.accounts[0].id, category: "日常", note: "", bookID: doc.books[0].id, discountMinor: discount, discountAccountID: discount > 0 ? doc.accounts[0].id : nil)
            doc.entries = [source]
            let store = try fixture("icost-refund-\(name)", doc)
            for amount in refunds {
                let draft = store.makeDraft(kind: .refund, defaultAccountID: doc.accounts[destination].id)
                draft.amountText = amount; draft.sourceExpenseID = source.id
                expect(store.save(draft) == nil, "iCost \(name) refund saves")
            }
            expect(store.balanceMinor(for: doc.accounts[0].id) == expectedA && store.balanceMinor(for: doc.accounts[1].id) == expectedB, "iCost \(name) account balances match")
            let period = Calendar.current.dateInterval(of: .month, for: source.date)!
            let totals = store.incomeExpenseStatistics(from: period.start, to: period.end)
            expect(totals.expense == expense && totals.income == income, "iCost \(name) income and expense match")
        }
        do {
            var doc = LedgerDocument.starter()
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
            let sourceDate = calendar.date(from: DateComponents(year: 2026, month: 9, day: 30, hour: 12))!
            let refundDate = calendar.date(from: DateComponents(year: 2026, month: 10, day: 24, hour: 12))!
            let start = calendar.date(from: DateComponents(year: 2026, month: 9, day: 1))!
            let october = calendar.date(from: DateComponents(year: 2026, month: 10, day: 1))!
            let november = calendar.date(from: DateComponents(year: 2026, month: 11, day: 1))!
            let source = LedgerEntry(date: sourceDate, kind: .expense, amountMinor: 10_000, accountID: doc.accounts[0].id, category: "日常", note: "", bookID: doc.books[0].id)
            doc.entries = [source]
            let store = try fixture("icost-refund-R07", doc)
            let refund = store.makeDraft(kind: .refund, defaultAccountID: doc.accounts[0].id)
            refund.amountText = "40"; refund.sourceExpenseID = source.id; refund.date = refundDate
            expect(store.save(refund) == nil, "iCost R07 cross-month refund saves")
            let sept = store.incomeExpenseStatistics(from: start, to: october)
            let oct = store.incomeExpenseStatistics(from: october, to: november)
            expect(store.balanceMinor(for: doc.accounts[0].id) == 94_000 && sept.expense == 6_000 && oct.expense == 0 && oct.income == 0, "iCost R07 balance and monthly statistics match")
            store.pendingDeleteID = source.id
            store.deletePendingEntry()
            expect(!store.entries.contains(where: { $0.id == source.id || $0.sourceExpenseID == source.id }) && store.balanceMinor(for: doc.accounts[0].id) == 100_000, "iCost R08 deleting source also removes linked refund and restores balance")
        }
        do {
            var doc = LedgerDocument.starter()
            let a = doc.accounts[0].id, b = doc.accounts[1].id
            let source = LedgerEntry(date: Date(timeIntervalSinceNow: -120), kind: .expense, amountMinor: 10_000, accountID: a, category: "日常", note: "", bookID: doc.books[0].id)
            let other = LedgerEntry(date: Date(timeIntervalSinceNow: -110), kind: .expense, amountMinor: 1_000, accountID: a, category: "日常", note: "", bookID: doc.books[0].id)
            let refund1 = LedgerEntry(date: Date(timeIntervalSinceNow: -60), kind: .refund, amountMinor: 4_000, accountID: a, sourceExpenseID: source.id, category: "退款", note: "", bookID: doc.books[0].id)
            let refund2 = LedgerEntry(date: Date(timeIntervalSinceNow: -30), kind: .refund, amountMinor: 6_000, accountID: b, sourceExpenseID: source.id, category: "退款", note: "", bookID: doc.books[0].id)
            doc.entries = [source, other, refund1, refund2]
            let store = try fixture("icost-cascade-multiple", doc)
            store.pendingDeleteID = source.id; store.deletePendingEntry()
            expect(store.entries.count == 1 && store.entries[0].id == other.id && store.balanceMinor(for: a) == 99_000 && store.balanceMinor(for: b) == 50_000, "source delete removes all linked refunds while preserving unrelated entries")
            let reload = LedgerStore(fileURL: root.appendingPathComponent("icost-cascade-multiple.json"))
            expect(reload.entries.count == 1 && reload.entries[0].id == other.id, "cascade deletion persists together")
            let failure = try fixture("icost-cascade-failure", doc)
            let failurePath = root.appendingPathComponent("icost-cascade-failure.json")
            try FileManager.default.removeItem(at: failurePath)
            try FileManager.default.createDirectory(at: failurePath, withIntermediateDirectories: false)
            failure.pendingDeleteID = source.id; failure.deletePendingEntry()
            expect(failure.entries.count == 4 && failure.entries.contains(where: { $0.id == source.id }) && failure.entries.contains(where: { $0.id == refund2.id }), "failed cascade persistence restores all entries")
            var mixedDoc = doc
            let reimbursement = LedgerEntry(date: Date(), kind: .income, amountMinor: 2_000, accountID: b, sourceExpenseID: source.id, category: "报销", note: "", bookID: doc.books[0].id)
            mixedDoc.entries.append(reimbursement)
            let mixed = try fixture("icost-cascade-reimbursement-guard", mixedDoc)
            let before = mixed.entries
            mixed.pendingDeleteID = source.id; mixed.deletePendingEntry()
            expect(mixed.entries == before && mixed.storageMessage != nil, "linked reimbursement blocks source delete without removing refunds")
            let mixedReload = LedgerStore(fileURL: root.appendingPathComponent("icost-cascade-reimbursement-guard.json"))
            expect(Set(mixedReload.entries.map(\.id)) == Set(before.map(\.id)), "blocked mixed deletion preserves persisted entries")
        }
        do {
            var doc = LedgerDocument.starter()
            let account = doc.accounts[0].id
            let source = LedgerEntry(date: Date(timeIntervalSinceNow: -120), kind: .expense, amountMinor: 10_000, accountID: account, category: "日常", note: "", bookID: doc.books[0].id)
            doc.entries = [source]
            let store = try fixture("icost-refund-R05-R08", doc)
            let zero = store.makeDraft(kind: .refund, defaultAccountID: account)
            zero.amountText = "0"; zero.sourceExpenseID = source.id
            expect(store.save(zero) != nil && store.entries.count == 1, "iCost R05 zero refund rejected without write")
            let early = store.makeDraft(kind: .refund, defaultAccountID: account)
            early.amountText = "40"; early.sourceExpenseID = source.id
            early.date = Calendar.current.date(byAdding: .day, value: -1, to: source.date)!
            expect(store.save(early) != nil && store.entries.count == 1, "iCost R05 earlier refund rejected without write")
            let refund = store.makeDraft(kind: .refund, defaultAccountID: account)
            refund.amountText = "40"; refund.sourceExpenseID = source.id
            expect(store.save(refund) == nil, "iCost R08 refund saves")
            store.pendingDeleteID = store.entries.first(where: { $0.kind == .refund })!.id
            store.deletePendingEntry()
            expect(store.balanceMinor(for: account) == 90_000, "iCost R08 cancelling refund restores expense balance")
            let edit = store.makeDraft(kind: .expense, editing: source.id)
            edit.amountText = "120"
            expect(store.save(edit) == nil && store.balanceMinor(for: account) == 88_000, "iCost R08 editing original recalculates balance")
            store.pendingDeleteID = source.id; store.deletePendingEntry()
            expect(store.balanceMinor(for: account) == 100_000 && store.entries.isEmpty, "iCost R08 deleting original restores initial balance")
        }
        for (name, daysAfterAnchor, noCount, noBudget, expectedBalance, expectedExpense, expectedBudget) in [
            ("B01", -1, false, false, Int64(100_000), Int64(5_000), Int64(5_000)),
            ("B02", 1, false, false, Int64(95_000), Int64(5_000), Int64(5_000)),
            ("B03", 1, true, false, Int64(95_000), Int64(0), Int64(5_000)),
            ("B04", 1, false, true, Int64(95_000), Int64(5_000), Int64(0))
        ] {
            var doc = LedgerDocument.starter()
            let calendar = Calendar.current
            let anchor = calendar.date(from: DateComponents(year: 2026, month: 10, day: 24, hour: 12))!
            doc.accounts[0].openingBalanceDate = anchor
            let date = calendar.date(byAdding: .day, value: daysAfterAnchor, to: anchor)!
            let entry = LedgerEntry(date: date, kind: .expense, amountMinor: 5_000, accountID: doc.accounts[0].id, category: "日常", note: "", bookID: doc.books[0].id, excludeFromIncomeExpense: noCount, excludeFromBudget: noBudget)
            doc.entries = [entry]
            let store = try fixture("icost-balance-\(name)", doc)
            let month = calendar.dateInterval(of: .month, for: date)!
            let stats = store.incomeExpenseStatistics(from: month.start, to: month.end)
            expect(store.balanceMinor(for: doc.accounts[0].id) == expectedBalance && store.balanceMinor(for: doc.accounts[1].id) == 50_000, "iCost \(name) account balances match")
            expect(stats.expense == expectedExpense && stats.income == 0 && store.budgetSpentMinor(for: date) == expectedBudget, "iCost \(name) income expense and budget match")
        }
        do {
            let doc = LedgerDocument.starter()
            let store = try fixture("icost-balance-B05", doc)
            let transfer = store.makeDraft(kind: .transfer)
            transfer.amountText = "1"; transfer.fromAccountID = doc.accounts[0].id; transfer.toAccountID = doc.accounts[1].id
            expect(store.save(transfer) == nil, "iCost B05 transfer saves")
            let reopened = LedgerStore(fileURL: root.appendingPathComponent("icost-balance-B05.json"))
            expect(reopened.balanceMinor(for: doc.accounts[0].id) == 99_900 && reopened.balanceMinor(for: doc.accounts[1].id) == 50_100, "iCost B05 local balances persist after reload")
        }
        let backupBookID = backupStore.activeBookID!
        let backupFilter = LedgerFilterPreset(bookID: backupBookID, name: "虚构筛选")
        expect(backupStore.saveFilter(backupFilter) == nil, "backup fixture includes filter")
        expect(backupStore.addBook(name: "虚构第二账本") == nil, "backup fixture includes second book")
        let backupDestination = root.appendingPathComponent("full-backup.json")
        var excelLedger = LedgerDocument.starter()
        excelLedger.entries.append(LedgerEntry(date: Date(timeIntervalSince1970: 0), kind: .expense, amountMinor: 1234, accountID: excelLedger.accounts[0].id, feeMinor: 25, feeAccountID: excelLedger.accounts[1].id, category: "日常", note: "=1+1 & <测试>", bookID: excelLedger.books[0].id, discountMinor: 50, discountAccountID: excelLedger.accounts[0].id, isReimbursable: true, reimbursementStatus: .partial, reimbursementAmountMinor: 300))
        let excelURL = root.appendingPathComponent("fictional.xlsx")
        try LedgerExcelExporter.write(excelLedger, to: excelURL)
        func unzipText(_ member: String) throws -> String {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
            process.arguments = ["-p", excelURL.path, member]
            let pipe = Pipe(); process.standardOutput = pipe
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0, let text = String(data: data, encoding: .utf8) else { throw CocoaError(.fileReadCorruptFile) }
            return text
        }
        let excelWorkbook = try unzipText("xl/workbook.xml")
        let excelEntries = try unzipText("xl/worksheets/sheet1.xml")
        expect(excelWorkbook.contains("流水") && excelWorkbook.contains("账户") && excelWorkbook.contains("账本"), "Excel workbook has the expected sheets")
        expect(excelEntries.contains("12.34") && excelEntries.contains("=1+1 &amp; &lt;测试&gt;") && !excelEntries.contains("<f>"), "Excel preserves amount and escapes text without interpreting formulas")
        expect(excelEntries.contains("手续费账户") && excelEntries.contains("优惠账户") && excelEntries.contains("报销状态") && excelEntries.contains("已报销金额"), "Excel labels fee, discount and reimbursement details")
        expect(excelEntries.contains("r=\"R2\" t=\"inlineStr\"><is><t xml:space=\"preserve\">银行卡</t>") && excelEntries.contains("r=\"S2\" t=\"inlineStr\"><is><t xml:space=\"preserve\">现金</t>"), "Excel exports fee and discount account values")
        expect(excelEntries.contains("r=\"T2\" t=\"inlineStr\"><is><t xml:space=\"preserve\">partial</t>") && excelEntries.contains("r=\"U2\"><v>3.00</v>"), "Excel exports reimbursement status and amount")
        let excelBefore = try Data(contentsOf: excelURL)
        expect((try? LedgerExcelExporter.write(excelLedger, to: excelURL)) == nil && (try? Data(contentsOf: excelURL)) == excelBefore, "Excel export refuses to overwrite an existing file")
        let backupSource = root.appendingPathComponent("backup-export.json")
        let sourceBefore = try Data(contentsOf: backupSource)
        expect(backupStore.exportBackup(to: backupDestination) == nil, "backup export succeeds")
        let backupDecoder = JSONDecoder()
        backupDecoder.dateDecodingStrategy = .iso8601
        let exportedBackup = try backupDecoder.decode(LedgerBackupDocument.self, from: Data(contentsOf: backupDestination))
        expect(exportedBackup.schemaVersion == 3 && exportedBackup.supplement != nil && exportedBackup.templates?.isEmpty == true && exportedBackup.ledger.books.count == 2 && exportedBackup.filters.contains(where: { $0.id == backupFilter.id }), "v3 backup includes all books, filters, supplement and an explicit empty templates collection")
        let preview = try LedgerBackupInspector.preview(backupDestination)
        expect(preview.bookCount == 2 && preview.filterCount == 1 && preview.entryCount == 0, "backup preview reports counts without restoring")
        expect(preview.warnings.isEmpty, "valid backup has no basic relationship warnings")
        let restoredDirectory = root.appendingPathComponent("restored-copy")
        try LedgerBackupRestore.restoreCopy(from: backupDestination, to: restoredDirectory)
        let restoredLedger = try LedgerPersistence(fileURL: restoredDirectory.appendingPathComponent("ledger.json")).loadOrSeed()
        let restoredFilters = try FilterPresetPersistence(fileURL: restoredDirectory.appendingPathComponent("ledger.filters.json")).load()
        expect(restoredLedger.books.count == 2 && restoredFilters.contains(where: { $0.id == backupFilter.id }), "restore copy contains all books and filters")
        expect(restoredLedger.books.map(\.id) == exportedBackup.ledger.books.map(\.id) && restoredLedger.accounts == exportedBackup.ledger.accounts && restoredLedger.categories == exportedBackup.ledger.categories && restoredFilters == exportedBackup.filters, "restored content matches exported backup")
        expect((try? LedgerBackupRestore.restoreCopy(from: backupDestination, to: restoredDirectory)) == nil, "restore copy refuses an existing directory")
        expect((try? Data(contentsOf: backupSource)) == sourceBefore, "restore copy preserves original ledger")
        var inconsistentLedger = exportedBackup.ledger
        inconsistentLedger.accounts.append(inconsistentLedger.accounts[0])
        inconsistentLedger.entries.append(LedgerEntry(date: Date(), kind: .expense, amountMinor: 100, accountID: UUID(), category: "虚构", note: "", bookID: inconsistentLedger.books[0].id))
        let inconsistentBackup = LedgerBackupDocument(format: "ApolloCostBackup", schemaVersion: 1, createdAt: Date(), ledger: inconsistentLedger, filters: [])
        let inconsistentURL = root.appendingPathComponent("inconsistent-backup.json")
        try LedgerBackupExporter.write(inconsistentBackup, to: inconsistentURL)
        let inconsistentPreview = try LedgerBackupInspector.preview(inconsistentURL)
        expect(inconsistentPreview.warnings.contains(where: { $0.contains("重复") }) && inconsistentPreview.warnings.contains(where: { $0.contains("账户") }), "preview warns about duplicate IDs and missing referenced account")
        let invalidRestoreDirectory = root.appendingPathComponent("invalid-restored-copy")
        expect((try? LedgerBackupRestore.restoreCopy(from: inconsistentURL, to: invalidRestoreDirectory)) == nil && !FileManager.default.fileExists(atPath: invalidRestoreDirectory.path), "restore copy rejects warnings without creating destination")
        var crossBookLedger = exportedBackup.ledger
        let foreignAccount = LedgerAccount(name: "其他账本", openingBalanceMinor: 0, bookID: crossBookLedger.books[1].id)
        crossBookLedger.accounts.append(foreignAccount)
        crossBookLedger.entries.append(LedgerEntry(date: Date(), kind: .expense, amountMinor: 100, accountID: foreignAccount.id, category: "虚构", note: "", bookID: crossBookLedger.books[0].id, categoryID: UUID()))
        let crossBookURL = root.appendingPathComponent("cross-book-backup.json")
        try LedgerBackupExporter.write(LedgerBackupDocument(format: "ApolloCostBackup", schemaVersion: 1, createdAt: Date(), ledger: crossBookLedger, filters: []), to: crossBookURL)
        let crossBookPreview = try LedgerBackupInspector.preview(crossBookURL)
        expect(crossBookPreview.warnings.contains(where: { $0.contains("跨账本") }), "preview warns about cross-book references")
        expect(crossBookPreview.warnings.contains(where: { $0.contains("分类不存在") }), "preview warns about missing split category")
        expect((try? LedgerBackupRestore.restoreCopy(from: crossBookURL, to: root.appendingPathComponent("cross-book-copy"))) == nil, "restore rejects cross-book reference warnings")
        var invalidBackup = try JSONSerialization.jsonObject(with: Data(contentsOf: backupDestination)) as! [String: Any]
        invalidBackup["format"] = "other-format"
        let wrongFormatURL = root.appendingPathComponent("wrong-format.json")
        try JSONSerialization.data(withJSONObject: invalidBackup).write(to: wrongFormatURL)
        expect((try? LedgerBackupInspector.preview(wrongFormatURL)) == nil, "preview rejects unrelated JSON")
        invalidBackup["format"] = "ApolloCostBackup"
        invalidBackup["schemaVersion"] = 999
        let futureBackupURL = root.appendingPathComponent("future-backup.json")
        try JSONSerialization.data(withJSONObject: invalidBackup).write(to: futureBackupURL)
        expect((try? LedgerBackupInspector.preview(futureBackupURL)) == nil, "preview rejects unsupported backup format version")
        expect((try? Data(contentsOf: backupSource)) == sourceBefore, "backup preserves source bytes")
        let priorBackup = try Data(contentsOf: backupDestination)
        expect(backupStore.exportBackup(to: backupDestination) != nil && (try? Data(contentsOf: backupDestination)) == priorBackup, "existing destination is never overwritten")
        expect(backupStore.exportBackup(to: backupSource) != nil && (try? Data(contentsOf: backupSource)) == sourceBefore, "backup cannot overwrite source ledger")
        let corruptBackupURL = root.appendingPathComponent("backup-corrupt-filter.json")
        try LedgerPersistence(fileURL: corruptBackupURL).save(LedgerDocument.starter())
        try Data("invalid filters".utf8).write(to: root.appendingPathComponent("backup-corrupt-filter.filters.json"))
        let corruptBackupStore = LedgerStore(fileURL: corruptBackupURL)
        let blockedBackup = root.appendingPathComponent("blocked-backup.json")
        expect(corruptBackupStore.exportBackup(to: blockedBackup) != nil && !FileManager.default.fileExists(atPath: blockedBackup.path), "unreadable filters block incomplete backup")
        var attachmentBackupDoc = LedgerDocument.starter()
        var attachmentEntry = LedgerEntry(date: Date(), kind: .expense, amountMinor: 100, accountID: attachmentBackupDoc.accounts[0].id, category: "测试", note: "", bookID: attachmentBackupDoc.books[0].id)
        attachmentEntry.attachmentPaths = ["receipt.jpg"]
        attachmentBackupDoc.entries = [attachmentEntry]
        let attachmentBackupStore = try fixture("backup-attachments", attachmentBackupDoc)
        let attachmentBackupURL = root.appendingPathComponent("attachment-backup.json")
        expect(attachmentBackupStore.exportBackup(to: attachmentBackupURL) != nil && !FileManager.default.fileExists(atPath: attachmentBackupURL.path), "backup with unsupported attachments is blocked")
        let keypadDraft = continueStore.makeDraft(kind: .expense)
        keypadDraft.appendAmountKey(".")
        keypadDraft.appendAmountKey("3")
        keypadDraft.appendAmountKey("4")
        keypadDraft.appendAmountKey("5")
        expect(keypadDraft.amountText == "0.34", "keypad inserts leading zero and blocks excess precision")
        keypadDraft.deleteLastAmountKey()
        keypadDraft.appendAmountKey(".")
        expect(keypadDraft.amountText == "0.3", "keypad deletes one digit and rejects repeated decimal point")
        keypadDraft.setAmountText("")
        keypadDraft.appendAmountKey("0")
        keypadDraft.appendAmountKey("5")
        expect(keypadDraft.amountText == "5", "keypad avoids leading zeros")
        keypadDraft.setSplitPayment(true, accounts: continueStore.visibleAccounts)
        keypadDraft.appendAmountKey("2")
        expect(keypadDraft.amountText == "52" && keypadDraft.splitLines.first?.amountText == "52", "keypad follows split-payment amount binding")
        keypadDraft.appendAmountKey("x")
        expect(keypadDraft.amountText == "52", "keypad rejects unsupported inputs")
        let calculationDraft = continueStore.makeDraft(kind: .expense)
        calculationDraft.setAmountText("2")
        expect(calculationDraft.replicaOperationKey(.add, alternate: .multiply) == nil && calculationDraft.replicaAmountDisplay == "2+", "replica begins expression")
        expect(calculationDraft.replicaOperationKey(.add, alternate: .multiply) == nil && calculationDraft.replicaAmountDisplay == "2×", "replica cycles pending operator")
        calculationDraft.replicaDeleteAmountKey()
        expect(calculationDraft.replicaAmountDisplay == "2" && calculationDraft.pendingAmountOperation == nil, "replica deletes pending operator")
        expect(calculationDraft.replicaOperationKey(.add, alternate: .multiply) == nil, "replica restarts calculation")
        calculationDraft.appendAmountKey("3")
        expect(calculationDraft.replicaAmountDisplay == "2+3" && calculationDraft.replicaShowsEquals, "replica shows expression and equals")
        calculationDraft.replicaDeleteAmountKey()
        expect(calculationDraft.replicaAmountDisplay == "2+" && !calculationDraft.replicaShowsEquals, "replica deletes second operand")
        calculationDraft.cancelAmountCalculation()
        calculationDraft.setAmountText("8")
        expect(calculationDraft.replicaOperationKey(.add, alternate: .multiply) == nil, "start chained operation")
        calculationDraft.setAmountText("2")
        expect(calculationDraft.replicaOperationKey(.subtract, alternate: .divide) == nil && calculationDraft.replicaAmountDisplay == "10−", "chain operators after evaluating first result")
        expect(calculationDraft.replicaOperationKey(.subtract, alternate: .divide) == nil && calculationDraft.replicaAmountDisplay == "10÷", "cycle second operator group")
        calculationDraft.setAmountText("0")
        expect(calculationDraft.finishAmountCalculation() != nil && calculationDraft.replicaAmountDisplay == "10÷0", "failed division preserves expression")
        calculationDraft.replicaDeleteAmountKey()
        calculationDraft.appendAmountKey("2")
        expect(calculationDraft.finishAmountCalculation() == nil && calculationDraft.amountText == "5", "correct operand and recover after failure")
        calculationDraft.setAmountText("12.30")
        expect(calculationDraft.beginAmountCalculation(.add) == nil, "start amount calculation")
        calculationDraft.setAmountText("1.20")
        expect(calculationDraft.replicaAmountPrefix == "12.3+", "expression prefix stays separate from editable operand")
        expect(calculationDraft.replicaAmountDisplay == "12.3+1.20", "edited second operand is reflected in expression")
        expect(continueStore.save(calculationDraft) != nil && continueStore.entries.isEmpty, "unfinished calculation cannot be saved")
        expect(calculationDraft.finishAmountCalculation() == nil && calculationDraft.amountText == "13.5", "addition is calculated in exact minor units")
        expect(calculationDraft.beginAmountCalculation(.multiply) == nil, "start multiplication")
        calculationDraft.setAmountText("2")
        expect(calculationDraft.finishAmountCalculation() == nil && calculationDraft.amountText == "27", "multiplication supports decimal amounts")
        expect(calculationDraft.beginAmountCalculation(.divide) == nil, "start division")
        calculationDraft.setAmountText("0")
        expect(calculationDraft.finishAmountCalculation() != nil && calculationDraft.pendingAmountOperation != nil, "division by zero is rejected without clearing calculation")
        calculationDraft.setAmountText("7")
        expect(calculationDraft.finishAmountCalculation() != nil, "fractional cents are rejected without rounding")
        calculationDraft.cancelAmountCalculation()
        expect(calculationDraft.amountText == "27" && calculationDraft.pendingAmountOperation == nil, "cancel restores the original amount")
        expect(calculationDraft.beginAmountCalculation(.subtract) == nil, "start subtraction")
        calculationDraft.setAmountText("28")
        expect(calculationDraft.finishAmountCalculation() != nil, "negative result is rejected")
        calculationDraft.cancelAmountCalculation()
        expect(calculationDraft.beginAmountCalculation(.divide) == nil, "restart division")
        calculationDraft.setAmountText("2")
        expect(calculationDraft.finishAmountCalculation() == nil && calculationDraft.amountText == "13.5", "exact division succeeds")
        calculationDraft.setAmountText("92233720368547758.07")
        expect(calculationDraft.beginAmountCalculation(.add) == nil, "maximum minor-unit value can start calculation")
        calculationDraft.setAmountText("0.01")
        expect(calculationDraft.finishAmountCalculation() != nil, "addition overflow is rejected")
        calculationDraft.cancelAmountCalculation()
        calculationDraft.setAmountText("0.01")
        expect(calculationDraft.beginAmountCalculation(.multiply) == nil, "start sub-cent multiplication")
        calculationDraft.setAmountText("0.01")
        expect(calculationDraft.finishAmountCalculation() != nil, "sub-cent multiplication is rejected")
        calculationDraft.cancelAmountCalculation()
        let splitCalculation = continueStore.makeDraft(kind: .expense)
        splitCalculation.setAmountText("5")
        splitCalculation.setSplitPayment(true, accounts: continueStore.visibleAccounts)
        expect(splitCalculation.beginAmountCalculation(.add) == nil, "start calculation on split expense")
        splitCalculation.setAmountText("2")
        expect(splitCalculation.finishAmountCalculation() == nil && splitCalculation.splitLines.first?.amountText == "7", "split amount follows calculation result")
        let continueDraft = continueStore.makeDraft(kind: .expense)
        continueDraft.amountText = "12.30"
        continueDraft.note = "仅第一笔"
        continueDraft.excludeFromBudget = true
        expect(continueStore.saveAndPrepareNext(continueDraft) == nil && continueStore.entries.count == 1, "save and continue creates one transaction")
        expect(continueDraft.amountText.isEmpty && continueDraft.note.isEmpty && !continueDraft.excludeFromBudget && continueDraft.kind == .expense, "next draft clears prior fields and retains kind")
        expect(continueStore.saveAndPrepareNext(continueDraft) != nil && continueStore.entries.count == 1, "empty next transaction cannot be duplicated")
        continueDraft.amountText = "5"
        expect(continueStore.saveAndPrepareNext(continueDraft) == nil && continueStore.entries.count == 2, "second transaction saves independently")
        let editedDraft = continueStore.makeDraft(kind: .expense, editing: continueStore.entries[0].id)
        expect(continueStore.saveAndPrepareNext(editedDraft) == nil && continueStore.entries.count == 2 && editedDraft.editingEntryID == nil, "edit save and continue updates once and opens a new draft")
        let continueFailure = try fixture("continue-save-failure", LedgerDocument.starter())
        let continueFailureURL = root.appendingPathComponent("continue-save-failure.json")
        let failureDraft = continueFailure.makeDraft(kind: .expense)
        failureDraft.amountText = "7.50"
        failureDraft.note = "保留输入"
        try FileManager.default.removeItem(at: continueFailureURL)
        try FileManager.default.createDirectory(at: continueFailureURL, withIntermediateDirectories: false)
        expect(continueFailure.saveAndPrepareNext(failureDraft) != nil && continueFailure.entries.isEmpty && failureDraft.amountText == "7.50" && failureDraft.note == "保留输入", "save failure keeps draft and rolls back transaction")
        var categoryGuardDoc = LedgerDocument.starter()
        let categoryGuardBook = categoryGuardDoc.books[0].id
        let categoryGuardAccount = categoryGuardDoc.accounts[0].id
        let archivedParent = LedgerCategory(bookID: categoryGuardBook, name: "旧上级", kind: .expense, isArchived: true)
        let archivedChild = LedgerCategory(bookID: categoryGuardBook, name: "旧子项", kind: .expense, parentID: archivedParent.id)
        let historyEntry = LedgerEntry(date: Date(), kind: .expense, amountMinor: 100, accountID: categoryGuardAccount, category: archivedChild.name, note: "", bookID: categoryGuardBook, categoryID: archivedChild.id)
        categoryGuardDoc.categories += [archivedParent, archivedChild]
        categoryGuardDoc.entries = [historyEntry]
        let categoryGuardStore = try fixture("archived-category-guard", categoryGuardDoc)
        let newArchivedDraft = categoryGuardStore.makeDraft(kind: .expense)
        newArchivedDraft.amountText = "1"
        newArchivedDraft.category = archivedChild.name
        expect(categoryGuardStore.save(newArchivedDraft) != nil && categoryGuardStore.entries.count == 1, "new entry cannot reuse a child of an archived category")
        let oldArchivedDraft = categoryGuardStore.makeDraft(kind: .expense, editing: historyEntry.id)
        oldArchivedDraft.note = "保留历史分类"
        expect(categoryGuardStore.save(oldArchivedDraft) == nil && categoryGuardStore.entries.first?.categoryID == archivedChild.id, "editing history retains its archived category")
        var nativeBatchDoc = LedgerDocument.starter()
        let nativeBook = nativeBatchDoc.books[0].id, nativeAccount = nativeBatchDoc.accounts[0].id
        let nativeExpenseA = LedgerEntry(date: Date(), kind: .expense, amountMinor: 100, accountID: nativeAccount, category: "餐饮", note: "独立A", bookID: nativeBook)
        let nativeExpenseB = LedgerEntry(date: Date(), kind: .expense, amountMinor: 200, accountID: nativeAccount, category: "餐饮", note: "独立B", bookID: nativeBook)
        let nativeIncome = LedgerEntry(date: Date(), kind: .income, amountMinor: 500, accountID: nativeAccount, category: "其他", note: "保留", bookID: nativeBook)
        let nativeTagA = LedgerTag(bookID: nativeBook, name: "批量多选A"), nativeTagB = LedgerTag(bookID: nativeBook, name: "批量多选B")
        nativeBatchDoc.entries = [nativeExpenseA, nativeExpenseB, nativeIncome];nativeBatchDoc.tags = [nativeTagA, nativeTagB]
        let nativeBatch = try fixture("native-batch", nativeBatchDoc), nativeIDs: Set<UUID> = [nativeExpenseA.id, nativeExpenseB.id]
        let nativeBalance = nativeBatch.balanceMinor(for: nativeAccount)
        expect(nativeBatch.batchUpdateTags(entryIDs: nativeIDs, tagIDs: [nativeTagA.id, nativeTagB.id], adding: true) == nil, "multi tag batch atomic save")
        expect(nativeBatch.entries.filter { nativeIDs.contains($0.id) }.allSatisfy { Set($0.tagIDs) == [nativeTagA.id, nativeTagB.id] }, "all selected tags assigned")
        expect(nativeBatch.batchUpdateTags(entryIDs: nativeIDs, tagIDs: [nativeTagA.id, UUID()], adding: false) != nil, "mixed invalid tags rejected before mutation")
        expect(nativeBatch.entries.filter { nativeIDs.contains($0.id) }.allSatisfy { $0.tagIDs.count == 2 }, "invalid tag batch has no partial removal")
        expect(nativeBatch.batchUpdateTags(entryIDs: nativeIDs, tagIDs: [nativeTagA.id], adding: false) == nil, "multi tag removal")
        expect(nativeBatch.batchUpdateTags(entryIDs: [], tagIDs: [nativeTagA.id], adding: true) != nil, "empty multi tag batch rejected")
        expect(nativeBatch.batchMarkRecords(entryIDs: [nativeExpenseA.id, nativeIncome.id], excludeIncomeExpense: true, excludeBudget: true, pendingReimbursement: true) != nil, "mixed claim marking fails atomically")
        expect(!nativeBatch.entries.first { $0.id == nativeExpenseA.id }!.excludeFromBudget, "failed flags preserve expense")
        expect(nativeBatch.batchMarkRecords(entryIDs: nativeIDs, excludeIncomeExpense: false, excludeBudget: true, pendingReimbursement: true) == nil, "mark expense budget and pending claim together")
        expect(nativeBatch.entries.filter { nativeIDs.contains($0.id) }.allSatisfy { $0.excludeFromBudget && !$0.excludeFromIncomeExpense && $0.isReimbursable && $0.reimbursementStatus == .pending }, "unselected flags preserved and claim state valid")
        expect(nativeBatch.balanceMinor(for: nativeAccount) == nativeBalance, "metadata batch preserves cash")
        let nativeDisk = LedgerStore(fileURL: root.appendingPathComponent("native-batch.json"))
        expect(nativeDisk.entries.filter { nativeIDs.contains($0.id) }.allSatisfy { $0.isReimbursable && $0.tagIDs == [nativeTagB.id] }, "batch metadata survives restart")
        let nativeDiskBefore = try Data(contentsOf: root.appendingPathComponent("native-batch.json"))
        expect(nativeBatch.batchDeleteRecords(entryIDs: [nativeExpenseA.id, UUID()]) != nil, "mixed missing deletion rejected")
        expect((try? Data(contentsOf: root.appendingPathComponent("native-batch.json"))) == nativeDiskBefore, "invalid deletion byte exact")
        expect(nativeBatch.batchDeleteRecords(entryIDs: nativeIDs) == nil, "batch deletion commits selected ordinary rows")
        expect(nativeBatch.entries.map(\.id) == [nativeIncome.id] && nativeBatch.balanceMinor(for: nativeAccount) == nativeBalance + 300, "batch deletion preserves unselected row and reverses correct cash")
        expect(nativeBatch.batchDeleteRecords(entryIDs: []) != nil, "empty deletion rejected")
        let nativeFail = try fixture("native-batch-failure", nativeBatchDoc)
        let nativeFailURL = root.appendingPathComponent("native-batch-failure.json")
        try FileManager.default.removeItem(at: nativeFailURL);try FileManager.default.createDirectory(at: nativeFailURL, withIntermediateDirectories: false)
        expect(nativeFail.batchDeleteRecords(entryIDs: nativeIDs) != nil && nativeFail.entries.count == 3, "failed batch deletion rolls back all rows")
        expect(nativeFail.batchUpdateTags(entryIDs: nativeIDs, tagIDs: [nativeTagA.id], adding: true) != nil && nativeFail.entries.allSatisfy { $0.tagIDs.isEmpty }, "failed multi tag persist rolls back all tags")
        expect(nativeFail.batchMarkRecords(entryIDs: nativeIDs, excludeIncomeExpense: true, excludeBudget: true, pendingReimbursement: true) != nil && nativeFail.entries.allSatisfy { !$0.isReimbursable && !$0.excludeFromBudget }, "failed compound flag persist rolls back all fields")
        var protectedNativeDoc = nativeBatchDoc
        var protectedNativeReceipt = nativeIncome
        protectedNativeReceipt.id = UUID();protectedNativeReceipt.reimbursementAllocations = [nativeExpenseA.id.uuidString: 100, nativeExpenseB.id.uuidString: 200]
        protectedNativeDoc.entries.append(protectedNativeReceipt)
        let protectedNative = try fixture("native-batch-related", protectedNativeDoc)
        expect(protectedNative.batchDeleteRecords(entryIDs: [nativeExpenseA.id]) != nil && protectedNative.entries.count == 4, "allocation-linked source blocks batch deletion")
        expect(protectedNative.batchDeleteRecords(entryIDs: [protectedNativeReceipt.id]) != nil && protectedNative.entries.count == 4, "allocation receipt blocks batch deletion")
        expect(protectedNative.batchUpdateNotes(entryIDs: [nativeExpenseB.id], note: "不可部分修改") != nil && protectedNative.entries.first { $0.id == nativeExpenseB.id }!.note == "独立B", "allocation-linked source blocks every metadata batch")
        print("PASS: \(checks) isolated checks")
    }
}
