import Foundation
import SwiftUI
import AppKit

@main @MainActor enum OverviewLatencyCheck {
    static func main() throws {
        guard CommandLine.arguments.count == 2 else { fatalError("expected synthetic ledger path") }
        let file = URL(fileURLWithPath: CommandLine.arguments[1])
        let bytes = try Data(contentsOf: file)
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let document = try decoder.decode(LedgerDocument.self, from: bytes)
        guard document.entries.count == 107, let book = document.books.first(where: { $0.name == "虚构预览账本" }) else { fatalError("unexpected synthetic fixture") }
        let fm = FileManager.default
        let temporary = fm.temporaryDirectory.appendingPathComponent("ApolloOverviewLatency-" + UUID().uuidString)
        try fm.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: temporary) }
        let copy = temporary.appendingPathComponent("ledger.json")
        try bytes.write(to: copy)
        let prefs = try LedgerFilePreferences(fileURL: temporary.appendingPathComponent("preferences.json"))
        let store = LedgerStore(fileURL: copy, preferences: prefs); store.selectBook(book.id)
        let state = ReplicaOverviewState(preferences: prefs)
        let anchor = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 12))!
        state.cycle = .month; state.month = anchor; state.selectedDay = anchor; state.assetDay = anchor
        _ = NSApplication.shared
        NSApplication.shared.setActivationPolicy(.prohibited)
        let content = ReplicaOverviewView(store: store, state: state, batch: ReplicaBatchNavigation(), onSelectEntry: { _ in }, onSelectCategory: { _, _, _ in }, onAddEntry: { _ in }, onSelectBudget: {}, onSelectReimbursements: {}, onSelectTemplate: { _, _ in }).frame(width: 1274, height: 900)
        let host = NSHostingView(rootView: content)
        host.frame = NSRect(x: 0, y: 0, width: 1274, height: 900)
        let start = Date()
        host.layoutSubtreeIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { fatalError("no bitmap") }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let elapsed = Date().timeIntervalSince(start)
        let after = try Data(contentsOf: copy)
        guard after == bytes else { fatalError("render changed ledger") }
        print(String(format: "render_seconds=%.3f entries=%d", elapsed, document.entries.count))
        guard elapsed < 6 else { fputs("FAIL: synthetic overview render exceeded 6 seconds\n", stderr); exit(1) }
        print("PASS: synthetic overview rendered under 6 seconds without changing the ledger")
    }
}
