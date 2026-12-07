import CoreGraphics
import Foundation
import ImageIO

private enum StorageCheckError: Error { case failed(String), injected }

private final class FailureNotices: @unchecked Sendable {
    private let lock = NSLock()
    private var countValue = 0
    private var messagesValue = true
    func receive(_ notification: Notification) {
        let storage = notification.object as? LedgerFilePreferences
        let readableError = storage?.lastErrorMessage?.isEmpty == false
        lock.lock(); defer { lock.unlock() }
        countValue += 1
        messagesValue = messagesValue && readableError
    }
    var count: Int { lock.lock(); defer { lock.unlock() }; return countValue }
    var allReadable: Bool { lock.lock(); defer { lock.unlock() }; return messagesValue }
}

@main enum LocalPreferenceStorageChecks {
    @MainActor static func main() {
        do {
            if CommandLine.arguments.dropFirst().first == "--search-history" { try checkSearchHistory() }
            else { try run() }
        }
        catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
    }

    @MainActor private static func checkSearchHistory() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("ApolloCostSearchHistory-\(UUID())")
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: root) }
        let path = root.appendingPathComponent("ledger.preferences.json")
        let key = LedgerLocalPreferenceSnapshot.searchHistoryKey
        var fails = false
        var stagedWrites = 0
        let storage = try LedgerFilePreferences(fileURL: path) { bytes, staged in
            stagedWrites += 1
            try bytes.write(to: staged)
            if fails { throw StorageCheckError.injected }
        }
        var count = 0
        func check(_ condition: @autoclosure () throws -> Bool, _ label: String) throws {
            guard try condition() else { throw StorageCheckError.failed(label) }
            count += 1
        }
        var record = LedgerLocalPreferenceSnapshot.RecordValues()
        record.retainsSearchFilter = true
        try check(try storage.set(JSONEncoder().encode(record), forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey),
                  "seed an unrelated record preference")
        try check(storage.rememberSearchQuery("早期虚构") == ["早期虚构"], "save initial query")
        let olderWindowHistory = storage.recentSearchQueries
        try check(storage.rememberSearchQuery("  甲窗虚构  ") == ["甲窗虚构", "早期虚构"], "trim and save the first window's query")
        try check(olderWindowHistory == ["早期虚构"] &&
                  storage.rememberSearchQuery("乙窗虚构") == ["乙窗虚构", "甲窗虚构", "早期虚构"],
                  "the second window's older displayed history cannot lose the first window's query")
        try check(storage.rememberSearchQuery("甲窗虚构") == ["甲窗虚构", "乙窗虚构", "早期虚构"], "existing query moves to front exactly once")
        let beforeNoOp = stagedWrites
        try check(storage.rememberSearchQuery("甲窗虚构") == storage.recentSearchQueries && stagedWrites == beforeNoOp,
                  "repeating the newest query skips the disk write")
        try check(storage.rememberSearchQuery("  \n") == nil &&
                  storage.rememberSearchQuery(String(repeating: "虚", count: 513)) == nil &&
                  stagedWrites == beforeNoOp, "empty and overlong queries do not write")
        try check(storage.removeObject(forKey: key) && storage.recentSearchQueries.isEmpty, "clear the full saved history")
        try check(storage.rememberSearchQuery("清空后虚构") == ["清空后虚构"], "recording from an older window cannot revive cleared history")

        let previous = (0..<LedgerLocalPreferenceSnapshot.maximumSearchHistoryItems).map { "虚构关键词 \($0)" }
        try check(storage.set(previous, forKey: key), "seed exactly twenty previous queries")
        let full = ["虚构最新"] + previous.dropLast()
        try check(storage.rememberSearchQuery("虚构最新") == full, "enforce the maximum count and evict the oldest query")
        let clean = try Data(contentsOf: path)
        fails = true
        try check(storage.rememberSearchQuery("失败虚构") == nil && storage.recentSearchQueries == full,
                  "failed publication preserves the saved history in memory")
        try check(try Data(contentsOf: path) == clean && files.contentsOfDirectory(atPath: root.path) == [path.lastPathComponent],
                  "failed publication preserves bytes and cleans staging")
        fails = false
        try check(storage.rememberSearchQuery("失败虚构")?.first == "失败虚构", "a subsequent explicit search can retry")

        let olderConnection = try LedgerFilePreferences(fileURL: path)
        try check(storage.rememberSearchQuery("最新会话")?.first == "最新会话", "save a winning change")
        let winning = try Data(contentsOf: path)
        try check(olderConnection.rememberSearchQuery("滞后会话") == nil && olderConnection.lastErrorMessage != nil,
                  "an older independent connection is rejected")
        try check(try Data(contentsOf: path) == winning, "the winner's storage is byte-identical after rejection")
        let reopened = try LedgerFilePreferences(fileURL: path).snapshot()
        try check(reopened.searchHistory.first == "最新会话" && reopened.recordPreferences == record,
                  "reopen preserves search order and the unrelated record preference")
        print("PASS: \(count) isolated search history checks")
    }

    private static func run() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent("ApolloCostFilePreferences-\(UUID().uuidString)")
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: root) }
        let suiteName = "ApolloCostFilePreferencesLegacy-\(UUID().uuidString)"
        let legacy = UserDefaults(suiteName: suiteName)!
        defer { legacy.removePersistentDomain(forName: suiteName) }
        legacy.set("unchanged fake sentinel", forKey: "fake.sentinel")
        legacy.set(["手续费": "#123456"], forKey: LedgerLocalPreferenceSnapshot.systemIconColorsKey)
        let legacyBefore = legacy.persistentDomain(forName: suiteName)!
        var checks = 0
        func check(_ condition: @autoclosure () throws -> Bool, _ label: String) throws {
            guard try condition() else { throw StorageCheckError.failed(label) }
            checks += 1
        }
        func rejects(_ label: String, _ action: () throws -> Void) throws {
            do { try action() }
            catch { checks += 1; return }
            throw StorageCheckError.failed(label)
        }
        func path(_ name: String) throws -> URL {
            let directory = root.appendingPathComponent(name)
            try manager.createDirectory(at: directory, withIntermediateDirectories: false)
            return directory.appendingPathComponent("ledger.preferences.json")
        }
        func memory(_ storage: LedgerPreferenceStorage) throws -> LedgerLocalPreferenceSnapshot {
            try LedgerLocalPreferenceSnapshot.capture(readValue: { storage.object(forKey: $0) })
        }
        let recordKey = LedgerLocalPreferenceSnapshot.recordPreferencesKey
        let colorKey = LedgerLocalPreferenceSnapshot.systemIconColorsKey
        let imageKey = LedgerLocalPreferenceSnapshot.systemIconImagesKey
        let bookKey = LedgerLocalPreferenceSnapshot.activeBookIDKey
        let hiddenKey = LedgerLocalPreferenceSnapshot.showsHiddenAccountsAndBillsKey
        let cycleKey = LedgerLocalPreferenceSnapshot.overviewCycleKey
        let historyKey = LedgerLocalPreferenceSnapshot.searchHistoryKey
        let recurringExecutionKey = LedgerLocalPreferenceSnapshot.automaticRecurringExecutionKey
        try check(LedgerFilePreferences.supportedKeys == Set([recordKey, colorKey, imageKey, bookKey, hiddenKey, cycleKey, historyKey, recurringExecutionKey]),
                  "file whitelist contains only the declared keys, including the scoped automatic execution preference")
        let pngA = try makePNG([220, 40, 30, 255])
        let pngB = try makePNG([20, 70, 210, 255])
        try check(pngA != pngB, "two independently generated fake PNG payloads are distinct")

        let firstPath = try path("first")
        let first = try LedgerFilePreferences(fileURL: firstPath)
        let firstAPI: LedgerPreferenceStorage = first
        try check(!manager.fileExists(atPath: firstPath.path), "opening missing preference file does not create it")
        try check(try first.snapshot() == LedgerLocalPreferenceSnapshot(), "missing file has typed defaults without global fallback")
        try check(firstAPI.string(forKey: cycleKey) == "按月统计" && !firstAPI.bool(forKey: hiddenKey), "legacy getters expose default Chinese month and hidden flag")
        try check(firstAPI.string(forKey: bookKey) == nil && firstAPI.object(forKey: "fake.sentinel") == nil, "unknown/global values are not visible")
        let book = UUID()
        var record = LedgerLocalPreferenceSnapshot.RecordValues()
        record.largeKeyboard = true
        record.preciseTime = true
        record.visibleOptions = ["图片", "账户", "优惠"]
        record.expenseAccounts = [UUID().uuidString: UUID().uuidString]
        let recordData = try JSONEncoder().encode(record)
        try check(firstAPI.apply(updates: [
            recordKey: recordData, colorKey: ["手续费": "#a1B2c3"],
            imageKey: ["转账": pngA, "分期利息": pngB], bookKey: book.uuidString,
            hiddenKey: true, cycleKey: "按周统计", historyKey: ["虚构咖啡", "实验房租"]
        ], removing: []), "seven-key batch commits immediately")
        let expected = LedgerLocalPreferenceSnapshot(recordPreferences: record,
            systemIconColors: ["手续费": "#a1B2c3"], systemIconImages: ["转账": pngA, "分期利息": pngB],
            activeBookID: book, showsHiddenAccountsAndBills: true, overviewCycle: .week,
            searchHistory: ["虚构咖啡", "实验房租"])
        try check(try first.snapshot() == expected, "published typed snapshot preserves all seven values")
        try check(try JSONDecoder().decode(LedgerLocalPreferenceSnapshot.RecordValues.self, from: firstAPI.data(forKey: recordKey)!) == record && firstAPI.bool(forKey: hiddenKey), "legacy Data/bool getters reflect committed values")
        try check(firstAPI.string(forKey: bookKey) == book.uuidString && firstAPI.stringArray(forKey: historyKey) == expected.searchHistory, "legacy UUID string/history getters preserve values")
        try check(firstAPI.dictionary(forKey: imageKey)?["转账"] as? Data == pngA, "legacy image dictionary returns raw PNG bytes")
        try check(try LedgerLocalPreferenceSnapshot.decode(Data(contentsOf: firstPath)) == expected, "successful apply is durable before returning")
        let reopened = try LedgerFilePreferences(fileURL: firstPath)
        try check(try reopened.snapshot() == expected, "new instance reloads exact typed snapshot")

        let secondPath = try path("second")
        let second = try LedgerFilePreferences(fileURL: secondPath)
        let secondAPI: LedgerPreferenceStorage = second
        try check(try second.snapshot() == LedgerLocalPreferenceSnapshot(), "second data root begins independently")
        try check(secondAPI.set(["第二作用域"], forKey: historyKey), "second scope supports set convenience")
        try check(try first.snapshot() == expected, "second-scope mutation cannot change first scope")
        try check(firstAPI.set("按年统计", forKey: cycleKey), "Chinese year raw value accepted")
        try check(secondAPI.string(forKey: cycleKey) == "按月统计", "first-scope mutation cannot change second scope")
        try check(firstAPI.removeObject(forKey: bookKey) && firstAPI.string(forKey: bookKey) == nil, "removeObject convenience removes optional current book")
        try check(firstAPI.set(nil, forKey: historyKey) && firstAPI.stringArray(forKey: historyKey) == [], "set nil returns history to typed default")

        // A single batch transitions an icon between mutually exclusive modes.
        try check(firstAPI.apply(updates: [colorKey: ["转账": "#ABCDEF"]], removing: [imageKey]), "batch image-to-color transition is atomic")
        try check(try first.snapshot().systemIconImages.isEmpty && first.snapshot().systemIconColors == ["转账": "#ABCDEF"], "color transition clears both old fake images")
        try check(firstAPI.apply(updates: [imageKey: ["转账": pngB]], removing: [colorKey]), "batch color-to-image transition is atomic")
        try check(try first.snapshot().systemIconColors.isEmpty && first.snapshot().systemIconImages == ["转账": pngB], "image transition clears conflicting old color")

        let notices = FailureNotices()
        let changes = FailureNotices()
        let observer = NotificationCenter.default.addObserver(forName: .ledgerLocalPreferenceSaveFailed,
            object: first, queue: nil) { notices.receive($0) }
        defer { NotificationCenter.default.removeObserver(observer) }
        let changeObserver = NotificationCenter.default.addObserver(forName: .ledgerLocalPreferenceStorageChanged,
            object: first, queue: nil) { changes.receive($0) }
        defer { NotificationCenter.default.removeObserver(changeObserver) }
        func rejectsWithoutMutation(_ updates: [String: Any], removing: Set<String> = [], label: String) throws {
            let beforeMemory = try memory(first)
            let beforeBytes = try Data(contentsOf: firstPath)
            let count = notices.count
            let changeCount = changes.count
            try check(!first.apply(updates: updates, removing: removing), label)
            try check(try memory(first) == beforeMemory && Data(contentsOf: firstPath) == beforeBytes, "failed batch leaves published values and file exact")
            try check(first.lastErrorMessage?.isEmpty == false && notices.count == count + 1 && notices.allReadable, "failure posts own-scope notification with readable error after unlock")
            try check(changes.count == changeCount + 1, "failed apply also posts storage-changed notification")
            try rejects("unresolved failure prevents complete snapshot export") { _ = try first.snapshot() }
            try check(first.apply(updates: [:], removing: []) && first.lastErrorMessage == nil, "successful durable retry clears failure")
            try check(changes.count == changeCount + 2 && notices.count == count + 1, "successful retry posts changed without another failure notification")
        }
        try rejectsWithoutMutation(["unknown.key": true], label: "unknown update key rejected")
        try rejectsWithoutMutation([:], removing: ["unknown.key"], label: "unknown removal key rejected")
        try rejectsWithoutMutation([recordKey: "not Data"], label: "wrong record value type rejected")
        try rejectsWithoutMutation([hiddenKey: "true"], label: "string boolean rejected")
        try rejectsWithoutMutation([cycleKey: "week"], label: "English enum raw is not a legacy Chinese defaults value")
        try rejectsWithoutMutation([historyKey: [1]], label: "history element type rejected")
        try rejectsWithoutMutation([imageKey: ["转账": Data("not PNG".utf8)]], label: "invalid image rejected before writing")
        try rejectsWithoutMutation([colorKey: ["转账": "#123456"]], label: "color/image duplicate-title conflict rejected atomically")

        let failurePath = try path("write-failure")
        var failWrite = false
        let failing = try LedgerFilePreferences(fileURL: failurePath, write: { bytes, staging in
            if failWrite {
                try bytes.prefix(12).write(to: staging)
                throw StorageCheckError.injected
            }
            try bytes.write(to: staging, options: .atomic)
        })
        try check(failing.set(["durable fake"], forKey: historyKey), "injected writer can seed valid file")
        let failureBytes = try Data(contentsOf: failurePath)
        let failureMemory = try memory(failing)
        failWrite = true
        try check(!failing.set(["must not publish"], forKey: historyKey), "partial staging write then error rejected")
        try check(try Data(contentsOf: failurePath) == failureBytes && memory(failing) == failureMemory, "partial write preserves final disk and memory byte/value exact")
        try rejects("writer failure blocks snapshot") { _ = try failing.snapshot() }
        try check(try manager.contentsOfDirectory(atPath: failurePath.deletingLastPathComponent().path) == ["ledger.preferences.json"], "failed staging files are removed")
        failWrite = false
        try check(failing.set(["retry saved"], forKey: historyKey) && failing.lastErrorMessage == nil, "writer recovery clears unresolved failure")
        let wrongWriter = try LedgerFilePreferences(fileURL: failurePath, write: { _, staging in try Data("wrong".utf8).write(to: staging) })
        let beforeWrong = try Data(contentsOf: failurePath)
        try check(!wrongWriter.set(false, forKey: hiddenKey) && (try Data(contentsOf: failurePath)) == beforeWrong, "mismatched staged output cannot publish")

        // Loading corruption is a hard error, never a fallback to another scope.
        var invalidVersion = try JSONSerialization.jsonObject(with: expected.encoded()) as! [String: Any]
        invalidVersion["version"] = 999
        for (name, bytes) in [
            ("invalid-json", Data("{".utf8)),
            ("invalid-version", try JSONSerialization.data(withJSONObject: invalidVersion)),
            ("invalid-type", Data("{\"version\":\"1\"}".utf8))
        ] {
            let invalid = try path(name)
            try bytes.write(to: invalid)
            try rejects("invalid existing snapshot throws immediately") { _ = try LedgerFilePreferences(fileURL: invalid) }
            try check(try Data(contentsOf: invalid) == bytes, "invalid original snapshot is not repaired or overwritten")
        }
        let oversize = try path("oversize")
        try Data(repeating: 0x20, count: LedgerFilePreferences.maximumFileBytes + 1).write(to: oversize)
        try rejects("existing file over24MiB rejected before decode") { _ = try LedgerFilePreferences(fileURL: oversize) }
        let directoryFile = try path("directory-file")
        try manager.createDirectory(at: directoryFile, withIntermediateDirectories: false)
        try rejects("directory cannot be a preference file") { _ = try LedgerFilePreferences(fileURL: directoryFile) }
        try rejects("missing parent is not silently created") { _ = try LedgerFilePreferences(fileURL: root.appendingPathComponent("absent/ledger.preferences.json")) }
        try rejects("nonfile URL rejected") { _ = try LedgerFilePreferences(fileURL: URL(string: "https://invalid.example/ledger.preferences.json")!) }

        let sentinel = root.appendingPathComponent("outside-fake-sentinel")
        let sentinelBytes = Data("fake sentinel must remain exact".utf8)
        try sentinelBytes.write(to: sentinel)
        let linked = try path("symlink")
        try manager.createSymbolicLink(at: linked, withDestinationURL: sentinel)
        try rejects("symlink file rejected without reading target") { _ = try LedgerFilePreferences(fileURL: linked) }
        let broken = try path("broken-symlink")
        try manager.createSymbolicLink(at: broken, withDestinationURL: root.appendingPathComponent("missing-target"))
        try rejects("dangling symlink also rejected") { _ = try LedgerFilePreferences(fileURL: broken) }
        let livePath = try path("live-file-replaced")
        let live = try LedgerFilePreferences(fileURL: livePath)
        try check(live.set(["old fake"], forKey: historyKey), "live-file replacement fixture seeded")
        let liveMemory = try memory(live)
        try manager.removeItem(at: livePath)
        try manager.createSymbolicLink(at: livePath, withDestinationURL: sentinel)
        try check(!live.set(["unsafe"], forKey: historyKey), "write rechecks preference file symlink")
        try check(try memory(live) == liveMemory && Data(contentsOf: sentinel) == sentinelBytes, "symlink write failure preserves memory and outside fake sentinel")

        let parentPath = try path("parent-changed")
        let parentStore = try LedgerFilePreferences(fileURL: parentPath)
        try check(parentStore.set(["before parent move"], forKey: historyKey), "parent identity fixture seeded")
        let parentBytes = try Data(contentsOf: parentPath)
        let movedParent = root.appendingPathComponent("parent-original")
        try manager.moveItem(at: parentPath.deletingLastPathComponent(), to: movedParent)
        try manager.createDirectory(at: parentPath.deletingLastPathComponent(), withIntermediateDirectories: false)
        try check(!parentStore.set(["must not enter replacement"], forKey: historyKey), "changed parent identity rejected before save")
        try check(!manager.fileExists(atPath: parentPath.path) && (try Data(contentsOf: movedParent.appendingPathComponent("ledger.preferences.json"))) == parentBytes, "replacement directory and original file stay unchanged")

        // macOS /tmp may be an alias for /private/tmp. That parent alias is allowed.
        let aliasRoot = URL(fileURLWithPath: "/tmp").appendingPathComponent("ApolloCostPreferenceAlias-\(UUID().uuidString)")
        try manager.createDirectory(at: aliasRoot, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: aliasRoot) }
        let aliasFile = aliasRoot.appendingPathComponent("ledger.preferences.json")
        let aliasStore = try LedgerFilePreferences(fileURL: aliasFile)
        try check(aliasStore.set("按周统计", forKey: cycleKey), "tmp parent alias accepted after normalization")
        let canonicalStore = try LedgerFilePreferences(fileURL: aliasFile.resolvingSymlinksInPath())
        try check(try canonicalStore.snapshot().overviewCycle == .week, "canonical instance sees same alias-owned file")

        try check(NSDictionary(dictionary: legacy.persistentDomain(forName: suiteName)!).isEqual(to: legacyBefore), "file scopes never mutate the old independent defaults suite")
        // Exercise the compatibility adapter only on this newly created fake suite.
        let legacyAPI: LedgerPreferenceStorage = legacy
        let legacyChanges = FailureNotices()
        let legacyChangeObserver = NotificationCenter.default.addObserver(forName: .ledgerLocalPreferenceStorageChanged,
            object: legacy, queue: nil) { legacyChanges.receive($0) }
        defer { NotificationCenter.default.removeObserver(legacyChangeObserver) }
        let fileChangeCount = changes.count
        try check(legacyAPI.apply(updates: [historyKey: ["adapter fake"], hiddenKey: true], removing: [colorKey]), "explicit UserDefaults adapter supports batched updates/removals")
        try check(legacyChanges.count == 1 && changes.count == fileChangeCount, "defaults adapter posts changed only for its own storage identity")
        try check(legacyAPI.stringArray(forKey: historyKey) == ["adapter fake"] && legacyAPI.bool(forKey: hiddenKey) && legacyAPI.object(forKey: colorKey) == nil && legacyAPI.lastErrorMessage == nil, "defaults adapter exposes old API and nil error")
        try check(legacy.string(forKey: "fake.sentinel") == "unchanged fake sentinel" && secondAPI.stringArray(forKey: historyKey) == ["第二作用域"], "adapter does not affect file scopes or unrelated suite sentinel")
        print("PASS: \(checks) isolated local preference storage checks")
    }

    private static func makePNG(_ pixel: [UInt8]) throws -> Data {
        guard let provider = CGDataProvider(data: Data(pixel) as CFData),
              let image = CGImage(width: 1, height: 1, bitsPerComponent: 8, bitsPerPixel: 32,
                bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else {
            throw StorageCheckError.failed("fake PNG creation")
        }
        let data = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else {
            throw StorageCheckError.failed("fake PNG writer")
        }
        CGImageDestinationAddImage(writer, image, nil)
        guard CGImageDestinationFinalize(writer) else { throw StorageCheckError.failed("fake PNG encoding") }
        return data as Data
    }
}
