import ApolloCostCore
import Combine
import Foundation

@MainActor
final class AppLedgerController: ObservableObject {
    let store: LedgerStore
    let ledgerURL: URL
    @Published var month = Date()
    private var changes: AnyCancellable?

    init(ledgerURL: URL) throws {
        self.ledgerURL = ledgerURL
        store = try LedgerStartup.openLocalStore(at: ledgerURL) {
            try SyntheticLedger.make(populated: true)
        }
        changes = store.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }

    func canWrite(bookID: UUID?) -> Bool {
        guard let book = store.activeBook else { return false }
        return store.storageUsable && !book.isArchived && book.id == bookID
    }

    func rate(_ code: String) -> String { store.cachedCurrencyRate(code) }

    func replaceWithDemo(populated: Bool) -> String? {
        do {
            if let error = store.replaceLocalLedger(with: try SyntheticLedger.make(populated: populated)) { return error }
            month = Date()
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}

/// All names, amounts and exchange rates here are synthetic. No source file is imported.
enum SyntheticLedger {
    static func make(populated: Bool, now: Date = Date(), calendar: Calendar = .current) throws -> LedgerDocument {
        let book = LedgerBook(name: populated ? "日常演示账本" : "日常账本", colorHex: "#158073",
                              monthlyBudgetMinor: populated ? 450_000 : nil)
        guard let categories = ReferenceBookPresets.categories(index: 0, bookID: book.id) else {
            throw NSError(domain: "ApolloCost.Demo", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法读取随应用提供的标准分类。"])
        }
        let cash = LedgerAccount(name: "现金钱包", openingBalanceMinor: populated ? 183_000 : 0,
                                 bookID: book.id, kind: .cash)
        guard populated else {
            return LedgerDocument(books: [book], accounts: [cash], categories: categories, tags: [], entries: [])
        }
        let bank = LedgerAccount(name: "日常储蓄", openingBalanceMinor: 829_000, bookID: book.id, kind: .bank, sortOrder: 1)
        func wallet(_ code: String, name: String, balance: Int64, rate: String, order: Int) -> LedgerAccount {
            var account = LedgerAccount(name: name, openingBalanceMinor: balance, bookID: book.id, kind: .cash, currencyCode: code, sortOrder: order)
            account.assetValuationRate = rate
            account.openingCurrencyCode = code
            return account
        }
        let usd = wallet("USD", name: "美元钱包", balance: 35_000, rate: "7.20", order: 2)
        let hkd = wallet("HKD", name: "港币钱包", balance: 9_000, rate: "0.92", order: 3)
        let gbp = wallet("GBP", name: "英镑钱包", balance: 8_000, rate: "9.10", order: 4)
        var entries: [LedgerEntry] = []
        func add(on date: Date, kind: EntryKind, minor: Int64, name: String, note: String,
                 account: LedgerAccount, original: Int64? = nil) throws {
            guard let category = categories.first(where: { $0.kind == kind && $0.name == name })
                    ?? categories.first(where: { $0.kind == kind }) else { throw CocoaError(.fileReadCorruptFile) }
            entries.append(LedgerEntry(date: date, kind: kind, amountMinor: minor, accountID: account.id,
                                       category: category.name, note: note, bookID: book.id, categoryID: category.id,
                                       currencyCode: account.currencyCode, exchangeRate: account.assetValuationRate,
                                       originalAmountMinor: original))
        }
        let monthStart = calendar.dateInterval(of: .month, for: now)?.start ?? now
        let bookshop = max(monthStart, calendar.date(byAdding: .day, value: -1, to: now) ?? now)
        let commute = max(monthStart, calendar.date(byAdding: .day, value: -3, to: now) ?? now)
        try add(on: now, kind: .expense, minor: 3_680, name: "三餐", note: "午餐", account: cash)
        try add(on: now, kind: .income, minor: 820_000, name: "工资", note: "月度薪资", account: bank)
        try add(on: bookshop, kind: .expense, minor: 7_128, name: "书籍", note: "外文书店", account: usd, original: 990)
        try add(on: commute, kind: .expense, minor: 600, name: "地铁", note: "通勤", account: cash)
        for month in 1...5 {
            let date = calendar.date(byAdding: .month, value: -month, to: now) ?? now
            try add(on: date, kind: .income, minor: 780_000, name: "工资", note: "月度薪资", account: bank)
            try add(on: date, kind: .expense, minor: 265_000 + Int64(month) * 2_500,
                    name: "房租", note: "月度房租", account: bank)
        }
        return LedgerDocument(schemaVersion: 11, books: [book], accounts: [cash, bank, usd, hkd, gbp],
                              categories: categories, tags: [], entries: entries)
    }
}
