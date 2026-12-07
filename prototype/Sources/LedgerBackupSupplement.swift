import Foundation
import Darwin

/// The explicitly portable portion of local application data. This is separate
/// from the financial document schema and never includes an entire defaults domain.
public struct LedgerBackupSupplement: Codable {
    public let attachments: [LedgerBackupAssets.Payload]
    public let assetGroupOrder: LedgerBackupGroupOrderSnapshot?
    public let preferences: LedgerLocalPreferenceSnapshot

    public init(attachments: [LedgerBackupAssets.Payload],
         assetGroupOrder: LedgerBackupGroupOrderSnapshot?,
         preferences: LedgerLocalPreferenceSnapshot) {
        self.attachments = attachments
        self.assetGroupOrder = assetGroupOrder
        self.preferences = preferences
    }

    private enum CodingKeys: String, CodingKey { case attachments, assetGroupOrder, preferences }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        // An explicit null means that no group-order sidecar existed. A missing
        // section must not silently turn an incomplete v3 backup into an empty one.
        guard values.contains(.assetGroupOrder) else {
            throw DecodingError.keyNotFound(CodingKeys.assetGroupOrder,
                .init(codingPath: values.codingPath, debugDescription: "Missing asset group order section"))
        }
        attachments = try values.decode([LedgerBackupAssets.Payload].self, forKey: .attachments)
        assetGroupOrder = try values.decodeIfPresent(LedgerBackupGroupOrderSnapshot.self, forKey: .assetGroupOrder)
        preferences = try values.decode(LedgerLocalPreferenceSnapshot.self, forKey: .preferences)
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(attachments, forKey: .attachments)
        if let assetGroupOrder { try values.encode(assetGroupOrder, forKey: .assetGroupOrder) }
        else { try values.encodeNil(forKey: .assetGroupOrder) }
        try values.encode(preferences, forKey: .preferences)
    }

    public func validate(referencedPaths: [String], allowedDefaultGroupKeys: Set<String>) throws {
        try LedgerBackupAssets.validate(attachments, exactReferencedPaths: referencedPaths)
        if let assetGroupOrder {
            try LedgerBackupGroupOrderCodec.validate(assetGroupOrder, allowedDefaultGroupKeys: allowedDefaultGroupKeys)
        }
        try preferences.validate()
    }
}

/// An exclusive final rename avoids replacing a target created after the initial
/// existence check. The caller owns the staged file/directory and its cleanup.
enum LedgerBackupPublication {
    static func moveExclusively(from staged: URL, to destination: URL) throws {
        guard staged.isFileURL, destination.isFileURL else { throw CocoaError(.fileWriteUnsupportedScheme) }
        let result = staged.path.withCString { source in
            destination.path.withCString { target in renamex_np(source, target, UInt32(RENAME_EXCL)) }
        }
        guard result == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno),
                userInfo: [NSLocalizedDescriptionKey: "无法发布独立备份副本，目标可能已存在或不可写。"])
        }
    }
}

struct LedgerBackupDestination {
    let url: URL
    private let parentPath: String
    private let device: dev_t
    private let inode: ino_t

    init(_ requested: URL) throws {
        guard requested.isFileURL, requested.host == nil || requested.host == "" || requested.host == "localhost",
              !requested.lastPathComponent.isEmpty else { throw CocoaError(.fileWriteUnsupportedScheme) }
        let suppliedParent = requested.deletingLastPathComponent().standardizedFileURL
        guard let physical = suppliedParent.path.withCString({ realpath($0, nil) }) else {
            throw CocoaError(.fileWriteNoPermission)
        }
        let resolvedPath = String(cString: physical)
        free(physical)
        let acceptedPath = Self.systemAliasFold(suppliedParent.path)
        guard acceptedPath == Self.systemAliasFold(resolvedPath) else { throw CocoaError(.fileWriteNoPermission) }
        var metadata = stat()
        guard resolvedPath.withCString({ lstat($0, &metadata) }) == 0,
              (metadata.st_mode & S_IFMT) == S_IFDIR else { throw CocoaError(.fileWriteNoPermission) }
        parentPath = resolvedPath
        device = metadata.st_dev
        inode = metadata.st_ino
        url = URL(fileURLWithPath: resolvedPath, isDirectory: true)
            .appendingPathComponent(requested.lastPathComponent, isDirectory: requested.hasDirectoryPath)
    }

    private static func systemAliasFold(_ path: String) -> String {
        // These are macOS system aliases, not caller-created redirections.
        for prefix in ["/tmp", "/var", "/etc"] {
            if path == prefix || path.hasPrefix(prefix + "/") {
                return "/private" + path
            }
        }
        return path
    }

    func validateParent() throws {
        var metadata = stat()
        guard parentPath.withCString({ lstat($0, &metadata) }) == 0,
              (metadata.st_mode & S_IFMT) == S_IFDIR,
              metadata.st_dev == device, metadata.st_ino == inode,
              let physical = parentPath.withCString({ realpath($0, nil) }) else {
            throw CocoaError(.fileWriteNoPermission)
        }
        defer { free(physical) }
        guard String(cString: physical) == parentPath else { throw CocoaError(.fileWriteNoPermission) }
    }
}
