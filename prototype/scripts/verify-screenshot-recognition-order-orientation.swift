import AppKit
import Foundation
import ImageIO

@main struct ScreenshotRecognitionOrderOrientationCheck {
    static var checks = 0

    static func main() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ScreenshotRecognitionOrderOrientation-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let lines = [
            textLine("A", x: 0.10, y: 0.004),
            textLine("B", x: 0.40, y: 0.006),
            textLine("C", x: 0.80, y: 0.008)
        ]
        let ordered = LedgerScreenshotRecognition.sortedByReadingOrder(lines)
        try check(ordered.map(\.text) == ["C", "B", "A"],
              "close-height three-line coordinates sort deterministically top-to-bottom")

        let tied = [textLine("Z", x: 0.2, y: 0.5), textLine("A", x: 0.2, y: 0.5)]
        try check(LedgerScreenshotRecognition.sortedByReadingOrder(tied).map(\.text) == ["A", "Z"],
              "identical geometry uses a deterministic text tie-breaker")

        let jpegURL = root.appendingPathComponent("orientation-6.jpg")
        try createOrientation6JPEG(at: jpegURL)
        guard let source = CGImageSourceCreateWithURL(jpegURL as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              (properties[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value == 6 else {
            throw TestFailure("synthetic JPEG did not retain EXIF orientation 6")
        }
        let result = try await LedgerScreenshotRecognition.recognize(fileURL: jpegURL)
        try check(result.pixelWidth == 200 && result.pixelHeight == 400,
              "EXIF orientations 5 through 8 report display-oriented dimensions")
        try check(result.lines.contains { $0.text.contains("EXIF") && $0.bounds.x > 0.5 },
              "Vision text bounds follow the EXIF-rotated display orientation")
        print("PASS: \(checks) focused ordering and EXIF orientation assertions")
    }

    private static func textLine(_ text: String, x: Double, y: Double) -> LedgerScreenshotRecognition.TextLine {
        .init(text: text, confidence: 1,
              bounds: .init(x: x, y: y, width: 0.1, height: 0.002))
    }

    private static func createOrientation6JPEG(at url: URL) throws {
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 400, pixelsHigh: 200, bitsPerSample: 8,
                                      samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let context = NSGraphicsContext(bitmapImageRep: bitmap)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        NSColor.white.setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: 400, height: 200)).fill()
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 42, weight: .bold),
            .foregroundColor: NSColor.black
        ]
        ("EXIF" as NSString).draw(at: NSPoint(x: 10, y: 140), withAttributes: attributes)
        NSGraphicsContext.restoreGraphicsState()
        context.flushGraphics()
        guard let jpeg = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.96]) else {
            throw TestFailure("could not encode synthetic JPEG")
        }

        let tiff = Data([0x49, 0x49, 0x2a, 0x00, 0x08, 0x00, 0x00, 0x00,
                         0x01, 0x00,
                         0x12, 0x01, 0x03, 0x00, 0x01, 0x00, 0x00, 0x00,
                         0x06, 0x00, 0x00, 0x00,
                         0x00, 0x00, 0x00, 0x00])
        var payload = Data([0x45, 0x78, 0x69, 0x66, 0x00, 0x00])
        payload.append(tiff)
        let segmentLength = UInt16(payload.count + 2)
        var tagged = Data([0xff, 0xd8, 0xff, 0xe1,
                           UInt8((segmentLength >> 8) & 0xff), UInt8(segmentLength & 0xff)])
        tagged.append(payload)
        tagged.append(jpeg.dropFirst(2))
        try tagged.write(to: url, options: .atomic)
    }

    private static func check(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        checks += 1
        guard condition() else { throw TestFailure(message) }
    }
}

struct TestFailure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}
