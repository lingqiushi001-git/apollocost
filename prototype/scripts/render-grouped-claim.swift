import SwiftUI
import AppKit
import CoreText
import ImageIO
import UniformTypeIdentifiers

// Renders our component without creating or operating a desktop window.
@main @MainActor struct GroupedClaimRenderer {
    static func main() throws {
        guard CommandLine.arguments.count == 4 else { fatalError("Expected owned fixture, output directory and receipt/underpaid mode") }
        let source = URL(fileURLWithPath: CommandLine.arguments[1])
        let output = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        let scope = try JSONSerialization.jsonObject(with: Data(contentsOf: source.deletingPathExtension().appendingPathExtension("scope.json"))) as! [String: Any]
        guard scope["purpose"] as? String == "apollocost-stage2-fictional-interaction",
              scope["onlyFictional"] as? Bool == true else { fatalError("Only declared fictional fixtures are permitted") }
        let manifest = scope["identityManifest"] as! [String: String]
        let sources = Set([UUID(uuidString: manifest["expense10"]!)!, UUID(uuidString: manifest["expense5"]!)!])
        let mode = CommandLine.arguments[3]
        guard ["receipt", "underpaid"].contains(mode),
              let added = scope["addedIDs"] as? [String: [String]],
              sources.allSatisfy({ added["entries"]?.contains($0.uuidString) == true }) else { fatalError("Only declared new source IDs may be rendered") }
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let fixture = output.appendingPathComponent("render-ledger.json")
        try Data(contentsOf: source).write(to: fixture, options: .atomic)
        _ = NSApplication.shared
        NSApplication.shared.setActivationPolicy(.prohibited)
        NSApplication.shared.appearance = NSAppearance(named: .darkAqua)
        for font in ["ICDIN-Bold", "Quicksand-Bold"] {
            if let url = Bundle.main.url(forResource: font, withExtension: "ttf") { CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil) }
        }
        let store = LedgerStore(fileURL: fixture)
        store.selectBook(UUID(uuidString: scope["source"] as! String)!)
        guard sources.allSatisfy({ id in store.entries.contains { $0.id == id && $0.note.hasPrefix("实验") && $0.reimbursementStatus == .pending } }),
              let account = UUID(uuidString: manifest["accountB"]!),
              store.applyReplicaBatchReimbursement(expenseIDs: sources, accountID: account, date: Date(), amountText: "15") == nil,
              let receipt = store.entries.first(where: { $0.isGroupedReimbursementReceipt && $0.claimSourceIDs == sources }) else { fatalError("Cannot prepare isolated full15 component") }
        var renderedID = receipt.id
        if mode == "underpaid" {
            guard store.updateReplicaReimbursementReceipt(receiptID: receipt.id, amountText: "13", accountID: account, date: receipt.date, note: "") == nil,
                  store.updateReplicaReimbursementReceipt(receiptID: receipt.id, amountText: "13", accountID: account, date: receipt.date, note: "实验合并不足BN-20261114-收据备注") == nil,
                  let difference = store.entries.first(where: { $0.reimbursementAdjustmentReceiptID == receipt.id && $0.kind == .expense }),
                  difference.note.isEmpty else { fatalError("Cannot prepare BN independent-note underpaid component") }
            renderedID = difference.id
        }
        let content = OverviewEntryDetail(store: store, entryID: renderedID)
            .environment(\.colorScheme, .dark).environment(\.locale, Locale(identifier: "zh_CN"))
        let host = NSHostingView(rootView: content)
        host.appearance = NSAppearance(named: .darkAqua)
        host.frame = NSRect(x: 0, y: 0, width: 616, height: 616)
        host.layoutSubtreeIfNeeded()
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 616, pixelsHigh: 616, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        bitmap.size = NSSize(width: 616, height: 616)
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let destination = output.appendingPathComponent("grouped-\(mode)-detail-offscreen.png")
        let writer = CGImageDestinationCreateWithURL(destination as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(writer, bitmap.cgImage!, nil)
        guard CGImageDestinationFinalize(writer) else { fatalError("Cannot encode diagnostic") }
        let result: [String: Any] = ["kind": "offscreen-own-grouped-detail", "mode": mode, "receiptID": receipt.id.uuidString, "renderedID": renderedID.uuidString,
            "image": destination.path, "width": 616, "height": 616,
            "limits": "Component layout diagnostic only; no desktop window, focus, input, linked-list navigation or native persistence verification."]
        try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]).write(to: output.appendingPathComponent("manifest.json"))
        print("Rendered isolated grouped receipt component; native interaction verification remains pending")
    }
}
