import Foundation
#if canImport(AppKit)
import AppKit
#endif
import Darwin
import ImageIO
import UniformTypeIdentifiers

/// Local image downsampling choices. These bounds are ApolloCost implementation limits,
/// not recovered iCost quality thresholds. Existing saved images are never recompressed.
public enum LedgerImageQuality: String, CaseIterable, Sendable {
    case low = "较低"
    case standard = "标准"
    case clear = "清晰"

    public static func normalized(_ value: String?) -> LedgerImageQuality {
        value.flatMap(Self.init(rawValue:)) ?? .standard
    }

    public var maximumPixelSize: Int {
        switch self {
        case .low: return 1280
        case .standard: return 2560
        case .clear: return 4096
        }
    }
}

public enum LedgerImageSelection: Identifiable, Equatable {
    case existing(String)
    case file(URL)
    public var id: String { switch self { case .existing(let path): return "existing:" + path; case .file(let url): return "file:" + url.absoluteString } }
}

struct PreparedLedgerImages {
    let paths: [String]
    let created: [URL]
    let createdDirectory: URL?

    func rollback() {
        for url in created { try? FileManager.default.removeItem(at: url) }
        if let createdDirectory {
            // Remove only an empty directory created by this attempt.
            _ = createdDirectory.path.withCString { Darwin.rmdir($0) }
        }
    }
}

public struct LedgerImageStorage {
    public static let maximumAttachmentCount = 3
    let directory: URL
    /// Only collect paths released by this transaction. Other UUID files may be
    /// staged by a concurrent writer, or owned by a separate restored copy.
    func removeReleasedImages(_ previous: Set<String>, retaining current: Set<String>) {
        let retained = Set(current.map { $0.lowercased() })
        let released = previous.filter { !retained.contains($0.lowercased()) }
        guard !released.isEmpty else { return }
        let root = Darwin.open(directory.path, O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC | O_RDONLY)
        guard root >= 0 else { return }
        defer { Darwin.close(root) }
        let folder = Darwin.openat(root, "attachments", O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC | O_RDONLY)
        guard folder >= 0 else { return }
        defer { Darwin.close(folder) }
        for path in released {
            guard path.hasPrefix("attachments/"), path.hasSuffix(".png") else { continue }
            let name = String(path.dropFirst("attachments/".count))
            guard let uuid = UUID(uuidString: String(name.dropLast(4))),
                  name.lowercased() == uuid.uuidString.lowercased() + ".png" else { continue }
            let fd = Darwin.openat(folder, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else { continue }
            defer { Darwin.close(fd) }
            var file = stat(), link = stat()
            guard fstat(fd, &file) == 0, file.st_mode & S_IFMT == S_IFREG, file.st_nlink == 1,
                  fstatat(folder, name, &link, AT_SYMLINK_NOFOLLOW) == 0,
                  link.st_dev == file.st_dev, link.st_ino == file.st_ino else { continue }
            _ = unlinkat(folder, name, 0)
        }
    }

    public func ownedURL(_ path: String) -> URL? {
        guard path.hasPrefix("attachments/"), !path.contains(".."), !path.hasPrefix("/") else { return nil }
        let base = directory.resolvingSymlinksInPath().standardizedFileURL
        let expected = base.appendingPathComponent("attachments", isDirectory: true).standardizedFileURL
        let root = expected.resolvingSymlinksInPath().standardizedFileURL
        guard root.path == expected.path else { return nil }
        let url = base.appendingPathComponent(path).resolvingSymlinksInPath().standardizedFileURL
        guard url.deletingLastPathComponent().path == root.path else { return nil }
        return url
    }
    public func decoded(_ url: URL, quality: LedgerImageQuality = .standard) throws -> CGImage {
        guard url.isFileURL else { throw failure("请选择本机图片文件。") }
        let access = url.startAccessingSecurityScopedResource(); defer { if access { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        let byteLimit = LedgerBackupAssets.maximumAttachmentBytes
        guard values.isRegularFile == true, (values.fileSize ?? Int.max) <= byteLimit else { throw failure("每张图片不能超过20MB。") }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard data.count <= byteLimit,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int, let height = props[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 40_000_000 / height,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: quality.maximumPixelSize] as CFDictionary)
        else { throw failure("这不是可读取的图片，请重新选择。") }
        return image
    }
    public func thumbnailCGImage(_ selection: LedgerImageSelection) -> CGImage? {
        let url: URL?
        switch selection { case .existing(let path): url = ownedURL(path); case .file(let selected): url = selected }
        guard let url else { return nil }
        return try? decoded(url)
    }
    #if canImport(AppKit)
    func thumbnail(_ selection: LedgerImageSelection) -> NSImage? {
        guard let cg = thumbnailCGImage(selection) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }
    #endif
    func prepare(_ selections: [LedgerImageSelection], allowedExisting: [String], quality: LedgerImageQuality = .standard) throws -> PreparedLedgerImages {
        guard selections.count <= Self.maximumAttachmentCount else { throw failure("最多选择3张图片。") }
        guard Set(selections.map(\.id)).count == selections.count else { throw failure("不能重复选择同一张图片。") }
        var paths: [String] = [], created: [URL] = []
        var createdDirectory: URL?
        do {
            for selection in selections {
                switch selection {
                case .existing(let path):
                    guard allowedExisting.contains(path) else { throw failure("图片不属于当前账单。") }
                    // Preserve an imported legacy reference without reading arbitrary paths.
                    paths.append(path)
                case .file(let url):
                    let cg = try decoded(url, quality: quality)
                    let path = "attachments/" + UUID().uuidString + ".png"
                    guard let destination = ownedURL(path) else { throw failure("图片保存位置无效。") }
                    let buffer = NSMutableData()
                    guard let writer = CGImageDestinationCreateWithData(buffer, UTType.png.identifier as CFString, 1, nil) else { throw failure("图片转换失败。") }
                    CGImageDestinationAddImage(writer, cg, nil)
                    guard CGImageDestinationFinalize(writer) else { throw failure("图片转换失败。") }
                    if buffer.length > LedgerBackupAssets.maximumAttachmentBytes {
                        throw failure("图片转换后超过20MB，请降低清晰度或选择较小的图片。")
                    }
                    let parent = destination.deletingLastPathComponent()
                    if createdDirectory == nil {
                        if parent.path.withCString({ Darwin.mkdir($0, mode_t(0o700)) }) == 0 {
                            createdDirectory = parent
                        } else if errno != EEXIST {
                            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
                        }
                    }
                    try (buffer as Data).write(to: destination, options: .atomic)
                    created.append(destination); paths.append(path)
                }
            }
            return PreparedLedgerImages(paths: paths, created: created, createdDirectory: createdDirectory)
        } catch {
            PreparedLedgerImages(paths: [], created: created, createdDirectory: createdDirectory).rollback()
            throw error
        }
    }
    private func failure(_ message: String) -> Error { NSError(domain: "ApolloCost.Images", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
}
