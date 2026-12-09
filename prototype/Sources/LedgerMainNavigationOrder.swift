import Foundation

/// Source identifiers for type114, not route indexes.
public enum LedgerMainNavigationRole: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case book, trend, asset, saving, add
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .book: return "账本"
        case .trend: return "统计"
        case .asset: return "资产"
        case .saving: return "存钱"
        case .add: return "记账"
        }
    }
    var icon: String? {
        switch self {
        case .book: return "tabbar_record"
        case .trend: return "tabbar_chart"
        case .asset: return "tabbar_asset_management"
        case .saving: return nil
        case .add: return "main_add"
        }
    }
}

public enum LedgerMainNavigationOrder {
    /// Explicit local compatibility order. Source's absent type114 is an empty
    /// string with an unstable comparator; it does not establish this default.
    public static let localCompatibilityOrder: [LedgerMainNavigationRole] = [.book, .trend, .asset, .saving, .add]

    static func acceptsStoredValue(_ stored: [String]?) -> Bool {
        guard let stored else { return true }
        let valid = Set(LedgerMainNavigationRole.allCases.map(\.rawValue))
        return stored.count <= valid.count && Set(stored).count == stored.count
            && stored.allSatisfy(valid.contains)
    }

    /// Read-only defensive normalization; never writes or removes hidden roles.
    public static func normalized(_ stored: [String]?) -> [LedgerMainNavigationRole] {
        var seen: Set<LedgerMainNavigationRole> = []
        let known = (stored ?? []).compactMap(LedgerMainNavigationRole.init(rawValue:))
            .filter { seen.insert($0).inserted }
        return known + localCompatibilityOrder.filter { seen.insert($0).inserted }
    }

    static func implementedRoles(assetsEnabled: Bool, savingsEnabled: Bool = false,
                                 recordEntryInNavigation: Bool = false) -> [LedgerMainNavigationRole] {
        var roles: [LedgerMainNavigationRole] = [.book, .trend]
        if assetsEnabled { roles.append(.asset) }
        if savingsEnabled { roles.append(.saving) }
        if recordEntryInNavigation { roles.append(.add) }
        return roles
    }

    public static func visible(_ stored: [String]?, assetsEnabled: Bool, savingsEnabled: Bool = false,
                        recordEntryInNavigation: Bool = false) -> [LedgerMainNavigationRole] {
        let allowed = Set(implementedRoles(assetsEnabled: assetsEnabled, savingsEnabled: savingsEnabled,
                                          recordEntryInNavigation: recordEntryInNavigation))
        return normalized(stored).filter(allowed.contains)
    }

    /// Move only editable slots. Disabled or unsupported roles retain their
    /// full-order positions; toggling assets does not permanently delete it.
    static func moving(_ role: LedgerMainNavigationRole, by offset: Int,
                       in fullOrder: [LedgerMainNavigationRole],
                       editableRoles: Set<LedgerMainNavigationRole>) -> [LedgerMainNavigationRole] {
        let full = normalized(fullOrder.map(\.rawValue))
        var editable = full.filter(editableRoles.contains)
        guard let from = editable.firstIndex(of: role), !editable.isEmpty else { return full }
        let shifted = from.addingReportingOverflow(offset)
        let target = shifted.overflow ? (offset > 0 ? editable.count - 1 : 0) : shifted.partialValue
        let to = min(max(target, 0), editable.count - 1)
        guard to != from else { return full }
        editable.remove(at: from); editable.insert(role, at: to)
        var index = 0
        return full.map { item in
            guard editableRoles.contains(item) else { return item }
            defer { index += 1 }
            return editable[index]
        }
    }

    public enum CommitResult: Equatable {
        case saved, unchanged, stale, failed, scopeChanged, invalid
        public var errorMessage: String? {
            switch self {
            case .saved, .unchanged: return nil
            case .stale: return "排序已在其他窗口更新，请重试本次移动。"
            case .failed: return "排序未能保存，已保留上一次顺序。"
            case .scopeChanged: return "当前设置范围已变化，请关闭后重新打开排序。"
            case .invalid: return "排序内容无效，未保存更改。"
            }
        }
    }

    /// Persistence is supplied by the existing RecordPreferences host. Read the
    /// latest value before comparing; a failed write must leave that host rolled
    /// back. No route/selection, ledger, or global default is changed here.
    public static func commit(expected: [LedgerMainNavigationRole], proposed: [LedgerMainNavigationRole],
                       sameScope: Bool, readCurrent: () -> [String]?, write: ([String]) -> Bool) -> CommitResult {
        guard sameScope else { return .scopeChanged }
        guard proposed.count == localCompatibilityOrder.count,
              Set(proposed) == Set(localCompatibilityOrder) else { return .invalid }
        let current = normalized(readCurrent())
        if current == proposed { return .unchanged }
        guard current == expected else { return .stale }
        return write(proposed.map(\.rawValue)) ? .saved : .failed
    }
}
