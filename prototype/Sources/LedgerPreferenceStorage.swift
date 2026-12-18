import CryptoKit
import Foundation
import Darwin

public protocol LedgerPreferenceStorage: AnyObject {
    func object(forKey key: String) -> Any?
    var lastErrorMessage: String? { get }
    @discardableResult
    func apply(updates: [String: Any], removing: Set<String>) -> Bool
}

public extension LedgerPreferenceStorage {
    func string(forKey key: String) -> String? { object(forKey: key) as? String }
    func data(forKey key: String) -> Data? { object(forKey: key) as? Data }
    func bool(forKey key: String) -> Bool { object(forKey: key) as? Bool ?? false }
    func stringArray(forKey key: String) -> [String]? { object(forKey: key) as? [String] }
    func dictionary(forKey key: String) -> [String: Any]? { object(forKey: key) as? [String: Any] }
    var recentSearchQueries: [String] { stringArray(forKey: LedgerLocalPreferenceSnapshot.searchHistoryKey) ?? [] }

    @discardableResult
    @MainActor func clearSearchHistory() -> Bool {
        removeObject(forKey: LedgerLocalPreferenceSnapshot.searchHistoryKey)
    }

    @MainActor func rememberSearchQuery(_ raw: String) -> [String]? {
        let query = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, query.count <= LedgerLocalPreferenceSnapshot.maximumSearchHistoryItemCharacters
        else { return nil }
        let current = recentSearchQueries
        let updated = Array(([query] + current.filter { $0 != query }).prefix(LedgerLocalPreferenceSnapshot.maximumSearchHistoryItems))
        guard updated != current else { return current }
        return set(updated, forKey: LedgerLocalPreferenceSnapshot.searchHistoryKey) ? updated : nil
    }

    @discardableResult
    func set(_ value: Any?, forKey key: String) -> Bool {
        if let value { return apply(updates: [key: value], removing: []) }
        return apply(updates: [:], removing: [key])
    }

    @discardableResult
    func removeObject(forKey key: String) -> Bool {
        apply(updates: [:], removing: [key])
    }
}

extension UserDefaults: LedgerPreferenceStorage {
    public var lastErrorMessage: String? { nil }

    /// Compatibility adapter for an explicitly supplied defaults instance.
    /// UserDefaults does not expose a durable multi-key transaction receipt.
    @discardableResult
    public func apply(updates: [String: Any], removing: Set<String>) -> Bool {
        for (key, value) in updates { set(value, forKey: key) }
        for key in removing { removeObject(forKey: key) }
        NotificationCenter.default.post(name: .ledgerLocalPreferenceStorageChanged, object: self)
        return true
    }
}

extension Notification.Name {
    static let ledgerLocalPreferenceSaveFailed = Notification.Name("ApolloCost.ledgerLocalPreferenceSaveFailed")
    public static let ledgerLocalPreferenceStorageChanged = Notification.Name("ApolloCost.ledgerLocalPreferenceStorageChanged")
}

enum LedgerFilePreferenceError: LocalizedError {
    case invalidPath
    case invalidParent
    case changedParent
    case symbolicLink
    case nonRegularFile
    case tooLarge
    case unknownKeys
    case invalidStagedBytes
    case changedOnDisk
    case unresolvedSaveFailure(String)

    var errorDescription: String? {
        switch self {
        case .invalidPath: return "本地偏好路径无效。"
        case .invalidParent: return "本地偏好的父目录不是普通文件夹。"
        case .changedParent: return "本地偏好目录已变化，已停止保存。"
        case .symbolicLink: return "本地偏好文件不能是符号链接。"
        case .nonRegularFile: return "本地偏好路径不是普通文件。"
        case .tooLarge: return "本地偏好文件超过24 MiB。"
        case .unknownKeys: return "本地偏好包含未支持的设置键。"
        case .invalidStagedBytes: return "本地偏好暂存文件校验失败。"
        case .changedOnDisk: return "本地偏好已在其他会话中改变。请重新打开账本后再操作。"
        case .unresolvedSaveFailure(let message): return "本地偏好尚未保存，不能生成完整快照：\(message)"
        }
    }
}

/// Coordinate writers and backup readers on the directory that survives
/// atomic replacement of the ledger and its companion files.
enum LedgerDirectoryLock {
    enum Busy: LocalizedError {
        case writerOrExport
        var errorDescription: String? { "另一个会话正在保存账本或导出快照，请稍后重试。" }
    }

    static func withLock<T>(at directory: URL, exclusive: Bool, _ access: () throws -> T) throws -> T {
        let descriptor = open(directory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard descriptor >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        defer { close(descriptor) }
        guard flock(descriptor, (exclusive ? LOCK_EX : LOCK_SH) | LOCK_NB) == 0 else {
            let code = errno
            if code == EWOULDBLOCK { throw Busy.writerOrExport }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(code))
        }
        return try access()
    }
}

/// Preferences scoped to one ledger directory, with atomic publication and
/// revision checks against other sessions writing to the same file.
public final class LedgerFilePreferences: NSObject, LedgerPreferenceStorage {
    public typealias StagingWriter = (Data, URL) throws -> Void
    static let maximumFileBytes = 24 * 1024 * 1024
    static let supportedKeys = Set(LedgerLocalPreferenceSnapshot.knownUserDefaultsKeys)

    private enum Key {
        static let record = LedgerLocalPreferenceSnapshot.recordPreferencesKey
        static let iconColors = LedgerLocalPreferenceSnapshot.systemIconColorsKey
        static let iconImages = LedgerLocalPreferenceSnapshot.systemIconImagesKey
        static let activeBook = LedgerLocalPreferenceSnapshot.activeBookIDKey
        static let showsHidden = LedgerLocalPreferenceSnapshot.showsHiddenAccountsAndBillsKey
        static let overviewCycle = LedgerLocalPreferenceSnapshot.overviewCycleKey
        static let searchHistory = LedgerLocalPreferenceSnapshot.searchHistoryKey
    }

    private struct ParentIdentity {
        let device: dev_t
        let inode: ino_t
    }

    private let fileURL: URL
    private let parentURL: URL
    private let parentIdentity: ParentIdentity
    private let write: StagingWriter
    private let lock = NSLock()
    private var typedSnapshot: LedgerLocalPreferenceSnapshot
    private var diskDigest: SHA256.Digest?
    private var values: [String: Any]
    private var saveError: String?

    /// The injected writer receives only a fresh staging path, never the final
    /// file. Even a partial staging write followed by an error cannot publish.
    public init(
        fileURL: URL,
        write: @escaping StagingWriter = { bytes, stagingURL in
            try bytes.write(to: stagingURL, options: .atomic)
        }
    ) throws {
        guard fileURL.isFileURL, !fileURL.lastPathComponent.isEmpty,
              ![".", "..", "/"].contains(fileURL.lastPathComponent) else {
            throw LedgerFilePreferenceError.invalidPath
        }
        let parent = fileURL.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        let identity = try Self.checkedParent(parent, expected: nil)
        let ownedFile = parent.appendingPathComponent(fileURL.lastPathComponent).standardizedFileURL
        let snapshot: LedgerLocalPreferenceSnapshot
        let bytes = try Self.readBytes(at: ownedFile)
        if let bytes {
            snapshot = try LedgerLocalPreferenceSnapshot.decode(bytes)
        } else {
            snapshot = try LedgerLocalPreferenceSnapshot.capture(readValue: { _ in nil })
        }
        self.fileURL = ownedFile
        self.parentURL = parent
        self.parentIdentity = identity
        self.write = write
        self.typedSnapshot = snapshot
        self.diskDigest = bytes.map(SHA256.hash(data:))
        self.values = try Self.legacyValues(snapshot)
        super.init()
    }

    public var lastErrorMessage: String? {
        lock.lock(); defer { lock.unlock() }
        return saveError
    }

    public func object(forKey key: String) -> Any? {
        lock.lock(); defer { lock.unlock() }
        return values[key]
    }

    public func snapshot() throws -> LedgerLocalPreferenceSnapshot {
        lock.lock(); defer { lock.unlock() }
        if let saveError { throw LedgerFilePreferenceError.unresolvedSaveFailure(saveError) }
        return try LedgerDirectoryLock.withLock(at: parentURL, exclusive: false) {
            try verifyRevision()
            try typedSnapshot.validate()
            return typedSnapshot
        }
    }

    /// Updates are applied together, followed by removals (removal wins if a key
    /// occurs in both). The complete resulting snapshot is checked before I/O.
    @discardableResult
    public func apply(updates: [String: Any], removing: Set<String>) -> Bool {
        apply(updates: updates, removing: removing, validating: {})
    }

    func sharesDirectory(with file: URL) -> Bool {
        let directory = file.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        return directory.path == parentURL.path
    }

    /// Read the allocation rule and its disk revision in the same critical section.
    func checkedAllocationPreference() throws -> (BatchReimbursementAllocationPolicy, Data?) {
        lock.lock(); defer { lock.unlock() }
        return try LedgerDirectoryLock.withLock(at: parentURL, exclusive: false) {
            try verifyRevision()
            return (typedSnapshot.recordPreferences.batchReimbursementAllocationPolicy, diskDigest.map { Data($0) })
        }
    }

    /// Capture a verified companion snapshot and revision token before taking a
    /// ledger directory lock. Lock order is always `lock` -> `LedgerDirectoryLock`.
    public func checkedSnapshotAndRevisionToken() throws -> (snapshot: LedgerLocalPreferenceSnapshot, revisionToken: Data?) {
        lock.lock(); defer { lock.unlock() }
        if let saveError { throw LedgerFilePreferenceError.unresolvedSaveFailure(saveError) }
        return try LedgerDirectoryLock.withLock(at: parentURL, exclusive: false) {
            try verifyRevision()
            try typedSnapshot.validate()
            return (typedSnapshot, diskDigest.map { Data($0) })
        }
    }

    /// Capture a verified companion revision before preparing a ledger write.
    /// The caller must check it again while holding the shared directory lock.
    func checkedRevisionToken() throws -> Data? {
        lock.lock(); defer { lock.unlock() }
        if let saveError { throw LedgerFilePreferenceError.unresolvedSaveFailure(saveError) }
        return try LedgerDirectoryLock.withLock(at: parentURL, exclusive: false) {
            try verifyRevision()
            return diskDigest.map { Data($0) }
        }
    }

    /// Caller holds LedgerDirectoryLock for this same directory. Do not acquire
    /// the preferences mutex here: writers take that mutex before the directory lock.
    public func verifyRevisionTokenUnderDirectoryLock(_ expected: Data?) throws {
        _ = try Self.checkedParent(parentURL, expected: parentIdentity)
        let current = try Self.readBytes(at: fileURL).map { Data(SHA256.hash(data: $0)) }
        guard current == expected else { throw LedgerFilePreferenceError.changedOnDisk }
    }

    // A companion revision in this directory can be checked under the same lock.
    func apply(updates: [String: Any], removing: Set<String>, validating: () throws -> Void) -> Bool {
        let result = performApply(updates: updates, removing: removing, validating: validating)
        if let message = result.message {
            // Notify after releasing the lock so observers may read the store.
            NotificationCenter.default.post(
                name: .ledgerLocalPreferenceSaveFailed,
                object: self,
                userInfo: [NSLocalizedDescriptionKey: message]
            )
        }
        NotificationCenter.default.post(name: .ledgerLocalPreferenceStorageChanged, object: self)
        return result.succeeded
    }

    private func performApply(updates: [String: Any], removing: Set<String>,
                              validating: () throws -> Void) -> (succeeded: Bool, message: String?) {
        lock.lock(); defer { lock.unlock() }
        do {
            guard Set(updates.keys).union(removing).isSubset(of: Self.supportedKeys) else {
                throw LedgerFilePreferenceError.unknownKeys
            }
            var candidate = values
            for (key, value) in updates { candidate[key] = value }
            for key in removing { candidate.removeValue(forKey: key) }
            let next = try LedgerLocalPreferenceSnapshot.capture(readValue: { candidate[$0] })
            let bytes = try next.encoded()
            guard bytes.count <= Self.maximumFileBytes else { throw LedgerFilePreferenceError.tooLarge }
            let nextValues = try Self.legacyValues(next)
            try LedgerDirectoryLock.withLock(at: parentURL, exclusive: true) {
                try verifyRevision()
                try validating()
                let staging = parentURL.appendingPathComponent(".ledger-preferences-\(UUID().uuidString).tmp")
                defer { try? FileManager.default.removeItem(at: staging) }
                try write(bytes, staging)
                guard try Self.readBytes(at: staging) == bytes else {
                    throw LedgerFilePreferenceError.invalidStagedBytes
                }
                try verifyRevision()
                try validating()
                let renamed = staging.path.withCString { source in
                    fileURL.path.withCString { destination in Darwin.rename(source, destination) }
                }
                guard renamed == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
                diskDigest = SHA256.hash(data: bytes)
            }
            typedSnapshot = next
            values = nextValues
            saveError = nil
            return (true, nil)
        } catch {
            let message = error.localizedDescription
            saveError = message
            return (false, message)
        }
    }

    private func verifyRevision() throws {
        _ = try Self.checkedParent(parentURL, expected: parentIdentity)
        let currentDigest = try Self.readBytes(at: fileURL).map(SHA256.hash(data:))
        guard currentDigest == diskDigest else { throw LedgerFilePreferenceError.changedOnDisk }
    }

    private static func legacyValues(_ snapshot: LedgerLocalPreferenceSnapshot) throws -> [String: Any] {
        var result: [String: Any] = [
            Key.record: try JSONEncoder().encode(snapshot.recordPreferences),
            Key.iconColors: snapshot.systemIconColors,
            Key.iconImages: snapshot.systemIconImages,
            Key.showsHidden: snapshot.showsHiddenAccountsAndBills,
            Key.searchHistory: snapshot.searchHistory,
            Key.overviewCycle: snapshot.overviewCycle.existingDefaultsValue
        ]
        if let id = snapshot.activeBookID { result[Key.activeBook] = id.uuidString }
        if let execution = snapshot.automaticRecurringExecution {
            result[LedgerLocalPreferenceSnapshot.automaticRecurringExecutionKey] = try JSONEncoder().encode(execution)
        }
        return result
    }

    @discardableResult
    private static func checkedParent(_ url: URL, expected: ParentIdentity?) throws -> ParentIdentity {
        guard url.resolvingSymlinksInPath().standardizedFileURL.path == url.standardizedFileURL.path else {
            throw LedgerFilePreferenceError.changedParent
        }
        var info = stat()
        guard url.path.withCString({ lstat($0, &info) }) == 0,
              info.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else {
            throw LedgerFilePreferenceError.invalidParent
        }
        let identity = ParentIdentity(device: info.st_dev, inode: info.st_ino)
        if let expected, expected.device != identity.device || expected.inode != identity.inode {
            throw LedgerFilePreferenceError.changedParent
        }
        return identity
    }

    /// Returns false only for a genuinely missing file, never an unreadable path.
    private static func checkedFile(_ url: URL) throws -> Bool {
        var info = stat()
        guard url.path.withCString({ lstat($0, &info) }) == 0 else {
            if errno == ENOENT { return false }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        let kind = info.st_mode & mode_t(S_IFMT)
        if kind == mode_t(S_IFLNK) { throw LedgerFilePreferenceError.symbolicLink }
        guard kind == mode_t(S_IFREG) else { throw LedgerFilePreferenceError.nonRegularFile }
        guard info.st_size >= 0, info.st_size <= Int64(maximumFileBytes) else {
            throw LedgerFilePreferenceError.tooLarge
        }
        return true
    }

    private static func readBytes(at url: URL) throws -> Data? {
        guard try checkedFile(url) else { return nil }
        let bytes = try Data(contentsOf: url)
        guard bytes.count <= maximumFileBytes else { throw LedgerFilePreferenceError.tooLarge }
        return bytes
    }
}
