import Foundation

@MainActor
@main
struct StartupPreferenceMigrationCheck {
    private static var checks = 0

    static func main() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.resolvingSymlinksInPath().standardizedFileURL
            .appendingPathComponent("ApolloCostStartupPreferenceMigration-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: root) }

        let sourceLedger = makeLedger(prefix: "Legacy", activeBook: 1)
        let sourcePreferencesSnapshot = makePreferences(activeBookID: sourceLedger.books[1].id,
            defaultAccountID: sourceLedger.document.accounts[1].id)
        let sourceFixture = try makeFixture(root: root, directoryName: "legacy-valid",
            basename: "legacy-primary", ledger: sourceLedger,
            preferences: sourcePreferencesSnapshot,
            includePreferences: true, marker: LedgerLocalPreferenceScope.markerData)
        let sourceBefore = try directorySnapshot(sourceFixture.directory)
        let targetDirectory = root.appendingPathComponent("installed-data", isDirectory: true)
        try manager.createDirectory(at: targetDirectory, withIntermediateDirectories: false)
        let targetLedgerURL = targetDirectory.appendingPathComponent("ledger.json")
        let sourceFallback = CountingFallback()

        let startup = LedgerStartup.prepare(legacySource: sourceFixture.ledgerURL,
            destination: targetLedgerURL, fallback: sourceFallback)
        expect(startup.migrationError == nil, "startup copies valid legacy data before selecting preferences")
        expect(startup.preferences.lastErrorMessage == nil &&
               startup.preferences.string(forKey: LedgerLocalPreferenceSnapshot.activeBookIDKey) == sourceFixture.ledger.books[1].id.uuidString,
               "startup returns the migrated file preference scope with its selected book")
        let relocatedPreferenceBytes = try Data(contentsOf: targetDirectory.appendingPathComponent("ledger.preferences.json"))
        let relocatedMarkerBytes = try Data(contentsOf: targetDirectory.appendingPathComponent("ledger.preferences-scope.json"))
        expect(relocatedPreferenceBytes == sourceFixture.preferenceBytes &&
               relocatedMarkerBytes == LedgerLocalPreferenceScope.markerData,
               "different source and destination basenames relocate preference and scope sidecars")
        expect(manager.fileExists(atPath: targetDirectory.appendingPathComponent("ledger.templates.json").path) &&
               manager.fileExists(atPath: targetDirectory.appendingPathComponent("ledger.filters.json").path) &&
               manager.fileExists(atPath: targetDirectory.appendingPathComponent("ledger.asset-groups.json").path) &&
               !manager.fileExists(atPath: targetDirectory.appendingPathComponent("legacy-primary.preferences.json").path),
               "migration writes destination-named sidecars without leaving source-basename aliases")
        let migratedPreferences = try LedgerFilePreferences(fileURL: targetDirectory.appendingPathComponent("ledger.preferences.json"))
        let migratedPreferenceSnapshot = try migratedPreferences.snapshot()
        expect(migratedPreferenceSnapshot == sourceFixture.preferenceSnapshot,
               "migrated typed preference bytes decode to the source snapshot")
        expect(migratedPreferenceSnapshot.overviewCycle == .year &&
               migratedPreferenceSnapshot.recordPreferences.largeKeyboard &&
               migratedPreferenceSnapshot.recordPreferences.expenseAccounts[sourceLedger.books[1].id.uuidString] == sourceLedger.document.accounts[1].id.uuidString,
               "startup keeps year view, large keyboard, and the selected book's default account")
        let migratedPreferenceBytes = try Data(contentsOf: targetDirectory.appendingPathComponent("ledger.preferences.json"))

        let openedStore = LedgerStore(fileURL: targetLedgerURL, preferences: startup.preferences,
            startupMigrationError: startup.migrationError)
        expect(openedStore.activeBookID == sourceFixture.ledger.books[1].id &&
               openedStore.books.map(\.id).contains(sourceFixture.ledger.books[1].id),
               "first store load honors the migrated active-book preference")
        expect(sourceFallback.readCount == 0 && sourceFallback.writeCount == 0,
               "valid migrated preferences prevent any fallback reads or writes")
        let preferenceBytesAfterStoreLoad = try Data(contentsOf: targetDirectory.appendingPathComponent("ledger.preferences.json"))
        expect(preferenceBytesAfterStoreLoad == migratedPreferenceBytes,
               "first store load does not rewrite already-valid migrated preferences")
        let sourceAfterMigration = try directorySnapshot(sourceFixture.directory)
        expect(sourceAfterMigration == sourceBefore,
               "successful startup migration leaves the legacy source byte-exact")

        try verifyExistingDestinationIsNoOp(root: root, source: sourceFixture)
        try verifyFailClosed(root: root, name: "bad-marker", includePreferences: true,
            marker: Data("invalid marker".utf8), conflict: false)
        try verifyFailClosed(root: root, name: "missing-preferences", includePreferences: false,
            marker: LedgerLocalPreferenceScope.markerData, conflict: false)
        try verifyFailClosed(root: root, name: "conflicting-sidecar", includePreferences: true,
            marker: LedgerLocalPreferenceScope.markerData, conflict: true)
        try verifyNilLegacyUsesExplicitFallback(root: root)

        print("PASS: \(checks) startup preference migration integration assertions")
    }

    private static func verifyExistingDestinationIsNoOp(root: URL, source: SourceFixture) throws {
        let manager = FileManager.default
        let targetDirectory = root.appendingPathComponent("existing-installed-data", isDirectory: true)
        try manager.createDirectory(at: targetDirectory, withIntermediateDirectories: false)
        let targetFixture = makeLedger(prefix: "Installed", activeBook: 0)
        let targetLedgerURL = targetDirectory.appendingPathComponent("ledger.json")
        try LedgerPersistence(fileURL: targetLedgerURL).save(targetFixture.document)
        let targetPreferencesSnapshot = makePreferences(activeBookID: targetFixture.books[0].id,
            defaultAccountID: targetFixture.document.accounts[0].id)
        let targetPreferencesURL = targetDirectory.appendingPathComponent("ledger.preferences.json")
        try targetPreferencesSnapshot.encoded().write(to: targetPreferencesURL, options: .atomic)
        try LedgerLocalPreferenceScope.markerData.write(
            to: LedgerLocalPreferenceScope.markerURL(for: targetLedgerURL), options: .atomic)
        let before = try directorySnapshot(targetDirectory)
        let sourceBefore = try directorySnapshot(source.directory)
        let fallback = CountingFallback()

        let startup = LedgerStartup.prepare(legacySource: source.ledgerURL,
            destination: targetLedgerURL, fallback: fallback)
        expect(startup.migrationError == nil &&
               startup.preferences.string(forKey: LedgerLocalPreferenceSnapshot.activeBookIDKey) == targetFixture.books[0].id.uuidString,
               "an existing installed ledger keeps its own preference scope")
        let store = LedgerStore(fileURL: targetLedgerURL, preferences: startup.preferences,
            startupMigrationError: startup.migrationError)
        expect(store.activeBookID == targetFixture.books[0].id && store.books.map(\.name).contains("Installed 1"),
               "startup does not replace an existing ledger with changed legacy data")
        let after = try directorySnapshot(targetDirectory)
        expect(after == before &&
               !manager.fileExists(atPath: targetDirectory.appendingPathComponent("ledger.templates.json").path),
               "existing destination is a complete no-op and does not merge source sidecars")
        let sourceAfter = try directorySnapshot(source.directory)
        expect(sourceAfter == sourceBefore && fallback.readCount == 0 && fallback.writeCount == 0,
               "existing-destination startup leaves source and unrelated fallback untouched")
    }

    private static func verifyFailClosed(root: URL, name: String, includePreferences: Bool,
                                         marker: Data, conflict: Bool) throws {
        let manager = FileManager.default
        let ledgerFixture = makeLedger(prefix: "Failure-\(name)", activeBook: 1)
        let source = try makeFixture(root: root, directoryName: "source-\(name)", basename: "old-ledger",
            ledger: ledgerFixture,
            preferences: makePreferences(activeBookID: ledgerFixture.books[1].id,
                defaultAccountID: ledgerFixture.document.accounts[1].id),
            includePreferences: includePreferences, marker: marker)
        let sourceBefore = try directorySnapshot(source.directory)
        let targetDirectory = root.appendingPathComponent("target-\(name)", isDirectory: true)
        try manager.createDirectory(at: targetDirectory, withIntermediateDirectories: false)
        if conflict {
            try Data("different destination template state".utf8)
                .write(to: targetDirectory.appendingPathComponent("ledger.templates.json"), options: .atomic)
        }
        let targetBefore = try directorySnapshot(targetDirectory)
        let targetLedgerURL = targetDirectory.appendingPathComponent("ledger.json")
        let fallback = CountingFallback()

        let startup = LedgerStartup.prepare(legacySource: source.ledgerURL,
            destination: targetLedgerURL, fallback: fallback)
        expect(startup.migrationError != nil && startup.preferences.lastErrorMessage != nil,
               "startup \(name) migration failure returns an error and unavailable preference storage")
        let store = LedgerStore(fileURL: targetLedgerURL, preferences: startup.preferences,
            startupMigrationError: startup.migrationError)
        let targetAfter = try directorySnapshot(targetDirectory)
        expect(!manager.fileExists(atPath: targetLedgerURL.path) && targetAfter == targetBefore,
               "startup \(name) failure neither seeds the ledger nor changes target files")
        let sourceAfter = try directorySnapshot(source.directory)
        expect(fallback.readCount == 0 && fallback.writeCount == 0 && sourceAfter == sourceBefore,
               "startup \(name) failure leaves the fallback and legacy source untouched")
        expect(store.activeBookID == nil,
               "startup \(name) failure does not open a seeded financial document")
    }

    private static func verifyNilLegacyUsesExplicitFallback(root: URL) throws {
        let manager = FileManager.default
        let targetDirectory = root.appendingPathComponent("nil-legacy-target", isDirectory: true)
        try manager.createDirectory(at: targetDirectory, withIntermediateDirectories: false)
        let destination = targetDirectory.appendingPathComponent("ledger.json")
        let fallback = CountingFallback()
        let startup = LedgerStartup.prepare(legacySource: nil, destination: destination, fallback: fallback)
        expect(startup.migrationError == nil && startup.preferences.lastErrorMessage == nil &&
               ObjectIdentifier(startup.preferences as AnyObject) == ObjectIdentifier(fallback),
               "a nil legacy source uses the explicitly supplied fallback")
        let store = LedgerStore(fileURL: destination, preferences: startup.preferences,
            startupMigrationError: startup.migrationError)
        expect(store.activeBookID != nil && manager.fileExists(atPath: destination.path) &&
               fallback.readCount > 0 && fallback.writeCount > 0,
               "an old data directory without scope sidecars can still seed through its explicit fallback")
    }

    private static func makeFixture(root: URL, directoryName: String, basename: String,
                                    ledger: LedgerFixture, preferences: LedgerLocalPreferenceSnapshot,
                                    includePreferences: Bool, marker: Data) throws -> SourceFixture {
        let manager = FileManager.default
        let directory = root.appendingPathComponent(directoryName, isDirectory: true)
        try manager.createDirectory(at: directory, withIntermediateDirectories: false)
        let ledgerURL = directory.appendingPathComponent(basename + ".json")
        try LedgerPersistence(fileURL: ledgerURL).save(ledger.document)
        let filterURL = directory.appendingPathComponent(basename + ".filters.json")
        try FilterPresetPersistence(fileURL: filterURL).save([])
        try LedgerBackupTemplateCodec.save([], to: directory.appendingPathComponent(basename + ".templates.json"))
        let groupOrder = LedgerBackupGroupOrderSnapshot(byBook: [:])
        let allowedGroups = Set(LedgerAccountType.groups + ["投资账户", "借贷账户"])
        try LedgerBackupGroupOrderCodec.encode(groupOrder, allowedDefaultGroupKeys: allowedGroups)
            .write(to: directory.appendingPathComponent(basename + ".asset-groups.json"), options: .atomic)
        let preferenceBytes = try preferences.encoded()
        if includePreferences {
            try preferenceBytes.write(to: directory.appendingPathComponent(basename + ".preferences.json"), options: .atomic)
        }
        try marker.write(to: directory.appendingPathComponent(basename + ".preferences-scope.json"), options: .atomic)
        return SourceFixture(directory: directory, ledgerURL: ledgerURL, ledger: ledger,
            preferenceSnapshot: preferences, preferenceBytes: preferenceBytes)
    }

    private static func makeLedger(prefix: String, activeBook: Int) -> LedgerFixture {
        let books = [
            LedgerBook(name: "\(prefix) 1", sortOrder: 0),
            LedgerBook(name: "\(prefix) 2", sortOrder: 1)
        ]
        let accounts = books.enumerated().map { index, book in
            LedgerAccount(name: "\(prefix) account \(index + 1)",
                openingBalanceMinor: Int64(10_000 + index * 1_000), bookID: book.id,
                kind: .cash, sortOrder: 0)
        }
        let categories = books.flatMap { LedgerDocument.defaultCategories(bookID: $0.id) }
        let selectedBookIndex = min(max(activeBook, 0), books.count - 1)
        let selectedBook = books[selectedBookIndex]
        let selectedAccount = accounts[selectedBookIndex]
        let category = categories.first { $0.bookID == selectedBook.id && $0.kind == .expense }!
        let entry = LedgerEntry(date: Date(timeIntervalSince1970: 1_700_000_000), kind: .expense,
            amountMinor: 1_234, accountID: selectedAccount.id, category: category.name,
            note: "isolated startup fixture", bookID: selectedBook.id, categoryID: category.id)
        var document = LedgerDocument(schemaVersion: LedgerDocument.currentSchemaVersion,
            books: books, accounts: accounts, categories: categories, tags: [], entries: [entry])
        document.assetGroups = []
        return LedgerFixture(document: document, books: books, entries: [entry])
    }

    private static func makePreferences(activeBookID: UUID, defaultAccountID: UUID? = nil) -> LedgerLocalPreferenceSnapshot {
        var recordPreferences = LedgerLocalPreferenceSnapshot.RecordValues(
            automaticRemarks: false, preciseTime: true, largeKeyboard: true,
            descendingNumbers: true, deletePosition: "键盘左下")
        if let defaultAccountID {
            recordPreferences.expenseAccounts[activeBookID.uuidString] = defaultAccountID.uuidString
        }
        return LedgerLocalPreferenceSnapshot(
            recordPreferences: recordPreferences,
            systemIconColors: ["转账": "#315A8A"],
            systemIconImages: [:],
            activeBookID: activeBookID,
            showsHiddenAccountsAndBills: true,
            overviewCycle: .year,
            searchHistory: ["startup fixture search"]
        )
    }

    private static func directorySnapshot(_ directory: URL) throws -> [String: Data] {
        let manager = FileManager.default
        let subpaths = try manager.subpathsOfDirectory(atPath: directory.path)
        var result: [String: Data] = [:]
        for subpath in subpaths.sorted() {
            let item = directory.appendingPathComponent(subpath)
            var info = stat()
            guard item.path.withCString({ lstat($0, &info) }) == 0 else { throw CocoaError(.fileReadNoSuchFile) }
            switch info.st_mode & mode_t(S_IFMT) {
            case mode_t(S_IFDIR): result[subpath + "/"] = Data()
            case mode_t(S_IFREG): result[subpath] = try Data(contentsOf: item)
            default: result[subpath] = Data("unsupported-type".utf8)
            }
        }
        return result
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ label: String) {
        checks += 1
        guard condition() else {
            fputs("FAIL: \(label)\n", stderr)
            exit(1)
        }
        print("PASS: \(label)")
    }
}

private struct LedgerFixture {
    let document: LedgerDocument
    let books: [LedgerBook]
    let entries: [LedgerEntry]
}

private struct SourceFixture {
    let directory: URL
    let ledgerURL: URL
    let ledger: LedgerFixture
    let preferenceSnapshot: LedgerLocalPreferenceSnapshot
    let preferenceBytes: Data
}

private final class CountingFallback: LedgerPreferenceStorage {
    private var values: [String: Any] = [:]
    private(set) var readCount = 0
    private(set) var writeCount = 0
    var lastErrorMessage: String?

    func object(forKey key: String) -> Any? {
        readCount += 1
        return values[key]
    }

    @discardableResult
    func apply(updates: [String: Any], removing: Set<String>) -> Bool {
        writeCount += 1
        for (key, value) in updates { values[key] = value }
        for key in removing { values.removeValue(forKey: key) }
        return true
    }
}
