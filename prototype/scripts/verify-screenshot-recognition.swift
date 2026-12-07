import Foundation

@main struct ScreenshotRecognitionCheck {
    static var checks = 0

    static func main() async throws {
        let unified = CommandLine.arguments.count == 3 && CommandLine.arguments[2] == "--unified-fixture"
        guard CommandLine.arguments.count == 2 || unified else {
            fputs("usage: verify-screenshot-recognition <synthetic-png> [--unified-fixture]\n", stderr)
            exit(2)
        }
        let fixtureURL = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: false)
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ScreenshotRecognitionCheck-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let originalBytes = try Data(contentsOf: fixtureURL)
        let recognized = try await LedgerScreenshotRecognition.recognize(fileURL: fixtureURL)
        let checkedLines: [(String, LedgerScreenshotRecognition.TextLine)]
        if unified {
            check(recognized.documentSHA256 == "97cca10d576bac41d1e277017c4fcaf60595f933c669ab0afea749203535c1a2",
                  "result hash matches the frozen two-record PNG")
            check(recognized.pixelWidth == 1000 && recognized.pixelHeight == 1040,
                  "two-record PNG dimensions are preserved")
            let records = LedgerScreenshotBillCandidate.recognizedRecords(recognized.lines.map(\.text))
            check(records == [
                .init(kind: "支出", currencyCode: "CNY", dateText: "2026年11月21日 00:00:00", amountText: "12.34"),
                .init(kind: "支出", currencyCode: "USD", dateText: "2026年11月21日 00:00:00", amountText: "7.25")
            ], "the frozen image yields both complete records in order")
            checkedLines = recognized.lines.map { ($0.text, $0) }
        } else {
            check(recognized.documentSHA256 == "17118c8afc2ea893b601353860b0e669c27322146b52cdf01dc941e616fb9cbc",
                  "result hash identifies the exact caller-selected synthetic PNG bytes")
            check(recognized.pixelWidth == 1080 && recognized.pixelHeight == 1920,
                  "source PNG dimensions are preserved")

            let merchant = matching(recognized.lines) { $0.text.contains("实验商户") && $0.text.contains("FW-20261116") }
            check(merchant.count == 1, "unique synthetic merchant line is recognized")
            let date = matching(recognized.lines) { $0.text.contains("2026-11-15 13:00") }
            check(date.count == 1, "synthetic date/time line is recognized")
            let amount = matching(recognized.lines) { $0.text.contains("12.01") && ($0.text.contains("-") || $0.text.contains("−")) }
            check(amount.count == 1, "synthetic negative amount text is recognized without parsing it")
            checkedLines = [("merchant", merchant[0]), ("date", date[0]), ("amount", amount[0])]
        }
        for (label, line) in checkedLines {
            let bounds = line.bounds
            check(bounds.x >= 0 && bounds.y >= 0 && bounds.width > 0 && bounds.height > 0 &&
                  bounds.x + bounds.width <= 1.000001 && bounds.y + bounds.height <= 1.000001,
                  "\(label) bounds are normalized to the image")
            check((0...1).contains(line.confidence), "\(label) confidence is normalized")
        }
        let fixtureBytesAfterOCR = try Data(contentsOf: fixtureURL)
        check(fixtureBytesAfterOCR == originalBytes, "OCR leaves the selected source image unchanged")
        try await expectError(.notLocalFile, "non-file URLs are rejected before any remote access",
                              fileURL: URL(string: "https://example.invalid/receipt.png")!)

        let corruptData = Data(originalBytes.prefix(31))
        let corruptURL = root.appendingPathComponent("truncated.png")
        try corruptData.write(to: corruptURL)
        try await expectError(.invalidImage, "truncated image returns a clear corruption error", fileURL: corruptURL)
        let corruptBytesAfterOCR = try Data(contentsOf: corruptURL)
        check(corruptBytesAfterOCR == corruptData, "corrupt source is not rewritten")

        let gif = Data(base64Encoded: "R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==")!
        let gifURL = root.appendingPathComponent("unsupported.gif")
        try gif.write(to: gifURL)
        try await expectError(.unsupportedImageType, "valid non-PNG/JPEG image format is rejected", fileURL: gifURL)
        let gifBytesAfterOCR = try Data(contentsOf: gifURL)
        check(gifBytesAfterOCR == gif, "unsupported image is not rewritten")

        let tooLargeURL = root.appendingPathComponent("oversized.png")
        let oversizedData = Data(repeating: 0, count: LedgerScreenshotRecognition.maximumFileBytes + 1)
        try oversizedData.write(to: tooLargeURL)
        try await expectError(.fileTooLarge, "byte cap rejects a large file before image decoding", fileURL: tooLargeURL)
        let oversizedBytesAfterOCR = try Data(contentsOf: tooLargeURL)
        check(oversizedBytesAfterOCR == oversizedData, "oversized file is not rewritten")

        let metadataData = try pngWithLargeTextMetadata(originalBytes)
        let metadataURL = root.appendingPathComponent("oversized-metadata.png")
        try metadataData.write(to: metadataURL)
        try await expectError(.metadataTooLarge, "ancillary PNG metadata cap returns a specific error", fileURL: metadataURL)
        let metadataBytesAfterOCR = try Data(contentsOf: metadataURL)
        check(metadataBytesAfterOCR == metadataData, "oversized metadata source is not rewritten")

        let dimensionsData = try pngWithDimensions(originalBytes, width: 50_000, height: 50_000)
        let dimensionsURL = root.appendingPathComponent("oversized-dimensions.png")
        try dimensionsData.write(to: dimensionsURL)
        try await expectError(.dimensionsTooLarge, "pixel dimension cap rejects before allocating the raster", fileURL: dimensionsURL)
        let dimensionsBytesAfterOCR = try Data(contentsOf: dimensionsURL)
        check(dimensionsBytesAfterOCR == dimensionsData, "oversized dimensions source is not rewritten")

        let cancelledTask = Task.detached { () throws -> LedgerScreenshotRecognition.Result in
            withUnsafeCurrentTask { $0?.cancel() }
            return try await LedgerScreenshotRecognition.recognize(fileURL: fixtureURL)
        }
        do {
            _ = try await cancelledTask.value
            check(false, "pre-cancelled recognition task must not return a result")
        } catch let error as LedgerScreenshotRecognition.RecognitionError {
            check(error == .cancelled, "cancellation surfaces a specific cancellation error")
        }
        let fixtureBytesAfterCancellation = try Data(contentsOf: fixtureURL)
        check(fixtureBytesAfterCancellation == originalBytes, "cancelled OCR leaves the fixture unchanged")

        print("PASS: \(checks) assertions across local OCR, bounds, limits, cancellation, and read-only behavior")
        print("Recognized lines: \(recognized.lines.count)")
    }

    private static func matching(_ lines: [LedgerScreenshotRecognition.TextLine], _ predicate: (LedgerScreenshotRecognition.TextLine) -> Bool) -> [LedgerScreenshotRecognition.TextLine] {
        lines.filter(predicate)
    }

    private static func check(_ condition: @autoclosure () -> Bool, _ label: String) {
        checks += 1
        guard condition() else {
            fputs("FAIL: \(label)\n", stderr)
            exit(1)
        }
    }

    private static func expectError(
        _ expected: LedgerScreenshotRecognition.RecognitionError,
        _ label: String,
        fileURL: URL
    ) async throws {
        do {
            _ = try await LedgerScreenshotRecognition.recognize(fileURL: fileURL)
            check(false, "\(label): recognition unexpectedly succeeded")
        } catch let error as LedgerScreenshotRecognition.RecognitionError {
            check(error == expected, "\(label): got \(error.localizedDescription)")
        }
    }

    private static func pngWithLargeTextMetadata(_ png: Data) throws -> Data {
        var output = png
        let ihdrLength = Int(readUInt32BE(output, 8))
        guard ihdrLength == 13 else { throw LedgerScreenshotRecognition.RecognitionError.invalidImage }
        let insertAt = 8 + ihdrLength + 12
        let text = Data("LargeMetadata\0".utf8) + Data(repeating: 0x41, count: LedgerScreenshotRecognition.maximumMetadataBytes + 1)
        output.insert(contentsOf: pngChunk(type: "tEXt", payload: text), at: insertAt)
        return output
    }

    private static func pngWithDimensions(_ png: Data, width: UInt32, height: UInt32) throws -> Data {
        var output = png
        guard output.count >= 33, readUInt32BE(output, 8) == 13 else {
            throw LedgerScreenshotRecognition.RecognitionError.invalidImage
        }
        writeUInt32BE(width, into: &output, at: 16)
        writeUInt32BE(height, into: &output, at: 20)
        let ihdrData = output.subdata(in: 12..<29)
        writeUInt32BE(crc32(ihdrData), into: &output, at: 29)
        return output
    }

    private static func pngChunk(type: String, payload: Data) -> Data {
        var chunk = Data()
        appendUInt32BE(UInt32(payload.count), to: &chunk)
        let typeData = Data(type.utf8)
        chunk.append(typeData)
        chunk.append(payload)
        appendUInt32BE(crc32(typeData + payload), to: &chunk)
        return chunk
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xffff_ffff
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 { crc = (crc & 1) == 1 ? (crc >> 1) ^ 0xedb8_8320 : crc >> 1 }
        }
        return crc ^ 0xffff_ffff
    }

    private static func readUInt32BE(_ data: Data, _ offset: Int) -> UInt32 {
        (UInt32(data[offset]) << 24) | (UInt32(data[offset + 1]) << 16) |
            (UInt32(data[offset + 2]) << 8) | UInt32(data[offset + 3])
    }

    private static func appendUInt32BE(_ value: UInt32, to data: inout Data) {
        data.append(UInt8((value >> 24) & 0xff)); data.append(UInt8((value >> 16) & 0xff))
        data.append(UInt8((value >> 8) & 0xff)); data.append(UInt8(value & 0xff))
    }

    private static func writeUInt32BE(_ value: UInt32, into data: inout Data, at offset: Int) {
        data[offset] = UInt8((value >> 24) & 0xff); data[offset + 1] = UInt8((value >> 16) & 0xff)
        data[offset + 2] = UInt8((value >> 8) & 0xff); data[offset + 3] = UInt8(value & 0xff)
    }
}
