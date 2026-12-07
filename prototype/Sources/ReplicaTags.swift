import SwiftUI
import UniformTypeIdentifiers

@MainActor private final class TagManagerNavigation: ObservableObject {
    @Published var archived = false
    @Published var addMenu = false
    @Published var activeTag: LedgerTag?
    @Published var collapsed: Set<String> = []
    @Published var editor: String?
    @Published var editingID: UUID?
    @Published var originalGroup: String?
    @Published var name = ""
    @Published var color = "#FF8D27"
    @Published var group: String?
    @Published var customColor = true
    @Published var error: String?
    @Published var pendingArchive: UUID?
    @Published var pendingDelete: UUID?
    @Published var sortingGroup: String?
    @Published var sortsGroups = false
    @Published var sortKeys: [String] = []
    @Published var draggedSortKey: String?
    @Published var pendingGroupDelete: String?
    @Published var billsID: UUID?
}

struct ReplicaTagManager: View {
    @ObservedObject var store: LedgerStore
    let close: () -> Void
    var rootBackTitle: String? = nil
    var defaultGroupTitle: String? = nil
    var embedded = false
    private var embeddedHome: Bool { embedded && !state.archived && state.sortingGroup == nil }
    @Environment(\.colorScheme) private var scheme
    @StateObject private var state = TagManagerNavigation()
    @FocusState private var nameFocused: Bool
    private var background: Color { Color(white: scheme == .dark ? 0.067 : 0.957) }
    private var card: Color { scheme == .dark ? Color(white: 0.11) : .white }
    private var secondary: Color { Color.primary.opacity(0.48) }
    private var visible: [LedgerTag] { store.tags.filter { ($0.isArchived == true) == state.archived }.sorted { $0.sortOrder < $1.sortOrder } }
    private var ungroupedTitle: String { defaultGroupTitle ?? "未分组" }
    private var groups: [String] {
        let ordered: [String]
        if state.archived { ordered = Array(Set(visible.map { $0.groupName ?? "" })).sorted() }
        else { ordered = (visible.contains { $0.groupName == nil } ? [""] : []) + store.currentTagGroups }
        guard defaultGroupTitle != nil else { return ordered }
        return ordered.filter { !$0.isEmpty } + ordered.filter(\.isEmpty)
    }
    private let colors = ["#FF8D27", "#FFCC46", "#53AFF0", "#007AFF", "#5856D6", "#EF3D69", "#BE73DB", "#A28B65", "#5D6870", "#8E8E93", "#DFAAA4"]
    var body: some View {
        Group {
            if let id = state.billsID {
                ReplicaSearchView(store: store, title: store.tags.first { $0.id == id }?.name ?? "标签账单", initialFilter: billsFilter(id), close: { state.billsID = nil })
            } else {
                VStack(spacing: 0) {
                    header
                    if state.sortingGroup != nil { sorting }
                    else {
                        ScrollView {
                            VStack(spacing: 0) {
                                if !state.archived {
                                    HStack {
                                        Text("开启标签").font(.system(size: 13))
                                        Spacer()
                                        Toggle("开启标签", isOn: Binding(get: { store.activeBook?.tagsEnabled != false }, set: { state.error = store.setTagsEnabled($0) })).labelsHidden().toggleStyle(RecordSettingsSwitch(onColor: Color(red: 0.33, green: 0.74, blue: 0.98), thumbWidth: 30))
                                    }.padding(.horizontal, 15).frame(maxWidth: .infinity).frame(height: 38).background(card, in: RoundedRectangle(cornerRadius: 12)).padding(.bottom, 10)
                                }
                                ForEach(groups, id: \.self) { key in groupSection(key) }
                                if !state.archived {
                                    Button { state.archived = true } label: { Text("已归档标签 ›").font(.system(size: 11)).foregroundStyle(secondary) }.padding(.top, 13).padding(.bottom, 15)
                                }
                            }.padding(.horizontal, 14).padding(.top, 7)
                        }
                    }
                }.frame(width: embeddedHome ? nil : 616, height: embeddedHome ? nil : 616)
                .frame(maxWidth: embeddedHome ? .infinity : nil, maxHeight: embeddedHome ? .infinity : nil).background(background)
                .overlay { if state.archived && visible.isEmpty { Text("暂无数据").font(.system(size: 14, weight: .bold)).foregroundStyle(Color(white: scheme == .dark ? 0.35 : 0.6)).position(x: 308, y: 281) } }
                .allowsHitTesting(state.editor == nil).accessibilityHidden(state.editor != nil)
                .overlay {
                    if state.editor != nil { ZStack { Color.black.opacity(0.3).contentShape(Rectangle()).onTapGesture { state.editor = nil }; editor } }
                }
            }
        }.buttonStyle(.plain)
        .preference(key: ReplicaSettingsPresentationKey.self, value: embedded && (state.editor != nil || state.activeTag != nil || state.billsID != nil || state.sortingGroup != nil))
        .popover(item: $state.activeTag) { tag in tagActions(tag) }
        .background { ReplicaModalEscapeGuard(active: state.billsID == nil && state.error == nil && state.pendingArchive == nil && state.pendingDelete == nil && state.pendingGroupDelete == nil, cancel: back) }
        .onExitCommand(perform: back)
        .alert("提示", isPresented: Binding(get: { state.error != nil }, set: { if !$0 { state.error = nil } })) { Button("好") { state.error = nil } } message: { Text(state.error ?? "") }
        .alert("提示", isPresented: Binding(get: { state.pendingArchive != nil || state.pendingDelete != nil }, set: { if !$0 { state.pendingArchive = nil; state.pendingDelete = nil } })) {
            Button("取消", role: .cancel) { state.pendingArchive = nil; state.pendingDelete = nil }
            Button("确定", role: state.pendingDelete == nil ? nil : .destructive) {
                if let id = state.pendingArchive { state.error = store.setTagArchived(id, archived: true) }
                if let id = state.pendingDelete { state.error = store.deleteUnusedTag(id) }
                state.pendingArchive = nil; state.pendingDelete = nil
            }
        } message: { Text(state.pendingDelete == nil ? "确定归档该标签？" : "确定删除该标签？") }
        .alert("删除分组", isPresented: Binding(get: { state.pendingGroupDelete != nil }, set: { if !$0 { state.pendingGroupDelete = nil } })) {
            Button("取消", role: .cancel) { state.pendingGroupDelete = nil }
            Button("确定删除", role: .destructive) { if let group = state.pendingGroupDelete { state.error = store.deleteTagGroup(group) };state.pendingGroupDelete = nil }
        } message: { Text("该分组下包含标签，如果删除该分组，所包含的标签将被归属到默认分组中，请确定是否执行删除？") }
    }
    private var header: some View {
        HStack {
            if embeddedHome { Color.clear.frame(width: 34, height: 34) } else {
            Button(action: back) { Image(systemName: "chevron.left").font(.system(size: 20)).frame(width: 34, height: 34).background(card, in: Circle()).overlay(Circle().stroke(Color.primary.opacity(0.08), lineWidth: 0.5)) }.accessibilityLabel(state.archived ? "返回标签管理" : state.sortingGroup != nil ? "返回标签管理" : (rootBackTitle ?? "关闭标签管理"))
                .opacity(embeddedHome ? 0 : 1).allowsHitTesting(!embeddedHome).accessibilityHidden(embeddedHome)
            }
            Spacer()
            if state.sortingGroup != nil {
                ReplicaSaveDisc(label: "完成标签排序", action: saveSort).frame(width: 34, height: 34)
            } else if !state.archived {
                Button { state.addMenu = true } label: {
                    Text("添加").font(.system(size: 14, weight: .semibold)).foregroundStyle(.blue).frame(width: 34, height: 34).background(card, in: Circle()).overlay(Circle().stroke(Color.primary.opacity(0.08), lineWidth: 0.5))
                }.accessibilityLabel("添加标签或分组")
                    .popover(isPresented: $state.addMenu) {
                        VStack(alignment: .leading, spacing: 0) {
                            Button("添加标签") { state.addMenu = false; beginTag(nil, group: nil) }.frame(maxWidth: .infinity, alignment: .leading).frame(height: 34)
                            Divider()
                            Button("添加分组") { state.addMenu = false; beginGroup(nil) }.frame(maxWidth: .infinity, alignment: .leading).frame(height: 34)
                        }.buttonStyle(.plain).padding(.horizontal, 14).frame(width: 140)
                    }
            } else { Color.clear.frame(width: 34, height: 34) }
        }.padding(.horizontal, 8).frame(height: 50)
        .overlay { Text(state.archived ? "已归档标签" : state.sortingGroup != nil ? (state.sortsGroups ? "分组排序" : "标签排序") : "标签管理").font(.system(size: 13, weight: .bold)).opacity(embedded ? 0 : 1).accessibilityHidden(embedded).offset(y: -1).allowsHitTesting(false) }
        .preference(key: ReplicaSettingsHeaderTitleKey.self, value: embedded ? (state.archived ? "已归档标签" : state.sortingGroup != nil ? "标签排序" : "标签管理") : "")
    }
    private func groupSection(_ key: String) -> some View {
        let members = visible.filter { ($0.groupName ?? "") == key }
        return VStack(spacing: 0) {
            HStack {
                Button {
                    if state.collapsed.contains(key) { state.collapsed.remove(key) } else { state.collapsed.insert(key) }
                } label: { HStack(spacing: 5) { Text("\(key.isEmpty ? ungroupedTitle : key)(\(members.count))"); Image(systemName: state.collapsed.contains(key) ? "chevron.right" : "chevron.down").font(.system(size: 9)); Spacer() }.contentShape(Rectangle()) }.accessibilityLabel("标签分组" + (key.isEmpty ? ungroupedTitle : key))
                if !state.archived && !(key.isEmpty && defaultGroupTitle != nil) {
                    ReplicaNativePopup(label: "标签分组" + key + "的操作", choices: groupActions(key, members: members))
                        .frame(width: 25, height: 28).overlay { Image(systemName: "ellipsis").offset(x: -1.5).foregroundStyle(secondary).allowsHitTesting(false) }
                }
            }.font(.system(size: 13, weight: .semibold)).foregroundStyle(secondary).padding(.horizontal, 4).frame(height: 30)
            if !state.collapsed.contains(key) {
                ReplicaTagFlowLayout(spacing: 8) {
                    ForEach(members) { tag in
                        Button { state.activeTag = tag } label: {
                            Text(tag.name).font(.system(size: 13, weight: .semibold)).lineLimit(1).foregroundStyle(hex(tag.colorHex)).padding(.horizontal, 5).frame(height: 23).background(hex(tag.colorHex).opacity(0.14), in: RoundedRectangle(cornerRadius: 5))
                        }.accessibilityLabel("管理标签" + tag.name)
                    }
                    if !state.archived { Button { beginTag(nil, group: key.isEmpty ? nil : key) } label: { Text("+添加").font(.system(size: 13, weight: .semibold)).foregroundStyle(secondary).padding(.horizontal, 5).frame(height: 23).overlay(RoundedRectangle(cornerRadius: 5).stroke(secondary, lineWidth: 0.75)) }.accessibilityLabel("添加到标签分组" + (key.isEmpty ? ungroupedTitle : key)) }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.vertical, 9).background(card, in: RoundedRectangle(cornerRadius: 12))
            }
        }.padding(.bottom, 10)
    }
    private func groupActions(_ key: String, members: [LedgerTag]) -> [(String, () -> Void)] {
        var result: [(String, () -> Void)] = []
        if !key.isEmpty { result.append(("修改", { beginGroup(key) })) }
        result.append(("排序", { beginSort(group: nil) }))
        if !key.isEmpty { result.append(("删除", { if members.isEmpty { state.error = store.deleteTagGroup(key) } else { state.pendingGroupDelete = key } })) }
        return result
    }
    private func tagActions(_ tag: LedgerTag) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if state.archived { tagAction("恢复") { state.error = store.setTagArchived(tag.id, archived: false) } }
            else {
                tagAction("修改") { beginTag(tag, group: tag.groupName) }
                tagAction("排序") { beginSort(group: tag.groupName ?? "") }
                tagAction("查看账单") { state.billsID = tag.id }
                Menu("移动到分组") {
                    if defaultGroupTitle == nil {
                        Button(ungroupedTitle) { state.activeTag = nil; state.error = store.saveTag(id: tag.id, name: tag.name, colorHex: tag.colorHex) }
                    }
                    ForEach(store.currentTagGroups, id: \.self) { group in Button(group) { state.activeTag = nil; state.error = store.saveTag(id: tag.id, name: tag.name, groupName: group, colorHex: tag.colorHex) } }
                    if defaultGroupTitle != nil {
                        Button(ungroupedTitle) { state.activeTag = nil; state.error = store.saveTag(id: tag.id, name: tag.name, colorHex: tag.colorHex) }
                    }
                }.menuStyle(.borderlessButton).padding(.vertical, 8)
                tagAction("归档") { state.pendingArchive = tag.id }
            }
            tagAction("删除", destructive: true) { state.pendingDelete = tag.id }
        }.padding(.horizontal, 14).frame(width: 160).buttonStyle(.plain)
    }
    private func tagAction(_ title: String, destructive: Bool = false, action: @escaping () -> Void) -> some View {
        Button { state.activeTag = nil; action() } label: { Text(title).foregroundStyle(destructive ? Color.red : Color.primary).frame(maxWidth: .infinity, alignment: .leading).frame(height: 34).contentShape(Rectangle()) }
    }
    private var editor: some View {
        VStack(spacing: 0) {
            HStack {
                Button { state.editor = nil } label: { ReplicaIcon(name: "filter_record_close", size: 18).offset(y: 1) }.accessibilityLabel("取消编辑标签").frame(width: 28, alignment: .leading)
                Spacer()
                Button("完成", action: saveEditor).font(.system(size: 14, weight: .semibold)).foregroundStyle(.blue).frame(width: 32, alignment: .trailing)
            }.padding(.horizontal, 16).frame(height: 42)
                .overlay { Text(state.editor ?? "").font(.system(size: 14, weight: .semibold)).allowsHitTesting(false) }.offset(y: 3)
            TextField(state.editor?.contains("分组") == true ? "请输入分组名称" : "请输入标签名称", text: $state.name).textFieldStyle(.plain).font(.system(size: 13)).focused($nameFocused).onSubmit(saveEditor).accessibilityLabel("标签或分组名称").padding(.horizontal, 11).frame(height: 35).background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10)).padding(.horizontal, 14).padding(.top, 4)
            if state.editor?.contains("分组") != true {
                HStack {
                    Text("标签颜色").font(.system(size: 9, weight: .semibold)).foregroundStyle(secondary)
                    Spacer()
                    HStack(spacing: 0) { ForEach([false, true], id: \.self) { custom in Button { state.customColor = custom; if !custom { state.color = "#808080" } } label: { Text(custom ? "自定义颜色" : "系统配色").font(.system(size: 10, weight: .semibold)).frame(width: 61, height: 18).background(state.customColor == custom ? Color.primary.opacity(0.13) : .clear, in: Capsule()) } } }.background(Color.primary.opacity(0.12), in: Capsule())
                }.padding(.horizontal, 18).padding(.top, 10).padding(.bottom, 7)
                if state.customColor {
                    ScrollView(.horizontal) {
                        HStack(spacing: 12) {
                            ReplicaColorWheel(selection: Binding(get: { hex(state.color) }, set: { state.color = colorHex($0) }), label: "自定义标签颜色")
                            ForEach(colors, id: \.self) { color in Button { state.color = color } label: { Circle().fill(hex(color)).frame(width: 31, height: 31).overlay { if state.color == color { Circle().stroke(.white, lineWidth: 2).padding(4) } } }.accessibilityLabel("标签颜色" + color) }
                        }.padding(.horizontal, 7)
                    }.scrollIndicators(.hidden).frame(height: 34).clipped().padding(.horizontal, 12)
                } else { Color.clear.frame(height: 34) }
            }
        }.padding(.bottom, 14).frame(width: 308).background(card, in: RoundedRectangle(cornerRadius: 20))
            .onAppear { DispatchQueue.main.async { nameFocused = true } }
    }
    private var sorting: some View {
        ScrollView {
            VStack(spacing: 0) {
                Rectangle().fill(Color.primary.opacity(0.30)).frame(height: 1).padding(.horizontal, 15)
                ForEach(state.sortKeys, id: \.self) { key in
                    HStack {
                        Text(sortTitle(key)).font(.system(size: 13))
                        Spacer()
                        Image(systemName: "line.3.horizontal").font(.system(size: 17)).foregroundStyle(secondary).offset(x: 1)
                    }.padding(.horizontal, 15).frame(height: key == state.sortKeys.first ? 38.75 : 39.5).contentShape(Rectangle())
                    .accessibilityElement(children: .ignore).accessibilityLabel("排序" + sortTitle(key))
                    .accessibilityAction(named: Text("向上移动")) { moveSort(key, by: -1) }
                    .accessibilityAction(named: Text("向下移动")) { moveSort(key, by: 1) }
                    .onDrag { state.draggedSortKey = key;return NSItemProvider(object: key as NSString) }
                    .onDrop(of: [UTType.text], delegate: TagSortDrop(target: key, navigation: state))
                    Rectangle().fill(Color.primary.opacity(0.30)).frame(height: 1).padding(.horizontal, 15)
                }
            }.background(card)
        }.scrollIndicators(.hidden).offset(y: -0.75)
    }
    private func beginSort(group: String?) {
        state.sortsGroups = group == nil;state.sortingGroup = group ?? ""
        state.sortKeys = group == nil ? store.currentTagGroups : visible.filter { ($0.groupName ?? "") == group }.map { $0.id.uuidString }
    }
    private func sortTitle(_ key: String) -> String { state.sortsGroups ? key : store.tags.first { $0.id.uuidString == key }?.name ?? "" }
    private func moveSort(_ key: String, by offset: Int) {
        guard let index = state.sortKeys.firstIndex(of: key), state.sortKeys.indices.contains(index + offset) else { return }
        state.sortKeys.swapAt(index, index + offset)
    }
    private func saveSort() {
        if state.sortsGroups { state.error = store.saveTagGroupOrder(state.sortKeys) }
        else { state.error = store.saveTagOrder(state.sortKeys.compactMap(UUID.init(uuidString:)), groupName: state.sortingGroup?.isEmpty == false ? state.sortingGroup : nil) }
        if state.error == nil { state.sortingGroup = nil;state.draggedSortKey = nil }
    }
    private func beginTag(_ tag: LedgerTag?, group: String?) {
        state.editingID = tag?.id; state.group = group; state.name = tag?.name ?? ""; state.color = tag?.colorHex ?? "#FF8D27"; state.customColor = state.color != "#808080"; state.editor = tag == nil ? "添加标签" : "修改标签"
    }
    private func beginGroup(_ group: String?) { state.originalGroup = group; state.name = group ?? ""; state.editor = group == nil ? "添加分组" : "修改分组" }
    private func saveEditor() {
        if state.editor?.contains("分组") == true { state.error = store.saveTagGroup(original: state.originalGroup, name: state.name) }
        else { state.error = store.saveTag(id: state.editingID, name: state.name, groupName: state.group, colorHex: state.color) }
        if state.error == nil { state.editor = nil }
    }
    private func back() { if state.editor != nil { state.editor = nil } else if state.sortingGroup != nil { state.sortingGroup = nil } else if state.archived { state.archived = false } else { close() } }
    private func billsFilter(_ id: UUID) -> LedgerSearchFilter { var filter = LedgerSearchFilter(); filter.bookIDs = Set([store.activeBookID].compactMap { $0 }); filter.tagIDs = [id]; return filter }
    private func hex(_ value: String) -> Color { let n = UInt64(value.dropFirst(), radix: 16) ?? 0x808080; return Color(red: Double((n >> 16) & 255)/255, green: Double((n >> 8) & 255)/255, blue: Double(n & 255)/255) }
    private func colorHex(_ value: Color) -> String { let rgb = NSColor(value).usingColorSpace(.sRGB) ?? .gray; func channel(_ v: CGFloat) -> Int { Int((min(1, max(0, v)) * 255).rounded()) }; return String(format: "#%02X%02X%02X", channel(rgb.redComponent), channel(rgb.greenComponent), channel(rgb.blueComponent)) }
}

private struct TagSortDrop: DropDelegate {
    let target: String
    let navigation: TagManagerNavigation
    func dropEntered(info: DropInfo) {
        guard let item = navigation.draggedSortKey, item != target, let from = navigation.sortKeys.firstIndex(of: item), let to = navigation.sortKeys.firstIndex(of: target) else { return }
        navigation.sortKeys.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
    }
    func performDrop(info: DropInfo) -> Bool { navigation.draggedSortKey = nil;return true }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
}

struct ReplicaRecordTagLabels: View {
    let ids: [UUID]
    let tags: [LedgerTag]
    private var selected: [LedgerTag] { ids.compactMap { id in tags.first { $0.id == id } } }
    var body: some View {
        ForEach(selected) { tag in
            Text("#" + tag.name).font(.system(size: 10)).lineLimit(1)
                .foregroundStyle(color(tag.colorHex)).accessibilityLabel("标签#" + tag.name)
        }
    }
    private func color(_ hex: String) -> Color {
        let value = UInt64(hex.dropFirst(), radix: 16) ?? 0x808080
        return Color(red: Double((value >> 16) & 255) / 255, green: Double((value >> 8) & 255) / 255, blue: Double(value & 255) / 255)
    }
}
