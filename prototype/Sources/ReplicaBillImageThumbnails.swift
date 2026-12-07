import SwiftUI
import Combine

/// A local-only view of referenced attachments; it does not request Photos or location access.
struct ReplicaBillImageThumbnails: View {
    @ObservedObject var store: LedgerStore
    let entry: LedgerEntry
    @StateObject private var preferences = RecordPreferences()
    var body: some View {
        Group {
            if preferences.values.showsBillImages == true, !entry.attachmentPaths.isEmpty {
                HStack(spacing: 5) {
                    ForEach(Array(entry.attachmentPaths.prefix(3)), id: \.self) { path in
                        if let image = store.imageStorage.thumbnail(.existing(path)) {
                            Image(nsImage: image).resizable().scaledToFill().frame(width: 34, height: 34)
                                .clipShape(RoundedRectangle(cornerRadius: 5))
                                .accessibilityLabel("账单图片预览")
                        }
                    }
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .ledgerLocalPreferenceStorageChanged).receive(on: RunLoop.main)) { notification in
            guard let source = notification.object as? any LedgerPreferenceStorage,
                  (source as AnyObject) === (LedgerPreferenceContext.active as AnyObject) else { return }
            preferences.reloadFromStorage()
        }
    }
}
