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

public struct LedgerIOSTransferPreview: Equatable, Sendable {
    public let rateText: String
    public let summary: String
    public let isMissingRate: Bool

    public init(rateText: String, summary: String, isMissingRate: Bool) {
        self.rateText = rateText
        self.summary = summary
        self.isMissingRate = isMissingRate
    }
}

public struct LedgerIOSSplitBalanceSummary: Equatable, Sendable {
    public enum Status: Equatable, Sendable {
        case awaitingInput
        case autoBackfill(Int64)
        case balanced
        case remaining(Int64)
        case exceeded(Int64)
    }

    public let totalMinor: Int64?
    public let allocatedMinor: Int64
    public let status: Status

    public init(totalMinor: Int64?, allocatedMinor: Int64, status: Status) {
        self.totalMinor = totalMinor
        self.allocatedMinor = allocatedMinor
        self.status = status
    }

    public static func evaluate(totalText: String, lineAmountTexts: [String]) -> Self {
        let trimmedTotal = totalText.trimmingCharacters(in: .whitespacesAndNewlines)
        let totalMinor: Int64? = trimmedTotal.isEmpty
            ? nil
            : Money.parseMinorUnits(trimmedTotal).flatMap { $0 > 0 ? $0 : nil }

        var allocatedMinor: Int64 = 0
        for text in lineAmountTexts {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let value = Money.parseMinorUnits(trimmed), value > 0 else { continue }
            let next = allocatedMinor.addingReportingOverflow(value)
            allocatedMinor = next.overflow ? Int64.max : next.partialValue
        }

        let status: Status
        if let totalMinor {
            let (diff, overflow) = totalMinor.subtractingReportingOverflow(allocatedMinor)
            if overflow {
                status = .exceeded(Int64.max)
            } else if diff == 0 {
                status = .balanced
            } else if diff > 0 {
                status = .remaining(diff)
            } else {
                status = .exceeded(-diff)
            }
        } else {
            status = allocatedMinor > 0 ? .autoBackfill(allocatedMinor) : .awaitingInput
        }

        return Self(totalMinor: totalMinor, allocatedMinor: allocatedMinor, status: status)
    }

    public static func remainderForLine(at index: Int, totalText: String, lineAmountTexts: [String]) -> Int64? {
        guard index >= 0, index < lineAmountTexts.count else { return nil }
        let trimmedTotal = totalText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTotal.isEmpty, let totalMinor = Money.parseMinorUnits(trimmedTotal), totalMinor > 0 else {
            return nil
        }

        var otherSum: Int64 = 0
        for (idx, text) in lineAmountTexts.enumerated() where idx != index {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let value = Money.parseMinorUnits(trimmed), value > 0 else { continue }
            let next = otherSum.addingReportingOverflow(value)
            guard !next.overflow else { return nil }
            otherSum = next.partialValue
        }

        let remainder = totalMinor - otherSum
        return remainder > 0 ? remainder : nil
    }
}

public enum LedgerIOSQuickRecordPolicy {
    public static func usesInlineCategories(values: LedgerLocalPreferenceSnapshot.RecordValues) -> Bool {
        values.iosInlineCategories ?? true
    }

    public static func enabledForeignCurrencies(in values: LedgerLocalPreferenceSnapshot.RecordValues) -> [String] {
        guard let enabled = values.enabledCurrencyCodes else { return [] }
        let foreignSet = Set(LedgerRecordCurrencyOptions.foreignCodes).intersection(enabled)
        guard !foreignSet.isEmpty else { return [] }
        var result: [String] = []
        for code in (values.currencyListOrder ?? []) + LedgerRecordCurrencyOptions.foreignCodes {
            if foreignSet.contains(code), !result.contains(code) {
                result.append(code)
            }
        }
        return result
    }

    public static func showsCurrencyCapsule(values: LedgerLocalPreferenceSnapshot.RecordValues, currentCode: String) -> Bool {
        !enabledForeignCurrencies(in: values).isEmpty || currentCode != "CNY"
    }

    public static func selectableCurrencyCodes(values: LedgerLocalPreferenceSnapshot.RecordValues, currentCode: String) -> [String] {
        var codes = ["CNY"] + enabledForeignCurrencies(in: values)
        if currentCode != "CNY",
           LedgerRecordCurrencyOptions.foreignCodes.contains(currentCode),
           !codes.contains(currentCode) {
            codes.append(currentCode)
        }
        return codes
    }

    public static func transferPreview(
        fromCurrency: String,
        toCurrency: String,
        draftCurrencyCode: String?,
        draftExchangeRate: String?,
        draftTransferDestinationRate: String? = nil,
        draftTransferSourceRate: String? = nil,
        inputMinor: Int64?,
        cachedRate: (String) -> String,
        moneyDisplay: LedgerMoneyDisplayOptions
    ) -> LedgerIOSTransferPreview? {
        guard fromCurrency != toCurrency else { return nil }

        let trimmedDraftRate = draftExchangeRate?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .nilIfEmpty
        let trimmedTransferDestRate = draftTransferDestinationRate?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .nilIfEmpty
        let trimmedTransferSourceRate = draftTransferSourceRate?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .nilIfEmpty

        if fromCurrency != "CNY" && toCurrency == "CNY" {
            if (draftCurrencyCode ?? "CNY") == "CNY" {
                let sourceRate: String?
                if let explicit = trimmedTransferSourceRate, LedgerCurrency.convert(0, rate: explicit) == 0 {
                    sourceRate = explicit
                } else {
                    let base = cachedRate(fromCurrency).trimmingCharacters(in: .whitespacesAndNewlines)
                    sourceRate = (!base.isEmpty && LedgerCurrency.convert(0, rate: base) == 0)
                        ? LedgerCurrency.reciprocalRate(base) : nil
                }
                guard let sourceRate else {
                    return LedgerIOSTransferPreview(
                        rateText: "",
                        summary: "未设置 \(fromCurrency) 参考汇率 · 点此填写",
                        isMissingRate: true
                    )
                }
                let nativeSource = inputMinor.flatMap { LedgerCurrency.convert($0, rate: sourceRate) }
                let amountText = nativeSource.map { moneyDisplay.currency($0, code: fromCurrency) } ?? "—"
                return LedgerIOSTransferPreview(
                    rateText: sourceRate,
                    summary: "1 CNY = \(sourceRate) \(fromCurrency) · 预计扣款 \(amountText)",
                    isMissingRate: false
                )
            } else {
                let rate = trimmedDraftRate ?? cachedRate(fromCurrency).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !rate.isEmpty, LedgerCurrency.convert(0, rate: rate) == 0 else {
                    return LedgerIOSTransferPreview(
                        rateText: "",
                        summary: "未设置 \(fromCurrency) 汇率 · 点此填写",
                        isMissingRate: true
                    )
                }
                let converted = inputMinor.flatMap { LedgerCurrency.convert($0, rate: rate) }
                let amountText = converted.map { moneyDisplay.currency($0, code: "CNY") } ?? "—"
                return LedgerIOSTransferPreview(
                    rateText: rate,
                    summary: "1 \(fromCurrency) = \(rate) CNY · 预计到账 \(amountText)",
                    isMissingRate: false
                )
            }
        }

        if fromCurrency == "CNY" && toCurrency != "CNY" {
            let destRate: String?
            let customSummary: Bool
            if let explicit = trimmedTransferDestRate, LedgerCurrency.convert(0, rate: explicit) == 0 {
                destRate = explicit
                customSummary = true
            } else {
                let base = cachedRate(toCurrency).trimmingCharacters(in: .whitespacesAndNewlines)
                destRate = (!base.isEmpty && LedgerCurrency.convert(0, rate: base) == 0)
                    ? LedgerCurrency.reciprocalRate(base) : nil
                customSummary = false
            }
            guard let destRate else {
                return LedgerIOSTransferPreview(
                    rateText: "",
                    summary: "未设置 \(toCurrency) 参考汇率 · 点此填写",
                    isMissingRate: true
                )
            }
            let converted = inputMinor.flatMap { LedgerCurrency.convert($0, rate: destRate) }
            let amountText = converted.map { moneyDisplay.currency($0, code: toCurrency) } ?? "—"
            if customSummary {
                return LedgerIOSTransferPreview(
                    rateText: destRate,
                    summary: "1 CNY = \(destRate) \(toCurrency) · 预计到账 \(amountText)",
                    isMissingRate: false
                )
            }
            let base = cachedRate(toCurrency).trimmingCharacters(in: .whitespacesAndNewlines)
            return LedgerIOSTransferPreview(
                rateText: base,
                summary: "1 \(toCurrency) = \(base) CNY · 预计到账 \(amountText)",
                isMissingRate: false
            )
        }

        let cross: String?
        if let explicit = trimmedTransferDestRate, LedgerCurrency.convert(0, rate: explicit) == 0 {
            cross = explicit
        } else {
            let sourceBase = trimmedDraftRate ?? cachedRate(fromCurrency).trimmingCharacters(in: .whitespacesAndNewlines)
            let destBase = cachedRate(toCurrency).trimmingCharacters(in: .whitespacesAndNewlines)
            cross = LedgerCurrency.crossRate(sourceBaseRate: sourceBase, destinationBaseRate: destBase)
        }
        guard let cross else {
            return LedgerIOSTransferPreview(
                rateText: "",
                summary: "请补充 \(fromCurrency) / \(toCurrency) 汇率",
                isMissingRate: true
            )
        }
        let converted = inputMinor.flatMap { LedgerCurrency.convert($0, rate: cross) }
        let amountText = converted.map { moneyDisplay.currency($0, code: toCurrency) } ?? "—"
        return LedgerIOSTransferPreview(
            rateText: cross,
            summary: "1 \(fromCurrency) = \(cross) \(toCurrency) · 预计到账 \(amountText)",
            isMissingRate: false
        )
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
