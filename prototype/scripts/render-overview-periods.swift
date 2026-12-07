import SwiftUI
import AppKit
import CoreText
import ImageIO
import UniformTypeIdentifiers

// Renders our own isolated view without opening or capturing desktop windows.
@main @MainActor struct OverviewPeriodRenderer {
    static func main() throws {
        guard CommandLine.arguments.count == 3 else { fatalError("Expected fictional seed and output directory") }
        let seed = URL(fileURLWithPath: CommandLine.arguments[1])
        let output = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: output, withIntermediateDirectories: true)
        let copy = output.appendingPathComponent("fictional-display-ledger.json")
        var document = try JSONDecoder.iso8601.decode(LedgerDocument.self, from: Data(contentsOf: seed))
        guard document.books.count == 1, document.books[0].name == "实验iCost1024", document.entries.count == 2,
              document.accounts.allSatisfy({ $0.name.hasPrefix("实验") }),
              let transfer = document.entries.firstIndex(where: { $0.kind == .transfer }),
              let a = document.accounts.first(where: { $0.name == "实验A20261024" }),
              let b = document.accounts.first(where: { $0.name == "实验B20261024" }) else { fatalError("Only known fictional two-record visual seed is allowed") }
        document.entries[transfer].amountMinor = 200
        document.entries[transfer].discountMinor = 100
        document.entries[transfer].discountAccountID = b.id
        document.entries[transfer].note = "实验-转账优惠统计-20261101"
        for i in document.accounts.indices {
            document.accounts[i].openingBalanceMinor = document.accounts[i].id == a.id ? 100000 : 50000
            document.accounts[i].includesInAssets = false
        }
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(document).write(to: copy)
        _ = NSApplication.shared
        NSApplication.shared.setActivationPolicy(.prohibited)
        for font in ["ICDIN-Bold", "Quicksand-Bold"] {
            if let url = Bundle.main.url(forResource: font, withExtension: "ttf") { CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil) }
        }
        let store = LedgerStore(fileURL: copy)
        let anchor = ISO8601DateFormatter().date(from: "2026-11-13T20:00:00Z")!
        let width = 1274, height = 981
        var pages = [[String: Any]]()
        for dark in [false, true] {
            NSApplication.shared.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            for cycle in [StatisticsCycle.year, .week] {
                let suite = "local.apollo.period-render." + UUID().uuidString
                let preferences = UserDefaults(suiteName: suite)!
                defer { preferences.removePersistentDomain(forName: suite) }
                let state = ReplicaOverviewState(preferences: preferences)
                state.selectCycle(cycle)
                state.selectMonth(anchor, asOf: anchor)
                state.selectedDay = anchor; state.assetDay = anchor
                state.flowKind = 1; state.categoryKind = 1
                let content = ReplicaOverviewView(store: store, state: state, onSelectEntry: { _ in },
                    onSelectCategory: { _, _, _ in }, onAddEntry: { _ in }, onSelectBudget: {},
                    onSelectReimbursements: {}, onSelectTemplate: { _, _ in })
                    .environment(\.colorScheme, dark ? .dark : .light).environment(\.locale, Locale(identifier: "zh_CN"))
                    .frame(width: CGFloat(width), height: CGFloat(height))
                let host = NSHostingView(rootView: content)
                host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                host.frame = NSRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
                host.layoutSubtreeIfNeeded()
                guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { fatalError("Bitmap unavailable") }
                bitmap.size = host.bounds.size
                host.cacheDisplay(in: host.bounds, to: bitmap)
                guard let cg = bitmap.cgImage else { fatalError("Image unavailable") }
                let name = "home-" + (cycle == .year ? "year" : "week") + (dark ? "-dark" : "-light") + "-offscreen.png"
                let destination = output.appendingPathComponent(name)
                let writer = CGImageDestinationCreateWithURL(destination as CFURL, UTType.png.identifier as CFString, 1, nil)!
                CGImageDestinationAddImage(writer, cg, nil); guard CGImageDestinationFinalize(writer) else { fatalError("PNG write failed") }
                pages.append(["file": name, "width": width, "height": height, "cycle": cycle.rawValue, "theme": dark ? "dark" : "light"])
            }
        }
        let manifest: [String: Any] = ["kind": "offscreen-own-view-diagnostic", "createdAt": ISO8601DateFormatter().string(from: Date()), "pages": pages, "seed": seed.path, "displayFixture": copy.path, "displayFixturePurpose": "Two fictional records match observed visible source amounts; accounts intentionally excluded from assets. No normal trial data is changed.", "limitations": "Not a native desktop capture. Does not prove focus, click, persistence or exact raster parity. Runtime checks recorded separately in home-period-ui-check.json."]
        try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys]).write(to: output.appendingPathComponent("manifest.json"))
        print("Rendered four isolated overview diagnostics; actual native checks remain separate.")
    }
}
private extension JSONDecoder {
    static var iso8601: JSONDecoder { let value = JSONDecoder(); value.dateDecodingStrategy = .iso8601; return value }
}
