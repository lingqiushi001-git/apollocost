import Foundation

private struct ShippedBookCategory: Decodable {
    let title: String
    let imageName: String
    let subTypes: [ShippedBookCategory]?
}
public enum ReferenceBookPresets {
    public static let titles = ["日常账本", "旅游账本", "宝宝账本", "汽车账本", "宠物账本", "装修账本", "结婚账本", "人情账本", "生意账本"]
    public static let counts = [0, 9, 13, 9, 7, 8, 7, 10, 12]
    public static let descriptions = ["包含所有默认分类", "包含 9 个旅行分类", "包含 13 个育儿分类", "包含 9 个汽车分类", "包含 7 个宠物分类", "包含 8 个装修分类", "包含 7 个结婚分类", "包含 10 个人情分类", "包含 12 个生意分类"]
    // Shipped ICMutipleBookHelper placeholderModels, in its display order.
    public static let symbols = ["icon_58", "icon_92", "icon_121", "icon_80", "icon_144", "decorator_3", "icon_130", "icon_138", "finance_6"]
    public static let colors = ["#FAC74E", "#47BE5E", "#FD7C64", "#00C2D7", "#F69C53", "#4164BA", "#F283CB", "#88958B", "#ED585F"]
    // Current editor's 14-color strip is different from the legacy helper's configColors.
    public static let configurationColors = ["#FFCC46", "#FF8D27", "#299BEF", "#FFAA40", "#FFD34D", "#53AFF0", "#007AFF", "#5856D6", "#EF3D69", "#BE73DB", "#A28B65", "#5D6870", "#8E8E93", "#DFAAA4"]
    private static let sourceIndexes = [0, 1, 2, 3, 5, 4, 6, 7, 8]
    private static let shipped: [[[ShippedBookCategory]]] = {
        guard let url = Bundle.main.url(forResource: "presetCategory", withExtension: "plist", subdirectory: "ReferenceCatalog"),
              let bytes = try? Data(contentsOf: url),
              let value = try? PropertyListDecoder().decode([[[ShippedBookCategory]]].self, from: bytes) else { return [] }
        return value
    }()
    public static func available(_ index: Int) -> Bool { sourceIndexes.indices.contains(index) && shipped.indices.contains(sourceIndexes[index]) }
    public static func categories(index: Int, bookID: UUID, sourceURL: URL? = nil) -> [LedgerCategory]? {
        let values: [[[ShippedBookCategory]]]
        if let sourceURL {
            guard let bytes = try? Data(contentsOf: sourceURL), let decoded = try? PropertyListDecoder().decode([[[ShippedBookCategory]]].self, from: bytes) else { return nil }
            values = decoded
        } else { values = shipped }
        guard sourceIndexes.indices.contains(index), values.indices.contains(sourceIndexes[index]) else { return nil }
        var output: [LedgerCategory] = []
        for (kindIndex, group) in values[sourceIndexes[index]].enumerated() {
            let kind: EntryKind = kindIndex == 0 ? .expense : .income
            for row in group {
                let parent = LedgerCategory(bookID: bookID, name: row.title, kind: kind, symbolName: row.imageName, colorHex: kind == .expense ? "#FF8D27" : "#299BEF", sortOrder: output.count)
                output.append(parent)
                for child in row.subTypes ?? [] {
                    output.append(LedgerCategory(bookID: bookID, name: child.title, kind: kind, parentID: parent.id, symbolName: child.imageName, colorHex: parent.colorHex, sortOrder: output.count))
                }
            }
        }
        return output
    }
}

