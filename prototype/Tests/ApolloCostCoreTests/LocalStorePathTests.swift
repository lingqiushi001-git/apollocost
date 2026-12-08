#if os(iOS)
import Foundation
import Testing
@testable import ApolloCostCore

@Suite
@MainActor
struct LocalStorePathTests {
    private let files = FileManager.default

    @Test(arguments: [URL.documentsDirectory, FileManager.default.temporaryDirectory])
    func createsAndReopensLedgerWithPreferencesUnderAllowedRoot(_ root: URL) throws {
        let directory = root.appendingPathComponent("ApolloCostTests-\(UUID())", isDirectory: true)
        defer { try? files.removeItem(at: directory) }
        let url = directory.appendingPathComponent("new/nested/ledger.json")

        let store = try LedgerStartup.openLocalStore(at: url)
        #expect(store.setCustomRate("7.18", for: "USD") == nil)
        #expect(files.fileExists(atPath: url.path))
        #expect(files.fileExists(atPath: url.deletingLastPathComponent()
            .appendingPathComponent("ledger.preferences.json").path))
        let reopened = try LedgerStartup.openLocalStore(at: url)
        #expect(reopened.books.map(\.id) == store.books.map(\.id))
        #expect(reopened.customRate(for: "USD") == "7.18")
    }

    @Test func openingThroughDirectoryAliasKeepsWritingToValidatedLocation() throws {
        let root = files.temporaryDirectory.appendingPathComponent("ApolloCostTests-\(UUID())", isDirectory: true)
        defer { try? files.removeItem(at: root) }
        let target = root.appendingPathComponent("target", isDirectory: true)
        let other = root.appendingPathComponent("other", isDirectory: true)
        let alias = root.appendingPathComponent("alias", isDirectory: true)
        try files.createDirectory(at: target, withIntermediateDirectories: true)
        try files.createDirectory(at: other, withIntermediateDirectories: false)
        try files.createSymbolicLink(at: alias, withDestinationURL: target)

        let store = try LedgerStartup.openLocalStore(at: alias.appendingPathComponent("new/nested/ledger.json"))
        try files.removeItem(at: alias)
        try files.createSymbolicLink(at: alias, withDestinationURL: other)
        let replacement = LedgerDocument.starter()
        #expect(store.replaceLocalLedger(with: replacement) == nil)
        #expect(store.setCustomRate("7.18", for: "USD") == nil)

        let reopened = try LedgerStartup.openLocalStore(at: target.appendingPathComponent("new/nested/ledger.json"))
        #expect(reopened.books.map(\.id) == replacement.books.map(\.id))
        #expect(reopened.customRate(for: "USD") == "7.18")
        #expect(!files.fileExists(atPath: other.appendingPathComponent("new").path))
    }

    @Test func rejectsDirectoryWithSimilarNameOutsideAllowedRoots() throws {
        let temporary = files.temporaryDirectory
        let sibling = temporary.deletingLastPathComponent()
            .appendingPathComponent(temporary.lastPathComponent + "-ApolloCostTests-\(UUID())", isDirectory: true)
        defer { try? files.removeItem(at: sibling) }

        #expect(throws: CocoaError(.fileReadNoPermission)) {
            try LedgerStartup.openLocalStore(at: sibling.appendingPathComponent("new/nested/ledger.json"))
        }
        #expect(!files.fileExists(atPath: sibling.path))
    }

    @Test(arguments: [true, false])
    func rejectsDirectorySymlinkToOutsideAllowedRoots(_ targetExists: Bool) throws {
        let root = files.temporaryDirectory.appendingPathComponent("ApolloCostTests-\(UUID())", isDirectory: true)
        let target = URL.cachesDirectory.appendingPathComponent("ApolloCostTests-\(UUID())", isDirectory: true)
        defer {
            try? files.removeItem(at: root)
            try? files.removeItem(at: target)
        }
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        if targetExists {
            try files.createDirectory(at: target, withIntermediateDirectories: true)
        }
        let alias = root.appendingPathComponent("alias", isDirectory: true)
        try files.createSymbolicLink(at: alias, withDestinationURL: target)

        #expect(throws: CocoaError(.fileReadNoPermission)) {
            try LedgerStartup.openLocalStore(at: alias.appendingPathComponent("new/nested/ledger.json"))
        }
        #expect(!files.fileExists(atPath: target.appendingPathComponent("new").path))
        #expect(files.fileExists(atPath: target.path) == targetExists)
    }
}
#endif
