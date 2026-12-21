import Foundation
import Testing
@testable import ApolloCostCore

@MainActor
@Suite("iOS 1.0 IA 重塑第 5 站（我的工作台概览、P02 权益说明只读边界与去重设置偏好回环）")
struct IOSStation5SettingsAndP02Tests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("IOSStation5-\(UUID().uuidString)")
    private var ledgerURL: URL { root.appendingPathComponent("ledger.json") }
    private func cleanup() { try? FileManager.default.removeItem(at: root) }

    @Test func p02MembershipOverviewRespectsFreeBoundaryAndNoPaywall() {
        let overview = LedgerMembershipOverview.v1Preview
        #expect(overview.isPurchaseEnabled == false)
        #expect(overview.blocksCoreAccounting == false)

        #expect(!overview.freeBenefits.isEmpty)
        #expect(!overview.proPlannedBenefits.isEmpty)
        let allIDs = (overview.freeBenefits + overview.proPlannedBenefits).map(\.id)
        #expect(Set(allIDs).count == allIDs.count)

        for item in overview.freeBenefits + overview.proPlannedBenefits {
            #expect(!item.chineseTitle.isEmpty)
            #expect(!item.englishTitle.isEmpty)
            #expect(!item.chineseDetail.isEmpty)
            #expect(!item.englishDetail.isEmpty)
            #expect(!item.systemImage.isEmpty)
        }

        #expect(overview.guaranteesChinese.count == overview.guaranteesEnglish.count)
        #expect(overview.guaranteesChinese.contains { $0.contains("Excel") && $0.contains("v3") })
        #expect(overview.guaranteesChinese.contains { $0.contains("绝不写入账本") || $0.contains("删档") })
    }

    @Test func settingsWorkbenchSummaryCountsActiveBooksAccountsAndEntries() throws {
        defer { cleanup() }

        let now = Date(timeIntervalSince1970: 1_786_000_000)
        let mainBook = LedgerBook(name: "日常主账本", isArchived: false)
        let travelBook = LedgerBook(name: "旅行账本", isArchived: false)
        let oldBook = LedgerBook(name: "旧账本", isArchived: true)

        let cash = LedgerAccount(name: "现金", openingBalanceMinor: 10_000, bookID: mainBook.id, kind: .cash)
        let card = LedgerAccount(name: "储蓄卡", openingBalanceMinor: 50_000, bookID: mainBook.id, kind: .bank)
        let hidden = LedgerAccount(name: "备用卡", openingBalanceMinor: 20_000, bookID: mainBook.id, kind: .bank, isHidden: true)
        let archived = LedgerAccount(name: "注销卡", openingBalanceMinor: 0, bookID: mainBook.id, kind: .bank, isArchived: true)

        let e1 = LedgerEntry(date: now, kind: .expense, amountMinor: 1_000, accountID: cash.id, category: "餐饮", note: "早餐", bookID: mainBook.id)
        let e2 = LedgerEntry(date: now.addingTimeInterval(60), kind: .expense, amountMinor: 2_000, accountID: card.id, category: "交通", note: "地铁", bookID: mainBook.id)
        let e3 = LedgerEntry(date: now.addingTimeInterval(120), kind: .income, amountMinor: 5_000, accountID: card.id, category: "工资", note: "补贴", bookID: mainBook.id)

        let store = try LedgerStartup.openLocalStore(at: ledgerURL) {
            LedgerDocument(
                books: [mainBook, travelBook, oldBook],
                accounts: [cash, card, hidden, archived],
                categories: [],
                tags: [],
                entries: [e1, e2, e3]
            )
        }
        store.setShowsHiddenAccountsAndBills(false)

        let defaultSummary = LedgerSettingsWorkbenchSummary.make(from: store, isViewingRestoredCopy: false)
        #expect(defaultSummary.activeBookName == "日常主账本")
        #expect(defaultSummary.activeBookCount == 2)
        #expect(defaultSummary.activeAccountCount == 2)
        #expect(defaultSummary.activeBookEntryCount == 3)
        #expect(defaultSummary.isViewingRestoredCopy == false)

        store.setShowsHiddenAccountsAndBills(true)
        let withHidden = LedgerSettingsWorkbenchSummary.make(from: store, isViewingRestoredCopy: true)
        #expect(withHidden.activeAccountCount == 3)
        #expect(withHidden.isViewingRestoredCopy == true)
    }

    @Test func station5UnifiedSettingsPreferencesRoundTripInV3Backup() throws {
        defer { cleanup() }

        let book = LedgerBook(name: "第5站偏好回环账本")
        let cash = LedgerAccount(name: "现金", openingBalanceMinor: 10_000, bookID: book.id, kind: .cash)
        let store = try LedgerStartup.openLocalStore(at: ledgerURL) {
            LedgerDocument(books: [book], accounts: [cash], categories: [], tags: [], entries: [])
        }

        #expect(store.updateRecordPreferences {
            $0.uses24HourTime = false
            $0.showsHomePendingReimbursement = true
            $0.showsRefundReceipts = false
            $0.showsReimbursementReceipts = false
            $0.pendingReimbursementAllDates = true
        } == nil)

        let reopened = try LedgerStartup.openLocalStore(at: ledgerURL)
        #expect(reopened.recordPreferencesSnapshot.uses24HourTime == false)
        #expect(reopened.recordPreferencesSnapshot.showsHomePendingReimbursement == true)
        #expect(reopened.recordPreferencesSnapshot.showsRefundReceipts == false)
        #expect(reopened.recordPreferencesSnapshot.showsReimbursementReceipts == false)
        #expect(reopened.recordPreferencesSnapshot.pendingReimbursementAllDates == true)

        let backupURL = root.appendingPathComponent("station5-backup.json")
        let restoredDir = root.appendingPathComponent("restored")
        #expect(store.exportBackup(to: backupURL) == nil)
        let prepared = try LedgerBackupRestore.prepare(backupURL)
        try LedgerBackupRestore.restoreCopy(prepared, to: restoredDir)
        let restoredStore = try LedgerStartup.openLocalStore(at: restoredDir.appendingPathComponent("ledger.json"))
        #expect(restoredStore.recordPreferencesSnapshot.uses24HourTime == false)
        #expect(restoredStore.recordPreferencesSnapshot.showsHomePendingReimbursement == true)
        #expect(restoredStore.recordPreferencesSnapshot.showsRefundReceipts == false)
        #expect(restoredStore.recordPreferencesSnapshot.showsReimbursementReceipts == false)
        #expect(restoredStore.recordPreferencesSnapshot.pendingReimbursementAllDates == true)
    }

    @Test func homeSummaryDisplayCurrencyPreferenceValidationAndV3BackupRoundTrip() throws {
        defer { cleanup() }

        let book = LedgerBook(name: "首页币种偏好账本")
        let cash = LedgerAccount(name: "现金", openingBalanceMinor: 10_000, bookID: book.id, kind: .cash)
        let store = try LedgerStartup.openLocalStore(at: ledgerURL) {
            LedgerDocument(books: [book], accounts: [cash], categories: [], tags: [], entries: [])
        }

        #expect(store.recordPreferencesSnapshot.homeSummaryDisplayCurrencyCode == nil)
        #expect(store.updateRecordPreferences { $0.homeSummaryDisplayCurrencyCode = "JPY" } != nil)

        var invalidSnapshot = LedgerLocalPreferenceSnapshot()
        invalidSnapshot.recordPreferences.homeSummaryDisplayCurrencyCode = "JPY"
        #expect(throws: LedgerLocalPreferenceSnapshot.SnapshotError.self) {
            try invalidSnapshot.validate()
        }

        #expect(store.updateRecordPreferences { $0.homeSummaryDisplayCurrencyCode = "USD" } == nil)
        let reopened = try LedgerStartup.openLocalStore(at: ledgerURL)
        #expect(reopened.recordPreferencesSnapshot.homeSummaryDisplayCurrencyCode == "USD")

        let backupURL = root.appendingPathComponent("home-currency-backup.json")
        let restoredDir = root.appendingPathComponent("restored-currency")
        #expect(store.exportBackup(to: backupURL) == nil)
        let prepared = try LedgerBackupRestore.prepare(backupURL)
        try LedgerBackupRestore.restoreCopy(prepared, to: restoredDir)
        let restoredStore = try LedgerStartup.openLocalStore(at: restoredDir.appendingPathComponent("ledger.json"))
        #expect(restoredStore.recordPreferencesSnapshot.homeSummaryDisplayCurrencyCode == "USD")

        #expect(store.updateRecordPreferences { $0.homeSummaryDisplayCurrencyCode = "CNY" } == nil)
        let reopenedCNY = try LedgerStartup.openLocalStore(at: ledgerURL)
        #expect(reopenedCNY.recordPreferencesSnapshot.homeSummaryDisplayCurrencyCode == "CNY")
    }
}
