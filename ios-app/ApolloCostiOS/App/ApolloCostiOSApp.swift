import ApolloCostCore
import SwiftUI

@main
struct ApolloCostiOSApp: App {
    var body: some Scene {
        WindowGroup { LedgerLaunchView().environment(\.locale, Locale(identifier: "zh_CN")) }
    }
}

private struct LedgerLaunchView: View {
    @State private var controller: AppLedgerController?
    @State private var errorText: String?
    @AppStorage("ios.palette") private var palette = LedgerPalette.celadon
    @AppStorage("ios.dark") private var dark = false
    @AppStorage("ios.semantic") private var mode = LedgerColorMode.redExpense

    var body: some View {
        let theme = LedgerTheme(palette: palette, dark: dark, mode: mode)
        Group {
            if let controller {
                LedgerRootView().environmentObject(controller)
            } else if let errorText {
                ContentUnavailableView {
                    Label("无法打开本地账本", systemImage: "externaldrive.badge.exclamationmark")
                } description: {
                    Text(errorText)
                } actions: {
                    Button("重新打开", action: openLedger)
                }
            } else {
                ProgressView("正在打开账本").task { openLedger() }
            }
        }
        .environment(\.ledgerTheme, theme)
        .preferredColorScheme(dark ? .dark : .light)
        .foregroundStyle(theme.text)
        .tint(theme.accentText)
    }

    private func openLedger() {
        do {
            let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            controller = try AppLedgerController(ledgerURL: documents.appendingPathComponent("ApolloCost/ledger.json"))
            errorText = nil
        } catch {
            errorText = error.localizedDescription
        }
    }
}

private enum LedgerTab: String, CaseIterable {
    case ledger = "账本", stats = "统计", assets = "资产", settings = "我的"
    var icon: String {
        switch self {
        case .ledger: "book.closed"
        case .stats: "chart.bar.xaxis"
        case .assets: "wallet.bifold"
        case .settings: "person.crop.circle"
        }
    }
}

private struct LedgerRootView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.ledgerTheme) private var theme
    @AppStorage(AssetPreferences.enabledKey) private var assetsEnabled = true
    @State private var tab = LedgerTab.ledger
    @State private var assistant = false

    private var showsAssets: Bool {
        LedgerAssetsUIPolicy.showsAssetsNavigation(assetsEnabled: assetsEnabled)
    }

    var body: some View {
        Group {
            switch tab {
            case .ledger: LedgerHomeView()
            case .stats: StatsView()
            case .assets: AssetsView()
            case .settings: SettingsView(onReturnToLedger: { tab = .ledger })
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.background.ignoresSafeArea())
        .safeAreaInset(edge: .bottom, spacing: 0) { dock }
        .fullScreenCover(isPresented: $assistant) { AssistantPreview() }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                controller.store.runDueRecurringPlans(now: Date())
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
            }
        }
        .onChange(of: controller.store.activeBookID) { _, _ in
            if scenePhase == .active { controller.store.runDueRecurringPlans(now: Date()) }
        }
        .onChange(of: showsAssets) { _, enabled in
            if !enabled, tab == .assets { tab = .ledger }
        }
    }

    private var dock: some View {
        HStack(spacing: 10) {
            HStack(spacing: 0) {
                ForEach(LedgerTab.allCases.filter { $0 != .assets || showsAssets }, id: \.self) { item in
                    Button {
                        tab = item
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: item.icon).font(.system(size: 19, weight: .medium))
                            Text(item.rawValue).font(.caption2.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .foregroundStyle(item == tab ? theme.accentText : theme.muted)
                        .background(item == tab ? theme.accent.opacity(theme.dark ? 0.20 : 0.13) : .clear, in: Capsule())
                        .contentShape(Capsule())
                    }.accessibilityAddTraits(item == tab ? .isSelected : [])
                }
            }.padding(4).frame(height: 60)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(theme.dark ? 0.14 : 0.8)))
                .shadow(color: .black.opacity(0.12), radius: 10, y: 5)
            Button { assistant = true } label: {
                Text("✦").font(.system(size: 30)).frame(width: 60, height: 60)
                    .foregroundStyle(theme.accentText)
                    .background(theme.accent.opacity(0.15), in: Circle())
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(theme.dark ? 0.14 : 0.8)))
                    .shadow(color: .black.opacity(0.12), radius: 10, y: 5)
            }.accessibilityLabel("AI 财务助手")
        }.buttonStyle(.plain).padding(.horizontal, 16).padding(.vertical, 5)
    }
}

private struct AssistantPreview: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerTheme) private var theme
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Text("✦").font(.system(size: 46)).foregroundStyle(theme.accentText)
                    Text("AI 财务助手").font(.largeTitle.bold())
                    Text("Phase 6 远期预留 · 现阶段暂缓").foregroundStyle(theme.muted)
                    VStack(alignment: .leading, spacing: 19) {
                        capability("magnifyingglass", "自然语言自动检索", "按时间、账户或消费场景查找账单。")
                        Divider()
                        capability("text.bubble", "对话记账", "从描述中提取金额、分类和账户，供你确认。")
                        Divider()
                        capability("chart.xyaxis.line", "智能分析", "结合收支结构与资产趋势解读变化。")
                    }.ledgerCard()
                }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
            }.background(theme.background)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("关闭") { dismiss() } } }
        }
    }

    private func capability(_ icon: String, _ title: String, _ description: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon).foregroundStyle(theme.accentText).frame(width: 24)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.headline)
                Text(description).font(.subheadline).foregroundStyle(theme.muted)
            }
        }
    }
}
