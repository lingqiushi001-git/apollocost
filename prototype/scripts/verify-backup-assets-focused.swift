import CoreGraphics
import CryptoKit
import Darwin
import Foundation
import ImageIO

@main
struct BackupAssetsFocusedCheck {
    static var checks = 0

    static func main() throws {
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--capture-fifo" {
            let directory = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
            do {
                _ = try LedgerBackupAssets.capture(
                    snapshot: ["attachments/blocked.png"],
                    directory: directory
                )
                Darwin.exit(10)
            } catch let error as LedgerBackupAssets.AssetError {
                Darwin.exit(error == .notRegularFile("attachments/blocked.png") ? 0 : 11)
            } catch {
                Darwin.exit(12)
            }
        }

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BackupAssetsFocused-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try fifoIsRejectedWithoutBlocking(under: root)
        uniquePathLimitStopsBeforeScanningTheRest()
        try duplicateReferencesRemainAllowed()
        print("PASS: \(checks) focused backup asset checks")
    }

    private static func fifoIsRejectedWithoutBlocking(under root: URL) throws {
        let ledgerDirectory = root.appendingPathComponent("fifo-ledger", isDirectory: true)
        let attachments = ledgerDirectory.appendingPathComponent("attachments", isDirectory: true)
        try FileManager.default.createDirectory(at: attachments, withIntermediateDirectories: true)
        let fifo = attachments.appendingPathComponent("blocked.png")
        guard Darwin.mkfifo(fifo.path, mode_t(0o600)) == 0 else {
            throw NSError(domain: "BackupAssetsFocused", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "无法创建 FIFO 测试样本。"])
        }

        let child = Process()
        child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
        child.arguments = ["--capture-fifo", ledgerDirectory.path]
        let finished = DispatchSemaphore(value: 0)
        child.terminationHandler = { _ in finished.signal() }
        try child.run()

        if finished.wait(timeout: .now() + 3) == .timedOut {
            child.terminate()
            child.waitUntilExit()
            check(false, "FIFO must be rejected promptly instead of blocking openat")
            return
        }
        check(child.terminationStatus == 0, "FIFO is rejected as a non-regular file without blocking")
    }

    private static func uniquePathLimitStopsBeforeScanningTheRest() {
        let references = (0...LedgerBackupAssets.maximumAttachmentCount)
            .map { "attachments/\($0).png" } + ["../must-not-be-reached.png"]
        do {
            try LedgerBackupAssets.validate([], exactReferencedPaths: references)
            check(false, "the 1001st unique attachment reference must be rejected")
        } catch let error as LedgerBackupAssets.AssetError {
            check(error == .tooManyAttachments,
                  "the unique attachment limit is raised before inspecting later paths")
        } catch {
            check(false, "unexpected error while checking early unique-path limit: \(error)")
        }
    }

    private static func duplicateReferencesRemainAllowed() throws {
        let path = "attachments/shared.png"
        let data = try makePNG()
        let payload = LedgerBackupAssets.Payload(
            relativePath: path,
            byteCount: data.count,
            sha256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(),
            data: data
        )
        let repeated = Array(repeating: path, count: LedgerBackupAssets.maximumAttachmentCount + 5)
        try LedgerBackupAssets.validate([payload], exactReferencedPaths: repeated)
        check(true, "repeated ledger references to one attachment do not count as unique files")
    }

    private static func makePNG() throws -> Data {
        let pixelData = Data([255, 0, 0, 255])
        guard let provider = CGDataProvider(data: pixelData as CFData) else {
            throw NSError(domain: "BackupAssetsFocused", code: 2)
        }
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let image = CGImage(width: 1, height: 1, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: bitmapInfo, provider: provider, decode: nil,
                                  shouldInterpolate: false, intent: .defaultIntent) else {
            throw NSError(domain: "BackupAssetsFocused", code: 3)
        }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, "public.png" as CFString, 1, nil) else {
            throw NSError(domain: "BackupAssetsFocused", code: 4)
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw NSError(domain: "BackupAssetsFocused", code: 5)
        }
        return output as Data
    }

    private static func check(_ condition: @autoclosure () -> Bool, _ message: String) {
        checks += 1
        guard condition() else {
            fputs("FAIL: \(message)\n", stderr)
            exit(1)
        }
        print("PASS: \(message)")
    }
}
