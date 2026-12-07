import CoreGraphics
import CryptoKit
import Foundation
import ImageIO

@main
struct LocalPreferencesCheck {
    static var checks = 0

    static func main() throws {
        let png = try makePNG(color: [220, 40, 30, 255])
        try verifyDefaultsAndRoundTrip(png: png)
        try verifyRecordValidation()
        try verifyIconValidation(png: png)
        try verifyUserDefaultsTypeFailures(png: png)
        try verifyOverviewMappings()
        try verifyVersionAndSizeLimits()

        print("PASS: \(checks) assertions across typed preference capture, validation, and round-trip")
    }

    private static func verifyDefaultsAndRoundTrip(png: Data) throws {
        try withSuite { _, defaults in
            let empty = try LedgerLocalPreferenceSnapshot.capture(from: defaults)
            check(empty == LedgerLocalPreferenceSnapshot(), "absent keys use the existing typed defaults")
            check(empty.overviewCycle == .month, "missing overview key follows ReplicaOverviewState's month fallback")

            let suiteName = UUID().uuidString
            let defaultsWithValues = UserDefaults(suiteName: suiteName)!
            defer { defaultsWithValues.removePersistentDomain(forName: suiteName) }

            let bookID = UUID()
            let staleBookID = UUID()
            let staleAccountID = UUID()
            let record = LedgerLocalPreferenceSnapshot.RecordValues(
                automaticRemarks: false,
                preciseTime: true,
                largeKeyboard: true,
                descendingNumbers: true,
                showsMultiply: false,
                deletePosition: "键盘左下",
                inlineCategories: true,
                remindsAccount: false,
                recommendsCategoryAccount: true,
                recommendsLastAccount: false,
                allowsHiddenAccounts: true,
                expenseAccounts: [bookID.uuidString: staleAccountID.uuidString],
                incomeAccounts: [staleBookID.uuidString: UUID().uuidString],
                visibleOptions: ["图片", "账户", "标签", "手续费", "优惠", "报销"]
            )
            let recordData = try JSONEncoder().encode(record)
            defaultsWithValues.set(recordData, forKey: "ApolloCost.recordPreferences.v1")
            defaultsWithValues.set(["转账": "#a1B2c3"], forKey: "ApolloCost.systemIconColors.v1")
            defaultsWithValues.set(["分期利息": png], forKey: "ApolloCost.systemIconImages.v1")
            defaultsWithValues.set(bookID.uuidString, forKey: "ApolloCost.activeBookID")
            defaultsWithValues.set(true, forKey: "ApolloCost.showsHiddenAccountsAndBills")
            defaultsWithValues.set("按周统计", forKey: "ReplicaOverviewCycle.v1")
            defaultsWithValues.set(["咖啡", "房租", "实验词条"], forKey: "ApolloCost.searchHistory")
            defaultsWithValues.set("must remain outside the snapshot", forKey: "unrelated.sentinel")

            let preferenceKeys = [
                "ApolloCost.recordPreferences.v1", "ApolloCost.systemIconColors.v1",
                "ApolloCost.systemIconImages.v1", "ApolloCost.activeBookID",
                "ApolloCost.showsHiddenAccountsAndBills", "ReplicaOverviewCycle.v1",
                "ApolloCost.searchHistory", LedgerLocalPreferenceSnapshot.automaticRecurringExecutionKey, "unrelated.sentinel"
            ]
            let before = explicitValues(defaultsWithValues, keys: preferenceKeys)
            let captured = try LedgerLocalPreferenceSnapshot.capture(from: defaultsWithValues)
            var requestedKeys: [String] = []
            let getterCaptured = try LedgerLocalPreferenceSnapshot.capture(readValue: { key in
                requestedKeys.append(key)
                return before[key]
            })
            let after = explicitValues(defaultsWithValues, keys: preferenceKeys)
            check(NSDictionary(dictionary: before).isEqual(to: after), "capture does not mutate any inspected source-suite values")
            check(getterCaptured == captured, "explicit getter capture matches injected UserDefaults capture")
            check(Set(requestedKeys) == Set(preferenceKeys.filter { $0 != "unrelated.sentinel" }) && requestedKeys.count == 8,
                  "getter capture reads only the eight declared preference keys")
            check(captured.recordPreferences == record, "all existing RecordPreferenceValues fields are captured without loss")
            check(captured.systemIconColors == ["转账": "#a1B2c3"], "icon colors are retained exactly")
            check(captured.systemIconImages["分期利息"] == png, "PNG icon bytes are retained without re-encoding")
            check(captured.activeBookID == bookID && captured.showsHiddenAccountsAndBills,
                  "current book and hidden-account flag are captured")
            check(captured.overviewCycle == .week, "legacy Chinese overview value maps to typed week enum")
            check(captured.searchHistory == ["咖啡", "房租", "实验词条"], "search history is captured in order")
            check(captured.recordPreferences.expenseAccounts[bookID.uuidString] == staleAccountID.uuidString &&
                  captured.recordPreferences.incomeAccounts[staleBookID.uuidString] != nil,
                  "well-formed stale account/book UUID references remain unchanged")

            let encoded = try captured.encoded()
            let decoded = try LedgerLocalPreferenceSnapshot.decode(encoded)
            check(decoded == captured, "snapshot JSON round-trip preserves all typed values")
            check(decoded.systemIconImages["分期利息"] == png, "snapshot JSON round-trip preserves original PNG bytes")
        }
    }

    private static func verifyRecordValidation() throws {
        var invalidOptions = LedgerLocalPreferenceSnapshot.RecordValues(visibleOptions: ["账户", "账户"])
        try expectError(.invalidVisibleOptions, "duplicate visible options are rejected") {
            try LedgerLocalPreferenceSnapshot(recordPreferences: invalidOptions).validate()
        }
        invalidOptions.visibleOptions = ["未知选项"]
        try expectError(.invalidVisibleOptions, "visible options outside the six-item whitelist are rejected") {
            try LedgerLocalPreferenceSnapshot(recordPreferences: invalidOptions).validate()
        }
        try expectError(.invalidDeletePosition, "unsupported keyboard delete placement is rejected") {
            try LedgerLocalPreferenceSnapshot(recordPreferences: .init(deletePosition: "中间")).validate()
        }

        let bookID = UUID()
        let accountID = UUID()
        try expectError(.invalidUUID, "noncanonical lowercase book UUID is rejected") {
            let values = LedgerLocalPreferenceSnapshot.RecordValues(expenseAccounts: [bookID.uuidString.lowercased(): accountID.uuidString])
            try LedgerLocalPreferenceSnapshot(recordPreferences: values).validate()
        }
        try expectError(.invalidUUID, "malformed account UUID is rejected") {
            let values = LedgerLocalPreferenceSnapshot.RecordValues(incomeAccounts: [bookID.uuidString: "not-a-uuid"])
            try LedgerLocalPreferenceSnapshot(recordPreferences: values).validate()
        }

        var boundaryMap: [String: String] = [:]
        for _ in 0..<512 { boundaryMap[UUID().uuidString] = accountID.uuidString }
        try LedgerLocalPreferenceSnapshot(recordPreferences: .init(expenseAccounts: boundaryMap)).validate()
        check(true, "512 account preference mappings are accepted")

        var oversizedMap: [String: String] = [:]
        for _ in 0..<513 { oversizedMap[UUID().uuidString] = accountID.uuidString }
        try expectError(.tooManyMapEntries, "513 account preference mappings are rejected") {
            try LedgerLocalPreferenceSnapshot(recordPreferences: .init(expenseAccounts: oversizedMap)).validate()
        }

        try expectError(.searchHistoryTooLarge, "search history is capped at 20 items") {
            try LedgerLocalPreferenceSnapshot(searchHistory: Array(repeating: "q", count: 21)).validate()
        }
        try expectError(.searchHistoryTooLarge, "search history item length is capped at 512 characters") {
            try LedgerLocalPreferenceSnapshot(searchHistory: [String(repeating: "字", count: 513)]).validate()
        }
    }

    private static func verifyIconValidation(png: Data) throws {
        check(LedgerSystemIconSpec.validHex("#a1B2c3"), "shared icon hex validator accepts six ASCII hex digits")
        check(!LedgerSystemIconSpec.validHex("#12345G") && !LedgerSystemIconSpec.validHex("#1234567"),
              "shared icon hex validator rejects malformed colors")

        try LedgerLocalPreferenceSnapshot(systemIconImages: ["转账": png]).validate()
        check(true, "valid single-frame PNG icon is accepted")

        try expectError(.invalidIconTitle, "unknown icon title is rejected") {
            try LedgerLocalPreferenceSnapshot(systemIconColors: ["不存在": "#112233"]).validate()
        }
        try expectError(.invalidHexColor, "invalid color override is rejected") {
            try LedgerLocalPreferenceSnapshot(systemIconColors: ["转账": "blue"]).validate()
        }
        try expectError(.iconColorImageConflict, "color and image overrides for the same title are rejected") {
            try LedgerLocalPreferenceSnapshot(systemIconColors: ["转账": "#112233"],
                                              systemIconImages: ["转账": png]).validate()
        }
        try expectError(.invalidPNG, "corrupt or non-PNG bytes are rejected") {
            try LedgerLocalPreferenceSnapshot(systemIconImages: ["转账": Data("not a png".utf8)]).validate()
        }

        let tooLarge = Data(repeating: 0x5a, count: LedgerSystemIconSpec.maximumImageBytes + 1)
        try expectError(.iconImageTooLarge, "single icon image byte limit is enforced before decoding") {
            try LedgerLocalPreferenceSnapshot(systemIconImages: ["转账": tooLarge]).validate()
        }
        let totalTooLarge = Data(repeating: 0x5a, count: 6 * 1024 * 1024)
        try expectError(.iconImagesTooLarge, "combined icon image byte limit is enforced") {
            try LedgerLocalPreferenceSnapshot(systemIconImages: [
                "转账": totalTooLarge, "分期利息": totalTooLarge, "优惠": totalTooLarge
            ]).validate()
        }

        let widePNG = try pngWithDimensions(png, width: 4_097, height: 1)
        try expectError(.imageDimensionsTooLarge, "4097-pixel PNG side is rejected before raster decode") {
            try LedgerLocalPreferenceSnapshot(systemIconImages: ["转账": widePNG]).validate()
        }
    }

    private static func verifyUserDefaultsTypeFailures(png: Data) throws {
        try expectCaptureError(.invalidStoredType, "record preference key with wrong type fails as a whole") { defaults in
            defaults.set("not JSON data", forKey: "ApolloCost.recordPreferences.v1")
        }
        try expectCaptureError(.invalidStoredType, "icon color value with wrong type fails as a whole") { defaults in
            defaults.set(["转账": 123], forKey: "ApolloCost.systemIconColors.v1")
        }
        try expectCaptureError(.invalidStoredType, "icon image value with wrong type fails as a whole") { defaults in
            defaults.set(["转账": "not Data"], forKey: "ApolloCost.systemIconImages.v1")
        }
        try expectCaptureError(.invalidUUID, "malformed active book UUID fails as a whole") { defaults in
            defaults.set("bad-id", forKey: "ApolloCost.activeBookID")
        }
        try expectCaptureError(.invalidUUID, "noncanonical lowercase active book UUID fails as a whole") { defaults in
            defaults.set(UUID().uuidString.lowercased(), forKey: "ApolloCost.activeBookID")
        }
        try expectCaptureError(.invalidStoredType, "numeric 1 is not accepted as a Boolean preference") { defaults in
            defaults.set(NSNumber(value: 1), forKey: "ApolloCost.showsHiddenAccountsAndBills")
        }
        try expectCaptureError(.invalidOverviewCycle, "unknown stored overview cycle fails instead of falling back") { defaults in
            defaults.set("全部统计", forKey: "ReplicaOverviewCycle.v1")
        }
        try expectCaptureError(.invalidStoredType, "mixed-type search history fails as a whole") { defaults in
            defaults.set(["valid", 7], forKey: "ApolloCost.searchHistory")
        }
        try expectCaptureError(.invalidVisibleOptions, "invalid visible option in stored record JSON fails as a whole") { defaults in
            let record = LedgerLocalPreferenceSnapshot.RecordValues(visibleOptions: ["账户", "账户"])
            defaults.set(try JSONEncoder().encode(record), forKey: "ApolloCost.recordPreferences.v1")
        }
        try expectCaptureError(.recordDataTooLarge, "oversized stored record JSON fails before decoding") { defaults in
            defaults.set(Data(repeating: 0, count: LedgerLocalPreferenceSnapshot.maximumRecordPreferenceBytes + 1),
                         forKey: "ApolloCost.recordPreferences.v1")
        }
        try expectCaptureError(.invalidPNG, "stored PNG bytes are validated, not silently filtered") { defaults in
            defaults.set(["转账": Data("broken".utf8)], forKey: "ApolloCost.systemIconImages.v1")
        }

        // A valid capture may preserve a stale UUID even when no matching ledger exists.
        try withSuite { _, defaults in
            let stale = UUID().uuidString
            let book = UUID().uuidString
            let record = LedgerLocalPreferenceSnapshot.RecordValues(expenseAccounts: [book: stale])
            defaults.set(try JSONEncoder().encode(record), forKey: "ApolloCost.recordPreferences.v1")
            defaults.set(png, forKey: "unused.test.image")
            let snapshot = try LedgerLocalPreferenceSnapshot.capture(from: defaults)
            check(snapshot.recordPreferences.expenseAccounts[book] == stale,
                  "capture preserves a canonical stale account UUID without resolving it against a ledger")
        }
    }

    private static func verifyVersionAndSizeLimits() throws {
        let unknownVersion = LedgerLocalPreferenceSnapshot(version: 2)
        try expectError(.unsupportedVersion, "unknown snapshot version is rejected") {
            try unknownVersion.validate()
        }
        let unknownVersionJSON = try JSONEncoder().encode(unknownVersion)
        try expectError(.unsupportedVersion, "unknown encoded snapshot version is rejected") {
            _ = try LedgerLocalPreferenceSnapshot.decode(unknownVersionJSON)
        }
        try expectError(.invalidSnapshotJSON, "malformed snapshot JSON is rejected") {
            _ = try LedgerLocalPreferenceSnapshot.decode(Data("{\"version\":\"one\"}".utf8))
        }
        try expectError(.encodedDataTooLarge, "encoded snapshot input above 24 MiB is rejected before JSON decoding") {
            _ = try LedgerLocalPreferenceSnapshot.decode(Data(repeating: 0x20,
                count: LedgerLocalPreferenceSnapshot.maximumEncodedBytes + 1))
        }

        let valid = LedgerLocalPreferenceSnapshot()
        let encoded = try valid.encoded()
        check(encoded.count <= LedgerLocalPreferenceSnapshot.maximumEncodedBytes,
              "valid snapshot encoding remains under the 24 MiB JSON cap")
        check(LedgerLocalPreferenceSnapshot.knownUserDefaultsKeys.count == 8,
              "capture has an explicit eight-key allowlist and no whole-domain enumeration")
    }

    private static func verifyOverviewMappings() throws {
        try withSuite { _, defaults in
            let pairs: [(String, LedgerLocalPreferenceSnapshot.OverviewCycle)] = [
                ("按周统计", .week), ("按月统计", .month), ("按年统计", .year)
            ]
            for (storedValue, expected) in pairs {
                defaults.set(storedValue, forKey: LedgerLocalPreferenceSnapshot.overviewCycleKey)
                let captured = try LedgerLocalPreferenceSnapshot.capture(from: defaults)
                check(captured.overviewCycle == expected && expected.existingDefaultsValue == storedValue,
                      "legacy overview value \(storedValue) round-trips to \(expected.rawValue)")
            }
        }
    }

    private static func withSuite(_ body: (String, UserDefaults) throws -> Void) throws {
        let suiteName = "LedgerLocalPreferencesCheck.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        try body(suiteName, defaults)
    }

    private static func explicitValues(_ defaults: UserDefaults, keys: [String]) -> [String: Any] {
        var output: [String: Any] = [:]
        for key in keys {
            if let value = defaults.object(forKey: key) { output[key] = value }
        }
        return output
    }

    private static func expectCaptureError(
        _ expected: LedgerLocalPreferenceSnapshot.SnapshotError.Code,
        _ label: String,
        seed: (UserDefaults) throws -> Void
    ) throws {
        try withSuite { _, defaults in
            try seed(defaults)
            try expectError(expected, label) {
                _ = try LedgerLocalPreferenceSnapshot.capture(from: defaults)
            }
        }
    }

    private static func expectError(
        _ expected: LedgerLocalPreferenceSnapshot.SnapshotError.Code,
        _ label: String,
        operation: () throws -> Void
    ) throws {
        do {
            try operation()
            check(false, "\(label): operation unexpectedly succeeded")
        } catch let error as LedgerLocalPreferenceSnapshot.SnapshotError {
            check(error.code == expected, "\(label): got \(error.localizedDescription)")
        }
    }

    private static func makePNG(color: [UInt8]) throws -> Data {
        let pixelData = Data(color)
        guard let provider = CGDataProvider(data: pixelData as CFData) else { throw FixtureError.failed }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let image = CGImage(width: 1, height: 1, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: 4, space: colorSpace, bitmapInfo: info,
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else {
            throw FixtureError.failed
        }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, "public.png" as CFString, 1, nil) else {
            throw FixtureError.failed
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw FixtureError.failed }
        return output as Data
    }

    private static func pngWithDimensions(_ png: Data, width: UInt32, height: UInt32) throws -> Data {
        guard png.count >= 33 else { throw FixtureError.failed }
        var output = png
        writeUInt32BE(width, into: &output, at: 16)
        writeUInt32BE(height, into: &output, at: 20)
        let crc = crc32(output[12..<29])
        writeUInt32BE(crc, into: &output, at: 29)
        return output
    }

    private static func writeUInt32BE(_ value: UInt32, into data: inout Data, at offset: Int) {
        data[offset] = UInt8((value >> 24) & 0xff)
        data[offset + 1] = UInt8((value >> 16) & 0xff)
        data[offset + 2] = UInt8((value >> 8) & 0xff)
        data[offset + 3] = UInt8(value & 0xff)
    }

    private static func crc32(_ bytes: Data.SubSequence) -> UInt32 {
        var crc: UInt32 = 0xffff_ffff
        for byte in bytes {
            crc ^= UInt32(byte)
            for _ in 0..<8 { crc = (crc & 1) == 1 ? (crc >> 1) ^ 0xedb8_8320 : crc >> 1 }
        }
        return crc ^ 0xffff_ffff
    }

    private static func check(_ condition: @autoclosure () -> Bool, _ label: String) {
        checks += 1
        guard condition() else {
            fputs("FAIL: \(label)\n", stderr)
            exit(1)
        }
    }
}

private enum FixtureError: Error { case failed }
