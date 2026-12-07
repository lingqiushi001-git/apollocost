import Foundation
import Combine
#if canImport(AppKit)
import AppKit
#endif
import ImageIO
import UniformTypeIdentifiers

// Appearance only. Never stored in, or migrated with, a financial ledger.
@MainActor public final class SystemIconPreferences: ObservableObject {
    static let shared = SystemIconPreferences()
    static let key = "ApolloCost.systemIconColors.v1"
    static let imageKey = "ApolloCost.systemIconImages.v1"
    static let maximumImageBytes = 8 * 1024 * 1024
    public static let titles = LedgerSystemIconSpec.titles
    private let defaults: any LedgerPreferenceStorage
    @Published public private(set) var colors: [String: String]
    @Published public private(set) var images: [String: Data]
    @Published public private(set) var style: LedgerSystemIconSpec.Style

    public init(defaults: (any LedgerPreferenceStorage)? = nil) {
        let defaults = defaults ?? LedgerPreferenceContext.active
        self.defaults = defaults
        let key = LedgerLocalPreferenceSnapshot.recordPreferencesKey
        style = defaults.data(forKey: key).flatMap {
            try? JSONDecoder().decode(LedgerLocalPreferenceSnapshot.RecordValues.self, from: $0).systemIconStyle
        } ?? .line
        let saved = defaults.dictionary(forKey: Self.key) as? [String: String] ?? [:]
        let savedImages = defaults.dictionary(forKey: Self.imageKey) as? [String: Data] ?? [:]
        let validImages = savedImages.filter { Self.titles.contains($0.key) && Self.normalizedPNG($0.value) != nil }
        images = validImages
        colors = saved.filter { Self.titles.contains($0.key) && Self.validHex($0.value) && validImages[$0.key] == nil }
    }
    public static func validHex(_ value: String) -> Bool { LedgerSystemIconSpec.validHex(value) }

    public static func defaultColor(_ title: String) -> String {
        if ["报销收入", "退款收入", "优惠", "利息收入", "其他收入"].contains(title) { return "#299EEF" }
        if ["报销支出", "手续费", "分期利息", "利息支出", "坏账损失", "其他支出"].contains(title) { return "#FF8C26" }
        return "#FFC224"
    }
    public func color(for title: String) -> String { colors[title] ?? Self.defaultColor(title) }
    public func hasOverride(_ title: String) -> Bool { colors[title] != nil || images[title] != nil }
    public func imageData(for title: String) -> Data? { images[title] }
    #if canImport(AppKit)
    func image(for title: String) -> NSImage? { imageData(for: title).flatMap { NSImage(data: $0) } }
    #endif

    @discardableResult public func setStyle(_ style: LedgerSystemIconSpec.Style) -> Bool {
        let key = LedgerLocalPreferenceSnapshot.recordPreferencesKey
        let existing = defaults.data(forKey: key)
        var values: LedgerLocalPreferenceSnapshot.RecordValues
        if let existing {
            guard let decoded = try? JSONDecoder().decode(LedgerLocalPreferenceSnapshot.RecordValues.self, from: existing)
                else { return false }
            values = decoded
        } else {
            values = .init()
        }
        values.systemIconStyle = style == .line ? nil : style
        guard let bytes = try? JSONEncoder().encode(values),
              defaults.apply(updates: [key: bytes], removing: []) else { return false }
        self.style = style
        return true
    }
    private static func normalizedPNG(_ data: Data) -> Data? {
        guard !data.isEmpty, data.count <= maximumImageBytes,
              let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let width = properties[kCGImagePropertyPixelWidth as String] as? Int,
              let height = properties[kCGImagePropertyPixelHeight as String] as? Int,
              (1...4096).contains(width), (1...4096).contains(height),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 512
              ] as CFDictionary) else { return nil }
        let png = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination), png.length <= maximumImageBytes else { return nil }
        return png as Data
    }
    @discardableResult public func setImage(_ data: Data, for title: String) -> Bool {
        guard Self.titles.contains(title), let png = Self.normalizedPNG(data) else { return false }
        var updatedImages = images;updatedImages[title] = png
        var updatedColors = colors;updatedColors.removeValue(forKey: title)
        guard persist(colors: updatedColors, images: updatedImages) else { return false }
        images = updatedImages;colors = updatedColors
        return true
    }
    private func persist(colors: [String: String], images: [String: Data]) -> Bool {
        var updates: [String: Any] = [:]
        var removing: Set<String> = []
        if colors.isEmpty { removing.insert(Self.key) } else { updates[Self.key] = colors }
        if images.isEmpty { removing.insert(Self.imageKey) } else { updates[Self.imageKey] = images }
        return defaults.apply(updates: updates, removing: removing)
    }
    @discardableResult public func setColor(_ value: String, for title: String) -> Bool {
        guard Self.titles.contains(title), Self.validHex(value) else { return false }
        var updated = colors
        updated[title] = value.uppercased()
        var updatedImages = images;updatedImages.removeValue(forKey: title)
        guard persist(colors: updated, images: updatedImages) else { return false }
        images = updatedImages
        colors = updated
        return true
    }
    public func reset(_ title: String) {
        guard Self.titles.contains(title), hasOverride(title) else { return }
        var updated = colors
        updated.removeValue(forKey: title)
        var updatedImages = images;updatedImages.removeValue(forKey: title)
        guard persist(colors: updated, images: updatedImages) else { return }
        images = updatedImages
        colors = updated
    }
}
