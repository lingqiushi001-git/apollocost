import Foundation
import Darwin

@main
struct VerifyPreferenceMigration {
    private static var checks = 0
    private static let manager = FileManager.default

    private struct Fixture {
        let directory: URL
        let ledger: URL
        let preferenceBytes: Data?
        let scopeBytes: Data?
    }

    static func main() throws {
        let temporaryRoot = manager.temporaryDirectory.resolvingSymlinksInPath().standardizedFileURL
        let root = temporaryRoot.appendingPathComponent("ApolloCostPreferenceMigration-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }

        try testCompleteCopyAndLedgerLast(root)
        try testIdenticalPreferenceFilesCanBeReused(root)
        try testPreferencesWithoutScopeMarkerAreCopied(root)
        try testPreferenceConflictRefusesWithoutPartialCommit(root)
        try testScopeConflictRefusesWithoutPartialCommit(root)
        try testScopeMarkerWithoutPreferencesIsRejected(root)
        try testInvalidPreferencesAreRejected(root)
        try testOversizedPreferencesAreRejected(root)
        try testInvalidScopeMarkerIsRejected(root)
        try testFailedCommitRollsBackOnlyNewFiles(root)
        try testExistingLedgerDoesNotInspectBadSourcePreferences(root)

        print("PASS: \(checks) isolated preference migration checks")
    }

    private static func testCompleteCopyAndLedgerLast(_ root: URL) throws {
        let fixture = try makeFixture(root, name: "complete")
        let sourceBefore = try snapshot(fixture.directory)
        let target = root.appendingPathComponent("complete-target", isDirectory: true)
        try manager.createDirectory(at: target, withIntermediateDirectories: true)
        let sentinel = Data("preserve unrelated destination content".utf8)
        try sentinel.write(to: target.appendingPathComponent("keep.txt"))
        var commitOrder: [String] = []

        try InstalledLedgerMigration.copyIfNeeded(from: fixture.ledger,
            to: target.appendingPathComponent("ledger.json")) { staged, final in
                commitOrder.append(final.lastPathComponent)
                try manager.moveItem(at: staged, to: final)
            }

        var expected = sourceBefore
        expected["keep.txt"] = sentinel
        try expect(try snapshot(target) == expected, "copies legacy sidecars, preferences, scope marker and attachments byte-for-byte")
        try expect(try snapshot(fixture.directory) == sourceBefore, "source remains unchanged after migration")
        expect(commitOrder.last == "ledger.json", "primary ledger is committed after every auxiliary item")
        expect(commitOrder.contains("ledger.preferences.json") && commitOrder.contains("ledger.preferences-scope.json"),
               "both preference files participate in the atomic migration set")
        if let bytes = fixture.preferenceBytes {
            try expect(try LedgerLocalPreferenceSnapshot.decode(bytes).activeBookID == UUID(uuidString: "A1000000-0000-4000-8000-000000000001"),
                       "copied preference bytes decode as the expected isolated snapshot")
        } else {
            expect(false, "fixture contains preference snapshot")
        }
        if let markerBytes = fixture.scopeBytes {
            try expect(Data(contentsOf: target.appendingPathComponent("ledger.preferences-scope.json")) == markerBytes,
                       "scope marker bytes are preserved exactly")
        } else {
            expect(false, "fixture contains scope marker")
        }
    }

    private static func testIdenticalPreferenceFilesCanBeReused(_ root: URL) throws {
        let fixture = try makeFixture(root, name: "same-content")
        let target = root.appendingPathComponent("same-content-target", isDirectory: true)
        try manager.createDirectory(at: target, withIntermediateDirectories: true)
        try fixture.preferenceBytes!.write(to: target.appendingPathComponent("ledger.preferences.json"))
        try fixture.scopeBytes!.write(to: target.appendingPathComponent("ledger.preferences-scope.json"))

        try InstalledLedgerMigration.copyIfNeeded(from: fixture.ledger,
            to: target.appendingPathComponent("ledger.json"))
        let copied = try snapshot(target)
        expect(copied["ledger.preferences.json"] == fixture.preferenceBytes,
               "same-content preference sidecar is reused on retry")
        expect(copied["ledger.preferences-scope.json"] == fixture.scopeBytes,
               "same-content scope marker is reused on retry")
        expect(copied["ledger.json"] == Data("fictional ledger bytes".utf8),
               "retry completes by committing the primary ledger")
    }

    private static func testPreferencesWithoutScopeMarkerAreCopied(_ root: URL) throws {
        let fixture = try makeFixture(root, name: "preferences-only", includeScope: false)
        let target = root.appendingPathComponent("preferences-only-target", isDirectory: true)
        try manager.createDirectory(at: target, withIntermediateDirectories: true)
        try InstalledLedgerMigration.copyIfNeeded(from: fixture.ledger,
            to: target.appendingPathComponent("ledger.json"))
        let copied = try snapshot(target)
        expect(copied["ledger.preferences.json"] == fixture.preferenceBytes,
               "legacy preference snapshot without a scope marker remains migratable")
        expect(copied["ledger.preferences-scope.json"] == nil,
               "migration does not invent a scope marker absent from the source")
    }

    private static func testPreferenceConflictRefusesWithoutPartialCommit(_ root: URL) throws {
        let fixture = try makeFixture(root, name: "preferences-conflict")
        let target = root.appendingPathComponent("preferences-conflict-target", isDirectory: true)
        try manager.createDirectory(at: target, withIntermediateDirectories: true)
        let conflict = Data("different preference snapshot".utf8)
        try conflict.write(to: target.appendingPathComponent("ledger.preferences.json"))
        let before = try snapshot(target)
        expect(rejects { try InstalledLedgerMigration.copyIfNeeded(from: fixture.ledger,
            to: target.appendingPathComponent("ledger.json")) }, "different target preferences are rejected")
        try expect(try snapshot(target) == before, "preference conflict leaves target untouched and does not install ledger")
        try expect(try snapshot(fixture.directory)["ledger.preferences.json"] == fixture.preferenceBytes,
                   "preference conflict leaves source bytes unchanged")
    }

    private static func testScopeConflictRefusesWithoutPartialCommit(_ root: URL) throws {
        let fixture = try makeFixture(root, name: "scope-conflict")
        let target = root.appendingPathComponent("scope-conflict-target", isDirectory: true)
        try manager.createDirectory(at: target, withIntermediateDirectories: true)
        let conflict = Data("different scope marker".utf8)
        try conflict.write(to: target.appendingPathComponent("ledger.preferences-scope.json"))
        let before = try snapshot(target)
        expect(rejects { try InstalledLedgerMigration.copyIfNeeded(from: fixture.ledger,
            to: target.appendingPathComponent("ledger.json")) }, "different target scope markers are rejected")
        try expect(try snapshot(target) == before, "scope conflict leaves target untouched and does not install ledger")
    }

    private static func testScopeMarkerWithoutPreferencesIsRejected(_ root: URL) throws {
        let fixture = try makeFixture(root, name: "scope-without-preferences", includePreferences: false)
        let target = root.appendingPathComponent("scope-without-preferences-target", isDirectory: true)
        try manager.createDirectory(at: target, withIntermediateDirectories: true)
        expect(rejects { try InstalledLedgerMigration.copyIfNeeded(from: fixture.ledger,
            to: target.appendingPathComponent("ledger.json")) }, "scope marker without its preference snapshot is rejected")
        try expect(try manager.contentsOfDirectory(atPath: target.path).isEmpty,
                   "incomplete preference pair is rejected before any destination file is committed")
        try expect(try manager.contentsOfDirectory(atPath: fixture.directory.path).contains("ledger.json"),
                   "incomplete pair leaves source ledger in place")
    }

    private static func testInvalidPreferencesAreRejected(_ root: URL) throws {
        let fixture = try makeFixture(root, name: "invalid-preferences", includeScope: false)
        try Data("not a preference snapshot".utf8).write(to: fixture.directory.appendingPathComponent("ledger.preferences.json"))
        let target = root.appendingPathComponent("invalid-preferences-target", isDirectory: true)
        try manager.createDirectory(at: target, withIntermediateDirectories: true)
        expect(rejects { try InstalledLedgerMigration.copyIfNeeded(from: fixture.ledger,
            to: target.appendingPathComponent("ledger.json")) }, "malformed preference JSON is rejected")
        try expect(try manager.contentsOfDirectory(atPath: target.path).isEmpty,
                   "malformed preference snapshot produces no partial target migration")
    }

    private static func testOversizedPreferencesAreRejected(_ root: URL) throws {
        let fixture = try makeFixture(root, name: "oversized-preferences", includeScope: false)
        let oversized = Data(repeating: 0x20, count: LedgerLocalPreferenceSnapshot.maximumEncodedBytes + 1)
        try oversized.write(to: fixture.directory.appendingPathComponent("ledger.preferences.json"))
        let target = root.appendingPathComponent("oversized-preferences-target", isDirectory: true)
        try manager.createDirectory(at: target, withIntermediateDirectories: true)
        expect(rejects { try InstalledLedgerMigration.copyIfNeeded(from: fixture.ledger,
            to: target.appendingPathComponent("ledger.json")) }, "preference snapshot above 24 MiB is rejected")
        try expect(try manager.contentsOfDirectory(atPath: target.path).isEmpty,
                   "oversized preference snapshot produces no partial target migration")
    }

    private static func testInvalidScopeMarkerIsRejected(_ root: URL) throws {
        let fixture = try makeFixture(root, name: "invalid-scope")
        try Data("{\"format\":\"wrong\",\"version\":9}".utf8)
            .write(to: fixture.directory.appendingPathComponent("ledger.preferences-scope.json"))
        let target = root.appendingPathComponent("invalid-scope-target", isDirectory: true)
        try manager.createDirectory(at: target, withIntermediateDirectories: true)
        expect(rejects { try InstalledLedgerMigration.copyIfNeeded(from: fixture.ledger,
            to: target.appendingPathComponent("ledger.json")) }, "unsupported scope marker is rejected")
        try expect(try manager.contentsOfDirectory(atPath: target.path).isEmpty,
                   "invalid scope marker produces no partial target migration")
    }

    private static func testFailedCommitRollsBackOnlyNewFiles(_ root: URL) throws {
        let fixture = try makeFixture(root, name: "commit-failure")
        let sourceBefore = try snapshot(fixture.directory)
        let target = root.appendingPathComponent("commit-failure-target", isDirectory: true)
        try manager.createDirectory(at: target, withIntermediateDirectories: true)
        let sentinel = Data("preserve existing file".utf8)
        try sentinel.write(to: target.appendingPathComponent("sentinel.txt"))
        var moveCount = 0
        expect(rejects {
            try InstalledLedgerMigration.copyIfNeeded(from: fixture.ledger,
                to: target.appendingPathComponent("ledger.json")) { staged, final in
                    moveCount += 1
                    if moveCount == 3 { throw NSError(domain: "PreferenceMigrationTest", code: 1) }
                    try manager.moveItem(at: staged, to: final)
                }
        }, "injected mid-commit failure is reported")
        expect(moveCount == 3, "failure is injected after at least one migration item has been committed")
        try expect(try snapshot(target) == ["sentinel.txt": sentinel],
                   "failed migration removes only files created by this attempt")
        try expect(try snapshot(fixture.directory) == sourceBefore, "failed migration leaves source tree byte-exact")
        try expect(try manager.contentsOfDirectory(atPath: target.path).allSatisfy { !$0.hasPrefix(".migration-") },
                   "failed migration removes its staging directory")
    }

    private static func testExistingLedgerDoesNotInspectBadSourcePreferences(_ root: URL) throws {
        let fixture = try makeFixture(root, name: "existing-ledger-no-op")
        try Data("invalid source preference bytes".utf8)
            .write(to: fixture.directory.appendingPathComponent("ledger.preferences.json"))
        try Data("invalid marker bytes".utf8)
            .write(to: fixture.directory.appendingPathComponent("ledger.preferences-scope.json"))
        let target = root.appendingPathComponent("existing-ledger-target", isDirectory: true)
        try manager.createDirectory(at: target, withIntermediateDirectories: true)
        let existingLedger = Data("authoritative installed ledger".utf8)
        let existingPreferences = Data("authoritative installed preference file".utf8)
        try existingLedger.write(to: target.appendingPathComponent("ledger.json"))
        try existingPreferences.write(to: target.appendingPathComponent("ledger.preferences.json"))
        let before = try snapshot(target)
        var moveCount = 0

        try InstalledLedgerMigration.copyIfNeeded(from: fixture.ledger,
            to: target.appendingPathComponent("ledger.json")) { _, _ in moveCount += 1 }

        expect(moveCount == 0, "existing destination ledger returns before reading or staging source preferences")
        try expect(try snapshot(target) == before, "existing destination ledger and preferences remain authoritative")
    }

    private static func makeFixture(_ root: URL, name: String,
                                    includePreferences: Bool = true,
                                    includeScope: Bool = true) throws -> Fixture {
        let directory = root.appendingPathComponent("source-\(name)", isDirectory: true)
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let ledger = directory.appendingPathComponent("ledger.json")
        try Data("fictional ledger bytes".utf8).write(to: ledger)
        try Data("fictional filters".utf8).write(to: directory.appendingPathComponent("ledger.filters.json"))
        try Data("fictional templates".utf8).write(to: directory.appendingPathComponent("ledger.templates.json"))
        try Data("fictional asset group order".utf8).write(to: directory.appendingPathComponent("ledger.asset-groups.json"))
        let attachments = directory.appendingPathComponent("attachments", isDirectory: true)
        try manager.createDirectory(at: attachments, withIntermediateDirectories: true)
        try Data("fictional attachment bytes".utf8).write(to: attachments.appendingPathComponent("receipt.png"))

        let preferenceBytes = includePreferences ? try validPreferenceSnapshot() : nil
        let scopeBytes = includeScope
            ? Data("{ \"format\": \"ApolloCostLocalPreferenceScope\", \"version\": 1 }\n".utf8)
            : nil
        if let preferenceBytes {
            try preferenceBytes.write(to: directory.appendingPathComponent("ledger.preferences.json"))
        }
        if let scopeBytes {
            try scopeBytes.write(to: directory.appendingPathComponent("ledger.preferences-scope.json"))
        }
        return Fixture(directory: directory, ledger: ledger,
                       preferenceBytes: preferenceBytes, scopeBytes: scopeBytes)
    }

    private static func validPreferenceSnapshot() throws -> Data {
        let encoded = try LedgerLocalPreferenceSnapshot(
            activeBookID: UUID(uuidString: "A1000000-0000-4000-8000-000000000001"),
            showsHiddenAccountsAndBills: true,
            overviewCycle: .year,
            searchHistory: ["FY isolated migration"]
        ).encoded()
        return encoded + Data(" \n".utf8)
    }

    private static func snapshot(_ directory: URL) throws -> [String: Data] {
        var result: [String: Data] = [:]
        guard manager.fileExists(atPath: directory.path) else { return result }
        func walk(_ current: URL, prefix: String) throws {
            for name in try manager.contentsOfDirectory(atPath: current.path).sorted() {
                let url = current.appendingPathComponent(name)
                let relative = prefix.isEmpty ? name : prefix + "/" + name
                var info = stat()
                guard url.path.withCString({ lstat($0, &info) }) == 0 else { throw CocoaError(.fileReadUnknown) }
                let mode = info.st_mode & mode_t(S_IFMT)
                if mode == mode_t(S_IFLNK) {
                    result[relative] = Data("<symlink>".utf8)
                } else if mode == mode_t(S_IFDIR) {
                    try walk(url, prefix: relative)
                } else if mode == mode_t(S_IFREG) {
                    result[relative] = try Data(contentsOf: url)
                } else {
                    throw CocoaError(.fileReadUnsupportedScheme)
                }
            }
        }
        try walk(directory, prefix: "")
        return result
    }

    private static func rejects(_ operation: () throws -> Void) -> Bool {
        do { try operation(); return false } catch { return true }
    }

    private static func expect(_ condition: @autoclosure () throws -> Bool,
                               _ message: String) rethrows {
        checks += 1
        guard try condition() else {
            fputs("FAIL: \(message)\n", stderr)
            exit(1)
        }
    }
}
