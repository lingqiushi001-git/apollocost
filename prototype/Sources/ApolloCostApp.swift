import SwiftUI
import CoreText
import AppKit
import Combine

@main @MainActor struct ApolloCostApp: App {
    private let store: LedgerStore
    private let opensRestoredCopy: Bool
    private let restoredCopyDirectory: URL?
    private let recurringTimer = Timer.publish(every: 30, on: .main, in: .common).autoconnect()
    @StateObject private var externalURLCoordinator = ExternalEntryURLCoordinator()
    private var previewWidth: CGFloat? { previewSize("ApolloCostPreviewWidth") }
    private var previewHeight: CGFloat? { previewSize("ApolloCostPreviewHeight") }
    private var externalURLScheme: String { Self.isIsolatedPreview ? "apollocost-validation" : "apollocost" }
    private func previewSize(_ key: String) -> CGFloat? {
        guard Self.isIsolatedPreview, let value = Bundle.main.object(forInfoDictionaryKey: key) as? Double else { return nil }
        return CGFloat(value)
    }

    private static var isIsolatedPreview: Bool { ReplicaPreviewClock.isIsolatedPreview }

    init() {
        for name in ["ICDIN-Bold", "Quicksand-Bold"] {
            if let url = Bundle.main.url(forResource: name, withExtension: "ttf") { CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil) }
        }
        let arguments = ProcessInfo.processInfo.arguments
        let opensCopy = arguments.contains(LedgerBackupRestore.openCopyArgument)
        opensRestoredCopy = opensCopy
        let ledgerURL: URL
        let startup: LedgerStartup.Result
        if opensCopy {
            do {
                (ledgerURL, startup) = try LedgerStartup.prepareRestoredCopy(arguments: arguments,
                    primaryLedger: LedgerStore.defaultFileURL())
                restoredCopyDirectory = ledgerURL.deletingLastPathComponent()
            } catch {
                let message = NSLocalizedString("无法打开恢复副本。", tableName: "ApolloInterface", comment: "")
                LedgerPreferenceContext.failClosed(message: message + "\n" + error.localizedDescription)
                ledgerURL = Bundle.main.bundleURL
                restoredCopyDirectory = nil
                startup = LedgerStartup.Result(preferences: LedgerPreferenceContext.active, migrationError: error)
            }
        } else {
            ledgerURL = LedgerStore.defaultFileURL()
            restoredCopyDirectory = nil
            let legacySource = (Bundle.main.object(forInfoDictionaryKey: "ApolloCostLegacyLedger") as? String)
                .map { URL(fileURLWithPath: $0) }
            startup = LedgerStartup.prepare(legacySource: legacySource, destination: ledgerURL,
                fallback: UserDefaults.standard, portablePreview: LedgerPortablePreview.isEnabled)
        }
        if !opensCopy, Self.isIsolatedPreview, startup.migrationError == nil, startup.preferences.lastErrorMessage == nil,
           startup.preferences.string(forKey: "ApolloCost.activeBookID") == nil,
           let book = Bundle.main.object(forInfoDictionaryKey: "ApolloCostPreviewInitialBookID") as? String {
            startup.preferences.set(book, forKey: "ApolloCost.activeBookID")
        }
        store = LedgerStore(fileURL: ledgerURL, preferences: startup.preferences,
            startupMigrationError: startup.migrationError, allowSeeding: !opensCopy)
        if Self.isIsolatedPreview, let appearance = Bundle.main.object(forInfoDictionaryKey: "ApolloCostPreviewAppearance") as? String {
            NSApplication.shared.appearance = NSAppearance(named: appearance == "dark" ? .darkAqua : .aqua)
        }
    }

    var body: some Scene {
        WindowGroup("ApolloCost") {
            LedgerView(store: store, externalURLCoordinator: externalURLCoordinator, restoredCopyDirectory: restoredCopyDirectory)
                .frame(minWidth: 980, minHeight: 680)
                .ignoresSafeArea(.container, edges: .top)
                .frame(width: previewWidth, height: previewHeight)
                .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
                .onOpenURL {
                    guard !opensRestoredCopy else { return }
                    externalURLCoordinator.receive($0, expectedScheme: externalURLScheme)
                }
                .onAppear(perform: runForegroundRecurringPlans)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    runForegroundRecurringPlans()
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
                    store.endRecurringForegroundSession()
                }
                .onReceive(recurringTimer) { _ in runForegroundRecurringPlans() }
                .onReceive(store.$activeBookID.dropFirst().receive(on: RunLoop.main)) { _ in
                    runForegroundRecurringPlans()
                }
                .onReceive(store.$automaticallyExecutingRecurringBooks.dropFirst().receive(on: RunLoop.main)) { _ in
                    runForegroundRecurringPlans()
                }
        }
        .handlesExternalEvents(matching: ["*"])
        .windowStyle(.hiddenTitleBar)
        .windowResizability(Self.isIsolatedPreview && !LedgerPortablePreview.isEnabled ? .contentSize : .automatic)
        .defaultSize(width: previewWidth ?? 1335, height: previewHeight ?? 1027)
    }

    private func runForegroundRecurringPlans() {
        guard NSApp.isActive, !opensRestoredCopy else { return }
        Task { await store.runForegroundRecurringPlans(now: ReplicaPreviewClock.now) { NSApp.isActive } }
    }
}
