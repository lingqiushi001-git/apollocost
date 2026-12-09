import ApolloCostCore
import SwiftUI

enum LedgerAppearanceMode: String, CaseIterable, Identifiable {
    case system = "跟随系统"
    case light = "浅色模式"
    case dark = "深色模式"

    var id: Self { self }
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

enum LedgerPalette: String, CaseIterable, Identifiable {
    case celadon, cobalt, warmtea, graphite
    var id: Self { self }
    var title: String {
        switch self {
        case .celadon: "清瓷玉绿"
        case .cobalt: "晴光金融蓝"
        case .warmtea: "暖杏茶褐"
        case .graphite: "极简石墨"
        }
    }
}

enum LedgerColorMode: Int, CaseIterable, Identifiable {
    case redExpense, greenExpense, orangeExpense
    var id: Self { self }
    var title: String {
        switch self {
        case .redExpense: "红支绿收"
        case .greenExpense: "绿支红收"
        case .orangeExpense: "橙支蓝收"
        }
    }
}

extension Color {
    init(ledgerRGB: UInt32) {
        self.init(.sRGB, red: Double(ledgerRGB >> 16 & 255) / 255,
                  green: Double(ledgerRGB >> 8 & 255) / 255, blue: Double(ledgerRGB & 255) / 255)
    }
}

struct LedgerTheme {
    let palette: LedgerPalette
    let dark: Bool
    let mode: LedgerColorMode
    var appearance = LedgerAppearanceOptions()
    var numberFonts = LedgerNumberFontOptions()

    private struct Surface {
        let background, card, soft, accent, accentText, accentForeground, hairline: UInt32
        init(_ bg: UInt32, _ card: UInt32, _ soft: UInt32, _ accent: UInt32,
             _ accentText: UInt32, _ accentForeground: UInt32, _ hairline: UInt32) {
            self.background = bg
            self.card = card
            self.soft = soft
            self.accent = accent
            self.accentText = accentText
            self.accentForeground = accentForeground
            self.hairline = hairline
        }
    }

    private var surface: Surface {
        switch (palette, dark) {
        case (.celadon, false): Surface(0xF3F6F5, 0xFFFFFF, 0xE9F4F2, 0x158073, 0x11665B, 0xFFFFFF, 0xE6ECEA)
        case (.cobalt, false): Surface(0xF3F6FA, 0xFFFFFF, 0xEAF1FF, 0x1B6EF3, 0x1454BE, 0xFFFFFF, 0xE6ECEA)
        case (.warmtea, false): Surface(0xFAF7F2, 0xFFFDF9, 0xF3EAE0, 0x8C5A37, 0x734829, 0xFFFFFF, 0xEDE5DA)
        case (.graphite, false): Surface(0xF4F5F7, 0xFFFFFF, 0xEAECEF, 0x2D3748, 0x1F2937, 0xFFFFFF, 0xE6ECEA)
        case (.celadon, true): Surface(0x0D1110, 0x161D1C, 0x14332F, 0x26C6B3, 0x56E3D2, 0x071A17, 0x232D2B)
        case (.cobalt, true): Surface(0x0C1017, 0x141B26, 0x162640, 0x5294FF, 0x82B3FF, 0x07162E, 0x212C3D)
        case (.warmtea, true): Surface(0x14100D, 0x1E1814, 0x2E2219, 0xD49A6A, 0xE8B88E, 0x1C120B, 0x2E251F)
        case (.graphite, true): Surface(0x0D0E10, 0x17191C, 0x252930, 0xD1D5DB, 0xE5E7EB, 0x111317, 0x262A30)
        }
    }
    var background: Color { Color(ledgerRGB: surface.background) }
    var card: Color { Color(ledgerRGB: surface.card) }
    var soft: Color { Color(ledgerRGB: surface.soft) }
    var accent: Color { Color(ledgerRGB: surface.accent) }
    var accentText: Color { Color(ledgerRGB: surface.accentText) }
    var accentForeground: Color { Color(ledgerRGB: surface.accentForeground) }
    var hairline: Color { Color(ledgerRGB: surface.hairline) }
    var text: Color { Color(ledgerRGB: dark ? 0xEFF4F3 : palette == .warmtea ? 0x271E17 : 0x131B1A) }
    var muted: Color { Color(ledgerRGB: dark ? 0x98A8A5 : palette == .warmtea ? 0x685B51 : 0x4E5D5A) }
    private var red: Color { Color(ledgerRGB: dark ? 0xFF6B5B : 0xD64535) }
    private var green: Color { Color(ledgerRGB: dark ? 0x3CD083 : 0x16854C) }
    var transfer: Color { Color(ledgerRGB: dark ? 0x69ADFF : 0x1D75D6) }
    var expense: Color {
        switch mode {
        case .redExpense: red
        case .greenExpense: green
        case .orangeExpense: Color(ledgerRGB: dark ? 0xFF9C47 : 0xD96818)
        }
    }
    var income: Color {
        switch mode {
        case .redExpense: green
        case .greenExpense: red
        case .orangeExpense: transfer
        }
    }
    func color(for kind: EntryKind) -> Color {
        switch kind {
        case .expense: expense
        case .income, .refund: income
        case .transfer: transfer
        case .balanceAdjustment: muted
        }
    }

    func billAmountColor(for kind: EntryKind) -> Color {
        appearance.colorsBillAmounts ? color(for: kind) : text
    }
}

private enum LedgerThemeKey: EnvironmentKey {
    static let defaultValue = LedgerTheme(palette: .celadon, dark: false, mode: .redExpense)
}

extension EnvironmentValues {
    var ledgerTheme: LedgerTheme {
        get { self[LedgerThemeKey.self] }
        set { self[LedgerThemeKey.self] = newValue }
    }
}

extension Font {
    // Font factories have no SwiftUI environment. The presentation modifier keeps
    // this app's legacy callers in sync with the selected ledger preference.
    static func ledgerHero(_ size: CGFloat) -> Font {
        LedgerNumberFontOptions(selectedID: UserDefaults.standard.string(forKey: LedgerPresentationPreferences.fontKey))
            .titleFont(dinSize: size)
    }
}

private struct LedgerHero: ViewModifier {
    @Environment(\.ledgerNumberFonts) private var fonts
    @ScaledMetric(relativeTo: .body) private var offsetScale: CGFloat = 1
    let size: CGFloat
    let currency: Bool

    func body(content: Content) -> some View {
        content
            .font(currency ? fonts.currencyFont(dinSize: size) : fonts.titleFont(dinSize: size))
            .baselineOffset((currency ? fonts.currencyOffset(dinSize: size) : fonts.titleOffset(dinSize: size)) * offsetScale)
    }
}

private struct LedgerCard: ViewModifier {
    @Environment(\.ledgerTheme) var theme
    let radius: CGFloat
    func body(content: Content) -> some View {
        content.padding(16).background(theme.card, in: RoundedRectangle(cornerRadius: radius))
            .shadow(color: .black.opacity(theme.dark ? 0.14 : 0.045), radius: 6, y: 2)
    }
}

extension View {
    func ledgerCard(radius: CGFloat = 18) -> some View { modifier(LedgerCard(radius: radius)) }

    func ledgerHero(_ size: CGFloat, currency: Bool = false) -> some View {
        modifier(LedgerHero(size: size, currency: currency))
    }

    /// Apply at the root where the ledger store is available.
    func ledgerPresentationPreferences(store: LedgerStore) -> some View {
        modifier(LedgerPresentationPreferences(store: store))
    }
}

private struct LedgerPresentationPreferences: ViewModifier {
    static let fontKey = "ios.recordNumberFontID"

    @ObservedObject var store: LedgerStore
    @Environment(\.colorScheme) private var systemScheme
    @AppStorage("ios.palette") private var palette = LedgerPalette.celadon
    @AppStorage("ios.dark") private var legacyDark = false
    @AppStorage("ios.semantic") private var legacyMode = LedgerColorMode.redExpense
    @AppStorage(LedgerPresentationPreferences.fontKey) private var mirroredFontID = "ICDIN-Bold"
    @State private var iconAppearance = LedgerSystemIconAppearance()

    func body(content: Content) -> some View {
        let values = store.recordPreferencesSnapshot
        let scheme = values.appearance.flatMap(LedgerAppearanceMode.init(rawValue:))?.colorScheme
        let effectiveScheme = values.appearance == nil && legacyDark ? .dark : scheme
        let dark = (effectiveScheme ?? systemScheme) == .dark
        let mode = values.incomeExpenseColorMode.flatMap(LedgerColorMode.init(rawValue:)) ?? legacyMode
        let appearance = LedgerAppearanceOptions(incomeExpenseColorMode: mode.rawValue,
                                                 colorsBillAmounts: values.colorsBillAmounts ?? true,
                                                 categoryStatisticsIconColorMode: values.categoryStatisticsIconColorMode ?? 0)
        let fonts = LedgerNumberFontOptions(selectedID: values.recordNumberFontID)
        let language = LedgerInterfaceLanguage(preference: values.interfaceLanguage)
            .resolved(preferredLanguages: Locale.preferredLanguages)
        let theme = LedgerTheme(palette: palette, dark: dark, mode: mode, appearance: appearance,
                                numberFonts: .init(selectedID: mirroredFontID))
        content
            .preferredColorScheme(effectiveScheme)
            .environment(\.ledgerTheme, theme)
            .environment(\.ledgerAppearance, appearance)
            .environment(\.ledgerNumberFonts, fonts)
            .environment(\.ledgerSystemIcons, iconAppearance)
            .environment(\.ledgerMoneyDisplay, values.moneyDisplay)
            .environment(\.locale, Locale(identifier: language.rawValue))
            .foregroundStyle(theme.text)
            .tint(theme.accentText)
            .onChange(of: fonts.selectedID, initial: true) { _, current in
                if mirroredFontID != current { mirroredFontID = current }
            }
            .onChange(of: values, initial: true) { _, current in
                AssetSettingsView.syncLegacyDefaults(current)
                iconAppearance = LedgerSystemIconAppearance(storage: store.preferences, style: current.systemIconStyle)
            }
            .onReceive(NotificationCenter.default.publisher(for: .ledgerLocalPreferenceStorageChanged,
                                                              object: store.preferences).receive(on: RunLoop.main)) { _ in
                let current = store.recordPreferencesSnapshot
                let updated = LedgerSystemIconAppearance(storage: store.preferences, style: current.systemIconStyle)
                if iconAppearance != updated { iconAppearance = updated }
            }
    }
}

extension LedgerLocalPreferenceSnapshot.RecordValues {
    var moneyDisplay: LedgerMoneyDisplayOptions {
        .init(minimumFractionDigits: minimumMoneyFractionDigits ?? 2,
              usesGroupingSeparator: groupsMoneyDigits ?? true,
              showsDirectionSigns: showsMoneyDirections ?? true)
    }
}

/// Apply the selected neutral surface to the rows, including rows produced by a Section.
struct LedgerForm<Content: View>: View {
    @Environment(\.ledgerTheme) private var theme
    @ViewBuilder let content: Content

    var body: some View {
        Form { content.listRowBackground(theme.card) }
            .scrollContentBackground(.hidden)
            .background(theme.background)
            .foregroundStyle(theme.text)
            .tint(theme.accentText)
    }
}
