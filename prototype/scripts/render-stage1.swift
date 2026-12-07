import SwiftUI
import AppKit
import CoreText
import ImageIO
import UniformTypeIdentifiers

// Offscreen rendering of our own views. This does not operate or capture any desktop window.
@main @MainActor struct Stage1Renderer {
    static func main() throws {
        guard CommandLine.arguments.count == 4 else { fatalError("Expected fictional fixture, output directory, scale") }
        let source = URL(fileURLWithPath: CommandLine.arguments[1])
        let output = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        let scale = Double(CommandLine.arguments[3])!
        guard scale == 1 else { fatalError("Offscreen cache is native 1x only; use Computer Use for actual 2x window evidence") }
        let fm = FileManager.default
        try fm.createDirectory(at: output, withIntermediateDirectories: true)
        let isolated = output.appendingPathComponent("render-data", isDirectory: true)
        try fm.createDirectory(at: isolated, withIntermediateDirectories: true)
        let fixture = isolated.appendingPathComponent("ledger.json")
        try Data(contentsOf: source).write(to: fixture, options: .atomic)
        _ = NSApplication.shared
        NSApplication.shared.setActivationPolicy(.prohibited)
        NSApplication.shared.appearance = NSAppearance(named: .aqua)
        for font in ["ICDIN-Bold", "Quicksand-Bold"] {
            if let url = Bundle.main.url(forResource: font, withExtension: "ttf") {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
        let store = LedgerStore(fileURL: fixture)
        guard store.books.count == 1, store.books[0].name == "实验iCost1024", store.entries.count == 2 else { fatalError("Only the two-entry fictional visual sample is allowed") }
        var evidence = [[String: Any]]()
        for page in ["transfer", "expense", "income", "detail", "home", "books", "currency", "exchange"] {
            let content = Stage1SnapshotViews.page(page, store: store)
                .environment(\.colorScheme, .light)
                .environment(\.locale, Locale(identifier: "zh_CN"))
            let size: NSSize
            switch page {
            case "home": size = NSSize(width: 1335, height: 995)
            case "books": size = NSSize(width: 385, height: 294)
            case "currency": size = NSSize(width: 385, height: 262)
            case "exchange": size = NSSize(width: 308, height: 177)
            default: size = NSSize(width: 616, height: 616)
            }
            let host = NSHostingView(rootView: content)
            host.appearance = NSAppearance(named: .aqua)
            host.frame = NSRect(origin: .zero, size: size)
            host.layoutSubtreeIfNeeded()
            guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { fatalError("Cannot render \(page)") }
            bitmap.size = size
            host.cacheDisplay(in: host.bounds, to: bitmap)
            guard let cg = bitmap.cgImage else { fatalError("Cannot encode \(page)") }
            let destination = output.appendingPathComponent(page + "-offscreen.png")
            guard let writer = CGImageDestinationCreateWithURL(destination as CFURL, UTType.png.identifier as CFString, 1, nil) else { fatalError("Cannot write image") }
            CGImageDestinationAddImage(writer, cg, nil)
            guard CGImageDestinationFinalize(writer) else { fatalError("Cannot finish image") }
            evidence.append(["page": page, "width": cg.width, "height": cg.height, "scale": scale])
        }
        let manifest: [String: Any] = ["kind": "offscreen-own-views", "createdAt": ISO8601DateFormatter().string(from: Date()), "pages": evidence,
            "limits": "Offscreen NSHostingView layout diagnostic only. Does not verify focus, actual windows, keyboard, click or persistence. Standard semantic colors can differ from a visible window."]
        try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys]).write(to: output.appendingPathComponent("manifest.json"))
        print("Rendered five fictional pages and three selectors; actual window verification remains separate")
    }
}
