import ApolloCostCore
import LocalAuthentication
import SwiftUI
import UIKit

@MainActor
final class AppLockCoordinator: ObservableObject {
    struct Capability {
        enum Method { case faceID, touchID, opticID, passcodeOnly, unavailable }
        let method: Method
        let title: String
        let symbol: String
        var isAvailable: Bool { method != .unavailable }
    }

    @Published private(set) var isLocked = false
    @Published private(set) var showsPrivacyShield = false
    @Published private(set) var isAuthenticating = false
    @Published var authError: String?

    private var lastBackgroundedAt: Date?
    private var hasEvaluatedInitialLaunch = false
    private var activeContext: LAContext?
    var locale = Locale.current

    private func localized(_ chinese: String, _ english: String) -> String {
        ledgerLocalized(locale, chinese, english)
    }

    func capabilityInfo() -> Capability {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else {
            return Capability(method: .unavailable, title: localized("设备认证不可用", "Authentication unavailable"),
                              symbol: "lock.slash")
        }
        if context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) {
            switch context.biometryType {
            case .faceID:
                return Capability(method: .faceID, title: localized("面容 ID", "Face ID"), symbol: "faceid")
            case .touchID:
                return Capability(method: .touchID, title: localized("触控 ID", "Touch ID"), symbol: "touchid")
            case .opticID:
                return Capability(method: .opticID, title: localized("视控 ID", "Optic ID"), symbol: "eye")
            default: break
            }
        }
        return Capability(method: .passcodeOnly, title: localized("设备密码", "Device passcode"), symbol: "lock.fill")
    }

    // Protect the first frame, including launches that deliver a URL before scene activation.
    func blocksContent(enabled: Bool) -> Bool {
        isLocked || showsPrivacyShield || (enabled && !hasEvaluatedInitialLaunch)
    }

    func handle(_ phase: ScenePhase, enabled: Bool, delaySeconds: Int, now: Date = Date()) {
        if phase == .background {
            // An older reply must never unlock a subsequent foreground session.
            activeContext?.invalidate()
            activeContext = nil
            isAuthenticating = false
            if enabled, lastBackgroundedAt == nil { lastBackgroundedAt = now }
        }
        guard enabled else {
            if phase == .active { hasEvaluatedInitialLaunch = true }
            lastBackgroundedAt = nil
            showsPrivacyShield = false
            isLocked = false
            return
        }
        guard phase == .active else {
            showsPrivacyShield = true
            return
        }

        let initial = !hasEvaluatedInitialLaunch
        hasEvaluatedInitialLaunch = true
        let needsRelock = lastBackgroundedAt.map {
            isLocked || now.timeIntervalSince($0) >= TimeInterval(delaySeconds)
        } ?? false
        lastBackgroundedAt = nil
        // Authentication itself causes inactive → active. Only consume a real return once.
        if initial || needsRelock {
            lockNow()
            unlock()
        }
        showsPrivacyShield = false
    }

    func lockNow() {
        authError = nil
        isLocked = true
    }

    func unlock() {
        guard isLocked, !isAuthenticating else { return }
        Task {
            guard isLocked, lastBackgroundedAt == nil else { return }
            if await evaluateOwnerAuthentication(reason: localized("解锁 ApolloCost 查看本地账本", "Unlock your ApolloCost ledger")) {
                isLocked = false
            }
        }
    }

    func evaluateOwnerAuthentication(reason: String) async -> Bool {
        guard !isAuthenticating else { return false }
        authError = nil
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else {
            authError = localized("设备认证不可用。请先在系统设置中设置设备密码，再重试。",
                                  "Set up a device passcode in Settings, then try again.")
            return false
        }
        context.localizedCancelTitle = localized("取消", "Cancel")
        activeContext = context
        isAuthenticating = true
        defer {
            if activeContext === context {
                activeContext = nil
                isAuthenticating = false
            }
        }
        do {
            let success = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
            guard activeContext === context else { return false }
            if !success { authError = localized("验证失败，请重试。", "Authentication failed. Try again.") }
            return success
        } catch {
            guard activeContext === context else { return false }
            switch (error as? LAError)?.code {
            case .userCancel, .appCancel, .systemCancel:
                authError = localized("已取消验证，请重试。", "Authentication canceled. Try again.")
            case .passcodeNotSet:
                authError = localized("请先在系统设置中设置设备密码。", "Set up a device passcode in Settings.")
            default:
                authError = localized("验证失败，请重试或使用设备密码。", "Try again or use your device passcode.")
            }
            return false
        }
    }
}

// A root SwiftUI overlay sits underneath sheets and full-screen editors. Host the
// shield above the presenting window without dismissing dirty drafts or pickers.
struct AppLockWindow: UIViewRepresentable {
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.locale) private var locale
    let appLock: AppLockCoordinator
    let covered: Bool

    final class Anchor: UIView {
        weak var ledgerWindow: UIWindow?
        var cover: UIWindow?
        var content: AnyView? { didSet { refresh() } }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            // A full-screen presentation can temporarily detach the anchor.
            if let window { ledgerWindow = window }
            refresh()
        }

        func refresh() {
            guard let content, let scene = ledgerWindow?.windowScene else {
                if let cover {
                    cover.isHidden = true
                    ledgerWindow?.accessibilityElementsHidden = false
                    ledgerWindow?.makeKey()
                    self.cover = nil
                }
                return
            }
            if let host = cover?.rootViewController as? UIHostingController<AnyView> {
                host.rootView = content
                return
            }
            let window = UIWindow(windowScene: scene)
            window.windowLevel = .alert + 1
            window.rootViewController = UIHostingController(rootView: content)
            window.accessibilityViewIsModal = true
            ledgerWindow?.accessibilityElementsHidden = true
            ledgerWindow?.endEditing(true)
            cover = window
            window.makeKeyAndVisible()
        }
    }

    func makeUIView(context: Context) -> Anchor { Anchor() }

    func updateUIView(_ view: Anchor, context: Context) {
        view.content = covered ? AnyView(AppLockOverlayView()
            .environmentObject(appLock)
            .environment(\.ledgerTheme, theme)
            .environment(\.locale, locale)
            .preferredColorScheme(theme.dark ? .dark : .light)) : nil
    }

    static func dismantleUIView(_ view: Anchor, coordinator: ()) { view.content = nil }
}

struct AppLockOverlayView: View {
    @EnvironmentObject private var appLock: AppLockCoordinator
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.locale) private var locale

    var body: some View {
        ZStack {
            LinearGradient(colors: [theme.soft, theme.background, theme.soft],
                           startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea()
            Rectangle().fill(.ultraThinMaterial).ignoresSafeArea()
            ViewThatFits(in: .vertical) {
                lockPanel.fixedSize(horizontal: false, vertical: true)
                ScrollView { lockPanel.frame(maxWidth: .infinity) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("applock.overlay")
    }

    private var lockPanel: some View {
        VStack(spacing: 18) {
            Image(systemName: "lock.shield.fill").font(.system(size: 48))
                .foregroundStyle(theme.accentText).frame(width: 96, height: 96)
                .background(theme.soft, in: Circle())
                .overlay(Circle().strokeBorder(theme.hairline))
                .accessibilityHidden(true)
            Text("ApolloCost").font(.largeTitle.bold())
            if appLock.isLocked {
                Text(ledgerLocalized(locale, "账本已锁定", "Ledger locked")).font(.headline)
                if let error = appLock.authError {
                    Text(error).font(.callout).foregroundStyle(theme.destructive)
                        .accessibilityAddTraits(.updatesFrequently)
                }
                let info = appLock.capabilityInfo()
                let method = info.method == .passcodeOnly ? "密码" : info.title
                let title = info.isAvailable
                    ? ledgerLocalized(locale, "使用\(method)解锁", "Unlock with \(info.title)")
                    : ledgerLocalized(locale, "重试验证", "Try again")
                Button(action: appLock.unlock) {
                    Label(title, systemImage: info.symbol).font(.headline)
                        .padding(.horizontal, 22).frame(minHeight: 50)
                        .foregroundStyle(theme.accentForeground)
                        .background(theme.accent, in: Capsule())
                }
                .disabled(appLock.isAuthenticating)
                .accessibilityIdentifier("applock.unlock")
            }
        }
        .foregroundStyle(theme.text).multilineTextAlignment(.center).padding(24)
    }
}

struct AppLockSettingsView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @EnvironmentObject private var appLock: AppLockCoordinator
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.locale) private var locale
    @State private var error: String?

    private var access: LedgerSettingsAccess { .init(store: controller.store, error: $error) }
    private var enabled: Bool { access.values.appLockEnabled ?? false }

    var body: some View {
        let capability = appLock.capabilityInfo()
        LedgerForm {
            Section {
                HStack(spacing: 14) {
                    Image(systemName: capability.symbol).font(.title).foregroundStyle(theme.accentText)
                        .frame(width: 56, height: 56).background(theme.soft, in: Circle())
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(capability.title).font(.headline)
                        Text(enabled ? localized("账本保护已开启", "Protection on") : localized("账本保护未开启", "Protection off"))
                            .font(.subheadline).foregroundStyle(theme.muted)
                    }
                }.padding(.vertical, 10)
            }
            Section {
                Toggle(localized("开启密码保护", "Enable passcode lock"), isOn: Binding(
                    get: { enabled }, set: changeProtection
                ))
                if enabled {
                    Picker(localized("自动锁定时间", "Auto-lock"),
                           selection: access.binding(\.appLockDelaySeconds, default: 0)) {
                        ForEach(LedgerLocalPreferenceSnapshot.appLockDelayOptions, id: \.self) { seconds in
                            Text(seconds == 0 ? localized("立即锁定", "Immediately")
                                : localized("\(seconds / 60) 分钟后", "After \(seconds / 60) min")).tag(seconds)
                        }
                    }
                    Button(action: appLock.lockNow) {
                        Label(localized("立即锁屏测试", "Test lock now"), systemImage: "lock.fill")
                    }
                }
            } footer: {
                Text(localized("仅在本机通过系统验证身份，ApolloCost 不获取或上传生物信息。开启后，切换应用时立即遮挡金额，进入后台后开始计时。",
                               "Authentication stays on this device. ApolloCost never receives or uploads biometric data. When enabled, amounts are hidden on interruption. The timer starts in the background."))
            }
            .disabled(appLock.isAuthenticating)
        }
        .navigationTitle(localized("密码保护", "Passcode lock"))
        .navigationBarTitleDisplayMode(.inline)
        .ledgerSettingsError($error)
    }

    private func changeProtection(_ value: Bool) {
        guard enabled != value, !appLock.isAuthenticating else { return }
        Task {
            let reason = value ? localized("验证身份以开启密码保护", "Verify to enable passcode lock")
                               : localized("验证身份以关闭密码保护", "Verify to disable passcode lock")
            guard await appLock.evaluateOwnerAuthentication(reason: reason) else {
                error = appLock.authError
                return
            }
            access.save { $0.appLockEnabled = value }
        }
    }

    private func localized(_ chinese: String, _ english: String) -> String {
        ledgerLocalized(locale, chinese, english)
    }
}
