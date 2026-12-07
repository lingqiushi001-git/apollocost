import CoreGraphics
import Foundation
import ImageIO

private enum BridgeCheckError: Error { case failed(String) }

private final class FailingPreferenceStorage: LedgerPreferenceStorage {
    let readableValues: [String: Any]
    private(set) var lastErrorMessage: String?
    private(set) var attempts = 0
    init(_ readableValues: [String: Any]) { self.readableValues = readableValues }
    func object(forKey key: String) -> Any? { readableValues[key] }
    func apply(updates: [String: Any], removing: Set<String>) -> Bool {
        attempts += 1
        if attempts <= 4 {
            fputs("TRACE: failing mock apply attempt=\(attempts), keys=\(updates.keys.sorted())\n", stderr)
        }
        lastErrorMessage = "独立桥接测试：保存失败"
        return false
    }
}

private final class CountingPreferenceStorage: LedgerPreferenceStorage {
    let local: LedgerFilePreferences
    private(set) var batches: [(updates: Set<String>, removing: Set<String>)] = []
    init(_ local: LedgerFilePreferences) { self.local = local }
    var lastErrorMessage: String? { local.lastErrorMessage }
    func object(forKey key: String) -> Any? { local.object(forKey: key) }
    func apply(updates: [String: Any], removing: Set<String>) -> Bool {
        batches.append((Set(updates.keys), removing))
        return local.apply(updates: updates, removing: removing)
    }
}

@main enum PreferenceUIBridgeChecks {
    @MainActor static func main() {
        fputs("STAGE: bridge executable entered\n", stderr)
        do {
            if CommandLine.arguments.dropFirst().first == "--search-retention" {
                try checkSearchRetention()
            } else if CommandLine.arguments.dropFirst().first == "--record-write-merge" {
                try checkConcurrentRecordWrites()
            } else {
                try run()
            }
        }
        catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
    }

    @MainActor private static func checkSearchRetention() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ApolloCostSearchRetention-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("ledger.json")
        let prefURL = root.appendingPathComponent("ledger.preferences.json")
        let seed = LedgerDocument.starter()
        let bookID = seed.books[0].id
        try LedgerPersistence(fileURL: path).save(seed)
        let originalLedger = try Data(contentsOf: path)
        let prefs = try LedgerFilePreferences(fileURL: prefURL)
        let first = RecordPreferences(defaults: prefs)
        let second = RecordPreferences(defaults: prefs)
        first.values.retainsSearchFilter = true
        let baseline = try Data(contentsOf: prefURL)
        func encoded(_ filter: LedgerSearchFilter) -> Data {
            ReplicaRetainedSearchFilter.encode(filter, in: seed, originBookID: bookID, showsHidden: false)!
        }
        func stored() throws -> Data? {
            try LedgerFilePreferences(fileURL: prefURL).snapshot().recordPreferences.retainedSearchFilter
        }
        var count = 0
        func check(_ condition: @autoclosure () throws -> Bool, _ title: String) throws {
            guard try condition() else { throw BridgeCheckError.failed(title) }
            count += 1
        }
        func save(_ filter: LedgerSearchFilter, using session: inout LedgerSearchRetentionSession,
                  preferences: RecordPreferences) -> (LedgerSearchRetentionSession.SaveAction, Bool) {
            preferences.reloadFromStorage()
            let data = encoded(filter)
            let action = session.prepareSave(data, stored: preferences.values.retainedSearchFilter)
            if action == .write {
                preferences.values.retainedSearchFilter = data
                guard preferences.values.retainedSearchFilter == data else { return (action, false) }
                session.resolve(data)
            }
            return (action, action != .conflict)
        }
        let initial = LedgerSearchFilter()
        var a = LedgerSearchRetentionSession(initial: encoded(initial))
        var b = LedgerSearchRetentionSession(initial: encoded(initial))
        try check(save(initial, using: &a, preferences: first).0 == .unchanged, "open and close untouched leaves the preference unset")
        try check(try Data(contentsOf: prefURL) == baseline, "an untouched session never writes the preferences file")
        let bookBChoice = LedgerSearchFilter(time: .month, minimumMinor: 225)
        try check(save(bookBChoice, using: &b, preferences: second).1, "second window deliberately saves its month and minimum amount")
        try check(try stored() == encoded(bookBChoice), "the selected conditions persist")
        try check(save(initial, using: &a, preferences: first).0 == .unchanged, "closing the older untouched window does not supersede the other window")
        var queryOnly = initial
        queryOnly.query = "虚构临时搜索词"
        try check(save(queryOnly, using: &a, preferences: first).0 == .unchanged, "typing an unretained keyword alone does not restore older conditions")
        try check(try stored() == encoded(bookBChoice), "the other window's conditions remain intact")
        let pendingChoice = LedgerSearchFilter(time: .year, sort: .largest)
        try LedgerDirectoryLock.withLock(at: root, exclusive: true) {
            let result = save(pendingChoice, using: &a, preferences: first)
            try check(result.0 == .write && !result.1, "failed write keeps a pending explicit edit")
        }
        try check(try stored() == encoded(bookBChoice), "failure leaves the previous snapshot intact")
        let newWinner = LedgerSearchFilter(time: .previousMonth, maximumMinor: 600)
        try check(save(newWinner, using: &b, preferences: second).1, "the other window can save after the lock releases")
        let bytesAfterWinner = try Data(contentsOf: prefURL)
        try check(save(pendingChoice, using: &a, preferences: first).0 == .conflict,
                  "retry of the same failed change cannot replace a newer snapshot")
        try check(try Data(contentsOf: prefURL) == bytesAfterWinner, "a detected conflict is byte-preserving")
        try check(save(newWinner, using: &a, preferences: first).0 == .unchanged,
                  "converging on exactly the saved choice does not require a write")

        let explicitRetry = LedgerSearchFilter(time: .week, minimumMinor: 200)
        try LedgerDirectoryLock.withLock(at: root, exclusive: true) {
            try check(!save(explicitRetry, using: &a, preferences: first).1, "a new edit can be staged for retry")
        }
        try check(save(explicitRetry, using: &a, preferences: first).1, "retry succeeds if nobody changed the saved preference")
        try check(save(newWinner, using: &b, preferences: second).0 == .unchanged,
                  "closing an old previously saved window does not replay its last write")
        try check(try stored() == encoded(explicitRetry), "reopening reads the latest explicit edit")
        try check(try Data(contentsOf: path) == originalLedger, "search preference changes leave the ledger file alone")
        print("PASS: \(count) isolated retained search write checks")
    }

    @MainActor private static func checkConcurrentRecordWrites() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ApolloCostRecordMerge-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let ledgerURL = directory.appendingPathComponent("ledger.json")
        let preferenceURL = directory.appendingPathComponent("ledger.preferences.json")
        let bookA = LedgerBook(name: "虚构偏好甲")
        let bookB = LedgerBook(name: "虚构偏好乙")
        let accountA = LedgerAccount(name: "虚构现金甲", openingBalanceMinor: 1000, bookID: bookA.id)
        let accountB = LedgerAccount(name: "虚构现金乙", openingBalanceMinor: 2000, bookID: bookB.id)
        let ledger = LedgerDocument(books: [bookA, bookB], accounts: [accountA, accountB],
            categories: [], tags: [], entries: [])
        try LedgerPersistence(fileURL: ledgerURL).save(ledger)
        let ledgerBefore = try Data(contentsOf: ledgerURL)
        let storage = try LedgerFilePreferences(fileURL: preferenceURL)
        let first = RecordPreferences(defaults: storage)
        let second = RecordPreferences(defaults: storage)
        var checks = 0
        func expect(_ condition: @autoclosure () throws -> Bool, _ label: String) throws {
            guard try condition() else { throw BridgeCheckError.failed(label) }
            checks += 1
        }
        func reopen() throws -> RecordPreferenceValues {
            try LedgerFilePreferences(fileURL: preferenceURL).snapshot().recordPreferences
        }

        var edited = first.values
        edited.periodMonthStartDay = 15
        edited.billImagesEnabled = true
        first.values = edited
        second.values.preciseTime = true
        let merged = try reopen()
        try expect(merged.periodMonthStartDay == 15 && merged.billImagesEnabled == true && merged.preciseTime,
                   "an older model changing transaction time preserves the saved period and image settings")
        try expect(second.values == merged, "the successful writer displays the committed merged settings")
        first.values.visibleOptions.reverse()
        try expect(try reopen().preciseTime && reopen().visibleOptions == ["优惠", "手续费", "标签", "账户"],
                   "explicit reordering keeps its sequence and the other window's time setting")

        let keyA = bookA.id.uuidString
        let keyB = bookB.id.uuidString
        first.values.expenseAccounts[keyA] = accountA.id.uuidString
        second.values.expenseAccounts[keyB] = accountB.id.uuidString
        try expect(try reopen().expenseAccounts == [keyA: accountA.id.uuidString, keyB: accountB.id.uuidString],
                   "independent expense account choices merge by book")
        first.values.expenseAccounts.removeValue(forKey: keyA)
        try expect(try reopen().expenseAccounts == [keyB: accountB.id.uuidString],
                   "removing one book's expense account preserves the other book's choice")
        first.values.incomeAccounts[keyA] = accountA.id.uuidString
        second.values.incomeAccounts[keyB] = accountB.id.uuidString
        try expect(try reopen().incomeAccounts == [keyA: accountA.id.uuidString, keyB: accountB.id.uuidString],
                   "independent income account choices merge by book")

        first.values.periodMonthStartDay = nil
        try expect(try reopen().periodMonthStartDay == nil && reopen().billImagesEnabled == true,
                   "clearing an optional month rule preserves the saved image setting")
        let icons = SystemIconPreferences(defaults: storage)
        try expect(icons.setStyle(.tinted), "icon preferences can save their own style")
        second.values.systemIconStyle = .line
        second.values.prefersRemarks = true
        try expect(try reopen().systemIconStyle == .tinted && reopen().prefersRemarks == true,
                   "the record model preserves the style owned by icon settings")

        let beforeLock = try Data(contentsOf: preferenceURL)
        let latest = try reopen()
        try LedgerDirectoryLock.withLock(at: directory, exclusive: true) {
            first.values.returnsHomeAfterTemplateEntry = false
            try expect(storage.lastErrorMessage != nil && first.values == latest,
                       "write lock failure restores the latest saved record instead of a stale display")
            try expect(try Data(contentsOf: preferenceURL) == beforeLock,
                       "a rejected write leaves the existing preference bytes unchanged")
        }
        first.values.returnsHomeAfterTemplateEntry = false
        try expect(try storage.lastErrorMessage == nil && reopen().returnsHomeAfterTemplateEntry == false,
                   "a retry after releasing the writer lock saves the deliberate change")
        let staleConnection = try LedgerFilePreferences(fileURL: preferenceURL)
        let staleWindow = RecordPreferences(defaults: staleConnection)
        second.values.periodFirstWeekday = 1
        let beforeStale = try Data(contentsOf: preferenceURL)
        staleWindow.values.largeKeyboard = true
        try expect(staleConnection.lastErrorMessage != nil && !staleWindow.values.largeKeyboard,
                   "an independently stale file connection still rejects a write")
        try expect(try Data(contentsOf: preferenceURL) == beforeStale,
                   "the stale file connection cannot replace the winning edit")
        try expect(try reopen().periodFirstWeekday == 1 && reopen().systemIconStyle == .tinted,
                   "the winner and separately managed style survive reopening")
        try expect(try Data(contentsOf: ledgerURL) == ledgerBefore, "all changes leave the fictional ledger byte-for-byte unchanged")
        print("PASS: \(checks) isolated concurrent record preference checks")
    }

    @MainActor private static func run() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent("ApolloCostPreferenceBridge-\(UUID().uuidString)")
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: root) }
        let suiteName = "ApolloCostPreferenceBridgeFallback-\(UUID().uuidString)"
        let fallback = UserDefaults(suiteName: suiteName)!
        defer { fallback.removePersistentDomain(forName: suiteName) }
        let fallbackRoot = root.appendingPathComponent("fallback")
        try manager.createDirectory(at: fallbackRoot, withIntermediateDirectories: false)
        let fallbackLedger = fallbackRoot.appendingPathComponent("ledger.json")
        // Every test input is explicit. The final reset is not a hot-scope test:
        // the already initialized shared icon object is not used after reset.
        defer { LedgerPreferenceContext.configure(for: fallbackLedger, fallback: fallback) }

        let recordKey = LedgerLocalPreferenceSnapshot.recordPreferencesKey
        let colorKey = LedgerLocalPreferenceSnapshot.systemIconColorsKey
        let imageKey = LedgerLocalPreferenceSnapshot.systemIconImagesKey
        let cycleKey = LedgerLocalPreferenceSnapshot.overviewCycleKey
        let historyKey = LedgerLocalPreferenceSnapshot.searchHistoryKey
        fallback.set("fake fallback must stay exact", forKey: "fake.sentinel")
        fallback.set(try JSONEncoder().encode(RecordPreferenceValues(largeKeyboard: false)), forKey: recordKey)
        fallback.set("按周统计", forKey: cycleKey)
        fallback.set(["转账": "#F00000"], forKey: colorKey)
        fallback.set(["fallback-only"], forKey: historyKey)
        let fallbackBefore = fallback.persistentDomain(forName: suiteName)!
        var checks = 0
        func check(_ condition: @autoclosure () throws -> Bool, _ label: String) throws {
            guard try condition() else { throw BridgeCheckError.failed(label) }
            checks += 1
        }

        let scoped = root.appendingPathComponent("restored")
        try manager.createDirectory(at: scoped, withIntermediateDirectories: false)
        let ledgerURL = scoped.appendingPathComponent("ledger.json")
        let preferencesURL = scoped.appendingPathComponent("ledger.preferences.json")
        let book = LedgerBook(name: "虚构桥接账本")
        let preferred = LedgerAccount(name: "虚构偏好账户", openingBalanceMinor: 10_000,
            bookID: book.id, isHidden: true)
        let alternate = LedgerAccount(name: "虚构备选账户", openingBalanceMinor: 20_000, bookID: book.id)
        let ledger = LedgerDocument(books: [book], accounts: [preferred, alternate],
            categories: LedgerDocument.defaultCategories(bookID: book.id), tags: [], entries: [])
        try LedgerPersistence(fileURL: ledgerURL).save(ledger)
        let savedRecord = RecordPreferenceValues(
            preciseTime: true, largeKeyboard: true, descendingNumbers: true,
            recommendsLastAccount: false, allowsHiddenAccounts: true,
            expenseAccounts: [book.id.uuidString: preferred.id.uuidString],
            incomeAccounts: [book.id.uuidString: alternate.id.uuidString],
            visibleOptions: ["图片", "账户", "优惠"])
        let expected = LedgerLocalPreferenceSnapshot(recordPreferences: savedRecord,
            systemIconColors: ["转账": "#123ABC"], activeBookID: book.id,
            showsHiddenAccountsAndBills: true, overviewCycle: .year,
            searchHistory: ["file-scope-marker"])
        let preferenceBytes = try expected.encoded()
        try preferenceBytes.write(to: preferencesURL)
        try LedgerLocalPreferenceScope.markerData.write(to: LedgerLocalPreferenceScope.markerURL(for: ledgerURL))

        fputs("STAGE: configure explicit fake file context\n", stderr)
        LedgerPreferenceContext.configure(for: ledgerURL, fallback: fallback)
        try check(LedgerPreferenceContext.active is LedgerFilePreferences, "restored sidecar+marker select file scope instead of explicit fallback")
        try check(LedgerPreferenceContext.active.stringArray(forKey: historyKey) == ["file-scope-marker"], "active scope exposes file marker, not fallback history")
        fputs("STAGE: default RecordPreferences constructor\n", stderr)
        let record = RecordPreferences()
        fputs("STAGE: default ReplicaOverviewState constructor\n", stderr)
        let overview = ReplicaOverviewState()
        // This is the first shared access in this dedicated test executable.
        fputs("STAGE: first shared SystemIconPreferences constructor\n", stderr)
        let sharedIcons = SystemIconPreferences.shared
        try check(record.values == savedRecord && record.values.largeKeyboard, "default RecordPreferences constructor actually reads complete file values")
        try check(record.keys.first == "7" && record.values.visibleOptions == ["图片", "账户", "优惠"], "file keyboard/order options reach existing model getters")
        try check(overview.cycle == .year, "default overview constructor reads file year instead of fallback week")
        try check(sharedIcons.color(for: "转账") == "#123ABC" && sharedIcons.hasOverride("转账"), "first shared icon initialization reads file override instead of fallback color")
        fputs("STAGE: explicit fake Store and recommendation getters\n", stderr)
        let store = LedgerStore(fileURL: ledgerURL, preferences: LedgerPreferenceContext.active)
        try check(store.activeBookID == book.id && store.showsHiddenAccountsAndBills, "Store uses same file current-book/hidden preferences")
        try check(record.recommendedAccount(store, kind: .expense, category: "", fallback: alternate.id) == preferred.id,
            "file per-book expense account is selected, including allowed hidden account")
        try check(record.recommendedAccount(store, kind: .income, category: "", fallback: preferred.id) == alternate.id,
            "file per-book income account reaches recommendation getter")
        try check(try Data(contentsOf: preferencesURL) == preferenceBytes,
            "read constructors and valid remembered selection do not rewrite file snapshot")

        fputs("STAGE: failed record write rollback\n", stderr)
        let mockRecord = FailingPreferenceStorage([recordKey: try JSONEncoder().encode(savedRecord)])
        let failedRecord = RecordPreferences(defaults: mockRecord)
        let beforeRecord = failedRecord.values
        failedRecord.values.largeKeyboard.toggle()
        try check(failedRecord.values == beforeRecord && mockRecord.attempts == 1,
            "nested record value edit rolls back on failed save without recursive retry")
        var reordered = beforeRecord
        reordered.visibleOptions.reverse()
        failedRecord.values = reordered
        try check(failedRecord.values == beforeRecord && mockRecord.attempts == 2,
            "whole record options assignment also rolls back on repeated failure")
        try check(try JSONDecoder().decode(RecordPreferenceValues.self,
            from: mockRecord.object(forKey: recordKey) as! Data) == savedRecord && mockRecord.lastErrorMessage?.isEmpty == false,
            "failed record edits preserve stored typed values and expose a readable error")

        fputs("STAGE: failed overview cycle/date rollback\n", stderr)
        let mockOverview = FailingPreferenceStorage([cycleKey: "按月统计"])
        let failedOverview = ReplicaOverviewState(preferences: mockOverview)
        let oldMonth = Date(timeIntervalSince1970: 1_600_000_000.125)
        let oldDay = Date(timeIntervalSince1970: 1_600_100_000.25)
        let oldAsset = Date(timeIntervalSince1970: 1_600_200_000.5)
        let oldFlow = Date(timeIntervalSince1970: 1_600_300_000.75)
        failedOverview.month = oldMonth
        failedOverview.selectedDay = oldDay
        failedOverview.assetDay = oldAsset
        failedOverview.flowDay = oldFlow
        failedOverview.selectCycle(.week)
        try check(failedOverview.cycle == .month && mockOverview.attempts == 1, "failed selectCycle restores existing cycle without recursive retry")
        try check(failedOverview.month == oldMonth, "failed cycle change preserves viewed month exact")
        try check(failedOverview.selectedDay == oldDay, "failed cycle change preserves selected day exact")
        try check(failedOverview.assetDay == oldAsset, "failed cycle change preserves asset selection exact")
        try check(failedOverview.flowDay == oldFlow, "failed cycle change preserves flow point exact")

        fputs("STAGE: independent icon double-key batches\n", stderr)
        let iconRoot = root.appendingPathComponent("independent-icons")
        try manager.createDirectory(at: iconRoot, withIntermediateDirectories: false)
        let iconURL = iconRoot.appendingPathComponent("ledger.preferences.json")
        let fileIcons = try LedgerFilePreferences(fileURL: iconURL)
        let countedIcons = CountingPreferenceStorage(fileIcons)
        let icons = SystemIconPreferences(defaults: countedIcons)
        try check(icons.setColor("#aBcDeF", for: "转账"), "explicit file icon model saves a color")
        try check(countedIcons.batches.count == 1 && countedIcons.batches[0].updates == [colorKey] && countedIcons.batches[0].removing == [imageKey],
            "setColor uses one complete colors/images batch")
        let colorSnapshot = try fileIcons.snapshot()
        try check(icons.colors == colorSnapshot.systemIconColors && icons.images == colorSnapshot.systemIconImages && icons.color(for: "转账") == "#ABCDEF",
            "color getter, memory and on-disk typed snapshot agree")
        let png = try makePNG()
        try check(icons.setImage(png, for: "转账"), "same title transitions from color to fake image")
        try check(countedIcons.batches.count == 2 && countedIcons.batches[1].updates == [imageKey] && countedIcons.batches[1].removing == [colorKey],
            "setImage clears conflicting color in exactly one apply")
        let imageSnapshot = try fileIcons.snapshot()
        try check(icons.colors.isEmpty && icons.images["转账"] != nil && imageSnapshot.systemIconColors.isEmpty,
            "image mode has no duplicate-title color override")
        try check(icons.images == imageSnapshot.systemIconImages && icons.image(for: "转账") != nil,
            "normalized image getter matches persisted snapshot and is decodable")
        try check(try LedgerLocalPreferenceSnapshot.decode(Data(contentsOf: iconURL)) == imageSnapshot,
            "icon change is durable at model method return")
        try check(try LedgerFilePreferences(fileURL: iconURL).snapshot() == imageSnapshot,
            "another instance reopens icon model result")
        try check(try Data(contentsOf: preferencesURL) == preferenceBytes && sharedIcons.color(for: "转账") == "#123ABC",
            "explicit icon scope cannot alter first shared file scope")
        try check(NSDictionary(dictionary: fallback.persistentDomain(forName: suiteName)!).isEqual(to: fallbackBefore),
            "all bridge operations leave external fake fallback suite exact")

        LedgerPreferenceContext.configure(for: fallbackLedger, fallback: fallback)
        try check((LedgerPreferenceContext.active as AnyObject) === fallback, "test resets active context to explicit independent suite")
        // Do not use sharedIcons after resetting: hot-scope rebinding is not supported.
        print("PASS: \(checks) isolated preference UI bridge checks; no windows or UI events")
    }

    private static func makePNG() throws -> Data {
        let pixel = Data([25, 120, 220, 255])
        guard let provider = CGDataProvider(data: pixel as CFData),
              let image = CGImage(width: 1, height: 1, bitsPerComponent: 8, bitsPerPixel: 32,
                bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else {
            throw BridgeCheckError.failed("fake PNG creation")
        }
        let output = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(output, "public.png" as CFString, 1, nil) else {
            throw BridgeCheckError.failed("fake PNG writer")
        }
        CGImageDestinationAddImage(writer, image, nil)
        guard CGImageDestinationFinalize(writer) else { throw BridgeCheckError.failed("fake PNG encoding") }
        return output as Data
    }
}
