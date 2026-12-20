import CryptoKit
import Darwin
import Foundation
import ImageIO

/// Local backup attachment validation and staging primitives.
/// This type deliberately does not know about backup envelopes or ledger persistence.
public enum LedgerBackupAssets {
    public static let maximumAttachmentBytes = 20 * 1024 * 1024
    public static let maximumTotalBytes = 32 * 1024 * 1024
    public static let maximumAttachmentCount = 1_000
    static let maximumPixelCount = 40_000_000

    public struct Payload: Codable, Equatable, Sendable {
        public let relativePath: String
        public let byteCount: Int
        public let sha256: String
        public let data: Data

        init(relativePath: String, byteCount: Int, sha256: String, data: Data) {
            self.relativePath = relativePath
            self.byteCount = byteCount
            self.sha256 = sha256
            self.data = data
        }
    }

    enum AssetError: Error, LocalizedError, Equatable {
        case unsafePath(String)
        case pathCollision(String)
        case duplicateManifestPath(String)
        case missingReference(String)
        case extraPayload(String)
        case tooManyAttachments
        case attachmentTooLarge(String)
        case totalTooLarge
        case byteCountMismatch(String)
        case hashMismatch(String)
        case missingStorage(String)
        case unsafeStorage(String)
        case notRegularFile(String)
        case unsupportedImageType(String)
        case invalidImage(String)
        case imageTooLarge(String)
        case stagingDirectoryUnavailable
        case stagingDirectoryNotEmpty
        case stagingWriteFailed(String)

        var errorDescription: String? {
            switch self {
            case .unsafePath(let path): return "附件路径不安全：\(path)"
            case .pathCollision(let path): return "附件路径在大小写或 Unicode 规范化后冲突：\(path)"
            case .duplicateManifestPath(let path): return "附件清单包含重复路径：\(path)"
            case .missingReference(let path): return "附件文件缺失：\(path)"
            case .extraPayload(let path): return "备份包含未被流水引用的附件：\(path)"
            case .tooManyAttachments: return "附件数量超过 1000 个上限。"
            case .attachmentTooLarge(let path): return "单个附件超过 20 MiB：\(path)"
            case .totalTooLarge: return "附件总大小超过 32 MiB 上限。"
            case .byteCountMismatch(let path): return "附件长度校验失败：\(path)"
            case .hashMismatch(let path): return "附件 SHA-256 校验失败：\(path)"
            case .missingStorage(let path): return "附件存储位置不存在：\(path)"
            case .unsafeStorage(let path): return "附件位置包含符号链接或无法安全读取：\(path)"
            case .notRegularFile(let path): return "附件不是普通文件：\(path)"
            case .unsupportedImageType(let path): return "仅支持与扩展名匹配的 PNG 或 JPEG 附件：\(path)"
            case .invalidImage(let path): return "附件图像损坏或无法解码：\(path)"
            case .imageTooLarge(let path): return "附件图像像素超过 4000 万上限：\(path)"
            case .stagingDirectoryUnavailable: return "备份暂存目录不可用或不是安全的普通目录。"
            case .stagingDirectoryNotEmpty: return "备份暂存目录必须是空目录。"
            case .stagingWriteFailed(let path): return "无法安全写入附件：\(path)"
            }
        }
    }

    /// Reads only the paths explicitly referenced by the immutable ledger snapshot.
    /// `directory` is the ledger data directory; referenced files live in its
    /// single `attachments/` child directory.
    public static func capture(snapshot referencedPaths: [String], directory: URL) throws -> [Payload] {
        let uniquePaths = try uniqueReferencePaths(referencedPaths)
        guard uniquePaths.count <= maximumAttachmentCount else { throw AssetError.tooManyAttachments }
        guard !uniquePaths.isEmpty else { return [] }

        let canonicalDirectory = directory.standardizedFileURL.resolvingSymlinksInPath()
        let attachmentRoot = canonicalDirectory.appendingPathComponent("attachments", isDirectory: true)
        let rootFD = attachmentRoot.path.withCString { Darwin.open($0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC) }
        guard rootFD >= 0 else {
            if errno == ENOENT { throw AssetError.missingStorage("attachments/") }
            throw AssetError.unsafeStorage("attachments/")
        }
        defer { _ = Darwin.close(rootFD) }

        var payloads: [Payload] = []
        payloads.reserveCapacity(uniquePaths.count)
        var totalBytes = 0
        for path in uniquePaths.sorted() {
            let components = try validatedComponents(path)
            let filename = components.filename
            let data = try readRegularFile(named: filename, fromDirectoryFD: rootFD, relativePath: path)
            guard data.count <= maximumAttachmentBytes else { throw AssetError.attachmentTooLarge(path) }
            let sum = totalBytes.addingReportingOverflow(data.count)
            guard !sum.overflow, sum.partialValue <= maximumTotalBytes else { throw AssetError.totalTooLarge }
            totalBytes = sum.partialValue
            payloads.append(Payload(
                relativePath: path,
                byteCount: data.count,
                sha256: sha256(data),
                data: data
            ))
        }
        try validate(payloads, exactReferencedPaths: referencedPaths)
        return payloads
    }

    /// Requires exact path-set agreement between manifest entries and ledger references.
    /// Duplicate ledger references are harmless; duplicate manifest entries are not.
    public static func validate(_ payloads: [Payload], exactReferencedPaths: [String]) throws {
        let expectedPaths = try uniqueReferencePaths(exactReferencedPaths)
        guard expectedPaths.count <= maximumAttachmentCount,
              payloads.count <= maximumAttachmentCount else { throw AssetError.tooManyAttachments }

        var seenManifestPaths = Set<Data>()
        var manifestKeys: [Data: Data] = [:]
        var imagesToValidate: [(data: Data, filename: String, relativePath: String)] = []
        var totalBytes = 0

        for payload in payloads {
            let components = try validatedComponents(payload.relativePath)
            let pathBytes = Data(payload.relativePath.utf8)
            guard seenManifestPaths.insert(pathBytes).inserted else {
                throw AssetError.duplicateManifestPath(payload.relativePath)
            }
            try insertCollisionKey(for: payload.relativePath, into: &manifestKeys)
            guard payload.byteCount == payload.data.count else {
                throw AssetError.byteCountMismatch(payload.relativePath)
            }
            guard payload.byteCount > 0, payload.byteCount <= maximumAttachmentBytes else {
                throw AssetError.attachmentTooLarge(payload.relativePath)
            }
            let sum = totalBytes.addingReportingOverflow(payload.byteCount)
            guard !sum.overflow, sum.partialValue <= maximumTotalBytes else { throw AssetError.totalTooLarge }
            totalBytes = sum.partialValue
            guard payload.sha256 == sha256(payload.data) else { throw AssetError.hashMismatch(payload.relativePath) }
            imagesToValidate.append((payload.data, components.filename, payload.relativePath))
        }

        let expected = Set(expectedPaths.map { Data($0.utf8) })
        let actual = seenManifestPaths
        if let missing = expected.subtracting(actual).sorted(by: { $0.lexicographicallyPrecedes($1) }).first {
            throw AssetError.missingReference(String(decoding: missing, as: UTF8.self))
        }
        if let extra = actual.subtracting(expected).sorted(by: { $0.lexicographicallyPrecedes($1) }).first {
            throw AssetError.extraPayload(String(decoding: extra, as: UTF8.self))
        }
        for image in imagesToValidate {
            try validateImage(image.data, filename: image.filename, relativePath: image.relativePath)
        }
    }

    /// Writes each validated payload beneath `attachments/` inside a caller-owned,
    /// already-created empty directory. The caller's directory itself is never removed.
    static func stage(_ payloads: [Payload], toOwnedStagingDirectory directory: URL) throws {
        try stageImpl(payloads, toOwnedStagingDirectory: directory, afterFileWritten: nil)
    }

    /// Narrow deterministic failure seam for the standalone rollback test.
    static func stageForTesting(
        _ payloads: [Payload],
        toOwnedStagingDirectory directory: URL,
        afterFileWritten: @escaping (Int) throws -> Void
    ) throws {
        try stageImpl(payloads, toOwnedStagingDirectory: directory, afterFileWritten: afterFileWritten)
    }

    private static func stageImpl(
        _ payloads: [Payload],
        toOwnedStagingDirectory directory: URL,
        afterFileWritten: ((Int) throws -> Void)?
    ) throws {
        let paths = payloads.map(\.relativePath)
        try validate(payloads, exactReferencedPaths: paths)

        let directoryFD = directory.standardizedFileURL.path.withCString {
            Darwin.open($0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard directoryFD >= 0 else { throw AssetError.stagingDirectoryUnavailable }
        defer { _ = Darwin.close(directoryFD) }

        let existing: [String]
        do { existing = try FileManager.default.contentsOfDirectory(atPath: directory.standardizedFileURL.path) }
        catch { throw AssetError.stagingDirectoryUnavailable }
        guard existing.isEmpty else { throw AssetError.stagingDirectoryNotEmpty }
        guard !payloads.isEmpty else { return }

        let createdDirectory = "attachments"
        let mkdirResult = createdDirectory.withCString {
            Darwin.mkdirat(directoryFD, $0, mode_t(0o700))
        }
        guard mkdirResult == 0 else {
            if errno == EEXIST { throw AssetError.stagingDirectoryNotEmpty }
            throw AssetError.stagingWriteFailed("attachments/")
        }

        var attachmentFD: Int32?
        var createdFiles: [String] = []
        var committed = false
        defer {
            if !committed {
                if let attachmentFD {
                    for filename in createdFiles { _ = filename.withCString { Darwin.unlinkat(attachmentFD, $0, 0) } }
                    _ = Darwin.close(attachmentFD)
                }
                _ = createdDirectory.withCString { Darwin.unlinkat(directoryFD, $0, AT_REMOVEDIR) }
            } else if let attachmentFD {
                _ = Darwin.close(attachmentFD)
            }
        }

        let childFD = createdDirectory.withCString {
            Darwin.openat(directoryFD, $0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard childFD >= 0 else { throw AssetError.stagingWriteFailed("attachments/") }
        attachmentFD = childFD

        for (index, payload) in payloads.enumerated() {
            let filename = try validatedComponents(payload.relativePath).filename
            let fileFD = filename.withCString {
                Darwin.openat(childFD, $0, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode_t(0o600))
            }
            guard fileFD >= 0 else { throw AssetError.stagingWriteFailed(payload.relativePath) }
            createdFiles.append(filename)
            defer { _ = Darwin.close(fileFD) }

            do {
                try writeAll(payload.data, to: fileFD, relativePath: payload.relativePath)
                guard Darwin.fsync(fileFD) == 0 else { throw AssetError.stagingWriteFailed(payload.relativePath) }
                try afterFileWritten?(index)
            } catch {
                throw error
            }
        }

        guard Darwin.fsync(childFD) == 0 else { throw AssetError.stagingWriteFailed("attachments/") }
        committed = true
    }

    private struct PathComponents {
        let filename: String
    }

    private static func validatedComponents(_ path: String) throws -> PathComponents {
        guard !path.isEmpty,
              path.utf8.count <= 266,
              !path.hasPrefix("/"),
              !path.contains("\\"),
              !path.contains("\0"),
              !path.contains(":"),
              !path.contains("%") else { throw AssetError.unsafePath(path) }

        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2, parts[0] == "attachments" else { throw AssetError.unsafePath(path) }
        let filename = parts[1]
        guard !filename.isEmpty,
              filename != ".",
              filename != "..",
              filename.utf8.count <= 255,
              filename.rangeOfCharacter(from: .controlCharacters) == nil,
              filename != ".DS_Store" else { throw AssetError.unsafePath(path) }
        let ext = URL(fileURLWithPath: filename).pathExtension.lowercased()
        guard ["png", "jpg", "jpeg"].contains(ext) else { throw AssetError.unsupportedImageType(path) }
        return PathComponents(filename: filename)
    }

    private static func uniqueReferencePaths(_ paths: [String]) throws -> [String] {
        var seen = Set<Data>()
        var collisionKeys: [Data: Data] = [:]
        var output: [String] = []
        for path in paths {
            _ = try validatedComponents(path)
            let pathBytes = Data(path.utf8)
            if seen.contains(pathBytes) { continue }
            try insertCollisionKey(for: path, into: &collisionKeys)
            guard output.count < maximumAttachmentCount else { throw AssetError.tooManyAttachments }
            seen.insert(pathBytes)
            output.append(path)
        }
        return output
    }

    private static func insertCollisionKey(for path: String, into values: inout [Data: Data]) throws {
        let normalized = path.precomposedStringWithCanonicalMapping
        let key = normalized.folding(options: [.caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .precomposedStringWithCanonicalMapping
        let keyBytes = Data(key.utf8)
        let pathBytes = Data(path.utf8)
        if let previousBytes = values[keyBytes], previousBytes != pathBytes { throw AssetError.pathCollision(path) }
        values[keyBytes] = pathBytes
    }

    private static func readRegularFile(named filename: String, fromDirectoryFD directoryFD: Int32, relativePath: String) throws -> Data {
        let fileFD = filename.withCString {
            Darwin.openat(directoryFD, $0, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        }
        guard fileFD >= 0 else {
            if errno == ENOENT { throw AssetError.missingReference(relativePath) }
            throw AssetError.unsafeStorage(relativePath)
        }
        defer { _ = Darwin.close(fileFD) }

        var info = stat()
        guard Darwin.fstat(fileFD, &info) == 0 else { throw AssetError.unsafeStorage(relativePath) }
        guard (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) else { throw AssetError.notRegularFile(relativePath) }
        guard info.st_size > 0 else { throw AssetError.invalidImage(relativePath) }
        guard info.st_size <= off_t(maximumAttachmentBytes) else { throw AssetError.attachmentTooLarge(relativePath) }
        let expectedSize = Int(info.st_size)

        var data = Data(count: expectedSize)
        try data.withUnsafeMutableBytes { buffer in
            guard let base = buffer.baseAddress else { throw AssetError.invalidImage(relativePath) }
            var offset = 0
            while offset < expectedSize {
                let count = Darwin.read(fileFD, base.advanced(by: offset), expectedSize - offset)
                if count < 0 {
                    if errno == EINTR { continue }
                    throw AssetError.unsafeStorage(relativePath)
                }
                guard count > 0 else { throw AssetError.unsafeStorage(relativePath) }
                offset += count
            }
        }
        var extra: UInt8 = 0
        let extraCount = Darwin.read(fileFD, &extra, 1)
        guard extraCount == 0 else { throw AssetError.unsafeStorage(relativePath) }
        var finalInfo = stat()
        guard Darwin.fstat(fileFD, &finalInfo) == 0, finalInfo.st_size == info.st_size else {
            throw AssetError.unsafeStorage(relativePath)
        }
        return data
    }

    private static func validateImage(_ data: Data, filename: String, relativePath: String) throws {
        let pngSignature: [UInt8] = [137, 80, 78, 71, 13, 10, 26, 10]
        let hasPNGSignature = data.count >= pngSignature.count &&
            pngSignature.indices.allSatisfy { data[$0] == pngSignature[$0] }
        if hasPNGSignature {
            guard data.count >= 29,
                  readUInt32BE(data, at: 8) == 13,
                  data[12] == 73, data[13] == 72, data[14] == 68, data[15] == 82 else {
                throw AssetError.invalidImage(relativePath)
            }
            let width = Int(readUInt32BE(data, at: 16))
            let height = Int(readUInt32BE(data, at: 20))
            try validatePixelCount(width: width, height: height, relativePath: relativePath)
        }

        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) == 1,
              let type = CGImageSourceGetType(source) as String? else {
            throw AssetError.invalidImage(relativePath)
        }

        let fileExtension = URL(fileURLWithPath: filename).pathExtension.lowercased()
        if type == "public.png" {
            guard fileExtension == "png" else { throw AssetError.unsupportedImageType(relativePath) }
        } else if type == "public.jpeg" {
            guard fileExtension == "jpg" || fileExtension == "jpeg" else { throw AssetError.unsupportedImageType(relativePath) }
        } else {
            throw AssetError.unsupportedImageType(relativePath)
        }

        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              width > 0, height > 0 else { throw AssetError.invalidImage(relativePath) }
        try validatePixelCount(width: width, height: height, relativePath: relativePath)
        let validDimensions: Bool = autoreleasepool {
            guard let decoded = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary) else {
                return false
            }
            return decoded.width == width && decoded.height == height
        }
        guard validDimensions else {
            throw AssetError.invalidImage(relativePath)
        }
    }

    private static func validatePixelCount(width: Int, height: Int, relativePath: String) throws {
        guard width > 0, height > 0 else { throw AssetError.invalidImage(relativePath) }
        let pixelCount = width.multipliedReportingOverflow(by: height)
        guard !pixelCount.overflow, pixelCount.partialValue <= maximumPixelCount else {
            throw AssetError.imageTooLarge(relativePath)
        }
    }

    private static func readUInt32BE(_ data: Data, at offset: Int) -> UInt32 {
        (UInt32(data[offset]) << 24) |
        (UInt32(data[offset + 1]) << 16) |
        (UInt32(data[offset + 2]) << 8) |
        UInt32(data[offset + 3])
    }

    private static func writeAll(_ data: Data, to fileFD: Int32, relativePath: String) throws {
        try data.withUnsafeBytes { buffer in
            guard let base = buffer.baseAddress else { throw AssetError.stagingWriteFailed(relativePath) }
            var offset = 0
            while offset < buffer.count {
                let count = Darwin.write(fileFD, base.advanced(by: offset), buffer.count - offset)
                if count < 0 {
                    if errno == EINTR { continue }
                    throw AssetError.stagingWriteFailed(relativePath)
                }
                guard count > 0 else { throw AssetError.stagingWriteFailed(relativePath) }
                offset += count
            }
        }
    }

    private static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
