import ApolloCostCore
import SwiftUI

func ledgerLocalized(_ locale: Locale, _ chinese: String, _ english: String) -> String {
    locale.language.languageCode?.identifier == "en" ? english : chinese
}

@MainActor
struct LedgerSettingsAccess {
    let store: LedgerStore
    let error: Binding<String?>
    var values: LedgerLocalPreferenceSnapshot.RecordValues { store.recordPreferencesSnapshot }

    @discardableResult
    func save(_ edit: (inout LedgerLocalPreferenceSnapshot.RecordValues) -> Void) -> Bool {
        let message = store.updateRecordPreferences(edit)
        error.wrappedValue = message
        return message == nil
    }

    func binding<Value>(_ key: WritableKeyPath<LedgerLocalPreferenceSnapshot.RecordValues, Value>) -> Binding<Value> {
        Binding(get: { values[keyPath: key] }, set: { value in save { $0[keyPath: key] = value } })
    }

    func binding<Value>(_ key: WritableKeyPath<LedgerLocalPreferenceSnapshot.RecordValues, Value?>,
                        default fallback: Value) -> Binding<Value> {
        Binding(get: { values[keyPath: key] ?? fallback }, set: { value in save { $0[keyPath: key] = value } })
    }
}

extension View {
    func ledgerSettingsError(_ error: Binding<String?>) -> some View {
        alert("设置", isPresented: Binding(get: { error.wrappedValue != nil },
                         set: { if !$0 { error.wrappedValue = nil } })) {
            Button("好", role: .cancel) { error.wrappedValue = nil }
        } message: {
            Text(error.wrappedValue ?? "")
        }
    }
}

enum LedgerRecordOption: String, CaseIterable, Identifiable {
    case account = "账户", tag = "标签", fee = "手续费", discount = "优惠", reimbursement = "报销", image = "图片"
    case marks = "账单标记"

    var id: Self { self }

    static var configurable: [Self] { allCases.filter { LedgerLocalPreferenceSnapshot.visibleOptionTitles.contains($0.rawValue) } }

    static func configured(_ saved: [String]) -> [Self] {
        var seen: Set<Self> = []
        return saved.compactMap(Self.init(rawValue:)).filter { $0 != .marks && seen.insert($0).inserted }
    }

    var symbol: String {
        switch self {
        case .account: "wallet.bifold"
        case .tag: "tag"
        case .fee: "plus.forwardslash.minus"
        case .discount: "percent"
        case .reimbursement: "arrow.uturn.backward.circle"
        case .image: "photo"
        case .marks: "flag"
        }
    }

    func title(locale: Locale) -> String {
        let english: String
        switch self {
        case .account: english = "Account"
        case .tag: english = "Tags"
        case .fee: english = "Fee"
        case .discount: english = "Discount"
        case .reimbursement: english = "Reimbursement"
        case .image: english = "Images"
        case .marks: english = "Transaction flags"
        }
        return ledgerLocalized(locale, rawValue, english)
    }
}

struct PersonalizationSettingsView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.locale) private var locale
    @State private var error: String?

    private var settings: LedgerSettingsAccess { .init(store: controller.store, error: $error) }

    var body: some View {
        LedgerForm {
            Section(label("金额显示", "Amounts")) {
                Picker(label("小数点最小位数", "Minimum decimal places"),
                       selection: settings.binding(\.minimumMoneyFractionDigits, default: 2)) {
                    ForEach(0...5, id: \.self) { Text(String($0)).monospacedDigit().tag($0) }
                }
                Toggle(label("显示千分位", "Use thousands separator"), isOn: settings.binding(\.groupsMoneyDigits, default: true))
                Toggle(label("显示正负号", "Show direction signs"), isOn: settings.binding(\.showsMoneyDirections, default: true))
                LabeledContent(label("预览", "Preview"), value: settings.values.moneyDisplay.amount(123_450, directionRequested: "+"))
                    .monospacedDigit()
            }
            Section(label("批量报销分摊", "Batch reimbursement allocation")) {
                let policy = settings.binding(\.batchReimbursementAllocationPolicy)
                Picker(label("分摊方式", "Method"), selection: policy.mode) {
                    Text(label("先进先出", "FIFO")).tag(BatchReimbursementAllocationMode.fifo)
                    Text(label("等比例", "Proportional")).tag(BatchReimbursementAllocationMode.proportional)
                }
                if policy.wrappedValue.mode == .fifo {
                    Picker(label("排序维度", "Sort by"), selection: policy.dimension) {
                        Text(label("时间", "Date")).tag(BatchReimbursementFIFODimension.date)
                        Text(label("待报金额", "Eligible amount")).tag(BatchReimbursementFIFODimension.eligibleAmount)
                    }
                    Picker(label("方向", "Order"), selection: policy.order) {
                        Text(label("正序", "Ascending")).tag(BatchReimbursementFIFOOrder.ascending)
                        Text(label("倒序", "Descending")).tag(BatchReimbursementFIFOOrder.descending)
                    }
                }
                Text(policy.wrappedValue.example).font(.footnote).monospacedDigit().foregroundStyle(.secondary)
            }
            Section(label("记账与复制", "Recording and duplication")) {
                Toggle(label("优先展示备注", "Show notes first"), isOn: settings.binding(\.prefersRemarks, default: false))
                Toggle(label("记住上一次记账属性", "Remember last transaction type"),
                       isOn: settings.binding(\.remembersLastRecordKind, default: false))
                Toggle(label("复制时使用当前时间", "Use current time for copies"),
                       isOn: settings.binding(\.usesCurrentTimeWhenCopying, default: true))
                LabeledContent(label("复制时使用当前位置", "Use current location for copies"), value: label("关闭", "Off"))
                Toggle(label("账单标记", "Transaction flags"), isOn: settings.binding(\.billMarksEnabled, default: true))
                Toggle(label("账单支出优惠", "Expense discounts"), isOn: settings.binding(\.expenseDiscountEnabled, default: true))
            }
            Section(label("选择样式", "Selection style")) {
                RecordTimeSettingsControls(settings: settings)
                Picker(label("分类选择样式", "Category selection"), selection: Binding(
                    get: { LedgerIOSQuickRecordPolicy.usesInlineCategories(values: settings.values) },
                    set: { value in settings.save { $0.iosInlineCategories = value; $0.inlineCategories = value } }
                )) {
                    Text(label("原地展开", "Inline")).tag(true)
                    Text(label("弹窗样式", "Sheet")).tag(false)
                }
                Toggle(label("隐藏一级分类", "Hide selectable parent categories"),
                       isOn: settings.binding(\.hidesParentCategoryChoice, default: false))
            }
            Section(label("账本首页", "Ledger home")) {
                Picker(label("摘要卡主指标", "Primary summary metric"), selection: Binding(
                    get: { LedgerHomeSummaryMetric(rawValue: settings.values.homeSummaryPrimaryMetric ?? "") ?? .expense },
                    set: { metric in settings.save { $0.homeSummaryPrimaryMetric = metric.rawValue } }
                )) {
                    ForEach(LedgerHomeSummaryMetric.allCases) { metric in
                        Text(label(metric.chineseTitle, metric.englishTitle)).tag(metric)
                    }
                }
                Toggle(label("显示日历热力图", "Show calendar heatmap"),
                       isOn: settings.binding(\.showsHomeCalendarHeatmap, default: true))
                Toggle(label("开启预算功能", "Enable budgets"),
                       isOn: settings.binding(\.budgetEnabled, default: true))
                Toggle(label("账本首页显示待报销", "Show pending reimbursements on home"),
                       isOn: settings.binding(\.showsHomePendingReimbursement, default: false))
                Toggle(label("显示退款入账", "Show refund receipts"),
                       isOn: settings.binding(\.showsRefundReceipts, default: true))
                Toggle(label("显示报销入账", "Show reimbursement receipts"),
                       isOn: settings.binding(\.showsReimbursementReceipts, default: true))
                Toggle(label("待报销统计全部日期", "Count pending reimbursements across all dates"),
                       isOn: settings.binding(\.pendingReimbursementAllDates, default: false))
            }
            Section(label("导航与选项条", "Navigation and options")) {
                NavigationLink(label("自定义底部导航栏", "Customize bottom dock")) { IOSDockCustomizationView() }
                Toggle(label("在导航中显示存钱", "Show savings in navigation"),
                       isOn: settings.binding(\.savingsEnabled, default: false))
                Picker(label("记账按钮样式", "Record button placement"),
                       selection: settings.binding(\.recordEntryInNavigation, default: false)) {
                    Text(label("浮动按钮", "Floating button")).tag(false)
                    Text(label("放置侧栏", "In navigation")).tag(true)
                }
                NavigationLink(label("底部导航排序", "Reorder bottom navigation")) { MainNavigationOrderEditor() }
                Picker(label("记账选项条", "Record options bar"), selection: settings.binding(\.recordOptionsStyle, default: 1)) {
                    Text(label("标准样式", "Standard")).tag(1)
                    Text(label("简洁样式", "Compact")).tag(0)
                }
                if settings.values.recordOptionsStyle != 0 {
                    NavigationLink(label("排序与显隐", "Reorder and show options")) { RecordOptionOrderEditor() }
                }
            }
            Section(label("记账模板", "Transaction templates")) {
                Toggle(label("启用模板快捷入口", "Show template shortcuts"),
                       isOn: settings.binding(\.templateShortcutsEnabled, default: true))
                Toggle(label("模板记账保存后返回首页", "Return to ledger after saving from a template"),
                       isOn: settings.binding(\.returnsHomeAfterTemplateEntry, default: true))
            }
            Section(label("搜索", "Search")) {
                Toggle(label("金额支持模糊搜索", "Fuzzy amount matching"), isOn: settings.binding(\.fuzzyAmountSearch, default: false))
                Toggle(label("保留搜索筛选条件", "Keep search filters"), isOn: settings.binding(\.retainsSearchFilter, default: false))
            }
        }
        .navigationTitle(label("个性化", "Personalization"))
        .navigationBarTitleDisplayMode(.inline)
        .ledgerSettingsError($error)
    }

    private func label(_ chinese: String, _ english: String) -> String { ledgerLocalized(locale, chinese, english) }
}

struct TimeSettingsView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.locale) private var locale
    @State private var error: String?

    var body: some View {
        LedgerForm {
            RecordTimeSettingsControls(settings: .init(store: controller.store, error: $error))
        }
        .navigationTitle(ledgerLocalized(locale, "时间设置", "Time settings"))
        .navigationBarTitleDisplayMode(.inline)
        .ledgerSettingsError($error)
    }
}

private struct RecordTimeSettingsControls: View {
    @Environment(\.locale) private var locale
    let settings: LedgerSettingsAccess

    var body: some View {
        Picker(ledgerLocalized(locale, "日期选择面板", "Date panel"), selection: Binding(
            get: { RecordDatePanelStyle(preferences: settings.values) },
            set: { style in settings.save { style.apply(to: &$0) } }
        )) {
            ForEach(RecordDatePanelStyle.allCases) { style in Text(style.title(locale: locale)).tag(style) }
        }
        Toggle(ledgerLocalized(locale, "24 小时制", "24-hour time"),
               isOn: settings.binding(\.uses24HourTime, default: true))
    }
}

struct IOSDockCustomizationView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.locale) private var locale
    @AppStorage(AssetPreferences.enabledKey) private var legacyAssetsEnabled = true
    @State private var error: String?

    private var settings: LedgerSettingsAccess { .init(store: controller.store, error: $error) }
    private var assetsEnabled: Bool { settings.values.assetsEnabled ?? legacyAssetsEnabled }

    var body: some View {
        let config = LedgerIOSDockConfiguration.resolve(values: settings.values, assetsEnabled: assetsEnabled)
        List {
            Section(ledgerLocalized(locale, "实时预览", "Live preview")) {
                dockPreview(config)
                    .listRowBackground(theme.background)
                    .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            }
            Section {
                ForEach(config.orderedItems) { item in
                    dockItemRow(item, config: config)
                }
                .onMove { indices, destination in
                    var proposed = config.orderedItems
                    proposed.move(fromOffsets: indices, toOffset: destination)
                    settings.save { $0.iosDockOrder = proposed.map(\.rawValue) }
                }
            } header: {
                Text(ledgerLocalized(locale, "模块显示与顺序", "Dock items and order"))
            } footer: {
                Text(ledgerLocalized(locale,
                    "默认展示「账本、统计、资产、我的」4 项。超过 5 项内嵌模块时将自动收拢至「更多」菜单。",
                    "Defaults to 4 modules: Ledger, Statistics, Assets, and Settings. More than 5 inline items collapse into More."))
            }
            if config.visibleItems.contains(.assistant) {
                Section(ledgerLocalized(locale, "AI 助手位置", "AI assistant placement")) {
                    Picker(ledgerLocalized(locale, "展示位置", "Placement"), selection: Binding(
                        get: { config.assistantPlacement },
                        set: { placement in settings.save { $0.iosDockAssistantPlacement = placement.rawValue } }
                    )) {
                        ForEach(LedgerIOSDockAssistantPlacement.allCases) { placement in
                            Text(ledgerLocalized(locale, placement.chineseTitle, placement.englishTitle)).tag(placement)
                        }
                    }
                }
                .listRowBackground(theme.card)
            }
            Section {
                Button(ledgerLocalized(locale, "恢复默认底栏", "Reset to default dock")) {
                    settings.save {
                        $0.iosDockOrder = nil
                        $0.iosDockVisibleItems = nil
                        $0.iosDockAssistantPlacement = nil
                        $0.savingsEnabled = false
                        $0.recordEntryInNavigation = false
                    }
                }
                .listRowBackground(theme.card)
            }
        }
        .environment(\.editMode, .constant(.active))
        .scrollContentBackground(.hidden)
        .background(theme.background)
        .navigationTitle(ledgerLocalized(locale, "自定义底部导航栏", "Customize bottom dock"))
        .navigationBarTitleDisplayMode(.inline)
        .ledgerSettingsError($error)
    }

    private func dockPreview(_ config: LedgerIOSDockConfiguration) -> some View {
        HStack(spacing: 10) {
            if config.showsLeadingAssistant {
                previewAssistantCircle
            }
            HStack(spacing: 4) {
                ForEach(config.primaryBarItems) { item in
                    previewItem(ledgerLocalized(locale, item.chineseTitle, item.englishTitle),
                                icon: item.systemImage,
                                selected: item == .book,
                                isAssistant: item == .assistant)
                }
                if !config.overflowBarItems.isEmpty {
                    previewItem(ledgerLocalized(locale, "更多", "More"),
                                icon: "ellipsis",
                                selected: false,
                                isAssistant: false)
                }
            }
            .padding(4)
            .frame(height: 54)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(theme.hairline))
            if config.showsTrailingAssistant {
                previewAssistantCircle
            }
        }
        .padding(.horizontal, 12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ledgerLocalized(locale, "底栏实时预览", "Bottom dock preview"))
    }

    private var previewAssistantCircle: some View {
        Text("✦")
            .font(.system(size: 22))
            .frame(width: 54, height: 54)
            .foregroundStyle(theme.accentText)
            .background(theme.accent.opacity(0.15), in: Circle())
            .overlay(Circle().strokeBorder(theme.hairline))
    }

    private func previewItem(_ title: String, icon: String, selected: Bool, isAssistant: Bool) -> some View {
        VStack(spacing: 2) {
            if isAssistant {
                Text("✦").font(.system(size: 14, weight: .semibold)).frame(height: 18)
            } else {
                Image(systemName: icon).font(.system(size: 14, weight: .medium)).frame(height: 18)
            }
            Text(title).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(selected ? theme.accentText : theme.muted)
        .background(selected ? theme.accent.opacity(theme.dark ? 0.20 : 0.13) : .clear, in: Capsule())
    }

    @ViewBuilder
    private func dockItemRow(_ item: LedgerIOSDockItem, config: LedgerIOSDockConfiguration) -> some View {
        let title = ledgerLocalized(locale, item.chineseTitle, item.englishTitle)
        HStack(spacing: 10) {
            if item == .assistant {
                Text("✦")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(theme.accentText)
                    .frame(width: 24)
            } else {
                Image(systemName: item.systemImage)
                    .foregroundStyle(theme.accentText)
                    .frame(width: 24)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title).font(.body)
                    if item.isRequired {
                        Text(ledgerLocalized(locale, "必显", "Required"))
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .foregroundStyle(theme.accentText)
                            .background(theme.soft, in: Capsule())
                    }
                }
                if item == .asset && !assetsEnabled {
                    Text(ledgerLocalized(locale, "请先在「资产设置」中开启资产功能", "Enable assets in Asset settings first"))
                        .font(.caption2)
                        .foregroundStyle(theme.muted)
                }
            }
            Spacer()
            Toggle(title, isOn: visibilityBinding(for: item, config: config))
                .labelsHidden()
                .disabled(item.isRequired || (item == .asset && !assetsEnabled))
        }
        .listRowBackground(theme.card)
    }

    private func visibilityBinding(for item: LedgerIOSDockItem, config: LedgerIOSDockConfiguration) -> Binding<Bool> {
        Binding(
            get: { config.visibleItems.contains(item) },
            set: { enabled in
                guard !item.isRequired else { return }
                var next = config.visibleItems
                if enabled {
                    next.insert(item)
                } else {
                    next.remove(item)
                }
                next.formUnion([.book, .settings])
                let ordered = config.orderedItems.filter { next.contains($0) }.map(\.rawValue)
                settings.save {
                    $0.iosDockVisibleItems = ordered
                    if item == .saving { $0.savingsEnabled = enabled }
                    if item == .add { $0.recordEntryInNavigation = enabled }
                }
            }
        )
    }
}

private struct MainNavigationOrderEditor: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.locale) private var locale
    @State private var error: String?

    var body: some View {
        let settings = LedgerSettingsAccess(store: controller.store, error: $error)
        let order = LedgerMainNavigationOrder.normalized(settings.values.mainNavigationOrder)
        List {
            Section {
                ForEach(order) { role in
                    Label(roleTitle(role), systemImage: symbol(role)).listRowBackground(theme.card)
                }
                .onMove { indices, destination in
                    var proposed = order
                    proposed.move(fromOffsets: indices, toOffset: destination)
                    commit(settings, expected: order, proposed: proposed)
                }
            } footer: {
                Text(ledgerLocalized(locale,
                    "已开启的角色按此顺序排列。前三个显示在底栏，其余可从「更多」打开。",
                    "Enabled roles follow this order. The first three appear in the dock. Open More for the rest."))
            }
            Section {
                Button(ledgerLocalized(locale, "恢复默认顺序", "Reset order")) {
                    commit(settings, expected: order, proposed: LedgerMainNavigationOrder.localCompatibilityOrder)
                }.listRowBackground(theme.card)
            }
        }
        .environment(\.editMode, .constant(.active))
        .scrollContentBackground(.hidden)
        .background(theme.background)
        .navigationTitle(ledgerLocalized(locale, "底部导航排序", "Reorder bottom navigation"))
        .navigationBarTitleDisplayMode(.inline)
        .ledgerSettingsError($error)
    }

    private func commit(_ settings: LedgerSettingsAccess, expected: [LedgerMainNavigationRole], proposed: [LedgerMainNavigationRole]) {
        let result = LedgerMainNavigationOrder.commit(expected: expected, proposed: proposed, sameScope: true,
            readCurrent: { settings.values.mainNavigationOrder }, write: { ids in
                settings.save { $0.mainNavigationOrder = ids }
            })
        if let message = result.errorMessage, error == nil { error = message }
    }

    private func roleTitle(_ role: LedgerMainNavigationRole) -> String {
        let english: String
        switch role {
        case .book: english = "Ledger"
        case .trend: english = "Statistics"
        case .asset: english = "Assets"
        case .saving: english = "Savings"
        case .add: english = "Record"
        }
        return ledgerLocalized(locale, role.title, english)
    }

    private func symbol(_ role: LedgerMainNavigationRole) -> String {
        switch role {
        case .book: "book.closed"
        case .trend: "chart.bar.xaxis"
        case .asset: "wallet.bifold"
        case .saving: "yensign.circle"
        case .add: "plus.circle"
        }
    }
}

private struct RecordOptionOrderEditor: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.locale) private var locale
    @State private var error: String?

    var body: some View {
        let settings = LedgerSettingsAccess(store: controller.store, error: $error)
        let visible = LedgerRecordOption.configured(settings.values.visibleOptions)
        let hidden = LedgerRecordOption.configurable.filter { !visible.contains($0) }
        List {
            Section(ledgerLocalized(locale, "显示", "Visible")) {
                ForEach(visible) { option in
                    optionToggle(option, settings: settings)
                }
                .onMove { indices, destination in
                    guard LedgerRecordOption.configured(settings.values.visibleOptions) == visible else {
                        error = "选项顺序已更新，请重试。"
                        return
                    }
                    var moved = visible
                    moved.move(fromOffsets: indices, toOffset: destination)
                    settings.save { $0.visibleOptions = moved.map(\.rawValue) }
                }
            }
            if !hidden.isEmpty {
                Section(ledgerLocalized(locale, "隐藏", "Hidden")) {
                    ForEach(hidden) { optionToggle($0, settings: settings) }
                }
            }
        }
        .environment(\.editMode, .constant(.active))
        .scrollContentBackground(.hidden)
        .background(theme.background)
        .navigationTitle(ledgerLocalized(locale, "记账选项排序", "Reorder record options"))
        .navigationBarTitleDisplayMode(.inline)
        .ledgerSettingsError($error)
    }

    private func optionToggle(_ option: LedgerRecordOption, settings: LedgerSettingsAccess) -> some View {
        Toggle(isOn: Binding(get: { settings.values.visibleOptions.contains(option.rawValue) }, set: { enabled in
            settings.save {
                $0.visibleOptions.removeAll { $0 == option.rawValue }
                if enabled { $0.visibleOptions.append(option.rawValue) }
            }
        })) {
            Label(option.title(locale: locale), systemImage: option.symbol)
        }.listRowBackground(theme.card)
    }
}

@MainActor
func ledgerRecordAccountChoices(store: LedgerStore, bookID: UUID?, selectedID: UUID? = nil, includesHidden: Bool) -> [LedgerAccount] {
    let ordered = store.recordAccounts(in: bookID, selectedID: selectedID)
    guard includesHidden else { return ordered.filter { !$0.isHidden || $0.id == selectedID } }
    guard bookID == store.activeBookID else { return ordered }
    let seen = Set(ordered.map(\.id))
    let additional = store.selectableAccounts(for: selectedID, includesHidden: true).filter { !seen.contains($0.id) }
    return ordered + additional
}

struct AssetSettingsView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.locale) private var locale
    @AppStorage(AssetPreferences.enabledKey) private var legacyEnabled = true
    @AppStorage(AssetPreferences.cutoffKey) private var legacyCutoff = true
    @AppStorage(AssetPreferences.ownerKey) private var legacyOwner = false
    @AppStorage(AssetPreferences.borrowedKey) private var legacyBorrowed = true
    @AppStorage(AssetPreferences.lentKey) private var legacyLent = true
    @State private var error: String?

    private var settings: LedgerSettingsAccess { .init(store: controller.store, error: $error) }

    var body: some View {
        LedgerForm {
            Section {
                Toggle(label("开启资产", "Enable assets"), isOn: mirrored(\.assetsEnabled, fallback: legacyEnabled))
                Toggle(label("漏选账户提醒", "Remind me to choose an account"), isOn: settings.binding(\.remindsAccount))
            }
            Section(label("记账账户", "Recording accounts")) {
                if let book = controller.store.activeBook {
                    preferredAccount(label("优先支出账户", "Preferred expense account"), key: \.expenseAccounts, bookID: book.id)
                    preferredAccount(label("优先收入账户", "Preferred income account"), key: \.incomeAccounts, bookID: book.id)
                } else {
                    Text(label("请选择账本以设置优先账户。", "Select a ledger to set preferred accounts."))
                }
                Toggle(label("根据分类推荐账户", "Recommend by category"), isOn: settings.binding(\.recommendsCategoryAccount))
                Toggle(label("根据上次选择推荐", "Recommend last used account"), isOn: settings.binding(\.recommendsLastAccount))
                Toggle(label("记账时可选隐藏账户", "Allow hidden accounts when recording"), isOn: settings.binding(\.allowsHiddenAccounts))
            }
            Section(label("资产与账单显示", "Assets and transactions")) {
                Toggle(label("金额仅统计至今日", "Only count transactions through today"),
                       isOn: mirrored(\.assetsOnlyThroughToday, fallback: legacyCutoff))
                Toggle(label("显示隐藏账户及账单", "Show hidden accounts and transactions"), isOn: Binding(
                    get: { controller.store.showsHiddenAccountsAndBills },
                    set: { value in
                        controller.store.setShowsHiddenAccountsAndBills(value)
                        if controller.store.showsHiddenAccountsAndBills != value {
                            error = controller.store.preferences.lastErrorMessage ?? "设置保存失败。"
                        }
                    }
                ))
                Toggle(label("显示本期信用卡账单", "Show current credit card bill"),
                       isOn: settings.binding(\.showsCurrentCreditBill, default: true))
                Toggle(label("显示借款入口", "Show borrowing shortcuts"),
                       isOn: mirrored(\.showsBorrowShortcuts, fallback: legacyBorrowed || legacyLent))
                Toggle(label("允许账户选择归属账本", "Allow account ownership by ledger"),
                       isOn: mirrored(\.assetOwnerBookEnabled, fallback: legacyOwner))
            }
        }
        .navigationTitle(label("资产设置", "Asset settings"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { Self.syncLegacyDefaults(settings.values) }
        .ledgerSettingsError($error)
    }

    private func preferredAccount(_ title: String, key: WritableKeyPath<LedgerLocalPreferenceSnapshot.RecordValues, [String: String]>,
                                  bookID: UUID) -> some View {
        let store = controller.store
        let bookKey = bookID.uuidString
        let selected = settings.values[keyPath: key][bookKey].flatMap(UUID.init(uuidString:))
        let accounts = ledgerRecordAccountChoices(store: store, bookID: bookID, includesHidden: settings.values.allowsHiddenAccounts)
        return Picker(title, selection: Binding(
            get: { settings.values[keyPath: key][bookKey].flatMap(UUID.init(uuidString:)) },
            set: { id in
                guard store.activeBookID == bookID else { return }
                if let id {
                    let current = ledgerRecordAccountChoices(store: store, bookID: bookID,
                                                             includesHidden: settings.values.allowsHiddenAccounts)
                    guard current.contains(where: { $0.id == id }) else { return }
                }
                settings.save { $0[keyPath: key][bookKey] = id?.uuidString }
            }
        )) {
            Text(label("未设置", "None")).tag(nil as UUID?)
            if let selected, !accounts.contains(where: { $0.id == selected }) {
                Text(label("当前账户不可用", "Current account unavailable")).tag(Optional(selected))
            }
            ForEach(accounts) { account in
                Text(account.name + " · " + account.currencyCode).tag(Optional(account.id))
            }
        }
    }

    private func mirrored(_ key: WritableKeyPath<LedgerLocalPreferenceSnapshot.RecordValues, Bool?>, fallback: Bool) -> Binding<Bool> {
        Binding(get: { settings.values[keyPath: key] ?? fallback }, set: { value in
            if settings.save({ $0[keyPath: key] = value }) { Self.syncLegacyDefaults(settings.values) }
        })
    }

    /// Existing asset screens read these AppStorage values. The ledger snapshot
    /// carries the same choices across backup and restore.
    static func syncLegacyDefaults(_ values: LedgerLocalPreferenceSnapshot.RecordValues) {
        let defaults = UserDefaults.standard
        let mirrors = [
            (AssetPreferences.enabledKey, values.assetsEnabled),
            (AssetPreferences.cutoffKey, values.assetsOnlyThroughToday),
            (AssetPreferences.ownerKey, values.assetOwnerBookEnabled),
            (AssetPreferences.borrowedKey, values.showsBorrowShortcuts.map { $0 && (values.showBorrowedInAssets ?? true) } ?? values.showBorrowedInAssets),
            (AssetPreferences.lentKey, values.showsBorrowShortcuts.map { $0 && (values.showLentInAssets ?? true) } ?? values.showLentInAssets),
        ]
        for (key, value) in mirrors {
            if let value, defaults.object(forKey: key) as? Bool != value { defaults.set(value, forKey: key) }
        }
    }

    private func label(_ chinese: String, _ english: String) -> String { ledgerLocalized(locale, chinese, english) }
}

struct BillImageSettingsView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.locale) private var locale
    @State private var error: String?

    var body: some View {
        let settings = LedgerSettingsAccess(store: controller.store, error: $error)
        LedgerForm {
            Section {
                Toggle(ledgerLocalized(locale, "允许添加账单图片", "Allow transaction attachments"),
                       isOn: settings.binding(\.billImagesEnabled, default: true))
                Picker(ledgerLocalized(locale, "图片清晰度", "Image quality"),
                       selection: Binding(get: { LedgerImageQuality.normalized(settings.values.billImageQuality) },
                                          set: { quality in settings.save { $0.billImageQuality = quality.rawValue } })) {
                    ForEach(LedgerImageQuality.allCases, id: \.rawValue) { quality in
                        Text(qualityTitle(quality) + " · \(quality.maximumPixelSize) px").tag(quality)
                    }
                }
                Toggle(ledgerLocalized(locale, "账单列表显示缩略图", "Show thumbnails in transaction list"),
                       isOn: settings.binding(\.showsBillImages, default: false))
            } footer: {
                Text(ledgerLocalized(locale, "清晰度只影响新添加的图片，像素值为图片最长边上限。",
                                     "Quality applies to new attachments. The pixel limit is for the longest side."))
            }
        }
        .navigationTitle(ledgerLocalized(locale, "账单图片", "Transaction images"))
        .navigationBarTitleDisplayMode(.inline)
        .ledgerSettingsError($error)
    }

    private func qualityTitle(_ quality: LedgerImageQuality) -> String {
        switch quality {
        case .low: ledgerLocalized(locale, quality.rawValue, "Low")
        case .standard: ledgerLocalized(locale, quality.rawValue, "Standard")
        case .clear: ledgerLocalized(locale, quality.rawValue, "High")
        }
    }
}

struct EfficiencySettingsView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.locale) private var locale
    @State private var error: String?
    private let defaultMinute = 20 * 60

    var body: some View {
        let settings = LedgerSettingsAccess(store: controller.store, error: $error)
        LedgerForm {
            Section {
                Toggle(label("秒开模式", "Open directly to recording"),
                       isOn: settings.binding(\.launchIntoEntry, default: false))
                if settings.values.launchIntoEntry == true {
                    Picker(label("打开记账的时机", "When to open recording"),
                           selection: settings.binding(\.quickEntryMode, default: .launchOnly)) {
                        Text(label("仅启动时", "On launch")).tag(LedgerLocalPreferenceSnapshot.QuickEntryMode.launchOnly)
                        Text(label("每次进入前台", "On foreground")).tag(LedgerLocalPreferenceSnapshot.QuickEntryMode.foreground)
                    }
                }
            }
            Section {
                Toggle(label("每日记账提醒", "Daily recording reminder"), isOn: Binding(
                    get: { settings.values.dailyReminderMinute != nil },
                    set: { enabled in settings.save { $0.dailyReminderMinute = enabled ? defaultMinute : nil } }
                ))
                if settings.values.dailyReminderMinute != nil {
                    DatePicker(label("提醒时间", "Reminder time"), selection: reminderTime(settings), displayedComponents: .hourAndMinute)
                    Toggle(label("当天记账后不再提醒", "Skip after recording that day"),
                           isOn: settings.binding(\.skipsDailyReminderAfterEntry, default: false))
                }
            } footer: {
                Text(label("到设定时间后，提醒会在应用内的账本首页显示。", "After the chosen time, the reminder appears on the ledger screen in the app."))
            }
        }
        .navigationTitle(label("效率", "Efficiency"))
        .navigationBarTitleDisplayMode(.inline)
        .ledgerSettingsError($error)
    }

    private func reminderTime(_ settings: LedgerSettingsAccess) -> Binding<Date> {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        return Binding {
            let minute = settings.values.dailyReminderMinute ?? defaultMinute
            return calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: today) ?? today
        } set: { value in
            let parts = calendar.dateComponents([.hour, .minute], from: value)
            guard let hour = parts.hour, let minute = parts.minute else { return }
            settings.save {
                $0.dailyReminderMinute = hour * 60 + minute
                $0.dailyReminderDismissedDay = nil
            }
        }
    }

    private func label(_ chinese: String, _ english: String) -> String { ledgerLocalized(locale, chinese, english) }
}

struct LedgerDailyReminderBanner: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.locale) private var locale
    @State private var error: String?

    var body: some View {
        let settings = LedgerSettingsAccess(store: controller.store, error: $error)
        if let minute = settings.values.dailyReminderMinute, controller.store.activeBookID != nil {
            TimelineView(.everyMinute) { context in
                let skip = settings.values.skipsDailyReminderAfterEntry == true
                let dates = skip ? controller.store.entries.filter { [.expense, .income, .transfer].contains($0.kind) }.map(\.accountingDate) : []
                if LedgerForegroundReminder.isDue(minute: minute, dismissedDay: settings.values.dailyReminderDismissedDay,
                                                   skipAfterEntry: skip, entryDates: dates, now: context.date) {
                    HStack {
                        Label(ledgerLocalized(locale, "今天记一笔", "Record a transaction today"), systemImage: "bell")
                        Spacer()
                        Button(ledgerLocalized(locale, "今天不再提醒", "Dismiss for today")) {
                            settings.save { $0.dailyReminderDismissedDay = LedgerForegroundReminder.dayKey(at: Date()) }
                        }
                    }
                    .font(.subheadline)
                    .padding(12)
                    .background(theme.soft, in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .ledgerSettingsError($error)
        }
    }
}

struct LanguageSettingsView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    @State private var error: String?

    var body: some View {
        let settings = LedgerSettingsAccess(store: controller.store, error: $error)
        let selected = LedgerInterfaceLanguage(preference: settings.values.interfaceLanguage)
        let language = selected.resolved(preferredLanguages: Locale.preferredLanguages)
        let locale = Locale(identifier: language.rawValue)
        LedgerForm {
            Section {
                ForEach(LedgerInterfaceLanguage.allCases, id: \.self) { option in
                    Button {
                        settings.save { $0.interfaceLanguage = option.rawValue }
                    } label: {
                        HStack {
                            Text(option == .system ? ledgerLocalized(locale, option.title, "System") : option.title)
                            Spacer()
                            if option == selected {
                                Image(systemName: "checkmark").foregroundStyle(theme.accentText)
                            }
                        }.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(option == selected ? .isSelected : [])
                }
            }
        }
        .navigationTitle(ledgerLocalized(locale, "语言", "Language"))
        .navigationBarTitleDisplayMode(.inline)
        .ledgerSettingsError($error)
    }
}

struct RefundSettingsView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.locale) private var locale
    @State private var error: String?

    var body: some View {
        let settings = LedgerSettingsAccess(store: controller.store, error: $error)
        LedgerForm {
            Section(label("退款", "Refunds")) {
                Toggle(label("开启退款", "Enable refunds"), isOn: settings.binding(\.refundsEnabled, default: true))
                Toggle(label("显示退款入账", "Show refund receipts"), isOn: settings.binding(\.showsRefundReceipts, default: true))
            }
            Section(label("报销", "Reimbursements")) {
                Toggle(label("开启报销", "Enable reimbursements"), isOn: settings.binding(\.reimbursementEnabled, default: true))
                Toggle(label("显示报销入账", "Show reimbursement receipts"), isOn: settings.binding(\.showsReimbursementReceipts, default: true))
                Toggle(label("待报销统计全部日期", "Count pending reimbursements across all dates"),
                       isOn: settings.binding(\.pendingReimbursementAllDates, default: false))
                Toggle(label("账本首页显示待报销", "Show pending reimbursements on home"),
                       isOn: settings.binding(\.showsHomePendingReimbursement, default: false))
            }
        }
        .navigationTitle(label("退款与报销", "Refunds and reimbursements"))
        .navigationBarTitleDisplayMode(.inline)
        .ledgerSettingsError($error)
    }

    private func label(_ chinese: String, _ english: String) -> String { ledgerLocalized(locale, chinese, english) }
}
