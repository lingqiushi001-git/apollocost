import Darwin
import Foundation

public struct SharedLedgerIndex: Codable, Equatable, Sendable {
    public var currentLocalActorID: String
    public var bookIDs: [UUID]

    public init(currentLocalActorID: String, bookIDs: [UUID] = []) {
        self.currentLocalActorID = currentLocalActorID
        self.bookIDs = bookIDs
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
public final class SharedLedgerLocalStore: @unchecked Sendable {
    public let baseDirectory: URL
    public var rootDirectory: URL {
        baseDirectory.appendingPathComponent("shared-ledgers", isDirectory: true)
    }

    private let fileManager = FileManager.default
    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()
    private let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    public init(baseDirectory: URL) {
        self.baseDirectory = baseDirectory
    }

    private var indexURL: URL {
        rootDirectory.appendingPathComponent("index.json")
    }

    private var localLinksURL: URL {
        rootDirectory.appendingPathComponent("local-links.json")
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
        guard fileManager.fileExists(atPath: indexURL.path) else {
            return SharedLedgerIndex(currentLocalActorID: defaultActorID, bookIDs: [])
        }
        return try decoder.decode(SharedLedgerIndex.self, from: Data(contentsOf: indexURL))
    }

    public func saveIndex(_ index: SharedLedgerIndex) throws {
        try ensureDirectory(rootDirectory)
        try writeAtomic(index, to: indexURL)
    }

    public func saveBookState(_ state: SharedLedgerBookState) throws {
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

    public func loadBookState(bookID: UUID) throws -> SharedLedgerBookState? {
        let url = stateURL(for: bookID)
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        return try decoder.decode(SharedLedgerBookState.self, from: Data(contentsOf: url))
    }

    public func listBooks() throws -> [SharedLedgerBook] {
        let index = try loadIndex()
        return try index.bookIDs.compactMap { try loadBookState(bookID: $0)?.book }
    }

    public func markBookAsLocalReadOnlySnapshot(bookID: UUID, now: Date = Date()) throws {
        guard var state = try loadBookState(bookID: bookID) else { return }
        state.book.isLocalReadOnlySnapshot = true
        state.book.updatedAt = now
        try saveBookState(state)
    }

    public func loadSyncCursor(bookID: UUID) throws -> SharedLedgerSyncCursor {
        let url = cursorURL(for: bookID)
        guard fileManager.fileExists(atPath: url.path) else {
            return SharedLedgerSyncCursor()
        }
        return try decoder.decode(SharedLedgerSyncCursor.self, from: Data(contentsOf: url))
    }

    public func saveSyncCursor(_ cursor: SharedLedgerSyncCursor, bookID: UUID) throws {
        try ensureDirectory(bookDirectory(for: bookID))
        try writeAtomic(cursor, to: cursorURL(for: bookID))
    }

    public func saveConflicts(_ conflicts: [SharedEntryConflict], bookID: UUID) throws {
        try ensureDirectory(bookDirectory(for: bookID))
        try writeAtomic(conflicts, to: conflictsURL(for: bookID))
    }

    public func loadConflicts(bookID: UUID) throws -> [SharedEntryConflict] {
        let url = conflictsURL(for: bookID)
        guard fileManager.fileExists(atPath: url.path) else { return [] }
        return try decoder.decode([SharedEntryConflict].self, from: Data(contentsOf: url))
    }

    public func loadLocalAccountLinks() throws -> [LocalSharedAccountLink] {
        guard fileManager.fileExists(atPath: localLinksURL.path) else { return [] }
        return try decoder.decode([LocalSharedAccountLink].self, from: Data(contentsOf: localLinksURL))
    }

    public func setLocalAccountLink(_ link: LocalSharedAccountLink) throws {
        var links = try loadLocalAccountLinks().filter { $0.sharedEntryID != link.sharedEntryID }
        links.append(link)
        links.sort { $0.sharedEntryID.uuidString < $1.sharedEntryID.uuidString }
        try ensureDirectory(rootDirectory)
        try writeAtomic(links, to: localLinksURL)
    }

    public func removeLocalAccountLink(sharedEntryID: UUID) throws {
        let links = try loadLocalAccountLinks().filter { $0.sharedEntryID != sharedEntryID }
        try ensureDirectory(rootDirectory)
        try writeAtomic(links, to: localLinksURL)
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
        let data = try encoder.encode(value)
        let tempURL = destination
            .deletingLastPathComponent()
            .appendingPathComponent(".\(destination.lastPathComponent).tmp-\(UUID().uuidString)")
        try data.write(to: tempURL, options: [])
        if let handle = try? FileHandle(forWritingTo: tempURL) {
            _ = fsync(handle.fileDescriptor)
            try? handle.close()
        }
        if fileManager.fileExists(atPath: destination.path) {
            _ = try fileManager.replaceItemAt(destination, withItemAt: tempURL)
        } else {
            try fileManager.moveItem(at: tempURL, to: destination)
        }
    }
}
