import Foundation

/// A presentation preference snapshot, independent of the financial ledger.
/// Canonical but stale book/group IDs are retained without reordering or repair.
public struct LedgerBackupGroupOrderSnapshot: Codable, Equatable {
    public var version: Int
    public var byBook: [String: [String]]

    public init(version: Int = 1, byBook: [String: [String]]) {
        self.version = version
        self.byBook = byBook
    }
}

enum LedgerBackupGroupOrderError: LocalizedError, Equatable {
    case unsupportedVersion(Int)
    case tooManyBooks(Int)
    case invalidBookID(String)
    case tooManyGroupKeys(bookID: String, count: Int)
    case duplicateGroupKeys(bookID: String)
    case invalidGroupKey(bookID: String, key: String)
    case tooManyBytes(Int)

    var errorDescription: String? {
        switch self {
        case .unsupportedVersion(let version):
            return "分组顺序版本不受支持：\(version)。"
        case .tooManyBooks(let count):
            return "分组顺序超过512个账本：\(count)。"
        case .invalidBookID(let id):
            return "分组顺序的账本标识不是规范UUID：\(id)。"
        case .tooManyGroupKeys(let id, let count):
            return "账本\(id)的分组顺序超过512项：\(count)。"
        case .duplicateGroupKeys(let id):
            return "账本\(id)的分组顺序包含重复项。"
        case .invalidGroupKey(let id, let key):
            return "账本\(id)包含无效分组标识：\(key)。"
        case .tooManyBytes(let count):
            return "分组顺序内容超过256 KiB：\(count)字节。"
        }
    }
}

public enum LedgerBackupGroupOrderCodec {
    public static let maximumBytes = 256 * 1024

    /// Matches the existing Store's isValid predicate. Byte limits are applied
    /// to the actual input/output in decode/encode, not a hypothetical re-encoding.
    public static func validate(
        _ snapshot: LedgerBackupGroupOrderSnapshot,
        allowedDefaultGroupKeys: Set<String>
    ) throws {
        guard snapshot.version == 1 else {
            throw LedgerBackupGroupOrderError.unsupportedVersion(snapshot.version)
        }
        guard snapshot.byBook.count <= 512 else {
            throw LedgerBackupGroupOrderError.tooManyBooks(snapshot.byBook.count)
        }
        for (bookID, keys) in snapshot.byBook {
            guard UUID(uuidString: bookID)?.uuidString == bookID else {
                throw LedgerBackupGroupOrderError.invalidBookID(bookID)
            }
            guard keys.count <= 512 else {
                throw LedgerBackupGroupOrderError.tooManyGroupKeys(bookID: bookID, count: keys.count)
            }
            guard Set(keys).count == keys.count else {
                throw LedgerBackupGroupOrderError.duplicateGroupKeys(bookID: bookID)
            }
            for key in keys {
                guard allowedDefaultGroupKeys.contains(key) || UUID(uuidString: key)?.uuidString == key else {
                    throw LedgerBackupGroupOrderError.invalidGroupKey(bookID: bookID, key: key)
                }
            }
        }
    }

    public static func encode(
        _ snapshot: LedgerBackupGroupOrderSnapshot,
        allowedDefaultGroupKeys: Set<String>
    ) throws -> Data {
        try validate(snapshot, allowedDefaultGroupKeys: allowedDefaultGroupKeys)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let bytes = try encoder.encode(snapshot)
        try validateByteCount(bytes.count)
        return bytes
    }

    public static func decode(
        _ bytes: Data,
        allowedDefaultGroupKeys: Set<String>
    ) throws -> LedgerBackupGroupOrderSnapshot {
        try validateByteCount(bytes.count)
        // Both nonoptional fields are required by synthesized Decodable.
        // In particular, an omitted version/byBook never becomes a default.
        let snapshot = try JSONDecoder().decode(LedgerBackupGroupOrderSnapshot.self, from: bytes)
        try validate(snapshot, allowedDefaultGroupKeys: allowedDefaultGroupKeys)
        return snapshot
    }

    private static func validateByteCount(_ count: Int) throws {
        guard count <= maximumBytes else {
            throw LedgerBackupGroupOrderError.tooManyBytes(count)
        }
    }

    public static func loadIfPresent(
        fromFileAt url: URL,
        allowedDefaultGroupKeys: Set<String> = Set(LedgerAccountType.groups + ["投资账户", "借贷账户"])
    ) throws -> LedgerBackupGroupOrderSnapshot? {
        var metadata = stat()
        guard url.path.withCString({ lstat($0, &metadata) }) == 0 else {
            let code = errno
            if code == ENOENT { return nil }
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        guard metadata.st_mode & S_IFMT == S_IFREG, metadata.st_size <= Int64(maximumBytes) else {
            throw LedgerBackupGroupOrderError.tooManyBytes(Int(clamping: metadata.st_size))
        }
        return try decode(Data(contentsOf: url), allowedDefaultGroupKeys: allowedDefaultGroupKeys)
    }
}
