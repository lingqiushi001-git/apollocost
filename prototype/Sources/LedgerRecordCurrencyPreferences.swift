import Foundation
import Combine

/// Source type172 is a string; the local DTO uses its bounded numeric role.
public enum LedgerRecordCurrencyMode: Int, CaseIterable {
    case account = 0, base = 1, fixed = 2, book = 3
    public var title: String {
        switch self {
        case .account: return "优先账户货币"
        case .base: return "跟随本位币"
        case .fixed: return "设置默认货币"
        case .book: return "跟随账本货币"
        }
    }
}

public struct LedgerRecordCurrencyValues: Equatable {
    public var mode: Int?
    public var defaultCode: String?
    public var enabledCodes: [String]?
    public var currencyListOrder: [String]?
    public var customCurrencyRates: [String: String]?

    public init(mode: Int? = nil, defaultCode: String? = nil, enabledCodes: [String]? = nil,
         currencyListOrder: [String]? = nil, customCurrencyRates: [String: String]? = nil) {
        self.mode = mode; self.defaultCode = defaultCode; self.enabledCodes = enabledCodes
        self.currencyListOrder = currencyListOrder
        self.customCurrencyRates = customCurrencyRates
    }

    public var isValid: Bool {
        (mode == nil || LedgerRecordCurrencyMode(rawValue: mode!) != nil)
        && (defaultCode == nil || LedgerRecordCurrencyOptions.supportedCodes.contains(defaultCode!))
        && (enabledCodes == nil || (enabledCodes!.count <= 4
            && Set(enabledCodes!).count == enabledCodes!.count
            && enabledCodes!.allSatisfy(LedgerRecordCurrencyOptions.supportedCodes.contains)))
        && (currencyListOrder.map {
            Set($0).count == $0.count && $0.allSatisfy(LedgerRecordCurrencyOptions.foreignCodes.contains)
        } ?? true)
        && (customCurrencyRates?.allSatisfy { LedgerCurrency.isValidCustomRate($0.value, for: $0.key) } ?? true)
    }

    public func changingRate(for code: String, to rate: String?) -> Self {
        var rates = customCurrencyRates ?? [:]
        rates[code] = rate
        var result = self
        result.customCurrencyRates = rates.isEmpty ? nil : rates
        return result
    }

    public func movingCurrency(_ code: String, by offset: Int) -> Self {
        var order = LedgerRecordCurrencyOptions(values: self).foreignOrder
        guard let index = order.firstIndex(of: code) else { return self }
        let target = index + min(order.count, max(-order.count, offset))
        let destination = min(order.count - 1, max(0, target))
        guard destination != index else { return self }
        order.remove(at: index)
        order.insert(code, at: destination)
        var result = self
        result.currencyListOrder = order
        return result
    }
}

public struct LedgerRecordCurrencyOptions: Equatable {
    public static let supportedCodes = ["CNY", "USD", "HKD", "GBP"]
    public static let foreignCodes = Array(supportedCodes.dropFirst())
    public let mode: LedgerRecordCurrencyMode
    public let defaultCode: String
    public let enabledCodes: [String]
    public let foreignOrder: [String]

    public init(values: LedgerRecordCurrencyValues = .init()) {
        mode = values.mode.flatMap(LedgerRecordCurrencyMode.init(rawValue:)) ?? .account
        defaultCode = values.defaultCode.flatMap(Self.supported) ?? "CNY"
        // Source empty checked JSON falls back to its complete support list.
        // The local complete support list is only these four proven currencies.
        let requested = values.enabledCodes ?? []
        let selected = requested.isEmpty ? Self.supportedCodes : requested
        var order: [String] = []
        for code in (values.currencyListOrder ?? []) + Self.foreignCodes
            where Self.foreignCodes.contains(code) && !order.contains(code) {
            order.append(code)
        }
        foreignOrder = order
        // CNY is the unchanged local accounting base and remains selectable.
        enabledCodes = ["CNY"] + order.filter(selected.contains)
    }

    private static func supported(_ code: String) -> String? {
        supportedCodes.contains(code) ? code : nil
    }

    public func preferredCode(accountCode: String?, bookCode: String?) -> String {
        let account = accountCode.flatMap(Self.supported)
        let book = bookCode.flatMap(Self.supported)
        switch mode {
        case .account: return account ?? book ?? "CNY"
        case .book: return book ?? "CNY"
        case .base: return "CNY" // Local ledger base never changes in this batch.
        case .fixed: return defaultCode
        }
    }

    public func selectableCodes(preserving currentCode: String?) -> [String] {
        (["CNY"] + foreignOrder).filter { enabledCodes.contains($0) || $0 == currentCode }
    }
}

/// Explicit provenance, never inferred just from an empty amount/currency.
struct LedgerRecordCurrencySession: Equatable {
    enum Origin { case ordinaryFactory, retainedContext }
    enum Trigger { case factory, accountSelection }
    let origin: Origin
    let openedBookID: UUID?
    let options: LedgerRecordCurrencyOptions
    private(set) var automaticallyAssignedCode: String?
    private(set) var userSelectedCurrency = false

    init(origin: Origin, openedBookID: UUID?, options: LedgerRecordCurrencyOptions) {
        self.origin = origin; self.openedBookID = openedBookID; self.options = options
    }

    func proposal(trigger: Trigger, kind: String, currentCode: String?, amountIsEmpty: Bool,
                  isSplit: Bool, activeBookID: UUID?, targetBookID: UUID?,
                  accountCode: String?, bookCode: String?) -> String? {
        guard origin == .ordinaryFactory, ["expense", "income", "transfer"].contains(kind),
              let openedBookID, activeBookID == openedBookID,
              targetBookID == nil || targetBookID == openedBookID,
              amountIsEmpty, !isSplit, !userSelectedCurrency else { return nil }
        if trigger == .accountSelection, let currentCode, !currentCode.isEmpty,
           currentCode != automaticallyAssignedCode { return nil }
        // Factory trigger is only issued synchronously for a newly created
        // ordinary Store factory result, before it becomes an owned draft.
        return options.preferredCode(accountCode: accountCode, bookCode: bookCode)
    }

    mutating func didAssignAutomatically(_ code: String) { automaticallyAssignedCode = code }
    mutating func didSelectCurrency() { userSelectedCurrency = true }
    mutating func resetAfterSuccessfulOrdinaryRepeat() {
        guard origin == .ordinaryFactory else { return }
        automaticallyAssignedCode = nil; userSelectedCurrency = false
    }

    static func applying(_ code: String, cachedRate: String,
                         assign: (String, String?) -> Void) -> String? {
        guard LedgerRecordCurrencyOptions.supportedCodes.contains(code) else { return "当前仅支持人民币、美元、港币和英镑。" }
        if code == "CNY" { assign(code, nil); return nil }
        guard LedgerCurrency.convert(0, rate: cachedRate) == 0 else {
            return "缺少有效的本机缓存汇率，已保留原草稿货币。"
        }
        assign(code, cachedRate)
        return nil
    }

    static func commit(expected: LedgerRecordCurrencyValues, proposed: LedgerRecordCurrencyValues,
                       sameScope: Bool, readCurrent: () -> LedgerRecordCurrencyValues,
                       write: (LedgerRecordCurrencyValues) -> Bool) -> String? {
        guard sameScope else { return "本机数据副本已变化，请关闭后重新打开货币设置。" }
        guard proposed.isValid else { return "请选择当前支持的货币和记账策略。" }
        guard readCurrent() == expected else { return "货币设置已在其他窗口变化，请重新选择。" }
        guard proposed != expected else { return nil }
        return write(proposed) ? nil : "货币设置未能保存，已保留原设置。"
    }
}

@MainActor final class LedgerRecordCurrencySessionState: ObservableObject {
    var session: LedgerRecordCurrencySession
    init(session: LedgerRecordCurrencySession) { self.session = session }
}
