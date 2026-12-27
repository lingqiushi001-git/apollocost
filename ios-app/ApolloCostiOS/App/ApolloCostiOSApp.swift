import ApolloCostCore
import SwiftUI
import UIKit

@main
struct ApolloCostiOSApp: App {
    var body: some Scene {
        WindowGroup { LedgerLaunchView() }
    }
}

private struct LedgerLaunchView: View {
    @StateObject private var externalURLs = ExternalEntryURLCoordinator()
    @State private var controller: AppLedgerController?
    @State private var errorText: String?
    @State private var linkMessage: String?

    var body: some View {
        Group {
            if let controller {
                LedgerSessionView(controller: controller, externalURLs: externalURLs, linkMessage: $linkMessage)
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
        .onOpenURL { url in
            if controller?.isViewingRestoredCopy == true {
                linkMessage = AppLedgerController.restoredCopyLinkMessage
                return
            }
            externalURLs.receive(url, expectedScheme: "apollocost")
        }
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

private struct LedgerSessionView: View {
    @ObservedObject var controller: AppLedgerController
    let externalURLs: ExternalEntryURLCoordinator
    @Binding var linkMessage: String?
    @StateObject private var monetization = MonetizationCoordinator()
    @StateObject private var sharedLedger: SharedLedgerCoordinator

    init(controller: AppLedgerController, externalURLs: ExternalEntryURLCoordinator, linkMessage: Binding<String?>) {
        self.controller = controller
        self.externalURLs = externalURLs
        self._linkMessage = linkMessage
        _sharedLedger = StateObject(
            wrappedValue: SharedLedgerCoordinator(
                ledgerDirectory: controller.primaryLedgerURL.deletingLastPathComponent(),
                isReadOnlyProvider: { [weak controller] in controller?.isViewingRestoredCopy ?? false },
                personalStoreProvider: { [weak controller] in controller?.store }
            )
        )
    }

    var body: some View {
        LedgerRootView(externalURLs: externalURLs, linkMessage: $linkMessage)
            .environmentObject(controller)
            .environmentObject(monetization)
            .environmentObject(sharedLedger)
            .ledgerPresentationPreferences(store: controller.store)
    }
}

private struct LedgerRootView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @EnvironmentObject private var monetization: MonetizationCoordinator
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.locale) private var locale
    @ObservedObject var externalURLs: ExternalEntryURLCoordinator
    @Binding var linkMessage: String?
    @StateObject private var appLock = AppLockCoordinator()
    @State private var primaryLockPolicy = LockPolicy(enabled: false, delaySeconds: 0)
    @State private var quickActionsOpen = false
    @State private var activeTab: LedgerIOSDockItem = .book
    @State private var showsSavings = false
    @State private var assistant = false
    @State private var recorder: LedgerRecordPresentation?
    @State private var recorderIsPresented = false
    @State private var receivedLinkOnActivation = false
    @State private var hasCompletedLaunch = false
    @State private var needsActivation = true
    @State private var ownerID = UUID()

    private var preferences: LedgerLocalPreferenceSnapshot.RecordValues { controller.store.recordPreferencesSnapshot }
    private struct LockPolicy: Equatable {
        let enabled: Bool
        let delaySeconds: Int
    }

    private struct LockState: Equatable {
        let phase: ScenePhase
        let policy: LockPolicy
    }

    // A read-only backup preview must not override the primary device's protection.
    private var lockPolicy: LockPolicy {
        if controller.isViewingRestoredCopy { return primaryLockPolicy }
        let values = preferences
        return LockPolicy(enabled: values.appLockEnabled ?? false, delaySeconds: values.appLockDelaySeconds ?? 0)
    }

    private var canOpenDrafts: Bool {
        scenePhase == .active && !appLock.blocksContent(enabled: lockPolicy.enabled)
    }

    private var assetsEnabled: Bool { preferences.assetsEnabled ?? true }
    private var dockConfig: LedgerIOSDockConfiguration {
        LedgerIOSDockConfiguration.resolve(values: preferences, assetsEnabled: assetsEnabled)
    }

    var body: some View {
        let policy = lockPolicy
        let covered = appLock.blocksContent(enabled: policy.enabled) || (policy.enabled && scenePhase != .active)
        ledgerContent
            .environmentObject(appLock)
            .allowsHitTesting(!covered)
            .accessibilityHidden(covered)
            .sheet(item: $monetization.presentedPaywall) { presentation in
                ProPaywallView(presentation: presentation)
                    .environmentObject(monetization)
            }
            .overlay {
                if covered { theme.background.ignoresSafeArea() }
            }
            .background(AppLockWindow(appLock: appLock, covered: covered))
            .onChange(of: locale, initial: true) { appLock.locale = locale }
            .onChange(of: LockState(phase: scenePhase, policy: policy), initial: true) {
                primaryLockPolicy = policy
                appLock.handle(scenePhase, enabled: policy.enabled, delaySeconds: policy.delaySeconds)
            }
    }

    private var ledgerContent: some View {
        // Reserve the dock's actual height outside NavigationStack and GeometryReader.
        VStack(spacing: 0) {
            Group {
                if controller.isViewingRestoredCopy {
                    RestoredLedgerPreview()
                } else {
                    switch activeTab {
                    case .trend: StatsView()
                    case .asset: AssetsView()
                    case .settings: SettingsView(onReturnToLedger: showLedger)
                    default: LedgerHomeView(quickActionsOpen: $quickActionsOpen, onRecord: openOrdinaryDraft)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if !controller.isViewingRestoredCopy {
                dock
                    .accessibilityHidden(quickActionsOpen)
                    .overlay {
                        if quickActionsOpen {
                            QuickActionScrim(isOpen: $quickActionsOpen)
                        }
                    }
            }
        }
        .background(theme.background.ignoresSafeArea())
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 6) {
                if controller.isViewingRestoredCopy { restoredCopyBanner }
                if let linkMessage {
                    HStack(alignment: .top) {
                        Label(linkMessage, systemImage: "info.circle")
                            .font(.footnote).frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityAddTraits(.updatesFrequently)
                        Button("关闭", systemImage: "xmark") { self.linkMessage = nil }.labelStyle(.iconOnly)
                    }
                    .padding(12).background(theme.card, in: RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal, 16)
                }
            }
        }
        .onChange(of: activeTab) { quickActionsOpen = false }
        .onChange(of: recorderIsPresented) { if recorderIsPresented { quickActionsOpen = false } }
        .sheet(isPresented: $showsSavings) { SavingsView() }
        .fullScreenCover(isPresented: $assistant) { AssistantPreview() }
        .fullScreenCover(item: $recorder, onDismiss: {
            externalURLs.finishPending(ownerID: ownerID)
            recorderIsPresented = false
        }) { QuickRecordSheet(presentation: $0) }
        .onChange(of: externalURLs.delivery?.id, initial: true) { _, _ in
            if canOpenDrafts { consumeExternalURLs() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                needsActivation = true
                receivedLinkOnActivation = false
            }
        }
        .task(id: canOpenDrafts) {
            guard canOpenDrafts else { return }
            consumeExternalURLs()
            // Launch URL delivery and UIKit activation may arrive in either order.
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            guard canOpenDrafts, !Task.isCancelled else { return }
            if needsActivation {
                needsActivation = false
                let firstLaunch = !hasCompletedLaunch
                hasCompletedLaunch = true
                if !receivedLinkOnActivation, preferences.launchIntoEntry == true,
                   firstLaunch || preferences.quickEntryMode == .foreground {
                    openOrdinaryDraft()
                }
            }
        }
        .task(id: controller.ledgerURL) {
            guard !controller.isViewingRestoredCopy else {
                if externalURLs.delivery != nil { consumeExternalURLs() }
                return
            }
            while !Task.isCancelled {
                runRecurringIfActive()
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { controller.store.endRecurringForegroundSession() }
            if phase == .active { runRecurringIfActive() }
        }
        .onChange(of: controller.store.automaticallyExecutingRecurringBooks) { _, _ in runRecurringIfActive() }
        .onChange(of: controller.store.activeBookID) { _, _ in runRecurringIfActive() }
        .onChange(of: assetsEnabled) { _, enabled in
            if !enabled, activeTab == .asset { activeTab = .book }
        }
        .onChange(of: dockConfig.visibleItems) { _, visible in
            if !visible.contains(activeTab) { activeTab = .book }
        }
    }

    private func runRecurringIfActive() {
        guard scenePhase == .active, !controller.isViewingRestoredCopy else { return }
        controller.scanRecurring { UIApplication.shared.applicationState == .active }
    }

    private var canPresentDraft: Bool {
        guard canOpenDrafts, !recorderIsPresented, !assistant, !showsSavings else { return false }
        // Secondary editors, templates and detail covers all present over this window.
        return !UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .contains { !$0.isHidden && $0.rootViewController?.presentedViewController != nil }
    }

    private func openOrdinaryDraft() {
        guard canPresentDraft, externalURLs.delivery == nil,
              controller.canWrite(bookID: controller.store.activeBookID) else { return }
        recorderIsPresented = true
        recorder = .init(draft: controller.store.makeDraft(kind: .expense),
            assetSession: .init(assetsEnabledAtOpening: assetsEnabled, isOrdinaryNew: true))
    }

    private func consumeExternalURLs() {
        guard canOpenDrafts else { return }
        while let next = externalURLs.delivery,
              let delivery = externalURLs.claim(next.id, ownerID: ownerID) {
            receivedLinkOnActivation = true
            defer { externalURLs.finishDelivery(delivery.id, ownerID: ownerID) }
            do {
                guard !controller.isViewingRestoredCopy else {
                    linkMessage = AppLedgerController.restoredCopyLinkMessage
                    continue
                }
                let request = try LedgerExternalEntryRequest.parse(delivery.url.absoluteString,
                    expectedScheme: delivery.expectedScheme)
                switch externalURLs.pendingDisposition(for: request) {
                case .identical: continue
                case .sameIDDifferentPayload:
                    linkMessage = "同一请求编号的内容不同。当前草稿已保留。"
                    continue
                case .anotherRequest:
                    linkMessage = "当前已有外链草稿。请先保存或关闭草稿，再打开新链接。"
                    continue
                case .available: break
                }
                guard canPresentDraft else {
                    linkMessage = "当前已有页面或草稿打开。请先关闭，再重新打开记账链接。"
                    continue
                }
                let draft = try controller.prepareExternalDraft(request)
                guard externalURLs.beginPending(request, ownerID: ownerID) else { continue }
                controller.markExternalDraftOpened(request)
                linkMessage = nil
                recorderIsPresented = true
                recorder = .init(draft: draft, usesOrdinaryPreferences: false, isExternalConfirmation: true)
            } catch {
                linkMessage = error.localizedDescription
            }
        }
    }

    private func showLedger() {
        activeTab = .book
    }

    private var restoredCopyBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(localized("正在查看恢复副本", "Viewing a restored copy"), systemImage: "lock.shield").font(.headline)
            Text(localized("只读安全模式 / 周期自动执行已关闭", "Read-only safe mode · Recurring automation is off"))
                .font(.footnote)
            Button(localized("返回主账本", "Return to primary ledger")) {
                do {
                    try controller.returnToPrimaryLedger()
                    showLedger()
                    linkMessage = nil
                } catch {
                    linkMessage = error.localizedDescription
                }
            }.buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12).background(theme.soft, in: RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal, 16).padding(.vertical, 4)
    }

    private var dock: some View {
        let config = dockConfig
        let primaryItems = config.primaryBarItems.filter { $0 != .assistant }
        let overflowItems = config.overflowBarItems.filter { $0 != .assistant }
        return HStack(spacing: 12) {
            HStack(spacing: 4) {
                ForEach(primaryItems) { item in
                    let selected = isSelected(item)
                    Button { activate(item) } label: {
                        dockLabel(dockTitle(item), icon: dockIcon(item), selected: selected, isAssistant: false)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
                if !overflowItems.isEmpty {
                    let overflowSelected = overflowItems.contains(where: isSelected)
                    Menu {
                        ForEach(overflowItems) { item in
                            Button {
                                activate(item)
                            } label: {
                                Label(dockTitle(item), systemImage: dockIcon(item))
                            }
                        }
                    } label: {
                        dockLabel(overflowSelected ? dockTitle(activeTab) : localized("更多", "More"),
                                  icon: overflowSelected ? dockIcon(activeTab) : "ellipsis",
                                  selected: overflowSelected)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityAddTraits(overflowSelected ? .isSelected : [])
                }
            }
            .padding(4).frame(height: 60)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(theme.dark ? 0.14 : 0.8)))
            .shadow(color: .black.opacity(0.12), radius: 10, y: 5)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 6)
        .background(alignment: .bottom) {
            LinearGradient(
                stops: [
                    .init(color: theme.background.opacity(0), location: 0.0),
                    .init(color: theme.background.opacity(0.88), location: 0.38),
                    .init(color: theme.background, location: 0.72),
                    .init(color: theme.background, location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 60)
            .allowsHitTesting(false)
        }
    }

    private var assistantFloatingButton: some View {
        Button { assistant = true } label: {
            Text("✦").font(.system(size: 30)).frame(width: 60, height: 60)
                .foregroundStyle(theme.accentText)
                .background(theme.accent.opacity(0.15), in: Circle())
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(theme.dark ? 0.14 : 0.8)))
                .shadow(color: .black.opacity(0.12), radius: 10, y: 5)
        }
        .accessibilityLabel(localized("AI 财务助手", "AI financial assistant"))
    }

    private func dockLabel(_ title: String, icon: String, selected: Bool, isAssistant: Bool = false) -> some View {
        VStack(spacing: 3) {
            if isAssistant {
                Text("✦")
                    .font(.system(size: 18, weight: .semibold))
                    .frame(height: 22)
            } else {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .medium))
                    .frame(height: 22)
            }
            Text(title).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(selected ? theme.accentText : theme.muted)
        .background(selected ? theme.accent.opacity(theme.dark ? 0.20 : 0.13) : .clear, in: Capsule())
        .contentShape(Capsule())
    }

    private func isSelected(_ item: LedgerIOSDockItem) -> Bool {
        switch item {
        case .book, .trend, .asset, .settings: return activeTab == item
        case .saving, .add, .assistant: return false
        }
    }

    private func activate(_ item: LedgerIOSDockItem) {
        switch item {
        case .add: openOrdinaryDraft()
        case .saving: showsSavings = true
        case .assistant: assistant = true
        case .book, .trend, .asset, .settings: activeTab = item
        }
    }

    private func dockTitle(_ item: LedgerIOSDockItem) -> String {
        localized(item.chineseTitle, item.englishTitle)
    }

    private func dockIcon(_ item: LedgerIOSDockItem) -> String {
        item.systemImage
    }

    private func localized(_ chinese: String, _ english: String) -> String {
        ledgerLocalized(locale, chinese, english)
    }
}

private struct RestoredLedgerPreview: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    @State private var bookID: UUID?

    var body: some View {
        let document = controller.store.searchDocument
        let selectedBookID = bookID ?? controller.store.activeBookID
        let books = document.books
        let accounts = document.accounts.filter { $0.bookID == selectedBookID }
        let entries = document.entries.filter { $0.bookID == selectedBookID }.sorted { $0.accountingDate > $1.accountingDate }
        LedgerForm {
            if !books.isEmpty {
                Picker("账本", selection: Binding(get: { selectedBookID }, set: { bookID = $0 })) {
                    ForEach(books) { Text($0.name).tag(Optional($0.id)) }
                }
            }
            if !accounts.isEmpty {
                Section("账户") {
                    ForEach(accounts) { Label($0.name, systemImage: "wallet.bifold") }
                }
            }
            Section("流水") {
                if entries.isEmpty { Text("此账本暂无流水").foregroundStyle(theme.muted) }
                ForEach(entries) { entry in
                    LabeledContent {
                        Text(Money.inputString(entry.amountMinor)).monospacedDigit()
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(entry.category.isEmpty ? entry.kind.title : entry.category)
                            if !entry.note.isEmpty { Text(entry.note) }
                            Text(entry.accountingDate.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption).foregroundStyle(theme.muted)
                        }
                    }
                }
            }
        }
        .onChange(of: controller.ledgerURL) { _, _ in bookID = nil }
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
