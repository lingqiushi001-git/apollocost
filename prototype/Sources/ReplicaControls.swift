import SwiftUI
import AppKit
import Combine

struct QuickEntryWindowAnchor: NSViewRepresentable {
    let capture: (NSView) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        capture(view)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        capture(view)
    }
}

enum ReplicaPreviewClock {
    static var isIsolatedPreview: Bool {
        LedgerPortablePreview.isEnabled ||
        ["local.apollo.apollocost.stage1", "local.apollo.apollocost.stage2", "local.apollo.apollocost.frontend-review20261116"]
            .contains(Bundle.main.bundleIdentifier ?? "")
    }
    static var referenceDate: Date? {
        guard isIsolatedPreview,
              let value = Bundle.main.object(forInfoDictionaryKey: "ApolloCostPreviewDate") as? String else { return nil }
        return ISO8601DateFormatter().date(from: value)
    }
    static var now: Date { referenceDate ?? Date() }
    static func isToday(_ date: Date) -> Bool { Calendar.current.isDate(date, inSameDayAs: now) }
}

struct ReplicaBookIcon: View {
    let symbol: String
    let size: CGFloat
    var body: some View {
        Group {
            if symbol == "lightbulb" || symbol == "lightbulb.max" { ReplicaIcon(name: "icon_58", size: size) }
            else if ReplicaAssets.image(symbol) != nil { ReplicaIcon(name: symbol, size: size, template: !symbol.hasPrefix("emoji_") && !symbol.hasPrefix("color_")) }
            else { Image(systemName: symbol).font(.system(size: size)) }
        }
    }
}

@MainActor private final class ReplicaBookPanelState: ObservableObject {
    @Published var error: String?
}

struct ReplicaBookPanel: View {
    @Environment(\.ledgerInterfaceText) private var interface
    @Environment(\.colorScheme) private var colorScheme
    let books: [LedgerBook]
    var title: String = "我的账本"
    var maximumVisibleRows: Int = 5
    var screenshotStyle = false
    let close: () -> Void
    let select: (UUID) -> String?
    @StateObject private var state = ReplicaBookPanelState()
    private var visibleBooks: [LedgerBook] { books.filter { !$0.isArchived }.sorted { $0.sortOrder < $1.sortOrder } }
    private var panelBackground: Color {
        guard colorScheme == .dark else { return Color(nsColor: .textBackgroundColor) }
        return screenshotStyle ? Color(white: 0.12) : Color(.sRGB, white: 28.0 / 255, opacity: 1)
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: close) { ReplicaIcon(name: "filter_record_close", size: screenshotStyle ? 18 : 16).foregroundStyle(Color.primary.opacity(screenshotStyle ? 0.75 : 1)) }.frame(width: 28, alignment: .leading).offset(y: screenshotStyle ? 4.5 : 0).accessibilityLabel(interface.format("关闭%@", interface[title]))
                Spacer(); Text(interface[title]).font(.system(size: screenshotStyle ? 14 : 13, weight: .semibold)).offset(y: screenshotStyle ? 3.5 : 0); Spacer(); Color.clear.frame(width: 28)
            }.buttonStyle(.plain).padding(.horizontal, 16).frame(height: 39)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(visibleBooks) { book in
                        bookRow(book)
                        if book.id != visibleBooks.last?.id { Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 0.5).padding(.leading, 15) }
                    }
                }
            }.frame(height: CGFloat(min(maximumVisibleRows, visibleBooks.count)) * 50)
            if let error = state.error { Text(interface[error]).font(.system(size: 11)).foregroundStyle(.red).padding(12) }
        }
        .padding(.bottom, screenshotStyle ? 4 : 5)
        .frame(width: 385)
        .background(panelBackground, in: RoundedRectangle(cornerRadius: 20))
        .background { ReplicaModalEscapeGuard(active: true, cancel: close) }
        .onExitCommand(perform: close)
    }
    private func bookRow(_ book: LedgerBook) -> some View {
        Button { state.error = select(book.id) } label: {
            HStack(spacing: 8) {
                ReplicaBookIcon(symbol: book.symbolName, size: book.symbolName.hasPrefix("emoji_") || book.symbolName.hasPrefix("color_") ? 23.76 : 18).foregroundStyle(.white).frame(width: 27, height: 27).background(bookColor(book.colorHex), in: Circle())
                Text(book.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(.primary)
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: screenshotStyle ? 12 : 10)).foregroundStyle(Color.primary.opacity(colorScheme == .dark ? 0.35 : 0.15))
            }.padding(.leading, 15).padding(.trailing, screenshotStyle ? 11.5 : 15).frame(height: 49.5).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(interface.format("选择账本%@", book.name))
    }
    private func bookColor(_ value: String) -> Color {
        let n = UInt64(value.trimmingCharacters(in: CharacterSet.alphanumerics.inverted), radix: 16) ?? 0xFFCC46
        return Color(red: Double((n >> 16) & 255)/255, green: Double((n >> 8) & 255)/255, blue: Double(n & 255)/255)
    }
}

enum ReplicaAssets {
    // Mapped by visual comparison with the isolated reference form, not category IDs.
    // Exact names from the shipped first-book preset, including child categories.
    static let categoryNames: [String: String] = [
        "退款收入": "退款",
        "餐饮": "餐饮",
        "三餐": "food_17",
        "零食": "food_14",
        "水果": "icon_26",
        "蔬菜": "food_7",
        "购物": "shop_3",
        "服饰": "icon_146",
        "日用": "icon_45",
        "数码": "digital_6",
        "美妆": "icon_46",
        "护肤": "护肤",
        "应用软件": "digital_1",
        "住房": "住房",
        "房租": "finance_3",
        "维修": "维修",
        "水电费": "daily_5",
        "交通": "icon_83",
        "公交": "icon_151",
        "地铁": "icon_86",
        "火车": "icon_84",
        "飞机": "travel_4",
        "打车": "icon_83",
        "娱乐": "icon_115",
        "医疗": "health_7",
        "门诊": "health_9",
        "住院": "icon_112",
        "疫苗": "icon_113",
        "体检": "health_3",
        "保险": "health_12",
        "通讯": "通讯",
        "汽车": "icon_80",
        "学习": "icon_76",
        "书籍": "书籍",
        "教育": "教育",
        "办公": "icon_71",
        "运动": "icon_98",
        "社交": "社交",
        "人情": "icon_127",
        "家人": "家人",
        "礼金": "礼金",
        "礼物": "礼物",
        "捐赠": "捐赠",
        "育儿": "icon_124",
        "宠物": "icon_144",
        "旅行": "icon_96",
        "度假": "度假",
        "烟酒": "icon_35",
        "彩票": "彩票",
        "工资": "工资",
        "奖金": "奖金",
        "加班": "digital_12",
        "福利": "福利",
        "公积金": "finance_3",
        "红包": "红包",
        "兼职": "兼职",
        "副业": "work_12",
        "退税": "退款",
        "投资": "投资",
        "意外收入": "icon_12",
        "其他": "icon_2",
    ]
    static func image(_ name: String) -> NSImage? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "ReferenceIcons") else { return nil }
        return NSImage(contentsOf: url)
    }
    static func categoryIcon(_ category: LedgerCategory) -> String {
        if image(category.symbolName) != nil { return category.symbolName }
        // Renaming an old category must preserve its legacy restaurant symbol.
        if category.symbolName == "fork.knife" { return "餐饮" }
        return categoryNames[category.name] ?? "icon_58"
    }
}

struct ReplicaFlatButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label.opacity(configuration.isPressed ? 0.72 : 1) }
}

struct ReplicaSaveDisc: View {
    @Environment(\.isEnabled) private var isEnabled
    let label: String
    var tint: Color? = nil
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Circle().fill(tint ?? Color(red: 0, green: 0.75, blue: 0.95)).overlay {
                Path { path in
                    path.move(to: CGPoint(x: 10.5, y: 18));path.addLine(to: CGPoint(x: 15, y: 22.5));path.addLine(to: CGPoint(x: 23, y: 10.5))
                }.stroke(Color.black, style: StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round))
            }.frame(width: 34, height: 34).opacity(isEnabled ? 1 : 0.4).contentShape(Circle())
        }.buttonStyle(.plain).accessibilityLabel(label)
    }
}

struct ReplicaNativePopup: NSViewRepresentable {
    let label: String
    let choices: [(String, () -> Void)]
    var selectedIndex: Int? = nil
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: true)
        button.isBordered = false
        (button.cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow
        button.target = context.coordinator
        button.action = #selector(Coordinator.choose(_:))
        button.setAccessibilityLabel(label)
        return button
    }
    func updateNSView(_ button: NSPopUpButton, context: Context) {
        button.setAccessibilityLabel(label)
        context.coordinator.actions = choices.map { $0.1 }
        button.removeAllItems()
        button.addItem(withTitle: "")
        button.item(at: 0)?.isHidden = true
        for (index, choice) in choices.enumerated() { button.addItem(withTitle: choice.0);button.lastItem?.tag = index;button.lastItem?.state = selectedIndex == index ? .on : .off }
        button.selectItem(at: 0)
    }
    final class Coordinator: NSObject {
        var actions: [() -> Void] = []
        @objc func choose(_ sender: NSPopUpButton) { guard let item = sender.selectedItem, actions.indices.contains(item.tag) else { return };actions[item.tag]() }
    }
}

struct ReplicaIcon: View {
    @Environment(\.colorScheme) private var colorScheme
    var name: String
    var size: CGFloat = 20
    var template = true
    var body: some View {
        Group {
            if let image = (colorScheme == .dark ? ReplicaAssets.image(name + "__dark") : nil) ?? ReplicaAssets.image(name) {
                Image(nsImage: image).resizable().renderingMode(template ? .template : .original).scaledToFit()
            } else {
                Image(systemName: "square.dashed").resizable().scaledToFit()
            }
        }.frame(width: size, height: size)
    }
}

@MainActor private final class ReplicaInputPanelState: ObservableObject {
    @Published var text: String
    @Published var error: String?
    init(text: String = "") { self.text = text }
}

struct ReplicaAccountPanel: View {
    @Environment(\.ledgerInterfaceText) private var interface
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var store: LedgerStore
    let selectedID: UUID?
    var includesHidden = false
    var excludesLoans = false
    var loanStyle = false
    var claimStyle = false
    var groupStyle = false
    var screenshotStyle = false
    var panelHeight: CGFloat = 443
    var accountsOverride: [LedgerAccount]? = nil
    var balanceOverride: ((UUID) -> Int64)? = nil
    let close: () -> Void
    let add: () -> Void
    let select: (UUID?) -> String?
    @StateObject private var state = ReplicaInputPanelState()
    @FocusState private var searchFocused: Bool
    private var matchingAccounts: [LedgerAccount] {
        (accountsOverride ?? (includesHidden
            ? store.accounts.filter { !$0.isArchived && ($0.selectableForRecords != false || $0.id == selectedID) }.sorted { $0.sortOrder < $1.sortOrder }
            : store.selectableAccounts(for: selectedID)))
            .filter { (!excludesLoans || $0.kind != .loan) && (state.text.isEmpty || $0.name.localizedCaseInsensitiveContains(state.text)) }
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: close) { ReplicaIcon(name: "filter_record_close", size: 20).foregroundStyle(screenshotStyle ? Color.primary.opacity(0.68) : claimStyle ? Color.secondary : Color.primary) }.accessibilityLabel(interface["关闭选择账户"]).frame(width: interface.usesEnglish ? 108 : (loanStyle ? 75 : 60), alignment: .leading)
                Spacer()
                Text(claimStyle ? interface["报销到账户"] : interface["选择账户"]).font(.system(size: 14, weight: .semibold))
                Spacer()
                if loanStyle {
                    Button(interface["不选择账户"]) { state.error = select(nil) }.foregroundStyle(.blue).font(.system(size: 14, weight: .semibold)).frame(width: interface.usesEnglish ? 108 : 75, alignment: .trailing)
                } else if groupStyle { Color.clear.frame(width: interface.usesEnglish ? 108 : 60) }
                else { Button(interface["添加账户"], action: add).foregroundStyle(.blue).font(.system(size: claimStyle || screenshotStyle ? 14 : 13, weight: .semibold)).frame(width: interface.usesEnglish ? 108 : 60, alignment: .trailing) }
            }.buttonStyle(.plain).padding(.horizontal, 16).frame(height: 46)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: claimStyle ? 13 : 14))
                TextField(interface["请输入账户名称"], text: $state.text).textFieldStyle(.plain).font(.system(size: 13)).focused($searchFocused)
            }.padding(.horizontal, screenshotStyle ? 9 : claimStyle ? 10 : 12).frame(height: 28).background(Color.primary.opacity(0.05), in: Capsule()).padding(.horizontal, 10).padding(.top, loanStyle || claimStyle || screenshotStyle ? 4.5 : 0).padding(.bottom, loanStyle || claimStyle || screenshotStyle ? 6.5 : 8)
            if let error = state.error { Text(interface[error]).font(.caption).foregroundStyle(.red).padding(.horizontal, 12) }
            ScrollView {
                VStack(spacing: 0) {
                    if state.text.isEmpty && !loanStyle && !groupStyle {
                        Button { state.error = select(nil) } label: {
                            HStack(spacing: 10) { claimNoAccountGlyph; Text(interface[claimStyle || !interface.usesEnglish ? "不选择账户" : "未选择账户"]).font(.system(size: 13, weight: screenshotStyle ? .semibold : .regular)); Spacer() }.padding(.horizontal, 16).frame(height: 50).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        separator
                    }
                    ForEach(matchingAccounts) { account in
                        Button { state.error = select(account.id) } label: {
                            HStack(spacing: screenshotStyle ? 8 : claimStyle ? 7 : 10) {
                                if loanStyle || claimStyle || groupStyle || screenshotStyle { ReplicaAccountGlyph(account: account) }
                                else if account.bankName != nil || account.customIconName != nil { ReplicaAccountGlyph(account: account, size: 26) }
                                else { ReplicaIcon(name: account.kind == .bank ? "account_储蓄卡" : "account_现金钱包", size: 19).foregroundStyle(.white).frame(width: 26, height: 26).background(Color.yellow, in: Circle()) }
                                VStack(alignment: .leading, spacing: 2) { Text(account.name + (account.currencyCode == "CNY" ? "" : " (" + account.currencyCode + ")")).font(.system(size: 13, weight: .semibold)); Text(accountSubtitle(account)).font(.system(size: screenshotStyle ? 10.5 : 11)).foregroundStyle(screenshotStyle && colorScheme == .dark ? Color.primary.opacity(0.54) : claimStyle ? Color.primary.opacity(0.6) : Color.secondary) }
                                Spacer()
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text((balanceOverride?(account.id) ?? store.displayBalanceMinor(for: account.id)).map { moneyDisplay.currency($0, code: account.currencyCode) } ?? "—").font(.system(size: 13))
                                    if loanStyle, let available = store.estimatedCreditAvailableMinor(for: account.id) { Text(interface["可用额度: "] + moneyDisplay.amount(available)).font(.system(size: 11)).foregroundStyle(.secondary) }
                                }
                            }.padding(.leading, loanStyle ? 15 : 16).padding(.trailing, loanStyle || claimStyle || screenshotStyle ? 11 : 16).frame(height: 50).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        if !screenshotStyle || account.id != matchingAccounts.last?.id { separator }
                    }
                }
            }
        }.frame(width: 385, height: panelHeight).background(colorScheme == .dark ? Color(white: 0.11) : Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 20))
            .background { ReplicaModalEscapeGuard(active: true, cancel: close) }
            .onAppear { DispatchQueue.main.async { searchFocused = true } }
    }
    @ViewBuilder private var claimNoAccountGlyph: some View {
        if claimStyle || screenshotStyle {
            ReplicaIcon(name: "account_储蓄卡", size: 15.2).foregroundStyle(.white).frame(width: 27, height: 27).background(Color.yellow, in: Circle()).overlay(Circle().stroke(Color.gray.opacity(0.7), lineWidth: 1))
        } else { Image(systemName: "equal.circle.fill").font(.system(size: 26)).foregroundStyle(.yellow) }
    }
    private func accountSubtitle(_ account: LedgerAccount) -> String {
        let title = interface[account.displayType.title]
        if claimStyle, let note = account.note, !note.isEmpty { return "[" + title + "] " + note }
        return title
    }
    private var separator: some View { Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.5).padding(.leading, 12) }
}

struct ReplicaRemarkPanel: View {
    @Environment(\.ledgerInterfaceText) private var interface
    @Environment(\.colorScheme) private var colorScheme
    var title: String
    let close: () -> Void
    let confirm: (String) -> String?
    @StateObject private var state: ReplicaInputPanelState
    @FocusState private var focused: Bool
    init(title: String = "填写备注", text: String, close: @escaping () -> Void, confirm: @escaping (String) -> String?) {
        self.title = title
        _state = StateObject(wrappedValue: ReplicaInputPanelState(text: text)); self.close = close; self.confirm = confirm
    }
    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Button(action: close) { ReplicaIcon(name: "filter_record_close", size: 20) }.accessibilityLabel("取消填写备注").frame(width: 32, alignment: .leading)
                Spacer(); Text(interface[title]).font(.system(size: 14, weight: .semibold)); Spacer()
                Button(interface["完成"]) { state.error = confirm(state.text) }.foregroundStyle(.blue).font(.system(size: 14, weight: .semibold)).frame(width: interface.usesEnglish ? 52 : 32, alignment: .trailing)
            }.buttonStyle(.plain).padding(.horizontal, 16).frame(height: 46)
            ZStack(alignment: .topLeading) {
                TextEditor(text: $state.text).font(.system(size: 13)).scrollContentBackground(.hidden).focused($focused).padding(6).accessibilityLabel("备注")
                if state.text.isEmpty { Text(interface["请输入备注"]).font(.system(size: 13)).foregroundStyle(.tertiary).padding(11).allowsHitTesting(false) }
            }.frame(height: 61).background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 10)).padding(.horizontal, 11)
            if let error = state.error { Text(interface[error]).font(.caption).foregroundStyle(.red).padding(.horizontal, 11) }
        }.padding(.bottom, 15).frame(width: 346).background(colorScheme == .dark ? Color(white: 0.11) : Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 20))
            .background { ReplicaModalEscapeGuard(active: true, cancel: close) }
            .onAppear { DispatchQueue.main.async { focused = true } }
    }
}

struct ReplicaTemplateNamePanel: View {
    @Environment(\.colorScheme) private var colorScheme
    let close: () -> Void
    let confirm: (String) -> String?
    @StateObject private var state = ReplicaInputPanelState()
    @FocusState private var focused: Bool
    var body: some View {
        VStack(spacing: 2) {
            HStack {
                Button(action: close) { ReplicaIcon(name: "filter_record_close", size: 20) }.accessibilityLabel("取消添加模板").frame(width: 32, alignment: .leading)
                Spacer(); Text("添加模板").font(.system(size: 14, weight: .semibold)); Spacer()
                Button("完成") { state.error = confirm(state.text) }.font(.system(size: 14, weight: .semibold)).foregroundStyle(.blue).frame(width: 32, alignment: .trailing)
            }.buttonStyle(.plain).padding(.horizontal, 16).frame(height: 40)
            TextField("请输入模板名称", text: $state.text).textFieldStyle(.plain).font(.system(size: 13)).focused($focused).onSubmit { state.error = confirm(state.text) }.accessibilityLabel("模板名称")
                .padding(.horizontal, 12).frame(height: 35).background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 10)).padding(.horizontal, 11)
            HStack(spacing: 3) { Image(systemName: "exclamationmark.circle").accessibilityHidden(true); Text("可长按首页的添加按钮选择模板"); Spacer(minLength: 0) }.font(.system(size: 10)).foregroundStyle(.tertiary).padding(.horizontal, 13).frame(height: 22)
            if let error = state.error { Text(error).font(.caption).foregroundStyle(.red).padding(.horizontal, 12) }
        }.padding(.bottom, 10).frame(width: 308).background(colorScheme == .dark ? Color(white: 0.11) : Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 20))
            .background { ReplicaModalEscapeGuard(active: true, cancel: close) }
            .onAppear { DispatchQueue.main.async { focused = true } }
    }
}

@MainActor private final class ReplicaTagSelectionState: ObservableObject {
    @Published var selected: Set<UUID>
    @Published var query = ""
    @Published var collapsedGroups: Set<String> = []
    @Published var error: String?
    init(_ selected: Set<UUID>) { self.selected = selected }
}

struct ReplicaTagPanel: View {
    @Environment(\.ledgerInterfaceText) private var interface
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var store: LedgerStore
    let close: () -> Void
    let manage: () -> Void
    let confirm: (Set<UUID>) -> String?
    let allowsTagCreation: Bool
    let allowsTagManagement: Bool
    let selectsCreatedTag: Bool
    let alwaysShowsGroupHeaders: Bool
    private let selectionBookID: UUID?
    @StateObject private var state: ReplicaTagSelectionState
    @FocusState private var searchFocused: Bool
    init(store: LedgerStore, selectedIDs: Set<UUID>, allowsTagCreation: Bool = true, allowsTagManagement: Bool = true, selectsCreatedTag: Bool = true, alwaysShowsGroupHeaders: Bool = false, selectionBookID: UUID? = nil, close: @escaping () -> Void, manage: @escaping () -> Void, confirm: @escaping (Set<UUID>) -> String?) {
        self.store = store; self.close = close; self.manage = manage; self.confirm = confirm
        self.allowsTagCreation = allowsTagCreation; self.allowsTagManagement = allowsTagManagement
        self.selectsCreatedTag = selectsCreatedTag; self.alwaysShowsGroupHeaders = alwaysShowsGroupHeaders
        self.selectionBookID = selectionBookID
        _state = StateObject(wrappedValue: ReplicaTagSelectionState(selectedIDs))
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: close) { ReplicaIcon(name: "filter_record_close", size: 20) }.accessibilityLabel(interface["取消选择标签"]).frame(width: 32, alignment: .leading)
                Spacer()
                Text(interface["选择标签"]).font(.system(size: 14, weight: .semibold))
                Spacer()
                Button(interface["完成"]) { state.error = confirm(state.selected) }.foregroundStyle(.blue).font(.system(size: 14, weight: .semibold)).frame(width: interface.usesEnglish ? 52 : 32, alignment: .trailing)
            }.buttonStyle(.plain).padding(.horizontal, 16).frame(height: 46)
            TextField("", text: $state.query, prompt: Text(allowsTagCreation ? interface["搜索或创建标签"] : interface["搜索标签"]).foregroundColor(Color.primary.opacity(0.4))).textFieldStyle(.plain).focused($searchFocused).font(.system(size: 13))
                .padding(.horizontal, 12).frame(height: 30).background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10)).padding(.horizontal, 12)
            if let error = state.error { Text(error).font(.caption).foregroundStyle(.red).padding(.horizontal, 12) }
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(groupKeys, id: \.self) { key in
                        let members = matchingTags.filter { ($0.groupName ?? "") == key }
                        let groupTitle = key.isEmpty ? (alwaysShowsGroupHeaders ? interface["默认分组"] : interface["未分组"]) : key
                        VStack(alignment: .leading, spacing: 8) {
                            if showsGroups {
                                Button {
                                    if state.collapsedGroups.contains(key) { state.collapsedGroups.remove(key) }
                                    else { state.collapsedGroups.insert(key) }
                                } label: {
                                    HStack(spacing: 5) {
                                        Text("\(groupTitle) (\(members.count))")
                                        Image(systemName: state.collapsedGroups.contains(key) ? "chevron.right" : "chevron.down").font(.system(size: 9, weight: .semibold))
                                        Spacer()
                                    }.font(.system(size: 13, weight: .medium)).foregroundStyle(Color.primary.opacity(0.5)).frame(height: 20).contentShape(Rectangle())
                                }.buttonStyle(.plain).accessibilityLabel("\(groupTitle)(\(members.count))").accessibilityValue(state.collapsedGroups.contains(key) ? interface["已折叠"] : interface["已展开"])
                            }
                            if !state.collapsedGroups.contains(key) || !state.query.isEmpty {
                                ReplicaTagFlowLayout {
                                    ForEach(members) { tag in
                                        Button {
                                            if state.selected.contains(tag.id) { state.selected.remove(tag.id) }
                                            else { state.selected.insert(tag.id) }
                                        } label: {
                                            Text(tag.name).font(.system(size: 13, weight: .medium)).lineLimit(1).padding(.horizontal, 5).frame(height: 23)
                                                .foregroundStyle(state.selected.contains(tag.id) ? Color.blue : Color.primary.opacity(0.5))
                                                .background(state.selected.contains(tag.id) ? Color.blue.opacity(0.12) : Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 5))
                                        }.buttonStyle(.plain).accessibilityAddTraits(state.selected.contains(tag.id) ? .isSelected : [])
                                    }
                                }
                            }
                        }
                    }
                }.padding(.horizontal, 12).padding(.top, showsGroups ? 16 : 12).padding(.bottom, 12)
                if allowsTagCreation && !state.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !store.tags.contains(where: { $0.name.localizedCaseInsensitiveCompare(state.query.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame }) {
                    Button(interface.format("创建“%@”", state.query)) {
                        let name = state.query.trimmingCharacters(in: .whitespacesAndNewlines)
                        store.tagNameDraft = name
                        store.addTag()
                        if let tag = store.tags.first(where: { $0.name == name }) {
                            if selectsCreatedTag { state.selected.insert(tag.id) }
                            state.query = ""
                        }
                    }.buttonStyle(.plain).foregroundStyle(.blue).padding(.bottom, 10)
                    if let message = store.taxonomyMessage { Text(message).font(.caption).foregroundStyle(.secondary) }
                }
            }
            if allowsTagManagement {
                Button(interface["标签管理 ›"]) { manage() }
                    .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(Color.primary.opacity(0.28)).frame(height: 30)
            }
        }.frame(width: 346, height: 443).background(colorScheme == .dark ? Color(white: 0.11) : Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 20))
            .background { ReplicaModalEscapeGuard(active: true, cancel: close) }
            .onAppear { DispatchQueue.main.async { searchFocused = true } }
    }

    private var matchingTags: [LedgerTag] {
        let tags = selectionBookID.map { store.tags(in: $0) } ?? store.tags
        return tags.filter { $0.isArchived != true || state.selected.contains($0.id) }.filter { state.query.isEmpty || $0.name.localizedCaseInsensitiveContains(state.query) || ($0.groupName ?? "").localizedCaseInsensitiveContains(state.query) }.sorted { $0.sortOrder < $1.sortOrder }
    }
    private var groupKeys: [String] {
        var seen = Set<String>()
        return matchingTags.map { $0.groupName ?? "" }.filter { seen.insert($0).inserted }
    }
    private var showsGroups: Bool { alwaysShowsGroupHeaders || groupKeys.count > 1 || groupKeys.contains { !$0.isEmpty } }

}


struct ReplicaTagFlowLayout: Layout {
    var spacing: CGFloat = 7
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = max(1, proposal.width ?? 320)
        return CGSize(width: width, height: positions(subviews, width: width).height)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let layout = positions(subviews, width: bounds.width)
        for (index, point) in layout.points.enumerated() {
            let size = subviews[index].sizeThatFits(.unspecified)
            subviews[index].place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), anchor: .topLeading, proposal: ProposedViewSize(width: min(size.width, bounds.width), height: size.height))
        }
    }
    private func positions(_ subviews: Subviews, width: CGFloat) -> (points: [CGPoint], height: CGFloat) {
        var points: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            let itemWidth = min(size.width, max(1, width))
            if x > 0 && x + itemWidth > width { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            points.append(CGPoint(x: x, y: y)); x += itemWidth + spacing; rowHeight = max(rowHeight, size.height)
        }
        return (points, y + rowHeight)
    }
}

enum ReplicaDate {
    static func preservingDay(of date: Date, inMonth month: Date, calendar: Calendar = .current) -> Date {
        var components = calendar.dateComponents([.year, .month], from: month)
        let limit = calendar.range(of: .day, in: .month, for: month)?.count ?? 31
        components.day = min(calendar.component(.day, from: date), limit)
        return calendar.date(from: components) ?? month
    }

    static func replacing(_ component: Calendar.Component, with value: Int, in date: Date, calendar: Calendar = .current) -> Date {
        var components = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        switch component {
        case .year: components.year = value
        case .month: components.month = value
        case .day: components.day = value
        default: return date
        }
        var first = components
        first.day = 1
        guard let month = calendar.date(from: first), let days = calendar.range(of: .day, in: .month, for: month) else { return date }
        components.day = min(max(components.day ?? 1, days.lowerBound), days.count)
        return calendar.date(from: components) ?? date
    }
}

struct ReplicaMonthPanel: View {
    @Environment(\.ledgerInterfaceText) private var interface
    @Environment(\.colorScheme) private var colorScheme
    let selected: Date
    let close: () -> Void
    let select: (Date) -> Void
    var title: String = "选择时间"
    var trailingTitle: String = "本月"
    var trailingAction: (() -> Void)? = nil
    private var selectedYear: Int { Calendar.current.component(.year, from: selected) }
    private var selectedMonth: Int { Calendar.current.component(.month, from: selected) }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: close) { ReplicaIcon(name: "filter_record_close", size: 20) }.frame(width: interface.usesEnglish ? 88 : 32, alignment: .leading).accessibilityLabel(interface["取消选择月份"])
                Spacer(); Text(interface[title]).font(.system(size: 14, weight: .semibold)); Spacer()
                Button(interface[trailingTitle]) { if let trailingAction { trailingAction() } else { select(ReplicaPreviewClock.now) } }.foregroundStyle(.blue).font(.system(size: 14, weight: .semibold)).frame(width: interface.usesEnglish ? 88 : 32, alignment: .trailing)
            }.buttonStyle(.plain).padding(.horizontal, 16).frame(height: 39).offset(y: 3)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(1900...2100, id: \.self) { year in
                            VStack(alignment: .leading, spacing: 8) {
                                Text(interface.yearTitle(year)).font(.system(size: 12, weight: .semibold)).foregroundStyle(year == selectedYear ? Color.blue : Color.primary).frame(height: 18).padding(.leading, 4).offset(y: -4)
                                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 5), spacing: 14) {
                                    ForEach(1...12, id: \.self) { month in
                                        Button {
                                            if let date = Calendar.current.date(from: DateComponents(year: year, month: month, day: 1)) { select(date) }
                                        } label: {
                                            Text(interface.monthTitle(month)).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(year == selectedYear && month == selectedMonth ? Color.blue : Color.primary)
                                                .frame(maxWidth: .infinity).frame(height: 36).background(Color.primary.opacity(colorScheme == .dark ? 0.03 : 0.035), in: RoundedRectangle(cornerRadius: 13))
                                        }.buttonStyle(.plain).accessibilityLabel(interface.usesEnglish ? "\(interface.monthTitle(month)) \(year)" : "\(year)年\(month)月")
                                    }
                                }
                            }.id(year)
                        }
                    }.padding(.horizontal, 14).padding(.bottom, 14)
                }.scrollIndicators(.hidden)
                    .onAppear { DispatchQueue.main.async { proxy.scrollTo(selectedYear, anchor: UnitPoint(x: 0.5, y: 0.41)) } }
            }.frame(height: 403)
        }.frame(width: 385).background(colorScheme == .dark ? Color(white: 0.11) : Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 20))
            .background { ReplicaModalEscapeGuard(active: true, cancel: close) }.onExitCommand(perform: close)
    }
}

struct ReplicaDatePanel: View {
    @Environment(\.ledgerInterfaceText) private var interface
    @Environment(\.colorScheme) private var colorScheme
    @Binding var date: Date
    var close: () -> Void
    var confirm: () -> Void
    var title = "选择时间"
    var calendar: Calendar = .current
    private func component(_ key: Calendar.Component) -> Binding<Int> {
        Binding(get: { calendar.component(key, from: date) }, set: { date = ReplicaDate.replacing(key, with: $0, in: date, calendar: calendar) })
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: close) { ReplicaIcon(name: "filter_record_close", size: 20) }.accessibilityLabel(interface["取消选择时间"]).frame(width: interface.usesEnglish ? 52 : 32, alignment: .leading)
                Spacer()
                Text(interface[title]).font(.system(size: 14, weight: .semibold))
                Spacer()
                Button(interface["完成"], action: confirm).foregroundStyle(.blue).font(.system(size: 14, weight: .semibold)).frame(width: interface.usesEnglish ? 52 : 32, alignment: .trailing)
            }.buttonStyle(.plain).padding(.horizontal, 16).frame(height: 46)
            HStack(spacing: 0) {
                ReplicaWheel(selection: component(.year), values: Array(1900...2100), suffix: interface.usesEnglish ? "" : "年", accessibilityTitle: interface.usesEnglish ? "Year" : nil).frame(width: 65)
                ReplicaWheel(selection: component(.month), values: Array(1...12), suffix: interface.usesEnglish ? "" : "月", cyclic: true, labels: interface.usesEnglish ? Dictionary(uniqueKeysWithValues: (1...12).map { ($0, interface.monthTitle($0)) }) : [:], accessibilityTitle: interface.usesEnglish ? "Month" : nil).frame(width: 55)
                ReplicaWheel(selection: component(.day), values: Array(1...(calendar.range(of: .day, in: .month, for: date)?.count ?? 31)), suffix: interface.usesEnglish ? "" : "日", cyclic: true, accessibilityTitle: interface.usesEnglish ? "Day" : nil).frame(width: 55).offset(x: 2)
            }.offset(x: -3.5).frame(maxWidth: .infinity).frame(height: 180)
                .background { Capsule().fill(colorScheme == .dark ? Color(.sRGB, red: 0.197, green: 0.193, blue: 0.212, opacity: 1) : Color.primary.opacity(0.08)).frame(height: 26).padding(.horizontal, 12.5).offset(x: -1.5) }.offset(x: 0, y: 3)
            Button(interface["回到今天"]) { date = Date() }
                .font(.system(size: 11, weight: .semibold)).buttonStyle(.plain)
                .padding(.horizontal, 16.5).padding(.vertical, 5)
                .background(colorScheme == .dark ? Color(white: 0.067) : Color.primary.opacity(0.04), in: Capsule())
                .frame(height: 36).offset(y: 2.5)
        }.padding(.bottom, 8).frame(width: 346)
            .background(colorScheme == .dark ? Color(white: 0.11) : Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 20))
            .background { ReplicaModalEscapeGuard(active: true, cancel: close) }
    }
}

struct ReplicaWheel: NSViewRepresentable {
    @Binding var selection: Int
    var values: [Int]
    var suffix: String
    var cyclic = false
    var labels: [Int: String] = [:]
    var viewportHeight: CGFloat = 180
    var perspectiveRadius: CGFloat = 78
    var resetToken: UInt = 0
    var accessibilityTitle: String? = nil
    var accessibilityValueSuffix: String? = nil
    var textAlignment: NSTextAlignment = .center
    var renderedValues: [Int] { cyclic ? Array(repeating: values, count: 101).flatMap { $0 } : values }
    func canonicalIndex(for value: Int) -> Int { (cyclic ? 50 * values.count : 0) + (values.firstIndex(of: value) ?? 0) }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = LayoutScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        scroll.verticalScrollElasticity = .none
        let content = WheelContent()
        content.values = renderedValues; content.suffix = suffix; content.labels = labels
        scroll.documentView = content
        scroll.contentView.postsBoundsChangedNotifications = true
        context.coordinator.scroll = scroll
        context.coordinator.observer = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main) { [weak coordinator = context.coordinator] _ in
            MainActor.assumeIsolated { coordinator?.didScroll() }
        }
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let content = scroll.documentView as? WheelContent else { return }
        context.coordinator.adjusting = true
        defer { context.coordinator.adjusting = false }
        let rendered = renderedValues
        if content.values != rendered || context.coordinator.resetToken != resetToken {
            context.coordinator.snap?.cancel()
            context.coordinator.scrolling = false
        }
        context.coordinator.resetToken = resetToken
        content.values = rendered; content.suffix = suffix; content.labels = labels; content.viewportHeight = viewportHeight; content.perspectiveRadius = perspectiveRadius; content.textAlignment = textAlignment
        content.frame = NSRect(x: 0, y: 0, width: scroll.contentView.bounds.width, height: CGFloat(rendered.count - 1) * 25 + viewportHeight)
        let position = CGFloat(canonicalIndex(for: selection)) * 25
        if abs(scroll.contentView.bounds.minY - position) > 0.6 && !context.coordinator.scrolling {
            scroll.contentView.scroll(to: NSPoint(x: 0, y: position))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        content.center = scroll.contentView.bounds.midY
        content.needsDisplay = true
        scroll.setAccessibilityLabel(accessibilityTitle ?? (suffix == "年" ? "年份" : suffix == "月" ? "月份" : "日期"))
        let displayed = labels[selection] ?? "\(selection)\(suffix)"
        scroll.setAccessibilityValue(accessibilityValueSuffix.map { displayed + $0 } ?? displayed)
    }
    static func dismantleNSView(_ view: NSScrollView, coordinator: Coordinator) {
        if let observer = coordinator.observer { NotificationCenter.default.removeObserver(observer) }
        coordinator.snap?.cancel()
    }
    final class LayoutScrollView: NSScrollView {
        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            synchronizeDocumentGeometry()
        }

        override func layout() {
            super.layout()
            synchronizeDocumentGeometry()
        }

        func synchronizeDocumentGeometry() {
            guard let content = documentView as? WheelContent else { return }
            let width = contentView.bounds.width
            if content.frame.width != width {
                content.setFrameSize(NSSize(width: width, height: content.frame.height))
            }
            content.center = contentView.bounds.midY
            content.needsDisplay = true
        }
    }

    @MainActor final class Coordinator {
        var parent: ReplicaWheel
        weak var scroll: NSScrollView?
        var observer: NSObjectProtocol?
        var adjusting = false
        var scrolling = false
        var snap: DispatchWorkItem?
        var resetToken: UInt = 0
        init(_ parent: ReplicaWheel) { self.parent = parent }
        func didScroll() {
            guard !adjusting, let scroll, let content = scroll.documentView as? WheelContent, !parent.values.isEmpty else { return }
            scrolling = true
            content.center = scroll.contentView.bounds.midY; content.needsDisplay = true
            let visibleIndex = min(max(Int((scroll.contentView.bounds.minY / 25).rounded()), 0), content.values.count - 1)
            parent.selection = content.values[visibleIndex]
            snap?.cancel()
            let token = parent.resetToken
            let task = DispatchWorkItem { [weak self] in
                guard let self, self.parent.resetToken == token, let scroll = self.scroll, let content = scroll.documentView as? WheelContent, !content.values.isEmpty else { return }
                let index = min(max(Int((scroll.contentView.bounds.minY / 25).rounded()), 0), content.values.count - 1)
                let value = content.values[index]
                let destination = self.parent.cyclic ? self.parent.canonicalIndex(for: value) : index
                self.scrolling = false
                self.adjusting = true
                scroll.contentView.scroll(to: NSPoint(x: 0, y: destination * 25))
                scroll.reflectScrolledClipView(scroll.contentView)
                self.adjusting = false
                self.parent.selection = value
                content.center = scroll.contentView.bounds.midY; content.needsDisplay = true
            }
            snap = task
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: task)
        }
    }
    final class WheelContent: NSView {
        var values: [Int] = []
        var suffix = ""
        var labels: [Int: String] = [:]
        var viewportHeight: CGFloat = 180
        var perspectiveRadius: CGFloat = 78
        var textAlignment: NSTextAlignment = .center
        var center: CGFloat = 90
        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { true }
        override func mouseDown(with event: NSEvent) {
            window?.makeFirstResponder(self)
            guard let scroll = enclosingScrollView else { return }
            let point = convert(event.locationInWindow, from: nil)
            let index = index(atVisiblePoint: point)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: index * 25))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        override func keyDown(with event: NSEvent) {
            guard let scroll = enclosingScrollView, event.keyCode == 125 || event.keyCode == 126 else { super.keyDown(with: event); return }
            let next = min(max(scroll.contentView.bounds.minY + (event.keyCode == 125 ? 25 : -25), 0), CGFloat(values.count - 1) * 25)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: next))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        func index(atVisiblePoint point: NSPoint) -> Int {
            let projected = min(max((point.y - center - 3) / perspectiveRadius, -1), 1)
            let unprojected = asin(projected) * perspectiveRadius
            return min(max(Int(((center - viewportHeight / 2 + unprojected) / 25).rounded()), 0), max(0, values.count - 1))
        }
        override func draw(_ dirtyRect: NSRect) {
            let start = max(0, Int((center - viewportHeight / 2 - 125) / 25))
            let end = min(values.count, Int((center - viewportHeight / 2 + 125) / 25) + 1)
            guard start < end, let context = NSGraphicsContext.current?.cgContext else { return }
            for index in start..<end {
                let offset = CGFloat(index) * 25 + viewportHeight / 2 - center
                let distance = abs(offset)
                guard distance < 110 else { continue }
                let angle = offset / perspectiveRadius
                let verticalScale = max(0.05, cos(angle))
                let alpha: CGFloat
                if distance < 13 { alpha = 0.86 }
                else {
                    // Measured reference wheel: nearby rows keep contrast; the outer rim fades.
                    let stops: [(CGFloat, CGFloat)] = offset < 0
                        ? [(0, 0.50), (25, 0.445), (50, 0.40), (75, 0.35), (100, 0.16), (110, 0)]
                        : [(0, 0.50), (25, 0.44), (50, 0.20), (75, 0.07), (100, 0.01), (110, 0)]
                    let upper = stops.firstIndex { distance <= $0.0 } ?? stops.count - 1
                    let lower = max(0, upper - 1)
                    let span = stops[upper].0 - stops[lower].0
                    let progress = span > 0 ? (distance - stops[lower].0) / span : 0
                    alpha = stops[lower].1 + progress * (stops[upper].1 - stops[lower].1)
                }
                let font = NSFont.systemFont(ofSize: distance < 13 ? 18 : 16)
                let style = NSMutableParagraphStyle(); style.alignment = textAlignment
                context.saveGState()
                context.translateBy(x: 0, y: center + sin(angle) * perspectiveRadius + 3)
                context.scaleBy(x: 1, y: verticalScale)
                ((labels[values[index]] ?? "\(values[index])\(suffix)") as NSString).draw(in: NSRect(x: 0, y: -12.5, width: bounds.width, height: 26), withAttributes: [.font: font, .foregroundColor: NSColor.labelColor.withAlphaComponent(alpha), .paragraphStyle: style])
                context.restoreGState()
            }
        }
    }
}

/// Captures calculator keys only while the owning record form has amount focus.
/// Text fields in notes and child panels retain their own native responder.
struct ReplicaCalculatorKeyboard: NSViewRepresentable {
    var active: Bool
    var focusRequest: Int
    var key: (NSEvent) -> Bool
    func makeNSView(context: Context) -> Capture { Capture() }
    func updateNSView(_ view: Capture, context: Context) {
        let force = view.focusRequest != focusRequest
        view.active = active; view.handle = key; view.focusRequest = focusRequest
        view.restoreFocusIfNeeded(force: force)
    }
    final class Capture: NSView {
        var active = false
        var focusRequest = Int.min
        var handle: ((NSEvent) -> Bool)?
        override var acceptsFirstResponder: Bool { active }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); restoreFocusIfNeeded() }
        func restoreFocusIfNeeded(force: Bool = false) {
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window else { return }
                if self.active {
                    if window.firstResponder !== self, force || !(window.firstResponder is NSTextView) { window.makeFirstResponder(self) }
                } else if window.firstResponder === self { window.makeFirstResponder(nil) }
            }
        }
        override func keyDown(with event: NSEvent) {
            if !active || !(handle?(event) ?? false) { super.keyDown(with: event) }
        }
        override func accessibilityIsIgnored() -> Bool { true }
    }
}

// SwiftUI sheets otherwise interpret Escape as dismissal when a menu has no text focus.
struct ReplicaModalEscapeGuard: NSViewRepresentable {
    var active: Bool
    let cancel: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.view = view
        context.coordinator.monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak coordinator = context.coordinator] event in
            guard let coordinator, coordinator.active, let window = coordinator.view?.window,
                  event.window === window, event.keyCode == 53 else { return event }
            if !event.isARepeat { coordinator.cancel?() }
            return nil
        }
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.active = active
        context.coordinator.cancel = cancel
    }
    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        if let monitor = coordinator.monitor { NSEvent.removeMonitor(monitor) }
        coordinator.cancel = nil
    }
    final class Coordinator {
        weak var view: NSView?
        var active = false
        var cancel: (() -> Void)?
        var monitor: Any?
    }
}

@MainActor private final class ReplicaCategorySelectionState: ObservableObject {
    @Published var selectedID: UUID?
    @Published var childParentID: UUID?
    @Published var error: String?
    init(_ selectedID: UUID?) { self.selectedID = selectedID }
}

struct ReplicaCategoryPanel: View {
    @ObservedObject var store: LedgerStore
    let kind: EntryKind
    let bookID: UUID?
    let allowsManage: Bool
    let presentsParentCategory: Bool
    let categoryLabelSize: CGFloat
    let title: String
    let close: () -> Void
    let manage: () -> Void
    let confirm: (LedgerCategory) -> String?
    @Environment(\.colorScheme) private var colorScheme
    @StateObject private var state: ReplicaCategorySelectionState
    init(store: LedgerStore, kind: EntryKind, selectedID: UUID?, selectedName: String, bookID: UUID? = nil, allowsManage: Bool = true, presentsParentCategory: Bool = false, categoryLabelSize: CGFloat = 9, title: String = "选择分类", close: @escaping () -> Void, manage: @escaping () -> Void, confirm: @escaping (LedgerCategory) -> String?) {
        self.title = title; self.store = store; self.kind = kind; self.bookID = bookID; self.allowsManage = allowsManage; self.presentsParentCategory = presentsParentCategory; self.categoryLabelSize = categoryLabelSize; self.close = close; self.manage = manage; self.confirm = confirm
        let selected = selectedID ?? store.categories.first { $0.kind == kind && !$0.isArchived && $0.name == selectedName }?.id
        _state = StateObject(wrappedValue: ReplicaCategorySelectionState(selected))
    }
    private var choices: [LedgerCategory] { (bookID.map { store.categories(in: $0) } ?? store.categories).filter { $0.isOrdinaryEntryCategory && $0.kind == kind && !$0.isArchived }.sorted { $0.sortOrder < $1.sortOrder } }
    private var parents: [LedgerCategory] { choices.filter { $0.parentID == nil } }
    private var accent: Color { kind == .income ? Color(red: 0.14, green: 0.60, blue: 0.96) : Color(red: 1, green: 0.51, blue: 0.12) }
    private var surface: Color { colorScheme == .dark ? Color(white: 0.11) : Color(nsColor: .textBackgroundColor) }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: close) { ReplicaIcon(name: "filter_record_close", size: 16) }.frame(width: 32, alignment: .leading).accessibilityLabel("取消选择分类")
                Spacer(); Text(title).font(.system(size: 13, weight: .semibold)); Spacer()
                Button("完成") {
                    guard let selected = choices.first(where: { $0.id == state.selectedID }) else { state.error = "请选择分类。"; return }
                    state.error = confirm(selected)
                }.foregroundStyle(.blue).font(.system(size: 13, weight: .semibold)).frame(width: 32, alignment: .trailing)
            }.buttonStyle(.plain).padding(.horizontal, 16).frame(height: 46)
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(56), spacing: 7), count: 6), spacing: 4) {
                    ForEach(parents) { category in
                        Button {
                            if choices.contains(where: { $0.parentID == category.id }) { state.childParentID = category.id }
                            else { state.selectedID = category.id; state.error = nil }
                        } label: { categoryCell(category) }.buttonStyle(.plain).accessibilityLabel("分类" + category.name)
                    }
                    if allowsManage { Button(action: manage) {
                        VStack(spacing: 1) { Image(systemName: "plus").font(.system(size: 18)).foregroundStyle(.white).frame(width: 30, height: 30).background(Color.gray, in: Circle()).frame(height: 35); Text("添加").font(.system(size: 9)) }.frame(width: 56, height: 50, alignment: .top)
                    }.buttonStyle(.plain).accessibilityLabel("添加分类") }
                }.frame(maxWidth: .infinity)
            }.frame(height: CGFloat(min(5, (parents.count + (allowsManage ? 6 : 5)) / 6)) * 54 - 4)
            if let error = state.error { Text(error).font(.system(size: 11)).foregroundStyle(.red).padding(10) }
        }.padding(.bottom, 16).frame(width: 385).background(surface, in: RoundedRectangle(cornerRadius: 20))
            .overlay {
                if let parent = choices.first(where: { $0.id == state.childParentID }) {
                    ZStack {
                        Color.black.opacity(0.32).frame(width: 616, height: 616)
                        childList(parent)
                    }
                }
            }
            .background { ReplicaModalEscapeGuard(active: true) { if state.childParentID != nil { state.childParentID = nil } else { close() } } }
    }
    private func categoryCell(_ parent: LedgerCategory) -> some View {
        let selectedChild = choices.first { $0.id == state.selectedID && $0.parentID == parent.id }
        let selected = state.selectedID == parent.id || selectedChild != nil
        let display = presentsParentCategory ? parent : selectedChild ?? parent
        return VStack(spacing: 1) {
            ReplicaIcon(name: ReplicaAssets.categoryNames[display.name] ?? "icon_2", size: 17).foregroundStyle(selected || colorScheme == .dark ? Color.white : Color.primary.opacity(0.78))
                .frame(width: 35, height: 35)
                .background { Circle().fill(selected ? accent : Color.primary.opacity(0.05)).frame(width: selected ? 35 : 30, height: selected ? 35 : 30) }
                .overlay(alignment: .bottomTrailing) { if choices.contains(where: { $0.parentID == parent.id }) { Image(systemName: "ellipsis").font(.system(size: 5, weight: .bold)).foregroundStyle(colorScheme == .dark ? Color.black : Color.white).frame(width: 7, height: 7).background(colorScheme == .dark ? Color.white : Color.gray, in: Circle()) } }
            Text(presentsParentCategory ? parent.name : selectedChild.map { parent.name + "-" + $0.name } ?? parent.name).font(.system(size: categoryLabelSize)).lineLimit(1).minimumScaleFactor(0.6)
        }.frame(width: 56, height: 50, alignment: .top)
    }
    private func childList(_ parent: LedgerCategory) -> some View {
        let rows = [parent] + choices.filter { $0.parentID == parent.id }
        return VStack(spacing: 0) {
            HStack {
                Button { state.childParentID = nil } label: { ReplicaIcon(name: "filter_record_close", size: 16) }.frame(width: 32, alignment: .leading).accessibilityLabel("返回分类网格")
                Spacer(); Text("选择分类").font(.system(size: 13, weight: .semibold)); Spacer(); Color.clear.frame(width: 32)
            }.buttonStyle(.plain).padding(.horizontal, 16).frame(height: 39)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(rows) { item in
                        Button { state.selectedID = item.id; state.childParentID = nil; state.error = nil } label: {
                            HStack(spacing: 8) {
                                ReplicaIcon(name: ReplicaAssets.categoryNames[item.name] ?? "icon_2", size: 18).foregroundStyle(.white).frame(width: 27, height: 27).background(accent, in: Circle())
                                Text(item.id == parent.id ? item.name : parent.name + "-" + item.name).font(.system(size: 12.5, weight: .semibold)); Spacer()
                                Image(systemName: "chevron.right").font(.system(size: 10)).foregroundStyle(Color.primary.opacity(colorScheme == .dark ? 0.35 : 0.15))
                            }.padding(.horizontal, 15).frame(height: 49.5).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel("选择分类" + (item.id == parent.id ? item.name : parent.name + "-" + item.name))
                        if item.id != rows.last?.id { Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.5).padding(.leading, 15) }
                    }
                }
            }.frame(height: CGFloat(min(5, rows.count)) * 50)
        }.padding(.bottom, 6).frame(width: 308).background(surface, in: RoundedRectangle(cornerRadius: 20))
    }
}
