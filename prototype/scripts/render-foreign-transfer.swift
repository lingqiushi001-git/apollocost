import SwiftUI
import AppKit
import CoreText
import ImageIO
import UniformTypeIdentifiers

// Own-component diagnostic only: no desktop window or activation.
@main @MainActor struct ForeignTransferRenderer {
    static func main() throws {
        guard CommandLine.arguments.count == 3 else { fatalError("Expected declared fictional fixture and diagnostic output directory") }
        let source = URL(fileURLWithPath: CommandLine.arguments[1])
        let output = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        let scopeURL = source.deletingPathExtension().appendingPathExtension("scope.json")
        let scope = try JSONSerialization.jsonObject(with: Data(contentsOf: scopeURL)) as! [String: Any]
        guard scope["purpose"] as? String == "apollocost-stage2-fictional-interaction",
              scope["onlyFictional"] as? Bool == true,
              let ids = scope["identityManifest"] as? [String: String],
              let added = scope["addedIDs"] as? [String: [String]],
              let from = ids["fromCash"].flatMap(UUID.init(uuidString:)),
              let to = ids["toUSD"].flatMap(UUID.init(uuidString:)),
              added["accounts"]?.contains(from.uuidString) == true,
              added["accounts"]?.contains(to.uuidString) == true,
              added["entries"]?.isEmpty == true,
              let book = (scope["source"] as? String).flatMap(UUID.init(uuidString:)) else {
            fatalError("Only the declared new fictional cash pair with no saved test entries is permitted")
        }
        guard !FileManager.default.fileExists(atPath: output.path) else { fatalError("Use a fresh diagnostic output directory") }
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let fixture = output.appendingPathComponent("render-ledger.json")
        let initial = try Data(contentsOf: source)
        try initial.write(to: fixture, options: .atomic)
        let baseline = try LedgerPersistence(fileURL: fixture).loadOrSeed()
        _ = NSApplication.shared
        NSApplication.shared.setActivationPolicy(.prohibited)
        NSApplication.shared.appearance = NSAppearance(named: .darkAqua)
        for font in ["ICDIN-Bold", "Quicksand-Bold"] {
            if let url = Bundle.main.url(forResource: font, withExtension: "ttf") {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
        let store = LedgerStore(fileURL: fixture)
        store.selectBook(book)
        guard store.storageMessage == nil,
              store.accounts.first(where: { $0.id == from })?.name.hasPrefix("实验") == true,
              store.accounts.first(where: { $0.id == to })?.name.hasPrefix("实验") == true else { fatalError("Invalid fictional source accounts") }
        let draft = store.makeDraft(kind: .transfer)
        draft.fromAccountID = from; draft.toAccountID = to
        draft.amountText = "2"
        draft.note = "实验跨币种转账组件诊断"
        draft.date = Date(timeIntervalSince1970: 1794686400)
        guard store.save(draft) == nil,
              let entry = store.entries.first(where: { $0.note == draft.note }),
              entry.foreignTransfer?.destinationAmountMinor == 30 else { fatalError("Cannot prepare CNY2/USD0.30 diagnostic") }
        var images: [String] = []
        for amount in [2, 3] {
            if amount == 3 {
                let edit = store.makeDraft(kind: .transfer, editing: entry.id)
                edit.amountText = "3"
                guard store.save(edit) == nil,
                      store.entries.first(where: { $0.id == entry.id })?.foreignTransfer?.destinationAmountMinor == 45,
                      store.assetBalanceMinor(for: to) == 301 else { fatalError("Cannot prepare CNY3/USD0.45 diagnostic") }
            }
            let content = OverviewEntryDetail(store: store, entryID: entry.id)
                .environment(\.colorScheme, .dark).environment(\.locale, Locale(identifier: "zh_CN"))
            let host = NSHostingView(rootView: content)
            host.appearance = NSAppearance(named: .darkAqua)
            host.frame = NSRect(x: 0, y: 0, width: 616, height: 616)
            host.layoutSubtreeIfNeeded()
            let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1232, pixelsHigh: 1232, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            bitmap.size = NSSize(width: 616, height: 616)
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let destination = output.appendingPathComponent("foreign-transfer-\(amount)-detail-offscreen.png")
            let writer = CGImageDestinationCreateWithURL(destination as CFURL, UTType.png.identifier as CFString, 1, nil)!
            CGImageDestinationAddImage(writer, bitmap.cgImage!, nil)
            guard CGImageDestinationFinalize(writer) else { fatalError("Cannot encode diagnostic") }
            images.append(destination.path)
        }
        let document = try LedgerPersistence(fileURL: fixture).loadOrSeed()
        guard document.books == baseline.books, document.accounts == baseline.accounts,
              document.categories == baseline.categories, document.tags == baseline.tags,
              document.entries.filter({ $0.id != entry.id }) == baseline.entries,
              try Data(contentsOf: source) == initial else { fatalError("Diagnostic modified source or unrelated objects") }
        let result: [String: Any] = [
            "kind": "offscreen-own-foreign-transfer-detail", "entryID": entry.id.uuidString,
            "images": images, "width": 1232, "height": 1232, "logicalSize": 616,
            "windowCount": NSApplication.shared.windows.count,
            "sourceUnchanged": true, "unrelatedObjectsUnchanged": true,
            "limits": "Component layout diagnostic only; no desktop window, focus, input, native navigation or native persistence acceptance."
        ]
        try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
            .write(to: output.appendingPathComponent("manifest.json"))
        print("Rendered CNY2/USD0.30 and CNY3/USD0.45 own detail components; native verification pending")
    }
}
