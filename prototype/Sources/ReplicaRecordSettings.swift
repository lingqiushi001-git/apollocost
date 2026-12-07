import SwiftUI
import Combine
import UniformTypeIdentifiers

typealias RecordPreferenceValues = LedgerLocalPreferenceSnapshot.RecordValues

@MainActor final class RecordPreferences: ObservableObject {
    private let defaults: any LedgerPreferenceStorage
    private var isRestoringValues = false
    @Published var values: RecordPreferenceValues {
        didSet {
            guard !isRestoringValues else { return }
            guard let current = try? Self.readStoredValues(from: defaults) else {
                replaceDisplayedValues(with: oldValue)
                return
            }
            guard let candidate = try? Self.mergeEdit(values, previous: oldValue, into: current),
                  let data = try? JSONEncoder().encode(candidate),
                  defaults.set(data, forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey) else {
                replaceDisplayedValues(with: current)
                return
            }
            replaceDisplayedValues(with: candidate)
        }
    }

    init(defaults: (any LedgerPreferenceStorage)? = nil) {
        let defaults = defaults ?? LedgerPreferenceContext.active
        self.defaults = defaults
        values = (try? Self.readStoredValues(from: defaults)) ?? RecordPreferenceValues()
    }

    func reloadFromStorage() {
        guard let loaded = try? Self.readStoredValues(from: defaults) else { return }
        replaceDisplayedValues(with: loaded)
    }

    private func replaceDisplayedValues(with stored: RecordPreferenceValues) {
        guard stored != values else { return }
        isRestoringValues = true
        values = stored
        isRestoringValues = false
    }

    private static func readStoredValues(from defaults: any LedgerPreferenceStorage) throws -> RecordPreferenceValues {
        let key = LedgerLocalPreferenceSnapshot.recordPreferencesKey
        guard let stored = defaults.object(forKey: key) else { return RecordPreferenceValues() }
        guard let data = stored as? Data else {
            throw LedgerLocalPreferenceSnapshot.SnapshotError(code: .invalidStoredType, detail: key)
        }
        var loaded = try JSONDecoder().decode(RecordPreferenceValues.self, from: data)
        var seen: Set<String> = []
        loaded.visibleOptions = loaded.visibleOptions.filter {
            LedgerLocalPreferenceSnapshot.visibleOptionTitles.contains($0) && seen.insert($0).inserted
        }
        if !LedgerLocalPreferenceSnapshot.deletePositions.contains(loaded.deletePosition) {
            loaded.deletePosition = "键盘右下"
        }
        return loaded
    }

    private static func mergeEdit(_ edited: RecordPreferenceValues, previous: RecordPreferenceValues,
                                  into current: RecordPreferenceValues) throws -> RecordPreferenceValues {
        var result = edited
        if previous != current {
            // Compare Codable fields to preserve unrelated settings written by another window.
            // A missing edited field deliberately clears an optional value.
            let previousFields = try recordFields(previous)
            let editedFields = try recordFields(edited)
            var merged = try recordFields(current)
            for key in Set(previousFields.keys).union(editedFields.keys) {
                if (editedFields[key] as? NSObject) != (previousFields[key] as? NSObject) {
                    merged[key] = editedFields[key]
                }
            }
            result = try JSONDecoder().decode(RecordPreferenceValues.self, from: JSONSerialization.data(withJSONObject: merged))
            result.expenseAccounts = mergeAccountChoices(edited.expenseAccounts, previous: previous.expenseAccounts, into: current.expenseAccounts)
            result.incomeAccounts = mergeAccountChoices(edited.incomeAccounts, previous: previous.incomeAccounts, into: current.incomeAccounts)
        }
        // Only SystemIconPreferences owns this field.
        result.systemIconStyle = current.systemIconStyle
        return result
    }

    private static func recordFields(_ record: RecordPreferenceValues) throws -> [String: Any] {
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(record))
        guard let fields = object as? [String: Any] else {
            throw LedgerLocalPreferenceSnapshot.SnapshotError(code: .invalidRecordPreferences,
                                                               detail: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
        }
        return fields
    }

    private static func mergeAccountChoices(_ edited: [String: String], previous: [String: String],
                                            into current: [String: String]) -> [String: String] {
        var result = current
        for book in Set(edited.keys).union(previous.keys) where edited[book] != previous[book] {
            result[book] = edited[book]
        }
        return result
    }

    var hiddenOptions: [String] { ["账户", "标签", "手续费", "优惠", "报销", "图片"].filter { !values.visibleOptions.contains($0) } }
    var keys: [String] {
        let numbers = values.descendingNumbers ? ["7", "8", "9", "4", "5", "6", "1", "2", "3"] : ["1", "2", "3", "4", "5", "6", "7", "8", "9"]
        var result = [numbers[0], numbers[1], numbers[2], values.showsMultiply ? "+ ×" : "+",
                      numbers[3], numbers[4], numbers[5], values.showsMultiply ? "− ÷" : "−",
                      numbers[6], numbers[7], numbers[8], "保存再记", ".", "0", "删除", "完成"]
        if values.deletePosition == "键盘左下" { result.swapAt(12, 14) }
        if values.deletePosition == "键盘右上" { result.swapAt(3, 14) }
        return result
    }
    func accountChoices(_ store: LedgerStore, selectedID: UUID? = nil) -> [LedgerAccount] {
        store.selectableAccounts(for: selectedID, includesHidden: values.allowsHiddenAccounts)
    }
    func recommendedAccount(_ store: LedgerStore, kind: EntryKind, category: String, fallback: UUID?) -> UUID? {
        let available = Set(accountChoices(store).map(\.id))
        let key = store.activeBookID?.uuidString ?? ""
        let preferred = (kind == .income ? values.incomeAccounts : values.expenseAccounts)[key].flatMap(UUID.init(uuidString:))
        if let preferred, available.contains(preferred) { return preferred }
        if values.recommendsCategoryAccount, let id = store.overviewEntries.first(where: { $0.kind == kind && $0.category == category && $0.accountID.map(available.contains) == true })?.accountID { return id }
        if values.recommendsLastAccount, let id = store.overviewEntries.first(where: { $0.kind == kind && $0.accountID.map(available.contains) == true })?.accountID { return id }
        return fallback.flatMap { available.contains($0) ? $0 : nil }
    }
    func suggestedRemarks(_ store: LedgerStore, query: String) -> [String] {
        guard values.automaticRemarks else { return [] }
        var seen: Set<String> = []
        return Array(store.overviewEntries.compactMap { entry -> String? in
            let note = entry.note.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !note.isEmpty, note != query, query.isEmpty || note.localizedCaseInsensitiveContains(query), seen.insert(note).inserted else { return nil }
            return note
        }.prefix(6))
    }
}

@MainActor private final class RecordSettingsNavigation: ObservableObject {
    @Published var page = "记账偏好设置"
    @Published var draggedOption: String?
    init(page: String = "记账偏好设置") { self.page = page }
}

@MainActor private final class RecordSettingsMenuState: ObservableObject { @Published var presented = false }
private struct RecordSettingsChoiceStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12).padding(.vertical, 10).contentShape(Rectangle())
            .background(configuration.isPressed ? Color.primary.opacity(0.06) : .clear)
    }
}
struct RecordSettingsMenu<Label: View, Content: View>: View {
    @ViewBuilder let content: (@escaping () -> Void) -> Content
    @ViewBuilder let label: () -> Label
    @StateObject private var state = RecordSettingsMenuState()
    init(@ViewBuilder content: @escaping (@escaping () -> Void) -> Content, @ViewBuilder label: @escaping () -> Label) { self.content = content; self.label = label }
    var body: some View {
        Button { state.presented = true } label: { label() }.buttonStyle(.plain)
            .popover(isPresented: $state.presented, arrowEdge: .trailing) {
                VStack(alignment: .leading, spacing: 0) { content({ state.presented = false }) }
                    .frame(minWidth: 140).buttonStyle(RecordSettingsChoiceStyle())
            }
    }
}
struct RecordSettingsSwitch: ToggleStyle {
    var onColor: Color? = nil
    var thumbWidth: CGFloat = 19
    var thumbHeight: CGFloat = 19
    var offColor: Color? = nil
    @Environment(\.colorScheme) private var colorScheme
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            Capsule().fill(configuration.isOn ? (onColor ?? (colorScheme == .dark ? Color.white.opacity(0.85) : Color(red: 0.12, green: 0.44, blue: 1))) : (offColor ?? Color(white: colorScheme == .dark ? 0.53 : 0.48)))
                .frame(width: 49, height: 22)
                .overlay(alignment: .leading) { Capsule().fill(.white).frame(width: thumbWidth, height: thumbHeight).padding(.leading, configuration.isOn ? 49 - thumbWidth - 1.5 : 1.5) }
        }.buttonStyle(.plain)
            .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch) }
    }
}

private struct RecordOptionDrop: DropDelegate {
    let target: String
    let preferences: RecordPreferences
    let navigation: RecordSettingsNavigation
    func dropEntered(info: DropInfo) {
        guard let item = navigation.draggedOption, item != target,
              let from = preferences.values.visibleOptions.firstIndex(of: item),
              let to = preferences.values.visibleOptions.firstIndex(of: target) else { return }
        preferences.values.visibleOptions.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
    }
    func performDrop(info: DropInfo) -> Bool { navigation.draggedOption = nil; return true }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
}

struct ReplicaRecordSettings: View {
    @ObservedObject var store: LedgerStore
    @ObservedObject var preferences: RecordPreferences
    let back: () -> Void
    let categories: () -> Void
    let tags: () -> Void
    let accounts: () -> Void
    var embedded = false
    let initialPage: String
    @StateObject private var navigation: RecordSettingsNavigation
    private var embeddedHome: Bool { embedded && navigation.page == initialPage }
    init(store: LedgerStore, preferences: RecordPreferences, back: @escaping () -> Void, categories: @escaping () -> Void, tags: @escaping () -> Void, accounts: @escaping () -> Void, embedded: Bool = false, initialPage: String = "记账偏好设置") {
        self.store = store; self.preferences = preferences
        self.back = back; self.categories = categories; self.tags = tags; self.accounts = accounts
        self.embedded = embedded
        let page = ["记账偏好设置", "记账选项设置", "键盘样式", "资产设置"].contains(initialPage) ? initialPage : "记账偏好设置"
        self.initialPage = page
        _navigation = StateObject(wrappedValue: RecordSettingsNavigation(page: page))
    }
    @Environment(\.colorScheme) private var colorScheme
    private var panel: Color { colorScheme == .dark ? Color(white: 0.11) : Color(nsColor: .textBackgroundColor) }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { if navigation.page == initialPage { back() } else { navigation.page = initialPage } } label: {
                    Image(systemName: "chevron.left").font(.system(size: 17, weight: .medium)).frame(width: 34, height: 34).background(colorScheme == .dark ? Color(white: 0.11) : .clear, in: Circle()).overlay(Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
                }.accessibilityLabel("返回")
                    .opacity(embeddedHome ? 0 : 1).allowsHitTesting(!embeddedHome).accessibilityHidden(embeddedHome)
                Spacer(); Text(navigation.page).font(.system(size: 13, weight: .semibold)); Spacer()
                if navigation.page == "记账选项设置" {
                    Button { navigation.page = "记账偏好设置" } label: { Image(systemName: "checkmark").font(.system(size: 18)).foregroundStyle(.white).frame(width: 34, height: 34).background(Color.primary.opacity(0.12), in: Circle()) }.accessibilityLabel("完成选项设置")
                } else { Color.clear.frame(width: 34, height: 34) }
            }.buttonStyle(.plain).padding(.horizontal, 8).frame(height: 46).offset(y: 2)
            ScrollView {
                if navigation.page == "记账选项设置" { options.padding(.top, 12) }
                else {
                    VStack(spacing: 16) {
                        if navigation.page == "记账偏好设置" { root }
                        else if navigation.page == "键盘样式" { keyboard }
                        else { assets }
                    }.padding(.horizontal, 12).padding(.top, 11).padding(.bottom, 16)
                }
            }
        }.frame(width: embeddedHome ? nil : 616, height: embeddedHome ? nil : 616)
        .frame(maxWidth: embeddedHome ? .infinity : nil, maxHeight: embeddedHome ? .infinity : nil)
        .background(colorScheme == .dark ? Color(white: 0.067) : Color(white: 0.957))
    }
    private var root: some View {
        Group {
            row("分类管理", action: categories)
            row("记账选项设置") { navigation.page = "记账选项设置" }
            row("资产设置") { navigation.page = "资产设置" }
            VStack(spacing: 0) {
                RecordSettingsMenu { close in Button("原地展开") { close(); preferences.values.inlineCategories = true }; Button("弹窗样式") { close(); preferences.values.inlineCategories = false } } label: {
                    rowLabel("记账分类选择样式", subtitle: "可自定义分类选择样式", value: preferences.values.inlineCategories ? "原地展开" : "弹窗样式")
                }
                divider
                Button { navigation.page = "键盘样式" } label: { rowLabel("记账键盘设置") }.buttonStyle(.plain)
            }.background(panel, in: RoundedRectangle(cornerRadius: 22))
            switchRow("自动推荐备注", subtitle: "记账时自动推荐常用备注", binding: flag(\.automaticRemarks))
            switchRow("账单时间", subtitle: "开启后，账单时间显示会精确到分钟", binding: flag(\.preciseTime))
            row("标签管理", action: tags)
        }
    }
    private var keyboard: some View {
        Group {
            menuRow("键盘大小", value: preferences.values.largeKeyboard ? "较大" : "标准") { close in
                Button("标准") { close(); preferences.values.largeKeyboard = false }; Button("较大") { close(); preferences.values.largeKeyboard = true }
            }
            menuRow("数字顺序", value: preferences.values.descendingNumbers ? "降序" : "升序") { close in
                Button("升序") { close(); preferences.values.descendingNumbers = false }; Button("降序") { close(); preferences.values.descendingNumbers = true }
            }
            menuRow("删除键位置", value: preferences.values.deletePosition) { close in
                ForEach(["键盘右下", "键盘左下", "键盘右上"], id: \.self) { value in Button(value) { close(); preferences.values.deletePosition = value } }
            }
            switchRow("显示乘除运算符", binding: flag(\.showsMultiply))
        }
    }
    private var assets: some View {
        Group {
            switchRow("选择账户提醒", subtitle: "开启后，记账时会提示选择账户", binding: flag(\.remindsAccount))
            row("记账账户排序", action: accounts)
            VStack(spacing: 0) {
                preferredAccount("优先支出账户", kind: .expense)
                divider
                preferredAccount("优先收入账户", kind: .income)
            }.background(panel, in: RoundedRectangle(cornerRadius: 22))
            VStack(spacing: 0) {
                switchRow("根据分类推荐账户", binding: flag(\.recommendsCategoryAccount))
                divider
                switchRow("根据上次选择推荐", binding: flag(\.recommendsLastAccount))
            }.background(panel, in: RoundedRectangle(cornerRadius: 22))
            switchRow("记账时可选择隐藏账户", binding: flag(\.allowsHiddenAccounts))
        }
    }
    private func preferredAccount(_ title: String, kind: EntryKind) -> some View {
        let key = store.activeBookID?.uuidString ?? ""
        let selected = (kind == .income ? preferences.values.incomeAccounts : preferences.values.expenseAccounts)[key].flatMap(UUID.init(uuidString:))
        return menuRow(title, subtitle: title + "，具有较高优先级", value: selected.flatMap { id in store.accounts.first(where: { $0.id == id })?.name } ?? "未设置") { close in
            Button("未设置") { close(); if kind == .income { preferences.values.incomeAccounts[key] = nil } else { preferences.values.expenseAccounts[key] = nil } }
            ForEach(preferences.accountChoices(store)) { account in
                Button(account.name) { close(); if kind == .income { preferences.values.incomeAccounts[key] = account.id.uuidString } else { preferences.values.expenseAccounts[key] = account.id.uuidString } }
            }
        }
    }
    private var options: some View {
        VStack(alignment: .leading, spacing: 0) {
            optionHeading("当前可用选项")
            ForEach(preferences.values.visibleOptions, id: \.self) { option in
                optionRow(option, visible: true)
                    .onDrag { navigation.draggedOption = option; return NSItemProvider(object: option as NSString) }
                    .onDrop(of: [UTType.text], delegate: RecordOptionDrop(target: option, preferences: preferences, navigation: navigation))
            }
            optionHeading("已隐藏选项").padding(.top, 12)
            ForEach(preferences.hiddenOptions, id: \.self) { option in optionRow(option, visible: false) }
        }
    }
    private func optionHeading(_ title: String) -> some View { Text(title).font(.system(size: 12)).foregroundStyle(Color.primary.opacity(0.45)).padding(.horizontal, 8).frame(height: 22, alignment: .bottomLeading).padding(.bottom, 4) }
    private func optionRow(_ title: String, visible: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                Button {
                    if visible { preferences.values.visibleOptions.removeAll { $0 == title } }
                    else { preferences.values.visibleOptions.append(title) }
                } label: { Image(systemName: visible ? "minus.circle.fill" : "plus.circle.fill").font(.system(size: 17)).foregroundStyle(visible ? Color.red : Color.green) }.accessibilityLabel((visible ? "隐藏" : "显示") + title)
                Text(title).font(.system(size: 13)); Spacer()
                Image(systemName: "line.3.horizontal").foregroundStyle(Color.primary.opacity(0.5))
            }.buttonStyle(.plain).padding(.horizontal, 15).frame(height: 38)
            divider
        }.background(panel)
    }
    private func flag(_ path: WritableKeyPath<RecordPreferenceValues, Bool>) -> Binding<Bool> { Binding(get: { preferences.values[keyPath: path] }, set: { preferences.values[keyPath: path] = $0 }) }
    private var divider: some View { Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.5).padding(.leading, 15) }
    private func row(_ title: String, action: @escaping () -> Void) -> some View { Button(action: action) { rowLabel(title) }.buttonStyle(.plain).background(panel, in: RoundedRectangle(cornerRadius: 22)) }
    private func menuRow<Content: View>(_ title: String, subtitle: String? = nil, value: String, @ViewBuilder content: @escaping (@escaping () -> Void) -> Content) -> some View {
        RecordSettingsMenu(content: content) { rowLabel(title, subtitle: subtitle, value: value) }.background(panel, in: RoundedRectangle(cornerRadius: 22))
    }
    private func rowLabel(_ title: String, subtitle: String? = nil, value: String? = nil) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) { Text(title).font(.system(size: 14)); if let subtitle { Text(subtitle).font(.system(size: 10)).foregroundStyle(Color.primary.opacity(0.45)) } }
            Spacer(minLength: 8)
            if let value { Text(value).font(.system(size: 13)).foregroundStyle(Color.primary.opacity(0.45)) }
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.primary.opacity(colorScheme == .dark ? 0.35 : 0.14))
        }.foregroundStyle(Color.primary).padding(.horizontal, 15).frame(height: subtitle == nil ? 42 : 49).contentShape(Rectangle())
    }
    private func switchRow(_ title: String, subtitle: String? = nil, binding: Binding<Bool>) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) { Text(title).font(.system(size: 14)); if let subtitle { Text(subtitle).font(.system(size: 10)).foregroundStyle(Color.primary.opacity(0.45)) } }
            Spacer(); Toggle(title, isOn: binding).labelsHidden().toggleStyle(RecordSettingsSwitch()).accessibilityLabel(title)
        }.padding(.horizontal, 15).frame(height: subtitle == nil ? 42 : 49).background(panel, in: RoundedRectangle(cornerRadius: 22))
    }
}
