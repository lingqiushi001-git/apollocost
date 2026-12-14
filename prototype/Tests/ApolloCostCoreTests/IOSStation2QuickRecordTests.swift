import Foundation
import Testing
@testable import ApolloCostCore

@MainActor
@Suite("iOS 1.0 IA 重塑第 2 站（3 秒速记偏好、外币按需、组合配平与跨币预览）")
struct IOSStation2QuickRecordTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("IOSStation2-\(UUID().uuidString)")
    private var ledgerURL: URL { root.appendingPathComponent("ledger.json") }
    private func cleanup() { try? FileManager.default.removeItem(at: root) }

    @Test func inlineCategoriesDefaultAndExplicitOverride() throws {
        defer { cleanup() }

        let defaults = LedgerLocalPreferenceSnapshot.RecordValues()
        #expect(defaults.inlineCategories == false)
        #expect(defaults.iosInlineCategories == nil)
        #expect(LedgerIOSQuickRecordPolicy.usesInlineCategories(values: defaults) == true)

        var explicitSheet = defaults
        explicitSheet.iosInlineCategories = false
        #expect(LedgerIOSQuickRecordPolicy.usesInlineCategories(values: explicitSheet) == false)

        let book = LedgerBook(name: "速记测试账本")
        let cash = LedgerAccount(name: "现金", openingBalanceMinor: 50_000, bookID: book.id, kind: .cash)
        let store = try LedgerStartup.openLocalStore(at: ledgerURL) {
            LedgerDocument(books: [book], accounts: [cash], categories: [], tags: [], entries: [])
        }
        let saveError = store.updateRecordPreferences {
            $0.iosInlineCategories = false
            $0.inlineCategories = false
        }
        #expect(saveError == nil)

        let reopened = try LedgerStartup.openLocalStore(at: ledgerURL)
        #expect(reopened.recordPreferencesSnapshot.iosInlineCategories == false)
        #expect(LedgerIOSQuickRecordPolicy.usesInlineCategories(values: reopened.recordPreferencesSnapshot) == false)

        let backupURL = root.appendingPathComponent("station2-backup.json")
        let restoredDir = root.appendingPathComponent("restored")
        #expect(store.exportBackup(to: backupURL) == nil)
        let prepared = try LedgerBackupRestore.prepare(backupURL)
        try LedgerBackupRestore.restoreCopy(prepared, to: restoredDir)
        let restoredStore = try LedgerStartup.openLocalStore(at: restoredDir.appendingPathComponent("ledger.json"))
        #expect(restoredStore.recordPreferencesSnapshot.iosInlineCategories == false)
        #expect(LedgerIOSQuickRecordPolicy.usesInlineCategories(values: restoredStore.recordPreferencesSnapshot) == false)
    }

    @Test func foreignCurrencyVisibilityAndSelection() {
        var values = LedgerLocalPreferenceSnapshot.RecordValues()
        #expect(LedgerIOSQuickRecordPolicy.enabledForeignCurrencies(in: values).isEmpty)
        #expect(!LedgerIOSQuickRecordPolicy.showsCurrencyCapsule(values: values, currentCode: "CNY"))
        #expect(LedgerIOSQuickRecordPolicy.showsCurrencyCapsule(values: values, currentCode: "USD"))
        #expect(LedgerIOSQuickRecordPolicy.selectableCurrencyCodes(values: values, currentCode: "USD") == ["CNY", "USD"])

        values.enabledCurrencyCodes = ["CNY"]
        #expect(LedgerIOSQuickRecordPolicy.enabledForeignCurrencies(in: values).isEmpty)
        #expect(!LedgerIOSQuickRecordPolicy.showsCurrencyCapsule(values: values, currentCode: "CNY"))

        values.enabledCurrencyCodes = ["CNY", "GBP", "USD"]
        values.currencyListOrder = ["USD", "HKD", "GBP"]
        #expect(LedgerIOSQuickRecordPolicy.enabledForeignCurrencies(in: values) == ["USD", "GBP"])
        #expect(LedgerIOSQuickRecordPolicy.showsCurrencyCapsule(values: values, currentCode: "CNY"))
        #expect(LedgerIOSQuickRecordPolicy.selectableCurrencyCodes(values: values, currentCode: "CNY") == ["CNY", "USD", "GBP"])
        #expect(LedgerIOSQuickRecordPolicy.selectableCurrencyCodes(values: values, currentCode: "HKD") == ["CNY", "USD", "GBP", "HKD"])
    }

    @Test func splitBalanceSummaryAndRemainder() {
        let awaiting = LedgerIOSSplitBalanceSummary.evaluate(totalText: "", lineAmountTexts: ["", "0"])
        #expect(awaiting.totalMinor == nil)
        #expect(awaiting.allocatedMinor == 0)
        #expect(awaiting.status == .awaitingInput)

        let autoBackfill = LedgerIOSSplitBalanceSummary.evaluate(totalText: "", lineAmountTexts: ["60", "40"])
        #expect(autoBackfill.totalMinor == nil)
        #expect(autoBackfill.allocatedMinor == 10_000)
        #expect(autoBackfill.status == .autoBackfill(10_000))

        let remaining = LedgerIOSSplitBalanceSummary.evaluate(totalText: "100", lineAmountTexts: ["60", ""])
        #expect(remaining.totalMinor == 10_000)
        #expect(remaining.allocatedMinor == 6_000)
        #expect(remaining.status == .remaining(4_000))
        #expect(LedgerIOSSplitBalanceSummary.remainderForLine(at: 1, totalText: "100", lineAmountTexts: ["60", ""]) == 4_000)

        let balanced = LedgerIOSSplitBalanceSummary.evaluate(totalText: "100", lineAmountTexts: ["60", "40"])
        #expect(balanced.status == .balanced)

        let exceeded = LedgerIOSSplitBalanceSummary.evaluate(totalText: "100", lineAmountTexts: ["70", "50"])
        #expect(exceeded.status == .exceeded(2_000))
        #expect(LedgerIOSSplitBalanceSummary.remainderForLine(at: 0, totalText: "100", lineAmountTexts: ["70", "50"]) == 5_000)
        #expect(LedgerIOSSplitBalanceSummary.remainderForLine(at: 1, totalText: "100", lineAmountTexts: ["70", "50"]) == 3_000)
    }

    @Test func crossCurrencyTransferPreview() {
        let display = LedgerMoneyDisplayOptions()
        let rates: [String: String] = ["USD": "7.25", "HKD": "0.92", "GBP": "9.20"]

        let same = LedgerIOSQuickRecordPolicy.transferPreview(
            fromCurrency: "CNY",
            toCurrency: "CNY",
            draftCurrencyCode: nil,
            draftExchangeRate: nil,
            inputMinor: 10_000,
            cachedRate: { rates[$0] ?? "" },
            moneyDisplay: display
        )
        #expect(same == nil)

        let usdToCny = LedgerIOSQuickRecordPolicy.transferPreview(
            fromCurrency: "USD",
            toCurrency: "CNY",
            draftCurrencyCode: "USD",
            draftExchangeRate: "7.25",
            inputMinor: 10_000,
            cachedRate: { rates[$0] ?? "" },
            moneyDisplay: display
        )
        #expect(usdToCny?.isMissingRate == false)
        #expect(usdToCny?.summary == "1 USD = 7.25 CNY · 预计到账 ¥725.00")

        let cnyToUsd = LedgerIOSQuickRecordPolicy.transferPreview(
            fromCurrency: "CNY",
            toCurrency: "USD",
            draftCurrencyCode: "CNY",
            draftExchangeRate: nil,
            inputMinor: 72_500,
            cachedRate: { rates[$0] ?? "" },
            moneyDisplay: display
        )
        #expect(cnyToUsd?.isMissingRate == false)
        #expect(cnyToUsd?.summary.contains("1 USD = 7.25 CNY") == true)
        #expect(cnyToUsd?.summary.contains("$100.00") == true)

        let hkdToGbp = LedgerIOSQuickRecordPolicy.transferPreview(
            fromCurrency: "HKD",
            toCurrency: "GBP",
            draftCurrencyCode: "HKD",
            draftExchangeRate: "0.92",
            inputMinor: 100_000,
            cachedRate: { rates[$0] ?? "" },
            moneyDisplay: display
        )
        #expect(hkdToGbp?.isMissingRate == false)
        #expect(hkdToGbp?.summary.contains("GBP") == true)
        #expect(hkdToGbp?.summary.contains("£100.00") == true)

        let missing = LedgerIOSQuickRecordPolicy.transferPreview(
            fromCurrency: "USD",
            toCurrency: "CNY",
            draftCurrencyCode: "USD",
            draftExchangeRate: nil,
            inputMinor: 10_000,
            cachedRate: { _ in "" },
            moneyDisplay: display
        )
        #expect(missing?.isMissingRate == true)
    }

    @Test func pendingExpressionSettlesBeforeSplitPaymentAndZeroRule() {
        let cashID = UUID()
        let cardID = UUID()
        let cash = LedgerAccount(id: cashID, name: "现金", openingBalanceMinor: 100_000, kind: .cash)
        let card = LedgerAccount(id: cardID, name: "银行卡", openingBalanceMinor: 100_000, kind: .bank)
        let draft = EntryDraft(kind: .expense, accounts: [cash, card], defaultAccountID: cashID)

        draft.appendAmountKey("3")
        draft.appendAmountKey("0")
        #expect(draft.replicaOperationKey(.add, alternate: .add) == nil)
        draft.appendAmountKey("5")
        draft.appendAmountKey("0")

        #expect(draft.replicaShowsEquals == true)
        #expect(draft.previewAmountMinor() == 8_000)
        #expect(draft.finishAmountCalculation() == nil)
        #expect(draft.amountText == "80")
        #expect(draft.replicaShowsEquals == false)

        let twoDiscounts = [
            EntrySplitDraft(accountID: cashID, amountText: "30", discountText: "5"),
            EntrySplitDraft(accountID: cardID, amountText: "50", discountText: "5"),
        ]
        #expect(draft.applySplitPayment(twoDiscounts, total: 8_000) != nil)

        let validLines = [
            EntrySplitDraft(accountID: cashID, amountText: "30", discountText: "5"),
            EntrySplitDraft(accountID: cardID, amountText: "50", discountText: ""),
        ]
        #expect(draft.applySplitPayment(validLines, total: 8_000) == nil)
        #expect(draft.isSplitPayment == true)
        #expect(draft.discountText == "5")
        #expect(draft.discountAccountID == cashID)
    }
}
