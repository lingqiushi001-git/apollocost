import Darwin
import Foundation

public struct SharedLedgerIndex: Codable, Equatable, Sendable {
    public var currentLocalActorID: String
    public var bookIDs: [UUID]
    /// 4B 有效核销额度：仅在真实使用后永久写入，草稿删除不写入、演示本不写入。
    public var consumedLifetimeGroupAAIDs: Set<UUID>

    public init(
        currentLocalActorID: String,
        bookIDs: [UUID] = [],
        consumedLifetimeGroupAAIDs: Set<UUID> = []
    ) {
        self.currentLocalActorID = currentLocalActorID
        self.bookIDs = bookIDs
        self.consumedLifetimeGroupAAIDs = consumedLifetimeGroupAAIDs
    }

    private enum CodingKeys: String, CodingKey {
        case currentLocalActorID, bookIDs, consumedLifetimeGroupAAIDs
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        currentLocalActorID = try c.decode(String.self, forKey: .currentLocalActorID)
        bookIDs = try c.decodeIfPresent([UUID].self, forKey: .bookIDs) ?? []
        consumedLifetimeGroupAAIDs = try c.decodeIfPresent(Set<UUID>.self, forKey: .consumedLifetimeGroupAAIDs) ?? []
    }
}

public struct SharedLedgerSyncCursor: Codable, Equatable, Sendable {
    public var cursor: String?
    public var baseSnapshots: [String: SharedLedgerEntry]
    public var pendingUploadEntryIDs: [UUID]

    public init(
        cursor: String? = nil,
        baseSnapshots: [String: SharedLedgerEntry] = [:],
        pendingUploadEntryIDs: [UUID] = []
    ) {
        self.cursor = cursor
        self.baseSnapshots = baseSnapshots
        self.pendingUploadEntryIDs = pendingUploadEntryIDs
    }
}

/// 独立存储于 <baseDirectory>/shared-ledgers/，绝对不触碰主账本 ledger.json（保持 Schema v45 不变）。
/// v3.0 线程安全（NSRecursiveLock）、单本损坏隔离、关闭 prettyPrinted 降低体积与序列化耗时。
public final class SharedLedgerLocalStore: @unchecked Sendable {
    public let baseDirectory: URL
    public var rootDirectory: URL {
        baseDirectory.appendingPathComponent("shared-ledgers", isDirectory: true)
    }

    private let lock = NSRecursiveLock()
    private let fileManager = FileManager.default
    /// 最近一次 listBooks() 检测到损坏的账本 ID（隔离跳过，不拖垮其余正常账本）。
    public private(set) var corruptedBookIDs: [UUID] = []

    public init(baseDirectory: URL) {
        self.baseDirectory = baseDirectory
    }

    private func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    private var indexURL: URL {
        rootDirectory.appendingPathComponent("index.json")
    }

    private var localLinksURL: URL {
        rootDirectory.appendingPathComponent("local-links.json")
    }

    private var invitationsURL: URL {
        rootDirectory.appendingPathComponent("local-invitations.json")
    }

    private var pendingClaimsURL: URL {
        rootDirectory.appendingPathComponent("pending-claims.json")
    }

    private func bookDirectory(for bookID: UUID) -> URL {
        rootDirectory.appendingPathComponent(bookID.uuidString, isDirectory: true)
    }

    private func stateURL(for bookID: UUID) -> URL {
        bookDirectory(for: bookID).appendingPathComponent("state.json")
    }

    private func cursorURL(for bookID: UUID) -> URL {
        bookDirectory(for: bookID).appendingPathComponent("sync-cursor.json")
    }

    private func conflictsURL(for bookID: UUID) -> URL {
        bookDirectory(for: bookID).appendingPathComponent("conflicts.json")
    }

    public func loadIndex(defaultActorID: String = "local-actor") throws -> SharedLedgerIndex {
        lock.lock(); defer { lock.unlock() }
        guard fileManager.fileExists(atPath: indexURL.path) else {
            return SharedLedgerIndex(currentLocalActorID: defaultActorID, bookIDs: [])
        }
        return try makeDecoder().decode(SharedLedgerIndex.self, from: Data(contentsOf: indexURL))
    }

    public func saveIndex(_ index: SharedLedgerIndex) throws {
        lock.lock(); defer { lock.unlock() }
        try ensureDirectory(rootDirectory)
        try writeAtomic(index, to: indexURL)
    }

    public func recordConsumedGroupAA(_ bookID: UUID) throws {
        lock.lock(); defer { lock.unlock() }
        var index = try loadIndex()
        if index.consumedLifetimeGroupAAIDs.insert(bookID).inserted {
            try saveIndex(index)
        }
    }

    public func saveBookState(_ state: SharedLedgerBookState) throws {
        lock.lock(); defer { lock.unlock() }
        let dir = bookDirectory(for: state.book.id)
        try ensureDirectory(dir)
        try writeAtomic(state, to: stateURL(for: state.book.id))

        var index = try loadIndex()
        if !index.bookIDs.contains(state.book.id) {
            index.bookIDs.append(state.book.id)
            index.bookIDs.sort { $0.uuidString < $1.uuidString }
            try saveIndex(index)
        }

        if !fileManager.fileExists(atPath: cursorURL(for: state.book.id).path) {
            try writeAtomic(SharedLedgerSyncCursor(), to: cursorURL(for: state.book.id))
        }
    }

    public func deleteBookDirectory(bookID: UUID) throws {
        lock.lock(); defer { lock.unlock() }
        let dir = bookDirectory(for: bookID)
        if fileManager.fileExists(atPath: dir.path) {
            try fileManager.removeItem(at: dir)
        }
        var index = try loadIndex()
        index.bookIDs.removeAll { $0 == bookID }
        try saveIndex(index)
        let links = try loadLocalAccountLinks().filter { $0.sharedBookID != bookID }
        try ensureDirectory(rootDirectory)
        try writeAtomic(links, to: localLinksURL)
        let claims = try loadPendingRefundClaims().filter { $0.bookID != bookID }
        try writeAtomic(claims, to: pendingClaimsURL)
    }

    public func loadBookState(bookID: UUID) throws -> SharedLedgerBookState? {
        lock.lock(); defer { lock.unlock() }
        let url = stateURL(for: bookID)
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        return try makeDecoder().decode(SharedLedgerBookState.self, from: Data(contentsOf: url))
    }

    public func listBooks() throws -> [SharedLedgerBook] {
        lock.lock(); defer { lock.unlock() }
        let index = try loadIndex()
        var result: [SharedLedgerBook] = []
        var corrupted: [UUID] = []
        for id in index.bookIDs {
            do {
                if let book = try loadBookState(bookID: id)?.book {
                    result.append(book)
                }
            } catch {
                corrupted.append(id)
            }
        }
        corruptedBookIDs = corrupted
        return result
    }

    public func markBookAsLocalReadOnlySnapshot(bookID: UUID, now: Date = Date()) throws {
        lock.lock(); defer { lock.unlock() }
        guard var state = try loadBookState(bookID: bookID) else { return }
        state.book.isLocalReadOnlySnapshot = true
        state.book.updatedAt = now
        try saveBookState(state)
    }

    public func loadSyncCursor(bookID: UUID) throws -> SharedLedgerSyncCursor {
        lock.lock(); defer { lock.unlock() }
        let url = cursorURL(for: bookID)
        guard fileManager.fileExists(atPath: url.path) else {
            return SharedLedgerSyncCursor()
        }
        return try makeDecoder().decode(SharedLedgerSyncCursor.self, from: Data(contentsOf: url))
    }

    public func saveSyncCursor(_ cursor: SharedLedgerSyncCursor, bookID: UUID) throws {
        lock.lock(); defer { lock.unlock() }
        try ensureDirectory(bookDirectory(for: bookID))
        try writeAtomic(cursor, to: cursorURL(for: bookID))
    }

    public func saveConflicts(_ conflicts: [SharedEntryConflict], bookID: UUID) throws {
        lock.lock(); defer { lock.unlock() }
        try ensureDirectory(bookDirectory(for: bookID))
        try writeAtomic(conflicts, to: conflictsURL(for: bookID))
    }

    public func loadConflicts(bookID: UUID) throws -> [SharedEntryConflict] {
        lock.lock(); defer { lock.unlock() }
        let url = conflictsURL(for: bookID)
        guard fileManager.fileExists(atPath: url.path) else { return [] }
        return try makeDecoder().decode([SharedEntryConflict].self, from: Data(contentsOf: url))
    }

    public func loadLocalAccountLinks() throws -> [LocalSharedAccountLink] {
        lock.lock(); defer { lock.unlock() }
        guard fileManager.fileExists(atPath: localLinksURL.path) else { return [] }
        return try makeDecoder().decode([LocalSharedAccountLink].self, from: Data(contentsOf: localLinksURL))
    }

    public func setLocalAccountLink(_ link: LocalSharedAccountLink) throws {
        lock.lock(); defer { lock.unlock() }
        var links = try loadLocalAccountLinks().filter { $0.sharedEntryID != link.sharedEntryID }
        links.append(link)
        links.sort { $0.sharedEntryID.uuidString < $1.sharedEntryID.uuidString }
        try ensureDirectory(rootDirectory)
        try writeAtomic(links, to: localLinksURL)
    }

    public func removeLocalAccountLink(sharedEntryID: UUID) throws {
        lock.lock(); defer { lock.unlock() }
        let links = try loadLocalAccountLinks().filter { $0.sharedEntryID != sharedEntryID }
        try ensureDirectory(rootDirectory)
        try writeAtomic(links, to: localLinksURL)
    }

    public func loadInvitations() throws -> [UUID: String] {
        lock.lock(); defer { lock.unlock() }
        guard fileManager.fileExists(atPath: invitationsURL.path) else { return [:] }
        let raw = try makeDecoder().decode([String: String].self, from: Data(contentsOf: invitationsURL))
        return raw.reduce(into: [UUID: String]()) { result, item in
            if let id = UUID(uuidString: item.key) {
                result[id] = item.value
            }
        }
    }

    public func saveInvitations(_ invitations: [UUID: String]) throws {
        lock.lock(); defer { lock.unlock() }
        try ensureDirectory(rootDirectory)
        let payload = invitations.reduce(into: [String: String]()) { $0[$1.key.uuidString] = $1.value }
        try writeAtomic(payload, to: invitationsURL)
    }

    public func loadPendingRefundClaims() throws -> [SharedPendingRefundClaim] {
        lock.lock(); defer { lock.unlock() }
        guard fileManager.fileExists(atPath: pendingClaimsURL.path) else { return [] }
        return try makeDecoder().decode([SharedPendingRefundClaim].self, from: Data(contentsOf: pendingClaimsURL))
    }

    public func savePendingRefundClaims(_ claims: [SharedPendingRefundClaim]) throws {
        lock.lock(); defer { lock.unlock() }
        try ensureDirectory(rootDirectory)
        try writeAtomic(claims, to: pendingClaimsURL)
    }

    private func ensureDirectory(_ url: URL) throws {
        if !fileManager.fileExists(atPath: url.path) {
            try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
            #if os(iOS)
            try? fileManager.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                ofItemAtPath: url.path
            )
            #endif
        }
    }

    private func writeAtomic<T: Encodable>(_ value: T, to destination: URL) throws {
        let data = try makeEncoder().encode(value)
        let tempURL = destination
            .deletingLastPathComponent()
            .appendingPathComponent(".\(destination.lastPathComponent).tmp-\(UUID().uuidString)")
        defer { try? fileManager.removeItem(at: tempURL) }
        try data.write(to: tempURL, options: [])
        #if os(iOS)
        try? fileManager.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: tempURL.path
        )
        #endif
        if let handle = try? FileHandle(forWritingTo: tempURL) {
            _ = fsync(handle.fileDescriptor)
            try? handle.close()
        }
        if fileManager.fileExists(atPath: destination.path) {
            _ = try fileManager.replaceItemAt(destination, withItemAt: tempURL)
        } else {
            try fileManager.moveItem(at: tempURL, to: destination)
        }
        let dirFD = open(destination.deletingLastPathComponent().path, O_RDONLY)
        if dirFD >= 0 {
            _ = fsync(dirFD)
            close(dirFD)
        }
    }
}
