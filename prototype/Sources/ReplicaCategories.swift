import SwiftUI
import AppKit
import UniformTypeIdentifiers

@MainActor private final class CategoryNavigation: ObservableObject {
    @Published var kind: EntryKind = .expense
    @Published var expanded: Set<UUID> = []
    @Published var archived = false
    @Published var editingID: UUID?
    @Published var editor = false
    @Published var parentID: UUID?
    @Published var name = "米饭"
    @Published var autoName = "米饭"
    @Published var symbol = "餐饮"
    @Published var color = "#FF8D27"
    @Published var toast: String?
    var toastSerial = 0
    @Published var message: String?
    @Published var confirmationID: UUID?
    @Published var confirmation = ""
    @Published var sortParentID: UUID?
    @Published var sortContextName: String?
    @Published var sorting = false
    @Published var draggedCategoryID: UUID?
    @Published var sortDragOffset: CGFloat = 0
    @Published var bulkColorIDs: Set<UUID>?
    @Published var bulkColor = "#FF8D27"
    @Published var hierarchyID: UUID?
    @Published var bulkID: UUID?
    @Published var migrationID: UUID?
    @Published var billsID: UUID?
    @Published var systemIcons = false
    @Published var importing = false
    @Published var localImportBookID: UUID?
    @Published var shareLink = ""
    var initialized = false
}

struct ReplicaCategoryManager: View {
    @ObservedObject var store: LedgerStore
    let close: () -> Void
    var fixedKind: EntryKind? = nil
    var bookID: UUID? = nil
    private var categoryBookID: UUID? { bookID ?? store.activeBookID }
    private var scopedCategories: [LedgerCategory] {
        bookID.map { store.categories(in: $0).filter(\.isOrdinaryEntryCategory) } ?? store.ordinaryEntryCategories
    }
    var embedded = false
    private var embeddedHome: Bool { embedded && !state.editor && !state.sorting && !state.archived && state.bulkID == nil && state.billsID == nil }
    @StateObject private var state = CategoryNavigation()
    @FocusState private var shareLinkFocused: Bool
    @Environment(\.colorScheme) private var scheme
    private var background: Color { Color(white: scheme == .dark ? 0.067 : 0.957) }
    private var card: Color { scheme == .dark ? Color(white: 0.11) : .white }
    private var systemColor: String { state.kind == .expense ? "#FF8D27" : "#299BEF" }
    private var showsImport: Bool { state.importing || state.localImportBookID != nil }
    private var roots: [LedgerCategory] {
        scopedCategories.filter { category in
            guard category.kind == state.kind else { return false }
            if !state.archived { return category.parentID == nil && !category.isArchived }
            return category.isArchived && (category.parentID == nil || !scopedCategories.contains { $0.id == category.parentID && $0.isArchived })
        }.sorted { $0.sortOrder < $1.sortOrder }
    }
    var body: some View {
        Group {
            if let id = state.bulkID {
                ReplicaCategoryBulkEditor(store: store, seedID: id, bookID: bookID, close: { state.bulkID = nil })
            } else if let id = state.billsID {
                ReplicaSearchView(store: store, title: scopedCategories.first { $0.id == id }?.name ?? "分类账单", initialFilter: billsFilter(id), close: { state.billsID = nil }, plainBills: true, browsingWithoutBookSwitch: bookID != nil)
            } else {
                VStack(spacing: 0) {
                    header
                    if state.editor { editor }
                    else if state.sorting { sortList }
                    else {
                        if !state.archived && fixedKind == nil { HStack(spacing: 0) {
                            ForEach([EntryKind.expense, .income]) { kind in
                                Button { state.kind = kind; store.categoryKindDraft = kind } label: { Text(kind.title).font(.system(size: state.kind == kind ? 13 : 11.5, weight: state.kind == kind ? .bold : .regular)).frame(maxWidth: .infinity).frame(height: 26).background(state.kind == kind ? Color.primary.opacity(scheme == .dark ? 0.18 : 0.08) : .clear, in: Capsule()) }.accessibilityLabel("管理" + kind.title + "分类")
                            }
                        }.padding(1).background(Color.primary.opacity(0.12), in: Capsule()).padding(.horizontal, 14).padding(.top, 7).padding(.bottom, 11) }
                        ScrollView {
                            VStack(spacing: 0) {
                                VStack(spacing: 0) {
                                    ForEach(roots) { root in
                                        rootRow(root)
                                        if state.expanded.contains(root.id) { childGrid(root) }
                                        if root.id != roots.last?.id { Rectangle().fill(Color.primary.opacity(0.18)).frame(height: 0.5).overlay { if embedded { Rectangle().fill(Color(white: scheme == .dark ? 0.22 : 0.85)).frame(height: 1) } }.padding(.leading, 15) }
                                    }
                                }.background(card, in: RoundedRectangle(cornerRadius: 20))
                                if !state.archived {
                                    HStack(spacing: 7) {
                                        Button("已归档分类") { state.archived = true; state.expanded = [] }
                                        Text("|").accessibilityHidden(true)
                                        Button("系统图标管理") { state.systemIcons = true }
                                        Text("|").accessibilityHidden(true)
                                        ReplicaNativePopup(label: "分类分享", choices: [
                                            ("生成分享链接", { state.message = "暂不支持生成分类分享链接。" }),
                                            ("导入分类", openShareImport),
                                            ("导入本机分类", openLocalImport)
                                        ]).frame(width: 48, height: 20)
                                            .overlay { Text("分类分享").allowsHitTesting(false) }
                                    }.font(.system(size: 12)).foregroundStyle(.secondary).padding(.top, 18).padding(.bottom, 14)
                                }
                            }.padding(.horizontal, 14).padding(.bottom, 20)
                        }.padding(.top, fixedKind != nil && !state.archived ? 7 : 0)
                    }
                }
            }
        }.frame(width: embeddedHome ? nil : 616, height: embeddedHome ? nil : 616)
        .frame(maxWidth: embeddedHome ? .infinity : nil, maxHeight: embeddedHome ? .infinity : nil)
        .background(background).buttonStyle(.plain)
        .overlay {
            if roots.isEmpty && !state.systemIcons && !state.editor && !state.sorting && state.billsID == nil && state.bulkID == nil {
                GeometryReader { geometry in
                    Text("暂无数据").font(.system(size: 14, weight: .bold)).foregroundStyle(Color(white: scheme == .dark ? 0.35 : 0.6))
                        .position(x: embeddedHome ? geometry.size.width / 2 : 308, y: embeddedHome ? geometry.size.height / 2 - 27 : 281)
                }.allowsHitTesting(false)
            }
        }
        .preference(key: ReplicaSettingsPresentationKey.self, value: embedded && !embeddedHome)
        .allowsHitTesting(state.bulkColorIDs == nil && state.migrationID == nil && !showsImport && !state.systemIcons).accessibilityHidden(state.bulkColorIDs != nil || state.migrationID != nil || showsImport || state.systemIcons)
        .overlay {
            if let ids = state.bulkColorIDs {
                ZStack {
                    Color.black.opacity(0.3).contentShape(Rectangle()).onTapGesture { state.bulkColorIDs = nil }
                    ReplicaCategoryBulkColorPicker(colorHex: $state.bulkColor, systemColor: systemColor, close: { state.bulkColorIDs = nil }, confirm: {
                        if let error = store.recolorCategories(ids, colorHex: state.bulkColor, bookID: bookID) { return error }
                        state.bulkColorIDs = nil;return nil
                    })
                }
            }
        }
        .overlay {
            if let id = state.migrationID { ReplicaCategoryBulkEditor(store: store, seedID: id, bookID: bookID, close: { state.migrationID = nil }, directMigration: true) }
        }
        .overlay {
            if state.systemIcons {
                ReplicaSystemIconCatalogView(close: { state.systemIcons = false },
                    customImage: selectSystemIconImage).frame(width: 616, height: 616).background(background)
            }
        }
        .overlay {
            if state.importing {
                ZStack {
                    Color.clear.contentShape(Rectangle())
                    shareImportPanel.offset(y: 16.5)
                }
            } else if let bookID = state.localImportBookID {
                ZStack {
                    Color.black.opacity(0.25)
                    ReplicaLocalCategoryImportPanel(store: store, bookID: bookID, categoryBookID: self.bookID,
                                                   close: { state.localImportBookID = nil })
                }
            }
        }
        .overlay(alignment: .top) {
            if let text = state.toast {
                ZStack {
                    HStack { Image(systemName: "xmark").font(.system(size: 18, weight: .bold)).foregroundStyle(Color(red: 0.94, green: 0.39, blue: 0.44)).frame(width: 20);Spacer() }.padding(.leading, 10)
                    Text(text.map { String($0) }.joined(separator: String(UnicodeScalar(0x200B)!))).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Color.white.opacity(0.8)).multilineTextAlignment(.center).frame(width: 120)
                }.frame(width: 200, height: 40).background(Color(white: 0.14), in: RoundedRectangle(cornerRadius: 17)).shadow(color: .black.opacity(0.15), radius: 6, y: 2).padding(.top, 28).allowsHitTesting(false).accessibilityElement(children: .ignore).accessibilityLabel(text)
            }
        }
        .onAppear { if !state.initialized { state.initialized = true; state.kind = fixedKind ?? store.categoryKindDraft } }
        .background { ReplicaModalEscapeGuard(active: !showsImport && !state.systemIcons && state.migrationID == nil && state.bulkID == nil && state.billsID == nil && state.hierarchyID == nil && state.bulkColorIDs == nil && state.confirmationID == nil && state.message == nil, cancel: back) }
        .onExitCommand(perform: back)
        .sheet(isPresented: Binding(get: { state.hierarchyID != nil }, set: { if !$0 { state.hierarchyID = nil } })) {
            if let id = state.hierarchyID, let category = scopedCategories.first(where: { $0.id == id }) {
                ReplicaCategoryParentPicker(store: store, category: category, close: { state.hierarchyID = nil }, select: { parentID in
                    if let error = changeParent(category, parentID: parentID) { return error }
                    state.hierarchyID = nil;return nil
                })
            }
        }
        .alert(confirmationTitle, isPresented: Binding(get: { state.confirmationID != nil }, set: { if !$0 { state.confirmationID = nil } })) {
            Button("取消", role: .cancel) { state.confirmationID = nil }
            Button(state.confirmation == "删除" ? "确定删除" : "确定", role: state.confirmation == "删除" ? .destructive : nil, action: confirm)
        } message: {
            if state.confirmation == "归档", let id = state.confirmationID,
               scopedCategories.contains(where: { $0.parentID == id }) {
                Text("归档一级分类时，其包含的二级分类也会同时归档")
            }
        }
        .alert("提示", isPresented: Binding(get: { state.message != nil }, set: { if !$0 { state.message = nil } })) { Button("好") { state.message = nil } } message: { Text(state.message ?? "") }
    }
    private var header: some View {
        HStack {
            if embeddedHome { Color.clear.frame(width: 34, height: 34) } else {
            Button(action: back) { Image(systemName: "chevron.left").font(.system(size: 20)).frame(width: 34, height: 34).background(card, in: Circle()).overlay(Circle().stroke(Color.primary.opacity(0.08), lineWidth: 0.5)) }.accessibilityLabel(state.editor ? "取消编辑分类" : state.sorting ? "返回分类管理" : state.archived ? "返回当前分类" : fixedKind != nil ? "返回" : "关闭分类管理")
                .opacity(embeddedHome ? 0 : 1).allowsHitTesting(!embeddedHome).accessibilityHidden(embeddedHome)
            }
            Spacer()
            if state.editor {
                Button(action: save) { Image(systemName: "checkmark").font(.system(size: 19)).foregroundStyle(.black).frame(width: 34, height: 34).background(Color(red: 0.32, green: 0.72, blue: 0.98), in: Circle()) }.accessibilityLabel("完成分类编辑")
            } else if !state.archived && !state.sorting {
                Button { beginEditor(nil, parent: nil) } label: { Image(systemName: "plus").font(.system(size: 18)).frame(width: 34, height: 34).background(card, in: Circle()).overlay(Circle().stroke(Color.primary.opacity(0.08), lineWidth: 0.5)) }.accessibilityLabel("添加" + state.kind.title + "分类")
            } else { Color.clear.frame(width: 34, height: 34) }
        }.padding(.horizontal, 8).frame(height: embedded ? 47 : 50).overlay { Text(embedded ? "" : pageTitle).font(.system(size: 13, weight: .bold)).offset(x: state.sorting ? -0.5 : 0, y: state.sorting ? -1 : 0).allowsHitTesting(false) }
        .preference(key: ReplicaSettingsHeaderTitleKey.self, value: embedded ? pageTitle : "")
    }
    private var shareImportPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("输入分享链接").font(.system(size: 12, weight: .semibold)).frame(height: 15, alignment: .topLeading).padding(.horizontal, 12)
            Text("请粘贴或输入分享链接").font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color(white: scheme == .dark ? 0.55 : 0.45)).frame(height: 15, alignment: .topLeading).padding(.horizontal, 12).padding(.top, 5)
            TextField("", text: $state.shareLink)
                .textFieldStyle(.plain).font(.system(size: 12, weight: .semibold))
                .overlay(alignment: .leading) {
                    if state.shareLink.isEmpty {
                        Text(verbatim: "https://share.icostapp.com/icons?code=...")
                            .font(.system(size: 12, weight: .semibold)).foregroundStyle(Color(white: scheme == .dark ? 0.55 : 0.45))
                            .lineLimit(1).truncationMode(.tail).frame(maxWidth: .infinity, alignment: .leading)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }.padding(.horizontal, 12)
                .frame(height: 37).background(Color.primary.opacity(scheme == .dark ? 0.14 : 0.08), in: Capsule()).padding(.top, 7)
                .focused($shareLinkFocused).accessibilityLabel("分类分享链接")
                .accessibilityHint("https://share.icostapp.com/icons?code=...").onSubmit(submitShareImport)
            Button("确定", action: submitShareImport).font(.system(size: 12, weight: .semibold))
                .frame(maxWidth: .infinity).frame(height: 37).background(Color.primary.opacity(scheme == .dark ? 0.14 : 0.08), in: Capsule()).padding(.top, 15)
                .accessibilityLabel("确定导入分类")
            Button("取消", action: cancelShareImport).font(.system(size: 12, weight: .semibold))
                .frame(maxWidth: .infinity).frame(height: 37).background(Color.primary.opacity(scheme == .dark ? 0.14 : 0.08), in: Capsule()).padding(.top, 6)
                .accessibilityLabel("取消导入分类")
        }.buttonStyle(.plain).padding(.horizontal, 26.5).padding(.top, 17).padding(.bottom, 26).frame(width: 246)
            .background(Color(white: scheme == .dark ? 0.17 : 0.95), in: RoundedRectangle(cornerRadius: 6))
            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Color(white: scheme == .dark ? 0.7 : 0.6), lineWidth: 1) }
            .shadow(color: .black.opacity(0.65), radius: 6, y: 2)
            .background { ReplicaModalEscapeGuard(active: state.importing, cancel: cancelShareImport) }
            .task {
                shareLinkFocused = false
                try? await Task.sleep(for: .milliseconds(350))
                if state.importing { shareLinkFocused = true }
            }
    }
    private func selectSystemIconImage(_ item: ReferenceIconItem) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .heic, .tiff]
        panel.allowsMultipleSelection = false;panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard values.isRegularFile == true, let size = values.fileSize, size > 0,
                  size <= SystemIconPreferences.maximumImageBytes else { state.message = "请选择8MB以内的有效图片。";return }
            let data = try Data(contentsOf: url)
            guard SystemIconPreferences.shared.setImage(data, for: item.title) else {
                state.message = "图片无法读取或尺寸过大，请选择4096像素以内的单张图片。";return
            }
        } catch { state.message = "图片无法读取，请重新选择。" }
    }

    private func openShareImport() {
        state.shareLink = ""
        // Finish native menu tracking before installing the prompt's text responder.
        DispatchQueue.main.async { state.importing = true }
    }
    private func cancelShareImport() { state.importing = false; state.shareLink = "" }
    private func openLocalImport() {
        let bookID = categoryBookID
        DispatchQueue.main.async { state.localImportBookID = bookID }
    }

    private func submitShareImport() {
        let hasLink = !state.shareLink.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        cancelShareImport()
        // The original's empty submission closes the prompt. Remote import is not implemented.
        if hasLink { state.message = "分享链接需要 iCost 云服务授权。可在分类分享中选择「导入本机分类」导入 JSON。" }
    }
    private var pageTitle: String {
        if state.editor { return state.editingID == nil ? "添加" + state.kind.title + "类型" : "修改类型 \"" + (scopedCategories.first { $0.id == state.editingID }?.name ?? "") + "\"" }
        return state.sorting ? (state.sortParentID == nil ? "一级分类排序" : "[" + (state.sortContextName ?? "") + "] 二级分类排序") : state.archived ? "已归档分类" : "分类管理"
    }
    private func rootRow(_ category: LedgerCategory) -> some View {
        HStack(spacing: 0) {
            Button {
                if state.expanded.contains(category.id) { state.expanded.remove(category.id) } else { state.expanded.insert(category.id) }
            } label: {
                HStack(spacing: 0) {
                    Image(systemName: state.expanded.contains(category.id) ? "arrowtriangle.down.fill" : "arrowtriangle.right.fill").font(.system(size: 7)).foregroundStyle(Color.primary.opacity(0.7)).frame(width: 6)
                    categoryIcon(category, size: 27).padding(.leading, 7)
                    Text(category.name).font(.system(size: 14)).padding(.leading, 10)
                    Spacer(minLength: 0)
                }.frame(height: 49.5).contentShape(Rectangle())
            }.accessibilityLabel("展开分类" + category.name)
            ReplicaNativePopup(label: category.name + "分类操作", choices: categoryActions(category, parent: nil))
                .frame(width: 30, height: 40)
                .overlay { ReplicaIcon(name: "mutiplebooks_more", size: 15.5).foregroundStyle(Color(red: 0.36, green: 0.74, blue: 0.96)).allowsHitTesting(false) }
        }.padding(.leading, 15).padding(.trailing, 6)
    }
    private func childGrid(_ parent: LedgerCategory) -> some View {
        let children = scopedCategories.filter { $0.parentID == parent.id && (state.archived ? $0.isArchived : !$0.isArchived) }.sorted { $0.sortOrder < $1.sortOrder }
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 0) {
            ForEach(children) { category in
                ReplicaNativePopup(label: "二级分类操作" + category.name, choices: categoryActions(category, parent: parent.id))
                    .frame(maxWidth: .infinity).frame(height: 67)
                    .overlay {
                        VStack(spacing: 7) { categoryIcon(category, size: 23, glyphScale: 0.52);Text(category.name).font(.system(size: 10.5, weight: .medium)).lineLimit(1) }.frame(maxWidth: .infinity).frame(height: 67).allowsHitTesting(false)
                    }
                .contextMenu {
                    ForEach(Array(categoryActions(category, parent: parent.id).enumerated()), id: \.offset) { _, item in
                        Button(item.0, role: item.0 == "删除分类" ? .destructive : nil, action: item.1)
                    }
                }
            }
            if !state.archived {
                Button { beginEditor(nil, parent: parent.id) } label: {
                    VStack(spacing: 7) { Image(systemName: "plus").font(.system(size: 14)).frame(width: 23, height: 23).background(Color(white: 0.35), in: Circle()); Text("添加").font(.system(size: 10.5, weight: .medium)) }.frame(maxWidth: .infinity).frame(height: 67).contentShape(Rectangle())
                }.accessibilityLabel("添加" + parent.name + "的二级分类")
            }
        }.padding(.horizontal, 7).background(scheme == .dark ? Color.black.opacity(0.25) : Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 18)).padding(.horizontal, 14).padding(.bottom, 1)
    }
    private func categoryActions(_ category: LedgerCategory, parent: UUID?) -> [(String, () -> Void)] {
        var result: [(String, () -> Void)] = []
        if state.archived {
            result.append(("取消归档", { if let error = store.archiveCategories([category.id], archived: false, bookID: bookID) { state.message = error } }))
        } else {
            result += [
                ("修改", { beginEditor(category, parent: parent) }),
                ("排序", { state.sortParentID = parent;state.sortContextName = parent == nil ? nil : category.name;state.sorting = true }),
                ("归档", { state.confirmationID = category.id;state.confirmation = "归档" }),
                ("查看账单", { state.billsID = category.id }),
                ("迁移数据", { state.migrationID = category.id })
            ]
        }
        if !state.archived {
            if parent == nil {
                result.append(("调整为二级分类", { beginHierarchy(category) }))
                result.append(("批量修改颜色", { state.bulkColorIDs = Set([category.id] + scopedCategories.filter { $0.parentID == category.id }.map(\.id));state.bulkColor = displayColor(category) }))
            }
            else {
                result.append(("调整为一级分类", { state.confirmationID = category.id;state.confirmation = "一级" }))
                result.append(("归属到其他分类", { beginHierarchy(category) }))
            }
        }
        if !state.archived { result.append(("批量编辑", { state.bulkID = category.id })) }
        result.append(("删除分类", {
            if scopedCategories.contains(where: { $0.parentID == category.id }) { showToast("已包含二级分类，无法删除") }
            else { state.confirmationID = category.id;state.confirmation = "删除" }
        }))
        return result
    }
    private func categoryIcon(_ category: LedgerCategory, size: CGFloat, showsChildren: Bool = true, glyphScale: CGFloat = 0.56) -> some View {
        ReplicaIcon(name: ReplicaAssets.categoryIcon(category), size: size * glyphScale, template: !category.symbolName.hasPrefix("emoji_") && !category.symbolName.hasPrefix("color_")).foregroundStyle(.white).frame(width: size, height: size).background(hex(displayColor(category)), in: Circle())
            .overlay(alignment: .bottomTrailing) { if showsChildren && category.parentID == nil && scopedCategories.contains(where: { $0.parentID == category.id && !$0.isArchived }) { Image(systemName: "ellipsis").font(.system(size: 5, weight: .bold)).foregroundStyle(.black).frame(width: 8, height: 8).background(.white, in: Circle()).offset(x: 1, y: 1) } }
    }
    private var editor: some View {
        VStack(spacing: 8) {
            HStack(spacing: 9) {
                ReplicaIcon(name: state.symbol, size: state.symbol.hasPrefix("emoji_") || state.symbol.hasPrefix("color_") ? 28 : 21, template: !state.symbol.hasPrefix("emoji_") && !state.symbol.hasPrefix("color_")).foregroundStyle(.white).frame(width: 39, height: 39).background(hex(state.color), in: RoundedRectangle(cornerRadius: 14))
                TextField("类型名称（不超过8个汉字）", text: $state.name).textFieldStyle(.plain).font(.system(size: 13)).padding(.horizontal, 12).frame(height: 39).background(Color.primary.opacity(0.11), in: RoundedRectangle(cornerRadius: 14)).accessibilityLabel("分类名称")
            }.padding(.horizontal, 10).padding(.vertical, 11).background(card, in: RoundedRectangle(cornerRadius: 17))
            HStack(spacing: 12.5) {
                ReplicaColorWheel(selection: Binding(get: { hex(state.color) }, set: { state.color = colorHex($0) }), label: "自定义分类颜色")
                ForEach([systemColor] + Array(ReferenceBookPresets.configurationColors.dropFirst(3)), id: \.self) { color in
                    Button { state.color = color } label: {
                        Circle().fill(hex(color)).frame(width: 30, height: 30).overlay(Circle().stroke(state.color == color ? .white : .clear, lineWidth: 2).padding(4))
                            .overlay(alignment: .top) { if color == systemColor { Text("系统配色").font(.system(size: 7)).foregroundStyle(.secondary).offset(y: -7) } }
                    }.accessibilityLabel("分类颜色" + color)
                }
            }.padding(.horizontal, 11.5).frame(maxWidth: .infinity, alignment: .leading).frame(height: 54).background(card, in: RoundedRectangle(cornerRadius: 17))
            ReferenceIconPicker(selected: $state.symbol, onSelection: { icon in
                if state.editingID == nil && state.name == state.autoName { state.name = icon.title; state.autoName = icon.title }
            }).frame(maxHeight: .infinity).background(card, in: RoundedRectangle(cornerRadius: 17))
        }.padding(.horizontal, 12).padding(.top, 4).padding(.bottom, 11)
    }
    private func beginEditor(_ category: LedgerCategory?, parent: UUID?) {
        state.editingID = category?.id; state.parentID = parent
        state.name = category?.name ?? "米饭"; state.autoName = "米饭"
        state.symbol = category.map(ReplicaAssets.categoryIcon) ?? "餐饮"
        state.color = category.map(displayColor) ?? systemColor
        state.editor = true
    }
    private func save() {
        store.taxonomyMessage = nil
        store.saveCategory(id: state.editingID, name: state.name, kind: state.kind, parentID: state.parentID, symbolName: state.symbol, colorHex: state.color, bookID: bookID)
        if ["分类已添加。", "分类已更新。"].contains(store.taxonomyMessage ?? "") { if let parent = state.parentID { state.expanded.insert(parent) }; state.editor = false }
        else { state.message = store.taxonomyMessage }
    }
    private var sortList: some View {
        let values = scopedCategories.filter { $0.kind == state.kind && $0.parentID == state.sortParentID && !$0.isArchived }.sorted { $0.sortOrder < $1.sortOrder }
        return ScrollView {
            VStack(spacing: 0) {
                sortSeparator
                ForEach(values) { category in
                    HStack(spacing: 7) {
                        categoryIcon(category, size: 27, showsChildren: false, glyphScale: 0.60)
                        Text(category.name).font(.system(size: 13.5)).offset(x: 0.5);Spacer()
                        Image(systemName: "line.3.horizontal").font(.system(size: 17)).foregroundStyle(Color.primary.opacity(0.48)).offset(x: 2.5)
                    }.padding(.leading, 19.5).padding(.trailing, 15).frame(height: 45.7).contentShape(Rectangle())
                    .accessibilityElement(children: .ignore).accessibilityLabel("排序分类" + category.name)
                    .accessibilityAction(named: Text("向上移动")) { moveCategory(category.id, by: -1) }
                    .accessibilityAction(named: Text("向下移动")) { moveCategory(category.id, by: 1) }
                    .background(state.draggedCategoryID == category.id ? card : .clear)
                    .offset(y: state.draggedCategoryID == category.id ? state.sortDragOffset : 0)
                    .zIndex(state.draggedCategoryID == category.id ? 1 : 0)
                    .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
                        .onChanged { value in
                            state.draggedCategoryID = category.id
                            state.sortDragOffset = value.translation.height
                        }
                        .onEnded { value in
                            state.draggedCategoryID = nil
                            state.sortDragOffset = 0
                            guard let from = values.firstIndex(where: { $0.id == category.id }) else { return }
                            let to = min(values.count - 1, max(0, from + Int((value.translation.height / 45.7).rounded())))
                            if from != to { dropCategory(category.id, at: values[to].id) }
                        })
                    sortSeparator
                }
            }.background(card)
        }.scrollIndicators(.hidden).padding(.top, 7)
    }
    private var sortSeparator: some View { Rectangle().fill(Color.primary.opacity(0.20)).frame(height: 0.5).overlay { Rectangle().fill(Color.primary.opacity(0.20)).frame(height: 1) }.padding(.horizontal, 12.5) }
    private func moveCategory(_ id: UUID, by offset: Int) {
        var ids = scopedCategories.filter { $0.kind == state.kind && $0.parentID == state.sortParentID && !$0.isArchived }.sorted { $0.sortOrder < $1.sortOrder }.map(\.id)
        guard let from = ids.firstIndex(of: id), ids.indices.contains(from + offset) else { return }
        ids.swapAt(from, from + offset)
        state.message = store.saveCategoryOrder(ids, kind: state.kind, parentID: state.sortParentID, bookID: bookID)
    }
    private func dropCategory(_ id: UUID, at target: UUID) {
        var ids = scopedCategories.filter { $0.kind == state.kind && $0.parentID == state.sortParentID && !$0.isArchived }.sorted { $0.sortOrder < $1.sortOrder }.map(\.id)
        guard let from = ids.firstIndex(of: id), let to = ids.firstIndex(of: target), from != to else { return }
        ids.remove(at: from);ids.insert(id, at: to)
        state.message = store.saveCategoryOrder(ids, kind: state.kind, parentID: state.sortParentID, bookID: bookID)
    }
    private func billsFilter(_ id: UUID) -> LedgerSearchFilter { var value = LedgerSearchFilter(); value.categoryIDs = [id]; value.kinds = [state.kind]; if let id = categoryBookID { value.bookIDs = [id] }; return value }
    private func showToast(_ text: String) {
        state.toastSerial += 1;let serial = state.toastSerial;state.toast = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { if state.toastSerial == serial { state.toast = nil } }
    }
    private func beginHierarchy(_ category: LedgerCategory) {
        if scopedCategories.contains(where: { $0.parentID == category.id }) { showToast("已包含二级分类，无法更改");return }
        state.hierarchyID = category.id
    }
    private func changeParent(_ category: LedgerCategory, parentID: UUID?) -> String? {
        store.taxonomyMessage = nil
        store.saveCategory(id: category.id, name: category.name, kind: category.kind, parentID: parentID, symbolName: category.symbolName, colorHex: category.colorHex, bookID: bookID)
        return store.taxonomyMessage == "分类已更新。" ? nil : store.taxonomyMessage ?? "保存分类失败。"
    }
    private var confirmationTitle: String {
        if state.confirmation == "一级" { return "确定将此分类调整为一级分类吗？" }
        if state.confirmation == "删除", let id = state.confirmationID, let category = scopedCategories.first(where: { $0.id == id }) { return "是否确定删除「" + category.name + "」分类" }
        return state.confirmation == "恢复" ? "恢复该分类？" : "归档该分类？"
    }
    private func confirm() {
        guard let id = state.confirmationID else { return }
        state.confirmationID = nil
        if state.confirmation == "删除" { state.message = store.deleteUnusedCategory(id, bookID: bookID) }
        else if state.confirmation == "一级", let category = scopedCategories.first(where: { $0.id == id }) { state.message = changeParent(category, parentID: nil) }
        else {
            let archived = state.confirmation == "归档"
            store.setCategoryArchived(id, archived: archived, bookID: bookID)
            if scopedCategories.first(where: { $0.id == id })?.isArchived != archived { state.message = store.taxonomyMessage }
        }
    }
    private func back() {
        if state.importing { cancelShareImport() }
        else if state.localImportBookID != nil { state.localImportBookID = nil }
        else if state.systemIcons { state.systemIcons = false }
        else if state.migrationID != nil { state.migrationID = nil }
        else if state.bulkColorIDs != nil { state.bulkColorIDs = nil }
        else if state.hierarchyID != nil { state.hierarchyID = nil }
        else if state.bulkID != nil { state.bulkID = nil }
        else if state.billsID != nil { state.billsID = nil }
        else if state.editor { state.editor = false }
        else if state.sorting { state.sorting = false;state.draggedCategoryID = nil }
        else if state.archived { state.archived = false }
        else { close() }
    }
    private func displayColor(_ category: LedgerCategory) -> String {
        if category.colorHex == "#808080" && ReplicaAssets.image(category.symbolName) == nil { return category.kind == .expense ? "#FF8D27" : "#299BEF" }
        return category.colorHex
    }
    private func hex(_ value: String) -> Color { let n = UInt64(value.trimmingCharacters(in: CharacterSet.alphanumerics.inverted), radix: 16) ?? 0xFF8D27; return Color(red: Double((n >> 16) & 255)/255, green: Double((n >> 8) & 255)/255, blue: Double(n & 255)/255) }
    private func colorHex(_ value: Color) -> String { guard let color = NSColor(value).usingColorSpace(.sRGB) else { return systemColor }; return String(format: "#%02X%02X%02X", Int((min(1,max(0,color.redComponent))*255).rounded()), Int((min(1,max(0,color.greenComponent))*255).rounded()), Int((min(1,max(0,color.blueComponent))*255).rounded())) }
}

@MainActor private final class LocalCategoryImportState: ObservableObject {
    @Published var source = ""
    @Published var staged: [LedgerCategory]?
    @Published var error: String?
}

private struct ReplicaLocalCategoryImportPanel: View {
    @ObservedObject var store: LedgerStore
    let bookID: UUID
    var categoryBookID: UUID? = nil
    let close: () -> Void
    @StateObject private var state = LocalCategoryImportState()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("导入本机分类").font(.headline)
            if let book = store.books.first(where: { $0.id == bookID }) {
                Text("目标账本 · \(book.name)").foregroundStyle(.secondary)
            }
            if let staged = state.staged {
                Text("\(staged.count) 个分类待导入")
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(staged) { category in
                            HStack {
                                Text(category.name)
                                Spacer()
                                Text(category.kind.title).foregroundStyle(.secondary)
                            }.padding(.leading, category.parentID == nil ? 0 : 14)
                        }
                    }
                }.frame(height: 144)
            } else {
                Text("粘贴 ApolloCost 分类 JSON。").foregroundStyle(.secondary)
                TextEditor(text: $state.source)
                    .font(.system(.body, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(6).frame(height: 110)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                    .accessibilityLabel("本机分类 JSON")
                Text(verbatim: #"{"version":1,"categories":[{"name":"示例分类","kind":"expense","children":["示例子类"]}]}"#)
                    .font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
            }
            if let error = state.error { Text(error).foregroundStyle(.red) }
            HStack {
                Button("取消", action: close)
                Spacer()
                if state.staged != nil {
                    Button("返回编辑") { state.staged = nil; state.error = nil }
                    Button("确定导入", action: commit).buttonStyle(.borderedProminent)
                } else {
                    Button("预览导入", action: preview).buttonStyle(.borderedProminent)
                }
            }.buttonStyle(.bordered)
        }
        .padding(20).frame(width: 384)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Color.primary.opacity(0.12)) }
        .shadow(color: .black.opacity(0.22), radius: 16, y: 5)
        .background { ReplicaModalEscapeGuard(active: true, cancel: close) }
        .onExitCommand(perform: close)
    }

    private func preview() {
        do {
            guard bookID == (categoryBookID ?? store.activeBookID),
                  store.books.contains(where: { $0.id == bookID && !$0.isArchived }) else {
                state.error = "目标账本已切换，请关闭后重试。"
                return
            }
            state.staged = try LedgerLocalCategoryImport.stage(state.source, bookID: bookID, existing: store.categories(in: bookID))
            state.error = nil
        } catch {
            state.error = error.localizedDescription
        }
    }

    private func commit() {
        state.error = store.importLocalCategories(state.source, expectedBookID: bookID, categoryBookID: categoryBookID)
        if state.error == nil { close() }
    }
}


@MainActor private final class CategoryParentNavigation: ObservableObject {
    @Published var message: String?
}

private struct ReplicaCategoryParentPicker: View {
    @ObservedObject var store: LedgerStore
    let category: LedgerCategory
    let close: () -> Void
    let select: (UUID) -> String?
    @StateObject private var state = CategoryParentNavigation()
    @Environment(\.colorScheme) private var scheme
    private var card: Color { scheme == .dark ? Color(white: 0.11) : .white }
    private var candidates: [LedgerCategory] {
        store.categories(in: category.bookID).filter {
            $0.isOrdinaryEntryCategory && $0.parentID == nil && !$0.isArchived && $0.kind == category.kind && $0.id != category.id
        }.sorted { $0.sortOrder < $1.sortOrder }
    }
    private func color(_ category: LedgerCategory) -> Color {
        let fallback = category.kind == .expense ? "#FF8D27" : "#299BEF"
        let value = category.colorHex == "#808080" ? fallback : category.colorHex
        let n = UInt64(value.trimmingCharacters(in: CharacterSet.alphanumerics.inverted), radix: 16) ?? 0xFF8D27
        return Color(red: Double((n >> 16) & 255)/255, green: Double((n >> 8) & 255)/255, blue: Double(n & 255)/255)
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: close) { ReplicaIcon(name: "filter_record_close", size: 16).frame(width: 28, height: 34).offset(y: 2) }.accessibilityLabel("取消调整分类层级")
                Spacer();Color.clear.frame(width: 28, height: 34)
            }.padding(.horizontal, 10).frame(height: 38).overlay { Text("选择一级分类").font(.system(size: 13, weight: .bold)).offset(y: 2).allowsHitTesting(false) }
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(candidates) { parent in
                        parentRow(parent)
                        if parent.id != candidates.last?.id { Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 0.5).padding(.leading, 15) }
                    }
                    if candidates.isEmpty { Text("暂无数据").font(.system(size: 13)).foregroundStyle(.secondary).padding(.top, 20) }
                }
            }.scrollIndicators(.hidden)
        }.frame(width: 385, height: 660).background(card, in: RoundedRectangle(cornerRadius: 17)).buttonStyle(.plain)
            .background { ReplicaModalEscapeGuard(active: state.message == nil, cancel: close) }.onExitCommand(perform: close)
            .alert("提示", isPresented: Binding(get: { state.message != nil }, set: { if !$0 { state.message = nil } })) { Button("好") { state.message = nil } } message: { Text(state.message ?? "") }
    }
    private func parentRow(_ parent: LedgerCategory) -> some View {
        Button { state.message = select(parent.id) } label: {
            HStack(spacing: 8) {
                parentIcon(parent)
                Text(parent.name).font(.system(size: 13, weight: .semibold))
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 10)).foregroundStyle(.secondary)
            }.padding(.horizontal, 15).frame(height: 50).contentShape(Rectangle())
        }.accessibilityLabel("归属到一级分类" + parent.name)
    }
    private func parentIcon(_ parent: LedgerCategory) -> some View {
        let template = !parent.symbolName.hasPrefix("emoji_") && !parent.symbolName.hasPrefix("color_")
        return ReplicaIcon(name: ReplicaAssets.categoryIcon(parent), size: 16, template: template)
            .foregroundStyle(.white).frame(width: 27, height: 27).background(color(parent), in: Circle())
    }

}

@MainActor private final class CategoryBulkColorNavigation: ObservableObject {
    @Published var error: String?
}

struct ReplicaCategoryBulkColorPicker: View {
    @Binding var colorHex: String
    let systemColor: String
    let close: () -> Void
    let confirm: () -> String?
    var title = "批量修改颜色"
    var accessibilityPrefix = "批量分类颜色"
    var showsSystemCaption = true
    @StateObject private var state = CategoryBulkColorNavigation()
    @Environment(\.colorScheme) private var scheme
    private var colors: [String] { showsSystemCaption ? [systemColor] + Array(ReferenceBookPresets.configurationColors.dropFirst(3)) : Array(ReferenceBookPresets.configurationColors.dropFirst(3)) }
    private var surface: Color { scheme == .dark ? Color(white: 0.11) : .white }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: close) { ReplicaIcon(name: "filter_record_close", size: 18).frame(width: 28, height: 34) }.accessibilityLabel("取消" + accessibilityPrefix)
                Spacer()
                Button("完成") { state.error = confirm() }.font(.system(size: 14, weight: .semibold)).foregroundStyle(.blue).frame(width: 40, height: 34).accessibilityLabel("完成" + accessibilityPrefix)
            }.padding(.horizontal, 10).frame(height: 38).overlay { Text(title).font(.system(size: 13, weight: .bold)).allowsHitTesting(false) }.offset(y: 4)
            ScrollView(.horizontal) {
                HStack(spacing: 12) {
                    ReplicaColorWheel(selection: Binding(get: { paint(colorHex) }, set: { colorHex = hex($0) }), label: "自定义" + accessibilityPrefix)
                        .overlay { if showsSystemCaption ? colorHex != systemColor : !colors.contains(colorHex) { Circle().fill(paint(colorHex)).frame(width: 24, height: 24).allowsHitTesting(false) } }
                    ForEach(colors, id: \.self) { value in palette(value) }
                }.frame(height: 54)
            }.scrollIndicators(.hidden).padding(.leading, 20).padding(.trailing, 12)
        }.padding(.bottom, 3).frame(width: 309, height: 95).background(surface, in: RoundedRectangle(cornerRadius: 20)).buttonStyle(.plain)
            .background { ReplicaModalEscapeGuard(active: state.error == nil, cancel: close) }.onExitCommand(perform: close)
            .alert("提示", isPresented: Binding(get: { state.error != nil }, set: { if !$0 { state.error = nil } })) { Button("好") { state.error = nil } } message: { Text(state.error ?? "") }
    }
    private func palette(_ value: String) -> some View {
        Button { colorHex = value } label: {
            Circle().fill(paint(value)).frame(width: value == systemColor ? 31 : 30, height: value == systemColor ? 31 : 30)
                .overlay { if colorHex == value && (!showsSystemCaption || value == systemColor) { Circle().stroke(.white, lineWidth: 2).padding(4) } }
                .overlay(alignment: .top) { if showsSystemCaption && value == systemColor { Text("系统配色").font(.system(size: 7)).foregroundStyle(.secondary).offset(y: -7) } }
        }.accessibilityLabel(accessibilityPrefix + value)
    }
    private func paint(_ value: String) -> Color {
        let n = UInt64(value.trimmingCharacters(in: CharacterSet.alphanumerics.inverted), radix: 16) ?? 0xFF8D27
        return Color(red: Double((n >> 16) & 255)/255, green: Double((n >> 8) & 255)/255, blue: Double(n & 255)/255)
    }
    private func hex(_ value: Color) -> String {
        guard let c = NSColor(value).usingColorSpace(.sRGB) else { return systemColor }
        return String(format: "#%02X%02X%02X", Int((min(1,max(0,c.redComponent))*255).rounded()), Int((min(1,max(0,c.greenComponent))*255).rounded()), Int((min(1,max(0,c.blueComponent))*255).rounded()))
    }
}

@MainActor private final class CategoryBulkNavigation: ObservableObject {
    @Published var selected: Set<UUID> = []
    @Published var expanded: Set<UUID> = []
    @Published var operationMenu = false
    @Published var bills = false
    @Published var panel: String?
    @Published var confirmation: String?
    @Published var targetID: UUID?
    @Published var color = "#FF8D27"
    @Published var message: String?
    @Published var toast: String?
    var toastSerial = 0
    var archiveInsteadID: UUID?
    @Published var operationCode = ""
    @Published var enteredCode = ""
    @Published var protectedOperation: String?
    var kind: EntryKind = .expense
    var initialized = false
}

private struct ReplicaCategoryBulkEditor: View {
    @ObservedObject var store: LedgerStore
    let seedID: UUID
    var bookID: UUID? = nil
    private var categoryBookID: UUID? { bookID ?? store.activeBookID }
    private var scopedCategories: [LedgerCategory] {
        bookID.map { store.categories(in: $0).filter(\.isOrdinaryEntryCategory) } ?? store.ordinaryEntryCategories
    }
    let close: () -> Void
    var directMigration = false
    @StateObject private var state = CategoryBulkNavigation()
    @Environment(\.colorScheme) private var scheme
    private var kind: EntryKind { scopedCategories.first { $0.id == seedID }?.kind ?? state.kind }
    private var choices: [LedgerCategory] { scopedCategories.filter { $0.kind == kind && !$0.isArchived }.sorted { $0.sortOrder < $1.sortOrder } }
    private var roots: [LedgerCategory] { choices.filter { $0.parentID == nil } }
    private var card: Color { Color(white: scheme == .dark ? 0.11 : 1) }
    private var background: Color { Color(white: scheme == .dark ? 0.067 : 0.957) }
    private var selectionTitle: String { state.selected.isEmpty ? "批量编辑" : "已选中\(state.selected.count)个分类" }
    private var systemColor: String { kind == .expense ? "#FF8D27" : "#299BEF" }
    private func children(_ root: LedgerCategory) -> [LedgerCategory] { choices.filter { $0.parentID == root.id } }
    private func tree(_ root: LedgerCategory) -> Set<UUID> { Set([root.id] + children(root).map(\.id)) }
    var body: some View {
        Group {
            if directMigration { Color.clear }
            else if state.bills { ReplicaSearchView(store: store, title: "账单", initialFilter: billsFilter, close: { state.bills = false }, plainBills: true, plainBillsBack: true, browsingWithoutBookSwitch: bookID != nil) }
            else { VStack(spacing: 0) {
                header
                ScrollView { LazyVStack(spacing: 8) { ForEach(roots) { root in group(root) } }.padding(.horizontal, 14).padding(.top, 8).padding(.bottom, 14) }
            } }
        }.frame(width: 616, height: 616).background(directMigration ? Color.clear : background).buttonStyle(.plain)
        .allowsHitTesting(state.panel == nil && state.protectedOperation == nil && !state.operationMenu).accessibilityHidden(state.panel != nil || state.protectedOperation != nil || state.operationMenu)
        .overlay { if let panel = state.panel { panelContent(panel) } }
        .overlay { if state.protectedOperation != nil { operationCodePanel.buttonStyle(.plain) } }
        .onAppear {
            guard !state.initialized else { return };state.initialized = true
            if let seed = choices.first(where: { $0.id == seedID }) {
                state.kind = seed.kind
                if seed.parentID == nil { state.selected = tree(seed);state.expanded.insert(seed.id) }
                else { state.selected = [seed.id];if let parent = seed.parentID { state.expanded.insert(parent) } }
            }
            if directMigration { state.panel = "migrate" }
        }
        .background { ReplicaModalEscapeGuard(active: state.confirmation == nil && state.message == nil, cancel: escape) }
        .onExitCommand(perform: escape)
        .overlay { if state.operationMenu { operationMenuPanel.buttonStyle(.plain) } }
        .overlay(alignment: .top) { if let text = state.toast { ReplicaCategoryGuardToast(text: text).padding(.top, 28) } }
        .alert(confirmationTitle, isPresented: Binding(get: { state.confirmation != nil }, set: { if !$0 { state.confirmation = nil } })) {
            Button("取消", role: .cancel) { state.confirmation = nil;if directMigration { close() } }
            Button(["archive", "archiveInstead"].contains(state.confirmation ?? "") ? "确定归档" : state.confirmation == "delete" ? "确定删除" : "确定", role: state.confirmation == "delete" ? .destructive : nil) { confirm() }
        } message: { if state.confirmation == "archive" { Text("确定归档已选的 \(state.selected.count) 个分类吗？\n归档一级分类时，其包含的二级分类也会同时归档") } else if state.confirmation == "archiveInstead" { Text("该分类下存在已归档的二级分类，无法删除，是否执行归档操作？") } }
        .alert("提示", isPresented: Binding(get: { state.message != nil }, set: { if !$0 { state.message = nil } })) { Button("好") { state.message = nil } } message: { Text(state.message ?? "") }
    }
    private func panelContent(_ panel: String) -> some View {
        ZStack {
            Color.black.opacity(0.3).contentShape(Rectangle()).onTapGesture { dismissPanel() }
            if panel == "color" {
                ReplicaCategoryBulkColorPicker(colorHex: $state.color, systemColor: systemColor, close: { state.panel = nil }, confirm: {
                    let error = store.recolorCategories(state.selected, colorHex: state.color, bookID: bookID)
                    if error == nil { state.panel = nil;state.selected = [] };return error
                })
            } else {
                ReplicaCategoryPanel(store: store, kind: kind, selectedID: roots.first?.id, selectedName: "", allowsManage: false, presentsParentCategory: false, title: "选择迁移分类", close: dismissPanel, manage: {}, confirm: { category in
                    state.targetID = category.id;state.panel = nil;state.confirmation = "migrate";return nil
                })
            }
        }
    }
    private var header: some View {
        HStack {
            Button(action: close) { Image(systemName: "xmark").font(.system(size: 18)).frame(width: 34, height: 34).background(card, in: Circle()) }.accessibilityLabel("关闭分类批量编辑")
            Spacer()
            Button { if !state.selected.isEmpty { state.operationMenu = true } } label: { Text("操作").font(.system(size: 12, weight: .semibold)).frame(width: 48, height: 34).background(card, in: Capsule()) }.accessibilityLabel("分类批量操作")
        }.padding(.horizontal, 8).frame(height: 50).overlay {
            ReplicaNativePopup(label: selectionTitle, choices: [("选择全部", { state.selected = Set(choices.map(\.id)) }), ("取消全部", { state.selected = [] })])
                .frame(width: 160, height: 34).overlay {
                    HStack(spacing: 3) { Text(selectionTitle).font(.system(size: 13, weight: .bold));Image(systemName: "arrowtriangle.down.fill").font(.system(size: 6)) }.allowsHitTesting(false)
                }

        }
    }
    private func group(_ root: LedgerCategory) -> some View {
        VStack(spacing: 0) {
            rootRow(root)
            if state.expanded.contains(root.id) && !children(root).isEmpty {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 0) {
                    ForEach(children(root)) { child in childCell(child) }
                }.padding(.horizontal, 7).background(scheme == .dark ? Color.black.opacity(0.25) : Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 18)).padding(.horizontal, 12).padding(.bottom, 6)
            }
        }.background(card, in: RoundedRectangle(cornerRadius: 20))
    }
    private func rootRow(_ root: LedgerCategory) -> some View {
        HStack(spacing: 7) {
            Button { toggle(root.id, in: &state.expanded) } label: { Image(systemName: state.expanded.contains(root.id) ? "arrowtriangle.down.fill" : "arrowtriangle.right.fill").font(.system(size: 7)).foregroundStyle(.secondary).frame(width: 6, height: 40) }.accessibilityLabel("展开批量分类" + root.name)
            icon(root, size: 27)
            Button { toggle(root.id, in: &state.selected) } label: { HStack(spacing: 4) { check(state.selected.contains(root.id), size: 12);Text(root.name).font(.system(size: 13, weight: .bold));Spacer() }.contentShape(Rectangle()) }.accessibilityLabel("选择分类" + root.name).accessibilityValue(state.selected.contains(root.id) ? "已选择" : "未选择")
            if !children(root).isEmpty {
                Button { let ids = tree(root);if ids.isSubset(of: state.selected) { state.selected.subtract(ids) } else { state.selected.formUnion(ids) } } label: { check(tree(root).isSubset(of: state.selected), size: 12).frame(width: 32, height: 40) }.accessibilityLabel("选择整组分类" + root.name)
            }
        }.padding(.leading, 16).padding(.trailing, 5).frame(height: 50)
    }
    private func childCell(_ child: LedgerCategory) -> some View {
        Button { toggle(child.id, in: &state.selected) } label: {
            VStack(spacing: 7) { icon(child, size: 23);HStack(spacing: 3) { check(state.selected.contains(child.id), size: 10);Text(child.name).font(.system(size: 10.5, weight: .medium)).lineLimit(1) } }.frame(maxWidth: .infinity).frame(height: 67).contentShape(Rectangle())
        }.accessibilityLabel("选择分类" + child.name).accessibilityValue(state.selected.contains(child.id) ? "已选择" : "未选择")
    }
    private func icon(_ category: LedgerCategory, size: CGFloat) -> some View {
        ReplicaIcon(name: ReplicaAssets.categoryIcon(category), size: size * 0.56, template: !category.symbolName.hasPrefix("emoji_") && !category.symbolName.hasPrefix("color_")).foregroundStyle(.white).frame(width: size, height: size).background(hex(category.colorHex == "#808080" ? systemColor : category.colorHex), in: Circle())
    }
    private func check(_ selected: Bool, size: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 2).fill(selected ? Color.accentColor : .clear).overlay(RoundedRectangle(cornerRadius: 2).stroke(selected ? Color.clear : Color.secondary, lineWidth: 1)).overlay { if selected { Image(systemName: "checkmark").font(.system(size: size * 0.65, weight: .bold)).foregroundStyle(.white) } }.frame(width: size, height: size)
    }
    private var billsFilter: LedgerSearchFilter {
        var filter = LedgerSearchFilter();filter.bookIDs = Set([categoryBookID].compactMap { $0 })
        let names = Set(choices.filter { state.selected.contains($0.id) }.map(\.name))
        filter.entryIDs = Set(store.searchDocument.entries.filter { entry in
            entry.bookID == categoryBookID && entry.kind == kind && (entry.categoryID.map(state.selected.contains) == true || entry.splitLines.contains { $0.categoryID.map(state.selected.contains) == true } || (entry.categoryID == nil && names.contains(entry.category)))
        }.map(\.id));return filter
    }
    private var confirmationTitle: String {
        switch state.confirmation {
        case "archive": return "批量归档"
        case "archiveInstead": return "提示"
        case "delete": return "确定删除已选的 \(state.selected.count) 个分类吗？"
        case "migrate": return "确定将「\(migrationSourceTitle)」的数据迁移到「\(scopedCategories.first { $0.id == state.targetID }?.name ?? "")」？"
        default: return ""
        }
    }
    private var migrationSourceTitle: String {
        if directMigration { return scopedCategories.first { $0.id == seedID }?.name ?? selectionTitle }
        return state.selected.count == 1 ? scopedCategories.first { state.selected.contains($0.id) }?.name ?? selectionTitle : selectionTitle
    }
    private func dismissPanel() { state.panel = nil;if directMigration { close() } }
    private func confirm() {
        let operation = state.confirmation;state.confirmation = nil
        if operation == "archive" { finish(store.archiveCategories(state.selected, bookID: bookID)) }
        else if operation == "archiveInstead", let id = state.archiveInsteadID { finish(store.archiveCategories([id], bookID: bookID)) }
        else if let operation { state.operationCode = String(Int.random(in: 1000...9999));state.enteredCode = "";state.protectedOperation = operation }
    }
    private var operationMenuPanel: some View {
        ZStack {
            Color.black.opacity(0.3).contentShape(Rectangle()).onTapGesture { state.operationMenu = false }
            VStack(spacing: 6) {
                ForEach(Array(["查看账单", "迁移数据", "批量修改颜色", "批量归档", "批量删除", "取消"].enumerated()), id: \.offset) { index, title in
                    Button { state.operationMenu = false;chooseOperation(index) } label: {
                        Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(index == 4 ? Color(red: 0.98, green: 0.45, blue: 0.48) : Color.primary).frame(width: 228, height: 28).background(index == 4 ? Color(red: 0.36, green: 0.18, blue: 0.19) : Color.primary.opacity(scheme == .dark ? 0.17 : 0.09), in: Capsule())
                    }.accessibilityLabel(title)
                }
            }.padding(16).background(Color(white: scheme == .dark ? 0.14 : 0.94), in: RoundedRectangle(cornerRadius: 26)).overlay(RoundedRectangle(cornerRadius: 26).stroke(Color.primary.opacity(0.06), lineWidth: 0.5))
        }
    }
    private func chooseOperation(_ action: Int) {
        switch action {
        case 0: state.bills = true
        case 1: state.panel = "migrate"
        case 2: state.color = systemColor;state.panel = "color"
        case 3: state.confirmation = "archive"
        case 4:
            if let error = store.categoryDeletionError(state.selected, bookID: bookID) {
                if error == "该分类下存在已归档的二级分类，无法删除，是否执行归档操作？" {
                    state.archiveInsteadID = scopedCategories.first { root in state.selected.contains(root.id) && scopedCategories.contains { $0.parentID == root.id && $0.isArchived } }?.id
                    state.confirmation = "archiveInstead"
                } else { showGuard(error) }
            } else { state.confirmation = "delete" }
        default: break
        }
    }
    private var operationCodePanel: some View {
        ZStack {
            Color.black.opacity(0.3)
            VStack(alignment: .leading, spacing: 0) {
                Text("提示").font(.system(size: 13, weight: .bold)).padding(.top, 15)
                Text("请输入【\(state.operationCode)】来执行此次操作，该操作不可逆，请注意谨慎操作").font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 175, alignment: .leading).fixedSize(horizontal: false, vertical: true).padding(.top, 5)
                TextField(state.operationCode, text: $state.enteredCode).textFieldStyle(.plain).font(.system(size: 13, weight: .bold)).multilineTextAlignment(.center).frame(width: 192, height: 37).background(Color.primary.opacity(0.13), in: Capsule()).padding(.leading, -11).padding(.top, 8).accessibilityLabel("执行操作确认数字")
                Button { executeProtected() } label: { Text("执行").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color(red: 0.94, green: 0.37, blue: 0.41)).frame(width: 192, height: 37).background(Color.primary.opacity(0.13), in: Capsule()) }.padding(.leading, -11).padding(.top, 15).keyboardShortcut(.defaultAction)
                Button { state.protectedOperation = nil;if directMigration { close() } } label: { Text("取消").font(.system(size: 13, weight: .semibold)).frame(width: 192, height: 37).background(Color.primary.opacity(0.13), in: Capsule()) }.padding(.leading, -11).padding(.top, 6)
                Spacer(minLength: 0)
            }.padding(.leading, 38).frame(width: 247, height: 233, alignment: .topLeading).background(Color(white: scheme == .dark ? 0.15 : 0.94), in: RoundedRectangle(cornerRadius: 6)).overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.7), lineWidth: 1)).shadow(color: .black.opacity(0.4), radius: 16, y: 9).offset(y: 16)
        }
    }
    private func showGuard(_ text: String) {
        state.toastSerial += 1;let serial = state.toastSerial;state.toast = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { if state.toastSerial == serial { state.toast = nil } }
    }
    private func executeProtected() {
        guard state.enteredCode == state.operationCode else { return }
        let operation = state.protectedOperation;state.protectedOperation = nil
        if operation == "delete" { finish(store.deleteUnusedCategories(state.selected, bookID: bookID)) }
        else if let target = state.targetID { finish(store.migrateCategoryRecords(state.selected, to: target, bookID: bookID)) }
    }
    private func finish(_ error: String?) { if let error { state.message = error } else { state.selected = [];if directMigration { close() } } }
    private func escape() {
        if directMigration { close();return }
        if state.operationMenu { state.operationMenu = false }
        else if state.protectedOperation != nil { state.protectedOperation = nil }
        else if state.panel != nil { state.panel = nil }
        else if state.bills { state.bills = false }
        else { close() }
    }
    private func toggle(_ id: UUID, in values: inout Set<UUID>) { if values.contains(id) { values.remove(id) } else { values.insert(id) } }
    private func hex(_ value: String) -> Color { let n = UInt64(value.trimmingCharacters(in: CharacterSet.alphanumerics.inverted), radix: 16) ?? 0xFF8D27;return Color(red: Double((n >> 16) & 255)/255, green: Double((n >> 8) & 255)/255, blue: Double(n & 255)/255) }
}

private struct ReplicaCategoryGuardToast: View {
    let text: String
    var body: some View {
        ZStack {
            HStack { Image(systemName: "xmark").font(.system(size: 18, weight: .bold)).foregroundStyle(Color(red: 0.94, green: 0.39, blue: 0.44)).frame(width: 20);Spacer() }.padding(.leading, 10)
            Text(text.map { String($0) }.joined(separator: String(UnicodeScalar(0x200B)!))).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Color.white.opacity(0.8)).multilineTextAlignment(.center).frame(width: 120)
        }.frame(width: 200, height: 40).background(Color(white: 0.14), in: RoundedRectangle(cornerRadius: 17)).shadow(color: .black.opacity(0.15), radius: 6, y: 2).allowsHitTesting(false).accessibilityElement(children: .ignore).accessibilityLabel(text)
    }
}
