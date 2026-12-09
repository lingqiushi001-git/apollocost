import Combine
import Foundation

/// Local display only. These strings must never be parsed back into ledger dates.
public enum LedgerClockDisplay {
    /// Only for a local time-input control; never replace the app's root locale.
    static func inputLocale(uses24Hours: Bool) -> Locale {
        Locale(identifier: uses24Hours ? "zh-Hans-CN-u-hc-h23" : "zh-Hans-CN-u-hc-h12")
    }

    public static func clock(_ date: Date, uses24Hours: Bool, timeZone: TimeZone = .current, english: Bool = false) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.amSymbol = english ? "AM" : "上午"
        formatter.pmSymbol = english ? "PM" : "下午"
        // The ahh:mm pattern is source-backed; Chinese AM/PM wording is local.
        formatter.dateFormat = uses24Hours ? "HH:mm" : (english ? "h:mm a" : "ahh:mm")
        return formatter.string(from: date)
    }

    /// `pattern` is only the existing date prefix, for example `yyyy/MM/dd`.
    public static func dated(_ date: Date, pattern: String, uses24Hours: Bool, timeZone: TimeZone = .current, english: Bool = false) -> String {
        guard !pattern.isEmpty else { return clock(date, uses24Hours: uses24Hours, timeZone: timeZone, english: english) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: english ? "en_US" : "zh_Hans_CN")
        formatter.calendar = .current
        formatter.timeZone = timeZone
        formatter.dateFormat = pattern
        return formatter.string(from: date) + " " + clock(date, uses24Hours: uses24Hours, timeZone: timeZone, english: english)
    }
}

/// Observes one local preference scope without changing it or any ledger data.
@MainActor final class LedgerClockPreferences: ObservableObject {
    @Published private(set) var uses24Hours: Bool
    private let storage: any LedgerPreferenceStorage
    private var storageChanges: AnyCancellable?

    init(storage: (any LedgerPreferenceStorage)? = nil) {
        let storage = storage ?? LedgerPreferenceContext.active
        self.storage = storage
        uses24Hours = Self.readUses24Hours(from: storage)
        storageChanges = NotificationCenter.default.publisher(for: .ledgerLocalPreferenceStorageChanged)
            .receive(on: RunLoop.main)
            .sink { [weak self] notification in
                guard let self,
                      let source = notification.object as? any LedgerPreferenceStorage,
                      (source as AnyObject) === (self.storage as AnyObject) else { return }
                self.reloadFromStorage()
            }
    }

    func reloadFromStorage() {
        let value = Self.readUses24Hours(from: storage)
        if value != uses24Hours { uses24Hours = value }
    }

    private static func readUses24Hours(from storage: any LedgerPreferenceStorage) -> Bool {
        guard let data = storage.data(forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey),
              let values = try? JSONDecoder().decode(LedgerLocalPreferenceSnapshot.RecordValues.self, from: data) else { return true }
        return values.uses24HourTime ?? true
    }
}
