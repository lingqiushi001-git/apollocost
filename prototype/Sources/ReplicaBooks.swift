import SwiftUI

@MainActor private final class BookManagerNavigation: ObservableObject {
    @Published var selectedID: UUID?
    @Published var editingID: UUID?
    @Published var showsEditor = false
    @Published var showsTypes = false
    @Published var presetIndex = 0
    @Published var showsArchived = false
    @Published var name = ""
    @Published var symbol = "lightbulb"
    @Published var color = "#FFCC46"
    @Published var message: String?
    @Published var confirmation: String?
    @Published var showsCategories = false
    @Published var showsCurrency = false
    @Published var deleteCode: String?
    @Published var deleteInput = ""
    var taxonomyOriginBookID: UUID?
}

struct ReplicaBookManager: View {
    @ObservedObject var store: LedgerStore
    var close: (() -> Void)? = nil
    var embedded = false
    private var embeddedHome: Bool { embedded && navigation.selectedID == nil && !navigation.showsEditor && !navigation.showsArchived }
    @Environment(\.colorScheme) private var scheme
    @StateObject private var navigation = BookManagerNavigation()
    @FocusState private var deleteFocused: Bool
    private var background: Color { Color(white: scheme == .dark ? 0.067 : 0.95) }
    private var card: Color { scheme == .dark ? Color(white: 0.12) : .white }
    private var selected: LedgerBook? { store.books.first { $0.id == navigation.selectedID } }
    private var visible: [LedgerBook] { store.books.filter { $0.isArchived == navigation.showsArchived }.sorted { $0.sortOrder < $1.sortOrder } }

    var body: some View {
        VStack(spacing: 0) {
            header
            if navigation.showsEditor { editor }
            else if let book = selected { actions(book) }
            else { grid }
        }
        .frame(width: embeddedHome ? nil : 616, height: embeddedHome ? nil : 616)
        .frame(maxWidth: embeddedHome ? .infinity : nil, maxHeight: embeddedHome ? .infinity : nil).background(background)
        .buttonStyle(.plain)
        .allowsHitTesting(!navigation.showsTypes && !navigation.showsCategories && !navigation.showsCurrency && navigation.deleteCode == nil).accessibilityHidden(navigation.showsTypes || navigation.showsCategories || navigation.showsCurrency || navigation.deleteCode != nil)
        .overlay {
            if navigation.showsTypes {
                ZStack {
                    Color.black.opacity(0.3).contentShape(Rectangle()).onTapGesture { navigation.showsTypes = false }
                    VStack(spacing: 0) {
                        HStack {
                            Button { navigation.showsTypes = false } label: { ReplicaIcon(name: "filter_record_close", size: 14) }.frame(width: 28).accessibilityLabel("关闭账本类型")
                            Spacer(); Text("选择账本类型").font(.system(size: 13, weight: .bold)); Spacer(); Color.clear.frame(width: 28)
                        }.padding(.horizontal, 12).frame(height: 39)
                        ScrollView {
                            VStack(spacing: 0) {
                                ForEach(ReferenceBookPresets.titles.indices, id: \.self) { index in
                                    Button { navigation.presetIndex = index; navigation.showsTypes = false; beginEditor(nil) } label: {
                                        HStack(spacing: 8) {
                                            ReplicaBookIcon(symbol: ReferenceBookPresets.symbols[index], size: 18).foregroundStyle(.white).frame(width: 28, height: 28).background(hex(ReferenceBookPresets.colors[index]), in: Circle())
                                            VStack(alignment: .leading, spacing: 1) {
                                                Text(ReferenceBookPresets.titles[index]).font(.system(size: 13, weight: .bold))
                                                Text(ReferenceBookPresets.descriptions[index]).font(.system(size: 11)).foregroundStyle(.secondary)
                                            }
                                            Spacer(); Image(systemName: "chevron.right").font(.system(size: 11)).foregroundStyle(.secondary)
                                        }.padding(.horizontal, 15).frame(height: 49.5).contentShape(Rectangle())
                                    }.accessibilityLabel(ReferenceBookPresets.titles[index])
                                    Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 0.5).padding(.leading, 15)
                                }
                            }
                        }.frame(height: 367)
                    }.padding(.bottom, 5).frame(width: 385).background(card, in: RoundedRectangle(cornerRadius: 20)).buttonStyle(.plain)
                }
            }
        }
        .overlay { if navigation.showsCategories { ReplicaCategoryManager(store: store, close: closeCategories) } }
        .overlay {
            if navigation.showsCurrency, let book = selected {
                ZStack {
                    Color.black.opacity(0.3).contentShape(Rectangle()).onTapGesture { navigation.showsCurrency = false }
                    ReplicaCurrencyPanel(selectedCode: book.currencyCode, showsSelection: false, rate: { code in
                        let value = store.cachedCurrencyRate(code); return value.isEmpty ? "—" : value
                    }, close: { navigation.showsCurrency = false }, select: { code in
                        navigation.showsCurrency = false
                        if code != book.currencyCode { navigation.message = "当前支持人民币账本，其他本位币尚未开放。" }
                    })
                }
            }
        }
        .overlay {
            if let code = navigation.deleteCode {
                ZStack {
                    Color.clear.contentShape(Rectangle())
                    deleteVerification(code).offset(y: 16.5)
                }
            }
        }
        .background { ReplicaModalEscapeGuard(active: !navigation.showsCategories && !navigation.showsCurrency && navigation.confirmation == nil && navigation.message == nil && navigation.deleteCode == nil, cancel: back) }
        .onExitCommand(perform: back)
        .alert(navigation.confirmation == "删除" ? "是否确定删除该账本" : "提示", isPresented: Binding(get: { navigation.confirmation != nil }, set: { if !$0 { navigation.confirmation = nil } })) {
            Button("取消", role: .cancel) { navigation.confirmation = nil }
            Button(navigation.confirmation == "删除" ? "确定删除" : "确定", role: navigation.confirmation == "删除" ? .destructive : nil) { confirm() }
        } message: { Text(confirmationText) }
        .alert("提示", isPresented: Binding(get: { navigation.message != nil }, set: { if !$0 { navigation.message = nil } })) {
            Button("好") { navigation.message = nil }
        } message: { Text(navigation.message ?? "") }
    }

    private func deleteVerification(_ code: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("提示").font(.system(size: 12, weight: .semibold)).frame(height: 15, alignment: .topLeading).padding(.horizontal, 12).offset(y: -3)
            Text("此操作将会同时删除账本和账单记录，请输入【\(code)】来执行此次操作")
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(Color(.sRGB, white: scheme == .dark ? 0.55 : 0.45, opacity: 1))
                .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                .frame(height: 41, alignment: .topLeading).padding(.horizontal, 12).padding(.top, 5).offset(y: -3)
            TextField(code, text: $navigation.deleteInput).textFieldStyle(.plain)
                .font(.system(size: 12, weight: .semibold)).multilineTextAlignment(.center).focused($deleteFocused)
                .frame(height: 37).background(Color.primary.opacity(scheme == .dark ? 0.14 : 0.08), in: Capsule()).padding(.top, 10)
                .accessibilityLabel("删除账本校验码").onSubmit(performVerifiedDelete)
            Button("执行", action: performVerifiedDelete).font(.system(size: 12, weight: .semibold)).foregroundStyle(.red)
                .frame(maxWidth: .infinity).frame(height: 37).background(Color.primary.opacity(scheme == .dark ? 0.14 : 0.08), in: Capsule()).padding(.top, 15)
                .accessibilityLabel("执行删除账本")
            Button("取消") { navigation.deleteCode = nil; navigation.deleteInput = "" }.font(.system(size: 12, weight: .semibold))
                .frame(maxWidth: .infinity).frame(height: 37).background(Color.primary.opacity(scheme == .dark ? 0.14 : 0.08), in: Capsule()).padding(.top, 7)
                .accessibilityLabel("取消账本二次删除")
        }.buttonStyle(.plain).padding(.horizontal, 26.5).padding(.top, 17).padding(.bottom, 26).frame(width: 246)
            .background(Color(white: scheme == .dark ? 0.17 : 0.95), in: RoundedRectangle(cornerRadius: 6))
            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Color(.sRGB, white: scheme == .dark ? 0.7 : 0.6, opacity: 1), lineWidth: 1) }
            .shadow(color: .black.opacity(0.65), radius: 6, y: 2)
            .background { ReplicaModalEscapeGuard(active: navigation.deleteCode != nil, cancel: { navigation.deleteCode = nil; navigation.deleteInput = "" }) }
            .task(id: code) {
                deleteFocused = false
                try? await Task.sleep(for: .milliseconds(350))
                if navigation.deleteCode == code { deleteFocused = true }
            }
    }

    private func performVerifiedDelete() {
        guard let code = navigation.deleteCode, let book = selected else { return }
        let matches = navigation.deleteInput == code
        navigation.deleteCode = nil; navigation.deleteInput = ""
        guard matches else { return }
        navigation.message = store.deleteBook(book.id)
        if navigation.message == nil { navigation.selectedID = nil }
    }

    private var header: some View {
        HStack(spacing: 0) {
            Button(action: back) {
                Image(systemName: navigation.selectedID == nil && !navigation.showsEditor && !navigation.showsArchived ? "xmark" : "chevron.left")
                    .font(.system(size: 17, weight: .regular)).frame(width: 34, height: 34)
                    .background(card, in: Circle()).overlay(Circle().stroke(Color.primary.opacity(0.05), lineWidth: 1))
            }.accessibilityLabel(navigation.selectedID == nil && !navigation.showsEditor && !navigation.showsArchived ? "关闭我的账本" : "返回我的账本")
                .opacity(embeddedHome ? 0 : 1).allowsHitTesting(!embeddedHome).accessibilityHidden(embeddedHome)
            Spacer()
            Color.clear.frame(width: 1, height: 1)
            Spacer()
            if navigation.showsEditor {
                Button(action: saveEditor) { Image(systemName: "checkmark").font(.system(size: 19)).foregroundStyle(.black).frame(width: 34, height: 34).background(Color(red: 0.32, green: 0.72, blue: 0.98), in: Circle()) }
                    .accessibilityLabel("完成配置账本")
            } else if selected == nil && !navigation.showsArchived {
                HStack(spacing: 0) {
                    Button { navigation.showsTypes = true } label: { Image(systemName: "plus").font(.system(size: 18)).offset(x: -1.5).frame(width: 35, height: 34) }.accessibilityLabel("添加账本")
                    ReplicaNativePopup(label: "更多账本操作", choices: [("已归档账本", { navigation.showsArchived = true })])
                        .frame(width: 40, height: 34).overlay { HStack(spacing: 3) { ForEach(0..<3, id: \.self) { _ in Circle().frame(width: 3, height: 3) } }.offset(x: 2.5).allowsHitTesting(false) }
                }.background(card, in: Capsule()).overlay(Capsule().stroke(Color.primary.opacity(0.05), lineWidth: 1))
            } else { Color.clear.frame(width: 34, height: 34) }
        }.padding(.horizontal, 8).frame(height: 50)
        .overlay { Text(navigation.showsEditor ? "配置账本" : selected?.name ?? (navigation.showsArchived ? "已归档账本" : "我的账本")).font(.system(size: 13, weight: .bold)).lineLimit(1).allowsHitTesting(false) }
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 11.5) {
                ForEach(visible) { book in
                    ZStack(alignment: .topTrailing) {
                        Button {
                            if navigation.showsArchived { navigation.selectedID = book.id }
                            else {
                                store.selectBook(book.id)
                                if store.activeBookID == book.id { finish() }
                                else { navigation.message = store.storageMessage }
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 9) {
                                bookIcon(book, size: 29)
                                Text(book.name).font(.system(size: 12.5, weight: .bold)).lineLimit(1)
                            }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).frame(height: 77).contentShape(Rectangle())
                        }.accessibilityLabel("切换账本" + book.name)
                        Button { navigation.selectedID = book.id } label: { ReplicaIcon(name: "mutiplebooks_more", size: 17).foregroundStyle(Color(red: 0.36, green: 0.74, blue: 0.96)).offset(x: -1, y: 4).frame(width: 38, height: 37) }
                            .accessibilityLabel(book.name + "的操作")
                        if store.activeBookID == book.id {
                            Group {
                                if let image = ReplicaAssets.image("mutiplebooks_selected") { Image(nsImage: image).resizable().renderingMode(.template).frame(width: 12, height: 12) }
                                else { Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)) }
                            }.foregroundStyle(Color(red: 0.36, green: 0.74, blue: 0.96)).padding(.trailing, 14.5).padding(.top, 53).allowsHitTesting(false)
                        }
                    }.background(card, in: RoundedRectangle(cornerRadius: 17))
                }
            }.padding(.horizontal, 14).padding(.top, 7).padding(.bottom, 16)
            if visible.isEmpty { Text("暂无账本").font(.system(size: 13)).foregroundStyle(.secondary).padding(.top, 50) }
        }
    }

    private func actions(_ book: LedgerBook) -> some View {
        ScrollView {
            VStack(spacing: 15.5) {
                HStack(spacing: 12) { bookIcon(book, size: 29); Text(book.name).font(.system(size: 13)); Spacer() }.padding(.horizontal, 12).frame(height: 50).background(card, in: RoundedRectangle(cornerRadius: 17)).padding(.horizontal, 1.5).padding(.bottom, -4)
                VStack(spacing: 0) {
                    actionRow("编辑账本") { beginEditor(book) }
                    Rectangle().fill(Color.primary.opacity(0.06)).frame(height: 0.5).padding(.leading, 16)
                    actionRow("分类管理") {
                        navigation.taxonomyOriginBookID = store.activeBookID
                        if store.activeBookID != book.id { store.selectBook(book.id) }
                        if store.activeBookID == book.id { navigation.showsCategories = true }
                        else { navigation.message = store.storageMessage }
                    }
                }.background(card, in: RoundedRectangle(cornerRadius: 18))
                Button { navigation.showsCurrency = true } label: {
                    HStack(spacing: 4) { Text("账本货币"); Spacer(); Text(LedgerCurrency.name(book.currencyCode) + " " + book.currencyCode).font(.system(size: 13)).foregroundStyle(actionSecondary(0.515)).offset(x: 3.5); Image(systemName: "chevron.right").font(.system(size: 11.5, weight: .medium)).foregroundStyle(actionSecondary(0.405)).offset(x: 2) }.font(.system(size: 14)).padding(.horizontal, 15).frame(height: 42).contentShape(Rectangle())
                }.background(card, in: RoundedRectangle(cornerRadius: 18)).accessibilityLabel("选择账本货币")
                actionRow("复制账本") { navigation.confirmation = "复制" }.background(card, in: RoundedRectangle(cornerRadius: 18))
                actionRow(book.isArchived ? "恢复账本" : "归档账本") { navigation.confirmation = book.isArchived ? "恢复" : "归档" }.background(card, in: RoundedRectangle(cornerRadius: 18))
                if store.canDeleteBook(book.id) {
                    actionRow("删除账本", destructive: true) { navigation.confirmation = "删除" }.background(card, in: RoundedRectangle(cornerRadius: 18))
                }
            }.padding(.horizontal, 12.5).padding(.top, 7)
        }
    }

    private func actionRow(_ title: String, destructive: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack { Text(title).foregroundStyle(destructive ? .red : .primary); Spacer(); Image(systemName: "chevron.right").font(.system(size: 11.5, weight: .medium)).foregroundStyle(actionSecondary(0.405)).offset(x: 2) }.font(.system(size: 14)).padding(.horizontal, 15).frame(height: 42).contentShape(Rectangle())
        }.accessibilityLabel(title)
    }
    private func actionSecondary(_ value: Double) -> Color {
        let level = scheme == .dark ? value : 0.45
        return Color(.sRGB, red: level, green: level, blue: level, opacity: 1)
    }

    private func bookIcon(_ book: LedgerBook, size: CGFloat) -> some View {
        ReplicaBookIcon(symbol: book.symbolName, size: size * (book.symbolName.hasPrefix("emoji_") || book.symbolName.hasPrefix("color_") ? 0.88 : 0.66)).foregroundStyle(.white).frame(width: size, height: size).background(hex(book.colorHex), in: Circle())
    }
    private func hex(_ value: String) -> Color {
        let n = UInt64(value.trimmingCharacters(in: CharacterSet.alphanumerics.inverted), radix: 16) ?? 0xFFCC46
        return Color(red: Double((n >> 16) & 255)/255, green: Double((n >> 8) & 255)/255, blue: Double(n & 255)/255)
    }

    private var editor: some View {
        VStack(spacing: 8) {
                HStack(spacing: 12) {
                    ReplicaBookIcon(symbol: navigation.symbol, size: 25).foregroundStyle(.white).frame(width: 39, height: 39).background(hex(navigation.color), in: RoundedRectangle(cornerRadius: 14))
                    TextField("账本名称（不超过8个汉字）", text: $navigation.name).textFieldStyle(.plain).font(.system(size: 13, weight: .bold)).padding(.horizontal, 12).frame(height: 39).background(Color.primary.opacity(0.11), in: RoundedRectangle(cornerRadius: 14))
                }.padding(11).background(card, in: RoundedRectangle(cornerRadius: 17))
                HStack(spacing: 12.5) {
                    ForEach(ReferenceBookPresets.configurationColors, id: \.self) { color in
                        Button { navigation.color = color } label: {
                            Circle().fill(hex(color)).frame(width: navigation.color == color ? 22 : 30, height: navigation.color == color ? 22 : 30)
                                .frame(width: 30, height: 30)
                                .overlay { if navigation.color == color { Circle().stroke(AngularGradient(colors: [.blue, .purple, .pink, .orange, .yellow, .green, .blue], center: .center), lineWidth: 2) } }
                        }.accessibilityLabel("账本颜色" + color)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 12).frame(height: 54).background(card, in: RoundedRectangle(cornerRadius: 17))
                ReferenceIconPicker(selected: $navigation.symbol).frame(maxHeight: .infinity).background(card, in: RoundedRectangle(cornerRadius: 17))
        }.padding(.horizontal, 12).padding(.top, 4).padding(.bottom, 11)
    }
    private func beginEditor(_ book: LedgerBook?) {
        navigation.editingID = book?.id
        navigation.name = book?.name ?? ReferenceBookPresets.titles[navigation.presetIndex]
        navigation.symbol = book?.symbolName ?? ReferenceBookPresets.symbols[navigation.presetIndex]
        navigation.color = book?.colorHex ?? (navigation.presetIndex == 0 ? ReferenceBookPresets.configurationColors[0] : ReferenceBookPresets.colors[navigation.presetIndex])
        navigation.showsEditor = true
    }
    private func saveEditor() {
        let creating = navigation.editingID == nil
        let originBookID = store.activeBookID
        let error: String?
        if let id = navigation.editingID { error = store.updateBook(id, name: navigation.name, symbolName: navigation.symbol, colorHex: navigation.color) }
        else {
            let index = navigation.presetIndex
            guard ReferenceBookPresets.available(index) else { navigation.message = "账本分类配置未能读取，请重新打开后重试。"; return }
            error = store.addBook(name: navigation.name, symbolName: navigation.symbol, colorHex: navigation.color, categoryPreset: { ReferenceBookPresets.categories(index: index, bookID: $0) ?? [] })
        }
        if let error { navigation.message = error }
        else {
            navigation.showsEditor = false; navigation.selectedID = nil
            if creating, let originBookID {
                store.selectBook(originBookID)
                if store.activeBookID != originBookID { navigation.message = "账本已创建，但未能返回原账本。" }
            }
        }
    }
    private func back() {
        if navigation.deleteCode != nil { navigation.deleteCode = nil; navigation.deleteInput = "" }
        else if navigation.showsCurrency { navigation.showsCurrency = false }
        else if navigation.showsCategories { closeCategories() }
        else if navigation.showsTypes { navigation.showsTypes = false }
        else if navigation.showsEditor { navigation.showsEditor = false }
        else if navigation.selectedID != nil { navigation.selectedID = nil }
        else if navigation.showsArchived { navigation.showsArchived = false }
        else { finish() }
    }
    private func finish() { if let close { close() } else { store.activeSheet = nil } }
    private func closeCategories() {
        navigation.showsCategories = false
        if let origin = navigation.taxonomyOriginBookID, origin != store.activeBookID { store.selectBook(origin) }
        navigation.taxonomyOriginBookID = nil
    }
    private var confirmationText: String {
        switch navigation.confirmation {
        case "复制": return "是否复制该账本的基础信息（分类/图标/名称等），并生成一个新的账本"
        case "删除": return "该账本对应的账单数据也会被删除，该操作为不可逆操作"
        case "归档": return "是否归档该账本？归档后可以在已归档账本中恢复。"
        default: return "是否恢复该账本？"
        }
    }
    private func confirm() {
        guard let book = selected else { navigation.confirmation = nil; return }
        let action = navigation.confirmation
        navigation.confirmation = nil
        store.bookMessage = nil
        switch action {
        case "复制":
            navigation.message = store.copyBook(book.id)
            if navigation.message == nil { navigation.selectedID = nil }
        case "删除": navigation.deleteInput = ""; navigation.deleteCode = String(Int.random(in: 1000...9999))
        case "归档", "恢复":
            store.setBookArchived(book.id, archived: action == "归档")
            if store.books.first(where: { $0.id == book.id })?.isArchived == (action == "归档") { navigation.selectedID = nil }
            else { navigation.message = store.bookMessage }
        default: break
        }
    }
}
