import CryptoKit
import Foundation
import ImageIO
import Vision

public struct LedgerScreenshotBillCandidate: Equatable {
    public let kind: String
    public let currencyCode: String
    public let dateText: String
    public let amountText: String

    func previewDate(usesEnglish: Bool) -> String {
        guard usesEnglish else { return dateText }
        return dateText.replacingOccurrences(of: #"^([0-9]{4})年([0-9]{2})月([0-9]{2})日"#,
            with: "$1-$2-$3", options: .regularExpression)
    }

    static func csvDate(fromPreview text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"^([0-9]{4})-([0-9]{2})-([0-9]{2})( [0-9]{2}:[0-9]{2}:[0-9]{2})$"#,
                                  with: "$1年$2月$3日$4", options: .regularExpression)
    }

    /// Includes row order and the original OCR fields, independent of user edits.
    public static func recognitionHash(_ records: [Self]) -> String {
        let payload = records.map { [$0.kind, $0.currencyCode, $0.dateText, $0.amountText].joined(separator: "|") }
            .joined(separator: "\n")
        return SHA256.hash(data: Data(payload.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Legacy single-image classification. New confirmations use the full list.
    static func read(_ lines: [String]) -> Self? {
        let records = recognizedRecords(lines)
        guard records.count == 1, records[0].currencyCode == "CNY" else { return nil }
        return records[0]
    }

    /// Additional complete records are visible for manual review only.
    public static func recognizedRecords(_ lines: [String]) -> [Self] {
        let labels = Set(["类型", "币种", "日期", "金额"])
        let fields = lines.compactMap { line -> (String, String)? in
            let parts = line.split(maxSplits: 1, omittingEmptySubsequences: false) { $0 == ":" || $0 == "：" }
            guard parts.count == 2 else { return nil }
            let label = parts[0].trimmingCharacters(in: .whitespaces)
            guard labels.contains(label) else { return nil }
            return (label, parts[1].trimmingCharacters(in: .whitespaces))
        }
        if fields.filter({ $0.0 == "类型" }).count <= 1 {
            return parse(fields).map { [$0] } ?? []
        }

        // Repeated sections must begin with Type and contain each field once.
        // Mixed or incomplete OCR is left in the original-text panel.
        guard fields.first?.0 == "类型" else { return [] }
        var records: [Self] = []
        var section: [(String, String)] = []
        for field in fields {
            if field.0 == "类型", !section.isEmpty {
                guard let record = parse(section) else { return [] }
                records.append(record)
                section.removeAll(keepingCapacity: true)
            }
            section.append(field)
        }
        guard let last = parse(section) else { return [] }
        return records + [last]
    }

    private static func parse(_ fields: [(String, String)]) -> Self? {
        guard fields.count == 4, Set(fields.map { $0.0 }).count == 4 else { return nil }
        let values = Dictionary(uniqueKeysWithValues: fields)
        guard let kind = values["类型"], ["支出", "收入"].contains(kind),
              let rawCurrency = values["币种"],
              let date = values["日期"], date.range(of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}$"#, options: .regularExpression) != nil,
              let amount = values["金额"], amount.range(of: #"^[0-9]+(?:\.[0-9]{1,2})?$"#, options: .regularExpression) != nil else { return nil }
        let currency = rawCurrency == "人民币" ? "CNY" : rawCurrency
        guard Locale.commonISOCurrencyCodes.contains(currency) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        guard let parsedDate = formatter.date(from: date), formatter.string(from: parsedDate) == date else { return nil }
        return Self(kind: kind, currencyCode: currency, dateText: csvDate(fromPreview: date + " 00:00:00"), amountText: amount)
    }
}

/// Local-only OCR for a caller-selected PNG or JPEG. This layer returns raw
/// text observations only: it never identifies transactions or writes ledger data.
public enum LedgerScreenshotRecognition {
    public static let maximumFileBytes = 24 * 1024 * 1024
    static let maximumMetadataBytes = 2 * 1024 * 1024
    static let maximumPixelDimension = 8_192
    static let maximumPixelCount = 25_000_000
    static let maximumTextLines = 600
    static let maximumCharactersPerLine = 1_024
    static let maximumTotalCharacters = 32_768

    public struct NormalizedBounds: Sendable, Equatable {
        /// Vision-normalized rectangle. Origin is the image's lower-left corner.
        let x: Double
        let y: Double
        let width: Double
        let height: Double
    }

    public struct TextLine: Sendable, Equatable {
        public let text: String
        let confidence: Double
        let bounds: NormalizedBounds
    }

    public struct Result: Sendable, Equatable {
        public let documentSHA256: String
        /// Pixel dimensions after applying the image's EXIF display orientation.
        /// For orientations 5 through 8, width and height are swapped so they
        /// use the same coordinate space as Vision's returned bounds.
        let pixelWidth: Int
        let pixelHeight: Int
        public let lines: [TextLine]
    }

    enum RecognitionError: Error, LocalizedError, Equatable {
        case notLocalFile
        case unreadableFile
        case fileTooLarge
        case metadataTooLarge
        case unsupportedImageType
        case invalidImage
        case dimensionsTooLarge
        case textTooLarge
        case cancelled
        case recognitionFailed

        var errorDescription: String? {
            switch self {
            case .notLocalFile: return "请选择本机上的 PNG 或 JPEG 图片。"
            case .unreadableFile: return "图片文件无法读取。"
            case .fileTooLarge: return "图片文件超过 24 MiB 上限。"
            case .metadataTooLarge: return "图片元数据超过 2 MiB 上限。"
            case .unsupportedImageType: return "仅支持 PNG 和 JPEG 图片。"
            case .invalidImage: return "图片数据损坏或格式不完整。"
            case .dimensionsTooLarge: return "图片尺寸超过本地识别上限。"
            case .textTooLarge: return "识别文本超过当前处理上限。"
            case .cancelled: return "图片识别已取消。"
            case .recognitionFailed: return "系统文字识别失败，请检查图片后重试。"
            }
        }
    }

    private final class CancellationRelay: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false
        private weak var request: VNRequest?

        func install(_ request: VNRequest) {
            lock.lock()
            self.request = request
            let shouldCancel = cancelled
            lock.unlock()
            if shouldCancel { request.cancel() }
        }

        func cancel() {
            lock.lock()
            cancelled = true
            let activeRequest = request
            lock.unlock()
            activeRequest?.cancel()
        }

        var isCancelled: Bool {
            lock.lock()
            defer { lock.unlock() }
            return cancelled
        }

        func check() throws {
            if isCancelled { throw RecognitionError.cancelled }
        }
    }

    /// Runs file reading, image checks, and Vision on a detached worker task.
    /// Cancelling the caller also cancels the active Vision request.
    public static func recognize(fileURL: URL, allowManualOnVisionFailure: Bool = false) async throws -> Result {
        let relay = CancellationRelay()
        let worker = Task.detached(priority: .userInitiated) {
            try recognizeSynchronously(fileURL: fileURL, relay: relay, allowManualOnVisionFailure: allowManualOnVisionFailure)
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            relay.cancel()
        }
    }

    private static func recognizeSynchronously(fileURL: URL, relay: CancellationRelay, allowManualOnVisionFailure: Bool) throws -> Result {
        try relay.check()
        guard fileURL.isFileURL,
              fileURL.host == nil || fileURL.host?.isEmpty == true || fileURL.host == "localhost" else {
            throw RecognitionError.notLocalFile
        }
        let startedSecurityScope = fileURL.startAccessingSecurityScopedResource()
        defer {
            if startedSecurityScope { fileURL.stopAccessingSecurityScopedResource() }
        }

        let attributes: [FileAttributeKey: Any]
        do { attributes = try FileManager.default.attributesOfItem(atPath: fileURL.path) }
        catch { throw RecognitionError.unreadableFile }
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let size = (attributes[.size] as? NSNumber)?.intValue else {
            throw RecognitionError.unreadableFile
        }
        guard size > 0 else { throw RecognitionError.invalidImage }
        guard size <= maximumFileBytes else { throw RecognitionError.fileTooLarge }

        let data: Data
        do { data = try Data(contentsOf: fileURL, options: [.mappedIfSafe]) }
        catch { throw RecognitionError.unreadableFile }
        try relay.check()
        guard !data.isEmpty else { throw RecognitionError.invalidImage }
        guard data.count <= maximumFileBytes else { throw RecognitionError.fileTooLarge }

        let pngSignature: [UInt8] = [137, 80, 78, 71, 13, 10, 26, 10]
        let isPNG = data.count >= pngSignature.count &&
            (0..<pngSignature.count).allSatisfy { data[$0] == pngSignature[$0] }
        let isJPEG = data.count >= 2 && data[0] == 0xff && data[1] == 0xd8
        let declaredType = isPNG ? "public.png" : (isJPEG ? "public.jpeg" : nil)
        if isPNG {
            try validateMetadataSize(data, typeIdentifier: "public.png")
            guard data.count >= 24, readUInt32BE(data, 8) == 13 else { throw RecognitionError.invalidImage }
            let headerWidth = Int(readUInt32BE(data, 16))
            let headerHeight = Int(readUInt32BE(data, 20))
            try validateDimensions(width: headerWidth, height: headerHeight)
        } else if isJPEG {
            try validateMetadataSize(data, typeIdentifier: "public.jpeg")
        }

        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) == 1,
              let typeIdentifier = CGImageSourceGetType(source) as String? else {
            throw RecognitionError.invalidImage
        }
        guard typeIdentifier == "public.png" || typeIdentifier == "public.jpeg" else {
            throw RecognitionError.unsupportedImageType
        }
        guard declaredType == nil || declaredType == typeIdentifier else { throw RecognitionError.invalidImage }
        if declaredType == nil { try validateMetadataSize(data, typeIdentifier: typeIdentifier) }

        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              width > 0, height > 0 else {
            throw RecognitionError.invalidImage
        }
        try validateDimensions(width: width, height: height)
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: true] as CFDictionary) else {
            throw RecognitionError.invalidImage
        }
        try relay.check()

        let orientationValue = (properties[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value ?? 1
        let orientation = CGImagePropertyOrientation(rawValue: orientationValue) ?? .up
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = false
        relay.install(request)

        do {
            let handler = VNImageRequestHandler(cgImage: image, orientation: orientation, options: [:])
            try handler.perform([request])
        } catch {
            if relay.isCancelled { throw RecognitionError.cancelled }
            guard allowManualOnVisionFailure else { throw RecognitionError.recognitionFailed }
            // Input validation and decoding succeeded. Keep the original image
            // identity so the reviewer can manually enter one transaction.
            return Result(documentSHA256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(),
                          pixelWidth: width, pixelHeight: height, lines: [])
        }
        try relay.check()

        let observations = request.results ?? []
        guard observations.count <= maximumTextLines else { throw RecognitionError.textTooLarge }
        var lines: [TextLine] = []
        lines.reserveCapacity(observations.count)
        var characterCount = 0
        for observation in observations {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { continue }
            guard text.count <= maximumCharactersPerLine else { throw RecognitionError.textTooLarge }
            let nextCount = characterCount.addingReportingOverflow(text.count)
            guard !nextCount.overflow, nextCount.partialValue <= maximumTotalCharacters else {
                throw RecognitionError.textTooLarge
            }
            characterCount = nextCount.partialValue

            let box = observation.boundingBox
            let values = [box.origin.x, box.origin.y, box.size.width, box.size.height]
            guard values.allSatisfy(\.isFinite),
                  box.minX >= 0, box.minY >= 0, box.maxX <= 1, box.maxY <= 1,
                  observation.confidence.isFinite else {
                throw RecognitionError.recognitionFailed
            }
            lines.append(TextLine(
                text: text,
                confidence: Double(observation.confidence),
                bounds: NormalizedBounds(x: Double(box.origin.x), y: Double(box.origin.y),
                                         width: Double(box.size.width), height: Double(box.size.height))
            ))
        }
        lines = sortedByReadingOrder(lines)
        try relay.check()
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let swapsDimensions = (5...8).contains(orientation.rawValue)
        return Result(documentSHA256: hash,
                      pixelWidth: swapsDimensions ? height : width,
                      pixelHeight: swapsDimensions ? width : height,
                      lines: lines)
    }

    /// Orders Vision's lower-left-origin bounds top-to-bottom, then left-to-right.
    /// Exact coordinate comparisons keep the comparator transitive; observation
    /// order is the deterministic final tie-breaker for identical geometry.
    static func sortedByReadingOrder(_ lines: [TextLine]) -> [TextLine] {
        lines.enumerated().sorted { left, right in
            let a = left.element.bounds
            let b = right.element.bounds
            if a.y != b.y { return a.y > b.y }
            if a.x != b.x { return a.x < b.x }
            if a.height != b.height { return a.height > b.height }
            if a.width != b.width { return a.width < b.width }
            if left.element.text != right.element.text { return left.element.text < right.element.text }
            if left.element.confidence != right.element.confidence {
                return left.element.confidence > right.element.confidence
            }
            return left.offset < right.offset
        }.map(\.element)
    }

    private static func validateMetadataSize(_ data: Data, typeIdentifier: String) throws {
        let metadataBytes: Int
        switch typeIdentifier {
        case "public.png": metadataBytes = try pngMetadataByteCount(data)
        case "public.jpeg": metadataBytes = try jpegMetadataByteCount(data)
        default: throw RecognitionError.unsupportedImageType
        }
        guard metadataBytes <= maximumMetadataBytes else { throw RecognitionError.metadataTooLarge }
    }

    private static func validateDimensions(width: Int, height: Int) throws {
        guard width > 0, height > 0 else { throw RecognitionError.invalidImage }
        guard width <= maximumPixelDimension, height <= maximumPixelDimension,
              width <= maximumPixelCount / height else {
            throw RecognitionError.dimensionsTooLarge
        }
    }

    private static func pngMetadataByteCount(_ data: Data) throws -> Int {
        let signature: [UInt8] = [137, 80, 78, 71, 13, 10, 26, 10]
        guard data.count >= 8, (0..<8).allSatisfy({ data[$0] == signature[$0] }) else {
            throw RecognitionError.invalidImage
        }
        var offset = 8
        var metadataBytes = 0
        var sawHeader = false
        while offset <= data.count - 12 {
            let lengthValue = readUInt32BE(data, offset)
            guard let length = Int(exactly: lengthValue) else { throw RecognitionError.invalidImage }
            let (chunkEnd, overflow) = offset.addingReportingOverflow(length + 12)
            guard !overflow, chunkEnd <= data.count else { throw RecognitionError.invalidImage }
            let typeData = data.subdata(in: (offset + 4)..<(offset + 8))
            guard let type = String(data: typeData, encoding: .ascii), type.utf8.count == 4 else {
                throw RecognitionError.invalidImage
            }
            if !sawHeader {
                guard type == "IHDR", length == 13 else { throw RecognitionError.invalidImage }
                sawHeader = true
            }
            if type.utf8.first.map({ $0 & 0x20 != 0 }) == true {
                let (sum, didOverflow) = metadataBytes.addingReportingOverflow(length)
                guard !didOverflow else { throw RecognitionError.metadataTooLarge }
                metadataBytes = sum
                if metadataBytes > maximumMetadataBytes { throw RecognitionError.metadataTooLarge }
            }
            offset = chunkEnd
            if type == "IEND" { return metadataBytes }
        }
        throw RecognitionError.invalidImage
    }

    private static func jpegMetadataByteCount(_ data: Data) throws -> Int {
        guard data.count >= 4, data[0] == 0xff, data[1] == 0xd8 else { throw RecognitionError.invalidImage }
        var offset = 2
        var metadataBytes = 0
        var sawScan = false
        var pixelWidth = 0
        var pixelHeight = 0
        while offset < data.count {
            guard data[offset] == 0xff else { throw RecognitionError.invalidImage }
            while offset < data.count && data[offset] == 0xff { offset += 1 }
            guard offset < data.count else { break }
            let marker = data[offset]
            offset += 1
            if marker == 0xd9 { break }
            if marker == 0xda { sawScan = true; break }
            if marker == 0x01 || (0xd0...0xd7).contains(marker) { continue }
            guard offset <= data.count - 2 else { throw RecognitionError.invalidImage }
            let segmentLength = Int(data[offset]) << 8 | Int(data[offset + 1])
            guard segmentLength >= 2 else { throw RecognitionError.invalidImage }
            let (segmentEnd, overflow) = offset.addingReportingOverflow(segmentLength)
            guard !overflow, segmentEnd <= data.count else { throw RecognitionError.invalidImage }
            if isJPEGStartOfFrame(marker) {
                guard segmentLength >= 7 else { throw RecognitionError.invalidImage }
                pixelHeight = Int(data[offset + 3]) << 8 | Int(data[offset + 4])
                pixelWidth = Int(data[offset + 5]) << 8 | Int(data[offset + 6])
                try validateDimensions(width: pixelWidth, height: pixelHeight)
            }
            if (0xe0...0xef).contains(marker) || marker == 0xfe {
                let (sum, didOverflow) = metadataBytes.addingReportingOverflow(segmentLength - 2)
                guard !didOverflow else { throw RecognitionError.metadataTooLarge }
                metadataBytes = sum
                if metadataBytes > maximumMetadataBytes { throw RecognitionError.metadataTooLarge }
            }
            offset = segmentEnd
        }
        guard sawScan, pixelWidth > 0, pixelHeight > 0 else { throw RecognitionError.invalidImage }
        return metadataBytes
    }

    private static func isJPEGStartOfFrame(_ marker: UInt8) -> Bool {
        [0xc0, 0xc1, 0xc2, 0xc3, 0xc5, 0xc6, 0xc7, 0xc9, 0xca, 0xcb, 0xcd, 0xce, 0xcf].contains(marker)
    }

    private static func readUInt32BE(_ data: Data, _ offset: Int) -> UInt32 {
        (UInt32(data[offset]) << 24) | (UInt32(data[offset + 1]) << 16) |
            (UInt32(data[offset + 2]) << 8) | UInt32(data[offset + 3])
    }
}
