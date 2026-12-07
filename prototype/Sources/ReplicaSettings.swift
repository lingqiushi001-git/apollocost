import SwiftUI
import AppKit
import Combine

struct ReplicaSettingsHeaderTitleKey: PreferenceKey {
    static let defaultValue = ""
    static func reduce(value: inout String, nextValue: () -> String) {
        let next = nextValue(); if !next.isEmpty { value = next }
    }
}
struct ReplicaSettingsPresentationKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

enum ReplicaSettingsDestination: String, Identifiable {
    case password, cloud, billImport, billExport, screenshotImport
    case recurring, installments, categories, tags, budget, reimbursements, currency
    case assets, statistics, templates, refunds
    case recordLocation, billImages, time, map, backup, efficiency, personalization
    case appearance, faq, guide, feedback, share, language

    var id: String { rawValue }
    var hasEmbeddedHeader: Bool {
        [.billImport, .screenshotImport, .recurring, .installments, .categories, .tags].contains(self)
    }
    var pageTitle: String {
        switch self {
        case .budget: return "预算设置"
        case .reimbursements: return "报销设置"
        case .recurring: return "周期入账"
        case .installments: return "消费分期"
        case .billImport: return "导入数据"
        default: return title
        }
    }
    var title: String {
        switch self {
        case .password: return "密码保护"
        case .cloud: return "iCloud云同步"
        case .billImport: return "账单导入"
        case .billExport: return "账单导出"
        case .screenshotImport: return "截图导入"
        case .recurring: return "周期管理"
        case .installments: return "分期管理"
        case .categories: return "分类管理"
        case .tags: return "标签管理"
        case .budget: return "预算功能"
        case .reimbursements: return "报销功能"
        case .currency: return "货币和汇率"
        case .assets: return "资产设置"
        case .statistics: return "统计设置"
        case .templates: return "模板设置"
        case .refunds: return "退款设置"
        case .recordLocation: return "记账位置"
        case .billImages: return "账单图片"
        case .time: return "时间设置"
        case .map: return "记账地图"
        case .backup: return "备份与恢复"
        case .efficiency: return "效率"
        case .personalization: return "个性化"
        case .appearance: return "外观"
        case .faq: return "常见问题"
        case .guide: return "使用指南"
        case .feedback: return "帮助与反馈"
        case .share: return "分享给朋友"
        case .language: return "语言设置"
        }
    }

    // Source settings-model getters and UIImage generator: settings-GR/icon-binding-investigation.json.
    fileprivate var symbol: String {
        switch self {
        case .currency: return "bitcoinsign.circle.fill"
        case .billImages: return "photo.fill"
        case .language: return "globe"
        case .share: return "person.2.fill"
        case .faq: return "info.circle.fill"
        case .guide: return "book.fill"
        case .time: return "clock.arrow.circlepath"
        case .templates: return "arrow.right.doc.on.clipboard"
        case .refunds: return "arrowshape.turn.up.backward.fill"
        case .map: return "map.fill"
        case .installments: return "creditcard.fill"
        case .recurring: return "circle.circle.fill"
        case .billImport: return "square.and.arrow.down.fill"
        case .screenshotImport: return "photo.on.rectangle"
        case .billExport: return "square.and.arrow.up.fill"
        case .password: return "lock.fill"
        case .categories: return "circle.grid.cross.fill"
        case .feedback: return "questionmark.circle.fill"
        case .assets: return "square.stack.3d.up.fill"
        case .reimbursements: return "arrowshape.turn.up.backward.2.fill"
        case .statistics: return "chart.bar.fill"
        case .backup: return "arrow.triangle.2.circlepath.circle.fill"
        case .cloud: return "icloud.fill"
        case .budget: return "doc.plaintext.fill"
        case .recordLocation: return "location.fill"
        case .tags: return "tag.fill"
        case .efficiency: return "timelapse"
        case .personalization: return "sparkles.rectangle.stack.fill"
        case .appearance: return "sun.max.fill"
        }
    }
    // UIKit linkColor is more saturated than AppKit linkColor on this host.
    // Dark value is calibrated to the isolated source screenshot; light is the UIKit palette fallback.
    private static let sourceLinkColor = NSColor(name: "ApolloCost.UIKitLink") { appearance in
        if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
            return NSColor(srgbRed: 10.0/255, green: 132.0/255, blue: 1, alpha: 1)
        }
        return NSColor(srgbRed: 0, green: 122.0/255, blue: 1, alpha: 1)
    }
    fileprivate var tint: Color {
        switch self {
        case .currency: return Color(nsColor: Self.sourceLinkColor)
        case .billImages: return Color(nsColor: .systemPink)
        case .language: return Color(nsColor: .systemMint)
        case .share: return Color(red: 20.0/255, green: 63.0/255, blue: 107.0/255)
        case .faq: return Color(red: 71.0/255, green: 100.0/255, blue: 247.0/255)
        case .guide: return Color(red: 37.0/255, green: 109.0/255, blue: 123.0/255)
        case .time: return Color(red: 71.0/255, green: 100.0/255, blue: 247.0/255)
        case .templates: return Color(red: 245.0/255, green: 83.0/255, blue: 83.0/255)
        case .refunds: return Color(red: 90.0/255, green: 59.0/255, blue: 159.0/255)
        case .map: return Color(nsColor: .systemGreen)
        case .installments: return Color(red: 255.0/255, green: 88.0/255, blue: 88.0/255)
        case .recurring: return Color(nsColor: .systemGreen)
        case .billImport: return Color(nsColor: .systemIndigo)
        case .screenshotImport: return Color(nsColor: .systemOrange)
        case .billExport: return Color(nsColor: .systemYellow)
        case .password: return Color(nsColor: .systemBlue)
        case .categories: return Color(red: 0.0/255, green: 150.0/255, blue: 255.0/255)
        case .feedback: return Color(red: 0.0/255, green: 185.0/255, blue: 103.0/255)
        case .assets: return Color(nsColor: .systemPurple)
        case .reimbursements: return Color(red: 60.0/255, green: 64.0/255, blue: 72.0/255)
        case .statistics: return Color(red: 71.0/255, green: 100.0/255, blue: 247.0/255)
        case .backup: return Color(red: 74.0/255, green: 190.0/255, blue: 151.0/255)
        case .cloud: return Color(red: 68.0/255, green: 79.0/255, blue: 90.0/255)
        case .budget: return Color(red: 255.0/255, green: 109.0/255, blue: 40.0/255)
        case .recordLocation: return Color(nsColor: .black)
        case .tags: return Color(red: 119.0/255, green: 106.0/255, blue: 227.0/255)
        case .efficiency: return Color(red: 127.0/255, green: 102.0/255, blue: 242.0/255)
        case .personalization: return Color(red: 87.0/255, green: 87.0/255, blue: 87.0/255)
        case .appearance: return Color(red: 236.0/255, green: 153.0/255, blue: 75.0/255)
        }
    }
}

@MainActor private final class ReplicaSettingsNavigation: ObservableObject {
    @Published var childTitle = ""
    @Published var childPresented = false
}

struct ReplicaSettingsView: View {
    @Environment(\.ledgerInterfaceText) private var interface
    @Binding var selection: ReplicaSettingsDestination?
    let showBooks: () -> Void
    let showSavings: () -> Void
    @Binding var savingsEnabled: Bool
    let content: (ReplicaSettingsDestination) -> AnyView
    var presentationChanged: (Bool) -> Void = { _ in }
    @Environment(\.colorScheme) private var scheme
    @StateObject private var state = ReplicaSettingsNavigation()

    private var background: Color { Color(white: scheme == .dark ? 0.067 : 0.957) }
    private var card: Color { Color(white: scheme == .dark ? 0.11 : 1) }
    private let groups: [[ReplicaSettingsDestination]] = [
        [.password], [.cloud], [.billImport, .billExport], [.screenshotImport],
        [.recurring, .installments, .categories, .tags, .budget, .reimbursements, .currency]
    ]
    private let preferences: [ReplicaSettingsDestination] = [.assets, .statistics, .templates, .refunds]
    private let recordPreferences: [ReplicaSettingsDestination] = [.recordLocation, .billImages, .time]
    private let lowerGroups: [[ReplicaSettingsDestination]] = [
        [.map], [.backup], [.efficiency, .personalization, .appearance],
        [.faq, .guide], [.feedback, .share], [.language]
    ]

    var body: some View {
        GeometryReader { geometry in
                HStack(spacing: 0) {
                    ScrollView {
                        VStack(spacing: 0) {
                            profile
                            VStack(spacing: 20) {
                                ForEach(groups.indices, id: \.self) { index in
                                    navigationGroup(groups[index])
                                }
                                VStack(spacing: 0) {
                                    ForEach(preferences) { destination in
                                        navigationRow(destination)
                                        separator
                                    }
                                    featureRow("多账本功能", symbol: "books.vertical.fill", tint: Color(red: 103.0/255, green: 113.0/255, blue: 142.0/255), action: showBooks)
                                    separator
                                    featureRow("存钱功能", symbol: "yensign.circle.fill", tint: Color(red: 62.0/255, green: 199.0/255, blue: 11.0/255), isOn: $savingsEnabled, action: showSavings)
                                    ForEach(recordPreferences) { destination in
                                        separator
                                        navigationRow(destination)
                                    }
                                }
                                .background(card, in: RoundedRectangle(cornerRadius: 20))
                                .clipShape(RoundedRectangle(cornerRadius: 20))
                                ForEach(lowerGroups.indices, id: \.self) { index in
                                    navigationGroup(lowerGroups[index])
                                }
                            }
                            .padding(.horizontal, 15).padding(.bottom, 16)
                        }
                    }
                    .safeAreaInset(edge: .top, spacing: 0) { card.frame(height: 50) }
                    .disabled(state.childPresented)
                    .frame(width: geometry.size.width * 0.45)
                    Rectangle().fill(Color.primary.opacity(0.05)).frame(width: 0.5)
                    Group {
                        if let destination = selection {
                            content(destination)
                                .padding(.top, destination.hasEmbeddedHeader ? 0 : 50)
                                .id(destination)
                        }
                        else { Color.clear }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .clipped()
            }
            .background(alignment: .top) { card.frame(height: 50) }
            .background(background)
            .overlay(alignment: .top) {
                Text(interface[state.childTitle.isEmpty ? (selection?.pageTitle ?? "设置") : state.childTitle])
                    .font(.system(size: 14, weight: .semibold))
                    .frame(maxWidth: .infinity).frame(height: 50)
                    .allowsHitTesting(false)
            }
            .onPreferenceChange(ReplicaSettingsHeaderTitleKey.self) { state.childTitle = $0 }
            .onPreferenceChange(ReplicaSettingsPresentationKey.self) { state.childPresented = $0; presentationChanged($0) }
            .onDisappear { presentationChanged(false) }
        }
    }

    private var profile: some View {
        VStack(spacing: 8) {
            Image(systemName: "person.crop.circle.fill")
                .resizable().scaledToFit().foregroundStyle(Color.secondary)
                .frame(width: 70, height: 70).accessibilityHidden(true)
            Text(interface["本机用户"]).font(.system(size: 20, weight: .bold)).frame(height: 25)
        }
        .frame(maxWidth: .infinity).padding(.top, 16).padding(.bottom, 16)
    }

    private func navigationGroup(_ destinations: [ReplicaSettingsDestination]) -> some View {
        VStack(spacing: 0) {
            ForEach(destinations) { destination in
                navigationRow(destination)
                if destination != destinations.last { separator }
            }
        }
        .background(card, in: RoundedRectangle(cornerRadius: 20))
        .clipShape(RoundedRectangle(cornerRadius: 20))
    }

    private func navigationRow(_ destination: ReplicaSettingsDestination) -> some View {
        Button { selection = destination } label: {
            HStack(spacing: 8) {
                icon(destination.symbol, tint: destination.tint)
                Text(interface[destination.title]).font(.system(size: 14, weight: .medium)).lineLimit(1)
                Spacer(minLength: 6)
                if destination == .language {
                    Text(interface[interface.mode.title]).font(.system(size: 13)).foregroundStyle(Color.secondary).lineLimit(1)
                }
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.primary.opacity(0.3))
            }
            .padding(.horizontal, 14).frame(height: 40).frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .background(selection == destination ? Color.primary.opacity(0.035) : Color.clear)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(interface[destination.title])
        .accessibilityAddTraits(selection == destination ? .isSelected : [])
    }

    private func featureRow(_ title: String, symbol: String, tint: Color, isOn: Binding<Bool>? = nil,
                            action: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Button(action: action) {
                HStack(spacing: 8) {
                    icon(symbol, tint: tint)
                    Text(interface[title]).font(.system(size: 14, weight: .medium)).lineLimit(1)
                    Spacer(minLength: 0)
                }.frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(interface["打开" + title])
            Toggle(title, isOn: isOn ?? .constant(true)).labelsHidden()
                .toggleStyle(RecordSettingsSwitch(thumbWidth: 30))
                .disabled(isOn == nil)
                .help(isOn == nil ? "点击本行打开" + title + "。" : "在侧栏显示存钱入口。")
        }
        .padding(.horizontal, 14).frame(height: 40)
    }

    private static let settingsBackground = NSImage(systemSymbolName: "app.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 32, weight: .regular))

    private func icon(_ symbol: String, tint: Color) -> some View {
        // The original composites a regular 16pt symbol over a regular 32pt app.fill image.
        // Retain that natural-size ratio when adapting UIKit images to AppKit.
        let background = Self.settingsBackground
        let foreground = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 16, weight: .regular))
        let size = background?.size ?? NSSize(width: 37, height: 35)
        // AppKit symbol canvases include padding; measured Mac colored ink is 18px.
        let scale = 24 / max(size.width, size.height)
        return ZStack {
            if let background {
                Image(nsImage: background).resizable().renderingMode(.template)
                    .foregroundStyle(tint).frame(width: size.width * scale, height: size.height * scale)
            }
            if let foreground {
                Image(nsImage: foreground).resizable().renderingMode(.template)
                    .foregroundStyle(.white)
                    .frame(width: foreground.size.width * scale, height: foreground.size.height * scale)
            }
        }.frame(width: 18, height: 18).accessibilityHidden(true)
    }

    private var separator: some View {
        Color.clear.frame(height: 0).overlay(alignment: .bottom) {
            Color.primary.opacity(0.055).frame(height: 0.5).padding(.leading, 40)
        }
    }
}
