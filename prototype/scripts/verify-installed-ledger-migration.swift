import Foundation
import Darwin

@MainActor
@main struct Check {
    private static var checks = 0

    static func main() throws {
        let manager = FileManager.default
        let arguments = CommandLine.arguments
        if arguments.count == 4, arguments[1] == "--migrate-only" {
            try InstalledLedgerMigration.copyIfNeeded(from: URL(fileURLWithPath: arguments[2]),
                                                       to: URL(fileURLWithPath: arguments[3]))
            print("PASS: isolated migration helper completed")
            return
        }
        let canonicalTemporaryDirectory = manager.temporaryDirectory.resolvingSymlinksInPath().standardizedFileURL
        let root = canonicalTemporaryDirectory.appendingPathComponent("ApolloCostMigrationCheck-\(UUID().uuidString)", isDirectory: true)
        expect(root.standardizedFileURL.path == root.resolvingSymlinksInPath().standardizedFileURL.path, "fixtures use canonical temporary paths")
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }

        let complete = try makeFixture(root, name: "complete", includeSidecars: true)
        let sourceBefore = try snapshot(complete.directory)
        let targetDirectory = root.appendingPathComponent("Application Support/ApolloCost", isDirectory: true)
        try manager.createDirectory(at: targetDirectory, withIntermediateDirectories: true)
        let targetLedger = targetDirectory.appendingPathComponent("ledger.json")
        let unrelated = Data("preserve unrelated destination file".utf8)
        try unrelated.write(to: targetDirectory.appendingPathComponent("keep-me.txt"))

        try InstalledLedgerMigration.copyIfNeeded(from: complete.ledger, to: targetLedger)
        try expect(try snapshot(targetDirectory) == sourceBefore.merging(["keep-me.txt": unrelated]) { _, new in new }, "complete first migration copies all sidecars and keeps unrelated target files")
        try expect(try snapshot(complete.directory) == sourceBefore, "migration never changes source files")

        let reopened = LedgerStore(fileURL: targetLedger)
        expect(reopened.currentBookTemplates.map(\.name) == ["迁移模板"], "reopened destination ledger can read migrated template")
        expect(reopened.savedFilters.map(\.name) == ["迁移筛选"], "reopened destination ledger can read migrated filters")
        expect(reopened.assetGroupKeys == complete.assetGroupOrder, "reopened destination ledger keeps migrated asset group order")
        let migratedImage = reopened.imageStorage.ownedURL("attachments/receipt.png")
        expect(migratedImage.flatMap { try? Data(contentsOf: $0) } == complete.imageBytes, "reopened destination resolves migrated owned attachment")

        let targetBeforeRetry = try snapshot(targetDirectory)
        try Data("stale legacy copy after normal use".utf8).write(to: complete.ledger)
        try InstalledLedgerMigration.copyIfNeeded(from: complete.ledger, to: targetLedger)
        try expect(try snapshot(targetDirectory) == targetBeforeRetry, "existing destination ledger is authoritative and migration is a complete no-op")

        let partial = try makeFixture(root, name: "partial", includeSidecars: true)
        let partialTargetDirectory = root.appendingPathComponent("partial-target", isDirectory: true)
        try manager.createDirectory(at: partialTargetDirectory, withIntermediateDirectories: true)
        let partialTargetLedger = partialTargetDirectory.appendingPathComponent("ledger.json")
        try Data(contentsOf: partial.directory.appendingPathComponent("ledger.filters.json"))
            .write(to: partialTargetDirectory.appendingPathComponent("ledger.filters.json"))
        let partialSentinel = Data("unrelated".utf8)
        try partialSentinel.write(to: partialTargetDirectory.appendingPathComponent("sentinel"))
        try InstalledLedgerMigration.copyIfNeeded(from: partial.ledger, to: partialTargetLedger)
        try expect(try snapshot(partialTargetDirectory) == partial.snapshot.merging(["sentinel": partialSentinel]) { _, new in new }, "partial retry reuses identical sidecar and completes missing items")

        for conflictName in ["ledger.filters.json", "ledger.templates.json", "ledger.asset-groups.json", "attachments"] {
            let fixture = try makeFixture(root, name: "conflict-\(conflictName.replacingOccurrences(of: ".", with: "-"))", includeSidecars: true)
            let conflictTarget = root.appendingPathComponent("conflict-target-\(UUID().uuidString)", isDirectory: true)
            try manager.createDirectory(at: conflictTarget, withIntermediateDirectories: true)
            let conflictBytes = Data("different target state".utf8)
            let conflictURL = conflictTarget.appendingPathComponent(conflictName, isDirectory: conflictName == "attachments")
            if conflictName == "attachments" {
                try manager.createDirectory(at: conflictURL, withIntermediateDirectories: true)
                try conflictBytes.write(to: conflictURL.appendingPathComponent("receipt.png"))
            } else {
                try conflictBytes.write(to: conflictURL)
            }
            let existingBefore = try snapshot(conflictTarget)
            let rejected = rejects { try InstalledLedgerMigration.copyIfNeeded(from: fixture.ledger, to: conflictTarget.appendingPathComponent("ledger.json")) }
            expect(rejected, "different existing \(conflictName) is rejected")
            try expect(try snapshot(conflictTarget) == existingBefore, "conflict \(conflictName) changes no destination files")
            try expect(try snapshot(fixture.directory) == fixture.snapshot, "conflict \(conflictName) leaves source unchanged")
        }

        let unexpected = try makeFixture(root, name: "unexpected", includeSidecars: false)
        let unexpectedTarget = root.appendingPathComponent("unexpected-target", isDirectory: true)
        try manager.createDirectory(at: unexpectedTarget, withIntermediateDirectories: true)
        let extraTemplate = Data("unpaired target template".utf8)
        try extraTemplate.write(to: unexpectedTarget.appendingPathComponent("ledger.templates.json"))
        expect(rejects { try InstalledLedgerMigration.copyIfNeeded(from: unexpected.ledger, to: unexpectedTarget.appendingPathComponent("ledger.json")) }, "destination sidecar without a source counterpart is rejected")
        try expect(try snapshot(unexpectedTarget) == ["ledger.templates.json": extraTemplate], "unpaired sidecar remains untouched and ledger is not partially installed")

        let failure = try makeFixture(root, name: "failure", includeSidecars: true)
        let failureTarget = root.appendingPathComponent("failure-target", isDirectory: true)
        try manager.createDirectory(at: failureTarget, withIntermediateDirectories: true)
        let failureSentinel = Data("preserve on rollback".utf8)
        try failureSentinel.write(to: failureTarget.appendingPathComponent("sentinel"))
        var moveCount = 0
        let injectedFailure = rejects {
            try InstalledLedgerMigration.copyIfNeeded(from: failure.ledger, to: failureTarget.appendingPathComponent("ledger.json")) { staged, final in
                moveCount += 1
                if moveCount == 2 { throw NSError(domain: "ApolloCost.MigrationTest", code: 1) }
                try manager.moveItem(at: staged, to: final)
            }
        }
        expect(injectedFailure && moveCount == 2, "injected mid-commit failure is reported")
        try expect(try snapshot(failureTarget) == ["sentinel": failureSentinel], "failed commit rolls back only this migration's new items")
        try expect(try snapshot(failure.directory) == failure.snapshot, "failed commit leaves all source data unchanged")
        try expect(try manager.contentsOfDirectory(atPath: failureTarget.path).allSatisfy { !$0.hasPrefix(".migration-") }, "failed commit removes its staging directory")

        let symlink = try makeFixture(root, name: "symlink", includeSidecars: true)
        let outside = root.appendingPathComponent("outside.png")
        try Data("outside".utf8).write(to: outside)
        try manager.removeItem(at: symlink.directory.appendingPathComponent("attachments"))
        try manager.createDirectory(at: symlink.directory.appendingPathComponent("attachments"), withIntermediateDirectories: false)
        try manager.createSymbolicLink(at: symlink.directory.appendingPathComponent("attachments/escape.png"), withDestinationURL: outside)
        let symlinkTarget = root.appendingPathComponent("symlink-target", isDirectory: true)
        try manager.createDirectory(at: symlinkTarget, withIntermediateDirectories: true)
        expect(rejects { try InstalledLedgerMigration.copyIfNeeded(from: symlink.ledger, to: symlinkTarget.appendingPathComponent("ledger.json")) }, "attachment symlink is rejected")
        try expect(try manager.contentsOfDirectory(atPath: symlinkTarget.path).isEmpty, "symlink rejection writes nothing to destination")

        let linkedSource = root.appendingPathComponent("linked-source", isDirectory: true)
        try manager.createSymbolicLink(at: linkedSource, withDestinationURL: complete.directory)
        let linkedSourceTarget = root.appendingPathComponent("linked-source-target", isDirectory: true)
        try manager.createDirectory(at: linkedSourceTarget, withIntermediateDirectories: true)
        expect(rejects { try InstalledLedgerMigration.copyIfNeeded(from: linkedSource.appendingPathComponent("ledger.json"), to: linkedSourceTarget.appendingPathComponent("ledger.json")) }, "source parent symlink is rejected")
        try expect(try manager.contentsOfDirectory(atPath: linkedSourceTarget.path).isEmpty, "source parent symlink rejection writes nothing")

        let realSourceTree = root.appendingPathComponent("real-source-tree", isDirectory: true)
        let realSourceParent = realSourceTree.appendingPathComponent("nested", isDirectory: true)
        try manager.createDirectory(at: realSourceParent, withIntermediateDirectories: true)
        try Data(contentsOf: complete.ledger).write(to: realSourceParent.appendingPathComponent("ledger.json"))
        let sourceIntermediateLink = root.appendingPathComponent("source-intermediate-link", isDirectory: true)
        try manager.createSymbolicLink(at: sourceIntermediateLink, withDestinationURL: realSourceTree)
        let intermediateSourceTarget = root.appendingPathComponent("intermediate-source-target", isDirectory: true)
        try manager.createDirectory(at: intermediateSourceTarget, withIntermediateDirectories: true)
        expect(rejects { try InstalledLedgerMigration.copyIfNeeded(from: sourceIntermediateLink.appendingPathComponent("nested/ledger.json"), to: intermediateSourceTarget.appendingPathComponent("ledger.json")) }, "intermediate source path symlink is rejected")
        try expect(try manager.contentsOfDirectory(atPath: intermediateSourceTarget.path).isEmpty, "intermediate source symlink rejection writes nothing")

        let realDestinationParent = root.appendingPathComponent("real-destination-parent", isDirectory: true)
        try manager.createDirectory(at: realDestinationParent, withIntermediateDirectories: true)
        let linkedDestinationParent = root.appendingPathComponent("linked-destination-parent", isDirectory: true)
        try manager.createSymbolicLink(at: linkedDestinationParent, withDestinationURL: realDestinationParent)
        expect(rejects { try InstalledLedgerMigration.copyIfNeeded(from: complete.ledger, to: linkedDestinationParent.appendingPathComponent("ledger.json")) }, "destination parent symlink is rejected")
        try expect(try manager.contentsOfDirectory(atPath: realDestinationParent.path).isEmpty, "destination parent symlink rejection writes nothing")

        let realDestinationTree = root.appendingPathComponent("real-destination-tree", isDirectory: true)
        let realDestinationNested = realDestinationTree.appendingPathComponent("nested", isDirectory: true)
        try manager.createDirectory(at: realDestinationNested, withIntermediateDirectories: true)
        let destinationIntermediateLink = root.appendingPathComponent("destination-intermediate-link", isDirectory: true)
        try manager.createSymbolicLink(at: destinationIntermediateLink, withDestinationURL: realDestinationTree)
        expect(rejects { try InstalledLedgerMigration.copyIfNeeded(from: complete.ledger, to: destinationIntermediateLink.appendingPathComponent("nested/ledger.json")) }, "intermediate destination path symlink is rejected")
        try expect(try manager.contentsOfDirectory(atPath: realDestinationNested.path).isEmpty, "intermediate destination symlink rejection writes nothing")

        print("PASS: \(checks) isolated installed-ledger migration checks")
    }

    private struct Fixture {
        let directory: URL
        let ledger: URL
        let snapshot: [String: Data]
        let assetGroupOrder: [String]
        let imageBytes: Data
    }

    private static func makeFixture(_ root: URL, name: String, includeSidecars: Bool) throws -> Fixture {
        let manager = FileManager.default
        let directory = root.appendingPathComponent("source-\(name)", isDirectory: true)
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let ledger = directory.appendingPathComponent("ledger.json")
        var document = LedgerDocument.starter()
        let book = document.books[0]
        let account = document.accounts.first { $0.bookID == book.id }!
        let category = document.categories.first { $0.kind == .expense }!
        let imageBytes = Data([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x41, 0x50, 0x4f, 0x4c, 0x4c, 0x4f])
        var entry = LedgerEntry(date: Date(timeIntervalSince1970: 1_700_000_000), kind: .expense,
                                amountMinor: 250, accountID: account.id, category: category.name,
                                note: "迁移虚构样本", bookID: book.id, categoryID: category.id)
        if includeSidecars { entry.attachmentPaths = ["attachments/receipt.png"] }
        document.entries = [entry]
        try LedgerPersistence(fileURL: ledger).save(document)

        var groupOrder: [String] = []
        if includeSidecars {
            let store = LedgerStore(fileURL: ledger)
            guard store.saveRecordTemplate(entryID: entry.id, name: "迁移模板") == nil else {
                throw NSError(domain: "ApolloCost.MigrationTest", code: 2)
            }
            try FilterPresetPersistence(fileURL: directory.appendingPathComponent("ledger.filters.json"))
                .save([LedgerFilterPreset(bookID: book.id, name: "迁移筛选", query: "迁移虚构样本")])
            guard store.saveAssetGroup(name: "迁移自定义组") == nil else {
                throw NSError(domain: "ApolloCost.MigrationTest", code: 3)
            }
            groupOrder = Array(store.assetGroupKeys.reversed())
            guard groupOrder.count > 1, store.reorderAssetGroups(groupOrder) == nil else {
                throw NSError(domain: "ApolloCost.MigrationTest", code: 4)
            }
            let attachmentURL = directory.appendingPathComponent("attachments/receipt.png")
            try manager.createDirectory(at: attachmentURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try imageBytes.write(to: attachmentURL)
        }

        return Fixture(directory: directory, ledger: ledger, snapshot: try snapshot(directory),
                       assetGroupOrder: groupOrder, imageBytes: imageBytes)
    }

    private static func snapshot(_ directory: URL) throws -> [String: Data] {
        var result: [String: Data] = [:]
        guard FileManager.default.fileExists(atPath: directory.path) else { return result }
        func walk(_ current: URL, prefix: String) throws {
            for name in try FileManager.default.contentsOfDirectory(atPath: current.path).sorted() {
                let url = current.appendingPathComponent(name)
                let relative = prefix.isEmpty ? name : prefix + "/" + name
                var info = stat()
                guard url.path.withCString({ lstat($0, &info) }) == 0 else { throw CocoaError(.fileReadUnknown) }
                let mode = info.st_mode & mode_t(S_IFMT)
                if mode == mode_t(S_IFLNK) { result[relative] = Data("<symlink>".utf8) }
                else if mode == mode_t(S_IFDIR) { try walk(url, prefix: relative) }
                else if mode == mode_t(S_IFREG) { result[relative] = try Data(contentsOf: url) }
                else { throw CocoaError(.fileReadUnsupportedScheme) }
            }
        }
        try walk(directory, prefix: "")
        return result
    }

    private static func rejects(_ operation: () throws -> Void) -> Bool {
        do { try operation(); return false } catch { return true }
    }

    private static func expect(_ value: @autoclosure () throws -> Bool, _ name: String) rethrows {
        guard try value() else { fputs("FAIL: \(name)\n", stderr); exit(1) }
        checks += 1
    }
}
