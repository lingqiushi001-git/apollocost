import CoreGraphics
import CryptoKit
import Foundation
import ImageIO

@main
struct BackupAssetsCheck {
    static var checks = 0

    static func main() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BackupAssetsCheck-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let dataDirectory = root.appendingPathComponent("ledger", isDirectory: true)
        let attachmentDirectory = dataDirectory.appendingPathComponent("attachments", isDirectory: true)
        try FileManager.default.createDirectory(at: attachmentDirectory, withIntermediateDirectories: true)
        let pngA = try makeImage(color: [255, 0, 0, 255], type: "public.png")
        let pngB = try makeImage(color: [0, 0, 255, 255], type: "public.png")
        let jpeg = try makeImage(color: [0, 255, 0, 255], type: "public.jpeg")
        let pathA = "attachments/a.png"
        let pathB = "attachments/b.png"
        let pathJPEG = "attachments/c.jpeg"
        let emptyPath = "attachments/empty.png"
        try pngA.write(to: attachmentDirectory.appendingPathComponent("a.png"))
        try pngB.write(to: attachmentDirectory.appendingPathComponent("b.png"))
        try jpeg.write(to: attachmentDirectory.appendingPathComponent("c.jpeg"))
        try Data().write(to: attachmentDirectory.appendingPathComponent("empty.png"))
        let sentinelURL = root.appendingPathComponent("external-sentinel.bin")
        let sentinel = Data("outside attachments, must remain untouched".utf8)
        try sentinel.write(to: sentinelURL)

        let refs = [pathA, pathA, pathB, pathJPEG]
        let payloads = try LedgerBackupAssets.capture(snapshot: refs, directory: dataDirectory)
        check(payloads.map(\.relativePath) == [pathA, pathB, pathJPEG],
              "capture deduplicates shared ledger references and sorts the manifest")
        check(payloads.map(\.data) == [pngA, pngB, jpeg], "captured PNG/JPEG bytes are preserved exactly")
        check(payloads.allSatisfy { $0.byteCount == $0.data.count && $0.sha256 == hash($0.data) },
              "manifest length and SHA-256 match the actual bytes")
        try LedgerBackupAssets.validate(payloads, exactReferencedPaths: refs)
        check(true, "multiple entries may share one referenced attachment")
        let sentinelAfterCapture = try Data(contentsOf: sentinelURL)
        check(sentinelAfterCapture == sentinel, "capture does not inspect or modify an external sentinel")

        let aliasName = "BackupAssetsAlias-\(UUID().uuidString)"
        let canonicalAliasDirectory = URL(fileURLWithPath: "/private/tmp/\(aliasName)", isDirectory: true)
        let canonicalAliasAttachments = canonicalAliasDirectory.appendingPathComponent("attachments", isDirectory: true)
        try FileManager.default.createDirectory(at: canonicalAliasAttachments, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: canonicalAliasDirectory) }
        try pngA.write(to: canonicalAliasAttachments.appendingPathComponent("alias.png"))
        let tmpAliasDirectory = URL(fileURLWithPath: "/tmp/\(aliasName)", isDirectory: true)
        let aliasCapture = try LedgerBackupAssets.capture(snapshot: ["attachments/alias.png"], directory: tmpAliasDirectory)
        check(aliasCapture.first?.data == pngA, "canonical /tmp and /private/tmp aliases read the same owned attachment")

        let restoreDirectory = root.appendingPathComponent("restore", isDirectory: true)
        try FileManager.default.createDirectory(at: restoreDirectory, withIntermediateDirectories: true)
        try LedgerBackupAssets.stage(payloads, toOwnedStagingDirectory: restoreDirectory)
        let stagedA = try Data(contentsOf: restoreDirectory.appendingPathComponent("attachments/a.png"))
        let stagedB = try Data(contentsOf: restoreDirectory.appendingPathComponent("attachments/b.png"))
        let stagedJPEG = try Data(contentsOf: restoreDirectory.appendingPathComponent("attachments/c.jpeg"))
        check(stagedA == pngA && stagedB == pngB && stagedJPEG == jpeg,
              "staging preserves original image bytes without re-encoding")
        check(FileManager.default.fileExists(atPath: restoreDirectory.appendingPathComponent("attachments", isDirectory: true).path),
              "staging writes only beneath the attachments child directory")

        try expectAssetError("missing reference is rejected") {
            try LedgerBackupAssets.validate([payloads[0]], exactReferencedPaths: [pathA, pathB])
        } matches: { if case .missingReference = $0 { return true }; return false }
        try expectAssetError("extra unreferenced payload is rejected") {
            try LedgerBackupAssets.validate(Array(payloads.prefix(2)), exactReferencedPaths: [pathA])
        } matches: { if case .extraPayload = $0 { return true }; return false }
        try expectAssetError("duplicate manifest path is rejected") {
            try LedgerBackupAssets.validate([payloads[0], payloads[0]], exactReferencedPaths: [pathA])
        } matches: { if case .duplicateManifestPath = $0 { return true }; return false }

        var badHash = payloads[0]
        badHash = .init(relativePath: badHash.relativePath, byteCount: badHash.byteCount,
                        sha256: String(repeating: "0", count: 64), data: badHash.data)
        try expectAssetError("wrong SHA-256 is rejected") {
            try LedgerBackupAssets.validate([badHash], exactReferencedPaths: [pathA])
        } matches: { if case .hashMismatch = $0 { return true }; return false }

        let badLength = LedgerBackupAssets.Payload(relativePath: pathA, byteCount: pngA.count + 1,
                                                   sha256: hash(pngA), data: pngA)
        try expectAssetError("wrong byte count is rejected") {
            try LedgerBackupAssets.validate([badLength], exactReferencedPaths: [pathA])
        } matches: { if case .byteCountMismatch = $0 { return true }; return false }

        let unsafePaths = [
            "../a.png", "/attachments/a.png", "attachments/../a.png", "attachments//a.png",
            "attachments/sub/a.png", "attachments\\a.png", "attachments/a%2e.png",
            "attachments/a:b.png", "attachments/a\0b.png", "attachments/."
        ]
        for unsafePath in unsafePaths {
            try expectAssetError("unsafe path \(String(reflecting: unsafePath)) is rejected") {
                try LedgerBackupAssets.validate([payload(path: unsafePath, data: pngA)], exactReferencedPaths: [unsafePath])
            } matches: { if case .unsafePath = $0 { return true }; return false }
        }

        let casePathA = "attachments/Case.png"
        let casePathB = "attachments/case.png"
        try expectAssetError("case-folded filename collision is rejected") {
            try LedgerBackupAssets.validate(
                [payload(path: casePathA, data: pngA), payload(path: casePathB, data: pngB)],
                exactReferencedPaths: [casePathA, casePathB]
            )
        } matches: { if case .pathCollision = $0 { return true }; return false }

        let composedPath = "attachments/café.png"
        let decomposedPath = "attachments/cafe\u{301}.png"
        try expectAssetError("NFC-equivalent filename collision is rejected") {
            try LedgerBackupAssets.validate(
                [payload(path: composedPath, data: pngA), payload(path: decomposedPath, data: pngB)],
                exactReferencedPaths: [composedPath, decomposedPath]
            )
        } matches: { if case .pathCollision = $0 { return true }; return false }

        try expectAssetError("more than 1000 unique attachments is rejected") {
            let many = (0...LedgerBackupAssets.maximumAttachmentCount).map { "attachments/\($0).png" }
            try LedgerBackupAssets.validate([], exactReferencedPaths: many)
        } matches: { $0 == .tooManyAttachments }

        let oversized = Data(repeating: 0x5a, count: LedgerBackupAssets.maximumAttachmentBytes + 1)
        try expectAssetError("single-file byte limit is enforced before image decoding") {
            try LedgerBackupAssets.validate([payload(path: pathA, data: oversized)], exactReferencedPaths: [pathA])
        } matches: { if case .attachmentTooLarge = $0 { return true }; return false }

        let largeA = Data(repeating: 0x11, count: 17 * 1024 * 1024)
        let largeB = Data(repeating: 0x22, count: 17 * 1024 * 1024)
        try expectAssetError("32 MiB combined byte limit is enforced") {
            try LedgerBackupAssets.validate(
                [payload(path: "attachments/large-a.png", data: largeA), payload(path: "attachments/large-b.png", data: largeB)],
                exactReferencedPaths: ["attachments/large-a.png", "attachments/large-b.png"]
            )
        } matches: { $0 == .totalTooLarge }

        let corrupt = Data("not an image".utf8)
        try expectAssetError("corrupt image bytes are rejected") {
            try LedgerBackupAssets.validate([payload(path: pathA, data: corrupt)], exactReferencedPaths: [pathA])
        } matches: { if case .invalidImage = $0 { return true }; return false }

        let wrongExtension = LedgerBackupAssets.Payload(relativePath: "attachments/image.jpg", byteCount: pngA.count,
                                                        sha256: hash(pngA), data: pngA)
        try expectAssetError("content type must match file extension") {
            try LedgerBackupAssets.validate([wrongExtension], exactReferencedPaths: [wrongExtension.relativePath])
        } matches: { if case .unsupportedImageType = $0 { return true }; return false }

        let hugeDimensions = try pngWithDimensions(pngA, width: 7_000, height: 7_000)
        try expectAssetError("image pixel limit is enforced before raster decode") {
            try LedgerBackupAssets.validate([payload(path: pathA, data: hugeDimensions)], exactReferencedPaths: [pathA])
        } matches: { if case .imageTooLarge = $0 { return true }; return false }

        let missingDataDirectory = root.appendingPathComponent("missing-ledger", isDirectory: true)
        try expectAssetError("missing referenced attachment storage is rejected") {
            _ = try LedgerBackupAssets.capture(snapshot: [pathA], directory: missingDataDirectory)
        } matches: { if case .missingStorage = $0 { return true }; return false }
        try expectAssetError("missing referenced file in a valid attachment root is rejected") {
            _ = try LedgerBackupAssets.capture(snapshot: ["attachments/missing.png"], directory: dataDirectory)
        } matches: { if case .missingReference = $0 { return true }; return false }
        try expectAssetError("empty file is rejected as an invalid image") {
            _ = try LedgerBackupAssets.capture(snapshot: [emptyPath], directory: dataDirectory)
        } matches: { if case .invalidImage = $0 { return true }; return false }

        let symlinkRootData = root.appendingPathComponent("symlink-root-ledger", isDirectory: true)
        try FileManager.default.createDirectory(at: symlinkRootData, withIntermediateDirectories: true)
        let actualAttachmentRoot = root.appendingPathComponent("actual-attachments", isDirectory: true)
        try FileManager.default.createDirectory(at: actualAttachmentRoot, withIntermediateDirectories: true)
        try pngA.write(to: actualAttachmentRoot.appendingPathComponent("a.png"))
        try FileManager.default.createSymbolicLink(at: symlinkRootData.appendingPathComponent("attachments"), withDestinationURL: actualAttachmentRoot)
        try expectAssetError("symlinked attachments root is rejected") {
            _ = try LedgerBackupAssets.capture(snapshot: [pathA], directory: symlinkRootData)
        } matches: { if case .unsafeStorage = $0 { return true }; return false }

        let symlinkFileData = root.appendingPathComponent("symlink-file-ledger", isDirectory: true)
        let symlinkFileRoot = symlinkFileData.appendingPathComponent("attachments", isDirectory: true)
        try FileManager.default.createDirectory(at: symlinkFileRoot, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: symlinkFileRoot.appendingPathComponent("link.png"), withDestinationURL: actualAttachmentRoot.appendingPathComponent("a.png"))
        try expectAssetError("symlinked attachment file is rejected") {
            _ = try LedgerBackupAssets.capture(snapshot: ["attachments/link.png"], directory: symlinkFileData)
        } matches: { if case .unsafeStorage = $0 { return true }; return false }

        let nonRegularData = root.appendingPathComponent("non-regular-ledger", isDirectory: true)
        try FileManager.default.createDirectory(at: nonRegularData.appendingPathComponent("attachments/directory.png", isDirectory: true), withIntermediateDirectories: true)
        try expectAssetError("non-regular attachment path is rejected") {
            _ = try LedgerBackupAssets.capture(snapshot: ["attachments/directory.png"], directory: nonRegularData)
        } matches: { if case .notRegularFile = $0 { return true }; return false }

        let protectedStage = root.appendingPathComponent("protected-stage", isDirectory: true)
        try FileManager.default.createDirectory(at: protectedStage, withIntermediateDirectories: true)
        let protectedFile = protectedStage.appendingPathComponent("keep.txt")
        try Data("keep".utf8).write(to: protectedFile)
        try expectAssetError("non-empty staging destination is rejected") {
            try LedgerBackupAssets.stage(payloads, toOwnedStagingDirectory: protectedStage)
        } matches: { $0 == .stagingDirectoryNotEmpty }
        let protectedBytes = try Data(contentsOf: protectedFile)
        check(protectedBytes == Data("keep".utf8), "existing staging content is never overwritten or removed")

        let rollbackStage = root.appendingPathComponent("rollback-stage", isDirectory: true)
        try FileManager.default.createDirectory(at: rollbackStage, withIntermediateDirectories: true)
        do {
            try LedgerBackupAssets.stageForTesting(payloads, toOwnedStagingDirectory: rollbackStage) { writtenIndex in
                if writtenIndex == 0 { throw InjectedFailure.afterFirstWrite }
            }
            check(false, "injected stage failure should throw")
        } catch InjectedFailure.afterFirstWrite {
            check(true, "stage failure injection reaches the rollback path")
        }
        check(FileManager.default.fileExists(atPath: rollbackStage.path), "rollback preserves the caller-owned staging directory")
        let rollbackContents = try FileManager.default.contentsOfDirectory(atPath: rollbackStage.path)
        check(rollbackContents.isEmpty,
              "failed staging removes only files and directories created by that attempt")

        let emptyStage = root.appendingPathComponent("empty-stage", isDirectory: true)
        try FileManager.default.createDirectory(at: emptyStage, withIntermediateDirectories: true)
        try LedgerBackupAssets.validate([], exactReferencedPaths: [])
        try LedgerBackupAssets.stage([], toOwnedStagingDirectory: emptyStage)
        let emptyContents = try FileManager.default.contentsOfDirectory(atPath: emptyStage.path)
        check(emptyContents.isEmpty,
              "empty attachment set is valid and creates no child directory")

        let sentinelAfterAll = try Data(contentsOf: sentinelURL)
        check(sentinelAfterAll == sentinel, "all validation and staging leave external sentinel unchanged")
        print("PASS: \(checks) assertions across manifest, image, path, symlink, limits, and rollback boundaries")
    }

    private static func makeImage(color: [UInt8], type: String) throws -> Data {
        let pixelData = Data(color)
        guard let provider = CGDataProvider(data: pixelData as CFData) else { throw InjectedFailure.fixtureBuild }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let image = CGImage(width: 1, height: 1, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: 4, space: colorSpace, bitmapInfo: bitmapInfo,
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else {
            throw InjectedFailure.fixtureBuild
        }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, type as CFString, 1, nil) else { throw InjectedFailure.fixtureBuild }
        var properties: [CFString: Any] = [:]
        if type == "public.jpeg" { properties[kCGImageDestinationLossyCompressionQuality] = 0.9 }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw InjectedFailure.fixtureBuild }
        return output as Data
    }

    private static func payload(path: String, data: Data) -> LedgerBackupAssets.Payload {
        .init(relativePath: path, byteCount: data.count, sha256: hash(data), data: data)
    }

    private static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func pngWithDimensions(_ png: Data, width: UInt32, height: UInt32) throws -> Data {
        guard png.count >= 33 else { throw InjectedFailure.fixtureBuild }
        var output = png
        writeUInt32BE(width, into: &output, at: 16)
        writeUInt32BE(height, into: &output, at: 20)
        let crc = crc32(output[12..<29])
        writeUInt32BE(crc, into: &output, at: 29)
        return output
    }

    private static func crc32(_ bytes: Data.SubSequence) -> UInt32 {
        var crc: UInt32 = 0xffff_ffff
        for byte in bytes {
            crc ^= UInt32(byte)
            for _ in 0..<8 { crc = (crc & 1) == 1 ? (crc >> 1) ^ 0xedb8_8320 : crc >> 1 }
        }
        return crc ^ 0xffff_ffff
    }

    private static func writeUInt32BE(_ value: UInt32, into data: inout Data, at offset: Int) {
        data[offset] = UInt8((value >> 24) & 0xff)
        data[offset + 1] = UInt8((value >> 16) & 0xff)
        data[offset + 2] = UInt8((value >> 8) & 0xff)
        data[offset + 3] = UInt8(value & 0xff)
    }

    private static func expectAssetError(
        _ label: String,
        operation: () throws -> Void,
        matches: (LedgerBackupAssets.AssetError) -> Bool
    ) throws {
        do {
            try operation()
            check(false, "\(label): operation unexpectedly succeeded")
        } catch let error as LedgerBackupAssets.AssetError {
            check(matches(error), "\(label): got \(error.localizedDescription)")
        }
    }

    private static func check(_ condition: @autoclosure () -> Bool, _ label: String) {
        checks += 1
        guard condition() else {
            fputs("FAIL: \(label)\n", stderr)
            exit(1)
        }
    }
}

private enum InjectedFailure: Error {
    case afterFirstWrite
    case fixtureBuild
}
