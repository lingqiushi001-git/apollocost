import Foundation
import Testing
@testable import ApolloCostCore

@MainActor
@Suite("iOS 统计布局与原币资产")
struct IOSStatisticsAndAssetTests {
    typealias Snapshot = LedgerLocalPreferenceSnapshot
    private let options = LedgerAssetOwnerOptions(isMultiBookEnabled: false)
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    @Test func optionalPreferencesRoundTrip() throws {
        let legacy = try JSONEncoder().encode(Snapshot.RecordValues())
        var values = try JSONDecoder().decode(Snapshot.RecordValues.self, from: legacy)
        #expect(values.hiddenStatisticsSections == nil)
        #expect(values.assetDisplayCurrencyCode == nil)
        #expect(values.convertsAssetsToDisplayCurrency == nil)
        #expect(values.showsAssetCardType == nil)
        #expect(values.showsAssetCardCurrency == nil)
        #expect(values.showsAssetCardNote == nil)

        values.hiddenStatisticsSections = LedgerStatisticsSection.defaultOrder
        values.assetDisplayCurrencyCode = "USD"
        values.convertsAssetsToDisplayCurrency = false
        values.showsAssetCardType = false
        values.showsAssetCardCurrency = false
        values.showsAssetCardNote = true
        try Snapshot.validate(values)
        let data = try JSONEncoder().encode(values)
        #expect(try JSONDecoder().decode(Snapshot.RecordValues.self, from: data) == values)
    }

    @Test func preferenceWhitelists() throws {
        var values = Snapshot.RecordValues()
        for invalid in [["categories", "categories"], ["unknown"]] {
            values.hiddenStatisticsSections = invalid
            #expect(throws: Snapshot.SnapshotError.self) { try Snapshot.validate(values) }
        }
        values.hiddenStatisticsSections = []
        for code in LedgerCurrency.codes {
            values.assetDisplayCurrencyCode = code
            try Snapshot.validate(values)
        }
        values.assetDisplayCurrencyCode = "XYZ"
        #expect(throws: Snapshot.SnapshotError.self) { try Snapshot.validate(values) }
    }

    private func store(_ accounts: [LedgerAccount], book: LedgerBook) throws -> LedgerStore {
        try LedgerStartup.openLocalStore(at: root.appendingPathComponent("ledger.json")) {
            LedgerDocument(books: [book], accounts: accounts, categories: [], tags: [], entries: [])
        }
    }

    @Test func nativeTotalsRespectScopeAndCutoff() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let book = LedgerBook(name: "范围")
        let cash = LedgerAccount(name: "现金", openingBalanceMinor: 500, bookID: book.id, isHidden: true)
        let debt = LedgerAccount(name: "旧卡", openingBalanceMinor: -800, bookID: book.id, kind: .credit,
                                 openingBalanceDate: Date(timeIntervalSince1970: 100), isArchived: true)
        var excluded = LedgerAccount(name: "不计入", openingBalanceMinor: 700, bookID: book.id)
        excluded.includesInAssets = false
        let ledger = try store([cash, debt, excluded], book: book)
        let before = ledger.searchDocument
        #expect(ledger.assetNativeTotalsByCurrency(options: options) == [
            LedgerAssetCurrencyTotals(currencyCode: "CNY", net: -300, assets: 500, liabilities: 800)
        ])
        let cutoff = Date(timeIntervalSince1970: 100)
        #expect(ledger.assetNativeTotalsByCurrency(options: options, asOf: cutoff)?.first?.net == 500)
        #expect(ledger.searchDocument.accounts == before.accounts)
        #expect(ledger.searchDocument.entries == before.entries)
    }

    @Test func nativeTotalsStayInCurrencyOrderWithoutConversion() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let book = LedgerBook(name: "原币")
        var hk = LedgerAccount(name: "港币", openingBalanceMinor: 10, bookID: book.id, currencyCode: "HKD")
        hk.assetValuationRate = "0.9"
        var usd = LedgerAccount(name: "美元", openingBalanceMinor: 200, bookID: book.id, currencyCode: "USD")
        usd.assetValuationRate = "7.2"
        var card = LedgerAccount(name: "美元卡", openingBalanceMinor: -50, bookID: book.id, kind: .bank, currencyCode: "USD")
        card.assetValuationRate = "7.3"
        let cash = LedgerAccount(name: "人民币", openingBalanceMinor: 70, bookID: book.id)
        let ledger = try store([hk, usd, card, cash], book: book)
        #expect(ledger.assetNativeTotalsByCurrency(options: options) == [
            LedgerAssetCurrencyTotals(currencyCode: "CNY", net: 70, assets: 70, liabilities: 0),
            LedgerAssetCurrencyTotals(currencyCode: "USD", net: 150, assets: 200, liabilities: 50),
            LedgerAssetCurrencyTotals(currencyCode: "HKD", net: 10, assets: 10, liabilities: 0)
        ])
    }

    @Test func nativeOverflowDoesNotReturnPartialTotals() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let book = LedgerBook(name: "溢出")
        let cash = LedgerAccount(name: "现金", openingBalanceMinor: 1, bookID: book.id)
        let ledger = try store([cash], book: book)
        // Inject extremes in memory only, bypassing the persistence guard for invalid totals.
        for (first, second) in [(Int64.max, Int64(1)), (-Int64.max, -1), (Int64.min, 0)] {
            ledger.accounts = [LedgerAccount(name: "甲", openingBalanceMinor: first, bookID: book.id),
                               LedgerAccount(name: "乙", openingBalanceMinor: second, bookID: book.id)]
            #expect(ledger.assetNativeTotalsByCurrency(options: options) == nil)
        }
    }
}
