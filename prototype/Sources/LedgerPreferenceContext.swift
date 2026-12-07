import Darwin
import Foundation

public enum LedgerLocalPreferenceScope {
    struct RestoredCopy {
        let ledgerURL: URL
        let canInitializePreferences: Bool
    }

    private struct Marker: Codable { let format: String; let version: Int }
    static var markerData: Data { Data("{\"format\":\"ApolloCostLocalPreferenceScope\",\"version\":1}".utf8) }
    static func markerURL(for ledgerURL: URL) -> URL {
        ledgerURL.deletingPathExtension().appendingPathExtension("preferences-scope.json")
    }

    /// Opens preferences scoped to this ledger without consulting app-wide defaults.
    /// A fresh app directory has no restore marker. An existing marker must be valid
    /// and accompanied by its preference file.
    public static func open(for ledgerURL: URL) throws -> LedgerFilePreferences {
        let file = ledgerURL.deletingPathExtension().appendingPathExtension("preferences.json")
        let marker = markerURL(for: ledgerURL)
        var info = stat()
        if marker.path.withCString({ lstat($0, &info) }) == 0 {
            try validateMarker(marker)
            guard file.path.withCString({ lstat($0, &info) }) == 0 else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
        } else if errno != ENOENT {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        return try LedgerFilePreferences(fileURL: file)
    }

    static func validateMarker(_ url: URL) throws {
        var metadata = stat()
        guard url.path.withCString({ lstat($0, &metadata) }) == 0,
              (metadata.st_mode & S_IFMT) == S_IFREG, metadata.st_size <= 1_024 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let data = try Data(contentsOf: url)
        guard data.count <= 1_024 else { throw CocoaError(.fileReadTooLarge) }
        let marker = try JSONDecoder().decode(Marker.self, from: data)
        guard marker.format == "ApolloCostLocalPreferenceScope", marker.version == 1 else {
            throw CocoaError(.fileReadCorruptFile)
        }
    }
}

/// A restored data directory must keep using its own preferences on every launch.
/// Existing directories without this sidecar retain their prior defaults scope.
@MainActor public enum LedgerPreferenceContext {
    public static private(set) var active: any LedgerPreferenceStorage = UserDefaults.standard

    static func failClosed(message: String) { active = UnavailablePreferences(message: message) }

    static func requireLocalScope(for ledgerURL: URL) {
        configure(for: ledgerURL, fallback: UnavailablePreferences(message: "缺少预览版的独立偏好文件，已停止写入。"))
    }

    static func configureForRestoredCopy(_ copy: LedgerLocalPreferenceScope.RestoredCopy) throws {
        if copy.canInitializePreferences {
            let url = copy.ledgerURL.deletingPathExtension().appendingPathExtension("preferences.json")
            active = try LedgerFilePreferences(fileURL: url)
        } else {
            requireLocalScope(for: copy.ledgerURL)
        }
    }

    public static func configure(for ledgerURL: URL, fallback: any LedgerPreferenceStorage = UserDefaults.standard) {
        let preferenceURL = ledgerURL.deletingPathExtension().appendingPathExtension("preferences.json")
        var metadata = stat()
        let status = preferenceURL.path.withCString { lstat($0, &metadata) }
        let preferenceMissing = status != 0 && errno == ENOENT
        let markerURL = LedgerLocalPreferenceScope.markerURL(for: ledgerURL)
        var markerMetadata = stat()
        let markerStatus = markerURL.path.withCString { lstat($0, &markerMetadata) }
        let markerMissing = markerStatus != 0 && errno == ENOENT
        if preferenceMissing && markerMissing {
            active = fallback
            return
        }
        do {
            guard !preferenceMissing else { throw CocoaError(.fileNoSuchFile) }
            active = try LedgerLocalPreferenceScope.open(for: ledgerURL)
        }
        catch {
            // Do not open the financial copy under unrelated global preferences
            // when its declared preference sidecar is damaged or unreadable.
            active = UnavailablePreferences(message: "副本偏好无法安全读取：\(error.localizedDescription)")
        }
    }

    private final class UnavailablePreferences: LedgerPreferenceStorage {
        let lastErrorMessage: String?
        init(message: String) { lastErrorMessage = message }
        func object(forKey: String) -> Any? { nil }
        func apply(updates: [String: Any], removing: Set<String>) -> Bool { false }
    }
}
