import Foundation
import Testing
@testable import ApolloCostCore

@MainActor
@Suite("iOS P8 高频记账")
struct IOSP8EfficiencyTests {
    typealias Preferences = LedgerLocalPreferenceSnapshot
    typealias Rule = Preferences.MerchantMappingRule

    @Test func optionalRulesRoundTripAndValidation() throws {
        var values = Preferences.RecordValues()
        let legacy = try JSONEncoder().encode(values)
        #expect(!String(decoding: legacy, as: UTF8.self).contains("merchantMappingRules"))
        #expect(try JSONDecoder().decode(Preferences.RecordValues.self, from: legacy).merchantMappingRules == nil)
        let limit = String(repeating: "书", count: 40)
        let valid = Rule(keyword: " \(limit) ", kind: "income", accountName: limit)
        values.merchantMappingRules = (0..<128).map { Rule(keyword: "店\($0)", categoryName: "餐饮") }
        try Preferences.validate(values)
        values.merchantMappingRules = [valid]
        let data = try JSONEncoder().encode(values)
        #expect(try JSONDecoder().decode(Preferences.RecordValues.self, from: data) == values)
        let invalid: [Rule] = [
            .init(keyword: " ", categoryName: "餐饮"), .init(keyword: "书\t店", accountName: "储蓄"),
            .init(keyword: "\n店", accountName: "卡"), .init(keyword: "店", categoryName: " ", accountName: ""),
            .init(keyword: "店", kind: "transfer", accountName: "卡"), .init(keyword: limit + "店", accountName: "卡"),
            .init(keyword: "店", categoryName: "手\u{0001}机"), .init(keyword: "店", accountName: "卡\n"),
            .init(keyword: "店", categoryName: limit + "店"), .init(keyword: "店", accountName: limit + "卡")
        ]
        for rules in invalid.map({ [$0] }) + [Array(repeating: valid, count: 129)] {
            values.merchantMappingRules = rules
            #expect(throws: Preferences.SnapshotError.self) { try Preferences.validate(values) }
        }
    }

    let book = LedgerBook(name: "测试")
    var food: LedgerCategory { .init(bookID: book.id, name: "餐饮", kind: .expense) }
    var cash: LedgerAccount { .init(name: "现金钱包", openingBalanceMinor: 0, bookID: book.id) }

    @Test func mappingPriorityAndHistory() {
        let meal = food, wallet = cash
        let coffee = LedgerCategory(bookID: book.id, name: "咖啡", kind: .expense, parentID: meal.id)
        var original = LedgerEntry(date: Date(), kind: .expense, amountMinor: 100, accountID: wallet.id,
                                   category: meal.name, note: " 星星 ", bookID: book.id, categoryID: meal.id)
        let rules = [Rule(keyword: "星星", categoryName: meal.name),
                     Rule(keyword: "星星Cafe", categoryName: coffee.name, accountName: wallet.name),
                     Rule(keyword: "星星Cafe店", kind: "income", accountName: wallet.name)]
        func suggest(_ code: String, _ values: [Rule]) -> LedgerAutoMapper.Suggestion {
            LedgerAutoMapper.suggest(text: "星星CAFE店 20", kind: .expense, currencyCode: code,
                                     rules: values, historyEntries: [original], categories: [meal, coffee], accounts: [wallet])
        }
        let match = suggest("CNY", rules)
        #expect(match.matchedKeyword == "星星Cafe")
        #expect(match.category == coffee && match.account == wallet)
        #expect(suggest("USD", rules).account == nil)
        #expect(suggest("CNY", []).category == meal)
        #expect(suggest("CNY", []).account == wallet)
        #expect(suggest("USD", []).account == nil)
        original.recurringPlanID = UUID()
        #expect(suggest("CNY", []).category == nil)
        original.recurringPlanID = nil
        original.note = "星"
        #expect(suggest("CNY", []).account == nil)
    }

    private func withStore(_ test: (LedgerStore, LedgerAccount, LedgerCategory) throws -> Void) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let wallet = cash, category = food
        let bank = LedgerAccount(name: "储蓄", openingBalanceMinor: 0, bookID: book.id)
        let store = try LedgerStartup.openLocalStore(at: dir.appendingPathComponent("ledger.json")) {
            LedgerDocument(books: [book], accounts: [wallet, bank], categories: [category], tags: [], entries: [])
        }
        try test(store, wallet, category)
    }

    @Test func duplicatesAreIndependentAndUnsaved() throws {
        try withStore { store, wallet, category in
            let tag = LedgerTag(bookID: book.id, name: "保留")
            var archived = LedgerTag(bookID: book.id, name: "旧")
            archived.isArchived = true
            store.tags = [tag, archived]
            let now = Date()
            for kind in [EntryKind.expense, .income, .transfer] {
                var entry = LedgerEntry(date: now.addingTimeInterval(-86400), kind: kind, amountMinor: 700,
                                        category: category.name, note: "商户", bookID: book.id, tagIDs: [tag.id, archived.id])
                if kind == .transfer {
                    entry.fromAccountID = wallet.id
                    entry.toAccountID = store.accounts.first { $0.id != wallet.id }?.id
                } else { entry.accountID = wallet.id }
                if kind == .expense {
                    entry.categoryID = category.id
                    entry.isReimbursable = true
                    entry.reimbursementStatus = .completed
                    entry.reimbursementAmountMinor = 700
                    entry.excludeFromBudget = true
                    entry.excludeFromIncomeExpense = true
                    entry.attachmentPaths = ["old.jpg"]
                    entry.location = .init(latitude: "30", longitude: "120")
                }
                store.entries = [entry]
                let copy = try #require(store.makeDuplicateDraft(from: entry, usesCurrentTime: true, now: now).draft)
                #expect(copy.editingEntryID == nil && copy.editedEntrySnapshot == nil)
                #expect(copy.imageSelection == nil && copy.editingAttachmentPaths.isEmpty)
                #expect(copy.kind == kind && copy.amountText == Money.inputString(700))
                #expect(copy.note == entry.note && copy.tagIDs == [tag.id])
                #expect(copy.accountID == entry.accountID && copy.fromAccountID == entry.fromAccountID && copy.toAccountID == entry.toAccountID)
                #expect(copy.date == now && copy.selectedCategoryID == entry.categoryID)
                #expect(copy.isReimbursable == (kind == .expense))
                #expect(copy.excludeFromBudget == entry.excludeFromBudget && copy.excludeFromIncomeExpense == entry.excludeFromIncomeExpense)
                #expect(store.makeDuplicateDraft(from: entry, usesCurrentTime: false).draft?.date == entry.date)
                #expect(store.entries == [entry])
            }
        }
    }

    @Test func foreignAndIneligibleSources() throws {
        try withStore { store, _, category in
            let entry = LedgerEntry(date: Date(), kind: .expense, amountMinor: 6930, category: category.name,
                                    note: "买书", bookID: book.id, currencyCode: "USD", exchangeRate: "7", originalAmountMinor: 990)
            store.entries = [entry]
            let copy = try #require(store.makeDuplicateDraft(from: entry, usesCurrentTime: true).draft)
            #expect(copy.currencyCode == "USD" && copy.exchangeRate == "7" && copy.amountText == Money.inputString(990))
            store.entries = []
            #expect(store.makeDuplicateDraft(from: entry, usesCurrentTime: true).draft == nil)
            let disallowed: [(inout LedgerEntry) -> Void] = [
                { $0.installmentPlanID = UUID() }, { $0.recurringOccurrenceID = UUID() },
                { $0.kind = .refund }, { $0.kind = .balanceAdjustment }, { $0.relatedLoanAccountID = UUID() },
                { $0.kind = .income; $0.sourceExpenseID = UUID() }, { $0.reimbursementAdjustmentReceiptID = UUID() },
                { $0.splitGroupID = UUID(); $0.splitLineIndex = 1 }, { $0.bookID = UUID() }
            ]
            for modify in disallowed {
                var source = entry
                modify(&source)
                store.entries = [source]
                let result = store.makeDuplicateDraft(from: source, usesCurrentTime: false)
                #expect(result.draft == nil && result.unavailableReason != nil)
            }
        }
    }

    @Test func reviewAndCopyAreReadOnlyUntilConfirmed() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("ledger.json")
        let store = try LedgerStartup.openLocalStore(at: url)
        let wallet = try #require(store.selectableAccounts().first)
        let child = try #require(store.ordinaryEntryCategories.first { $0.kind == .expense && $0.parentID != nil })
        let rule = Rule(keyword: "合成商品", categoryName: child.name, accountName: wallet.name)
        let baseline = try Data(contentsOf: url)
        try #require(store.updateRecordPreferences { $0.merchantMappingRules = [rule] } == nil)
        let file = """
        交易时间,交易类型,交易对方,商品,收/支,金额,支付方式,状态,交易单号,商户单号,备注
        2026-11-15 12:00:00,商户消费,合成店,合成商品,支出,¥12.34,现金,支付成功,1234567890123456789012346901,/,午饭
        """
        let preview = await store.reviewImport(data: Data(file.utf8), fileName: "wechat.csv", isWechat: true)
        let row = try #require(preview.rows.first)
        #expect(row.note == "合成店")
        #expect(row.merchantMappingText == "合成店 合成商品 午饭")
        #expect(try Data(contentsOf: url) == baseline)

        let draft = store.makeDraft(kind: .expense, defaultAccountID: wallet.id)
        draft.selectCategory(child)
        draft.amountText = "12.34"
        draft.note = row.note
        try #require(store.save(draft) == nil)
        let original = try #require(store.entries.first)
        let beforeCopy = try Data(contentsOf: url)
        let copy = try #require(store.makeDuplicateDraft(from: original, usesCurrentTime: false).draft)
        #expect(try Data(contentsOf: url) == beforeCopy)
        #expect(store.entries.count == 1)
        copy.note = "确认后的新账单"
        try #require(store.save(copy) == nil)
        let reopened = try LedgerStartup.openLocalStore(at: url)
        #expect(reopened.recordPreferencesSnapshot.merchantMappingRules == [rule])
        #expect(reopened.entries.count == 2)
        #expect(reopened.entries.first { $0.id == original.id }?.note == "合成店")
        #expect(reopened.entries.first { $0.id != original.id }?.note == copy.note)
    }

    @Test func loanPrincipalAndRepaymentCannotBeReused() throws {
        try withStore { store, wallet, _ in
            let loan = LedgerAccount(name: "借款", openingBalanceMinor: 0, bookID: book.id, kind: .loan)
            store.storedDocument.accounts.append(loan)
            for (from, to) in [(loan.id, wallet.id), (wallet.id, loan.id)] {
                let source = LedgerEntry(date: Date(), kind: .transfer, amountMinor: 500,
                    fromAccountID: from, toAccountID: to, category: "账户互转", note: "", bookID: book.id)
                store.entries = [source]
                #expect(!store.canDuplicate(source))
                #expect(store.makeDuplicateDraft(from: source, usesCurrentTime: true).draft == nil)
            }
        }
    }

    @Test func screenshotAcceptsOrdinaryChildWithoutPosting() throws {
        try withStore { store, wallet, meal in
            let child = LedgerCategory(bookID: book.id, name: "早餐", kind: .expense, parentID: meal.id)
            store.categories.append(child)
            let row = try store.prepareScreenshotRow(.manual(imageHash: String(repeating: "a", count: 64)),
                bookID: book.id, accountID: wallet.id, categoryID: child.id, kind: .expense, currency: "CNY",
                amountText: "10", dateText: "2026年12月10日 08:20:00", rateText: "")
            #expect(row.entry.categoryID == child.id)
            #expect(store.entries.isEmpty)
        }
    }
}
