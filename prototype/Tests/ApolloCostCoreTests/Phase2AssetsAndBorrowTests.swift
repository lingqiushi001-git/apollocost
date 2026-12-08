import Foundation
import Testing
@testable import ApolloCostCore

@MainActor
@Suite("Phase 2B 资产、账期与借贷")
struct Phase2AssetsAndBorrowTests {
    private let allOwners = LedgerAssetOwnerOptions(isMultiBookEnabled: true)
    private let currentOwner = LedgerAssetOwnerOptions(isMultiBookEnabled: true, ownerSelectionEnabled: true)

    /// Each case owns its ledger, attachment directory, preference file and ordering sidecar.
    private func withLedger(_ document: LedgerDocument,
                            _ perform: (LedgerStore, URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("asset-test-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("ledger.json")
        let store = try LedgerStartup.openLocalStore(at: url) { document }
        store.selectBook(try #require(document.books.first?.id))
        try perform(store, url)
    }

    private func document(_ books: [LedgerBook], _ accounts: [LedgerAccount], entries: [LedgerEntry] = []) -> LedgerDocument {
        LedgerDocument(schemaVersion: 11, books: books, accounts: accounts,
                       categories: books.flatMap { LedgerDocument.defaultCategories(bookID: $0.id) }, tags: [], entries: entries)
    }

    @Test func groupsPersistAndRecordOrderIsIndependent() throws {
        let book = LedgerBook(name: "合成资产")
        let cash = LedgerAccount(name: "现金", openingBalanceMinor: 100, bookID: book.id)
        let card = LedgerAccount(name: "储蓄", openingBalanceMinor: 200, bookID: book.id, kind: .bank, sortOrder: 1)
        try withLedger(document([book], [cash, card])) { s, url in
            try #require(s.saveManagedAssetGroup(name: "出差", in: book.id) == nil)
            let group = try #require(s.assetGroups.first)
            try #require(s.assignManagedAssetGroup(accountID: cash.id, groupID: group.id, in: book.id) == nil)
            try #require(s.saveManagedAssetGroup(id: group.id, name: "备用金", in: book.id) == nil)
            #expect(s.assetGroupName(for: group.id.uuidString) == "备用金")
            let keys = s.managedAssetGroupKeys(options: allOwners)
            #expect(Set(keys) == Set(LedgerAccountType.groups + [group.id.uuidString]))
            let order = Array(keys.reversed())
            try #require(s.reorderManagedAssetGroups(order, in: book.id) == nil)
            #expect(FileManager.default.fileExists(atPath: url.deletingPathExtension().appendingPathExtension("asset-groups.json").path))
            #expect(s.reorderRecordAccounts([cash.id, cash.id], in: book.id) != nil)
            try #require(s.reorderRecordAccounts([card.id, cash.id], in: book.id) == nil)
            let reopened = try LedgerStartup.openLocalStore(at: url)
            #expect(reopened.recordAccounts(in: book.id).map(\.id) == [card.id, cash.id])
            #expect(reopened.managedAssetGroupKeys(options: allOwners) == order)
            #expect(reopened.assetDisplayAccounts(options: allOwners).map(\.id) == [cash.id, card.id])
            try #require(reopened.resetRecordAccountOrder(in: book.id) == nil)
            #expect(reopened.recordAccounts(in: book.id).map(\.id) == [cash.id, card.id])
            try #require(reopened.deleteManagedAssetGroup(group.id, in: book.id) == nil)
            let restored = try #require(reopened.accounts.first { $0.id == cash.id })
            #expect(restored.assetGroupID == nil && reopened.assetGroupKey(for: restored) == "资金账户")
            #expect(reopened.managedAssetGroupKeys(options: allOwners) == order.filter { $0 != group.id.uuidString })
            #expect(reopened.assetDisplayTotals(options: allOwners)?.net == 300)
        }
    }

    @Test func orderingMoreThan512GroupsSurvivesReopenAndShrinking() throws {
        let first = LedgerBook(name: "大分组")
        let second = LedgerBook(name: "独立顺序")
        var seed = document([first, second], [])
        let custom = (1...507).map { LedgerAssetGroup(name: "自定义分组" + String($0), sortOrder: $0) }
        seed.assetGroups = custom
        try withLedger(seed) { store, url in
            let original = store.managedAssetGroupKeys(options: allOwners)
            #expect(original.count == 513)
            let reversed = Array(original.reversed())
            try #require(store.reorderManagedAssetGroups(reversed, in: first.id) == nil)
            let reopened = try LedgerStartup.openLocalStore(at: url)
            #expect(reopened.managedAssetGroupKeys(options: allOwners) == reversed)
            reopened.selectBook(second.id)
            #expect(reopened.managedAssetGroupKeys(options: allOwners) == original)
            reopened.selectBook(first.id)
            try #require(reopened.deleteManagedAssetGroup(custom[0].id, in: first.id) == nil)
            let reduced = original.filter { $0 != custom[0].id.uuidString }
            try #require(reopened.reorderManagedAssetGroups(reduced, in: first.id) == nil)
            let final = try LedgerStartup.openLocalStore(at: url)
            #expect(final.managedAssetGroupKeys(options: allOwners) == reduced)
        }
    }

    @Test func ownerVisibilityAndGlobalWriteAuditIncludeHiddenForeignMembers() throws {
        let first = LedgerBook(name: "甲")
        let second = LedgerBook(name: "乙")
        let local = LedgerAccount(name: "甲的钱包", openingBalanceMinor: 100, bookID: first.id)
        var shared = LedgerAccount(name: "共用", openingBalanceMinor: 200, bookID: second.id, sortOrder: 1)
        shared.sharedAcrossBooks = true
        shared.visibleInAllBooks = true
        let foreign = LedgerAccount(name: "乙的钱包", openingBalanceMinor: 400, bookID: second.id, isHidden: true)
        try withLedger(document([first, second], [local, shared, foreign])) { s, _ in
            s.selectBook(second.id)
            try #require(s.saveAssetGroup(name: "两本共用") == nil)
            let group = try #require(s.assetGroups.first)
            try #require(s.assignAssetGroup(accountID: foreign.id, groupID: group.id) == nil)
            s.setAccountArchived(foreign.id, archived: true)
            s.selectBook(first.id)
            #expect(s.assetDisplayTotals(options: allOwners)?.net == 700)
            #expect(s.assetDisplayTotals(options: currentOwner)?.net == 300)
            #expect(s.assetDisplayAccounts(options: currentOwner, includesArchived: true, showsHidden: true).map(\.id) == [local.id, shared.id])
            #expect(!s.canManageAssetGroup(group.id.uuidString, in: first.id))
            #expect(s.assetGroupReorderingError(in: first.id) != nil)
            #expect(s.reorderManagedAssetGroups(s.managedAssetGroupKeys(options: currentOwner), in: first.id) != nil)
            #expect(s.deleteManagedAssetGroup(group.id, in: first.id) != nil)
            #expect(s.saveManagedAssetGroup(id: group.id, name: "不可改", in: first.id) != nil)
            #expect(s.assignManagedAssetGroup(accountID: local.id, groupID: group.id, in: first.id) != nil)
            #expect(s.resetRecordAccountOrder(in: second.id) != nil)
            #expect(s.reorderRecordAccounts([foreign.id], in: second.id) != nil)
            #expect(s.assetDisplayAccount(id: foreign.id, options: allOwners)?.assetGroupID == group.id)
        }
    }

    @Test func explicitCustomBankAndCreditAccountCreation() throws {
        let b = LedgerBook(name: "开户")
        try withLedger(document([b], [])) { s, url in
            #expect(LedgerAccountKind.allCases.count == 9 && LedgerAccountType.all.count >= 80)
            @MainActor func open(_ code: String, bank: String, custom: Bool) -> String? {
                s.createReplicaAccount(name: "月末联名卡", note: "测试", typeID: "信用卡", balanceText: "50", currencyCode: code,
                    ownerBookID: b.id, includesInAssets: true, selectableForRecords: true, bankName: bank,
                    creditLimitText: "1000", billingDay: 31, dueAfterDays: 10, billingIncludesSameDay: true, allowsCustomBank: custom)
            }
            let name = "测试专用合作银行"
            #expect(open("CNY", bank: name, custom: false) != nil)
            #expect(open("USD", bank: name, custom: true) != nil)
            #expect(open("CNY", bank: "../银行", custom: true) != nil)
            try #require(open("CNY", bank: name, custom: true) == nil)
            let account = try #require(try LedgerStartup.openLocalStore(at: url).accounts.first)
            #expect(account.bankName == name && account.openingBalanceMinor == -5000)
            #expect(account.creditLimitMinor == 100_000 && account.billingDay == 31 && account.billingIncludesSameDay == true)
            #expect(account.dueDay == nil && account.dueAfterDays == 10)
        }
    }

    @Test func statementMonthEndAndBothRepaymentSchedules() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        func date(_ month: Int, _ day: Int) throws -> Date {
            try #require(calendar.date(from: DateComponents(year: 2024, month: month, day: day)))
        }
        let clock = CreditBillingCalendar(calendar: calendar)
        var card = LedgerAccount(name: "月末卡", openingBalanceMinor: 0, kind: .credit)
        card.billingDay = 31
        card.dueDay = 12
        let month = try date(2, 1)
        let leapDay = try date(2, 29)
        let march = try date(3, 1)
        let interval = try #require(clock.interval(statementMonth: month, account: card))
        #expect(interval.start == (try date(1, 31)) && interval.end == leapDay)
        #expect(clock.statementMonth(containing: leapDay, account: card) == march)
        #expect(clock.nextDueDate(account: card, asOf: leapDay) == (try date(3, 12)))
        card.billingIncludesSameDay = true
        card.dueDay = nil
        card.dueAfterDays = 5
        let inclusive = try #require(clock.interval(statementMonth: month, account: card))
        #expect(inclusive.start == month && inclusive.end == march)
        #expect(clock.statementMonth(containing: leapDay, account: card) == month)
        #expect(clock.latestClosedStatement(account: card, asOf: march)?.month == month)
        #expect(clock.nextDueDate(account: card, asOf: leapDay) == (try date(3, 5)))
    }

    @Test func paysOnlyOutstandingClosedStatementAndRejectsRepeat() throws {
        let b = LedgerBook(name: "合成账期")
        let cash = LedgerAccount(name: "还款资金", openingBalanceMinor: 50_000, bookID: b.id)
        var card = LedgerAccount(name: "信用卡", openingBalanceMinor: 0, bookID: b.id, kind: .credit)
        card.billingDay = 31
        card.dueDay = 15
        card.creditLimitMinor = 100_000
        let now = Date()
        let close = try #require(CreditBillingCalendar().latestClosedStatement(account: card, asOf: now)).interval.end
        func charge(_ when: Date, _ minor: Int64) -> LedgerEntry {
            LedgerEntry(date: when, kind: .expense, amountMinor: minor, accountID: card.id,
                        category: "消费", note: "", bookID: b.id, createdAt: when, updatedAt: when)
        }
        let partial = LedgerEntry(date: close, kind: .transfer, amountMinor: 2_000,
                                  fromAccountID: cash.id, toAccountID: card.id, category: "还款", note: "", bookID: b.id)
        try withLedger(document([b], [cash, card], entries: [charge(close.addingTimeInterval(-1), 10_000), charge(close, 3_000), partial])) { s, url in
            #expect(s.creditStatementOutstandingMinor(for: card.id, asOf: now) == 8_000)
            #expect(s.creditUnbilledChargesMinor(for: card.id, asOf: now) == 3_000)
            #expect(s.repayCreditStatement(accountID: card.id, from: cash.id, expectedAmountMinor: 10_000, in: b.id) != nil)
            try #require(s.repayCreditStatement(accountID: card.id, from: cash.id, expectedAmountMinor: 8_000, in: b.id) == nil)
            #expect(s.repayCreditStatement(accountID: card.id, from: cash.id, expectedAmountMinor: 8_000, in: b.id) != nil)
            let reopened = try LedgerStartup.openLocalStore(at: url)
            #expect(reopened.entries.filter { $0.kind == .transfer }.count == 2)
            #expect(reopened.balanceMinor(for: cash.id) == 40_000)
            #expect(reopened.balanceMinor(for: card.id) == -3_000)
            #expect(reopened.estimatedCreditAvailableMinor(for: card.id) == 97_000)
            #expect(reopened.creditStatementOutstandingMinor(for: card.id, asOf: .now) == 0)
            #expect(reopened.creditUnbilledChargesMinor(for: card.id, asOf: .now) == 3_000)
        }
    }

    @Test func adjustmentOpeningVisibilityArchivingAndDeletion() throws {
        let b = LedgerBook(name: "合成账户生命周期")
        let wallet = LedgerAccount(name: "钱包", openingBalanceMinor: 1000, bookID: b.id)
        let empty = LedgerAccount(name: "空账户", openingBalanceMinor: 0, bookID: b.id)
        try withLedger(document([b], [wallet, empty])) { s, url in
            #expect(s.updateCreditOpeningRecord(wallet.id, debtText: "15") != nil)
            try #require(s.updateAccountOpeningRecord(wallet.id, amountText: "15") == nil)
            #expect(s.balanceMinor(for: wallet.id) == 1500)
            try #require(s.updateAccountOpeningRecord(wallet.id, deleting: true) == nil)
            #expect(s.balanceMinor(for: wallet.id) == 0 && s.accounts.first?.openingRecordDeleted == true)
            try #require(s.recordBalanceAdjustment(accountID: wallet.id, targetBalanceText: "20", note: "核对") == nil)
            try #require(s.recordBalanceAdjustment(accountID: wallet.id, targetBalanceText: "25", note: "计收入", countsAsIncomeExpense: true) == nil)
            try #require(s.recordBalanceAdjustment(accountID: wallet.id, targetBalanceText: "23", note: "计支出", countsAsIncomeExpense: true) == nil)
            let flows = s.incomeExpenseStatistics(from: .distantPast, to: .distantFuture)
            #expect(flows.income == 500 && flows.expense == 200)
            #expect(s.balanceMinor(for: wallet.id) == 2300)
            s.setAccountHidden(wallet.id, hidden: true)
            #expect(!s.assetDisplayAccounts(options: allOwners).contains { $0.id == wallet.id })
            s.setAccountHidden(wallet.id, hidden: false)
            try #require(s.updateManagedAccountArchive(wallet.id, in: b.id, archived: true, includesInAssets: true) == nil)
            #expect(s.assetDisplayTotals(options: allOwners)?.net == 2300 && !s.selectableAccounts().contains { $0.id == wallet.id })
            try #require(s.updateManagedAccountArchive(wallet.id, in: b.id, archived: true, includesInAssets: false) == nil)
            #expect(s.assetDisplayTotals(options: allOwners)?.net == 0)
            try #require(s.updateManagedAccountArchive(wallet.id, in: b.id, archived: false, includesInAssets: true) == nil)
            #expect(s.assetDisplayTotals(options: allOwners)?.net == 2300 && s.selectableAccounts().contains { $0.id == wallet.id })
            #expect(s.deleteAccountSafely(wallet.id, in: b.id, verificationCode: 2048, input: "2048") != nil)
            #expect(s.deleteAccountSafely(empty.id, in: b.id, verificationCode: 2048, input: " 2048") != nil)
            #expect(s.deleteAccountSafely(empty.id, in: b.id, verificationCode: 999, input: "999") != nil)
            #expect(s.deleteAccountSafely(empty.id, in: UUID(), verificationCode: 2048, input: "2048") != nil)
            try #require(s.deleteAccountSafely(empty.id, in: b.id, verificationCode: 2048, input: "2048") == nil)
            let reopened = try LedgerStartup.openLocalStore(at: url)
            #expect(reopened.accounts.map(\.id) == [wallet.id])
            #expect(reopened.balanceMinor(for: wallet.id) == 2300)
        }
    }

    @Test(arguments: ["借入", "借出"])
    func contractPrincipalInterestAndEvidence(_ type: String) throws {
        let b = LedgerBook(name: "合成合同")
        let cash = LedgerAccount(name: "结算户", openingBalanceMinor: 100_000, bookID: b.id)
        let origin = Date(timeIntervalSince1970: 1_740_000_000)
        let due = origin.addingTimeInterval(86_400 * 30)
        let borrowed = type == "借入"
        try withLedger(document([b], [cash])) { s, url in
            try #require(s.saveReplicaLoanAccount(name: type + "合同", note: "合成", typeID: type, amountText: "100",
                fundingAccountID: cash.id, date: origin, dueDate: due, currencyCode: "CNY", ownerBookID: b.id,
                includesInAssets: true, selectableForRecords: true) == nil)
            let contract = try #require(s.accounts.first { $0.kind == .loan })
            let initialEntry = try #require(s.replicaLoanOrigin(for: contract))
            try #require(s.saveReplicaLoanAccount(id: contract.id, name: "修订合同", note: "新条款", typeID: type, amountText: "120",
                fundingAccountID: cash.id, date: origin, dueDate: due, currencyCode: "CNY", ownerBookID: b.id,
                includesInAssets: true, selectableForRecords: true) == nil)
            #expect(s.replicaLoanOrigin(for: contract)?.id == initialEntry.id && s.entries.count == 1)
            let paymentDate = origin.addingTimeInterval(3600)
            let directory = url.deletingLastPathComponent()
            let pixel = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jh1sAAAAASUVORK5CYII="))
            let photos = try (1...4).map { index -> LedgerImageSelection in
                let file = directory.appendingPathComponent("合成凭证-\(index).png")
                try pixel.write(to: file)
                return .file(file)
            }
            @MainActor func pay(_ images: [LedgerImageSelection]) -> String? {
                s.saveReplicaLoanPayment(accountID: contract.id, principalText: "30", interestText: "2",
                    fundingAccountID: cash.id, date: paymentDate, note: "第一期", images: images)
            }
            #expect(pay(photos) != nil && s.entries.count == 1)
            try #require(pay(Array(photos.prefix(3))) == nil)
            let reopened = try LedgerStartup.openLocalStore(at: url)
            let interest = try #require(reopened.entries.first { $0.relatedLoanAccountID == contract.id })
            let principal = try #require(reopened.entries.first { $0.kind == .transfer && $0.id != initialEntry.id })
            #expect(principal.amountMinor == 3000 && principal.date == paymentDate && principal.note == "第一期")
            #expect(principal.fromAccountID == (borrowed ? cash.id : contract.id))
            #expect(principal.toAccountID == (borrowed ? contract.id : cash.id))
            #expect(principal.attachmentPaths.count == 3 && principal.attachmentPaths.allSatisfy {
                FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path)
            })
            #expect(interest.kind == (borrowed ? EntryKind.expense : .income))
            #expect(interest.amountMinor == 200 && interest.accountID == cash.id && interest.note == "第一期")
            #expect(reopened.balanceMinor(for: cash.id) == (borrowed ? 108_800 : 91_200))
            #expect(reopened.borrowContractSummary(typeID: type, options: allOwners).amountMinor == 9000)
            #expect(reopened.borrowContractSummary(typeID: type, options: allOwners, asOf: paymentDate).amountMinor == 12_000)
            reopened.setAccountHidden(contract.id, hidden: true)
            let incomplete = reopened.borrowContractSummary(typeID: type, options: allOwners)
            #expect(incomplete.amountMinor == nil && incomplete.unavailableReason?.contains("隐藏") == true)
            reopened.setAccountHidden(contract.id, hidden: false)
            try #require(reopened.updateManagedAccountArchive(contract.id, in: b.id, archived: true, includesInAssets: true) == nil)
            #expect(reopened.borrowContractSummary(typeID: type, options: allOwners).amountMinor == 9000)
            #expect(reopened.saveReplicaLoanPayment(accountID: contract.id, principalText: "1", interestText: "",
                fundingAccountID: cash.id, date: paymentDate, note: "") != nil)
            try #require(reopened.updateManagedAccountArchive(contract.id, in: b.id, archived: true, includesInAssets: false) == nil)
            #expect(reopened.borrowContractSummary(typeID: type, options: allOwners).amountMinor == 0)
        }
    }

    @Test func combinedBorrowValuationOverflowIsUnavailable() throws {
        let a = LedgerBook(name: "估值甲")
        let b = LedgerBook(name: "估值乙")
        func contract(_ book: LedgerBook, _ amount: Int64) -> LedgerAccount {
            var value = LedgerAccount(name: book.name, openingBalanceMinor: amount, bookID: book.id, kind: .loan)
            value.typeIdentifier = "借出"
            return value
        }
        try withLedger(document([a, b], [contract(a, .max), contract(b, 1)])) { s, _ in
            let combined = s.borrowContractSummary(typeID: "借出", options: allOwners)
            #expect(combined.amountMinor == nil && combined.unavailableReason?.contains("范围") == true)
            #expect(s.assetDisplayTotals(options: allOwners) == nil)
            #expect(s.borrowContractSummary(typeID: "借出", options: currentOwner).amountMinor == .max)
        }
    }

    @Test func assetFeaturePreferenceIsCapturedForEachNewDraft() {
        let plain = LedgerAssetEntrySession(assetsEnabledAtOpening: false, isOrdinaryNew: true)
        let enabled = LedgerAssetEntrySession(assetsEnabledAtOpening: true, isOrdinaryNew: true)
        let existing = LedgerAssetEntrySession(assetsEnabledAtOpening: false, isOrdinaryNew: false)
        #expect(!LedgerAssetsUIPolicy.showsAssetsNavigation(assetsEnabled: false))
        #expect(LedgerAssetsUIPolicy.showsAssetsNavigation(assetsEnabled: nil))
        #expect(!plain.permitsKindChange(currentIsTransfer: false, requestsTransfer: true))
        #expect(enabled.showsTransferChoice(currentIsTransfer: false))
        #expect(existing.permitsKindChange(currentIsTransfer: true, requestsTransfer: true))
        #expect(!plain.keepsInitialKind(isTransfer: true))
    }

    @Test func cutoffExcludesMidnightPostingAndFutureTrendIntervals() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let now = try #require(calendar.date(from: DateComponents(year: 2024, month: 2, day: 28, hour: 10)))
        let cutoff = try #require(LedgerAssetsUIPolicy.currentDisplayCutoff(onlyThroughToday: true, now: now, calendar: calendar))
        let b = LedgerBook(name: "截止日")
        let wallet = LedgerAccount(name: "钱包", openingBalanceMinor: 1000, bookID: b.id)
        func expense(_ date: Date, _ amount: Int64) -> LedgerEntry {
            LedgerEntry(date: date, kind: .expense, amountMinor: amount, accountID: wallet.id, category: "消费",
                        note: "", bookID: b.id, createdAt: date, updatedAt: date)
        }
        let period = try #require(calendar.dateInterval(of: .month, for: now))
        let tomorrow = try #require(calendar.dateInterval(of: .day, for: cutoff))
        let unlimited = LedgerAssetsUIPolicy.currentDisplayCutoff(onlyThroughToday: false, now: now, calendar: calendar)
        #expect(unlimited == nil && LedgerAssetsUIPolicy.trendCutoff(for: tomorrow, displayCutoff: cutoff) == nil)
        #expect(LedgerAssetsUIPolicy.trendCutoff(for: period, displayCutoff: unlimited) == period.end)
        try withLedger(document([b], [wallet], entries: [expense(cutoff.addingTimeInterval(-1), 100), expense(cutoff, 200)])) { s, _ in
            let trend = LedgerAssetsUIPolicy.trendCutoff(for: period, displayCutoff: cutoff)
            #expect(s.assetDisplayTotals(options: allOwners, asOf: cutoff)?.net == 900)
            #expect(s.assetDisplayTotals(options: allOwners, asOf: trend)?.net == 900)
            #expect(s.assetDisplayTotals(options: allOwners, asOf: unlimited)?.net == 700)
        }
    }
}
