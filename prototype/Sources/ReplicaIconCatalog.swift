import SwiftUI

struct ReferenceIconItem: Decodable, Identifiable {
    let imageName: String
    let title: String
    var id: String { title + "|" + imageName }
}
struct ReferenceIconGroup: Identifiable {
    let name: String
    let icons: [ReferenceIconItem]
    var id: String { name }
}
enum ReferenceIconCatalog {
    static let systemGroups: [ReferenceIconGroup] = {
        guard let url = Bundle.main.url(forResource: "systemTypes", withExtension: "json", subdirectory: "ReferenceCatalog"), let data = try? Data(contentsOf: url), let groups = try? JSONDecoder().decode([[String: [ReferenceIconItem]]].self, from: data) else { return [] }
        return groups.compactMap { $0.first.map { ReferenceIconGroup(name: $0.key, icons: $0.value) } }
    }()
    static let families: [[ReferenceIconGroup]] = ["iconTypes", "emojiTypes", "colorTypes"].map { name in
        guard let url = Bundle.main.url(forResource: name, withExtension: "plist", subdirectory: "ReferenceCatalog"),
              let bytes = try? Data(contentsOf: url),
              let groups = try? PropertyListDecoder().decode([[String: [ReferenceIconItem]]].self, from: bytes) else { return [] }
        return groups.compactMap { group in group.first.map { ReferenceIconGroup(name: $0.key, icons: $0.value) } }
    }
}

@MainActor private final class ReferenceIconPickerState: ObservableObject {
    @Published var family = 0
    @Published var group = 0
    @Published var search = ""
}
struct ReferenceIconPicker: View {
    @Binding var selected: String
    var onSelection: ((ReferenceIconItem) -> Void)? = nil
    @StateObject private var state = ReferenceIconPickerState()
    @Environment(\.colorScheme) private var scheme
    private var groups: [ReferenceIconGroup] { ReferenceIconCatalog.families[state.family] }
    private var icons: [ReferenceIconItem] {
        let query = state.search.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            var seen: Set<String> = []
            return groups.flatMap(\.icons).filter { ($0.title.localizedCaseInsensitiveContains(query) || $0.imageName.localizedCaseInsensitiveContains(query)) && seen.insert($0.imageName).inserted }
        }
        return groups.indices.contains(state.group) ? groups[state.group].icons : []
    }
    var body: some View {
        VStack(spacing: 11) {
            HStack(spacing: 0) {
                ForEach(Array(["线性图标", "Emoji", "彩色图标(PRO)"].enumerated()), id: \.offset) { index, title in
                    Button { state.family = index; state.group = 0 } label: {
                        Text(title).font(.system(size: 10, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 23)
                            .background(state.family == index ? Color.primary.opacity(scheme == .dark ? 0.3 : 0.11) : .clear, in: Capsule())
                    }.accessibilityLabel(title)
                }
            }.background(Color.primary.opacity(0.12), in: Capsule()).padding(.bottom, 1)
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass").font(.system(size: 12))
                TextField("输入关键词", text: $state.search).textFieldStyle(.plain).font(.system(size: 12, weight: .semibold)).accessibilityLabel("搜索账本图标")
                if !state.search.isEmpty { Button { state.search = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 12)) }.accessibilityLabel("清除图标搜索") }
            }.foregroundStyle(.secondary).padding(.horizontal, 9).frame(height: 27).background(Color.primary.opacity(0.04), in: Capsule()).padding(.horizontal, -1)
            HStack(alignment: .top, spacing: 5.5) {
                ScrollView {
                    VStack(spacing: 10.5) {
                        ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                            Button { state.group = index; state.search = "" } label: {
                                Text(group.name).font(.system(size: 12, weight: .bold)).frame(width: 50, height: 28)
                                    .background(state.group == index ? Color(red: 0.33, green: 0.74, blue: 0.98) : Color.primary.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                            }.accessibilityLabel("图标分组" + group.name)
                        }
                    }
                }.frame(width: 50)
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 6), spacing: 7.5) {
                        ForEach(icons) { icon in
                            Button { selected = icon.imageName; onSelection?(icon) } label: {
                                VStack(spacing: 6) {
                                    ReplicaIcon(name: icon.imageName, size: state.family == 0 ? 17.5 : 22, template: state.family == 0)
                                        .foregroundStyle(.primary).frame(width: 35, height: 35)
                                        .background(state.family == 0 ? Color.primary.opacity(0.12) : .clear, in: Circle())
                                        .overlay(Circle().stroke(selected == icon.imageName ? Color.blue : .clear, lineWidth: 2))
                                    Text(icon.title).font(.system(size: 10)).foregroundStyle(scheme == .dark ? Color(.sRGB, red: 0.51, green: 0.51, blue: 0.51, opacity: 1) : Color.secondary).lineLimit(1)
                                }.frame(maxWidth: .infinity).frame(height: 58, alignment: .top).contentShape(Rectangle())
                            }.accessibilityLabel("选择图标" + icon.title)
                        }
                    }
                    if icons.isEmpty { Text("暂无匹配图标").font(.system(size: 12)).foregroundStyle(.secondary).padding(.top, 30) }
                }.id("\(state.family)-\(state.group)-\(state.search)")
            }.padding(.trailing, -7.5)
        }.padding(.horizontal, 11).padding(.top, 11).padding(.bottom, 0).buttonStyle(.plain)
    }
}

@MainActor private final class SystemIconNavigation: ObservableObject {
    @Published var editing: ReferenceIconItem?
    @Published var draftColor = "#FF8D27"
    @Published var draftStyle: LedgerSystemIconSpec.Style?
    @Published var styleError: String?
}

// Source runtime: per-item menu, draft color panel and conditional item-only reset.
struct ReplicaSystemIconCatalogView: View {
    let close: () -> Void
    let customImage: (ReferenceIconItem) -> Void
    @ObservedObject private var preferences = SystemIconPreferences.shared
    @StateObject private var state = SystemIconNavigation()
    @Environment(\.colorScheme) private var scheme
    private var card: Color { Color(white: scheme == .dark ? 0.14 : 1) }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: close) { Image(systemName: "chevron.left").font(.system(size: 18)).frame(width: 34, height: 34).background(card, in: Circle()).overlay(Circle().stroke(Color.primary.opacity(0.08), lineWidth: 0.5)) }.accessibilityLabel("关闭系统图标管理")
                Spacer()
                ReplicaNativePopup(label: "系统图标更多", choices: [
                    ("图标风格", { state.draftStyle = preferences.style; state.styleError = nil })
                ]).frame(width: 34, height: 34)
                    .background(card, in: Circle())
                    .overlay { Image(systemName: "ellipsis").font(.system(size: 16, weight: .semibold)).allowsHitTesting(false) }
            }.padding(.horizontal, 8).frame(height: 50).overlay {
                VStack(spacing: 1) { Text("系统图标管理").font(.system(size: 13, weight: .bold));Text("当前图标风格：" + preferences.style.title).font(.system(size: 8)).foregroundStyle(.secondary) }.allowsHitTesting(false)
            }
            ScrollView {
                VStack(spacing: 12) {
                    ForEach(ReferenceIconCatalog.systemGroups) { group in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(group.name).font(.system(size: 12, weight: .bold)).frame(height: 17).padding(.leading, 2)
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 0) {
                                ForEach(group.icons, id: \.title) { item in
                                    VStack(spacing: 7) {
                                            Group {
                                                if let image = preferences.image(for: item.title) {
                                                    Image(nsImage: image).resizable().scaledToFill().frame(width: 27, height: 27).clipShape(Circle())
                                                } else {
                                                    ReplicaSystemIconBadge(name: item.imageName, color: preferences.color(for: item.title), size: 27, style: preferences.style)
                                                }
                                            }
                                            Text(item.title).font(.system(size: 10.5, weight: .semibold)).lineLimit(1)
                                        }.frame(maxWidth: .infinity).frame(height: 68).offset(y: 2).contentShape(Rectangle())
                                        .overlay { ReplicaNativePopup(label: "系统图标" + item.title, choices: choices(item)) }
                                        .contextMenu {
                                            if preferences.images[item.title] == nil { Button("选择颜色") { beginColor(item) } }
                                            Button("选择自定义图片") { customImage(item) }
                                            if preferences.hasOverride(item.title) { Button("恢复为默认风格") { preferences.reset(item.title) } }
                                        }
                                }
                            }.padding(.horizontal, 4).background(card, in: RoundedRectangle(cornerRadius: 20))
                        }
                    }
                }.padding(.horizontal, 14).padding(.top, 5).padding(.bottom, 14)
            }
        }.frame(width: 616, height: 616).background(Color(white: scheme == .dark ? 0.067 : 0.957)).buttonStyle(.plain)
        .allowsHitTesting(state.editing == nil && state.draftStyle == nil)
        .accessibilityHidden(state.editing != nil || state.draftStyle != nil)
        .overlay {
            if let item = state.editing {
                ZStack {
                    Color.black.opacity(0.3).contentShape(Rectangle()).onTapGesture { state.editing = nil }
                    ReplicaCategoryBulkColorPicker(colorHex: $state.draftColor, systemColor: "#FFAA40", close: { state.editing = nil }, confirm: {
                        guard preferences.setColor(state.draftColor, for: item.title) else { return "请选择有效颜色" }
                        state.editing = nil; return nil
                    }, title: "选择颜色", accessibilityPrefix: "系统图标颜色", showsSystemCaption: false)
                }
            }
        }
        .overlay { if state.draftStyle != nil { stylePicker } }
        .background { ReplicaModalEscapeGuard(active: state.editing == nil, cancel: cancelTopPanel) }
        .onExitCommand(perform: cancelTopPanel)
    }
    private func cancelTopPanel() {
        if state.draftStyle != nil { state.draftStyle = nil; state.styleError = nil }
        else if state.editing != nil { state.editing = nil }
        else { close() }
    }

    private var stylePicker: some View {
        ZStack {
            Color.black.opacity(0.3).contentShape(Rectangle()).onTapGesture(perform: cancelTopPanel)
            VStack(spacing: 0) {
                HStack {
                    Button(action: cancelTopPanel) { Image(systemName: "xmark").frame(width: 34, height: 34) }
                        .accessibilityLabel("取消系统图标风格")
                    Spacer()
                    Text("系统图标风格").font(.system(size: 14, weight: .semibold))
                    Spacer()
                    Button("完成") {
                        guard let style = state.draftStyle else { return }
                        if preferences.setStyle(style) { cancelTopPanel() }
                        else { state.styleError = "无法保存图标风格，请重试。" }
                    }.foregroundStyle(.blue).accessibilityLabel("保存系统图标风格")
                }.padding(.horizontal, 14).frame(height: 50)
                ForEach(LedgerSystemIconSpec.Style.allCases, id: \.self) { style in
                    Button { state.draftStyle = style } label: {
                        HStack(spacing: 9) {
                            ReplicaSystemIconBadge(name: "转账", color: "#FFC224", size: 27, style: style)
                            Text(style.title)
                            Spacer()
                            if state.draftStyle == style { Image(systemName: "checkmark").foregroundStyle(.blue) }
                        }.contentShape(Rectangle()).padding(.horizontal, 18).frame(height: 45)
                    }.accessibilityAddTraits(state.draftStyle == style ? .isSelected : [])
                }
                if let error = state.styleError { Text(error).font(.footnote).foregroundStyle(.red).padding(12) }
            }.padding(.bottom, 9).frame(width: 320).background(card, in: RoundedRectangle(cornerRadius: 20))
        }
    }
    private func choices(_ item: ReferenceIconItem) -> [(String, () -> Void)] {
        var result: [(String, () -> Void)] = []
        if preferences.images[item.title] == nil { result.append(("选择颜色", { beginColor(item) })) }
        result.append(("选择自定义图片", { customImage(item) }))
        if preferences.hasOverride(item.title) { result.append(("恢复为默认风格", { preferences.reset(item.title) })) }
        return result
    }
    private func beginColor(_ item: ReferenceIconItem) { state.draftColor = preferences.colors[item.title] ?? "#FFAA40"; state.editing = item }
}

private struct ReplicaSystemIconBadge: View {
    let name: String
    let color: String
    let size: CGFloat
    let style: LedgerSystemIconSpec.Style
    var glyphScale: CGFloat = 17.0 / 27.0
    private var tint: Color {
        let value = UInt64(color.dropFirst(), radix: 16) ?? 0xFFC224
        return Color(red: Double((value >> 16) & 255) / 255,
                     green: Double((value >> 8) & 255) / 255, blue: Double(value & 255) / 255)
    }
    var body: some View {
        ReplicaIcon(name: name, size: size * glyphScale)
            .foregroundStyle(style == .line ? Color.white : tint)
            .frame(width: size, height: size)
            .background(style == .line ? tint : tint.opacity(0.16), in: Circle())
    }
}

// Preserve every existing default glyph. A semantic identity is required because
// several system roles intentionally share the same source artwork.
private struct ReplicaSystemIconOverride: ViewModifier {
    let title: String?
    @ObservedObject private var preferences = SystemIconPreferences.shared
    func body(content: Content) -> some View {
        content.overlay {
            if let title, let image = preferences.image(for: title) {
                GeometryReader { geometry in
                    Image(nsImage: image).resizable().scaledToFill().frame(width: geometry.size.width, height: geometry.size.height).clipShape(Circle())
                }.allowsHitTesting(false).accessibilityHidden(true)
            } else if let title, preferences.colors[title] != nil || preferences.style != .line,
               let item = ReferenceIconCatalog.systemGroups.flatMap(\.icons).first(where: { $0.title == title }) {
                GeometryReader { geometry in
                    ReplicaSystemIconBadge(name: item.imageName, color: preferences.color(for: title),
                        size: min(geometry.size.width, geometry.size.height), style: preferences.style, glyphScale: 0.65)
                        .background(Circle().fill(.background))
                }.allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }
}
extension View {
    func replicaSystemIcon(_ title: String?) -> some View { modifier(ReplicaSystemIconOverride(title: title)) }
}
extension LedgerEntry {
    var replicaSystemIconTitle: String? {
        if isReimbursementReceipt { return "报销入账" }
        if kind == .transfer { return "转账" }
        if kind == .refund { return "退款入账" }
        if kind == .balanceAdjustment { return "余额调整" }
        return nil
    }
}
