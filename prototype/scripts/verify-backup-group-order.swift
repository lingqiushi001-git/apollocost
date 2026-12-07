import Foundation

private enum CheckFailure: Error { case failed(String) }

@main enum BackupGroupOrderChecks {
    static func main() {
        do { try run() }
        catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
    }

    private static func run() throws {
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent("ApolloCostBackupGroupOrder-\(UUID().uuidString)")
        try manager.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: directory) }
        var checks = 0
        func check(_ condition: @autoclosure () throws -> Bool, _ label: String) throws {
            guard try condition() else { throw CheckFailure.failed(label) }
            checks += 1
        }
        func rejects(_ label: String, _ body: () throws -> Void) throws {
            do { try body() }
            catch { checks += 1; return }
            throw CheckFailure.failed(label)
        }
        func rejectsWith(_ expected: LedgerBackupGroupOrderError, _ label: String, _ body: () throws -> Void) throws {
            do { try body() }
            catch let error as LedgerBackupGroupOrderError where error == expected { checks += 1; return }
            catch { throw CheckFailure.failed("\(label): unexpected error \(error)") }
            throw CheckFailure.failed(label)
        }
        let defaults: Set<String> = ["资金账户", "信用账户", "投资账户", "借贷账户"]
        let book = "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"
        let staleBook = "12345678-ABCD-4321-ABCD-123456789ABC"
        let staleGroup = "BBBBBBBB-1111-2222-3333-AAAAAAAAAAAA"
        let otherGroup = "CCCCCCCC-1111-2222-3333-BBBBBBBBBBBB"
        func snapshot(_ keys: [String]) -> LedgerBackupGroupOrderSnapshot {
            LedgerBackupGroupOrderSnapshot(byBook: [book: keys])
        }
        func decode(_ bytes: Data) throws -> LedgerBackupGroupOrderSnapshot {
            try LedgerBackupGroupOrderCodec.decode(bytes, allowedDefaultGroupKeys: defaults)
        }
        func raw(_ object: Any) throws -> Data { try JSONSerialization.data(withJSONObject: object) }

        let original = LedgerBackupGroupOrderSnapshot(byBook: [
            book: [staleGroup, "信用账户", otherGroup, "资金账户"],
            staleBook: ["借贷账户", staleGroup]
        ])
        let bytes = try LedgerBackupGroupOrderCodec.encode(original, allowedDefaultGroupKeys: defaults)
        let file = directory.appendingPathComponent("fiction.asset-groups.json")
        try bytes.write(to: file, options: .atomic)
        let restored = try decode(Data(contentsOf: file))
        try check(restored == original, "temporary-file round trip preserves all books, keys and order")
        try check(restored.byBook[book] == [staleGroup, "信用账户", otherGroup, "资金账户"], "mixed defaults and custom IDs retain exact array order")
        try check(restored.byBook[staleBook] == ["借贷账户", staleGroup], "stale canonical book/group IDs survive without ledger lookup")
        try check(try LedgerBackupGroupOrderCodec.encode(restored, allowedDefaultGroupKeys: defaults) == bytes, "encoding is stable after reopen")
        try check(try decode(raw(["version": 1, "byBook": [:]])) == LedgerBackupGroupOrderSnapshot(byBook: [:]), "empty order snapshot is valid")
        try check(try decode(raw(["version": 1, "byBook": [book: []]])).byBook[book] == [], "empty book order is valid, not a required permutation")
        let minimal = snapshot([staleGroup])
        try check(try decode(LedgerBackupGroupOrderCodec.encode(minimal, allowedDefaultGroupKeys: [])) == minimal, "caller need not supply default keys for UUID-only order")
        let customDefault = snapshot(["CALLER_default"])
        try check(try LedgerBackupGroupOrderCodec.decode(
            LedgerBackupGroupOrderCodec.encode(customDefault, allowedDefaultGroupKeys: ["CALLER_default"]),
            allowedDefaultGroupKeys: ["CALLER_default"]) == customDefault, "default names come from caller without normalization")
        try rejects("unallowed default name rejected") { _ = try LedgerBackupGroupOrderCodec.encode(customDefault, allowedDefaultGroupKeys: defaults) }
        try rejects("default name matching is case-sensitive") { _ = try LedgerBackupGroupOrderCodec.encode(snapshot(["caller_default"]), allowedDefaultGroupKeys: ["CALLER_default"]) }

        for version in [0, 2, -1] {
            try rejectsWith(.unsupportedVersion(version), "unknown version rejected") {
                _ = try decode(raw(["version": version, "byBook": [:]]))
            }
        }
        for object: [String: Any] in [
            ["byBook": [:]], ["version": 1],
            ["version": "1", "byBook": [:]], ["version": true, "byBook": [:]],
            ["version": 1, "byBook": []], ["version": 1, "byBook": NSNull()],
            ["version": 1, "byBook": [book: "资金账户"]],
            ["version": 1, "byBook": [book: [1]]],
            ["version": 1, "byBook": [book: [NSNull()]]]
        ] {
            try rejects("missing or incorrectly typed JSON fields rejected") { _ = try decode(raw(object)) }
        }
        for data in [Data(), Data("{".utf8), Data("[]".utf8), Data([0xff, 0xfe])] {
            try rejects("invalid root or bytes rejected") { _ = try decode(data) }
        }
        for id in [book.lowercased(), "not-a-uuid", " " + book, book + " ", ""] {
            try rejectsWith(.invalidBookID(id), "book IDs must be exact canonical uppercase UUIDs") {
                try LedgerBackupGroupOrderCodec.validate(LedgerBackupGroupOrderSnapshot(byBook: [id: []]), allowedDefaultGroupKeys: defaults)
            }
        }
        for key in [staleGroup.lowercased(), "unknown-group", " " + staleGroup, staleGroup + " ", ""] {
            try rejectsWith(.invalidGroupKey(bookID: book, key: key), "unknown/malformed group key rejected") {
                _ = try LedgerBackupGroupOrderCodec.encode(snapshot([key]), allowedDefaultGroupKeys: defaults)
            }
        }
        for keys in [["资金账户", "资金账户"], [staleGroup, staleGroup]] {
            try rejectsWith(.duplicateGroupKeys(bookID: book), "duplicate default/custom key rejected") {
                _ = try decode(raw(["version": 1, "byBook": [book: keys]]))
            }
        }

        var books: [String: [String]] = [:]
        for _ in 0..<512 { books[UUID().uuidString] = [] }
        let maxBooks = LedgerBackupGroupOrderSnapshot(byBook: books)
        try check(try decode(LedgerBackupGroupOrderCodec.encode(maxBooks, allowedDefaultGroupKeys: defaults)) == maxBooks, "512 books accepted")
        books[UUID().uuidString] = []
        try rejectsWith(.tooManyBooks(513), "513 books rejected") {
            try LedgerBackupGroupOrderCodec.validate(LedgerBackupGroupOrderSnapshot(byBook: books), allowedDefaultGroupKeys: defaults)
        }
        let keys = (0..<512).map { _ in UUID().uuidString }
        let maxKeys = snapshot(keys)
        try check(try decode(LedgerBackupGroupOrderCodec.encode(maxKeys, allowedDefaultGroupKeys: defaults)) == maxKeys, "512 keys accepted without reordering")
        try rejectsWith(.tooManyGroupKeys(bookID: book, count: 513), "513 keys rejected") {
            try LedgerBackupGroupOrderCodec.validate(snapshot(keys + [UUID().uuidString]), allowedDefaultGroupKeys: defaults)
        }

        // Actual input length, including whitespace, is bounded before JSON decode.
        var exactLimit = try raw(["version": 1, "byBook": [:]])
        exactLimit.append(Data(repeating: 0x20, count: LedgerBackupGroupOrderCodec.maximumBytes - exactLimit.count))
        try check(try decode(exactLimit).byBook.isEmpty, "exactly256KiB valid input accepted")
        exactLimit.append(0x20)
        try rejectsWith(.tooManyBytes(256 * 1024 + 1), "one byte over input limit rejected") { _ = try decode(exactLimit) }
        try rejectsWith(.tooManyBytes(256 * 1024 + 1), "oversized malformed bytes rejected before decoding") {
            _ = try decode(Data(repeating: 0xff, count: 256 * 1024 + 1))
        }
        let large = LedgerBackupGroupOrderSnapshot(byBook: Dictionary(uniqueKeysWithValues: (0..<16).map { _ in (UUID().uuidString, keys) }))
        try LedgerBackupGroupOrderCodec.validate(large, allowedDefaultGroupKeys: defaults)
        try rejects("valid field counts can still exceed encoded byte budget") {
            _ = try LedgerBackupGroupOrderCodec.encode(large, allowedDefaultGroupKeys: defaults)
        }
        try check(try Data(contentsOf: file) == bytes, "failed validation/encoding never changes existing temporary artifact")
        print("PASS: \(checks) isolated backup group-order codec checks")
    }
}
