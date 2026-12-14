import Foundation
import Testing
@testable import ApolloCostCore

@MainActor
@Suite("iOS 1.0 IA 重塑第 1 站（Core 偏好、热力日历、周期小票与 Markdown 导出）")
struct IOSStation1IARedesignTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("IOSStation1-\(UUID().uuidString)")
    private var ledgerURL: URL { root.appendingPathComponent("ledger.json") }
    private func cleanup() { try? FileManager.default.removeItem(at: root) }

    @Test func dockConfigurationDefaultsAndOverrides() throws {
        var values = LedgerLocalPreferenceSnapshot.RecordValues()
        let defaultConfig = LedgerIOSDockConfiguration.resolve(values: values, assetsEnabled: true)
        #expect(defaultConfig.orderedItems == LedgerIOSDockItem.defaultOrder)
        #expect(defaultConfig.visibleItems == Set(LedgerIOSDockItem.defaultVisible))
        #expect(defaultConfig.primaryBarItems == [.book, .trend, .asset, .settings])
        #expect(defaultConfig.overflowBarItems.isEmpty)
        #expect(!defaultConfig.showsLeadingAssistant)
        #expect(!defaultConfig.showsTrailingAssistant)
        #expect(!defaultConfig.showsRecordButtonInDock)

        let noAssets = LedgerIOSDockConfiguration.resolve(values: values, assetsEnabled: false)
        #expect(noAssets.primaryBarItems == [.book, .trend, .settings])
        #expect(!noAssets.visibleItems.contains(.asset))

        // Legacy toggles still feed default nil iosDockVisibleItems.
        values.savingsEnabled = true
        values.recordEntryInNavigation = true
        let withLegacy = LedgerIOSDockConfiguration.resolve(values: values, assetsEnabled: true)
        #expect(withLegacy.primaryBarItems == [.book, .trend, .asset, .settings])
        #expect(withLegacy.overflowBarItems == [.saving, .add])
        #expect(withLegacy.showsRecordButtonInDock)

        // Explicit visibility always retains required .book and .settings, and respects asset toggle.
        values.iosDockOrder = ["settings", "assistant", "add", "trend", "saving", "book"]
        values.iosDockVisibleItems = ["trend", "asset", "assistant"]
        values.iosDockAssistantPlacement = LedgerIOSDockAssistantPlacement.trailingFloating.rawValue
        let trailingAI = LedgerIOSDockConfiguration.resolve(values: values, assetsEnabled: true)
        #expect(trailingAI.orderedItems == [.settings, .assistant, .add, .trend, .saving, .book, .asset])
        #expect(trailingAI.visibleItems == [.book, .settings, .trend, .asset, .assistant])
        #expect(trailingAI.primaryBarItems == [.settings, .trend, .book, .asset])
        #expect(trailingAI.overflowBarItems.isEmpty)
        #expect(trailingAI.showsTrailingAssistant)
        #expect(!trailingAI.showsLeadingAssistant)

        values.iosDockAssistantPlacement = LedgerIOSDockAssistantPlacement.leadingFloating.rawValue
        let leadingAI = LedgerIOSDockConfiguration.resolve(values: values, assetsEnabled: false)
        #expect(leadingAI.showsLeadingAssistant)
        #expect(!leadingAI.showsTrailingAssistant)
        #expect(!leadingAI.visibleItems.contains(.asset))
        #expect(leadingAI.primaryBarItems == [.settings, .trend, .book])

        // Inline AI plus all 7 items triggers >5 overflow (first 4 primary, remaining overflow).
        values.iosDockVisibleItems = LedgerIOSDockItem.allCases.map(\.rawValue)
        values.iosDockAssistantPlacement = LedgerIOSDockAssistantPlacement.inline.rawValue
        let inlineAll = LedgerIOSDockConfiguration.resolve(values: values, assetsEnabled: true)
        #expect(!inlineAll.showsLeadingAssistant)
        #expect(!inlineAll.showsTrailingAssistant)
        #expect(inlineAll.primaryBarItems == [.settings, .assistant, .add, .trend])
        #expect(inlineAll.overflowBarItems == [.saving, .book, .asset])
    }

    @Test func preferenceValidationAndBackupRoundtrip() throws {
        defer { cleanup() }

        var badOrder = LedgerLocalPreferenceSnapshot.RecordValues()
        badOrder.iosDockOrder = ["book", "book"]
        #expect(throws: LedgerLocalPreferenceSnapshot.SnapshotError.self) {
            try LedgerLocalPreferenceSnapshot.validate(badOrder)
        }

        var badItem = LedgerLocalPreferenceSnapshot.RecordValues()
        badItem.iosDockVisibleItems = ["book", "unknown_tab"]
        #expect(throws: LedgerLocalPreferenceSnapshot.SnapshotError.self) {
            try LedgerLocalPreferenceSnapshot.validate(badItem)
        }

        var badPlacement = LedgerLocalPreferenceSnapshot.RecordValues()
        badPlacement.iosDockAssistantPlacement = "floating_center"
        #expect(throws: LedgerLocalPreferenceSnapshot.SnapshotError.self) {
            try LedgerLocalPreferenceSnapshot.validate(badPlacement)
        }

        var badMetric = LedgerLocalPreferenceSnapshot.RecordValues()
        badMetric.homeSummaryPrimaryMetric = "net_worth"
        #expect(throws: LedgerLocalPreferenceSnapshot.SnapshotError.self) {
            try LedgerLocalPreferenceSnapshot.validate(badMetric)
        }

        let book = LedgerBook(name: "主账本")
        let cash = LedgerAccount(name: "现金", openingBalanceMinor: 100_000, bookID: book.id, kind: .cash)
        let store = try LedgerStartup.openLocalStore(at: ledgerURL) {
            LedgerDocument(books: [book], accounts: [cash], categories: [], tags: [], entries: [])
        }
        let saveError = store.updateRecordPreferences {
            $0.iosDockOrder = ["book", "asset", "trend", "settings", "assistant", "saving", "add"]
            $0.iosDockVisibleItems = ["book", "asset", "trend", "settings", "assistant"]
            $0.iosDockAssistantPlacement = LedgerIOSDockAssistantPlacement.leadingFloating.rawValue
            $0.showsHomeCalendarHeatmap = false
            $0.homeSummaryPrimaryMetric = LedgerHomeSummaryMetric.balance.rawValue
            $0.showsHomePendingReimbursement = true
        }
        #expect(saveError == nil)

        let reopened = try LedgerStartup.openLocalStore(at: ledgerURL)
        let values = reopened.recordPreferencesSnapshot
        #expect(values.iosDockOrder == ["book", "asset", "trend", "settings", "assistant", "saving", "add"])
        #expect(values.iosDockVisibleItems == ["book", "asset", "trend", "settings", "assistant"])
        #expect(values.iosDockAssistantPlacement == "leadingFloating")
        #expect(values.showsHomeCalendarHeatmap == false)
        #expect(values.homeSummaryPrimaryMetric == "balance")
        #expect(values.showsHomePendingReimbursement == true)

        let backupURL = root.appendingPathComponent("station1-backup.json")
        let restoredDir = root.appendingPathComponent("restored")
        #expect(store.exportBackup(to: backupURL) == nil)
        let prepared = try LedgerBackupRestore.prepare(backupURL)
        #expect(prepared.preview.backupSchemaVersion == 3)
        try LedgerBackupRestore.restoreCopy(prepared, to: restoredDir)
        let restoredStore = try LedgerStartup.openLocalStore(at: restoredDir.appendingPathComponent("ledger.json"))
        #expect(restoredStore.recordPreferencesSnapshot.iosDockAssistantPlacement == "leadingFloating")
        #expect(restoredStore.recordPreferencesSnapshot.homeSummaryPrimaryMetric == "balance")
        #expect(restoredStore.recordPreferencesSnapshot.showsHomeCalendarHeatmap == false)
        #expect(restoredStore.recordPreferencesSnapshot.showsHomePendingReimbursement == true)
    }

    @Test func calendarCellDisplayThresholds() {
        let empty = LedgerCalendarCellDisplay(expenseMinor: 0, incomeMinor: 0, usesHeatmap: true, isSelected: false)
        #expect(empty.noFlow && empty.backgroundRole == .base && empty.alpha == 0)

        let selected = LedgerCalendarCellDisplay(expenseMinor: 500, incomeMinor: 0, usesHeatmap: true, isSelected: true)
        #expect(selected.backgroundRole == .theme && selected.alpha == 0.35)

        let lowExpense = LedgerCalendarCellDisplay(expenseMinor: 50_000, incomeMinor: 0, usesHeatmap: true, isSelected: false)
        #expect(lowExpense.backgroundRole == .expense && lowExpense.alpha == 0.15)

        let midIncome = LedgerCalendarCellDisplay(expenseMinor: 0, incomeMinor: 50_001, usesHeatmap: true, isSelected: false)
        #expect(midIncome.backgroundRole == .income && midIncome.alpha == 0.20)

        let highExpense = LedgerCalendarCellDisplay(expenseMinor: 100_001, incomeMinor: 0, usesHeatmap: true, isSelected: false)
        #expect(highExpense.backgroundRole == .expense && highExpense.alpha == 0.40)

        let outside = LedgerCalendarCellDisplay(expenseMinor: 200_000, incomeMinor: 0, usesHeatmap: true, isSelected: false, isOutsideMonth: true)
        #expect(outside.backgroundRole == .base && outside.alpha == 0)
    }

    @Test func receiptSummaryIntervalMatchesMonthTotals() throws {
        defer { cleanup() }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let day1 = calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 10))!
        let day2 = calendar.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 12))!
        let nextMonth = calendar.date(from: DateComponents(year: 2027, month: 1, day: 2, hour: 9))!

        let book = LedgerBook(name: "月报账本")
        let card = LedgerAccount(name: "招行卡", openingBalanceMinor: 500_000, bookID: book.id, kind: .bank)
        let food = LedgerCategory(bookID: book.id, name: "餐饮", kind: .expense)
        let salary = LedgerCategory(bookID: book.id, name: "工资", kind: .income)
        let entries = [
            LedgerEntry(date: day1, kind: .expense, amountMinor: 3_500, accountID: card.id, category: food.name, note: "午餐", bookID: book.id, categoryID: food.id),
            LedgerEntry(date: day2, kind: .expense, amountMinor: 6_500, accountID: card.id, category: food.name, note: "聚餐", bookID: book.id, categoryID: food.id),
            LedgerEntry(date: day2, kind: .income, amountMinor: 200_000, accountID: card.id, category: salary.name, note: "发薪", bookID: book.id, categoryID: salary.id),
            LedgerEntry(date: nextMonth, kind: .expense, amountMinor: 9_900, accountID: card.id, category: food.name, note: "跨月", bookID: book.id, categoryID: food.id),
        ]
        let store = try LedgerStartup.openLocalStore(at: ledgerURL) {
            LedgerDocument(books: [book], accounts: [card], categories: [food, salary], tags: [], entries: entries)
        }
        let monthInterval = try #require(calendar.dateInterval(of: .month, for: day1))
        let monthReceipt = store.receiptSummary(in: monthInterval, calendar: calendar)
        let totals = store.incomeExpenseStatistics(from: monthInterval.start, to: monthInterval.end, calendar: calendar)
        #expect(monthReceipt.expenseMinor == Decimal(totals.expense))
        #expect(monthReceipt.incomeMinor == Decimal(totals.income))
        #expect(monthReceipt.recordCount == 3)

        let day1Receipt = store.receiptSummary(for: day1, calendar: calendar)
        #expect(day1Receipt.expenseMinor == 3_500 && day1Receipt.incomeMinor == 0 && day1Receipt.recordCount == 1)
    }

    @Test func markdownShareFormatterEscapingAndZeroFormatting() {
        let bookID = UUID()
        let accountID = UUID()
        let categoryID = UUID()
        let tagID = UUID()
        let now = Date(timeIntervalSince1970: 1_770_000_000)

        let zeroEntry = LedgerEntry(
            date: now,
            kind: .expense,
            amountMinor: 0,
            accountID: accountID,
            category: "交通",
            note: "A|B\n多行备注",
            bookID: bookID,
            categoryID: categoryID,
            tagIDs: [tagID]
        )
        let periodMD = LedgerShareFormatter.markdownForPeriod(
            bookName: "日常账本",
            periodTitle: "2026年12月",
            currencyCode: "CNY",
            totals: (income: 0, expense: 0, balance: 0),
            entries: [zeroEntry],
            accountNames: [accountID: "现金|钱包"],
            categoryNames: [categoryID: "交通"],
            tagNames: [tagID: "标签|1"]
        )
        #expect(periodMD.contains("日常账本 · 2026年12月"))
        #expect(periodMD.contains("A\\|B 多行备注"))
        #expect(periodMD.contains("现金\\|钱包"))
        #expect(periodMD.contains("标签\\|1"))
        #expect(!periodMD.contains("-¥0.00"))

        let entryMD = LedgerShareFormatter.markdownForEntry(
            zeroEntry,
            bookName: "日常账本",
            accountSummary: "现金|钱包",
            categoryName: "交通",
            tagNames: ["通勤"],
            refundedMinor: 0
        )
        #expect(entryMD.contains("交通 · 单条记录"))
        #expect(entryMD.contains("A\\|B 多行备注"))
        #expect(!entryMD.contains("-¥0.00"))
    }
}
