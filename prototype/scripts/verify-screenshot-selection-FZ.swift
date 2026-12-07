import Foundation

@MainActor
@main
struct VerifyScreenshotSelectionFZ {
    private static var checks = 0

    static func main() throws {
        let root = FileManager.default.temporaryDirectory
            .resolvingSymlinksInPath().standardizedFileURL
            .appendingPathComponent("ApolloCostScreenshotSelectionFZ-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let fixture = try makeLedger(at: root.appendingPathComponent("ledger.json"))
        let fileBefore = try Data(contentsOf: fixture.fileURL)
        let defaults = MemoryPreferences(values: [
            "ApolloCost.activeBookID": fixture.bookA.uuidString,
            "ApolloCost.showsHiddenAccountsAndBills": false
        ])
        let store = LedgerStore(fileURL: fixture.fileURL, preferences: defaults)
        let activeBookBefore = store.activeBookID
        let preferenceValuesBefore = defaults.stringSnapshot
        let preferenceWriteCountBefore = defaults.writeCount

        expect(store.activeBookID == fixture.bookA, "fixture store opens on Book A")
        expect(store.selectableAccounts(in: fixture.bookA).map(\.id) == [fixture.ownA, fixture.shared],
               "Book A choices include its selectable account and shared account only")
        expect(store.selectableAccounts(in: fixture.bookB).map(\.id) == [fixture.ownB, fixture.shared, fixture.foreignB],
               "Book B choices include its own accounts and the shared account without switching active book")
        expect(store.selectableAccounts(in: fixture.bookA, selectedID: fixture.hiddenA).map(\.id)
                == [fixture.ownA, fixture.shared, fixture.hiddenA],
               "selected hidden account is retained under the existing selector exception")
        expect(store.selectableAccounts(in: fixture.bookA, selectedID: fixture.nonSelectableA).map(\.id)
                == [fixture.ownA, fixture.shared, fixture.nonSelectableA],
               "selected record-disabled account is retained under the existing selector exception")
        expect(!store.selectableAccounts(in: fixture.bookA, selectedID: fixture.archivedA).contains { $0.id == fixture.archivedA },
               "archived account is never selectable, even when selected")
        expect(store.selectableAccounts(in: fixture.archivedBook).isEmpty,
               "archived book has no selectable accounts")
        expect(store.selectableAccounts(in: UUID()).isEmpty,
               "unknown book has no selectable accounts")
        expect(store.selectableAccounts(in: nil).isEmpty,
               "missing book context has no selectable accounts")

        expect(store.balanceMinor(for: fixture.ownA, in: fixture.bookA) == 1_200,
               "Book A own-account balance includes its ledger posting")
        expect(store.balanceMinor(for: fixture.ownA, in: fixture.bookA)
                == store.balanceMinor(for: fixture.ownA),
               "active own-account balance matches the existing balance method")
        expect(store.balanceMinor(for: fixture.ownB, in: fixture.bookB) == 2_300,
               "nonactive Book B own-account balance includes only Book B postings")
        expect(store.balanceMinor(for: fixture.shared, in: fixture.bookB) == 3_800,
               "shared-account balance uses the existing whole-document posting scope")
        expect(store.balanceMinor(for: fixture.shared, in: fixture.bookA)
                == store.balanceMinor(for: fixture.shared),
               "active shared-account balance matches the existing balance method")
        expect(store.balanceMinor(for: fixture.foreignB, in: fixture.bookB) == 250,
               "foreign balance adjustment uses the selected account currency outside the active book")
        expect(store.balanceMinor(for: fixture.ownA, in: fixture.bookB) == nil,
               "private account cannot be queried from a different book")
        expect(store.balanceMinor(for: fixture.archivedA, in: fixture.bookA) == nil,
               "archived account has no screenshot balance")
        expect(store.balanceMinor(for: fixture.ownA, in: fixture.archivedBook) == nil,
               "archived book has no screenshot balance")
        expect(store.balanceMinor(for: fixture.ownA, in: nil) == nil,
               "missing book context has no screenshot balance")

        let visibleDefaults = MemoryPreferences(values: [
            "ApolloCost.activeBookID": fixture.bookA.uuidString,
            "ApolloCost.showsHiddenAccountsAndBills": true
        ])
        let visibleStore = LedgerStore(fileURL: fixture.fileURL, preferences: visibleDefaults)
        expect(visibleStore.selectableAccounts(in: fixture.bookA).map(\.id)
                == [fixture.ownA, fixture.shared, fixture.hiddenA],
               "show-hidden setting reveals hidden accounts but still excludes record-disabled accounts")
        expect(visibleDefaults.writeCount == 0, "display-only helpers do not write preferences")

        expect(store.activeBookID == activeBookBefore, "cross-book helper calls do not switch activeBookID")
        expect(defaults.stringSnapshot == preferenceValuesBefore && defaults.writeCount == preferenceWriteCountBefore,
               "display-only helpers do not modify preference values")
        try expect(try Data(contentsOf: fixture.fileURL) == fileBefore,
                   "display-only helpers do not write the ledger file")

        print("PASS: \(checks) isolated screenshot selection checks")
    }

    private struct Fixture {
        let fileURL: URL
        let bookA: UUID
        let bookB: UUID
        let archivedBook: UUID
        let ownA: UUID
        let ownB: UUID
        let shared: UUID
        let hiddenA: UUID
        let archivedA: UUID
        let nonSelectableA: UUID
        let foreignB: UUID
    }

    private static func makeLedger(at fileURL: URL) throws -> Fixture {
        var document = LedgerDocument.starter()
        let bookA = document.books[0].id
        let bookB = UUID(uuidString: "F2000000-0000-4000-8000-000000000002")!
        let archivedBook = UUID(uuidString: "F3000000-0000-4000-8000-000000000003")!
        document.books.append(LedgerBook(id: bookB, name: "测试账本 B", sortOrder: 1))
        document.books.append(LedgerBook(id: archivedBook, name: "归档账本", isArchived: true, sortOrder: 2))
        document.categories += LedgerDocument.defaultCategories(bookID: bookB)

        let ownA = UUID(uuidString: "A1000000-0000-4000-8000-000000000001")!
        let ownB = UUID(uuidString: "B2000000-0000-4000-8000-000000000002")!
        let shared = UUID(uuidString: "C3000000-0000-4000-8000-000000000003")!
        let hiddenA = UUID(uuidString: "D4000000-0000-4000-8000-000000000004")!
        let archivedA = UUID(uuidString: "E5000000-0000-4000-8000-000000000005")!
        let nonSelectableA = UUID(uuidString: "F6000000-0000-4000-8000-000000000006")!
        let foreignB = UUID(uuidString: "A7000000-0000-4000-8000-000000000007")!
        let openingDate = Date(timeIntervalSince1970: 1_600_000_000)

        var sharedAccount = LedgerAccount(id: shared, name: "共享", openingBalanceMinor: 3_000,
            bookID: bookA, kind: .cash, openingBalanceDate: openingDate, sortOrder: 1)
        sharedAccount.sharedAcrossBooks = true
        let hiddenAccount = LedgerAccount(id: hiddenA, name: "隐藏", openingBalanceMinor: 0,
            bookID: bookA, kind: .cash, openingBalanceDate: openingDate, isHidden: true, sortOrder: 2)
        let archivedAccount = LedgerAccount(id: archivedA, name: "已归档", openingBalanceMinor: 0,
            bookID: bookA, kind: .cash, openingBalanceDate: openingDate, isArchived: true, sortOrder: 3)
        var nonSelectableAccount = LedgerAccount(id: nonSelectableA, name: "不可新记", openingBalanceMinor: 0,
            bookID: bookA, kind: .cash, openingBalanceDate: openingDate, sortOrder: 4)
        nonSelectableAccount.selectableForRecords = false
        var foreignAccount = LedgerAccount(id: foreignB, name: "外币账户", openingBalanceMinor: 100,
            bookID: bookB, kind: .cash, currencyCode: "USD", openingBalanceDate: openingDate, sortOrder: 2)
        foreignAccount.assetValuationRate = "7.00000000"

        document.accounts = [
            LedgerAccount(id: ownA, name: "A 自有", openingBalanceMinor: 1_000,
                bookID: bookA, kind: .cash, openingBalanceDate: openingDate, sortOrder: 0),
            sharedAccount,
            hiddenAccount,
            archivedAccount,
            nonSelectableAccount,
            LedgerAccount(id: ownB, name: "B 自有", openingBalanceMinor: 2_000,
                bookID: bookB, kind: .cash, openingBalanceDate: openingDate, sortOrder: 0),
            foreignAccount
        ]

        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let incomeA = document.categories.first { $0.bookID == bookA && $0.kind == .income }!
        let incomeB = document.categories.first { $0.bookID == bookB && $0.kind == .income }!
        document.entries = [
            LedgerEntry(date: date, kind: .income, amountMinor: 200, accountID: ownA,
                category: incomeA.name, note: "A 入账", bookID: bookA, categoryID: incomeA.id),
            LedgerEntry(date: date, kind: .income, amountMinor: 500, accountID: shared,
                category: incomeA.name, note: "A 共享入账", bookID: bookA, categoryID: incomeA.id),
            LedgerEntry(date: date, kind: .income, amountMinor: 300, accountID: ownB,
                category: incomeB.name, note: "B 入账", bookID: bookB, categoryID: incomeB.id),
            LedgerEntry(date: date, kind: .income, amountMinor: 300, accountID: shared,
                category: incomeB.name, note: "B 共享入账", bookID: bookB, categoryID: incomeB.id),
            LedgerEntry(date: date, kind: .balanceAdjustment, amountMinor: 250, accountID: foreignB,
                category: EntryKind.balanceAdjustment.defaultCategory, note: "USD 余额调整",
                bookID: bookB, currencyCode: "USD")
        ]
        try LedgerPersistence(fileURL: fileURL).save(document)
        return Fixture(fileURL: fileURL, bookA: bookA, bookB: bookB, archivedBook: archivedBook,
            ownA: ownA, ownB: ownB, shared: shared, hiddenA: hiddenA, archivedA: archivedA,
            nonSelectableA: nonSelectableA, foreignB: foreignB)
    }

    private final class MemoryPreferences: LedgerPreferenceStorage {
        var values: [String: Any]
        private(set) var writeCount = 0
        var lastErrorMessage: String? { nil }

        init(values: [String: Any]) { self.values = values }

        func object(forKey key: String) -> Any? { values[key] }

        @discardableResult
        func apply(updates: [String: Any], removing: Set<String>) -> Bool {
            writeCount += 1
            for (key, value) in updates { values[key] = value }
            for key in removing { values.removeValue(forKey: key) }
            return true
        }

        var stringSnapshot: [String: String] {
            values.mapValues { String(describing: $0) }
        }
    }

    private static func expect(_ condition: @autoclosure () throws -> Bool,
                               _ message: String) rethrows {
        checks += 1
        guard try condition() else {
            fputs("FAIL: \(message)\n", stderr)
            exit(1)
        }
    }
}
