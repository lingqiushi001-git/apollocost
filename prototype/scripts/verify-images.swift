import Foundation
import AppKit
import Combine
import ImageIO
import UniformTypeIdentifiers
@main struct VerifyImages {
    @MainActor static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("apollocost-images-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        if CommandLine.arguments.contains("--commit-boundary") {
            try verifyCommitBoundary(in: root)
            return
        }
        if CommandLine.arguments.contains("--detail-write-scope") {
            try verifyDetailWriteScope(in: root)
            return
        }
        var checks = 0
        func expect(_ value: @autoclosure () -> Bool, _ label: String) { guard value() else { fatalError(label) }; checks += 1 }
        let source = root.appendingPathComponent("fictional-red.png")
        let context = CGContext(data: nil, width: 24, height: 24, bitsPerComponent: 8, bytesPerRow: 96, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(NSColor.red.cgColor); context.fill(CGRect(x: 0, y: 0, width: 24, height: 24))
        let target = CGImageDestinationCreateWithURL(source as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(target, context.makeImage()!, nil); precondition(CGImageDestinationFinalize(target))
        let ledger = root.appendingPathComponent("ledger.json")
        let store = LedgerStore(fileURL: ledger)
        let draft = store.makeDraft(kind: .expense); draft.amountText = "1.23"; draft.category = "日常"
        expect(store.save(draft) == nil, "initial fictional bill saves")
        let entry = store.entries.first { $0.amountMinor == 123 && $0.kind == .expense }!
        let balance = store.totalBalanceMinor
        let initialImageError = store.replaceImages(for: entry.id, with: [.file(source)])
        if let initialImageError { print(initialImageError) }
        expect(initialImageError == nil, "selected image commits")
        let saved = store.entries.first { $0.id == entry.id }!
        expect(saved.attachmentPaths.count == 1 && saved.amountMinor == entry.amountMinor && store.totalBalanceMinor == balance, "image commit does not change financial amount or balance")
        let reloaded = LedgerStore(fileURL: ledger)
        expect(reloaded.entries.first { $0.id == entry.id }!.attachmentPaths == saved.attachmentPaths, "image links survive reload")
        expect(store.imageStorage.thumbnail(.existing(saved.attachmentPaths[0])) != nil, "owned image can be rendered")
        expect(store.imageStorage.ownedURL("attachments/../../other.png") == nil, "path traversal is not a managed image")
        let bytes = try Data(contentsOf: ledger)
        expect(store.replaceImages(for: entry.id, with: [.existing("attachments/not-owned.png")]) != nil, "foreign existing references rejected")
        expect((try? Data(contentsOf: ledger)) == bytes, "rejected reference does not write ledger")
        expect(store.replaceImages(for: entry.id, with: Array(repeating: .file(source), count: 4)) != nil, "four images rejected")
        let corrupt = root.appendingPathComponent("corrupt.png"); try Data("not an image".utf8).write(to: corrupt)
        expect(store.replaceImages(for: entry.id, with: [.file(source), .file(corrupt)]) != nil, "a later invalid file aborts whole selection")
        let files = try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("attachments"), includingPropertiesForKeys: nil)
        expect(files.count == 1 && (try? Data(contentsOf: ledger)) == bytes, "failed import rolls back newly copied files and ledger remains unchanged")
        expect(store.replaceImages(for: entry.id, with: []) == nil && store.entries.first { $0.id == entry.id }!.attachmentPaths.isEmpty && store.totalBalanceMinor == balance, "remove selection preserves accounting")
        let secondSource = root.appendingPathComponent("fictional-blue.png")
        try Data(contentsOf: source).write(to: secondSource)
        expect(store.replaceImages(for: entry.id, with: [.file(source), .file(secondSource)]) == nil, "two selected images commit together")
        let ordered = store.entries.first { $0.id == entry.id }!.attachmentPaths
        expect(store.replaceImages(for: entry.id, with: ordered.reversed().map(LedgerImageSelection.existing)) == nil && store.entries.first { $0.id == entry.id }!.attachmentPaths == Array(ordered.reversed()), "reordering existing images keeps ordered references")
        let countBeforeEdit = try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("attachments"), includingPropertiesForKeys: nil).count
        let edit = store.makeDraft(kind: .expense, editing: entry.id)
        edit.imageSelection = Array(ordered.reversed()).map(LedgerImageSelection.existing)
        expect(store.save(edit) == nil && (try? FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("attachments"), includingPropertiesForKeys: nil).count) == countBeforeEdit, "editing an existing selection does not copy the images again")
        let restoredBytes = try Data(contentsOf: ledger)
        try FileManager.default.removeItem(at: ledger)
        try FileManager.default.createDirectory(at: ledger, withIntermediateDirectories: false)
        try Data("fixture obstacle".utf8).write(to: ledger.appendingPathComponent("hold"))
        expect(store.replaceImages(for: entry.id, with: [.file(source)]) != nil, "ledger write failure rejects image commit")
        expect(store.entries.first { $0.id == entry.id }!.attachmentPaths == Array(ordered.reversed()) && (try? FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("attachments"), includingPropertiesForKeys: nil).count) == countBeforeEdit, "ledger failure restores in-memory selection and removes newly created files")
        try FileManager.default.removeItem(at: ledger); try restoredBytes.write(to: ledger)
        let next = store.makeDraft(kind: .expense); next.amountText = "2.34"; next.imageSelection = [.file(source)]
        expect(store.saveAndPrepareNext(next) == nil && next.imageSelection == nil && store.entries.contains { $0.amountMinor == 234 && $0.attachmentPaths.count == 1 }, "save again commits images to saved record and clears next draft")
        let linkedRoot = root.appendingPathComponent("linked-root")
        try FileManager.default.createDirectory(at: linkedRoot, withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(at: linkedRoot.appendingPathComponent("attachments"), withDestinationURL: root.appendingPathComponent("attachments"))
        expect(LedgerImageStorage(directory: linkedRoot).ownedURL("attachments/escape.png") == nil, "managed image directory cannot redirect through a symlink")
        let physical = root.appendingPathComponent("physical-store")
        try FileManager.default.createDirectory(at: physical, withIntermediateDirectories: false)
        let alias = root.appendingPathComponent("store-alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: physical)
        let aliasStorage = LedgerImageStorage(directory: alias)
        let viaAlias = try aliasStorage.prepare([.file(source)], allowedExisting: [])
        expect(viaAlias.paths.count == 1 && aliasStorage.thumbnail(.existing(viaAlias.paths[0])) != nil, "image storage accepts a canonicalized parent-directory alias")
        viaAlias.rollback()
        print("PASS: \(checks) isolated image checks")
    }

    @MainActor private static func verifyCommitBoundary(in root: URL) throws {
        let manager = FileManager.default
        var checks = 0
        func require(_ condition: @autoclosure () throws -> Bool, _ label: String) throws {
            guard try condition() else {
                throw NSError(domain: "ImageCommitBoundary", code: 1, userInfo: [NSLocalizedDescriptionKey: label])
            }
            checks += 1
            print("PASS: \(label)")
        }

        let imageURL = root.appendingPathComponent("fictional-attachment.png")
        let pixels = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32,
                               space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        pixels.setFillColor(CGColor(red: 0.3, green: 0.6, blue: 0.8, alpha: 1))
        pixels.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        let imageWriter = CGImageDestinationCreateWithURL(imageURL as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(imageWriter, pixels.makeImage()!, nil)
        guard CGImageDestinationFinalize(imageWriter) else { throw CocoaError(.fileWriteUnknown) }
        let imageBytes = try Data(contentsOf: imageURL)
        let unreadable = root.appendingPathComponent("fictional-invalid.png")
        try Data("fictional image encoding error".utf8).write(to: unreadable)

        let day = Date(timeIntervalSince1970: 1_700_000_000)
        let firstBook = LedgerBook(name: "虚构图片账本", createdAt: day)
        let secondBook = LedgerBook(name: "虚构共享图片账本", createdAt: day, sortOrder: 1)
        let firstAccount = LedgerAccount(name: "虚构现金", openingBalanceMinor: 1_000, bookID: firstBook.id)
        let secondAccount = LedgerAccount(name: "虚构异账现金", openingBalanceMinor: 2_000, bookID: secondBook.id)
        let firstCategory = LedgerCategory(bookID: firstBook.id, name: "日常", kind: .expense)
        let secondCategory = LedgerCategory(bookID: secondBook.id, name: "日常", kind: .expense)
        let first = LedgerEntry(date: day, kind: .expense, amountMinor: 100, accountID: firstAccount.id,
                                category: firstCategory.name, note: "虚构图片账单", bookID: firstBook.id, categoryID: firstCategory.id)
        let second = LedgerEntry(date: day, kind: .expense, amountMinor: 250, accountID: secondAccount.id,
                                 category: secondCategory.name, note: "虚构异账图片", bookID: secondBook.id, categoryID: secondCategory.id)
        let ledger = LedgerDocument(books: [firstBook, secondBook], accounts: [firstAccount, secondAccount],
                                    categories: [firstCategory, secondCategory], tags: [], entries: [first, second])
        let suite = "ApolloCost.AttachmentCommit." + UUID().uuidString
        let preferences = UserDefaults(suiteName: suite)!
        defer { preferences.removePersistentDomain(forName: suite) }

        func fixture(_ name: String, document: LedgerDocument) throws -> (LedgerStore, URL, URL) {
            let directory = root.appendingPathComponent(name, isDirectory: true)
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
            let path = directory.appendingPathComponent("ledger.json")
            try LedgerPersistence(fileURL: path).save(document)
            let store = LedgerStore(fileURL: path, preferences: preferences)
            store.selectBook(firstBook.id)
            return (store, path, directory.appendingPathComponent("attachments", isDirectory: true))
        }

        let (store, path, attachments) = try fixture("rollback", document: ledger)
        let before = try Data(contentsOf: path)
        var publications = 0
        let observer = store.$entries.dropFirst().sink { _ in publications += 1 }
        defer { observer.cancel() }
        try require(store.replaceImages(for: first.id, with: [.file(imageURL), .file(unreadable)]) != nil &&
                    !manager.fileExists(atPath: attachments.path) && publications == 0 && (try Data(contentsOf: path)) == before,
                    "a partial first import removes its files and new directory without changing the ledger or view")
        try manager.createDirectory(at: attachments, withIntermediateDirectories: false)
        try require(store.replaceImages(for: first.id, with: [.file(imageURL), .file(unreadable)]) != nil &&
                    (try manager.contentsOfDirectory(atPath: attachments.path)).isEmpty && publications == 0,
                    "a pre-existing empty attachment directory survives rollback")
        try manager.removeItem(at: attachments)

        let winner = LedgerStore(fileURL: path, preferences: preferences)
        let winnerDraft = winner.makeDraft(kind: .expense, editing: first.id)
        winnerDraft.note = "虚构较新修改"
        try require(winner.save(winnerDraft) == nil, "the newer session saves a change")
        let winnerBytes = try Data(contentsOf: path)
        try require(store.replaceImages(for: first.id, with: [.file(imageURL)])?.contains("其他会话") == true &&
                    publications == 0 && !manager.fileExists(atPath: attachments.path) &&
                    (try Data(contentsOf: path)) == winnerBytes,
                    "a stale detail write rolls back the new image and publishes no provisional selection")
        let staleDraft = store.makeDraft(kind: .expense)
        staleDraft.amountText = "1.50"
        staleDraft.imageSelection = [.file(imageURL)]
        try require(store.save(staleDraft)?.contains("其他会话") == true &&
                    staleDraft.imageSelection == [.file(imageURL)] && publications == 0 &&
                    !manager.fileExists(atPath: attachments.path) && (try Data(contentsOf: path)) == winnerBytes,
                    "a stale new-bill save preserves its external selection and removes managed copies")

        let sharedPath = "attachments/fictional-shared.png"
        var sharedLedger = ledger
        for index in sharedLedger.entries.indices { sharedLedger.entries[index].attachmentPaths = [sharedPath] }
        let (shared, sharedLedgerPath, sharedFolder) = try fixture("shared-attachment", document: sharedLedger)
        try manager.createDirectory(at: sharedFolder, withIntermediateDirectories: false)
        let sharedURL = sharedFolder.appendingPathComponent("fictional-shared.png")
        try imageBytes.write(to: sharedURL)
        let original = try Data(contentsOf: sharedLedgerPath)
        var observedBytes: [Data?] = []
        let publication = shared.$entries.dropFirst().sink { _ in observedBytes.append(try? Data(contentsOf: sharedLedgerPath)) }
        defer { publication.cancel() }
        try require(shared.replaceImages(for: first.id, with: []) == nil, "one bill can remove the shared reference")
        let committed = try Data(contentsOf: sharedLedgerPath)
        try require(original != committed && observedBytes == [committed] &&
                    shared.entries.first?.attachmentPaths.isEmpty == true && shared.balanceMinor(for: firstAccount.id) == 900,
                    "successful selection publishes only after commit and leaves the balance intact")
        try require((try Data(contentsOf: sharedURL)) == imageBytes &&
                    shared.imageStorage.thumbnail(.existing(sharedPath)) != nil, "an image still referenced by another book remains readable")
        let backupURL = root.appendingPathComponent("fictional-shared-backup.json")
        try require(shared.exportBackup(to: backupURL) == nil, "the other book's image can still be backed up")
        let backup = try LedgerBackupRestore.prepare(backupURL)
        try require(backup.preview.attachmentCount == 1, "the backup includes exactly the remaining shared image")
        let restored = root.appendingPathComponent("restored", isDirectory: true)
        try LedgerBackupRestore.restoreCopy(backup, to: restored)
        let restoredLedger = try LedgerPersistence(fileURL: restored.appendingPathComponent("ledger.json")).loadOrSeed()
        try require(restoredLedger.entries.first { $0.id == first.id }?.attachmentPaths.isEmpty == true &&
                    restoredLedger.entries.first { $0.id == second.id }?.attachmentPaths == [sharedPath] &&
                    (try Data(contentsOf: restored.appendingPathComponent(sharedPath))) == imageBytes,
                    "restore preserves each book's reference state and the surviving image bytes")

        let noisy = try createNoisyJPEG(in: root)
        let (sizeStore, _, sizeFolder) = try fixture("converted-size", document: ledger)
        var sizeError: String?
        do { try sizeStore.imageStorage.prepare([.file(noisy)], allowedExisting: [], quality: .clear).rollback() }
        catch { sizeError = error.localizedDescription }
        try require(sizeError?.contains("图片转换后超过20MB") == true && !manager.fileExists(atPath: sizeFolder.path),
                    "a converted image above the managed size limit leaves no output or directory")
        let smaller = try sizeStore.imageStorage.prepare([.file(noisy)], allowedExisting: [], quality: .standard)
        let managed = sizeStore.imageStorage.ownedURL(smaller.paths[0])!
        let managedSize = try managed.resourceValues(forKeys: [.fileSizeKey]).fileSize
        try require(managedSize.map { $0 <= LedgerBackupAssets.maximumAttachmentBytes } == true &&
                    sizeStore.imageStorage.thumbnail(.existing(smaller.paths[0])) != nil,
                    "the standard-quality retry fits the same managed and backup limit and remains readable")
        smaller.rollback()
        try require(!manager.fileExists(atPath: sizeFolder.path),
                    "rolling back the retry removes only its new directory")
        print("PASS: \(checks) isolated attachment commit and shared-reference checks")
    }

    @MainActor private static func verifyDetailWriteScope(in root: URL) throws {
        var checks = 0
        func require(_ condition: @autoclosure () throws -> Bool, _ label: String) throws {
            guard try condition() else {
                throw NSError(domain: "DetailImageWriteScope", code: 1, userInfo: [NSLocalizedDescriptionKey: label])
            }
            checks += 1
            print("PASS: \(label)")
        }

        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let book = LedgerBook(name: "虚构甲图片", createdAt: date)
        let otherBook = LedgerBook(name: "虚构乙图片", createdAt: date, sortOrder: 1)
        let cash = LedgerAccount(name: "虚构甲现金", openingBalanceMinor: 1_000, bookID: book.id)
        let otherCash = LedgerAccount(name: "虚构乙现金", openingBalanceMinor: 2_000, bookID: otherBook.id)
        let category = LedgerCategory(bookID: book.id, name: "日常", kind: .expense)
        let otherCategory = LedgerCategory(bookID: otherBook.id, name: "日常", kind: .expense)
        let tag = LedgerTag(bookID: book.id, name: "虚构甲标签")
        let otherTag = LedgerTag(bookID: otherBook.id, name: "虚构乙标签")
        let target = LedgerEntry(date: date, kind: .expense, amountMinor: 200, accountID: cash.id, category: category.name,
                                 note: "虚构目标支出", bookID: book.id, categoryID: category.id, tagIDs: [tag.id],
                                 createdAt: date, updatedAt: date)
        let sameID = LedgerEntry(id: target.id, date: date, kind: .expense, amountMinor: 250, accountID: otherCash.id,
                                 category: otherCategory.name, note: "虚构乙账同号", bookID: otherBook.id,
                                 categoryID: otherCategory.id, tagIDs: [otherTag.id], createdAt: date, updatedAt: date)
        let history = LedgerEntry(date: date, kind: .expense, amountMinor: 100, accountID: cash.id, category: category.name,
                                  note: "虚构历史报销", bookID: book.id, categoryID: category.id, isReimbursable: true,
                                  reimbursementStatus: .pending, createdAt: date, updatedAt: date)
        let refund = LedgerEntry(date: date, kind: .refund, amountMinor: 100, accountID: cash.id, sourceExpenseID: history.id,
                                 category: "退款", note: "虚构历史退款", bookID: book.id, createdAt: date, updatedAt: date)
        let document = LedgerDocument(books: [book, otherBook], accounts: [cash, otherCash],
                                      categories: [category, otherCategory], tags: [tag, otherTag],
                                      entries: [history, sameID, target, refund])
        let url = root.appendingPathComponent("ledger.json")
        let persistence = LedgerPersistence(fileURL: url)
        try persistence.save(document)
        let suite = "ApolloCost.DetailImageWriteScope." + UUID().uuidString
        let preferences = UserDefaults(suiteName: suite)!
        defer { preferences.removePersistentDomain(forName: suite) }

        let imageURL = root.appendingPathComponent("fictional-image.png")
        let pixels = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32,
                               space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        pixels.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1))
        pixels.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        let writer = CGImageDestinationCreateWithURL(imageURL as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(writer, pixels.makeImage()!, nil)
        guard CGImageDestinationFinalize(writer) else { throw CocoaError(.fileWriteUnknown) }
        let secondImageURL = root.appendingPathComponent("fictional-second-image.png")
        try FileManager.default.copyItem(at: imageURL, to: secondImageURL)

        let store = LedgerStore(fileURL: url, preferences: preferences)
        try require(store.activeBookID == book.id &&
                    store.entries.first { $0.id == history.id }?.reimbursementStatus == .refunded,
                    "the original expense is projected as refunded while the raw row stays pending")
        let baseline = try persistence.loadOrSeed()
        let index = 2
        func requireExactWrite(_ saved: LedgerDocument, paths: [String], step: String) throws {
            var expected = baseline.entries
            expected[index].attachmentPaths = paths
            expected[index].updatedAt = saved.entries.first {
                $0.id == target.id && $0.bookID == book.id
            }?.updatedAt ?? date
            try require(saved.entries == expected, "\(step): only this book's selected row and timestamp change, in place")
            try require(saved.books == baseline.books && saved.accounts == baseline.accounts &&
                        saved.categories == baseline.categories && saved.tags == baseline.tags && saved.schemaVersion == baseline.schemaVersion,
                        "\(step): book, account, category and tag definitions stay in their original order")
        }

        let addError = store.replaceImages(for: target.id, with: [.file(imageURL), .file(secondImageURL)])
        try require(addError == nil, "detail attaches two fictional images")
        let added = try persistence.loadOrSeed()
        let paths = store.entries.first { $0.id == target.id }?.attachmentPaths ?? []
        try require(paths.count == 2 && paths.allSatisfy { store.imageStorage.thumbnail(.existing($0)) != nil },
                    "both persisted images can be opened")
        try requireExactWrite(added, paths: paths, step: "attach")

        let reversed = Array(paths.reversed())
        try require(store.replaceImages(for: target.id, with: reversed.map(LedgerImageSelection.existing)) == nil,
                    "detail saves a new attachment order")
        try requireExactWrite(persistence.loadOrSeed(), paths: reversed, step: "reorder")

        let retained = Array(reversed.prefix(1))
        try require(store.replaceImages(for: target.id, with: retained.map(LedgerImageSelection.existing)) == nil,
                    "detail removes just one attachment reference")
        try requireExactWrite(persistence.loadOrSeed(), paths: retained, step: "remove")

        let committed = try Data(contentsOf: url)
        let reopened = LedgerStore(fileURL: url, preferences: preferences)
        try require(reopened.entries.first { $0.id == target.id }?.attachmentPaths == retained &&
                    reopened.entries.first { $0.id == history.id }?.reimbursementStatus == .refunded &&
                    reopened.balanceMinor(for: cash.id) == 800,
                    "reopen retains attachment, displays derived status and keeps the cash balance")
        reopened.selectBook(otherBook.id)
        try require(reopened.entries.first { $0.id == target.id } == sameID &&
                    reopened.balanceMinor(for: otherCash.id) == 1_750 && (try Data(contentsOf: url)) == committed,
                    "the other book's same-ID bill and balance remain intact, and switching does not rewrite the file")
        print("PASS: \(checks) isolated detail attachment write-scope checks")
    }

    private static func createNoisyJPEG(in root: URL) throws -> URL {
        let side = 3_600
        var pixels = Data(count: side * side * MemoryLayout<UInt32>.size)
        pixels.withUnsafeMutableBytes { storage in
            let words = storage.bindMemory(to: UInt32.self)
            var state: UInt32 = 0x31ae8539
            for index in words.indices {
                state ^= state << 13
                state ^= state >> 17
                state ^= state << 5
                words[index] = state
            }
        }
        let output = root.appendingPathComponent("fictional-noise.jpg")
        guard let provider = CGDataProvider(data: pixels as CFData),
              let image = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let writer = CGImageDestinationCreateWithURL(output as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(writer, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(writer) else { throw CocoaError(.fileWriteUnknown) }
        let size = try output.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max
        guard size <= LedgerBackupAssets.maximumAttachmentBytes else { throw CocoaError(.fileWriteOutOfSpace) }
        return output
    }
}
