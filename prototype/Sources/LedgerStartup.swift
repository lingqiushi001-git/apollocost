import Darwin
import Foundation

/// The portable review app owns a sibling directory. Its marker distinguishes
/// that directory from an existing ledger or an unrelated folder of the same name.
enum LedgerPortablePreview {
    static let infoKey = "ApolloCostPortablePreview"
    private static let directoryName = "ApolloCost Preview Data"
    private static let scopeName = ".apollocost-preview-scope"
    private static let scope = Data("ApolloCostPortablePreview:1\n".utf8)

    static var isEnabled: Bool {
        Bundle.main.object(forInfoDictionaryKey: infoKey) as? Bool == true
    }

    static func ledgerURL(beside bundleURL: URL) -> URL {
        bundleURL.resolvingSymlinksInPath().deletingLastPathComponent()
            .appendingPathComponent(directoryName, isDirectory: true)
            .appendingPathComponent("ledger.json")
    }

    static func prepare(ledgerURL: URL) throws {
        let directory = ledgerURL.deletingLastPathComponent()
        if try metadata(for: directory) == nil {
            try seed(ledgerURL: ledgerURL)
        }
        guard let folder = try metadata(for: directory), folder.st_mode & S_IFMT == S_IFDIR else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let marker = directory.appendingPathComponent(scopeName)
        guard let markerInfo = try metadata(for: marker),
              markerInfo.st_mode & S_IFMT == S_IFREG, markerInfo.st_size == scope.count,
              try Data(contentsOf: marker) == scope else {
            throw CocoaError(.fileReadCorruptFile)
        }
        for filename in ["ledger.json", "ledger.preferences.json", "ledger.preferences-scope.json"] {
            guard let file = try metadata(for: directory.appendingPathComponent(filename)),
                  file.st_mode & S_IFMT == S_IFREG else {
                throw CocoaError(.fileReadCorruptFile)
            }
        }
        for filename in ["ledger.filters.json", "ledger.templates.json"] {
            if let file = try metadata(for: directory.appendingPathComponent(filename)), file.st_mode & S_IFMT != S_IFREG {
                throw CocoaError(.fileReadCorruptFile)
            }
        }
        try LedgerLocalPreferenceScope.validateMarker(LedgerLocalPreferenceScope.markerURL(for: ledgerURL))
    }

    private static func metadata(for url: URL) throws -> stat? {
        var file = stat()
        guard url.path.withCString({ lstat($0, &file) }) != 0 else { return file }
        let code = errno
        if code == ENOENT { return nil }
        throw NSError(domain: NSPOSIXErrorDomain, code: Int(code))
    }

    private static func seed(ledgerURL: URL) throws {
        let destination = ledgerURL.deletingLastPathComponent()
        let staged = destination.deletingLastPathComponent()
            .appendingPathComponent(".apollocost-preview-" + UUID().uuidString, isDirectory: true)
        let manager = FileManager.default
        try manager.createDirectory(at: staged, withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: staged) }

        let book = LedgerBook(name: "虚构预览账本")
        let accounts = [
            LedgerAccount(name: "虚构现金", openingBalanceMinor: 0, bookID: book.id, kind: .cash, sortOrder: 0),
            LedgerAccount(name: "虚构银行卡", openingBalanceMinor: 0, bookID: book.id, kind: .bank, sortOrder: 1)
        ]
        let stagedLedger = staged.appendingPathComponent("ledger.json")
        try LedgerPersistence(fileURL: stagedLedger).save(LedgerDocument(books: [book], accounts: accounts,
            categories: LedgerDocument.defaultCategories(bookID: book.id), tags: [], entries: []))
        try LedgerLocalPreferenceSnapshot(activeBookID: book.id).encoded()
            .write(to: staged.appendingPathComponent("ledger.preferences.json"))
        try LedgerLocalPreferenceScope.markerData.write(to: LedgerLocalPreferenceScope.markerURL(for: stagedLedger))
        try scope.write(to: staged.appendingPathComponent(scopeName))
        do {
            try LedgerBackupPublication.moveExclusively(from: staged, to: destination)
        } catch let error as NSError where error.domain == NSPOSIXErrorDomain && error.code == Int(EEXIST) {
            // Another launch published a directory. The caller validates it before opening.
        }
    }
}

/// Resolves the data directory's preference scope only after its first-copy
/// migration has completed. A failed copy never opens under global defaults.
@MainActor public enum LedgerStartup {
    /// Open a host-selected, local JSON ledger with its own file-backed preferences.
    /// On iOS, the ledger directory must resolve within Documents or the app's temporary directory.
    /// The seed closure is evaluated only for a missing ledger. Publication checks the
    /// missing-file revision under the same lock as ordinary ledger writes.
    public static func openLocalStore(at ledgerURL: URL,
                                      seed: () throws -> LedgerDocument = LedgerDocument.starter) throws -> LedgerStore {
        guard ledgerURL.isFileURL, ledgerURL.lastPathComponent == "ledger.json" else {
            throw CocoaError(.fileReadInvalidFileName)
        }
        let manager = FileManager.default
        #if os(iOS)
        let directory = try canonicalLocalDirectory(ledgerURL.deletingLastPathComponent())
        let roots = [URL.documentsDirectory, manager.temporaryDirectory]
        let isAllowed = roots.contains { root in
            guard let rootPath = try? canonicalLocalDirectory(root).path else { return false }
            return directory.path == rootPath || directory.path.hasPrefix(rootPath + "/")
        }
        guard isAllowed else { throw CocoaError(.fileReadNoPermission) }
        let localURL = directory.appendingPathComponent("ledger.json")
        #else
        let directory = ledgerURL.deletingLastPathComponent()
        let localURL = ledgerURL
        #endif
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        #if os(iOS)
        guard try canonicalLocalDirectory(directory).path == directory.path else {
            throw CocoaError(.fileReadNoPermission)
        }
        #endif
        var metadata = stat()
        let status = localURL.path.withCString { lstat($0, &metadata) }
        guard (status == 0 && metadata.st_mode & S_IFMT == S_IFREG) || (status != 0 && errno == ENOENT) else {
            throw CocoaError(.fileReadInvalidFileName)
        }
        let preferences = try LedgerLocalPreferenceScope.open(for: localURL)
        let store = LedgerStore(fileURL: localURL, preferences: preferences, seed: seed)
        guard store.storageUsable else {
            throw NSError(domain: "ApolloCost.Startup", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: store.storageMessage ?? "本地账本无法打开。"])
        }
        store.allowsLocalReplacement = true
        return store
    }

    #if os(iOS)
    private static func canonicalLocalDirectory(_ directory: URL) throws -> URL {
        var ancestor = directory
        var missingComponents: [String] = []
        var metadata = stat()
        guard directory.path.hasPrefix("/") else { throw CocoaError(.fileReadNoPermission) }
        // lstat stops at a dangling symlink, which realpath must then reject.
        while ancestor.path.withCString({ lstat($0, &metadata) }) != 0 {
            let code = errno
            let name = ancestor.lastPathComponent
            guard code == ENOENT, ancestor.path != "/", !name.isEmpty, name != ".", name != ".." else {
                throw CocoaError(.fileReadNoPermission)
            }
            missingComponents.append(name)
            ancestor = ancestor.deletingLastPathComponent()
        }
        guard let resolved = ancestor.path.withCString({ realpath($0, nil) }) else {
            throw CocoaError(.fileReadNoPermission)
        }
        defer { free(resolved) }
        guard lstat(resolved, &metadata) == 0, metadata.st_mode & S_IFMT == S_IFDIR else {
            throw CocoaError(.fileReadNoPermission)
        }
        let canonicalAncestor = URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
        return missingComponents.reversed().reduce(canonicalAncestor) { directory, component in
            directory.appendingPathComponent(component, isDirectory: true)
        }
    }
    #endif

    struct Result {
        let preferences: any LedgerPreferenceStorage
        let migrationError: Error?
    }

    static func prepareRestoredCopy(arguments: [String], primaryLedger: URL) throws -> (URL, Result) {
        let flags = arguments.indices.filter { arguments[$0] == LedgerBackupRestore.openCopyArgument }
        guard flags.count == 1, let flag = flags.first, flag < arguments.count - 1,
              arguments[flag + 1].hasPrefix("/") else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let directory = URL(fileURLWithPath: arguments[flag + 1], isDirectory: true)
        let copy = try LedgerBackupRestore.copyLocation(at: directory)
        guard copy.ledgerURL != primaryLedger.resolvingSymlinksInPath().standardizedFileURL else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try LedgerPreferenceContext.configureForRestoredCopy(copy)
        return (copy.ledgerURL, Result(preferences: LedgerPreferenceContext.active, migrationError: nil))
    }

    static func prepare(legacySource: URL?, destination: URL,
                        fallback: any LedgerPreferenceStorage, portablePreview: Bool = false) -> Result {
        if portablePreview {
            do {
                try LedgerPortablePreview.prepare(ledgerURL: destination)
                LedgerPreferenceContext.requireLocalScope(for: destination)
                return Result(preferences: LedgerPreferenceContext.active, migrationError: nil)
            } catch {
                LedgerPreferenceContext.failClosed(message: "预览数据目录不完整、不可写或不属于独立预览版。请保留原目录，检查应用旁的 ApolloCost Preview Data。")
                return Result(preferences: LedgerPreferenceContext.active, migrationError: error)
            }
        }
        do {
            if let legacySource {
                try InstalledLedgerMigration.copyIfNeeded(from: legacySource, to: destination)
            }
            LedgerPreferenceContext.configure(for: destination, fallback: fallback)
            return Result(preferences: LedgerPreferenceContext.active, migrationError: nil)
        } catch {
            LedgerPreferenceContext.failClosed(message: "旧数据副本复制失败，已停止打开。请保留原目录并检查目标文件夹后重试。")
            return Result(preferences: LedgerPreferenceContext.active, migrationError: error)
        }
    }
}
