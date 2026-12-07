import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
@testable import ApolloCostCore

#if canImport(XCTest)
import XCTest
typealias CoreTestCase = XCTestCase
#else
// Command Line Tools ship Swift Testing without Apple's XCTest framework.
import Testing
class CoreTestCase {}
#endif

private func equal<T: Equatable>(_ actual: T, _ expected: T,
                                 file: StaticString = #filePath, line: UInt = #line) {
    #if canImport(XCTest)
    XCTAssertEqual(actual, expected, file: file, line: line)
    #else
    if actual != expected {
        Issue.record("Expected \(expected), got \(actual) at \(file):\(line)")
    }
    #endif
}

private func required<T>(_ value: T?, file: StaticString = #filePath, line: UInt = #line) throws -> T {
    #if canImport(XCTest)
    return try XCTUnwrap(value, file: file, line: line)
    #else
    return try #require(value, "Missing value at \(file):\(line)")
    #endif
}

private final class MemoryPreferences: LedgerPreferenceStorage {
    private var values: [String: Any] = [:]
    var lastErrorMessage: String? { nil }
    func object(forKey key: String) -> Any? { values[key] }
    func apply(updates: [String: Any], removing: Set<String>) -> Bool {
        for key in removing { values.removeValue(forKey: key) }
        values.merge(updates) { _, new in new }
        return true
    }
}

private func temporaryDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("ApolloCostTests-\(UUID())", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
    return url
}

private func writeLE(_ value: Int, in data: inout Data, at offset: Int, length: Int) {
    for i in 0..<length { data[offset + i] = UInt8(truncatingIfNeeded: value >> (8 * i)) }
}

private func readLE(_ data: Data, at offset: Int, length: Int) -> Int {
    (0..<length).reduce(0) { $0 | (Int(data[offset + $1]) << (8 * $1)) }
}

private func centralOffset(_ data: Data) -> Int {
    readLE(data, at: data.count - 22 + 16, length: 4)
}

private func zipError(_ data: Data, name: String = "x", limit: Int = 65_536) -> LedgerZipArchive.ErrorCode? {
    do {
        _ = try LedgerZipArchive.readEntry(named: name, from: data, maxBytes: limit)
        return nil
    } catch let error as NSError where error.domain == LedgerZipArchive.errorDomain {
        return LedgerZipArchive.ErrorCode(rawValue: error.code)
    } catch {
        return nil
    }
}

final class ApolloCostCoreTests: CoreTestCase {
    #if !canImport(XCTest)
    @Test
    #endif
    func testZipMethodsEmptyAndDeterminism() throws {
        let entries: [(path: String, data: Data)] = [
            ("x", Data([0xff])), ("重复.txt", Data(repeating: 42, count: 140_000)), ("empty", Data())
        ]
        let archive = try LedgerZipArchive.write(entries: entries)
        equal(try LedgerZipArchive.write(entries: entries), archive)
        var central = centralOffset(archive)
        for (entry, method) in zip(entries, [0, 8, 0]) {
            equal(readLE(archive, at: central + 10, length: 2), method)
            equal(try LedgerZipArchive.readEntry(named: entry.path, from: archive, maxBytes: entry.data.count), entry.data)
            central += 46 + entry.path.utf8.count
        }
        equal(zipError(archive, name: "missing"), .missingEntry)
        let emptyArchive = try LedgerZipArchive.write(entries: [])
        equal(zipError(emptyArchive), .missingEntry)
    }

    #if !canImport(XCTest)
    @Test
    #endif
    func testZipCorruptionEncryptionAndOutputLimits() throws {
        let stored = try LedgerZipArchive.write(entries: [("x", Data([65]))])
        let central = centralOffset(stored)
        var changed = stored
        changed[31] ^= 1
        equal(zipError(changed), .crcMismatch)
        changed = stored
        changed[6] |= 1
        changed[central + 8] |= 1
        equal(zipError(changed), .encrypted)
        changed = stored
        changed[central + 10] = 12
        equal(zipError(changed), .unsupportedMethod)
        let deflated = try LedgerZipArchive.write(entries: [("x", Data(repeating: 65, count: 2_048))])
        equal(zipError(deflated, limit: 64), .sizeLimit)
        let directory = centralOffset(deflated)
        changed = deflated
        writeLE(64, in: &changed, at: 22, length: 4)
        writeLE(64, in: &changed, at: directory + 24, length: 4)
        equal(zipError(changed, limit: 64), .sizeLimit) // Bound the stream even when both headers understate it.
        equal(zipError(changed, limit: 4096), .sizeMismatch)
        writeLE(2049, in: &changed, at: 22, length: 4)
        writeLE(2049, in: &changed, at: directory + 24, length: 4)
        equal(zipError(changed), .sizeMismatch)
    }

    #if !canImport(XCTest)
    @Test
    #endif
    func testZipCommentTruncationAndZIP64() throws {
        let archive = try LedgerZipArchive.write(entries: [("x", Data([33]))])
        var commented = archive
        writeLE(65535, in: &commented, at: commented.count - 2, length: 2)
        var comment = Data(repeating: 42, count: 65535)
        comment.replaceSubrange(100..<104, with: [0x50, 0x4b, 0x05, 0x06])
        commented.append(comment)
        equal(try LedgerZipArchive.readEntry(named: "x", from: commented, maxBytes: 1), Data([33]))
        for end in 0..<archive.count {
            equal(zipError(archive.prefix(end)), .malformed)
        }
        let directory = centralOffset(archive)
        for field in [20, 24, 42] {
            var zip64 = archive
            writeLE(Int(UInt32.max), in: &zip64, at: directory + field, length: 4)
            equal(zipError(zip64), .malformed)
        }
        var extra = archive
        extra.insert(contentsOf: [1, 0, 0, 0], at: directory + 47)
        writeLE(4, in: &extra, at: directory + 30, length: 2)
        writeLE(51, in: &extra, at: extra.count - 10, length: 4)
        equal(zipError(extra), .malformed)
    }

    #if !canImport(XCTest)
    @Test
    #endif
    func testZipStreamingDescriptorsAndEmptyDeflate() throws {
        let empty = try LedgerZipArchive.write(entries: [("x", Data())])
        let localSize = centralOffset(empty)
        for signed in [false, true] {
            var archive = empty
            var descriptor = Data(repeating: 0, count: signed ? 16 : 12)
            if signed { writeLE(0x08074b50, in: &descriptor, at: 0, length: 4) }
            writeLE(2, in: &descriptor, at: descriptor.count - 8, length: 4)
            // A final raw DEFLATE block encoding zero bytes, independent of the writer.
            archive.insert(contentsOf: Data([3, 0]) + descriptor, at: localSize)
            let directory = localSize + 2 + descriptor.count
            archive[6] |= 8
            archive[directory + 8] |= 8
            archive[8] = 8
            archive[directory + 10] = 8
            writeLE(2, in: &archive, at: directory + 20, length: 4)
            writeLE(directory, in: &archive, at: archive.count - 6, length: 4)
            equal(try LedgerZipArchive.readEntry(named: "x", from: archive, maxBytes: 0), Data())
            archive[directory - 4] = 1
            equal(zipError(archive), .malformed)
        }
    }
}

private enum Template {
    static let main = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
    static let office = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
    static let package = "http://schemas.openxmlformats.org/package/2006/relationships"
    static let header = ["日期", "类型", "金额", "一级分类", "二级分类", "账户1", "账户2", "备注", "货币", "标签"]

    static func inline(_ ref: String, _ xmlText: String) -> String {
        "<c r=\"\(ref)\" t=\"inlineStr\"><is><t>\(xmlText)</t></is></c>"
    }

    static var heading: String {
        let fields = zip("ABCDEFGHIJ", header).map { inline("\($0.0)1", $0.1) }.joined()
        return "<row r=\"1\">\(fields)</row>"
    }

    static var transaction: String {
        "<row r=\"2\"><c r=\"A2\"><v>44879.5</v></c>" + inline("B2", "支出")
            + "<c r=\"C2\"><v>12.34</v></c>" + inline("D2", "服饰") + inline("F2", "现金")
            + "<c r=\"H2\" t=\"s\"><v>0</v></c>" + inline("I2", "CNY") + "</row>"
    }

    static func data(rows: String = heading + transaction, preamble: String = "", state: String = "visible") throws -> Data {
        let mime = "application/vnd.openxmlformats-officedocument.spreadsheetml"
        let types = """
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
          <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
          <Default Extension="xml" ContentType="application/xml"/>
          <Override PartName="/xl/workbook.xml" ContentType="\(mime).sheet.main+xml"/>
          <Override PartName="/xl/sharedStrings.xml" ContentType="\(mime).sharedStrings+xml"/>
          <Override PartName="/xl/worksheets/sheet1.xml" ContentType="\(mime).worksheet+xml"/>
        </Types>
        """
        let parts = [
            ("[Content_Types].xml", types),
            ("_rels/.rels", "<Relationships xmlns=\"\(package)\"><Relationship Id=\"office\" Type=\"\(office)/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"),
            ("xl/workbook.xml", """
                <s:workbook xmlns:s="\(main)" xmlns:link="\(office)"><s:workbookPr date1904="1"/>
                <s:sheets><s:sheet name="流水" state="\(state)" sheetId="1" link:id="sheet"/></s:sheets></s:workbook>
                """),
            ("xl/_rels/workbook.xml.rels", """
                <Relationships xmlns="\(package)"><Relationship Id="sheet" Type="\(office)/worksheet" Target="worksheets/sheet1.xml"/>
                <Relationship Id="shared" Type="\(office)/sharedStrings" Target="/xl/sharedStrings.xml"/></Relationships>
                """),
            ("xl/sharedStrings.xml", "<sst xmlns=\"\(main)\"><si><r><t>合成 &amp; </t></r><r><t><![CDATA[<样本>]]></t></r></si></sst>"),
            ("xl/worksheets/sheet1.xml", "\(preamble)<worksheet xmlns=\"\(main)\"><sheetData>\(rows)</sheetData></worksheet>")
        ]
        return try LedgerZipArchive.write(entries: parts.map { ($0.0, Data($0.1.utf8)) })
    }

    static func errors(for data: Data) -> [String] {
        let doc = LedgerDocument.starter()
        let snapshot = LedgerCSVImportSnapshot(document: doc, bookID: doc.books[0].id, bookName: doc.books[0].name,
            availableAccountIDs: Set(doc.accounts.map(\.id)), showsHiddenAccounts: false,
            timeZoneID: "UTC", currencyRates: [:], ratePreferencesVerified: true)
        return LedgerCSVImport.makePreview(data: data, fileName: "合成.xlsx", snapshot: snapshot).errors
    }
}

private func ledgerFixture() -> LedgerDocument {
    var doc = LedgerDocument.starter()
    let book = doc.books[0]
    doc.books.append(LedgerBook(name: "合成第二账本"))
    var usd = LedgerAccount(name: "合成美元钱包", openingBalanceMinor: 500, bookID: book.id, currencyCode: "USD")
    usd.assetValuationRate = "7.00"
    doc.accounts.append(usd)
    let date = Date(timeIntervalSince1970: 1_780_000_000)
    doc.entries = [
        LedgerEntry(date: date, kind: .income, amountMinor: 5000, accountID: doc.accounts[0].id,
                    category: "工资", note: "合成收入", bookID: book.id),
        LedgerEntry(date: date, kind: .expense, amountMinor: 1400, accountID: usd.id,
                    category: "服饰", note: "合成 & <美元支出>", bookID: book.id, currencyCode: "USD",
                    exchangeRate: "7.00", originalAmountMinor: 200)
    ]
    return doc
}

extension ApolloCostCoreTests {
    #if !canImport(XCTest)
    @Test
    #endif
    func testExcelExportPartsCurrenciesAndNoOverwrite() throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("synthetic.xlsx")
        let doc = ledgerFixture()
        try LedgerExcelExporter.write(doc, to: url)
        let archive = try Data(contentsOf: url)
        func part(_ path: String) throws -> String {
            let bytes = try LedgerZipArchive.readEntry(named: path, from: archive, maxBytes: 100_000)
            let parser = XMLParser(data: bytes)
            equal(parser.parse() && parser.parserError == nil, true)
            return try required(String(data: bytes, encoding: .utf8))
        }
        let types = try part("[Content_Types].xml")
        let relationships = try part("xl/_rels/workbook.xml.rels")
        for index in 1...3 {
            equal(types.contains("/xl/worksheets/sheet\(index).xml"), true)
            equal(relationships.contains("Target=\"worksheets/sheet\(index).xml\""), true)
        }
        equal(try part("_rels/.rels").contains("Target=\"xl/workbook.xml\""), true)
        let workbook = try part("xl/workbook.xml")
        for name in ["流水", "账户", "账本"] { equal(workbook.contains("name=\"\(name)\""), true) }
        let entries = try part("xl/worksheets/sheet1.xml")
        for field in ["CNY", "USD", "合成 &amp; &lt;美元支出&gt;", "<v>14.00</v>", "<v>2.00</v>", "7.00"] {
            equal(entries.contains(field), true)
        }
        equal(try part("xl/worksheets/sheet2.xml").contains("合成美元钱包"), true)
        equal(try part("xl/worksheets/sheet3.xml").contains("合成第二账本"), true)
        #if os(macOS)
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unzip.arguments = ["-tqq", url.path]
        try unzip.run()
        unzip.waitUntilExit()
        equal(unzip.terminationStatus, 0)
        #endif
        var collision: NSError?
        do { try LedgerExcelExporter.write(.starter(), to: url) } catch { collision = error as NSError }
        equal(collision?.domain, NSCocoaErrorDomain)
        equal(collision?.code, CocoaError.fileWriteFileExists.rawValue)
        equal(try Data(contentsOf: url), archive)
        equal(try FileManager.default.contentsOfDirectory(atPath: dir.path), [url.lastPathComponent])
    }

    #if !canImport(XCTest)
    @Test
    #endif
    @MainActor func testSingleSheetImportCommitAndReload() async throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("ledger.json")
        let doc = LedgerDocument.starter()
        try LedgerPersistence(fileURL: url).save(doc)
        let preferences = try LedgerFilePreferences(fileURL: dir.appendingPathComponent("prefs.json"))
        let store = LedgerStore(fileURL: url, preferences: preferences)
        let preview = await store.previewCSVImport(data: try Template.data(), fileName: "合成.xlsx")
        equal(preview.errors, [])
        equal(preview.canCommit, true)
        equal(preview.stagedEntries.first?.amountMinor, 1234)
        equal(preview.stagedEntries.first?.note, "合成 & <样本>")
        let date = try required(preview.stagedEntries.first?.date)
        let formatter = LedgerCSVImport.ordinaryDateFormatter(timeZoneID: TimeZone.current.identifier)
        equal(formatter.string(from: date), "2026年11月15日 12:00:00")
        equal(store.commitCSVImport(preview), nil)
        let reloaded = LedgerStore(fileURL: url, preferences: preferences)
        equal(reloaded.balanceMinor(for: doc.accounts[0].id), 98_766)
        equal(reloaded.entries.first?.note, "合成 & <样本>")
    }

    #if !canImport(XCTest)
    @Test
    #endif
    func testInvalidWorkbookXMLAndFormulaMessages() throws {
        let formula = Template.transaction.replacingOccurrences(of: "<v>12.34</v>", with: "<f>6+6.34</f><v>12.34</v>")
        equal(Template.errors(for: try Template.data(rows: Template.heading + formula)), ["XLSX 含有公式。请将公式替换为值后再导入。"])
        let unreadable = ["无法读取 XLSX 工作簿。请检查文件是否损坏或加密。"]
        for preamble in ["<!DOCTYPE worksheet [<!ENTITY ext SYSTEM \"urn:apollo:synthetic\">]>", "\u{0}", "<broken>"] {
            equal(Template.errors(for: try Template.data(preamble: preamble)), unreadable)
        }
        equal(Template.errors(for: try Template.data(state: "veryHidden")), ["XLSX 必须只包含一张可见的模板工作表。"])
    }

    #if !canImport(XCTest)
    @Test
    #endif
    func testWorkbookImportResourceLimits() throws {
        func row(_ i: Int, text: String) -> String { "<row r=\"\(i)\">" + Template.inline("A\(i)", text) + "</row>" }
        let fullCell = String(repeating: "x", count: 16 * 1024)
        equal(Template.errors(for: try Template.data(rows: Template.heading + row(2, text: fullCell + "x"))),
              ["XLSX 单元格超过 16 KiB 上限。"])
        let total = (2...321).map { row($0, text: fullCell) }.joined()
        equal(Template.errors(for: try Template.data(rows: Template.heading + total)), ["XLSX 展开的单元格文本超过 5 MiB 上限。"])
        let many = (2...5002).map { "<row r=\"\($0)\"/>" }.joined()
        equal(Template.errors(for: try Template.data(rows: Template.heading + many)), ["XLSX 数据行超过 5000 行上限。"])
        let part = try LedgerZipArchive.write(entries: [("xl/workbook.xml", Data(repeating: 32, count: 12 * 1024 * 1024 + 1))])
        equal(Template.errors(for: part), ["XLSX 内部文件超过读取上限。"])
    }
}

private func imageBytes(type: UTType, width: Int, height: Int) throws -> Data {
    let ctx = try required(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
        bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    ctx.setFillColor(red: 0.25, green: 0.5, blue: 1, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let image = try required(ctx.makeImage())
    let buffer = NSMutableData()
    let writer = try required(CGImageDestinationCreateWithData(buffer, type.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(writer, image, nil)
    equal(CGImageDestinationFinalize(writer), true)
    return buffer as Data
}

extension ApolloCostCoreTests {
    #if !canImport(XCTest)
    @Test
    #endif
    func testAttachmentThumbnailPrepareAndRollback() throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let input = dir.appendingPathComponent("input.png")
        let bytes = try imageBytes(type: .png, width: 40, height: 20)
        try bytes.write(to: input)
        let storage = LedgerImageStorage(directory: dir)
        let preview = try required(storage.thumbnailCGImage(.file(input)))
        equal([preview.width, preview.height], [40, 20])
        let result = try storage.prepare([.file(input)], allowedExisting: [])
        equal(result.paths.count, 1)
        let path = try required(result.paths.first)
        let thumbnail = try required(storage.thumbnailCGImage(.existing(path)))
        equal([thumbnail.width, thumbnail.height], [40, 20])
        result.rollback()
        equal(FileManager.default.fileExists(atPath: dir.appendingPathComponent("attachments").path), false)
        equal(try Data(contentsOf: input), bytes)
        let invalid = dir.appendingPathComponent("missing.png")
        var rejected = false
        do { _ = try storage.prepare([.file(input), .file(invalid)], allowedExisting: []) } catch { rejected = true }
        equal(rejected, true)
        equal(try FileManager.default.contentsOfDirectory(atPath: dir.path), ["input.png"])
    }

    #if !canImport(XCTest)
    @Test
    #endif
    @MainActor func testIconNormalizesToPNGAndPersists() async throws {
        let memory = MemoryPreferences()
        let icons = SystemIconPreferences(defaults: memory)
        let jpeg = try imageBytes(type: .jpeg, width: 800, height: 400)
        equal(icons.setColor("#ABCDEF", for: "转账"), true)
        equal(icons.setImage(jpeg, for: "转账"), true)
        let bytes = try required(icons.imageData(for: "转账"))
        equal(icons.colors["转账"], nil)
        let source = try required(CGImageSourceCreateWithData(bytes as CFData, nil))
        equal(CGImageSourceGetType(source) as String?, UTType.png.identifier)
        let image = try required(CGImageSourceCreateImageAtIndex(source, 0, nil))
        equal([image.width, image.height], [512, 256])
        equal(icons.setImage(Data([0xff]), for: "转账"), false)
        equal(SystemIconPreferences(defaults: memory).imageData(for: "转账"), bytes)
        equal(SystemIconPreferences(defaults: MemoryPreferences()).imageData(for: "转账"), nil)
    }

    #if !canImport(XCTest)
    @Test
    #endif
    @MainActor func testLedgerStoreBaseAndForeignPostingsSurviveReload() async throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("ledger.json")
        let doc = ledgerFixture()
        let cash = doc.accounts[0], bank = doc.accounts[1], usd = doc.accounts[2]
        try LedgerPersistence(fileURL: url).save(doc)
        let prefs = MemoryPreferences()
        let store = LedgerStore(fileURL: url, preferences: prefs)
        equal(store.storageMessage, nil)
        equal(store.balanceMinor(for: cash.id), 105_000)
        equal(store.balanceMinor(for: usd.id), 300)
        equal(store.assetBalanceMinor(for: usd.id), 2_100)
        let transfer = store.makeDraft(kind: .transfer)
        transfer.fromAccountID = cash.id
        transfer.toAccountID = bank.id
        transfer.amountText = "8.00"
        equal(store.save(transfer), nil)
        let reloaded = LedgerStore(fileURL: url, preferences: prefs)
        equal(reloaded.entries.count, 3)
        equal(reloaded.balanceMinor(for: cash.id), 104_200)
        equal(reloaded.balanceMinor(for: bank.id), 50_800)
        equal(reloaded.balanceMinor(for: usd.id), 300)
        let persisted = try LedgerPersistence(fileURL: url).loadOrSeed(allowSeeding: false)
        let totals = try required(LedgerSearchEngine.summary(reloaded.entries, document: persisted))
        equal(totals.expense, 1400)
        equal(totals.income, 5000)
        equal(reloaded.entries.first { $0.currencyCode == "USD" }?.originalAmountMinor, 200)
    }
}

extension ApolloCostCoreTests {
    #if !canImport(XCTest)
    @Test
    #endif
    func testZipRejectsBrokenDeflateAndFieldOverflow() throws {
        let original = try LedgerZipArchive.write(entries: [("x", Data(repeating: 65, count: 4096))])
        let directory = centralOffset(original)
        let compressed = readLE(original, at: 18, length: 4)
        for change in [-1, 1] {
            var archive = original
            if change < 0 { archive.remove(at: directory - 1) } else { archive.insert(0, at: directory) }
            writeLE(compressed + change, in: &archive, at: 18, length: 4)
            writeLE(compressed + change, in: &archive, at: directory + change + 20, length: 4)
            writeLE(directory + change, in: &archive, at: archive.count - 6, length: 4)
            equal(zipError(archive) != nil, true)
        }
        for (entries, expected): ([(path: String, data: Data)], LedgerZipArchive.ErrorCode) in [
            ([(String(repeating: "a", count: 65_536), Data())], .invalidPath),
            ([("x", Data()), ("x", Data())], .invalidPath),
            (Array(repeating: ("x", Data()), count: 65_535), .archiveLimit)
        ] {
            var code: Int?
            do { _ = try LedgerZipArchive.write(entries: entries) } catch { code = (error as NSError).code }
            equal(code, expected.rawValue)
        }
    }

    #if !canImport(XCTest)
    @Test
    #endif
    func testConcurrentExcelExportPublishesOneCompleteFile() async throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("shared.xlsx")
        let outcomes = await withTaskGroup(of: Int.self, returning: [Int].self) { group in
            for _ in 0..<8 {
                group.addTask {
                    do {
                        try LedgerExcelExporter.write(ledgerFixture(), to: url)
                        return 0
                    } catch { return (error as NSError).code }
                }
            }
            var result: [Int] = []
            for await value in group { result.append(value) }
            return result
        }
        equal(outcomes.filter { $0 == 0 }.count, 1)
        equal(outcomes.filter { $0 == CocoaError.fileWriteFileExists.rawValue }.count, 7)
        let archive = try Data(contentsOf: url)
        equal(try LedgerZipArchive.readEntry(named: "xl/workbook.xml", from: archive, maxBytes: 4096).isEmpty, false)
        equal(try FileManager.default.contentsOfDirectory(atPath: dir.path), ["shared.xlsx"])
    }
}
