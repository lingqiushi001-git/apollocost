import ApolloCostCore
import ImageIO
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct AppearanceSettingsView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @EnvironmentObject private var monetization: MonetizationCoordinator
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.locale) private var locale
    @State private var error: String?

    private var settings: LedgerSettingsAccess { .init(store: controller.store, error: $error) }

    var body: some View {
        LedgerForm {
            Section {
                Picker(label("主题模式", "Appearance"), selection: appearance) {
                    Text(label("跟随系统", "System")).tag(LedgerAppearanceMode.system)
                    Text(label("浅色模式", "Light")).tag(LedgerAppearanceMode.light)
                    Text(label("深色模式", "Dark")).tag(LedgerAppearanceMode.dark)
                }
            }
            Section(label("主题配色", "Color theme")) {
                let currentPalette = settings.values.iosPaletteID.flatMap(LedgerPalette.init(rawValue:)) ?? .celadon
                ForEach(LedgerPalette.allCases) { option in
                    let isSelected = option == currentPalette
                    let locked = monetization.isThemeLocked(option)
                    Button {
                        if locked {
                            monetization.presentPaywall(for: .premiumThemes)
                        } else {
                            settings.save { $0.iosPaletteID = option.rawValue }
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Circle()
                                .fill(LedgerTheme(palette: option, dark: theme.dark, mode: .redExpense).accentText)
                                .frame(width: 18, height: 18)
                            Text(paletteTitle(option))
                                .foregroundStyle(theme.text)
                            ProBadgeView(style: option == .celadon ? .free : .pro)
                            Spacer()
                            if isSelected {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(theme.accentText)
                            } else if locked {
                                Image(systemName: "lock.fill")
                                    .font(.caption)
                                    .foregroundStyle(theme.muted)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            Section(label("桌面图标", "App icon")) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 12) {
                    ForEach(ApolloAlternateAppIcon.allCases) { icon in
                        let isSelected = monetization.activeAppIcon == icon
                        let locked = monetization.isAppIconLocked(icon)
                        Button {
                            monetization.selectAppIcon(icon)
                        } label: {
                            VStack(spacing: 6) {
                                ZStack(alignment: .topTrailing) {
                                    Image(icon.previewImageName)
                                        .resizable()
                                        .scaledToFit()
                                        .frame(width: 56, height: 56)
                                        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                                        .overlay {
                                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                                .strokeBorder(isSelected ? theme.accent : theme.hairline, lineWidth: isSelected ? 2.5 : 0.8)
                                        }
                                    if locked {
                                        Image(systemName: "lock.fill")
                                            .font(.system(size: 9, weight: .bold))
                                            .foregroundStyle(.white)
                                            .padding(4)
                                            .background(Color.black.opacity(0.55), in: Circle())
                                            .offset(x: 4, y: -4)
                                    }
                                }
                                Text(icon.chineseTitle)
                                    .font(.caption2.weight(isSelected ? .semibold : .regular))
                                    .foregroundStyle(theme.text)
                                    .lineLimit(1)
                                ProBadgeView(style: icon.requiresPro ? .pro : .free)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
            }
            Section(label("金额与图表", "Amounts and charts")) {
                Picker(label("收支配色", "Income and expense colors"), selection: semanticMode) {
                    Text(label("红支绿收", "Red expense, green income")).tag(LedgerColorMode.redExpense)
                    Text(label("绿支红收", "Green expense, red income")).tag(LedgerColorMode.greenExpense)
                    Text(label("橙支蓝收", "Orange expense, blue income")).tag(LedgerColorMode.orangeExpense)
                }
                NavigationLink {
                    NumberFontSettingsView()
                } label: {
                    HStack {
                        Text(label("记账数字字体", "Number font"))
                        ProBadgeView(style: .pro, customText: "7 款 Pro")
                        Spacer()
                        Text(LedgerNumberFontSpec.resolved(settings.values.recordNumberFontID).name)
                            .foregroundStyle(theme.muted)
                    }
                }
                Toggle(label("账单金额着色", "Color transaction amounts"), isOn: settings.binding(\.colorsBillAmounts, default: true))
                Picker(label("分类统计图标取色", "Category chart icons"),
                       selection: settings.binding(\.categoryStatisticsIconColorMode, default: 0)) {
                    Text(label("跟随饼图颜色", "Match chart colors")).tag(0)
                    Text(label("跟随自定义配色", "Use category colors")).tag(1)
                }
            }
            Section {
                NavigationLink {
                    SystemIconSettingsView(storage: controller.store.preferences)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(label("账单图标", "Bill icons"))
                                    .foregroundStyle(theme.text)
                                ProBadgeView(style: .pro)
                            }
                            Text(label("报销、转账、分期等系统衍生账单图标", "Icons for refunds, transfers, installments and more"))
                                .font(.caption)
                                .foregroundStyle(theme.muted)
                        }
                    }
                }
            }
        }
        .navigationTitle(label("外观主题", "Appearance"))
        .navigationBarTitleDisplayMode(.inline)
        .ledgerSettingsError($error)
    }

    private var appearance: Binding<LedgerAppearanceMode> {
        Binding {
            settings.values.appearance.flatMap(LedgerAppearanceMode.init(rawValue:)) ?? .system
        } set: { mode in
            settings.save { $0.appearance = mode.rawValue }
        }
    }

    private var palette: Binding<LedgerPalette> {
        Binding {
            settings.values.iosPaletteID.flatMap(LedgerPalette.init(rawValue:)) ?? .celadon
        } set: { option in
            settings.save { $0.iosPaletteID = option.rawValue }
        }
    }

    private var semanticMode: Binding<LedgerColorMode> {
        Binding {
            settings.values.incomeExpenseColorMode.flatMap(LedgerColorMode.init(rawValue:)) ?? .redExpense
        } set: { mode in
            settings.save { $0.incomeExpenseColorMode = mode.rawValue }
        }
    }

    private func paletteTitle(_ option: LedgerPalette) -> String {
        switch option {
        case .celadon: label(option.title, "Celadon")
        case .cobalt: label(option.title, "Cobalt")
        case .warmtea: label(option.title, "Warm Tea")
        case .graphite: label(option.title, "Graphite")
        }
    }

    private func label(_ chinese: String, _ english: String) -> String {
        ledgerLocalized(locale, chinese, english)
    }
}

private struct NumberFontSettingsView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @EnvironmentObject private var monetization: MonetizationCoordinator
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.locale) private var locale
    @State private var error: String?

    var body: some View {
        let settings = LedgerSettingsAccess(store: controller.store, error: $error)
        let selected = LedgerNumberFontOptions(selectedID: settings.values.recordNumberFontID)
        let example = settings.values.moneyDisplay.amount(123_456_780)
        LedgerForm {
            Section(ledgerLocalized(locale, "实时预览", "Preview")) {
                numberPreview(example, size: 38)
                    .environment(\.ledgerNumberFonts, selected)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 8)
                    .accessibilityIdentifier("settings.numberFont.preview")
            }
            Section {
                ForEach(LedgerNumberFontSpec.all) { spec in
                    let isDefault = spec.id == LedgerNumberFontSpec.all.first?.id
                    let locked = monetization.isFontLocked(spec.id)
                    Button {
                        if locked {
                            monetization.presentPaywall(for: .premiumNumberFonts)
                        } else {
                            settings.save { $0.recordNumberFontID = spec.id }
                        }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 6) {
                                    Text(spec.name).font(.subheadline)
                                    ProBadgeView(style: isDefault ? .free : .pro)
                                }
                                numberPreview(example, size: 25)
                                    .environment(\.ledgerNumberFonts, .init(selectedID: spec.id))
                                    .accessibilityHidden(true)
                            }
                            Spacer()
                            if spec.id == selected.selectedID {
                                Image(systemName: "checkmark").foregroundStyle(theme.accentText)
                            } else if locked {
                                Image(systemName: "lock.fill").font(.caption).foregroundStyle(theme.muted)
                            }
                        }.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(spec.id == selected.selectedID ? .isSelected : [])
                }
            }
        }
        .navigationTitle(ledgerLocalized(locale, "记账数字字体", "Number font"))
        .navigationBarTitleDisplayMode(.inline)
        .ledgerSettingsError($error)
    }

    private func numberPreview(_ amount: String, size: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text("¥").ledgerHero(size, currency: true).foregroundStyle(theme.muted)
            Text(String(amount.dropFirst())).ledgerHero(size)
                .lineLimit(1).minimumScaleFactor(0.5)
        }.accessibilityElement(children: .combine)
    }
}

struct LedgerSystemIconAppearance: Equatable {
    var style: LedgerSystemIconSpec.Style = .line
    var colors: [String: String] = [:]
    var images: [String: Data] = [:]

    init() {}

    init(storage: any LedgerPreferenceStorage, style: LedgerSystemIconSpec.Style?) {
        self.style = style ?? .line
        colors = storage.dictionary(forKey: LedgerLocalPreferenceSnapshot.systemIconColorsKey) as? [String: String] ?? [:]
        images = storage.dictionary(forKey: LedgerLocalPreferenceSnapshot.systemIconImagesKey) as? [String: Data] ?? [:]
    }

    @MainActor init(preferences: SystemIconPreferences) {
        style = preferences.style
        colors = preferences.colors
        images = preferences.images
    }
}

private enum LedgerSystemIconsKey: EnvironmentKey {
    static let defaultValue = LedgerSystemIconAppearance()
}

extension EnvironmentValues {
    var ledgerSystemIcons: LedgerSystemIconAppearance {
        get { self[LedgerSystemIconsKey.self] }
        set { self[LedgerSystemIconsKey.self] = newValue }
    }
}

@MainActor private enum LedgerSystemIconCatalog {
    struct Item: Decodable, Identifiable {
        let title: String
        let imageName: String
        var id: String { title }
    }

    static let grouped: [(name: String, items: [Item])] = {
        let groups = Bundle.main.url(forResource: "systemTypes", withExtension: "json", subdirectory: "ReferenceCatalog")
            .flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? JSONDecoder().decode([[String: [Item]]].self, from: $0) } ?? []
        let valid = SystemIconPreferences.titles
        var seen: Set<String> = []
        var result = groups.flatMap { group in
            group.map { (name: $0.key, items: $0.value.filter { valid.contains($0.title) && seen.insert($0.title).inserted }) }
        }
        let other = valid.subtracting(seen).sorted().map { Item(title: $0, imageName: $0) }
        if !other.isEmpty { result.append((name: "其他", items: other)) }
        return result
    }()

    static let names = Dictionary(uniqueKeysWithValues: grouped.flatMap(\.items).map { ($0.title, $0.imageName) })
}

/// Use the title as the preference key. Several roles share the same bundled artwork.
struct LedgerSystemIconBadge: View {
    let title: String
    var size: CGFloat = 32
    @Environment(\.ledgerSystemIcons) private var appearance

    var body: some View {
        let tint = ledgerSwatch(appearance.colors[title] ?? SystemIconPreferences.defaultColor(title))
        Group {
            if let bytes = appearance.images[title], let custom = UIImage(data: bytes) {
                Image(uiImage: custom).resizable().scaledToFill()
            } else {
                glyph
                    .frame(width: size * 0.63, height: size * 0.63)
                    .foregroundStyle(appearance.style == .line ? Color.white : tint)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(appearance.style == .line ? tint : tint.opacity(0.16))
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }

    @ViewBuilder private var glyph: some View {
        if let name = LedgerSystemIconCatalog.names[title],
           let url = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "ReferenceIcons"),
           let image = UIImage(contentsOfFile: url.path) {
            Image(uiImage: image).renderingMode(.template).resizable().scaledToFit()
        } else {
            Image(systemName: "circle.grid.cross").resizable().scaledToFit()
        }
    }
}

private struct SystemIconSettingsView: View {
    @StateObject private var preferences: SystemIconPreferences
    @Environment(\.locale) private var locale
    @State private var error: String?

    init(storage: any LedgerPreferenceStorage) {
        _preferences = StateObject(wrappedValue: SystemIconPreferences(defaults: storage))
    }

    var body: some View {
        LedgerForm {
            Section {
                Picker(ledgerLocalized(locale, "图标风格", "Icon style"),
                       selection: Binding(get: { preferences.style }, set: { value in
                    if !preferences.setStyle(value) { error = "图标风格保存失败。" }
                })) {
                    Text(ledgerLocalized(locale, "线性", "Line")).tag(LedgerSystemIconSpec.Style.line)
                    Text(ledgerLocalized(locale, "浅底彩色", "Tinted")).tag(LedgerSystemIconSpec.Style.tinted)
                }
            }
            ForEach(LedgerSystemIconCatalog.grouped, id: \.name) { group in
                Section(group.name) {
                    ForEach(group.items) { item in
                        NavigationLink {
                            SystemIconEditor(title: item.title, preferences: preferences)
                        } label: {
                            Label { Text(item.title) } icon: { LedgerSystemIconBadge(title: item.title) }
                        }
                    }
                }
            }
        }
        .environment(\.ledgerSystemIcons, LedgerSystemIconAppearance(preferences: preferences))
        .navigationTitle(ledgerLocalized(locale, "账单图标", "Bill icons"))
        .navigationBarTitleDisplayMode(.inline)
        .ledgerSettingsError($error)
    }
}

private struct SystemIconPhoto: Transferable {
    let bytes: Data

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { file in
            let url = file.file
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max
            guard size <= LedgerSystemIconSpec.maximumImageBytes else { throw CocoaError(.fileReadTooLarge) }
            let bytes = try Data(contentsOf: url)
            guard let image = CGImageSourceCreateWithData(bytes as CFData, nil),
                  let identifier = CGImageSourceGetType(image),
                  let type = UTType(identifier as String),
                  [UTType.png, .jpeg, .heic, .heif, .tiff].contains(type) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return Self(bytes: bytes)
        }
    }
}

private struct SystemIconEditor: View {
    @Environment(\.ledgerTheme) private var theme
    @State private var confirmsReset = false
    let title: String
    @ObservedObject var preferences: SystemIconPreferences
    @Environment(\.locale) private var locale
    @State private var hex = ""
    @State private var photo: PhotosPickerItem?
    @State private var importing = false
    @State private var error: String?

    var body: some View {
        LedgerForm {
            Section {
                LedgerSystemIconBadge(title: title, size: 60)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                ColorPicker(ledgerLocalized(locale, "自定义颜色", "Custom color"), selection: color, supportsOpacity: false)
                    .disabled(importing)
                TextField("#RRGGBB", text: $hex)
                    .font(.body.monospaced()).textInputAutocapitalization(.characters).autocorrectionDisabled()
                    .accessibilityLabel("HEX")
                    .disabled(importing)
                Button(ledgerLocalized(locale, "应用颜色", "Apply color"), action: saveColor)
                    .disabled(importing)
            }
            Section {
                PhotosPicker(selection: $photo, matching: .images, preferredItemEncoding: .current) {
                    Label(ledgerLocalized(locale, "导入自定义图", "Import image"), systemImage: "photo")
                }.disabled(importing)
                if importing { ProgressView() }
                Button(ledgerLocalized(locale, "还原默认颜色和图标", "Restore default color and icon"), role: .destructive) {
                    confirmsReset = true
                }
                .foregroundStyle(importing || !preferences.hasOverride(title) ? theme.muted : theme.destructive)
                .disabled(importing || !preferences.hasOverride(title))
            } footer: {
                Text(ledgerLocalized(locale, "支持 PNG、JPEG、HEIC、TIFF。应用颜色会替换自定义图片。",
                                     "Supports PNG, JPEG, HEIC, and TIFF. Applying a color replaces a custom image."))
            }
        }
        .environment(\.ledgerSystemIcons, LedgerSystemIconAppearance(preferences: preferences))
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(ledgerLocalized(locale, "还原默认颜色和图标？", "Restore default color and icon?"),
                            isPresented: $confirmsReset, titleVisibility: .visible) {
            Button(ledgerLocalized(locale, "还原默认设置", "Restore defaults"), role: .destructive) {
                guard !importing, preferences.hasOverride(title) else { return }
                preferences.reset(title)
                if preferences.hasOverride(title) { error = "图标还原失败。" }
                hex = preferences.color(for: title)
            }
            Button(ledgerLocalized(locale, "取消", "Cancel"), role: .cancel) {}
        } message: {
            Text(ledgerLocalized(locale, "当前自定义颜色或图片将被移除，无法恢复。",
                                 "The custom color or image will be permanently removed."))
        }
        .onAppear { hex = preferences.color(for: title) }
        .task(id: photo) {
            guard let photo else { return }
            importing = true
            defer { importing = false; self.photo = nil }
            do {
                let selected = try await photo.loadTransferable(type: SystemIconPhoto.self)
                try Task.checkCancellation()
                guard let selected, preferences.setImage(selected.bytes, for: title) else {
                    error = "图片未能保存，请检查图片格式、尺寸或本地存储空间。"
                    return
                }
                hex = preferences.color(for: title)
            } catch is CancellationError {
                return
            } catch {
                self.error = "图片读取失败，请选择 PNG、JPEG、HEIC 或 TIFF 图片。"
            }
        }
        .ledgerSettingsError($error)
    }

    private var normalizedHex: String {
        let trimmed = hex.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return trimmed.hasPrefix("#") ? trimmed : "#" + trimmed
    }

    private var color: Binding<Color> {
        Binding {
            ledgerSwatch(SystemIconPreferences.validHex(normalizedHex) ? normalizedHex : preferences.color(for: title))
        } set: { selected in
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
            guard UIColor(selected).getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return }
            let bytes = [red, green, blue].map { Int((min(1, max(0, $0)) * 255).rounded()) }
            hex = String(format: "#%02X%02X%02X", bytes[0], bytes[1], bytes[2])
        }
    }

    private func saveColor() {
        guard SystemIconPreferences.validHex(normalizedHex) else {
            error = "请输入 6 位 HEX 色值，例如 #158073。"
            return
        }
        if preferences.setColor(normalizedHex, for: title) { hex = preferences.color(for: title) }
        else { error = "颜色保存失败。" }
    }
}
