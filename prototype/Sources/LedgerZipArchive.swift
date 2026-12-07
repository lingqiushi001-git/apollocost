import Foundation
import Compression

public enum LedgerZipArchive {
    public enum ErrorCode: Int {
        case malformed = 1, missingEntry, encrypted, unsupportedMethod, sizeLimit, sizeMismatch, crcMismatch, invalidPath, archiveLimit, compression
    }

    public static let errorDomain = "ApolloCost.ZIP"
    private static let localSignature: UInt32 = 0x04034b50
    private static let centralSignature: UInt32 = 0x02014b50
    private static let endSignature: UInt32 = 0x06054b50
    private static let utf8Flag: UInt16 = 1 << 11
    private static let descriptorFlag: UInt16 = 1 << 3
    private static let chunkSize = 64 * 1024

    private struct Entry {
        let flags: UInt16
        let method: UInt16
        let crc: UInt32
        let compressedSize: Int
        let size: Int
        let localOffset: Int
    }

    public static func readEntry(named name: String, from archiveData: Data, maxBytes: Int) throws -> Data {
        let (entry, centralOffset) = try findEntry(named: name, in: archiveData)
        guard entry.flags & 1 == 0 else { throw failure(.encrypted, "ZIP 文件条目已加密：\(name)。") }
        guard entry.method == 0 || entry.method == 8 else {
            throw failure(.unsupportedMethod, "ZIP 文件条目使用不支持的压缩方法 \(entry.method)：\(name)。")
        }
        guard entry.flags & ~(utf8Flag | descriptorFlag | 0x0006) == 0 else { throw malformed() }
        guard entry.size <= maxBytes else { throw sizeLimit(maxBytes) }

        let offset = entry.localOffset
        guard offset <= centralOffset - 30, uint32(archiveData, at: offset) == localSignature,
              uint16(archiveData, at: offset + 6) == entry.flags,
              uint16(archiveData, at: offset + 8) == entry.method else { throw malformed() }
        let nameLength = Int(uint16(archiveData, at: offset + 26))
        let extraLength = Int(uint16(archiveData, at: offset + 28))
        let payloadOffset = offset + 30 + nameLength + extraLength
        guard payloadOffset <= centralOffset, entry.compressedSize <= centralOffset - payloadOffset,
              bytes(archiveData, offset + 30 ..< offset + 30 + nameLength).elementsEqual(name.utf8) else { throw malformed() }
        try validateExtraFields(in: archiveData, range: (payloadOffset - extraLength)..<payloadOffset)
        let payloadEnd = payloadOffset + entry.compressedSize
        if entry.flags & descriptorFlag != 0 {
            // A streaming writer may leave the local CRC and sizes zero. The descriptor
            // immediately after the payload repeats the authoritative central values.
            let crc = uint32(archiveData, at: offset + 14)
            let compressedSize = Int(uint32(archiveData, at: offset + 18))
            let size = Int(uint32(archiveData, at: offset + 22))
            guard crc == 0 || crc == entry.crc, compressedSize == 0 || compressedSize == entry.compressedSize,
                  size == 0 || size == entry.size else { throw malformed() }
            let beginsWithSignature = payloadEnd <= centralOffset - 16 && uint32(archiveData, at: payloadEnd) == 0x08074b50
            func matches(at start: Int) -> Bool {
                start <= centralOffset - 12 && uint32(archiveData, at: start) == entry.crc
                    && Int(uint32(archiveData, at: start + 4)) == entry.compressedSize
                    && Int(uint32(archiveData, at: start + 8)) == entry.size
            }
            guard matches(at: payloadEnd) || (beginsWithSignature && matches(at: payloadEnd + 4)) else { throw malformed() }
        } else {
            guard Int(uint32(archiveData, at: offset + 18)) == entry.compressedSize,
                  Int(uint32(archiveData, at: offset + 22)) == entry.size else { throw sizeMismatch() }
            guard uint32(archiveData, at: offset + 14) == entry.crc else { throw crcMismatch() }
        }

        let payload = bytes(archiveData, payloadOffset ..< payloadEnd)
        let data: Data
        if entry.method == 0 {
            guard payload.count == entry.size else { throw sizeMismatch() }
            data = Data(payload)
        } else {
            data = try inflate(payload, expectedSize: entry.size, maxBytes: maxBytes)
        }
        guard crc32(data) == entry.crc else { throw crcMismatch() }
        return data
    }

    public static func write(entries: [(path: String, data: Data)]) throws -> Data {
        guard entries.count < Int(UInt16.max) else { throw archiveLimit() }
        var archive = Data()
        var central = Data()
        var names = Set<Data>()
        for (path, data) in entries {
            let name = Data(path.utf8)
            let nameBytes = Array(name.prefix(2))
            let hasDrivePrefix = nameBytes.count == 2 && nameBytes[1] == 58
                && ((65...90).contains(nameBytes[0]) || (97...122).contains(nameBytes[0]))
            guard !name.isEmpty, name.first != 47, !name.contains(92), !name.contains(0), !hasDrivePrefix,
                  !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }),
                  name.count <= Int(UInt16.max), names.insert(name).inserted else {
                throw failure(.invalidPath, "ZIP 文件条目路径无效或重复：\(path)。")
            }
            guard data.count < Int(UInt32.max), archive.count < Int(UInt32.max) else { throw archiveLimit() }
            let compressed = try deflateIfSmaller(data)
            let payload = compressed ?? data
            let method: UInt16 = compressed == nil ? 0 : 8
            let crc = crc32(data)
            let localOffset = UInt32(archive.count)

            // The local and central headers share these fields. A fixed DOS date keeps the output deterministic.
            var fields = Data()
            append(UInt16(20), to: &fields) // version needed
            append(utf8Flag, to: &fields)
            append(method, to: &fields)
            append(UInt16(0), to: &fields) // time
            append(UInt16(33), to: &fields) // 1980-01-01
            append(crc, to: &fields)
            append(UInt32(payload.count), to: &fields)
            append(UInt32(data.count), to: &fields)
            append(UInt16(name.count), to: &fields)
            append(UInt16(0), to: &fields) // extra field length

            append(localSignature, to: &archive)
            archive.append(fields)
            archive.append(name)
            archive.append(payload)

            append(centralSignature, to: &central)
            append(UInt16(20), to: &central) // version made by (DOS)
            central.append(fields)
            append(UInt16(0), to: &central) // comment length
            append(UInt16(0), to: &central) // starting disk
            append(UInt16(0), to: &central) // internal attributes
            append(UInt32(0), to: &central) // external attributes
            append(localOffset, to: &central)
            central.append(name)
        }

        guard archive.count < Int(UInt32.max), central.count < Int(UInt32.max) else { throw archiveLimit() }
        let centralOffset = UInt32(archive.count)
        archive.append(central)
        append(endSignature, to: &archive)
        append(UInt16(0), to: &archive) // disk number
        append(UInt16(0), to: &archive) // central directory disk
        append(UInt16(entries.count), to: &archive)
        append(UInt16(entries.count), to: &archive)
        append(UInt32(central.count), to: &archive)
        append(centralOffset, to: &archive)
        append(UInt16(0), to: &archive) // comment length
        return archive
    }

    private static func findEntry(named name: String, in archive: Data) throws -> (Entry, centralOffset: Int) {
        let end = try endOffset(in: archive)
        let count = Int(uint16(archive, at: end + 10))
        let centralSize = Int(uint32(archive, at: end + 12))
        let centralOffset = Int(uint32(archive, at: end + 16))
        guard count < Int(UInt16.max), centralSize < Int(UInt32.max), centralOffset < Int(UInt32.max),
              uint16(archive, at: end + 4) == 0, uint16(archive, at: end + 6) == 0,
              Int(uint16(archive, at: end + 8)) == count, centralOffset <= end,
              centralSize == end - centralOffset, count <= centralSize / 46 else { throw malformed() }

        var offset = centralOffset
        var result: Entry?
        for _ in 0..<count {
            guard offset <= end - 46, uint32(archive, at: offset) == centralSignature,
                  uint16(archive, at: offset + 34) == 0 else { throw malformed() }
            let nameLength = Int(uint16(archive, at: offset + 28))
            let extraLength = Int(uint16(archive, at: offset + 30))
            let commentLength = Int(uint16(archive, at: offset + 32))
            let nameStart = offset + 46
            let next = nameStart + nameLength + extraLength + commentLength
            guard nameLength > 0, next <= end else { throw malformed() }
            try validateExtraFields(in: archive, range: (nameStart + nameLength)..<(next - commentLength))
            guard uint32(archive, at: offset + 20) != .max, uint32(archive, at: offset + 24) != .max,
                  uint32(archive, at: offset + 42) < centralOffset else { throw malformed() }
            if bytes(archive, nameStart ..< nameStart + nameLength).elementsEqual(name.utf8) {
                guard result == nil else { throw failure(.malformed, "ZIP 中存在重复的文件条目：\(name)。") }
                result = Entry(flags: uint16(archive, at: offset + 8), method: uint16(archive, at: offset + 10),
                               crc: uint32(archive, at: offset + 16), compressedSize: Int(uint32(archive, at: offset + 20)),
                               size: Int(uint32(archive, at: offset + 24)), localOffset: Int(uint32(archive, at: offset + 42)))
            }
            offset = next
        }
        guard offset == end else { throw malformed() }
        guard let result else { throw failure(.missingEntry, "ZIP 中缺少文件条目：\(name)。") }
        return (result, centralOffset)
    }

    private static func validateExtraFields(in data: Data, range: Range<Int>) throws {
        var offset = range.lowerBound
        while offset < range.upperBound {
            guard range.upperBound - offset >= 4,
                  uint16(data, at: offset) != 0x0001 else { throw malformed() } // ZIP64
            let length = Int(uint16(data, at: offset + 2))
            offset += 4
            guard length <= range.upperBound - offset else { throw malformed() }
            offset += length
        }
    }

    private static func endOffset(in archive: Data) throws -> Int {
        let last = archive.count - 22
        guard last >= 0 else { throw malformed() }
        for offset in stride(from: last, through: max(0, last - Int(UInt16.max)), by: -1) {
            if uint32(archive, at: offset) == endSignature,
               Int(uint16(archive, at: offset + 20)) == last - offset,
               Int(uint32(archive, at: offset + 16)) + Int(uint32(archive, at: offset + 12)) == offset {
                return offset
            }
        }
        throw malformed()
    }

    private static func inflate(_ data: Data, expectedSize: Int, maxBytes: Int) throws -> Data {
        guard let result = try transform(data, operation: COMPRESSION_STREAM_DECODE, outputLimit: min(expectedSize, maxBytes),
                                         onOverflow: { produced in
                                             if produced > maxBytes { throw sizeLimit(maxBytes) }
                                             throw sizeMismatch()
                                         }), result.count == expectedSize else { throw sizeMismatch() }
        return result
    }

    private static func deflateIfSmaller(_ data: Data) throws -> Data? {
        guard !data.isEmpty else { return nil }
        return try transform(data, operation: COMPRESSION_STREAM_ENCODE, outputLimit: data.count - 1, onOverflow: { _ in })
    }

    /// COMPRESSION_ZLIB streams use the raw RFC 1951 format required for ZIP method 8.
    private static func transform(_ data: Data, operation: compression_stream_operation, outputLimit: Int,
                                  onOverflow: (Int) throws -> Void) throws -> Data? {
        guard !data.isEmpty else { throw malformed() }
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
        defer { buffer.deallocate() }
        return try data.withUnsafeBytes { input in
            let source = input.bindMemory(to: UInt8.self).baseAddress!
            var stream = compression_stream(dst_ptr: buffer, dst_size: 0, src_ptr: source, src_size: 0, state: nil)
            guard compression_stream_init(&stream, operation, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
                throw failure(.compression, "无法初始化 ZIP 压缩或解压缩。")
            }
            defer { compression_stream_destroy(&stream) }
            stream.src_ptr = source
            // Compression can consume trailing bytes into its input buffer and still
            // report END. Withhold the final byte until the decoder asks for more.
            var needsFinalByte = operation == COMPRESSION_STREAM_DECODE && input.count > 1
            stream.src_size = input.count - (needsFinalByte ? 1 : 0)
            var output = Data()
            while true {
                // Give the decoder at most one byte beyond the limit so it can report overflow immediately.
                let capacity = min(chunkSize - 1, outputLimit - output.count) + 1
                let previousInput = stream.src_size
                stream.dst_ptr = buffer
                stream.dst_size = capacity
                let flags = needsFinalByte ? 0 : Int32(COMPRESSION_STREAM_FINALIZE.rawValue)
                let status = compression_stream_process(&stream, flags)
                let produced = capacity - stream.dst_size
                guard produced <= outputLimit - output.count else {
                    try onOverflow(output.count + produced)
                    return nil
                }
                output.append(buffer, count: produced)
                if status == COMPRESSION_STATUS_END, stream.src_size == 0, !needsFinalByte { return output }
                if status == COMPRESSION_STATUS_OK, needsFinalByte, previousInput == 0, produced == 0 {
                    stream.src_ptr = source.advanced(by: input.count - 1)
                    stream.src_size = 1
                    needsFinalByte = false
                } else if status != COMPRESSION_STATUS_OK || (produced == 0 && stream.src_size == previousInput) {
                    throw failure(.compression, "ZIP 的 DEFLATE 数据无效或不完整。")
                }
            }
        }
    }

    private static let crcTable: [UInt32] = (0..<256).map { byte in
        var value = UInt32(byte)
        for _ in 0..<8 { value = (value >> 1) ^ (value & 1 == 0 ? 0 : 0xedb88320) }
        return value
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc = UInt32.max
        for byte in data { crc = (crc >> 8) ^ crcTable[Int((crc ^ UInt32(byte)) & 0xff)] }
        return ~crc
    }

    private static func bytes(_ data: Data, _ range: Range<Int>) -> Data {
        data[(data.startIndex + range.lowerBound)..<(data.startIndex + range.upperBound)]
    }

    private static func uint16(_ data: Data, at offset: Int) -> UInt16 {
        let index = data.startIndex + offset
        return UInt16(data[index]) | (UInt16(data[index + 1]) << 8)
    }

    private static func uint32(_ data: Data, at offset: Int) -> UInt32 {
        UInt32(uint16(data, at: offset)) | (UInt32(uint16(data, at: offset + 2)) << 16)
    }

    private static func append<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        var littleEndian = value.littleEndian
        withUnsafeBytes(of: &littleEndian) { data.append(contentsOf: $0) }
    }

    private static func malformed() -> NSError { failure(.malformed, "ZIP 文件头或中央目录无效。") }
    private static func sizeLimit(_ limit: Int) -> NSError { failure(.sizeLimit, "ZIP 文件条目展开后超过 \(limit) 字节上限。") }
    private static func sizeMismatch() -> NSError { failure(.sizeMismatch, "ZIP 文件条目的大小与文件头不符。") }
    private static func crcMismatch() -> NSError { failure(.crcMismatch, "ZIP 文件条目的 CRC-32 校验失败。") }
    private static func archiveLimit() -> NSError { failure(.archiveLimit, "ZIP 文件超过标准 ZIP 的大小或条目数上限。") }

    private static func failure(_ code: ErrorCode, _ message: String) -> NSError {
        NSError(domain: errorDomain, code: code.rawValue, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
