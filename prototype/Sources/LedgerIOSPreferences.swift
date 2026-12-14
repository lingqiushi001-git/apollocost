import Foundation

public enum LedgerIOSDockItem: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case book, trend, asset, settings, saving, add, assistant

    public var id: Self { self }

    public var isRequired: Bool {
        self == .book || self == .settings
    }

    public static let defaultOrder: [Self] = [.book, .trend, .asset, .settings, .saving, .add, .assistant]
    public static let defaultVisible: [Self] = [.book, .trend, .asset, .settings]

    public var chineseTitle: String {
        switch self {
        case .book: return "账本"
        case .trend: return "统计"
        case .asset: return "资产"
        case .settings: return "我的"
        case .saving: return "存钱"
        case .add: return "记一笔"
        case .assistant: return "AI 助手"
        }
    }

    public var englishTitle: String {
        switch self {
        case .book: return "Ledger"
        case .trend: return "Statistics"
        case .asset: return "Assets"
        case .settings: return "Settings"
        case .saving: return "Savings"
        case .add: return "Record"
        case .assistant: return "AI"
        }
    }

    public var systemImage: String {
        switch self {
        case .book: return "book.closed"
        case .trend: return "chart.bar.xaxis"
        case .asset: return "wallet.bifold"
        case .settings: return "person.crop.circle"
        case .saving: return "yensign.circle"
        case .add: return "plus.circle"
        case .assistant: return "sparkles"
        }
    }
}

public enum LedgerIOSDockAssistantPlacement: String, Codable, CaseIterable, Identifiable, Sendable {
    case trailingFloating, leadingFloating, inline

    public var id: Self { self }

    public var chineseTitle: String {
        switch self {
        case .trailingFloating: return "右侧悬浮"
        case .leadingFloating: return "左侧悬浮"
        case .inline: return "内嵌底栏"
        }
    }

    public var englishTitle: String {
        switch self {
        case .trailingFloating: return "Trailing floating"
        case .leadingFloating: return "Leading floating"
        case .inline: return "Inside dock"
        }
    }
}

public struct LedgerIOSDockConfiguration: Equatable, Sendable {
    public let orderedItems: [LedgerIOSDockItem]
    public let visibleItems: Set<LedgerIOSDockItem>
    public let assistantPlacement: LedgerIOSDockAssistantPlacement
    public let primaryBarItems: [LedgerIOSDockItem]
    public let overflowBarItems: [LedgerIOSDockItem]
    public let showsLeadingAssistant: Bool
    public let showsTrailingAssistant: Bool
    public let showsRecordButtonInDock: Bool

    public static func normalizedOrder(_ raw: [String]?) -> [LedgerIOSDockItem] {
        var seen: Set<LedgerIOSDockItem> = []
        let parsed = (raw ?? []).compactMap(LedgerIOSDockItem.init(rawValue:)).filter { seen.insert($0).inserted }
        return parsed + LedgerIOSDockItem.defaultOrder.filter { seen.insert($0).inserted }
    }

    public static func resolve(values: LedgerLocalPreferenceSnapshot.RecordValues, assetsEnabled: Bool) -> Self {
        let orderedItems = normalizedOrder(values.iosDockOrder)

        var visibleItems: Set<LedgerIOSDockItem>
        if let rawVisible = values.iosDockVisibleItems {
            visibleItems = Set(rawVisible.compactMap(LedgerIOSDockItem.init(rawValue:)))
            visibleItems.formUnion([.book, .settings])
        } else {
            visibleItems = [.book, .trend, .settings]
            if assetsEnabled { visibleItems.insert(.asset) }
            if values.savingsEnabled == true { visibleItems.insert(.saving) }
            if values.recordEntryInNavigation == true { visibleItems.insert(.add) }
        }
        if !assetsEnabled {
            visibleItems.remove(.asset)
        }

        let assistantPlacement = values.iosDockAssistantPlacement.flatMap(LedgerIOSDockAssistantPlacement.init(rawValue:)) ?? .trailingFloating
        let assistantVisible = visibleItems.contains(.assistant)
        let showsLeadingAssistant = assistantVisible && assistantPlacement == .leadingFloating
        let showsTrailingAssistant = assistantVisible && assistantPlacement == .trailingFloating

        let barItems = orderedItems.filter { item in
            guard visibleItems.contains(item) else { return false }
            if item == .assistant { return assistantPlacement == .inline }
            return true
        }

        let primaryBarItems: [LedgerIOSDockItem]
        let overflowBarItems: [LedgerIOSDockItem]
        if barItems.count <= 5 {
            primaryBarItems = barItems
            overflowBarItems = []
        } else {
            primaryBarItems = Array(barItems.prefix(4))
            overflowBarItems = Array(barItems.dropFirst(4))
        }

        return Self(
            orderedItems: orderedItems,
            visibleItems: visibleItems,
            assistantPlacement: assistantPlacement,
            primaryBarItems: primaryBarItems,
            overflowBarItems: overflowBarItems,
            showsLeadingAssistant: showsLeadingAssistant,
            showsTrailingAssistant: showsTrailingAssistant,
            showsRecordButtonInDock: visibleItems.contains(.add)
        )
    }
}

public enum LedgerHomeSummaryMetric: String, Codable, CaseIterable, Identifiable, Sendable {
    case expense, income, balance

    public var id: Self { self }

    public var chineseTitle: String {
        switch self {
        case .expense: return "本月支出"
        case .income: return "本月收入"
        case .balance: return "本月结余"
        }
    }

    public var englishTitle: String {
        switch self {
        case .expense: return "Monthly Expense"
        case .income: return "Monthly Income"
        case .balance: return "Monthly Balance"
        }
    }
}
