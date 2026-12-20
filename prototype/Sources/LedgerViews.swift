import SwiftUI
import Combine
import AppKit
import UniformTypeIdentifiers

@MainActor private enum ExternalEntryURLMessagePresenter {
    private static var isPresenting = false

    static func show(_ message: String) {
        guard !isPresenting else { return }
        isPresenting = true
        defer { isPresenting = false }
        let alert = NSAlert()
        alert.messageText = "记账链接"
        alert.informativeText = message
        alert.alertStyle = .informational
        alert.addButton(withTitle: "好")
        alert.runModal()
    }
}

private enum LedgerRoute: Hashable {
    case overview
    case allEntries
    case categoryEntries(UUID?, EntryKind, DateInterval)
    case derivedCategoryEntries(String, Date)
    case reimbursements
    case budget
    case statistics
    case assets
    case savings
    case screenshotImport
    case settings
    case account(UUID)
}

/// UI-only entry gating; existing refund drafts and saved entry kinds remain intact.
private enum LedgerRefundEntryPolicy {
    static func recordableKinds(refundsEnabled: Bool?, currentKind: EntryKind) -> [EntryKind] {
        EntryKind.recordableCases.filter { $0 != .refund || refundsEnabled != false || currentKind == .refund }
    }

    static func permitsKindChange(from currentKind: EntryKind, to newKind: EntryKind,
                                  isEditing: Bool, refundsEnabled: Bool?) -> Bool {
        if isEditing && currentKind == .refund { return false }
        return newKind != .refund || refundsEnabled != false || currentKind == .refund
    }
}

private enum LedgerAuxiliarySheet: String, Identifiable {
    case templates
    case generalSearch
    case csvImport
    case installments
    case recurring
    case savingsEditor, language, dailyReminder
    case settingsPreferences, assetGroups, appearance, numberFonts, urlHelp, localHelp, statisticsSort, accountSort, assetGroupSort, mainNavigationSort, pendingReimbursements, monthStartDay, feedbackDraft
    var id: String { rawValue }
}

private struct ExternalEntryEditorRoute: Identifiable {
    let id = UUID()
    let request: LedgerExternalEntryRequest
    let draft: EntryDraft
}

private struct CopiedEntryEditorRoute: Identifiable {
    let id = UUID()
    let sourceBookID: UUID
    let draft: EntryDraft
}

private struct AssetAccountCreationRoute: Identifiable {
    let id = UUID()
    let session: LedgerAssetDetailSession
    let preferenceScopeID: ObjectIdentifier
    let ownerOptions: LedgerAssetOwnerOptions

    init(openingBookID: UUID, preferenceScopeID: ObjectIdentifier, ownerOptions: LedgerAssetOwnerOptions) {
        session = LedgerAssetDetailSession(openedInBookID: openingBookID, wasInRecordScope: true)
        self.preferenceScopeID = preferenceScopeID; self.ownerOptions = ownerOptions
    }

    func allowsCommit(activeBookID: UUID?, currentScopeID: ObjectIdentifier, bookIsAvailable: Bool) -> Bool {
        preferenceScopeID == currentScopeID && session.allowsWrites(activeBookID: activeBookID,
            isInRecordScope: bookIsAvailable)
    }
}

private struct LedgerInstallmentSheet: View {
    @ObservedObject var store: LedgerStore
    let close: () -> Void
    var initialPlanID: UUID? = nil
    var embedded = false

    var body: some View {
        ReplicaInstallmentsView(
            store: store,
            close: close,
            onCreate: { draft in store.createInstallmentPlan(draft, now: ReplicaPreviewClock.now) },
            onPost: { planID, termIDs, now in
                store.postInstallmentTerms(planID: planID, capturedTermIDs: termIDs, now: now)
            },
            onDelete: { planID in store.deleteInstallmentPlan(planID) },
            onDeleteKeepingBills: { planID, bookID in
                store.deleteArchivedInstallmentPlanKeepingBills(planID: planID, bookID: bookID)
            },
            onClosePending: { planID, bookID, termIDs, now in
                store.closePendingInstallmentTerms(planID: planID, bookID: bookID, capturedTermIDs: termIDs, now: now)
            },
            onSetArchive: { planID, bookID, archived, now in
                store.setInstallmentPlanArchived(planID: planID, bookID: bookID, archived: archived, now: now)
            },
            initialPlanID: initialPlanID, embedded: embedded
        )
    }
}

private struct LedgerRecurringSheet: View {
    @ObservedObject var store: LedgerStore
    let close: () -> Void
    var embedded = false

    private var summaries: [ReplicaRecurringPlanSummary] {
        store.currentRecurringPlans.map { plan in
            ReplicaRecurringPlanSummary(
                id: plan.id, bookID: plan.bookID, name: plan.name, kind: plan.kind,
                amountMinor: plan.amountMinor, accountID: plan.accountID,
                categoryID: plan.categoryID, note: plan.note,
                startDate: plan.startAt, totalCount: plan.totalOccurrences,
                remainingCount: plan.remainingCount, nextDate: plan.nextDueAt,
                nextOccurrenceToken: plan.pendingOccurrenceID, semanticRevision: plan.semanticRevision,
                timeZoneIdentifier: plan.timeZoneIdentifier, isPaused: plan.isPaused,
                rule: plan.effectiveRule, isUnlimited: plan.isUnlimited == true,
                endDate: plan.endDate, consumedCount: plan.consumedCount,
                isReimbursable: plan.isReimbursable,
                excludeFromIncomeExpense: plan.excludeFromIncomeExpense,
                excludeFromBudget: plan.excludeFromBudget, tagIDs: plan.tagIDs,
                foreignAmount: plan.foreignAmount, transfer: plan.transfer
            )
        }
    }

    private func domainDraft(_ draft: ReplicaRecurringDraft, replacing id: UUID? = nil) -> LedgerRecurringPlanDraft? {
        guard store.activeBookID == draft.originatingBookID else { return nil }
        let previous = id.flatMap { target in store.currentRecurringPlans.first { $0.id == target } }
        if id != nil && previous == nil { return nil }
        // A legacy daily/finite plan needs no new on-disk fields just because
        // its name or existing date/count fields were edited in the new form.
        var rule = draft.rule
        if previous?.rule == nil, !draft.isUnlimited, rule == .daily(everyDays: 1) {
            rule = nil
        }
        let intervalDays: Int
        if case .daily(let days)? = rule { intervalDays = days }
        else { intervalDays = 1 }
        return LedgerRecurringPlanDraft(
            id: id ?? UUID(), bookID: draft.bookID, name: draft.name, kind: draft.kind,
            accountID: draft.accountID, categoryID: draft.categoryID,
            amountMinor: draft.amountMinor, note: draft.note,
            startAt: draft.startDate, endDate: draft.endDate,
            intervalDays: intervalDays, totalOccurrences: draft.isUnlimited ? 0 : draft.totalCount,
            timeZoneIdentifier: previous?.timeZoneIdentifier ?? draft.timeZoneIdentifier ?? TimeZone.current.identifier,
            rule: rule, isUnlimited: draft.isUnlimited ? true : nil,
            isReimbursable: draft.isReimbursable,
            excludeFromIncomeExpense: draft.excludeFromIncomeExpense,
            excludeFromBudget: draft.excludeFromBudget, tagIDs: draft.tagIDs,
            foreignAmount: draft.foreignAmount, transfer: draft.transfer
        )
    }

    var body: some View {
        ReplicaRecurringView(
            store: store, plans: summaries, close: close,
            onCreate: { draft in
                guard let value = domainDraft(draft) else { return "当前账本不可用，请重新打开周期管理。" }
                return store.createRecurringPlan(value, now: ReplicaPreviewClock.now, originatingBookID: draft.originatingBookID)
            },
            onUpdate: { id, draft in
                guard let value = domainDraft(draft, replacing: id) else { return "周期计划已变化，请重新打开后再修改。" }
                return store.updateRecurringPlan(value, now: ReplicaPreviewClock.now, originatingBookID: draft.originatingBookID)
            },
            onPause: { store.setRecurringPlanPaused($0, paused: true, now: ReplicaPreviewClock.now) },
            onResume: { id, mode in
                let error = store.setRecurringPlanPaused(id, paused: false, now: ReplicaPreviewClock.now, mode: mode)
                if error == nil, mode == .catchUp {
                    Task { await store.runForegroundRecurringPlans(now: ReplicaPreviewClock.now) { NSApp.isActive } }
                }
                return error
            },
            onDelete: { store.deleteRecurringPlan($0) },
            onConfirmOccurrence: { planID, token, revision, confirmedAt, confirmedRate in
                await MainActor.run {
                    store.postRecurringOccurrence(planID: planID, capturedOccurrenceID: token, capturedRevision: revision, now: confirmedAt, confirmedRate: confirmedRate)
                }
            },
            embedded: embedded
        )
    }
}

@MainActor private final class LedgerViewState: ObservableObject {
    let externalURLWindowID = UUID()
    @Published var selection: LedgerRoute? = .overview
    @Published var backupMessage: String?
    @Published var restoredCopyOffer: URL?
    @Published var preferenceMessage: String?
    @Published var assetAccountID: UUID?
    @Published var assetDisplayReferenceDate = ReplicaPreviewClock.now
    @Published var showsSettingsMenu = false
    @Published var settingsDestination: ReplicaSettingsDestination?
    @Published var settingsPresentationOpen = false
    var didApplyStartupPreference = false
    var quickEntryActivation = LedgerQuickEntryActivation()
    weak var activationHost: NSView?
    @Published var settingsHelp = ""
    @Published var settingsInitialPreferences = "记账偏好设置"
    @Published var auxiliarySheet: LedgerAuxiliarySheet?
    var savingsDraft: ReplicaSavingsDraft?
    @Published var pendingReimbursementBookID: UUID?
    var reimbursementScope: Set<UUID>?
    var opensCompletedReimbursements = false
    @Published var showsReceipt = false
    @Published var overviewDetail: LedgerSearchEntryIdentity?
    @Published var overviewMovedDetail: LedgerSearchEntryIdentity?
    @Published var overviewRepeatBookID: UUID?
    @Published var categoryRoute: ReplicaCategoryStatisticsRoute?
    @Published var emptyAccountDeletionID: UUID?
    @Published var externalEntryRoute: ExternalEntryEditorRoute?
    @Published var externalURLMessage: String?
    @Published var copiedEntryRoute: CopiedEntryEditorRoute?
    @Published var templateParentRoute: TemplateParentRoute?
    @Published var ordinaryEntryRoute: OrdinaryEntryRoute?
    @Published var assetAccountCreationRoute: AssetAccountCreationRoute?
    @Published var entryCopyMessage: String?
}

@MainActor private final class EntryListViewState: ObservableObject {
    @Published var searchText = ""
    @Published var selectedKind: EntryKind?
    @Published var selectedAccountID: UUID?
    @Published var dateFilter: EntryDateFilter = .all
    @Published var selectedCategoryID: UUID?
    @Published var selectedTagID: UUID?
    @Published var amountQuery = ""
    @Published var presetName = ""
    @Published var presetMessage: String?
    @Published var batchMode = false
    @Published var selectedBatchIDs: Set<UUID> = []
    @Published var batchNote = ""
    @Published var batchTagID: UUID?
    @Published var batchCategoryID: UUID?
    @Published var batchDate = Date()
    @Published var batchAccountID: UUID?
    @Published var batchMessage: String?
    @Published var customStart = Calendar.current.dateInterval(of: .month, for: Date())?.start ?? Date()
    @Published var customEnd = Date()
    @Published var appliedInitialFilter = false
}

@MainActor private final class ReimbursementFormState: ObservableObject {
    @Published var amountText: String
    @Published var accountID: UUID?
    @Published var date = Date()
    @Published var remainderPolicy: ReimbursementRemainderPolicy = .keepPending
    @Published var validationMessage: String?
    @Published var inlineValidationMessage: String?
    @Published var note = ""
    @Published var panel: String?
    @Published var pendingDate = Date()
    @Published var confirmsPartial = false

    let selection: LedgerStore.ReimbursementSelection?

    init(amountText: String, accountID: UUID?, selection: LedgerStore.ReimbursementSelection?) {
        self.selection = selection
        self.amountText = amountText
        self.accountID = accountID
    }
}

@MainActor private final class MonthlyBudgetViewState: ObservableObject {
    @Published var selectedMonth = Date()
    @Published var amountText = ""
    @Published var message: String?
    @Published var categoryID: UUID?
    @Published var categoryAmountText = ""
    @Published var categoryMessage: String?
}

@MainActor private final class StatisticsViewState: ObservableObject {
    @Published var start = Calendar.current.dateInterval(of: .month, for: Date())?.start ?? Date()
    @Published var end = Date()
    @Published var groupByParent = false
    @Published var groupIncomeByParent = false
    @Published var showsPercentChange = false
    @Published var calendarMonth = Date()
    @Published var selectedDay: Date?
}

@MainActor private final class EntryTemplatePresentationState: ObservableObject {
    @Published var showsNamePrompt = false
    @Published var nameDraft: String
    init(name: String) { nameDraft = name }
}

struct LedgerView: View {
    @ObservedObject var store: LedgerStore
    @ObservedObject var externalURLCoordinator: ExternalEntryURLCoordinator
    private let restoredCopyDirectory: URL?
    @StateObject private var viewState = LedgerViewState()
    @StateObject private var overviewState = ReplicaOverviewState()
    @StateObject private var overviewBatch = ReplicaBatchNavigation()
    @StateObject private var statisticsState = StatisticsNavigation()
    @StateObject private var settingsRecordPreferences = RecordPreferences()
    private var periodRules: LedgerPeriodRules {
        LedgerPeriodRules(firstWeekday: settingsRecordPreferences.values.periodFirstWeekday,
                          monthStartDay: settingsRecordPreferences.values.periodMonthStartDay)
    }
    private var assetDisplayCutoff: Date? {
        LedgerAssetsUIPolicy.currentDisplayCutoff(onlyThroughToday: settingsRecordPreferences.values.assetsOnlyThroughToday,
                                                  now: viewState.assetDisplayReferenceDate)
    }
    private var moneyDisplay: LedgerMoneyDisplayOptions {
        LedgerMoneyDisplayOptions(
            minimumFractionDigits: settingsRecordPreferences.values.minimumMoneyFractionDigits ?? 2,
            usesGroupingSeparator: settingsRecordPreferences.values.groupsMoneyDigits ?? true,
            showsDirectionSigns: settingsRecordPreferences.values.showsMoneyDirections ?? true)
    }
    private var appearance: LedgerAppearanceOptions {
        LedgerAppearanceOptions(
            incomeExpenseColorMode: settingsRecordPreferences.values.incomeExpenseColorMode ?? 2,
            colorsBillAmounts: settingsRecordPreferences.values.colorsBillAmounts ?? true,
            categoryStatisticsIconColorMode: settingsRecordPreferences.values.categoryStatisticsIconColorMode ?? 0)
    }
    private var reimbursementDisplay: LedgerReimbursementDisplayOptions {
        LedgerReimbursementDisplayOptions(showsReceipts: settingsRecordPreferences.values.showsReimbursementReceipts,
            pendingAllDates: settingsRecordPreferences.values.pendingReimbursementAllDates)
    }
    private var numberFonts: LedgerNumberFontOptions {
        LedgerNumberFontOptions(selectedID: settingsRecordPreferences.values.recordNumberFontID)
    }
    private var statisticsDisplay: LedgerStatisticsDisplayOptions {
        LedgerStatisticsDisplayOptions(
            allowsCustomStatisticsRange: settingsRecordPreferences.values.allowsCustomStatisticsRange ?? true,
            showsNonConsumptionPeriods: settingsRecordPreferences.values.showsNonConsumptionPeriods ?? false)
    }

    init(store: LedgerStore, externalURLCoordinator: ExternalEntryURLCoordinator, restoredCopyDirectory: URL? = nil) {
        self.store = store
        self.externalURLCoordinator = externalURLCoordinator
        self.restoredCopyDirectory = restoredCopyDirectory
    }

    private var selectedAccountID: UUID? {
        guard case .account(let id) = viewState.selection else { return nil }
        return id
    }

    private var isolatedPreviewLedgerDirectory: URL? {
        if let restoredCopyDirectory { return restoredCopyDirectory }
        if LedgerPortablePreview.isEnabled {
            return LedgerStore.defaultFileURL().deletingLastPathComponent()
        }
        guard let previewLedgerPath = Bundle.main.object(forInfoDictionaryKey: "ApolloCostPreviewLedger") as? String,
              previewLedgerPath.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: previewLedgerPath).deletingLastPathComponent()
    }

    private var balanceOverlayAccountID: UUID? { if case .balanceAdjustment(let id)? = store.activeSheet { return id };return nil }

    private func entryCopyUnavailableReason(_ source: LedgerEntry) -> String? {
        guard store.canReceiveExternalEntry else { return "当前账本不可用于新增人民币账单。" }
        if let reason = ReplicaEntryCopyPolicy.unavailableReason(source: source,
            activeBookID: store.activeBookID, accounts: store.accounts, categories: store.categories) {
            return reason
        }
        guard !store.entries.contains(where: {
            $0.id != source.id && ($0.sourceExpenseID == source.id || $0.claimSourceIDs.contains(source.id))
        }) else { return "已有退款或报销关联的原账单暂不支持复制。" }
        guard source.tagIDs.allSatisfy({ id in
            store.tags.filter { $0.id == id && $0.isArchived != true && $0.isAvailable(in: store.activeBookID) }.count == 1
        }) else { return "原标签不存在、已归档或不属于当前账本，暂不能准确复制。" }
        return nil
    }

    private var hasTemplateParentPresented: Bool {
        let direct: Bool
        if case .entryTemplate? = store.activeSheet { direct = true } else { direct = viewState.templateParentRoute != nil }
        return LedgerTemplateUIPolicy.hasTemplateParent(overview: overviewState.showsTemplates,
            direct: direct, management: viewState.auxiliarySheet == .templates)
    }

    private func updateLocalSheetOwnership() {
        externalURLCoordinator.setLocalSheetOpen(viewState.assetAccountCreationRoute != nil || viewState.ordinaryEntryRoute != nil ||
            viewState.overviewDetail != nil || LedgerTemplateUIPolicy.localOwnerIsOpen(
            copiedEntry: viewState.copiedEntryRoute != nil, auxiliary: viewState.auxiliarySheet != nil,
            category: viewState.categoryRoute != nil, settings: viewState.settingsPresentationOpen,
            templateParent: hasTemplateParentPresented), ownerID: viewState.externalURLWindowID)
    }

    private var canOpenTemplateShortcut: Bool {
        canPresentOrdinaryEntry && store.activeSheet == nil && viewState.auxiliarySheet == nil &&
            viewState.categoryRoute == nil && viewState.externalEntryRoute == nil &&
            externalURLCoordinator.pendingRequest == nil && externalURLCoordinator.delivery == nil &&
            store.pendingDeleteID == nil && !viewState.showsReceipt && !overviewState.showsMonthPicker &&
            !viewState.settingsPresentationOpen && balanceOverlayAccountID == nil &&
            viewState.emptyAccountDeletionID == nil &&
            !(viewState.selection == .statistics && statisticsState.panel != nil)
    }

    private func closeTemplateParentRoute(_ routeID: UUID? = nil) {
        if let routeID, viewState.templateParentRoute?.id != routeID { return }
        viewState.templateParentRoute = nil
        updateLocalSheetOwnership()
    }

    private func openTemplateSelector() {
        guard canOpenTemplateShortcut else { return }
        settingsRecordPreferences.reloadFromStorage()
        guard LedgerTemplateUIPolicy.allowsShortcut(templateShortcutsEnabled: settingsRecordPreferences.values.templateShortcutsEnabled) else { return }
        externalURLCoordinator.setLocalSheetOpen(true, ownerID: viewState.externalURLWindowID)
        overviewState.showsTemplates = true
    }

    private func openNamedTemplate(_ id: UUID, date: Date) {
        guard canOpenTemplateShortcut else { return }
        settingsRecordPreferences.reloadFromStorage()
        guard LedgerTemplateUIPolicy.allowsShortcut(templateShortcutsEnabled: settingsRecordPreferences.values.templateShortcutsEnabled),
              let sourceBookID = store.activeBookID else { return }
        externalURLCoordinator.setLocalSheetOpen(true, ownerID: viewState.externalURLWindowID)
        viewState.templateParentRoute = TemplateParentRoute(initialTemplateID: id, date: date, sourceBookID: sourceBookID)
    }

    // Respect the same local-sheet owners as URL delivery without replacing a draft.
    private var canPresentOrdinaryEntry: Bool {
        LedgerOrdinaryEntryPresentationPolicy.allowsNewEntry(
            ordinaryAlreadyOpen: viewState.ordinaryEntryRoute != nil,
            hasOtherLocalPresentation: viewState.assetAccountCreationRoute != nil || store.activeSheet != nil ||
                viewState.overviewDetail != nil || viewState.copiedEntryRoute != nil ||
                hasTemplateParentPresented || viewState.auxiliarySheet != nil || viewState.categoryRoute != nil ||
                viewState.settingsPresentationOpen || viewState.showsReceipt || overviewState.showsMonthPicker ||
                viewState.emptyAccountDeletionID != nil ||
                (viewState.selection == .statistics && statisticsState.panel != nil),
            hasExternalRequest: viewState.externalEntryRoute != nil || externalURLCoordinator.pendingRequest != nil ||
                externalURLCoordinator.delivery != nil,
            otherWindowOwnsSheet: externalURLCoordinator.hasLocalSheetOpen(inOtherWindow: viewState.externalURLWindowID))
    }

    // The management screen follows the selected books, across all dates.
    private func openPendingReimbursements(bookIDs: Set<UUID>, completed: Bool = false) -> Bool {
        let available = Set(store.searchDocument.books.map(\.id))
        let scope = bookIDs.isEmpty ? available : bookIDs.intersection(available)
        guard !scope.isEmpty else { return false }
        guard canPresentOrdinaryEntry else { return true }
        viewState.pendingReimbursementBookID = store.activeBookID
        viewState.reimbursementScope = scope == Set([store.activeBookID].compactMap { $0 }) ? nil : scope
        viewState.opensCompletedReimbursements = completed
        externalURLCoordinator.setLocalSheetOpen(true, ownerID: viewState.externalURLWindowID)
        viewState.auxiliarySheet = .pendingReimbursements
        return true
    }

    private func openOrdinaryEntry(context: OrdinaryEntryRoute.EntryContext = .manual,
                                   defaultAccountID: UUID? = nil, date: Date? = nil) {
        guard canPresentOrdinaryEntry else { return }
        // Register synchronously before presentation, without changing shared Store state.
        externalURLCoordinator.setLocalSheetOpen(true, ownerID: viewState.externalURLWindowID)
        viewState.ordinaryEntryRoute = OrdinaryEntryRoute(entryContext: context,
            defaultAccountID: defaultAccountID, date: date)
    }

    private func openOverviewDetail(_ entry: LedgerEntry) {
        guard canPresentOrdinaryEntry, let identity = store.activeDetailIdentity(for: entry) else { return }
        viewState.overviewMovedDetail = nil
        viewState.overviewRepeatBookID = nil
        viewState.overviewDetail = identity
        updateLocalSheetOwnership()
    }

    private var overviewRepeatUsesActiveBook: Bool {
        viewState.overviewRepeatBookID.map { $0 == store.activeBookID } ?? false
    }

    private func overviewDetailCanCommit(_ presentation: LedgerSearchEntryIdentity) -> Bool {
        viewState.overviewDetail == presentation &&
            store.entryInActiveBook(for: viewState.overviewMovedDetail ?? presentation) != nil
    }

    private func closeOverviewDetail(_ identity: LedgerSearchEntryIdentity) {
        guard viewState.overviewDetail == identity else { return }
        viewState.overviewDetail = nil
        viewState.overviewMovedDetail = nil
        viewState.overviewRepeatBookID = nil
        updateLocalSheetOwnership()
    }

    private func openQuickEntryAfterActivation() {
        guard viewState.quickEntryActivation.takeForegroundReturn() else { return }
        DispatchQueue.main.async {
            guard NSApp.isActive, let window = viewState.activationHost?.window else { return }
            let activeWindow = NSApp.keyWindow ?? NSApp.mainWindow
            settingsRecordPreferences.reloadFromStorage()
            guard LedgerQuickEntryActivation.allowsForegroundDraft(
                quickOpen: settingsRecordPreferences.values.launchIntoEntry == true,
                foregroundMode: settingsRecordPreferences.values.quickEntryMode == .foreground,
                isActiveWindow: window === activeWindow,
                hasBlockingModal: NSApp.modalWindow != nil || window.attachedSheet != nil || store.pendingDeleteID != nil,
                hasBook: store.activeBookID != nil,
                canPresentDraft: canPresentOrdinaryEntry
            ) else { return }
            openOrdinaryEntry(context: .startup)
        }
    }

    private func openAssetAccountCreation() {
        guard canPresentOrdinaryEntry, let bookID = store.activeBookID,
              store.books.contains(where: { $0.id == bookID && !$0.isArchived }) else { return }
        settingsRecordPreferences.reloadFromStorage()
        guard LedgerAssetsUIPolicy.showsAssetsNavigation(assetsEnabled: settingsRecordPreferences.values.assetsEnabled) else { return }
        let route = AssetAccountCreationRoute(openingBookID: bookID,
            preferenceScopeID: ObjectIdentifier(LedgerPreferenceContext.active as AnyObject),
            ownerOptions: LedgerAssetOwnerOptions(isMultiBookEnabled: true,
                ownerSelectionEnabled: settingsRecordPreferences.values.assetOwnerBookEnabled))
        externalURLCoordinator.setLocalSheetOpen(true, ownerID: viewState.externalURLWindowID)
        viewState.assetAccountCreationRoute = route
    }

    private func closeAssetAccountCreation(_ routeID: UUID) {
        guard viewState.assetAccountCreationRoute?.id == routeID else { return }
        viewState.assetAccountCreationRoute = nil
        updateLocalSheetOwnership()
    }

    private func assetAccountCreationCanCommit(_ route: AssetAccountCreationRoute) -> Bool {
        guard viewState.assetAccountCreationRoute?.id == route.id else { return false }
        return route.allowsCommit(activeBookID: store.activeBookID,
            currentScopeID: ObjectIdentifier(LedgerPreferenceContext.active as AnyObject),
            bookIsAvailable: store.books.contains { $0.id == store.activeBookID && !$0.isArchived })
    }

    private func copyEntry(_ sourceID: UUID) {
        guard store.activeSheet == nil, viewState.auxiliarySheet == nil, viewState.overviewDetail == nil,
              viewState.categoryRoute == nil, viewState.copiedEntryRoute == nil, viewState.ordinaryEntryRoute == nil, viewState.assetAccountCreationRoute == nil,
              viewState.externalEntryRoute == nil, externalURLCoordinator.pendingRequest == nil,
              externalURLCoordinator.delivery == nil,
              !externalURLCoordinator.hasLocalSheetOpen(inOtherWindow: viewState.externalURLWindowID),
              store.pendingDeleteID == nil, !viewState.showsReceipt,
              !overviewState.showsMonthPicker, !hasTemplateParentPresented, !viewState.settingsPresentationOpen,
              !(viewState.selection == .statistics && statisticsState.panel != nil),
              balanceOverlayAccountID == nil, viewState.emptyAccountDeletionID == nil else {
            viewState.entryCopyMessage = "当前已有一个页面或草稿正在处理，请先保存或取消它。"
            return
        }
        let currentSources = store.entries.filter { $0.id == sourceID }
        guard currentSources.count == 1, let source = currentSources.first,
              let sourceBookID = source.bookID, sourceBookID == store.activeBookID else {
            viewState.entryCopyMessage = "原账单已变化或当前账本已切换，请重新打开账单菜单。"
            return
        }
        if let reason = entryCopyUnavailableReason(source) {
            viewState.entryCopyMessage = reason
            return
        }
        do {
            let capturedNow = ReplicaPreviewClock.now
            let draft = try ReplicaEntryCopyPolicy.makeDraft(source: source,
                activeBookID: store.activeBookID, accounts: store.accounts, categories: store.categories,
                usesCurrentTime: settingsRecordPreferences.values.usesCurrentTimeWhenCopying ?? true,
                now: capturedNow)
            // Mark the presentation immediately, before another window can accept
            // a URL delivery; the route owns this single new draft instance.
            externalURLCoordinator.setLocalSheetOpen(true, ownerID: viewState.externalURLWindowID)
            viewState.copiedEntryRoute = CopiedEntryEditorRoute(sourceBookID: sourceBookID, draft: draft)
        } catch {
            viewState.entryCopyMessage = error.localizedDescription
        }
    }

    private func consumeExternalURLIfNeeded() {
        guard let visibleDelivery = externalURLCoordinator.delivery,
              let delivery = externalURLCoordinator.claim(visibleDelivery.id, ownerID: viewState.externalURLWindowID) else { return }
        defer { externalURLCoordinator.finishDelivery(delivery.id, ownerID: viewState.externalURLWindowID) }

        do {
            let request = try LedgerExternalEntryRequest.parse(delivery.url.absoluteString, expectedScheme: delivery.expectedScheme)
            switch externalURLCoordinator.pendingDisposition(for: request) {
            case .identical:
                return
            case .sameIDDifferentPayload:
                    viewState.externalURLMessage = "这条链接请求已打开，但内容与当前草稿不同。当前草稿已保留，没有替换。"
                return
            case .anotherRequest:
                    viewState.externalURLMessage = "已有一个通过链接打开的记账草稿。请先保存或取消它，再打开另一条链接。"
                return
            case .available:
                break
            }

            if let route = viewState.externalEntryRoute {
                if route.request == request { return }
                if let requestID = request.requestID, requestID == route.request.requestID {
                    viewState.externalURLMessage = "这条链接请求已打开，但内容与当前草稿不同。当前草稿已保留，没有替换。"
                } else {
                    viewState.externalURLMessage = "已有一个通过链接打开的记账草稿。请先保存或取消它，再打开另一条链接。"
                }
                return
            }

            guard store.canReceiveExternalEntry else {
                viewState.externalURLMessage = "当前账本尚不可用。请先选择一个可记账的人民币账本，再重新打开链接。"
                return
            }
            guard store.activeSheet == nil, viewState.auxiliarySheet == nil, viewState.overviewDetail == nil,
                  viewState.categoryRoute == nil, viewState.copiedEntryRoute == nil, viewState.ordinaryEntryRoute == nil, viewState.assetAccountCreationRoute == nil, store.pendingDeleteID == nil,
                  !externalURLCoordinator.hasLocalSheetOpen(inOtherWindow: viewState.externalURLWindowID),
                  !viewState.showsReceipt, !overviewState.showsMonthPicker, !hasTemplateParentPresented, !viewState.settingsPresentationOpen,
                  !(viewState.selection == .statistics && statisticsState.panel != nil),
                  balanceOverlayAccountID == nil, viewState.emptyAccountDeletionID == nil else {
                viewState.externalURLMessage = "当前已有一个页面或账单正在处理。请先保存或取消当前内容，再重新打开链接。"
                return
            }

            if let requestID = request.requestID, let saved = store.externalEntry(for: requestID) {
                viewState.externalURLMessage = saved.bookID == store.activeBookID
                    ? "这条链接对应的记录已经保存，本次没有重复创建。"
                    : "这条链接对应的记录已经保存在另一个账本。本次没有切换账本或重复创建。"
                return
            }
            if let requestedBookID = request.bookID, requestedBookID != store.activeBookID {
                viewState.externalURLMessage = "链接指定的账本不是当前账本。请先自行切换到指定账本，再重新打开链接。"
                return
            }

            let draft = try store.makeExternalEntryDraft(request, now: ReplicaPreviewClock.now)
            guard let boundBookID = draft.externalURLBookID,
                  boundBookID == store.activeBookID,
                  draft.targetBookID == boundBookID else {
                viewState.externalURLMessage = "草稿对应的账本已变化。请关闭链接后重新打开，不会自动切换账本。"
                return
            }
            guard externalURLCoordinator.beginPending(request, ownerID: viewState.externalURLWindowID) else {
                viewState.externalURLMessage = "已有一个通过链接打开的记账草稿。请先保存或取消它，再打开另一条链接。"
                return
            }
            viewState.externalEntryRoute = ExternalEntryEditorRoute(request: request, draft: draft)
        } catch {
            viewState.externalURLMessage = error.localizedDescription
        }
    }

    private func closeExternalEntryRoute(_ routeID: UUID? = nil) {
        if let routeID, viewState.externalEntryRoute?.id != routeID { return }
        externalURLCoordinator.finishPending(ownerID: viewState.externalURLWindowID)
        viewState.externalEntryRoute = nil
    }

    private var overviewBatchEntries: [LedgerEntry] {
        guard overviewBatch.isActive, viewState.selection == .overview else { return [] }
        return overviewState.visibleBatchEntries(in: store, display: reimbursementDisplay)
    }

    private var overviewBatchIdentities: Set<LedgerSearchEntryIdentity> {
        Set(overviewBatchEntries.lazy.filter(LedgerSearchEngine.isBatchSelectable).map(LedgerSearchEntryIdentity.init))
    }

    private var overviewBatchActions: ReplicaBatchActions {
        ReplicaBatchActions(store: store, batch: overviewBatch, showsToolbar: viewState.selection == .overview,
            showsEmptySummary: false, usesStandardDivider: false,
            selectable: { overviewBatchIdentities }, entries: { overviewBatchEntries },
            summary: { LedgerSearchEngine.summary($0, document: store.searchDocument) },
            reportError: { overviewBatch.message = $0 })
    }

    private func cancelOverviewBatch() {
        if overviewBatch.panel != nil { overviewBatch.panel = nil }
        else { overviewBatch.end() }
    }

    private var routedContent: some View {
        HStack(spacing: 0) {
            replicaRail.disabled(viewState.settingsPresentationOpen)
            VStack(spacing: 0) {
                if restoredCopyDirectory != nil {
                    Text(interface["正在查看恢复副本"])
                        .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity).padding(.vertical, 5)
                        .background(Color.primary.opacity(0.05))
                }
                if store.storageUsable && viewState.selection != .screenshotImport && viewState.selection != .settings { replicaHeader }
                if store.storageUsable, viewState.selection == .overview, let minute = settingsRecordPreferences.values.dailyReminderMinute {
                    dailyReminderBanner(minute: minute)
                }
                detail
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .modifier(overviewBatchActions)
        .background {
            QuickEntryWindowAnchor { viewState.activationHost = $0 }
                .allowsHitTesting(false).accessibilityHidden(true)
            ReplicaModalEscapeGuard(active: overviewBatch.isActive && overviewBatch.prompt == nil && overviewBatch.message == nil,
                cancel: cancelOverviewBatch)
                .alert("提示", isPresented: Binding(get: { overviewBatch.message != nil }, set: { if !$0 { overviewBatch.message = nil } })) {
                    Button("好") { overviewBatch.message = nil }
                } message: { Text(overviewBatch.message ?? "") }
        }
        .allowsHitTesting(!viewState.showsReceipt && !overviewState.showsMonthPicker && !(viewState.selection == .statistics && statisticsState.panel != nil) && balanceOverlayAccountID == nil && viewState.emptyAccountDeletionID == nil)
        .accessibilityHidden(viewState.showsReceipt || overviewState.showsMonthPicker || (viewState.selection == .statistics && statisticsState.panel != nil) || balanceOverlayAccountID != nil || viewState.emptyAccountDeletionID != nil)
        .overlay {
            if let id = viewState.emptyAccountDeletionID {
                ZStack { Color.clear.contentShape(Rectangle());ReplicaEmptyAccountDeletion(store: store, accountID: id, close: { viewState.emptyAccountDeletionID = nil }) }.id(id)
            }
        }
        .overlay {
            if let accountID = balanceOverlayAccountID {
                ReplicaBalanceAdjustment(store: store, accountID: accountID, close: { store.activeSheet = nil },
                    balanceCutoff: assetDisplayCutoff)
            }
        }
        .overlay { if viewState.selection == .statistics { ReplicaStatisticsView(store: store, state: statisticsState, overlayOnly: true) } }
        .overlay { if viewState.showsReceipt { ReplicaReceiptView(store: store, close: { viewState.showsReceipt = false }) } }
        .overlay {
            if overviewState.showsMonthPicker {
                ZStack {
                    Color.black.opacity(0.30).contentShape(Rectangle()).onTapGesture { overviewState.showsMonthPicker = false }
                    if overviewState.cycle == .year {
                        BudgetYearPanel(selected: overviewState.month, close: { overviewState.showsMonthPicker = false }) { date in
                            overviewState.selectMonth(date)
                            overviewState.showsMonthPicker = false
                        }
                    } else if overviewState.cycle == .week {
                        BudgetCalendarPanel(selected: overviewState.selectedDay, firstWeekday: periodRules.firstWeekday,
                                            close: { overviewState.showsMonthPicker = false }) { date in
                            overviewState.selectMonth(date)
                            overviewState.showsMonthPicker = false
                        }
                    } else { ReplicaMonthPanel(selected: overviewState.month, close: { overviewState.showsMonthPicker = false }, select: { date in
                        overviewState.selectMonth(periodRules.startOfNamedMonth(date) ?? date)
                        overviewState.showsMonthPicker = false
                    }) }
                }
            }
        }
        .sheet(item: Binding(get: { balanceOverlayAccountID == nil ? store.activeSheet : nil }, set: { store.activeSheet = $0 })) { sheet in
            switch sheet {
            case .entry(let entryID, let defaultAccountID):
                EntryEditorView(store: store, entryID: entryID, defaultAccountID: defaultAccountID)
                    .frame(minWidth: 616, minHeight: 616)
            case .entryOnDate(let date):
                EntryEditorView(store: store, entryID: nil, defaultAccountID: nil, initialDate: date)
                    .frame(minWidth: 616, minHeight: 616)
            case .entryTemplate(let templateID, let date):
                // Legacy enum compatibility only. Real shortcuts use this Root's local route.
                // Without a captured source this legacy parent's automatic apply is unavailable.
                ReplicaTemplatePanel(store: store, appliesSelectionInline: true, initialApplicationID: templateID, initialEntryDate: date,
                    close: { store.activeSheet = nil }, returnHome: { viewState.selection = .overview })
                    .frame(minWidth: 616, minHeight: 616)
            case .reimbursements:
                ReimbursementManagementView(store: store).frame(width: 616, height: 616)
            case .reimbursement(let expenseID):
                ReimbursementEditorView(store: store, expenseID: expenseID)
                    .frame(width: 616, height: 616)
            case .balanceAdjustment(let accountID):
                BalanceAdjustmentEditorView(store: store, accountID: accountID)
                    .frame(minWidth: 480, minHeight: 360)
            case .accounts:
                AccountsView(store: store)
                    .frame(width: 616, height: 616)
            case .books:
                BookManagerView(store: store)
                    .frame(minWidth: 616, minHeight: 616)
            case .categories:
                ReplicaCategoryManager(store: store, close: { store.activeSheet = nil })
            case .tags:
                ReplicaTagManager(store: store, close: { store.activeSheet = nil })
            case .budget(let month):
                ReplicaBudgetView(store: store, month: month, close: { store.activeSheet = nil })
            }
        }
        .sheet(item: $viewState.overviewDetail, onDismiss: updateLocalSheetOwnership) { identity in
            if overviewDetailCanCommit(identity) || overviewRepeatUsesActiveBook {
                OverviewEntryDetail(store: store, entryID: identity.entryID,
                    closeAction: { closeOverviewDetail(identity) },
                    canCommit: { overviewDetailCanCommit(identity) },
                    draftContinuation: RecordDetailDraftContinuation(
                        usesActiveBook: { viewState.overviewDetail == identity && overviewRepeatUsesActiveBook },
                        didCommit: { bookID in
                            guard viewState.overviewDetail == identity else { return }
                            viewState.overviewRepeatBookID = bookID
                        },
                        didMove: { destination in
                            guard viewState.overviewDetail == identity, destination.entryID == identity.entryID,
                                  store.entryInActiveBook(for: destination) != nil else { return }
                            // Preserve the sheet's presentation identity when the record changes books.
                            viewState.overviewMovedDetail = destination
                        }))
                    .frame(width: 616, height: 616)
            }
        }
        .sheet(item: $viewState.categoryRoute) { route in ReplicaCategoryStatisticsView(store: store, route: route, close: { viewState.categoryRoute = nil }) }
        .sheet(item: $viewState.ordinaryEntryRoute, onDismiss: {
            updateLocalSheetOwnership()
        }) { route in
            // Preserve the original ordinary initializer and HI session eligibility.
            EntryEditorView(store: store, entryID: nil, defaultAccountID: route.defaultAccountID,
                            initialDate: route.date)
                .id(route.id)
                .frame(width: 616, height: 616)
        }
        .sheet(item: $viewState.assetAccountCreationRoute, onDismiss: {
            updateLocalSheetOwnership()
        }) { route in
            ReplicaAccountCreation(store: store, assetOwnerOptions: route.ownerOptions,
                canCommit: { assetAccountCreationCanCommit(route) },
                close: { closeAssetAccountCreation(route.id) })
                .id(route.id)
                .frame(width: 616, height: 616)
        }
        .sheet(item: $viewState.templateParentRoute, onDismiss: {
            updateLocalSheetOwnership()
        }) { route in
            ReplicaTemplatePanel(store: store, appliesSelectionInline: true,
                initialApplicationID: route.initialTemplateID, initialEntryDate: route.date,
                initialSourceBookID: route.sourceBookID,
                close: { closeTemplateParentRoute(route.id) }, returnHome: { viewState.selection = .overview })
                .frame(width: 616, height: 616)
        }
        .sheet(item: $viewState.copiedEntryRoute, onDismiss: {
            updateLocalSheetOwnership()
        }) { route in
            EntryEditorView(store: store, entryID: nil, defaultAccountID: nil, initialDraft: route.draft,
                            copiedSourceBookID: route.sourceBookID)
                .frame(width: 616, height: 616)
        }
        .sheet(item: $viewState.externalEntryRoute, onDismiss: {
            closeExternalEntryRoute()
        }) { route in
            EntryEditorView(
                store: store,
                entryID: nil,
                defaultAccountID: nil,
                initialDraft: route.draft,
                onExternalClose: { closeExternalEntryRoute(route.id) },
                onExternalSave: { _ in externalURLCoordinator.finishPending(ownerID: viewState.externalURLWindowID) }
            )
            .frame(width: 616, height: 616)
        }
    }

    private var lifecycleBoundContent: some View {
        routedContent
        .onAppear {
            viewState.preferenceMessage = LedgerPreferenceContext.active.lastErrorMessage == nil ? nil : preferenceSaveFailureHint
            updateLocalSheetOwnership()
            applySettingsAppearance()
            consumeExternalURLIfNeeded()
            if !viewState.didApplyStartupPreference {
                viewState.didApplyStartupPreference = true
                if settingsRecordPreferences.values.launchIntoEntry == true,
                   canPresentOrdinaryEntry, store.activeBookID != nil, store.activeSheet == nil,
                   viewState.externalEntryRoute == nil, viewState.copiedEntryRoute == nil, externalURLCoordinator.delivery == nil {
                    openOrdinaryEntry(context: .startup)
                }
            }
        }
        .onChange(of: settingsRecordPreferences.values.appearance) { _ in applySettingsAppearance() }
        .onDisappear {
            externalURLCoordinator.setLocalSheetOpen(false, ownerID: viewState.externalURLWindowID)
        }
        .onChange(of: externalURLCoordinator.delivery?.id) { _ in
            consumeExternalURLIfNeeded()
        }
        .onChange(of: store.activeBookID) { newBookID in
            if overviewBatch.isActive { overviewBatch.end() }
            if let identity = viewState.overviewDetail,
               (viewState.overviewMovedDetail ?? identity).bookID != newBookID, !overviewRepeatUsesActiveBook {
                closeOverviewDetail(identity)
            }
            guard let route = viewState.externalEntryRoute,
                  route.draft.externalURLBookID != newBookID else { return }
            viewState.externalURLMessage = "当前账本已切换。链接草稿已关闭，没有写入其他账本。"
            closeExternalEntryRoute(route.id)
        }
        .onChange(of: viewState.selection) { page in
            if page != .overview && overviewBatch.isActive { overviewBatch.end() }
        }
        .onChange(of: overviewBatchIdentities) { identities in
            if overviewBatch.isActive { overviewBatch.retainOnly(identities) }
        }
        .onChange(of: store.activeSheet?.id) { newSheetID in
            updateLocalSheetOwnership()
            guard newSheetID != nil, let route = viewState.externalEntryRoute else { return }
            viewState.externalURLMessage = "当前已有一个页面正在处理。链接草稿已关闭，没有替换当前内容。"
            closeExternalEntryRoute(route.id)
        }
        .onChange(of: viewState.ordinaryEntryRoute?.id) { _ in
            updateLocalSheetOwnership()
        }
        .onChange(of: viewState.assetAccountCreationRoute?.id) { _ in
            updateLocalSheetOwnership()
        }
        .onChange(of: viewState.templateParentRoute?.id) { _ in
            updateLocalSheetOwnership()
        }
        .onChange(of: overviewState.showsTemplates) { _ in
            updateLocalSheetOwnership()
        }
        .onChange(of: viewState.auxiliarySheet) { newSheet in
            updateLocalSheetOwnership()
            if newSheet != .savingsEditor { viewState.savingsDraft = nil }
            guard newSheet != nil, let route = viewState.externalEntryRoute else { return }
            viewState.externalURLMessage = "当前已有一个辅助页面正在处理。链接草稿已关闭，没有替换当前内容。"
            closeExternalEntryRoute(route.id)
        }
        .onChange(of: viewState.categoryRoute?.id) { routeID in
            updateLocalSheetOwnership()
            guard routeID != nil, let route = viewState.externalEntryRoute else { return }
            viewState.externalURLMessage = "当前已有一个页面正在处理。链接草稿已关闭，没有替换当前内容。"
            closeExternalEntryRoute(route.id)
        }
        .onChange(of: viewState.copiedEntryRoute?.id) { routeID in
            updateLocalSheetOwnership()
        }
    }

    private var eventBoundContent: some View {
        lifecycleBoundContent
        .onReceive(NotificationCenter.default.publisher(for: .ledgerLocalPreferenceStorageChanged).receive(on: RunLoop.main)) { notification in
            guard let source = notification.object as? any LedgerPreferenceStorage,
                  (source as AnyObject) === (LedgerPreferenceContext.active as AnyObject) else { return }
            settingsRecordPreferences.reloadFromStorage()
            viewState.preferenceMessage = source.lastErrorMessage == nil ? nil : preferenceSaveFailureHint
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            viewState.assetDisplayReferenceDate = ReplicaPreviewClock.now
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            viewState.assetDisplayReferenceDate = ReplicaPreviewClock.now
            openQuickEntryAfterActivation()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            viewState.quickEntryActivation.applicationDidResignActive()
        }
        .onChange(of: viewState.externalURLMessage) { message in
            guard let message else { return }
            // A root SwiftUI alert waits behind an existing editor sheet.
            // Present one app-modal notice without replacing that draft.
            DispatchQueue.main.async {
                guard viewState.externalURLMessage == message else { return }
                viewState.externalURLMessage = nil
                ExternalEntryURLMessagePresenter.show(message)
            }
        }
    }

    var body: some View {
        eventBoundContent
        .confirmationDialog(
            "删除这笔流水？",
            isPresented: Binding(
                get: { store.pendingDeleteID != nil },
                set: { if !$0 { store.pendingDeleteID = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) { store.deletePendingEntry() }
            Button("取消", role: .cancel) { store.pendingDeleteID = nil }
        } message: {
            if let id = store.pendingDeleteID, store.entries.contains(where: { $0.id == id && $0.isReimbursementAdjustment }) {
                Text("删除这条记录，原始账单的报销状态会变为待报销。")
            } else if let id = store.pendingDeleteID,
               store.entries.contains(where: { $0.id == id && $0.kind == .expense }),
               store.entries.contains(where: { $0.kind == .refund && $0.sourceExpenseID == id }) {
                Text("删除原支出时会同时删除关联退款，并重新计算账户余额和收支统计。")
            } else {
                Text("删除后会重新计算账户余额和收支统计。")
            }
        }
        .alert(interface["本地备份"], isPresented: Binding(
            get: { viewState.backupMessage != nil },
            set: { if !$0 { dismissBackupMessage() } }
        )) {
            if let directory = viewState.restoredCopyOffer {
                Button(interface["打开恢复副本"]) { openRestoredCopy(at: directory) }
            }
            Button(interface["好"]) { dismissBackupMessage() }
        } message: {
            Text(viewState.backupMessage ?? "")
        }
        .alert("暂不能复制账单", isPresented: Binding(
            get: { viewState.entryCopyMessage != nil },
            set: { if !$0 { viewState.entryCopyMessage = nil } }
        )) {
            Button("好") { viewState.entryCopyMessage = nil }
        } message: {
            Text(viewState.entryCopyMessage ?? "")
        }
        .onChange(of: periodRules) { _ in
            overviewState.selectMonth(overviewState.selectedDay, asOf: overviewState.selectedDay)
        }
        .environment(\.ledgerPeriodRules, periodRules)
        .environment(\.ledgerMoneyDisplay, moneyDisplay)
        .environment(\.ledgerAppearance, appearance)
        .environment(\.ledgerNumberFonts, numberFonts)
        .environment(\.ledgerStatisticsDisplay, statisticsDisplay)
        .environment(\.ledgerReimbursementDisplay, reimbursementDisplay)
        .environment(\.ledgerInterfaceText, interface)
    }

    private func dailyReminderBanner(minute: Int) -> some View {
        TimelineView(.everyMinute) { context in
            let skipAfterEntry = settingsRecordPreferences.values.skipsDailyReminderAfterEntry == true
            let dates = skipAfterEntry ? store.entries.filter { [.expense, .income, .transfer].contains($0.kind) }.map(\.accountingDate) : []
            if store.activeBookID != nil,
               LedgerForegroundReminder.isDue(minute: minute,
                    dismissedDay: settingsRecordPreferences.values.dailyReminderDismissedDay,
                    skipAfterEntry: skipAfterEntry,
                    entryDates: dates, now: context.date) {
                HStack {
                    Label(interface["今天记一笔"], systemImage: "bell")
                    Spacer()
                    Button(interface["今天不再提醒"]) {
                        settingsRecordPreferences.reloadFromStorage()
                        settingsRecordPreferences.values.dailyReminderDismissedDay = LedgerForegroundReminder.dayKey(at: Date())
                    }
                    .buttonStyle(.borderless)
                }
                .padding(.horizontal, 15).padding(.vertical, 7)
                .background(Color.accentColor.opacity(0.08))
            }
        }
    }

    private var dailyReminderOption: ReplicaSettingsOption {
        let value = settingsRecordPreferences.values.dailyReminderMinute.map {
            String(format: "%02d:%02d", $0 / 60, $0 % 60)
        } ?? interface["关闭提醒"]
        return settingsAction(interface["每日提醒"], value: value) { viewState.auxiliarySheet = .dailyReminder }
    }

    private var interface: LedgerInterfaceText {
        LedgerInterfaceText(mode: LedgerInterfaceLanguage(preference: settingsRecordPreferences.values.interfaceLanguage))
    }

    private func railButton(_ title: String, icon: String? = nil, route: LedgerRoute) -> some View {
        Button {
            if route == .assets {
                settingsRecordPreferences.reloadFromStorage()
                guard LedgerAssetsUIPolicy.showsAssetsNavigation(assetsEnabled: settingsRecordPreferences.values.assetsEnabled) else { return }
            }
            viewState.selection = route
        } label: {
            VStack(spacing: 4) {
                if let icon { ReplicaIcon(name: icon, size: 20) }
                else { Image(systemName: "yensign.circle").font(.system(size: 20)).frame(width: 20, height: 20) }
                Text(interface[title]).font(.system(size: 10))
            }.foregroundStyle(viewState.selection == route ? Color.blue : Color.secondary)
                .frame(width: 40, height: 44)
                .background(viewState.selection == route ? Color.primary.opacity(0.03) : .clear, in: RoundedRectangle(cornerRadius: 14))
        }.buttonStyle(.plain).accessibilityLabel(interface[title])
    }

    private func commitMainNavigationOrder(expected: [LedgerMainNavigationRole], proposed: [LedgerMainNavigationRole],
                                           scopeID: ObjectIdentifier,
                                           expectedRoles: Set<LedgerMainNavigationRole>) -> LedgerMainNavigationOrder.CommitResult {
        settingsRecordPreferences.reloadFromStorage()
        let sameScope = scopeID == ObjectIdentifier(LedgerPreferenceContext.active as AnyObject)
            && expectedRoles == Set(enabledNavigationRoles)
        return LedgerMainNavigationOrder.commit(expected: expected, proposed: proposed,
            sameScope: sameScope,
            readCurrent: { settingsRecordPreferences.values.mainNavigationOrder },
            write: { raw in
                settingsRecordPreferences.values.mainNavigationOrder = raw
                return settingsRecordPreferences.values.mainNavigationOrder == raw
            })
    }

    private var recordEntryInNavigation: Bool { settingsRecordPreferences.values.recordEntryInNavigation == true }

    private var enabledNavigationRoles: [LedgerMainNavigationRole] {
        LedgerMainNavigationOrder.implementedRoles(
            assetsEnabled: LedgerAssetsUIPolicy.showsAssetsNavigation(assetsEnabled: settingsRecordPreferences.values.assetsEnabled),
            savingsEnabled: settingsRecordPreferences.values.savingsEnabled == true,
            recordEntryInNavigation: recordEntryInNavigation)
    }

    private var navigationRecordDate: Date? {
        viewState.selection == .overview ? overviewState.selectedDay : nil
    }

    private func openSavingsEditor(_ action: ReplicaSavingsDraft.Action) {
        guard canPresentOrdinaryEntry, let bookID = store.activeBookID else { return }
        viewState.savingsDraft = ReplicaSavingsDraft(bookID: bookID, action: action)
        externalURLCoordinator.setLocalSheetOpen(true, ownerID: viewState.externalURLWindowID)
        viewState.auxiliarySheet = .savingsEditor
    }

    private var replicaRail: some View {
        VStack(spacing: 24) {
            Image(systemName: "a.circle.fill").font(.system(size: 38)).foregroundStyle(.blue.opacity(0.6)).padding(.top, 30).padding(.bottom, 2)
            ForEach(LedgerMainNavigationOrder.normalized(settingsRecordPreferences.values.mainNavigationOrder)
                .filter(enabledNavigationRoles.contains)) { role in
                switch role {
                case .book: railButton("账本", icon: "tabbar_record", route: .overview)
                case .trend: railButton("统计", icon: "tabbar_chart", route: .statistics)
                case .asset: railButton("资产", icon: "tabbar_asset_management", route: .assets)
                case .saving: railButton(role.title, route: .savings)
                case .add:
                    Button {
                        let date = navigationRecordDate
                        openOrdinaryEntry(context: date == nil ? .manual : .selectedDate, date: date)
                    } label: {
                        VStack(spacing: 4) {
                            ReplicaIcon(name: "main_add", size: 20)
                            Text(interface[role.title]).font(.system(size: 10))
                        }.foregroundStyle(.secondary).frame(width: 40, height: 44)
                    }.buttonStyle(.plain).accessibilityLabel(interface[role.title])
                        .contextMenu {
                            if let date = navigationRecordDate,
                               LedgerTemplateUIPolicy.allowsShortcut(templateShortcutsEnabled: settingsRecordPreferences.values.templateShortcutsEnabled) {
                                Button("选择模板", action: openTemplateSelector)
                                ForEach(store.currentBookTemplates) { template in
                                    Button(template.name) { openNamedTemplate(template.id, date: date) }
                                }
                            }
                        }
                }
            }
            railButton("设置", icon: "add_record_setup", route: .settings)
            Spacer()
            Image(systemName: "externaldrive").foregroundStyle(.secondary).padding(.bottom, 18).help("仅本机保存，未启用云同步")
        }.frame(width: ReplicaMacLayout.railWidth).frame(maxHeight: .infinity).background(Color(nsColor: .textBackgroundColor))
            .sheet(item: $viewState.auxiliarySheet) { sheet in
                switch sheet {
                case .generalSearch:
                    ReplicaSearchView(store: store, close: { viewState.auxiliarySheet = nil })
                case .templates:
                    // Completing a template record closes the sheets and preserves the underlying settings page.
                    ReplicaTemplatePanel(store: store, management: true, close: { viewState.auxiliarySheet = nil })
                        .frame(width: 616, height: 616)
                case .csvImport:
                    ReplicaCSVImportView(store: store, chooserDirectory: isolatedPreviewLedgerDirectory, close: { viewState.auxiliarySheet = nil })
                        .frame(minWidth: 980, minHeight: 680)
                case .installments:
                    LedgerInstallmentSheet(store: store, close: { viewState.auxiliarySheet = nil })
                        .frame(width: 616, height: 616)
                case .recurring:
                    LedgerRecurringSheet(store: store, close: { viewState.auxiliarySheet = nil })
                        .frame(width: 616, height: 616)
                case .settingsPreferences:
                    ReplicaRecordSettings(store: store, preferences: settingsRecordPreferences,
                        back: { viewState.auxiliarySheet = nil },
                        categories: { viewState.auxiliarySheet = nil; store.activeSheet = .categories },
                        tags: { viewState.auxiliarySheet = nil; store.activeSheet = .tags },
                        accounts: { viewState.auxiliarySheet = .accountSort },
                        initialPage: viewState.settingsInitialPreferences)
                case .statisticsSort:
                    ReplicaStatisticsSortView(order: statisticsOrderBinding, close: { viewState.auxiliarySheet = nil })
                case .accountSort:
                    ReplicaAccountSortView(store: store, close: { viewState.auxiliarySheet = nil },
                        accountIDs: settingsRecordPreferences.accountChoices(store).map(\.id))
                case .assetGroupSort:
                    ReplicaAccountGroups(store: store, close: { viewState.auxiliarySheet = nil }, initialSortingGroups: true)
                case .assetGroups:
                    ReplicaAccountGroups(store: store, close: { viewState.auxiliarySheet = nil })
                case .appearance:
                    ReplicaSettingsOptionsPane(groups: [[
                        appearanceOption("跟随系统"), appearanceOption("浅色模式"), appearanceOption("深色模式")
                    ]]).frame(width: 385, height: 180)
                case .numberFonts:
                    ReplicaNumberFontPanel(initialID: numberFonts.selectedID,
                        close: { viewState.auxiliarySheet = nil },
                        confirm: { settingsRecordPreferences.values.recordNumberFontID = $0 })
                case .monthStartDay:
                    ReplicaMonthStartDayPanel(day: periodRules.monthStartDay, close: { viewState.auxiliarySheet = nil }) { day in
                        settingsRecordPreferences.reloadFromStorage()
                        settingsRecordPreferences.values.periodMonthStartDay = day == 1 ? nil : day
                        guard LedgerPreferenceContext.active.lastErrorMessage == nil,
                              periodRules.monthStartDay == day else { return preferenceSaveFailureHint }
                        return nil
                    }
                case .feedbackDraft:
                    ReplicaFeedbackDraftPanel(close: { viewState.auxiliarySheet = nil })
                case .language:
                    ReplicaLanguagePanel(initial: interface.mode, close: { viewState.auxiliarySheet = nil }) { selected in
                        settingsRecordPreferences.reloadFromStorage()
                        settingsRecordPreferences.values.interfaceLanguage = selected.rawValue
                        return settingsRecordPreferences.values.interfaceLanguage == selected.rawValue
                            ? nil : interface["语言设置未能保存。"]
                    }
                case .dailyReminder:
                    ReplicaDailyReminderPanel(initialMinute: settingsRecordPreferences.values.dailyReminderMinute,
                        close: { viewState.auxiliarySheet = nil }) { minute in
                            settingsRecordPreferences.reloadFromStorage()
                            settingsRecordPreferences.values.dailyReminderMinute = minute
                            return settingsRecordPreferences.values.dailyReminderMinute == minute ? nil : preferenceSaveFailureHint
                        }
                case .savingsEditor:
                    if let draft = viewState.savingsDraft {
                        ReplicaSavingsEditor(store: store, draft: draft, close: { viewState.auxiliarySheet = nil })
                    }
                case .pendingReimbursements:
                    ReimbursementManagementView(store: store, close: { viewState.auxiliarySheet = nil },
                        openingBookID: viewState.pendingReimbursementBookID, scopedBookIDs: viewState.reimbursementScope,
                        opensCompleted: viewState.opensCompletedReimbursements).frame(width: 616, height: 616)
                case .mainNavigationSort:
                    ReplicaMainNavigationSort(order: settingsRecordPreferences.values.mainNavigationOrder,
                        editableRoles: enabledNavigationRoles,
                        scopeID: ObjectIdentifier(LedgerPreferenceContext.active as AnyObject),
                        close: { viewState.auxiliarySheet = nil }, save: commitMainNavigationOrder)
                case .urlHelp, .localHelp:
                    VStack(alignment: .leading, spacing: 16) {
                        HStack { Text(viewState.auxiliarySheet == .urlHelp ? "URL Scheme" : "说明").font(.headline); Spacer(); Button("完成") { viewState.auxiliarySheet = nil } }
                        Text(viewState.settingsHelp).font(.system(size: 13)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }.padding(20).frame(width: 520, height: 270)
                }
            }
    }

    private var replicaHeader: some View {
        HStack(spacing: 10) {
            if viewState.selection == .assets {
                Button { openAssetAccountCreation() } label: { Image(systemName: "plus.circle.fill").font(.system(size: 17)).symbolRenderingMode(.palette).foregroundStyle(.white, Color(red: 0, green: 122.0/255, blue: 1)).offset(x: 1.5, y: 0.5) }.accessibilityLabel(interface["添加资产账户"])
            } else if viewState.selection == .statistics {
                Spacer()
            } else {
            Button { store.activeSheet = .books } label: {
                HStack(spacing: 5) { ReplicaBookIcon(symbol: store.activeBook?.symbolName ?? "book.closed", size: 11.5).foregroundStyle(.white).frame(width: 15, height: 15).background(Color(red: 1, green: 0.78, blue: 0.27), in: RoundedRectangle(cornerRadius: 4)); Text(store.activeBook?.name ?? "账本").font(.system(size: 12, weight: .semibold)); Image(systemName: "arrow.left.arrow.right").font(.system(size: 10)) }.foregroundStyle(.blue).offset(x: 1)
            }.buttonStyle(.plain)
            }
            Spacer()
            if viewState.selection != .assets && viewState.selection != .statistics && viewState.selection != .savings {
            Button { viewState.showsReceipt = true } label: { Text(interface["记账小票"]).padding(.horizontal, 8).padding(.vertical, 5).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)) }
            Button {
                guard viewState.auxiliarySheet == nil, store.activeSheet == nil, viewState.externalEntryRoute == nil else { return }
                externalURLCoordinator.setLocalSheetOpen(true, ownerID: viewState.externalURLWindowID)
                viewState.auxiliarySheet = .generalSearch
            } label: { Label { Text(interface["搜索账单"]) } icon: { Image(systemName: "magnifyingglass.circle.fill").font(.system(size: 10)) }.labelStyle(.titleAndIcon).padding(.horizontal, 10.5).padding(.vertical, 5).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)) }.accessibilityLabel(interface["搜索账单"])
            Menu {
                ForEach([StatisticsCycle.week, .month, .year], id: \.self) { cycle in
                    Button(interface[cycle.rawValue]) { overviewState.selectCycle(cycle) }
                }
            } label: { Text(interface[overviewState.cycle.rawValue]).foregroundStyle(.blue) }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .padding(.horizontal, 8).padding(.vertical, 5).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)).tint(.blue)
            }

        }.buttonStyle(.plain).foregroundStyle(.blue).font(.system(size: 11)).controlSize(.regular).offset(y: 3.5).padding(.horizontal, 14).frame(height: 46)
            .background { Button("") {
                openOrdinaryEntry(defaultAccountID: selectedAccountID)
            }.keyboardShortcut("n", modifiers: [.command]).frame(width: 0, height: 0).opacity(0).accessibilityHidden(true) }
            .overlay {
                if viewState.selection == .overview && LedgerOverviewPeriod.interval(overviewState.cycle, at: overviewState.month, rules: periodRules).start != LedgerOverviewPeriod.interval(overviewState.cycle, at: ReplicaPreviewClock.now, rules: periodRules).start {
                    Button { overviewState.selectMonth(ReplicaPreviewClock.now) } label: { Label(overviewState.cycle == .year ? "返回今年" : overviewState.cycle == .week ? "返回本周" : "返回本月", systemImage: "arrow.uturn.backward").font(.system(size: 11)).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.vertical, 5).background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7)) }.buttonStyle(.plain).offset(y: 3.5)
                } else {
                    Text(replicaPageTitle).font(.system(size: 14, weight: .semibold)).offset(x: 0.5, y: 3.5).allowsHitTesting(false)
                }
            }
            .background(Color(nsColor: .textBackgroundColor))
    }

    private var replicaPageTitle: String {
        switch viewState.selection {
        case .overview: return interface["账本"]
        case .allEntries: return interface["全部流水"]
        case .categoryEntries: return interface["分类流水"]
        case .derivedCategoryEntries: return interface["分类流水"]
        case .reimbursements: return interface["报销管理"]
        case .budget: return interface["预算"]
        case .statistics: return interface["统计"]
        case .assets: return interface["资产"]
        case .savings: return interface["存钱"]
        case .screenshotImport: return interface["截图导入"]
        case .settings: return interface["设置"]
        case .account(let id): return store.accountName(id)
        case nil: return interface["ApolloCost"]
        }
    }

    private var currencyPreferenceValues: LedgerRecordCurrencyValues {
        .init(mode: settingsRecordPreferences.values.recordCurrencySelectionMode,
            defaultCode: settingsRecordPreferences.values.defaultRecordCurrencyCode,
            enabledCodes: settingsRecordPreferences.values.enabledCurrencyCodes,
            currencyListOrder: settingsRecordPreferences.values.currencyListOrder,
            customCurrencyRates: settingsRecordPreferences.values.customCurrencyRates)
    }
    private func commitCurrencyPreferences(expected: LedgerRecordCurrencyValues,
                                          proposed: LedgerRecordCurrencyValues, scopeID: ObjectIdentifier) -> String? {
        LedgerRecordCurrencySession.commit(expected: expected, proposed: proposed,
            sameScope: scopeID == ObjectIdentifier(LedgerPreferenceContext.active as AnyObject),
            readCurrent: { settingsRecordPreferences.reloadFromStorage(); return currencyPreferenceValues },
            write: { newValues in
                var next = settingsRecordPreferences.values
                next.recordCurrencySelectionMode = newValues.mode
                next.defaultRecordCurrencyCode = newValues.defaultCode
                next.enabledCurrencyCodes = newValues.enabledCodes
                next.currencyListOrder = newValues.currencyListOrder
                next.customCurrencyRates = newValues.customCurrencyRates
                settingsRecordPreferences.values = next
                return currencyPreferenceValues == newValues
            })
    }

    private func settingsNotice(_ text: String) {
        viewState.settingsHelp = text
        viewState.auxiliarySheet = .localHelp
    }

    private func settingsPreferences(_ page: String) {
        viewState.settingsInitialPreferences = page
        viewState.auxiliarySheet = .settingsPreferences
    }

    private func settingsFlag(_ title: String, _ key: WritableKeyPath<RecordPreferenceValues, Bool>, subtitle: String? = nil) -> ReplicaSettingsOption {
        ReplicaSettingsOption(id: title, title: title, subtitle: subtitle, isOn: Binding(
            get: { settingsRecordPreferences.values[keyPath: key] },
            set: { settingsRecordPreferences.values[keyPath: key] = $0 }
        ))
    }

    private var statisticsOrderBinding: Binding<[String]> {
        Binding(get: { ReplicaStatisticsSection.normalized(settingsRecordPreferences.values.statisticsChartOrder ?? ReplicaStatisticsSection.defaultOrder) },
            set: { settingsRecordPreferences.values.statisticsChartOrder = ReplicaStatisticsSection.normalized($0) })
    }
    private func recordBoolBinding(_ key: WritableKeyPath<RecordPreferenceValues, Bool?>, defaultValue: Bool) -> Binding<Bool> {
        Binding(get: { settingsRecordPreferences.values[keyPath: key] ?? defaultValue }, set: { settingsRecordPreferences.values[keyPath: key] = $0 })
    }
    private func settingsOptionalFlag(_ title: String, _ key: WritableKeyPath<RecordPreferenceValues, Bool?>, defaultValue: Bool, subtitle: String? = nil) -> ReplicaSettingsOption {
        ReplicaSettingsOption(id: title, title: title, subtitle: subtitle, isOn: recordBoolBinding(key, defaultValue: defaultValue))
    }
    private var recordOptionsStyleOption: ReplicaSettingsOption {
        let style = LedgerRecordOptionsStyle.resolved(settingsRecordPreferences.values.recordOptionsStyle)
        return ReplicaSettingsOption(id: "记账选项样式", title: "记账选项样式",
            subtitle: "记账位置/报销/手续费/优惠等选项的样式", value: style.title,
            choices: LedgerRecordOptionsStyle.allCases.map { choice in
                (choice.title, { settingsRecordPreferences.values.recordOptionsStyle = choice.rawValue })
            })
    }
    private var minimumMoneyDigitsOption: ReplicaSettingsOption {
        let value = settingsRecordPreferences.values.minimumMoneyFractionDigits ?? 2
        return ReplicaSettingsOption(id: "小数点最小位数", title: "小数点最小位数", subtitle: "最小会显示的小数点位数",
            value: value == 0 ? "不显示" : "\(value)位",
            choices: (0...5).map { digits in
                (digits == 0 ? "不显示" : "\(digits)位", { settingsRecordPreferences.values.minimumMoneyFractionDigits = digits })
            })
    }
    private var incomeExpenseColorsOption: ReplicaSettingsOption {
        let names = ["红色支出，绿色收入", "绿色支出，红色收入", "橙色支出，蓝色收入"]
        let storedMode = settingsRecordPreferences.values.incomeExpenseColorMode ?? 2
        let mode = (0...2).contains(storedMode) ? storedMode : 2
        return ReplicaSettingsOption(id: "收支配色", title: "收支配色", value: names[mode],
            choices: names.enumerated().map { index, name in
                (name, { settingsRecordPreferences.values.incomeExpenseColorMode = index })
            })
    }
    private var categoryStatisticsIconColorsOption: ReplicaSettingsOption {
        let mode = settingsRecordPreferences.values.categoryStatisticsIconColorMode ?? 0
        return ReplicaSettingsOption(id: "分类统计图标颜色", title: "分类统计图标颜色",
            value: mode == 1 ? "自定义配色" : "饼图颜色",
            choices: ["跟随饼图颜色", "跟随自定义配色"].enumerated().map { index, name in
                (name, { settingsRecordPreferences.values.categoryStatisticsIconColorMode = index })
            })
    }
    private var incomeExpenseCalendarStyleOption: ReplicaSettingsOption {
        ReplicaSettingsOption(id: "收支日历样式", title: "收支日历样式",
            value: settingsRecordPreferences.values.usesHeatmapCalendar == true ? "热力图" : "标准日历样式",
            choices: [
                ("标准日历样式", { settingsRecordPreferences.values.usesHeatmapCalendar = false }),
                ("热力图", { settingsRecordPreferences.values.usesHeatmapCalendar = true })
            ])
    }
    private var recordDateStyleOption: ReplicaSettingsOption {
        let style = LedgerRecordDateStyle.resolved(settingsRecordPreferences.values.recordTimeSelectionStyle)
        return ReplicaSettingsOption(id: "记账时间样式", title: "记账时间样式",
            subtitle: "记账时时间选择器的样式", value: style.title,
            choices: LedgerRecordDateStyle.allCases.map { choice in
                (choice.title, { settingsRecordPreferences.values.recordTimeSelectionStyle = choice.rawValue })
            })
    }
    private func settingsFixed(_ title: String, on: Bool, subtitle: String? = nil) -> ReplicaSettingsOption {
        ReplicaSettingsOption(id: title, title: title, subtitle: subtitle, isOn: .constant(on), isEnabled: false)
    }

    private func settingsValue(_ title: String, _ value: String, subtitle: String? = nil) -> ReplicaSettingsOption {
        ReplicaSettingsOption(id: title, title: title, subtitle: subtitle, value: value)
    }

    private func settingsAction(_ title: String, value: String? = nil, subtitle: String? = nil, _ action: @escaping () -> Void) -> ReplicaSettingsOption {
        ReplicaSettingsOption(id: title, title: title, subtitle: subtitle, value: value, action: action)
    }

    private func appearanceOption(_ name: String) -> ReplicaSettingsOption {
        settingsAction(name, value: settingsRecordPreferences.values.appearance == name ? "✓" : nil) {
            settingsRecordPreferences.values.appearance = name
            viewState.auxiliarySheet = nil
        }
    }

    private func applySettingsAppearance() {
        guard let value = settingsRecordPreferences.values.appearance else { return }
        switch value {
        case "浅色模式": NSApp.appearance = NSAppearance(named: .aqua)
        case "深色模式": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "跟随系统": NSApp.appearance = nil
        default: break
        }
    }

    private func preferredSettingsAccount(_ title: String, kind: EntryKind) -> ReplicaSettingsOption {
        let book = store.activeBookID?.uuidString ?? ""
        let id = (kind == .income ? settingsRecordPreferences.values.incomeAccounts : settingsRecordPreferences.values.expenseAccounts)[book]
        let name = id.flatMap(UUID.init(uuidString:)).flatMap { target in store.accounts.first { $0.id == target }?.name } ?? "未设置"
        var choices: [(String, () -> Void)] = [("未设置", {
            if kind == .income { settingsRecordPreferences.values.incomeAccounts[book] = nil }
            else { settingsRecordPreferences.values.expenseAccounts[book] = nil }
        })]
        choices += settingsRecordPreferences.accountChoices(store).map { account in
            (account.name, {
                if kind == .income { settingsRecordPreferences.values.incomeAccounts[book] = account.id.uuidString }
                else { settingsRecordPreferences.values.expenseAccounts[book] = account.id.uuidString }
            })
        }
        return ReplicaSettingsOption(id: title, title: title, subtitle: title + "，具有较高优先级", value: name, choices: choices)
    }

    private var settingsAssetsPane: some View {
        ReplicaSettingsOptionsPane(groups: [
            [settingsOptionalFlag("开启资产", \.assetsEnabled, defaultValue: true)],
            [settingsFlag("选择账户提醒", \.remindsAccount, subtitle: "开启后，记账时会提示选择账户")],
            [settingsAction("记账账户排序") { viewState.auxiliarySheet = .accountSort }],
            [settingsAction("资产分组排序") { viewState.auxiliarySheet = .assetGroupSort }],
            [preferredSettingsAccount("优先支出账户", kind: .expense), preferredSettingsAccount("优先收入账户", kind: .income)],
            [settingsFlag("根据分类推荐账户", \.recommendsCategoryAccount), settingsFlag("根据上次选择推荐", \.recommendsLastAccount)],
            [settingsOptionalFlag("金额仅统计到今天", \.assetsOnlyThroughToday, defaultValue: false, subtitle: "开启后，资产仅统计今天及之前记录的账单")],
            [settingsFlag("记账时可选择隐藏账户", \.allowsHiddenAccounts),
             ReplicaSettingsOption(id: "hidden", title: "显示隐藏账户账单", subtitle: "开启后，账本和统计页将显示隐藏账户的账单", isOn: Binding(get: { store.showsHiddenAccountsAndBills }, set: { store.setShowsHiddenAccountsAndBills($0) }))],
            [settingsOptionalFlag("显示本期还款", \.showsCurrentCreditBill, defaultValue: true, subtitle: "开启后，信用账户详情里将显示本期还款入口")],
            [settingsOptionalFlag("显示借款入口", \.showsBorrowShortcuts, defaultValue: true, subtitle: "开启后，资产首页将显示借入/借出管理入口")],
            [settingsOptionalFlag("账户可选择归属账本", \.assetOwnerBookEnabled, defaultValue: false, subtitle: "开启后，账户可选择仅在指定账本中显示")]
        ], footer: "灰色选项暂不可修改；优先账户通过现有账户设置管理。", groupSpacing: 17, topInset: 9)
    }

    private var quickEntryModeOption: ReplicaSettingsOption {
        let mode = settingsRecordPreferences.values.quickEntryMode ?? .launchOnly
        return ReplicaSettingsOption(id: "quickEntryMode", title: "页面进入方式", value: mode.title,
            choices: LedgerLocalPreferenceSnapshot.QuickEntryMode.allCases.map { choice in
                (choice.title, { settingsRecordPreferences.values.quickEntryMode = choice == .launchOnly ? nil : choice })
            })
    }

    private func settingsContent(_ destination: ReplicaSettingsDestination) -> AnyView {
        let close = { viewState.settingsDestination = nil }
        switch destination {
        case .categories: return AnyView(ReplicaCategoryManager(store: store, close: close, embedded: true))
        case .tags: return AnyView(ReplicaTagManager(store: store, close: close, embedded: true))
        case .recurring: return AnyView(LedgerRecurringSheet(store: store, close: close, embedded: true))
        case .installments: return AnyView(LedgerInstallmentSheet(store: store, close: close, embedded: true))
        case .billImport: return AnyView(ReplicaCSVImportView(store: store, chooserDirectory: isolatedPreviewLedgerDirectory, close: close, embedded: true))
        case .screenshotImport: return AnyView(LedgerScreenshotImportPage(store: store, chooserDirectory: isolatedPreviewLedgerDirectory, close: close, embedded: true))
        case .assets: return AnyView(settingsAssetsPane)
        case .currency:
            return AnyView(ReplicaSettingsCurrencyPane(values: currencyPreferenceValues,
                scopeID: ObjectIdentifier(LedgerPreferenceContext.active as AnyObject),
                rate: { store.cachedCurrencyRate($0) }, save: commitCurrencyPreferences))
        case .budget:
            return AnyView(ReplicaSettingsOptionsPane(groups: [[settingsOptionalFlag(interface["开启预算"], \.budgetEnabled, defaultValue: true, subtitle: interface["开启后，可设置总预算和分类预算"])], [settingsAction(interface["预算管理"]) { store.activeSheet = .budget(ReplicaPreviewClock.now) }]]))
        case .reimbursements:
            return AnyView(ReplicaSettingsOptionsPane(groups: [[settingsOptionalFlag(interface["开启报销"], \.reimbursementEnabled, defaultValue: true, subtitle: interface["开启后，可以标记以及报销账单"])], [settingsOptionalFlag(interface["显示报销入账"], \.showsReimbursementReceipts, defaultValue: true)], [settingsOptionalFlag(interface["待报销统计全部账单"], \.pendingReimbursementAllDates, defaultValue: false)], [settingsAction(interface["报销管理"]) { store.activeSheet = .reimbursements }]], footer: interface["当前报销列表按所选账本统计。"]))
        case .templates:
            return AnyView(ReplicaSettingsOptionsPane(groups: [[settingsOptionalFlag("开启模板", \.templateShortcutsEnabled, defaultValue: true, subtitle: "开启后，可以使用模板功能进行快捷记账")], [settingsOptionalFlag("记账后退回首页", \.returnsHomeAfterTemplateEntry, defaultValue: true, subtitle: "模板记账成功后可直接退回首页")], [settingsAction("模板管理") { viewState.auxiliarySheet = .templates }]]))
        case .statistics:
            return AnyView(ReplicaSettingsOptionsPane(groups: [[settingsOptionalFlag("自定义时间范围", \.allowsCustomStatisticsRange, defaultValue: true)], [settingsAction("图表排序") { viewState.auxiliarySheet = .statisticsSort }], [settingsOptionalFlag("显示非消费日明细", \.showsNonConsumptionPeriods, defaultValue: false)]]))
        case .refunds:
            return AnyView(ReplicaSettingsOptionsPane(groups: [[settingsOptionalFlag("开启退款", \.refundsEnabled, defaultValue: true, subtitle: "开启后，可以对消费账本执行退款操作")], [settingsOptionalFlag("显示退款入账", \.showsRefundReceipts, defaultValue: true)]]))
        case .time:
            return AnyView(ReplicaSettingsOptionsPane(groups: [
                [settingsFlag(interface["账单时间"], \.preciseTime, subtitle: interface["开启后，账单时间显示会精确到分钟"]),
                 settingsOptionalFlag(interface["24小时制"], \.uses24HourTime, defaultValue: true)],
                [ReplicaSettingsOption(id: "weekStart", title: interface["周开始日"],
                     value: interface[periodRules.firstWeekday == 1 ? "星期日" : "星期一"], choices: [
                         (interface["星期日"], { setWeekStart(1) }), (interface["星期一"], { setWeekStart(2) })
                     ]),
                 ReplicaSettingsOption(id: "monthStart", title: interface["月开始日"],
                     value: interface.format("每月%@日", String(periodRules.monthStartDay)),
                     action: { viewState.auxiliarySheet = .monthStartDay })]
            ], groupSpacing: 11, topInset: 4))
        case .appearance:
            return AnyView(ReplicaSettingsOptionsPane(groups: [
                [settingsAction("主题模式", value: settingsRecordPreferences.values.appearance ?? (Bundle.main.object(forInfoDictionaryKey: "ApolloCostPreviewAppearance") as? String == "dark" ? "深色模式" : "跟随系统")) { viewState.auxiliarySheet = .appearance }],
                [settingsAction("键盘样式") { settingsPreferences("键盘样式") }],
                [settingsAction("记账数字字体", value: numberFonts.spec.name) { viewState.auxiliarySheet = .numberFonts }],
                [incomeExpenseColorsOption, settingsOptionalFlag("账单金额颜色", \.colorsBillAmounts, defaultValue: true)],
                [categoryStatisticsIconColorsOption],
                [incomeExpenseCalendarStyleOption]
            ], groupSpacing: 19.75, topInset: 11, rowHeight: 39.5))
        case .personalization:
            return AnyView(ReplicaSettingsOptionsPane(groups: [
                batchReimbursementOptions(store: store, preferences: settingsRecordPreferences, onError: settingsNotice),
                [minimumMoneyDigitsOption, settingsOptionalFlag("千分位符号", \.groupsMoneyDigits, defaultValue: true), settingsOptionalFlag("显示金额正负号", \.showsMoneyDirections, defaultValue: true)],
                [settingsOptionalFlag("优先展示备注", \.prefersRemarks, defaultValue: false, subtitle: "账单列表中将优先显示备注信息")],
                [settingsOptionalFlag("记住上一次记账属性", \.remembersLastRecordKind, defaultValue: false, subtitle: "使用上一次记录的账单属性（收入/支出/转账）")],
                [settingsOptionalFlag("使用当前时间复制账单", \.usesCurrentTimeWhenCopying, defaultValue: true, subtitle: "复制账单时，将使用当前时间替换所复制账单的时间")],
                [settingsFixed("使用当前位置复制账单", on: false, subtitle: "复制账单时，将使用当前位置替换所复制账单的位置")],
                [settingsOptionalFlag("账单标记", \.billMarksEnabled, defaultValue: true, subtitle: "记账时可将账单标记为不计入收支和预算"), settingsOptionalFlag("账单支出优惠", \.expenseDiscountEnabled, defaultValue: true, subtitle: "允许记录支出的优惠信息")],
                [settingsOptionalFlag("隐藏一级分类", \.hidesParentCategoryChoice, defaultValue: false, subtitle: "开启后记账时可隐藏一级分类")],
                [recordDateStyleOption, settingsAction("记账分类选择样式", value: settingsRecordPreferences.values.inlineCategories ? "原地展开" : "弹窗样式", subtitle: "可自定义分类选择样式") { settingsRecordPreferences.values.inlineCategories.toggle() }],
                [ReplicaSettingsOption(id: "recordEntryPlacement", title: "记账按钮样式",
                    value: recordEntryInNavigation ? "放置侧栏" : "浮动按钮", choices: [
                        ("浮动按钮", { settingsRecordPreferences.values.recordEntryInNavigation = false }),
                        ("放置侧栏", { settingsRecordPreferences.values.recordEntryInNavigation = true })
                    ]),
                 settingsAction("首页底部按钮排序") { viewState.auxiliarySheet = .mainNavigationSort }],
                [recordOptionsStyleOption],
                [settingsOptionalFlag("金额支持模糊搜索", \.fuzzyAmountSearch, defaultValue: false), settingsOptionalFlag("保留搜索筛选条件", \.retainsSearchFilter, defaultValue: false, subtitle: "再次进入通用搜索时沿用上次筛选条件")]
            ], footer: "灰色选项暂未支持切换。", groupSpacing: 19.5, topInset: 11, rowHeight: 39.5))
        case .efficiency:
            return AnyView(ReplicaSettingsOptionsPane(groups: [
                [settingsOptionalFlag("秒开模式", \.launchIntoEntry, defaultValue: false, subtitle: "开启后，启动应用直接进入记账界面"), quickEntryModeOption],
                [dailyReminderOption, settingsOptionalFlag(interface["当天记账后不再提醒"],
                    \.skipsDailyReminderAfterEntry, defaultValue: false)],
                [settingsAction("URL Scheme") {
                    viewState.settingsHelp = "ApolloCost 支持 apollocost:// 记账链接。链接先打开草稿，必须核对后保存。"
                    viewState.auxiliarySheet = .urlHelp
                }]
            ], footer: interface["每日提醒显示在应用内账本首页。"], topInset: 11))
        case .billExport:
            return AnyView(ReplicaSettingsOptionsPane(groups: [[settingsAction(interface["导出 Excel"]) { exportExcel() }]], footer: interface["导出本机账本主要流水、账户与账本信息。Excel 不能用于完整恢复。"]))
        case .backup:
            return AnyView(ReplicaSettingsOptionsPane(groups: [[settingsAction(interface["导出本地备份"]) { exportBackup() },
                settingsAction(interface["检查本地备份"]) { inspectBackup() },
                settingsAction(interface["恢复为独立副本"]) { restoreBackupCopy() },
                settingsAction(interface["打开恢复副本"]) { chooseRestoredCopy() }],
                [settingsAction(interface["已保存的筛选方案"]) { viewState.selection = .allEntries }]],
                footer: interface["备份保存在本机。恢复会生成独立副本。"]))
        case .password:
            return AnyView(ReplicaSettingsOptionsPane(groups: [[settingsFixed("密码保护", on: false)]], footer: "应用密码保护尚未实现；当前本地备份文件未加密。"))
        case .cloud:
            return AnyView(ReplicaSettingsOptionsPane(groups: [[settingsFixed("iCloud云同步", on: false)]], footer: "iCloud 是后续同步方向，目前尚未启用。此处不连接云端，也不操作原版同步。"))
        case .recordLocation, .map:
            return AnyView(ReplicaSettingsOptionsPane(groups: [[settingsFixed("记录位置", on: false)]], footer: "当前位置与地图功能尚未启用；不请求位置权限或读取位置数据。"))
        case .billImages:
            return AnyView(ReplicaBillImageSettingsPane(
                enabled: recordBoolBinding(\.billImagesEnabled, defaultValue: true),
                quality: Binding(get: { settingsRecordPreferences.values.billImageQuality ?? "标准" }, set: { settingsRecordPreferences.values.billImageQuality = $0 }),
                showsInList: recordBoolBinding(\.showsBillImages, defaultValue: false)))
        case .language:
            return AnyView(ReplicaSettingsOptionsPane(groups: [[settingsAction(interface["当前语言"], value: interface[interface.mode.title]) {
                viewState.auxiliarySheet = .language
            }]], footer: interface["语言只影响已翻译的界面。账本、账户、分类、标签和备注保持原文。"]))
        case .faq:
            return AnyView(ReplicaSettingsOptionsPane(groups: [[settingsAction("数据保存在哪里？") { settingsNotice("数据保存在当前本机账本目录；独立验收版使用单独的虚构数据，不共享普通版账本。") }, settingsAction("如何备份和恢复？") { viewState.settingsDestination = .backup }, settingsAction("是否自动同步？") { viewState.settingsDestination = .cloud }]]))
        case .guide:
            return AnyView(ReplicaSettingsOptionsPane(groups: [[settingsAction("记账与账单详情") { settingsNotice("在账本页选择支出、收入或转账，填写金额后保存。点选账单可查看详情、编辑或处理退款与报销。关闭未保存的草稿不会改变余额。") }, settingsAction("周期与分期") { settingsNotice("在周期管理中可手动确认到期计划，也可为当前账本开启前台自动入账。分期按已确认的期次生成账单。") }, settingsAction("本地备份") { viewState.settingsDestination = .backup }]]))
        case .feedback:
            return AnyView(ReplicaSettingsOptionsPane(groups: [
                [settingsAction("反馈草稿") { viewState.auxiliarySheet = .feedbackDraft }],
                [settingsAction("使用说明") { viewState.settingsDestination = .guide }]
            ]))
        case .share:
            return AnyView(ReplicaSettingsOptionsPane(groups: [[settingsValue("ApolloCost", "本机预览版")]], footer: "尚无公开下载地址，不自动发送或上传账本。"))
        }
    }

    private func setWeekStart(_ day: Int) {
        settingsRecordPreferences.reloadFromStorage()
        settingsRecordPreferences.values.periodFirstWeekday = day == 2 ? nil : day
    }

    private func exportBackup() {
        let panel = NSSavePanel()
        panel.title = interface["导出本地备份"]
        panel.allowedContentTypes = [.json]
        panel.directoryURL = isolatedPreviewLedgerDirectory
        panel.nameFieldStringValue = "ApolloCost-\(interface["备份"])-\(Int(Date().timeIntervalSince1970)).json"
        panel.message = interface["本地备份含账务、关联附件、计划、筛选方案、模板、分组顺序和已保存偏好。文件未加密，上限 64 MiB。"]
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        viewState.backupMessage = store.exportBackup(to: destination) ?? interface["备份已保存。请妥善保管未加密文件。"]
    }

    private func exportExcel() {
        let panel = NSSavePanel()
        panel.title = interface["导出 Excel"]
        panel.allowedContentTypes = [UTType(filenameExtension: "xlsx") ?? .data]
        panel.directoryURL = isolatedPreviewLedgerDirectory
        panel.nameFieldStringValue = "ApolloCost-\(interface["账本"])-\(Int(Date().timeIntervalSince1970)).xlsx"
        panel.message = interface["Excel 包含所有账本的主要流水、账户及账本信息，未加密。部分字段不导出。需要恢复数据时，请另存 JSON 备份。"]
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        viewState.backupMessage = store.exportExcel(to: destination) ?? interface["Excel 已保存。需要恢复数据时，请保留 JSON 备份。"]
    }

    private func restoreBackupCopy() {
        let sourcePanel = NSOpenPanel()
        sourcePanel.title = interface["选择要恢复的备份"]
        sourcePanel.prompt = interface["预检"]
        sourcePanel.allowedContentTypes = [.json]
        sourcePanel.directoryURL = isolatedPreviewLedgerDirectory
        sourcePanel.canChooseDirectories = false
        sourcePanel.allowsMultipleSelection = false
        sourcePanel.message = interface["先检查备份的完整性，再选择独立副本的位置。"]
        guard sourcePanel.runModal() == .OK, let source = sourcePanel.url else { return }
        let prepared: LedgerBackupRestore.PreparedCopy
        do { prepared = try LedgerBackupRestore.prepare(source) }
        catch { viewState.backupMessage = interface["无法通过恢复预检。"] + "\n" + error.localizedDescription; return }
        let backupPreview = prepared.preview
        let destinationPanel = NSSavePanel()
        destinationPanel.title = interface["恢复为独立副本"]
        destinationPanel.prompt = interface["创建副本"]
        destinationPanel.directoryURL = isolatedPreviewLedgerDirectory
        destinationPanel.nameFieldStringValue = "ApolloCost-\(interface["恢复副本"])-\(Int(Date().timeIntervalSince1970))"
        destinationPanel.message = ([
            interface["已通过恢复预检。"], backupCounts(backupPreview)
        ] + backupFilterNotices(backupPreview) + [
            interface["选择新文件夹的位置和名称。当前账本保持原样。"]
        ]).joined(separator: "\n")
        guard destinationPanel.runModal() == .OK, let destination = destinationPanel.url else { return }
        do {
            try LedgerBackupRestore.restoreCopy(prepared, to: destination)
            viewState.restoredCopyOffer = destination
            viewState.backupMessage = [interface["已生成独立副本。"], destination.path, backupScopeDescription(backupPreview),
                interface["当前账本保持原样。"]].joined(separator: "\n")
        } catch {
            viewState.backupMessage = interface["无法生成恢复副本。"] + "\n" + error.localizedDescription
        }
    }

    private func dismissBackupMessage() {
        viewState.backupMessage = nil
        viewState.restoredCopyOffer = nil
    }

    private func chooseRestoredCopy() {
        let panel = NSOpenPanel()
        panel.title = interface["打开恢复副本"]
        panel.prompt = interface["打开"]
        panel.directoryURL = isolatedPreviewLedgerDirectory
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let directory = panel.url else { return }
        openRestoredCopy(at: directory)
    }

    private func openRestoredCopy(at directory: URL) {
        dismissBackupMessage()
        let failureTitle = interface["无法打开恢复副本。"]
        do {
            let copy = try LedgerBackupRestore.copyLocation(at: directory)
            let primaryLedger = LedgerStore.defaultFileURL().resolvingSymlinksInPath().standardizedFileURL
            let currentCopy = restoredCopyDirectory?.appendingPathComponent("ledger.json").standardizedFileURL
            guard copy.ledgerURL != primaryLedger, copy.ledgerURL != currentCopy else {
                Task { @MainActor in viewState.backupMessage = interface["请选择另一个独立恢复副本。"] }
                return
            }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.createsNewApplicationInstance = true
            configuration.arguments = [LedgerBackupRestore.openCopyArgument, copy.ledgerURL.deletingLastPathComponent().path]
            NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
                if let error {
                    let message = failureTitle + "\n" + error.localizedDescription
                    Task { @MainActor in viewState.backupMessage = message }
                }
            }
        } catch {
            let message = failureTitle + "\n" + error.localizedDescription
            Task { @MainActor in viewState.backupMessage = message }
        }
    }

    private func inspectBackup() {
        let panel = NSOpenPanel()
        panel.title = interface["检查本地备份"]
        panel.prompt = interface["检查"]
        panel.allowedContentTypes = [.json]
        panel.directoryURL = isolatedPreviewLedgerDirectory
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = interface["选择 ApolloCost 备份文件进行检查。"]
        guard panel.runModal() == .OK, let source = panel.url else { return }
        do {
            let preview = try LedgerBackupInspector.preview(source)
            let warnings = preview.warnings.isEmpty ? interface["已通过恢复预检。"]
                : ([interface["备份存在以下问题。"]] + preview.warnings).joined(separator: "\n")
            let date = preview.createdAt.formatted(date: .numeric, time: .omitted) + " "
                + LedgerClockDisplay.clock(preview.createdAt, uses24Hours: settingsRecordPreferences.values.uses24HourTime ?? true)
            viewState.backupMessage = ([interface["备份时间"] + " " + date, backupCounts(preview), warnings]
                + backupFilterNotices(preview) + [backupScopeDescription(preview),
                    interface["检查完成。账本保持原样。"]]).joined(separator: "\n")
        } catch {
            viewState.backupMessage = interface["无法检查备份。"] + "\n" + error.localizedDescription
        }
    }

    private func backupFilterNotices(_ preview: LedgerBackupPreview) -> [String] {
        guard preview.filtersWithMissingReferences > 0 else { return [] }
        return [String(format: interface["有 %lld 个筛选方案引用已缺失的账户、分类或标签。方案随账本恢复，目前无法应用。"],
            Int64(preview.filtersWithMissingReferences))]
    }

    private func backupCounts(_ preview: LedgerBackupPreview) -> String {
        let counts = [("账本数", preview.bookCount), ("账户数", preview.accountCount), ("流水数", preview.entryCount),
                      ("筛选方案", preview.filterCount), ("模板", preview.templateCount),
                      ("分期计划", preview.installmentPlanCount), ("周期计划", preview.recurringPlanCount)]
        return counts.map { interface[$0.0] + " \($0.1)" }.joined(separator: " · ")
    }

    private func backupScopeDescription(_ preview: LedgerBackupPreview) -> String {
        guard preview.backupSchemaVersion >= 3 else {
            return interface["旧备份会保留原文件记录的账务、筛选方案和模板。"]
        }
        let size = ByteCountFormatter.string(fromByteCount: Int64(preview.attachmentBytes), countStyle: .file)
        let groups = interface[preview.includesGroupOrder ? "保留自定义分组顺序" : "使用默认分组顺序"]
        return interface["附件"] + " \(preview.attachmentCount) (\(size)) · " + groups + "\n"
            + interface["已保存的应用偏好随副本恢复。恢复副本不启用周期自动补记。"]
    }

    private var preferenceSaveFailureHint: String {
        interface["本次设置未能保存。请检查副本文件夹是否可写后重试。"]
    }

    private var sidebar: some View {
        List(selection: $viewState.selection) {
            Section("账本") {
                Picker("当前账本", selection: Binding(
                    get: { store.activeBookID },
                    set: { bookID in
                        guard let bookID else { return }
                        store.selectBook(bookID)
                        viewState.selection = .overview
                    }
                )) {
                    ForEach(store.books.filter { !$0.isArchived }) { book in
                        Text(book.name).tag(Optional(book.id))
                    }
                }
                .labelsHidden()
                .accessibilityLabel("当前账本")

                Button { store.activeSheet = .books } label: {
                    Label("管理账本", systemImage: "books.vertical")
                }
                .buttonStyle(.plain)
                Button { exportBackup() } label: {
                    Label("导出本地备份…", systemImage: "externaldrive.badge.plus")
                }
                .buttonStyle(.plain)
                Button { exportExcel() } label: {
                    Label("导出 Excel…", systemImage: "tablecells")
                }
                .buttonStyle(.plain)
                Button { inspectBackup() } label: {
                    Label("检查备份…", systemImage: "doc.text.magnifyingglass")
                }
                .buttonStyle(.plain)
                Button { restoreBackupCopy() } label: {
                    Label("生成恢复副本…", systemImage: "folder.badge.plus")
                }
                .buttonStyle(.plain)
            }
            Section {
                Label("总览", systemImage: "square.grid.2x2")
                    .tag(LedgerRoute.overview)
                Label("全部流水", systemImage: "list.bullet.rectangle")
                    .tag(LedgerRoute.allEntries)
                Label("报销管理", systemImage: "doc.text.magnifyingglass")
                    .tag(LedgerRoute.reimbursements)
                Label("预算", systemImage: "chart.pie")
                    .tag(LedgerRoute.budget)
                Label("统计", systemImage: "chart.bar")
                    .tag(LedgerRoute.statistics)
            }
            ForEach(LedgerAccountKind.allCases) { kind in
                let groupedAccounts = store.visibleAccounts.filter { $0.kind == kind }
                if !groupedAccounts.isEmpty {
                    Section(kind.title) {
                        ForEach(groupedAccounts) { account in
                            HStack(spacing: 10) {
                                Image(systemName: "building.columns")
                                    .foregroundStyle(.tint)
                                Text(account.name).lineLimit(1)
                                Spacer(minLength: 4)
                                Text(store.displayBalanceMinor(for: account.id).map { moneyDisplay.currency($0, code: account.currencyCode) } ?? "—")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            .tag(LedgerRoute.account(account.id))
                        }
                    }
                }
            }
            Section {
                Button { store.activeSheet = .accounts } label: {
                    Label("管理账户", systemImage: "slider.horizontal.3")
                }
                .buttonStyle(.plain)
                Button { store.activeSheet = .categories } label: {
                    Label("分类与标签", systemImage: "tag")
                }
                .buttonStyle(.plain)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            Label("仅本机保存 · 未启用云同步", systemImage: "externaldrive")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(.bar)
        }
    }

    @ViewBuilder private var detail: some View {
        if !store.storageUsable && viewState.selection != .settings {
            VStack(alignment: .leading, spacing: 12) {
                Label(interface["本地账本暂不可用"], systemImage: "exclamationmark.triangle.fill")
                    .font(.headline)
                Text(store.storageMessage ?? interface["本地数据未能安全读取，请先保留原有数据文件。"])
                    .font(.callout)
                    .textSelection(.enabled)
                Text(interface["请保留原有数据文件，可前往设置查看备份与恢复。"])
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .padding(24)
        } else {
            let bannered = Group {
                if let storageMessage = store.storageMessage ?? viewState.preferenceMessage {
                    VStack(spacing: 0) {
                        HStack(spacing: 12) {
                            Label(storageMessage, systemImage: "exclamationmark.triangle.fill")
                                .font(.callout)
                                .foregroundStyle(.orange)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if store.committedBookSelectionWarning != nil, let bookID = store.activeBookID {
                                Button("重试保存当前账本") { store.selectBook(bookID) }
                            }
                        }
                        .padding(.horizontal, 24)
                        .padding(.vertical, 12)
                        selectedContent
                    }
                } else {
                    selectedContent
                }
            }
            bannered.safeAreaInset(edge: .top, spacing: 0) {
                if viewState.selection == .overview, let message = store.recurringExecutionMessage {
                    HStack {
                        Label(message, systemImage: "calendar.badge.exclamationmark").foregroundStyle(.orange)
                        Spacer()
                        Button("查看周期计划") { viewState.auxiliarySheet = .recurring }
                        if store.recurringLimitReached {
                            Button("继续补记") {
                                Task { await store.runForegroundRecurringPlans(now: ReplicaPreviewClock.now, continuing: true) { NSApp.isActive } }
                            }
                        }
                    }.padding(.horizontal, 20).padding(.vertical, 8).background(.bar)
                }
            }
        }
    }

    @ViewBuilder private var selectedContent: some View {
        switch viewState.selection {
        case .overview:
            ReplicaOverviewView(store: store, state: overviewState, batch: overviewBatch, onSelectEntry: openOverviewDetail,
                onSelectCategory: { category, kind, month in
                if category.categoryID != nil || ["transfer-discount", "transfer-fee", "refund-excess"].contains(category.id) {
                    var scope = LedgerSearchFilter();if let book = store.activeBookID { scope.bookIDs = [book] }
                    viewState.categoryRoute = ReplicaCategoryStatisticsRoute(categoryKey: category.categoryID?.uuidString ?? category.id, name: category.name, income: kind == .income, groupsParents: overviewState.groupParents, scope: scope, cycle: overviewState.cycle, date: month, customStart: month, customEnd: month)
                } else {
                    let interval = LedgerOverviewPeriod.interval(overviewState.cycle, at: month, rules: periodRules)
                    viewState.selection = .categoryEntries(category.categoryID, kind, interval)
                }
            }, onAddEntry: { date in
                openOrdinaryEntry(context: .selectedDate, date: date)
            }, onSelectBudget: { store.activeSheet = .budget(overviewState.month) },
                onSelectReimbursements: {
                    if let bookID = store.activeBookID { _ = openPendingReimbursements(bookIDs: [bookID]) }
                }, onSelectTemplate: openNamedTemplate,
                onTemplateReturnHome: { viewState.selection = .overview }, onShowTemplates: openTemplateSelector,
                onCopyEntry: copyEntry, copyUnavailableReason: entryCopyUnavailableReason,
                assetDisplayCutoff: assetDisplayCutoff, showsFloatingEntry: !recordEntryInNavigation)
            .navigationTitle(interface["总览"])
        case .allEntries:
            EntryListView(entries: store.sortedEntries, store: store, showsFilters: true) {
                openOrdinaryEntry()
            }
            .id(store.activeBookID)
            .navigationTitle(interface["全部流水"])
        case .categoryEntries(let categoryID, let kind, let interval):
            EntryListView(entries: store.overviewEntries.filter { !$0.excludeFromIncomeExpense }, store: store, showsFilters: true, initialCategoryID: categoryID, initialKind: kind, initialPeriod: interval) {
                openOrdinaryEntry()
            }.id(viewState.selection).navigationTitle(interface["分类流水"])
        case .derivedCategoryEntries(let summaryID, let month):
            ReplicaDerivedCategoryView(store: store, summaryID: summaryID, month: month, onSelectEntry: openOverviewDetail)
                .navigationTitle(interface["分类流水"])
        case .reimbursements:
            ReimbursementManagementView(store: store, close: { viewState.selection = .overview })
                .navigationTitle(interface["报销管理"])
        case .budget:
            MonthlyBudgetView(store: store)
                .navigationTitle(interface["预算"])
        case .statistics:
            ReplicaStatisticsView(store: store, state: statisticsState, chartOrder: settingsRecordPreferences.values.statisticsChartOrder ?? ReplicaStatisticsSection.defaultOrder,
                                  onSelectReimbursements: openPendingReimbursements, assetDisplayCutoff: assetDisplayCutoff)
                .navigationTitle(interface["统计"])
        case .assets:
            ReplicaAssetsView(store: store, selectedID: $viewState.assetAccountID, hideAmounts: $overviewState.hideAssets, manage: { openAssetAccountCreation() }, chooseBook: { store.activeSheet = .books },
                showsBorrowShortcuts: settingsRecordPreferences.values.showsBorrowShortcuts ?? true,
                showBorrowedInAssets: recordBoolBinding(\.showBorrowedInAssets, defaultValue: true),
                showLentInAssets: recordBoolBinding(\.showLentInAssets, defaultValue: true),
                assetOwnerOptions: LedgerAssetOwnerOptions(isMultiBookEnabled: true, ownerSelectionEnabled: settingsRecordPreferences.values.assetOwnerBookEnabled),
                assetDisplayCutoff: assetDisplayCutoff) { account in
                ReplicaAccountDetail(store: store, accountID: account.id, requestEmptyDeletion: { viewState.emptyAccountDeletionID = $0 },
                    assetDisplayOptions: LedgerAssetOwnerOptions(isMultiBookEnabled: true, ownerSelectionEnabled: settingsRecordPreferences.values.assetOwnerBookEnabled),
                    assetDisplayCutoff: assetDisplayCutoff).id(account.id)
            }.navigationTitle(interface["资产"])
        case .savings:
            ReplicaSavingsView(store: store, openEditor: openSavingsEditor).navigationTitle(interface["存钱"])
        case .settings:
            ReplicaSettingsView(selection: $viewState.settingsDestination, showBooks: { store.activeSheet = .books },
                showSavings: { viewState.selection = .savings },
                savingsEnabled: recordBoolBinding(\.savingsEnabled, defaultValue: false),
                content: settingsContent, presentationChanged: { isOpen in
                viewState.settingsPresentationOpen = isOpen
                updateLocalSheetOwnership()
            })
        case .screenshotImport:
            LedgerScreenshotImportPage(store: store, chooserDirectory: isolatedPreviewLedgerDirectory,
                close: { viewState.selection = .overview })
        case .account(let accountID):
            if let account = store.accounts.first(where: {
                $0.id == accountID && !$0.isArchived && (store.showsHiddenAccountsAndBills || !$0.isHidden)
            }) {
                AccountDetailView(account: account, store: store, onAddEntry: {
                    openOrdinaryEntry(context: .account, defaultAccountID: account.id)
                })
                    .navigationTitle(account.name)
            } else {
                EmptyStateView(
                    title: "找不到这个账户",
                    message: "账户列表可能已经更新。请从左侧重新选择账户。",
                    symbol: "building.columns"
                )
                .navigationTitle(interface["账户"])
            }
        case nil:
            EmptyStateView(
                title: "选择一个页面",
                message: "从左侧打开总览、全部流水或账户。",
                symbol: "sidebar.left"
            )
            .navigationTitle("ApolloCost")
        }
    }
}

private struct OverviewView: View {
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @ObservedObject var store: LedgerStore
    let onSelectEntry: (LedgerEntry) -> Void
    let onShowAll: () -> Void
    let onSelectAccount: (UUID) -> Void
    let onAddEntry: () -> Void

    private let columns = [GridItem(.adaptive(minimum: 220), spacing: 14)]
    private let summaryColumns = [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(Date.now.formatted(.dateTime.year().month(.wide)))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Text("收支概览")
                            .font(.largeTitle.weight(.semibold))
                    }
                    Spacer()
                    Button(action: onAddEntry) {
                        Label("记一笔", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                }

                LazyVGrid(columns: summaryColumns, alignment: .leading, spacing: 14) {
                    OverviewSummaryCard(title: "总支出", value: moneyDisplay.amount(store.currentMonthExpenseMinor), symbol: "arrow.up.right.circle.fill", tint: .orange,
                                        details: [("总收入", moneyDisplay.amount(store.currentMonthIncomeMinor)), ("结余", moneyDisplay.amount(store.currentMonthIncomeMinor - store.currentMonthExpenseMinor))])
                    OverviewSummaryCard(title: "剩余预算", value: store.activeBook?.monthlyBudgetMinor.map { moneyDisplay.amount($0 - store.budgetSpentMinor(for: Date())) } ?? "未设置", symbol: "chart.pie.fill", tint: .green,
                                        details: [("总预算", store.activeBook?.monthlyBudgetMinor.map { moneyDisplay.amount($0) } ?? "未设置"), ("剩余日均", store.dailyBudgetSuggestionMinor(for: Date()).map { moneyDisplay.amount($0) } ?? "未设置")])
                    OverviewSummaryCard(title: "净资产", value: store.displayTotalBalanceMinor.map { moneyDisplay.amount($0) } ?? "—", symbol: "creditcard.fill", tint: .orange,
                                        details: [("总资产", store.displayTotalAssetsMinor.map { moneyDisplay.amount($0) } ?? "—"), ("总负债", store.displayTotalLiabilitiesMinor.map { moneyDisplay.amount($0) } ?? "—")])
                }

                OverviewMonthDashboard(store: store, onSelectEntry: onSelectEntry)

                VStack(alignment: .leading, spacing: 14) {
                    SectionHeader(title: "我的账户", actionTitle: "管理账户") {
                        store.activeSheet = .accounts
                    }
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                        ForEach(store.visibleAccounts) { account in
                            Button { onSelectAccount(account.id) } label: {
                                AccountCard(name: account.name, balance: store.displayBalanceMinor(for: account.id).map { moneyDisplay.currency($0, code: account.currencyCode) } ?? "—")
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 12) {
                    SectionHeader(title: "最近流水", actionTitle: "查看全部", action: onShowAll)
                    if store.overviewEntries.isEmpty {
                        EmptyStateView(
                            title: "还没有流水",
                            message: "添加第一笔收入、支出、转账或退款，账户余额会随之更新。",
                            symbol: "list.bullet.rectangle",
                            actionTitle: "记一笔",
                            action: onAddEntry
                        )
                        .frame(maxWidth: .infinity, minHeight: 190)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(store.overviewEntries.prefix(8).enumerated()), id: \.element.id) { index, entry in
                                if entry.kind == .transfer && entry.discountMinor > 0 {
                                    TransferDiscountRow(entry: entry, store: store)
                                        .padding(.vertical, 13)
                                    Divider()
                                }
                                EntryRow(entry: entry, store: store) {
                                    store.activeSheet = .entry(entry.id, nil)
                                } onDelete: {
                                    store.pendingDeleteID = entry.id
                                }
                                .padding(.vertical, 13)
                                if index < min(store.overviewEntries.count, 8) - 1 { Divider() }
                            }
                        }
                        .padding(.horizontal, 16)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                    }
                }
            }
            .padding(26)
            .frame(maxWidth: 1120, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(Color.primary.opacity(0.025))
    }
}

@MainActor private final class OverviewMonthState: ObservableObject {
    @Published var selectedDay = Date()
    @Published var displayedMonth = Date()
    @Published var showsAllDayEntries = false
}

private struct OverviewDayRow: Identifiable {
    let entry: LedgerEntry
    let isDiscount: Bool
    var id: String { "\(entry.id.uuidString)-\(isDiscount ? "discount" : "entry")" }
}

private struct OverviewMonthDashboard: View {
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @ObservedObject var store: LedgerStore
    let onSelectEntry: (LedgerEntry) -> Void
    @StateObject private var state = OverviewMonthState()

    private var month: DateInterval? { Calendar.current.dateInterval(of: .month, for: state.displayedMonth) }
    private var days: [DailyIncomeExpenseSummary] { store.dailyIncomeExpenseSummaries(for: state.displayedMonth) }
    private var categories: [CategoryExpenseSummary] {
        guard let month else { return [] }
        return store.expenseByCategory(from: month.start, to: month.end)
    }
    private var calendarOffset: Int {
        guard let start = month?.start else { return 0 }
        return (Calendar.current.component(.weekday, from: start) + 5) % 7
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 12) {
                Text("支出统计图").font(.headline)
                let highest = max(Int64(1), days.map(\.expense).max() ?? 0)
                HStack(alignment: .bottom, spacing: 2) {
                    ForEach(days) { day in
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Color.orange.opacity(day.expense > 0 ? 0.85 : 0.10))
                            .frame(maxWidth: .infinity)
                            .frame(height: max(3, CGFloat(day.expense) / CGFloat(highest) * 110))
                            .accessibilityLabel("\(day.start.formatted(date: .abbreviated, time: .omitted))，支出 \(moneyDisplay.amount(day.expense))")
                    }
                }.frame(height: 110, alignment: .bottom)
                Text("\(state.displayedMonth.formatted(.dateTime.year().month(.wide)))每日支出").font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .overviewPanel()

            VStack(alignment: .leading, spacing: 10) {
                Text("支出分类详情").font(.headline)
                if categories.isEmpty {
                    Text("本月暂无支出").font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(Array(categories.prefix(5))) { category in
                        HStack {
                            Text(category.name).lineLimit(1)
                            Spacer()
                            Text(moneyDisplay.amount(category.amount)).monospacedDigit()
                        }.font(.caption)
                    }
                }
                Spacer(minLength: 0)
            }
            .overviewPanel()

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Button { moveMonth(-1) } label: { Image(systemName: "chevron.left") }
                        .buttonStyle(.plain).accessibilityLabel("上个月")
                    Spacer()
                    Text(state.displayedMonth.formatted(.dateTime.year().month(.wide))).font(.headline)
                    Spacer()
                    Button { moveMonth(1) } label: { Image(systemName: "chevron.right") }
                        .buttonStyle(.plain).accessibilityLabel("下个月")
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 4) {
                    ForEach(["一", "二", "三", "四", "五", "六", "日"], id: \.self) { label in
                        Text(label).font(.caption2).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                    }
                    ForEach(0..<calendarOffset, id: \.self) { _ in Color.clear.frame(height: 26) }
                    ForEach(days) { day in
                        Button {
                            state.selectedDay = day.start
                            state.showsAllDayEntries = false
                        } label: {
                            Text("\(Calendar.current.component(.day, from: day.start))")
                                .font(.caption2).frame(maxWidth: .infinity, minHeight: 26)
                                .background(Calendar.current.isDate(day.start, inSameDayAs: state.selectedDay) ? Color.accentColor.opacity(0.18) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                        }.buttonStyle(.plain)
                        .accessibilityLabel("\(day.start.formatted(date: .abbreviated, time: .omitted))，收入 \(moneyDisplay.amount(day.income))，支出 \(moneyDisplay.amount(day.expense))")
                    }
                }
                Divider()
                Text(state.selectedDay.formatted(date: .abbreviated, time: .omitted)).font(.caption.weight(.semibold))
                let entries = store.entriesForCalendarDay(state.selectedDay)
                let rows = entries.flatMap { entry -> [OverviewDayRow] in
                    let row = OverviewDayRow(entry: entry, isDiscount: false)
                    return entry.kind == .transfer && entry.discountMinor > 0
                        ? [OverviewDayRow(entry: entry, isDiscount: true), row] : [row]
                }
                if rows.isEmpty {
                    Text("当天没有流水").font(.caption).foregroundStyle(.secondary)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(state.showsAllDayEntries ? rows : Array(rows.prefix(3))) { row in
                                if row.isDiscount {
                                    TransferDiscountRow(entry: row.entry, store: store, compact: true)
                                } else {
                                    Button { onSelectEntry(row.entry) } label: {
                                        HStack {
                                            Text(store.entryTitle(row.entry)).lineLimit(1)
                                            Text(row.entry.kind.title).foregroundStyle(.secondary)
                                            Spacer()
                                            Text(dayAmount(row.entry)).monospacedDigit()
                                        }.font(.caption).contentShape(Rectangle())
                                    }.buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .frame(maxHeight: state.showsAllDayEntries ? 160 : 80)
                    if rows.count > 3 {
                        Button(state.showsAllDayEntries ? "收起" : "查看全部 \(rows.count) 笔") {
                            state.showsAllDayEntries.toggle()
                        }.buttonStyle(.link).font(.caption2)
                    }
                }
                Spacer(minLength: 0)
            }
            .overviewPanel()
        }
    }

    private func moveMonth(_ offset: Int) {
        guard let month, let next = Calendar.current.date(byAdding: .month, value: offset, to: month.start) else { return }
        state.displayedMonth = next
        state.selectedDay = next
        state.showsAllDayEntries = false
    }

    private func dayAmount(_ entry: LedgerEntry) -> String {
        switch entry.kind {
        case .expense: return moneyDisplay.entryAmount(entry, directionRequested: entry.isReimbursable ? "" : "−")
        case .income, .refund: return moneyDisplay.entryAmount(entry, directionRequested: "+")
        case .transfer: return moneyDisplay.amount(entry.amountMinor)
        case .balanceAdjustment: return "调整至 \(moneyDisplay.entryAmount(entry))"
        }
    }
}

private enum PendingSplitConfirmation {
    case split(lines: [EntrySplitDraft], total: Int64, expected: LedgerEntry, preview: LedgerStore.ExpenseEditPreview)
    case single(accountID: UUID?, expected: LedgerEntry, preview: LedgerStore.ExpenseEditPreview)

    var message: String {
        switch self {
        case .split(_, _, _, let preview), .single(_, _, let preview): return preview.text
        }
    }
}

private enum DetailField {
    case receiptAmount(LedgerEntry, LedgerStore.ReimbursementSelection)
    case category(LedgerEntry), moveCategory(UUID, LedgerEntry), amount(EntryDraft), date(EntryDraft), account(String, EntryDraft), splitAccounts(expected: LedgerEntry)
    case extraAmount(Bool, expected: LedgerEntry? = nil, opening: LedgerEntry)
    case remark(EntryDraft), tags(LedgerEntry), template, images, currency, exchange(String), books(LedgerEntry)
}
@MainActor private final class OverviewEntryDetailState: ObservableObject {
    @Published var showsEditor = false
    @Published var showsRefund = false
    @Published var showsReimbursement = false
    @Published var showsAccounts = false
    @Published var showsTaxonomy = false
    @Published var taxonomyShowsTags = false
    var taxonomyBookID: UUID?
    @Published var detailError: String?
    @Published var showsDelete = false
    @Published var linkedSourceID: UUID?
    @Published var linkedInstallmentPlanID: UUID?
    @Published var showsClaimSources = false
    @Published var cancelLinked: String?
    @Published var refreshID = UUID()
    var receiptSelection: LedgerStore.ReimbursementSelection?
    @Published var field: DetailField?
    @Published var pendingSplitConfirmation: PendingSplitConfirmation?
    @Published var pendingDate = Date()
    @Published var fieldError: String?
}

struct RecordDetailDraftContinuation {
    let usesActiveBook: () -> Bool
    let didCommit: (UUID) -> Void
    let didMove: (LedgerSearchEntryIdentity) -> Void
}

struct OverviewEntryDetail: View {
    @Environment(\.ledgerInterfaceText) private var interface
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @ObservedObject var store: LedgerStore
    @StateObject private var recordPreferences = RecordPreferences()
    let entryID: UUID
    var closeAction: (() -> Void)? = nil
    var usesBackNavigation = false
    var comparisonCurrencyCode: String? = nil
    var canCommit: (() -> Bool)? = nil
    var draftContinuation: RecordDetailDraftContinuation? = nil
    @StateObject private var state = OverviewEntryDetailState()
    @Environment(\.colorScheme) private var colorScheme

    private var assetCommitUnavailableMessage: String? {
        canCommit?() == false ? "此资产会话已不可修改，请回到原账本后重试，或关闭并重新打开。" : nil
    }
    private func commitAssetChange(_ action: () -> String?) -> String? {
        if let message = assetCommitUnavailableMessage { return message }
        return action()
    }

    private var editorCanCommit: (() -> Bool)? {
        guard let draftContinuation else { return canCommit }
        return { draftContinuation.usesActiveBook() || canCommit?() != false }
    }

    private var entry: LedgerEntry? { store.entries.first { $0.id == entryID } }
    private var isPlanManagedEntry: Bool {
        guard let entry else { return false }
        return entry.installmentPlanID != nil || entry.installmentTermID != nil || entry.installmentComponent != nil || entry.isRecurringOwned
    }
    private var installmentPlanContext: (plan: LedgerInstallmentPlan, term: LedgerInstallmentTerm)? {
        guard let entry,
              let planID = entry.installmentPlanID,
              let termID = entry.installmentTermID,
              let plan = (store.currentInstallmentPlans + store.archivedInstallmentPlans).first(where: { $0.id == planID }),
              let term = plan.terms.first(where: { $0.id == termID }) else { return nil }
        return (plan, term)
    }
    private func displayedRemark(_ entry: LedgerEntry) -> String {
        let note = store.installmentDisplayNote(for: entry)
        return note.isEmpty ? "无" : note
    }

    // Only these metadata controls opt in. Economic editing and plan ownership
    // continue to use the existing allowsEditing/isPlanManagedEntry guards.
    private var allowsInstallmentMetadataEditing: Bool {
        guard let entry, entry.kind == .expense, !entry.isRecurringOwned,
              entry.installmentPlanID != nil, entry.installmentTermID != nil,
              let component = entry.installmentComponent,
              let context = store.installmentDisplayContext(for: entry), context.component == component else { return false }
        return store.canEditInstallmentOwnerMetadata(for: entry)
    }
    private var allowsInstallmentPrincipalMetadataEditing: Bool {
        allowsInstallmentMetadataEditing && entry?.installmentComponent == .principal
    }

    private func metadataDraft(for entry: LedgerEntry) -> EntryDraft {
        let draft = store.makeDraft(kind: entry.kind, editing: entry.id)
        if allowsInstallmentMetadataEditing {
            // EntryDraft otherwise supplies a default discount account when the
            // saved value is nil. Preserve all hidden inputs for the narrow
            // owner-metadata Store path rather than accepting that default.
            draft.discountAccountID = entry.discountAccountID
            draft.currencyCode = entry.currencyCode
            draft.exchangeRate = entry.exchangeRate
            draft.targetBookID = nil
            draft.imageSelection = nil
            draft.excludeFromIncomeExpense = entry.excludeFromIncomeExpense
            draft.excludeFromBudget = entry.excludeFromBudget
            draft.isReimbursable = entry.isReimbursable
            draft.tagIDs = Set(entry.tagIDs)
        }
        return draft
    }

    private var allowsEditing: Bool {
        guard let entry else { return false }
        if entry.kind == .balanceAdjustment || entry.isReimbursementAdjustment || entry.isReimbursementReceipt || isPlanManagedEntry { return false }
        return !(entry.kind == .income && entry.sourceExpenseID != nil && store.entries.contains { $0.id == entry.sourceExpenseID && $0.kind == .expense })
    }

    private var isPlainTransfer: Bool {
        guard let entry, entry.kind == .transfer, entry.relatedLoanAccountID == nil else { return false }
        if store.transferDisplayTitle(entry) == "转账" { return true }
        return store.transferDisplayTitle(entry) == "还款" && store.accounts.contains {
            $0.id == entry.toAccountID && $0.kind == .credit && $0.displayType.title == "信用卡"
        }
    }

    private func openTransferFee(_ entry: LedgerEntry) {
        let usesOriginalCurrency = entry.currencyCode == "USD" && entry.originalAmountMinor != nil && entry.foreignTransfer == nil
        state.field = .extraAmount(true, expected: usesOriginalCurrency ? entry : inlineDomesticExtraSnapshot(entry), opening: entry)
    }

    private func inlineDomesticExtraSnapshot(_ entry: LedgerEntry) -> LedgerEntry? {
        guard isPlainTransfer, entry.fromAccountID != nil, entry.currencyCode == "CNY", entry.foreignTransfer == nil else {
            return nil
        }
        return entry
    }

    private var allowsReceiptFieldEditing: Bool {
        guard let entry else { return false }
        return entry.isReimbursementReceipt && entry.currencyCode == "CNY" && entry.originalAmountMinor == nil
    }
    private func openAmount(_ entry: LedgerEntry) {
        if entry.kind == .expense, !entry.isSplitGroupMember,
           store.entries.contains(where: { $0.sourceExpenseID == entry.id || $0.isClaimIncome(for: entry.id) }) {
            state.showsEditor = true
            return
        }
        if entry.isReimbursementReceipt {
            guard let selection = store.captureReimbursementSelection(expenseIDs: entry.claimSourceIDs, completed: true) else {
                state.detailError = "请核对报销状态，或先撤销后续收款。"
                return
            }
            state.field = .receiptAmount(entry, selection)
        } else {
            state.field = !entry.isSplitGroupMember ? .amount(store.makeDraft(kind: entry.kind, editing: entryID)) : .splitAccounts(expected: entry)
        }
    }

    private func inlineDraft(_ entry: LedgerEntry) -> EntryDraft {
        state.receiptSelection = entry.isReimbursementReceipt ?
            store.captureReimbursementSelection(expenseIDs: entry.claimSourceIDs, completed: true) : nil
        return store.makeDraft(kind: entry.kind, editing: entryID)
    }

    private func saveInlineDraft(_ draft: EntryDraft) -> String? {
        if allowsReceiptFieldEditing {
            guard let selection = state.receiptSelection else { return "报销状态已变化，请刷新预览。" }
            return commitAssetChange {
                store.updateReplicaReimbursementReceipt(receiptID: entryID, amountText: draft.amountText,
                    accountID: draft.accountID, date: draft.date, note: draft.note, expectedSelection: selection)
            }
        }
        return commitAssetChange({ store.save(draft) })
    }

    @ViewBuilder var body: some View {
        if state.showsClaimSources, let receipt = entry?.groupedReimbursementReceipt(in: store.entries) {
            ReplicaSearchView(store: store, title: "报销账单", initialFilter: .reimbursementSources(of: receipt), close: { state.showsClaimSources = false }, plainBills: true, plainBillsBack: true, plainBillsBackLabel: "返回账单详情", groupedClaimSources: true)
        } else if entry?.kind == .refund {
            ReplicaRefundIncomeDetail(store: store, refundID: entryID, presentsReceipt: true, canCommit: canCommit,
                close: { if let closeAction { closeAction() } else { store.activeSheet = nil } })
        } else { content }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button { if let closeAction { closeAction() } else { store.activeSheet = nil } } label: {
                    Group {
                        if usesBackNavigation { Image(systemName: "chevron.left").font(.system(size: 18, weight: .medium)).frame(width: 28, height: 28) }
                        else { ReplicaIcon(name: "record_close", size: 28) }
                    }.frame(width: 34, height: 34).background(colorScheme == .dark ? Color(white: 0.11) : .clear, in: Circle()).overlay(Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
                }.buttonStyle(.plain).accessibilityLabel(interface["关闭账单详情"])
                Spacer()
                Text(interface["账单详情"]).font(.system(size: 13, weight: .semibold)).offset(y: -1)
                Spacer()
                Color.clear.frame(width: 34, height: 34)
            }.padding(.horizontal, 8).frame(height: 46).offset(y: 2)
            if let entry {
                let ordinaryIncome = ordinaryIncomeAppearance
                ScrollView {
                VStack(spacing: 0) {
                if let group = store.splitSummary(for: entry) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("组合付款 · \(group.members.count) 户").font(.headline)
                        Text(group.summary).monospacedDigit()
                        ForEach(group.members) { member in
                            Button(store.splitLineDescription(member)) { state.linkedSourceID = member.id }
                                .disabled(member.id == entry.id)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding()
                }
                HStack(spacing: 8) {
                    if allowsEditing || entry.isReimbursementAdjustment || entry.isReimbursementReceipt || isPlanManagedEntry {
                        detailAction(entry.isSplitGroupMember ? "编辑整组" : "编辑", icon: "record_edit", color: entry.isInstallmentInterest && !isPlanManagedEntry ? .secondary : entry.isReimbursementAdjustment || entry.relatedLoanAccountID != nil || entry.isReimbursementReceipt || isPlanManagedEntry ? .primary : .blue, inactive: entry.isReimbursementAdjustment || entry.relatedLoanAccountID != nil || entry.isReimbursementReceipt || isPlanManagedEntry, disabled: entry.isReimbursementAdjustment || entry.relatedLoanAccountID != nil || entry.isReimbursementReceipt || isPlanManagedEntry) { state.showsEditor = true }
                            .help(entry.isRecurringOwned ? "这笔账单仍关联周期计划，暂为只读。" : (isPlanManagedEntry ? "请从分期计划管理这笔关联账单。" : ""))
                    }
                    detailAction("删除", icon: "record_delete", color: isPlanManagedEntry && !entry.isInstallmentInterest ? .secondary : .red, inactive: isPlanManagedEntry, disabled: isPlanManagedEntry) { state.showsDelete = true }
                        .help(entry.isRecurringOwned ? "请先在周期管理删除计划；已入账账单会保留并解除关联。" : (isPlanManagedEntry ? "请从分期计划详情删除，以同时清除关联账单。" : ""))
                    if entry.kind == .expense && entry.relatedLoanAccountID == nil && !entry.isReimbursementAdjustment && !isPlanManagedEntry && !entry.isInstallmentInterest {
                        if entry.isReimbursable {
                            if [.partial, .completed, .closed].contains(entry.reimbursementStatus) { detailAction("取消报销", icon: "record_claim", color: Color(red: 0.43, green: 0.34, blue: 0.83)) { state.cancelLinked = "claim" } }
                            if entry.reimbursementStatus != .completed && entry.reimbursementStatus != .closed && store.remainingReimbursementMinor(for: entry.id) > 0 { detailAction("报销", icon: "record_claim", color: .blue) { state.showsReimbursement = true } }
                        }
                        if recordPreferences.values.refundsEnabled != false {
                            detailAction(store.refundedMinor(for: entry.id) > 0 ? "再次退款" : "退款", icon: "record_refund", color: .blue) {
                                recordPreferences.reloadFromStorage()
                                guard recordPreferences.values.refundsEnabled != false else { return }
                                state.showsRefund = true
                            }
                        }
                        if store.refundedMinor(for: entry.id) > 0 { detailAction("取消退款", icon: "record_refund", color: .blue) { state.cancelLinked = "refund" } }
                    }
                    if [.expense, .income, .transfer].contains(entry.kind) && entry.relatedLoanAccountID == nil && !entry.isReimbursementAdjustment && !entry.isReimbursementReceipt && !isPlanManagedEntry && !entry.isInstallmentInterest {
                        detailAction("存为模板", icon: "record_templete", color: (colorScheme == .dark ? Color(red: 1.0, green: 0.59, blue: 0.31) : Color(red: 0.72, green: 0.32, blue: 0.08)),
                            inactive: !LedgerTemplateUIPolicy.allowsSaveAsTemplate(templateShortcutsEnabled: recordPreferences.values.templateShortcutsEnabled),
                            disabled: !LedgerTemplateUIPolicy.allowsSaveAsTemplate(templateShortcutsEnabled: recordPreferences.values.templateShortcutsEnabled)) {
                                recordPreferences.reloadFromStorage()
                                guard LedgerTemplateUIPolicy.allowsSaveAsTemplate(templateShortcutsEnabled: recordPreferences.values.templateShortcutsEnabled) else { return }
                                state.field = .template
                            }
                    }
                    Spacer(minLength: 0)
                }.padding(.horizontal, 14).padding(.top, 16).padding(.bottom, 12)
                    VStack(spacing: foreignExpenseAppearance ? 11.5 : entry.relatedLoanAccountID != nil ? 11.75 : 12) {
                        VStack(spacing: 0) {
                            detailRow("类型", detailTypeLabel(entry), readonlyTrailingInset: entry.isInstallmentInterest ? 3 : nil, action: allowsEditing && !entry.isInstallmentInterest && entry.relatedLoanAccountID == nil && [.expense, .income].contains(entry.kind) ? { if [.expense, .income].contains(entry.kind) { state.field = .category(entry) } else { state.showsEditor = true } } : nil)
                            detailRow("账本", store.activeBook?.name ?? "账本", last: true, action: entry.isReimbursementAdjustment || entry.isReimbursementReceipt || isPlanManagedEntry ? nil : { state.field = .books(entry) })
                        }.padding(.bottom, foreignExpenseAppearance ? 0.5 : ordinaryIncome || entry.relatedLoanAccountID != nil ? 1 : 0).background(detailCardBackground, in: RoundedRectangle(cornerRadius: 22))
                        VStack(spacing: 0) {
                            detailRow("时间", recordPreferences.values.preciseTime ? entry.accountingDate.formatted(.dateTime.year().month(.wide).day()) + " " + LedgerClockDisplay.clock(entry.accountingDate, uses24Hours: recordPreferences.values.uses24HourTime ?? true) : entry.accountingDate.formatted(.dateTime.year().month(.wide).day()), action: allowsEditing || allowsReceiptFieldEditing ? { state.pendingDate = entry.accountingDate; state.fieldError = nil; state.field = .date(inlineDraft(entry)) } : nil)
                            amountRow(entry, action: allowsEditing || allowsReceiptFieldEditing ? { openAmount(entry) } : nil)
                            if entry.isReimbursementReceipt {
                                detailRow("沿用原凭证规则", entry.reimbursementAllocationSnapshot?.policy.ruleDescription ?? "历史顺序分配")
                            }
                            currencyRow(entry, action: allowsEditing ? { state.field = .currency } : nil)
                        if entry.kind == .transfer {
                            detailRow("转出账户", entry.fromAccountID != nil ? accountLabel(entry.fromAccountID, prefersSavingsBankName: true) : "(外部账户)", action: allowsEditing ? { state.field = .account("转出账户", store.makeDraft(kind: entry.kind, editing: entryID)) } : nil)
                            detailRow("转入账户", entry.toAccountID != nil ? accountLabel(entry.toAccountID, prefersSavingsBankName: true) : "(外部账户)", last: isPlainTransfer || entry.feeMinor == 0 || entry.originalFeeMinor != nil, action: allowsEditing ? { state.field = .account("转入账户", store.makeDraft(kind: entry.kind, editing: entryID)) } : nil)
                            if !isPlainTransfer && entry.feeMinor > 0 && entry.originalFeeMinor == nil {
                                detailRow("手续费", moneyDisplay.entryFee(entry), action: allowsEditing ? { openTransferFee(entry) } : nil)
                                detailRow("手续费账户", store.accountName(entry.feeAccountID), last: true, action: allowsEditing ? { state.field = .account("手续费账户", store.makeDraft(kind: entry.kind, editing: entryID)) } : nil)
                            }
                        } else {
                            if entry.kind == .refund {
                                if let source = store.entries.first(where: { $0.id == entry.sourceExpenseID && $0.kind == .expense }) {
                                    detailRow("原支出", "\(source.date.formatted(date: .abbreviated, time: .omitted)) · \(source.category) · \(moneyDisplay.amount(source.amountMinor))")
                                } else {
                                    detailRow("原支出", "原支出不可用")
                                }
                            }
                            if entry.kind == .expense && entry.isSplitGroupMember {
                                splitAccountRow(entry)
                            } else {
                                detailRow("账户", (entry.isInstallmentInterest || store.installmentDisplayContext(for: entry)?.component == .principal) ? installmentInterestAccountLabel(entry.accountID) : accountLabel(entry.accountID), last: true, action: allowsEditing || allowsReceiptFieldEditing ? { state.field = .account("账户", inlineDraft(entry)) } : nil)
                            }
                        }
                        }.padding(.bottom, foreignExpenseAppearance ? 1.5 : ordinaryIncome || entry.relatedLoanAccountID != nil ? 1 : 0).background(detailCardBackground, in: RoundedRectangle(cornerRadius: 22))
                        VStack(spacing: 0) {
                            detailRow("备注", displayedRemark(entry), last: entry.isReimbursementAdjustment || entry.isReimbursementReceipt || entry.isInstallmentInterest, action: allowsEditing || allowsReceiptFieldEditing || entry.isReimbursementAdjustment ? { state.field = .remark(inlineDraft(entry)) } : nil)
                            if !entry.isReimbursementAdjustment && !entry.isReimbursementReceipt && !entry.isInstallmentInterest {
                            let names = entry.tagIDs.map { id in store.tags.first { $0.id == id }?.name ?? "已删除标签" }
                            detailRow("标签", names.isEmpty ? "无" : names.map { "#" + $0 }.joined(separator: "、"), action: allowsEditing || allowsInstallmentPrincipalMetadataEditing ? { state.field = .tags(entry) } : nil)
                            imageDetailRow(store.splitMembers(of: entry).first ?? entry)
                            }
                        }.padding(.bottom, foreignExpenseAppearance ? 1 : ordinaryIncome || entry.relatedLoanAccountID != nil ? 1 : 0).background(detailCardBackground, in: RoundedRectangle(cornerRadius: 22))
                        if let context = installmentPlanContext {
                            if entry.isInstallmentInterest {
                                VStack(spacing: 0) {
                                    detailRow("分期", "第 \(context.term.sequence) 期，共 \(context.plan.terms.count) 期", last: true, action: { state.linkedInstallmentPlanID = context.plan.id })
                                }.background(detailCardBackground, in: RoundedRectangle(cornerRadius: 22))
                            } else {
                                VStack(spacing: 0) {
                                    detailRow("分期", "第 \(context.term.sequence) 期，共 \(context.plan.terms.count) 期", last: true, action: { state.linkedInstallmentPlanID = context.plan.id })
                                }.background(detailCardBackground, in: RoundedRectangle(cornerRadius: 22))
                            }
                        } else if let context = store.installmentDisplayContext(for: entry) {
                            VStack(spacing: 0) {
                                detailRow("分期", "第 \(context.sequence) 期，共 \(context.termCount) 期", last: true, readonlyTrailingInset: 3)
                            }.background(detailCardBackground, in: RoundedRectangle(cornerRadius: 22))
                        }
                        if isPlainTransfer {
                            let showsFeeAccount = entry.originalFeeMinor != nil && entry.feeAccountID != nil
                            let showsDiscountAccount = entry.originalDiscountMinor != nil && entry.discountAccountID != nil
                            VStack(spacing: 0) {
                                detailRow("手续费", entry.feeMinor == 0 ? "无" : moneyDisplay.entryFee(entry), action: allowsEditing ? { openTransferFee(entry) } : nil)
                                if showsFeeAccount {
                                    detailRow("手续费账户", accountLabel(entry.feeAccountID, prefersSavingsBankName: true))
                                }
                                detailRow("优惠", entry.discountMinor == 0 ? "无" : moneyDisplay.entryDiscount(entry), last: !showsDiscountAccount, action: allowsEditing ? { state.field = .extraAmount(false, expected: inlineDomesticExtraSnapshot(entry), opening: entry) } : nil)
                                if showsDiscountAccount {
                                    detailRow("优惠账户", accountLabel(entry.discountAccountID, prefersSavingsBankName: true), last: true)
                                }
                            }.background(detailCardBackground, in: RoundedRectangle(cornerRadius: 22))
                        }
                        if !isPlainTransfer && (entry.originalFeeMinor != nil || entry.foreignTransfer?.destinationCurrencyCode == "CNY") {
                            let showsFeeAccount = entry.originalFeeMinor != nil && entry.feeAccountID != nil
                            VStack(spacing: 0) {
                                detailRow("手续费", entry.feeMinor == 0 ? "无" : moneyDisplay.entryFee(entry), last: !showsFeeAccount, action: allowsEditing ? { openTransferFee(entry) } : nil)
                                if showsFeeAccount {
                                    detailRow("手续费账户", accountLabel(entry.feeAccountID, prefersSavingsBankName: true), last: true)
                                }
                            }.background(detailCardBackground, in: RoundedRectangle(cornerRadius: 22))
                        }
                        if !entry.isInstallmentInterest && !isPlainTransfer && !ordinaryIncome && entry.foreignTransfer?.destinationCurrencyCode != "CNY" && !entry.isReimbursementReceipt && !(entry.isReimbursementAdjustment && entry.groupedReimbursementReceipt(in: store.entries) != nil) {
                        VStack(spacing: 0) {
                            if entry.kind == .expense && entry.isSplitGroupMember {
                                splitAccountRow(entry, discountOnly: true)
                            } else {
                            detailRow("优惠", entry.discountMinor > 0 ? moneyDisplay.entryDiscount(entry) : "无", last: entry.discountMinor == 0, action: allowsEditing && (entry.kind == .expense || entry.kind == .transfer) ? { state.field = .extraAmount(false, opening: entry) } : nil)
                            if entry.discountMinor > 0 && (entry.kind != .expense || entry.discountAccountID != entry.accountID) { detailRow("优惠账户", accountLabel(entry.discountAccountID), last: true, action: allowsEditing ? { state.field = .account("优惠账户", store.makeDraft(kind: entry.kind, editing: entryID)) } : nil) }
                            }
                        }.padding(.bottom, foreignExpenseAppearance ? 0.5 : ordinaryIncome ? 1 : 0).background(detailCardBackground, in: RoundedRectangle(cornerRadius: 22))
                        }
                        if let receipt = entry.groupedReimbursementReceipt(in: store.entries) {
                            if entry.isReimbursementAdjustment {
                                VStack(spacing: 0) {
                                    detailStatisticsToggle("不计收支", budget: false)
                                    if entry.kind == .expense {
                                        Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.5).padding(.leading, 15)
                                        detailStatisticsToggle("不计预算", budget: true)
                                    }
                                }.background(detailCardBackground, in: RoundedRectangle(cornerRadius: 22))
                            }
                            detailRow("显示批量报销账单", "共\(receipt.claimSourceIDs.count)笔", last: true, action: { state.showsClaimSources = true })
                                .background(detailCardBackground, in: RoundedRectangle(cornerRadius: 22))
                        } else if entry.isSingleSourceReimbursementReceipt {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("原始账单").font(.system(size: 12, weight: .semibold)).padding(.leading, 7).padding(.top, 2.5)
                                ForEach(store.entries.filter { entry.claimSourceIDs.contains($0.id) }) { source in
                                    VStack(spacing: 0) {
                                        detailRow("类型", "（已报销）" + categoryDisplayName(source))
                                        detailRow("金额", moneyDisplay.amount(source.amountMinor))
                                        detailRow("账户", accountLabel(source.accountID))
                                        detailRow("时间", source.date.formatted(.dateTime.year().month(.wide).day()))
                                        detailRow("备注", source.note.isEmpty ? "无" : source.note)
                                        detailRow("图片", source.attachmentPaths.isEmpty ? "无" : "\(source.attachmentPaths.count)张", last: true)
                                    }.background(detailCardBackground, in: RoundedRectangle(cornerRadius: 22)).contentShape(Rectangle()).onTapGesture { state.linkedSourceID = source.id }.accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityAction { state.linkedSourceID = source.id }
                                }
                            }
                        } else if isPlanManagedEntry {
                            if allowsInstallmentPrincipalMetadataEditing {
                                installmentReimbursementToggle
                            }
                            if !allowsInstallmentPrincipalMetadataEditing || !entry.isReimbursable {
                                VStack(spacing: 0) {
                                    detailStatisticsToggle("不计收支", budget: false, disabled: !allowsInstallmentMetadataEditing)
                                    Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.5).padding(.leading, 15)
                                    detailStatisticsToggle("不计预算", budget: true, disabled: !allowsInstallmentMetadataEditing)
                                }.background(detailCardBackground, in: RoundedRectangle(cornerRadius: 22))
                            }
                        } else if entry.isInstallmentInterest {
                            VStack(spacing: 0) {
                                detailStatisticsToggle("不计收支", budget: false)
                                Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.5).padding(.leading, 15)
                                detailStatisticsToggle("不计预算", budget: true)
                            }.background(detailCardBackground, in: RoundedRectangle(cornerRadius: 22))
                        } else if ordinaryIncome || entry.relatedLoanAccountID != nil {
                            detailStatisticsToggle("不计收支", budget: false).padding(.bottom, ordinaryIncome ? 1 : 0).background(detailCardBackground, in: RoundedRectangle(cornerRadius: 22)).offset(y: ordinaryIncome ? -1 : 0)
                        } else if entry.isReimbursementAdjustment {
                            VStack(spacing: 0) {
                                detailStatisticsToggle("不计收支", budget: false)
                                if entry.kind == .expense {
                                    Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.5).padding(.leading, 15)
                                    detailStatisticsToggle("不计预算", budget: true)
                                }
                            }.padding(.bottom, ordinaryIncome ? 1 : 0).background(detailCardBackground, in: RoundedRectangle(cornerRadius: 22))
                            if let receipt = store.entries.first(where: { $0.id == entry.reimbursementAdjustmentReceiptID }) {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text("原始账单").font(.system(size: 12, weight: .semibold)).padding(.leading, 7).padding(.top, 2.5)
                                    ForEach(store.entries.filter { receipt.claimSourceIDs.contains($0.id) }) { source in
                                        VStack(spacing: 0) {
                                            detailRow("类型", "（已报销）" + categoryDisplayName(source))
                                            detailRow("金额", moneyDisplay.amount(source.amountMinor), last: true)
                                        }.padding(.bottom, ordinaryIncome ? 1 : 0).background(detailCardBackground, in: RoundedRectangle(cornerRadius: 22)).contentShape(Rectangle()).onTapGesture { state.linkedSourceID = source.id }.accessibilityAction { state.linkedSourceID = source.id }
                                    }
                                }
                            }
                        } else if entry.kind == .expense && !isPlanManagedEntry && ![ReimbursementStatus.completed, .closed].contains(entry.reimbursementStatus) {
                            VStack(spacing: 0) {
                                Toggle("是否报销", isOn: Binding(get: { self.entry?.isReimbursable ?? false }, set: { enabled in
                                    let draft = store.makeDraft(kind: .expense, editing: entryID)
                                    draft.isReimbursable = enabled
                                    if let error = commitAssetChange({ store.save(draft) }) { state.detailError = error }
                                    else { state.refreshID = UUID() }
                                })).toggleStyle(.switch).controlSize(.small).font(.system(size: 13)).padding(.horizontal, 15).frame(height: 42)
                            }.padding(.bottom, ordinaryIncome ? 1 : 0).background(detailCardBackground, in: RoundedRectangle(cornerRadius: 22))
                        }
                        if entry.isReimbursable && !isPlanManagedEntry {
                            let receipts = store.entries.filter { $0.isClaimIncome(for: entry.id) }.sorted { $0.date > $1.date }
                            if !receipts.isEmpty {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(receipts.count == 1 && receipts[0].isGroupedReimbursementReceipt ? "批量报销" : "报销详情").font(.system(size: 12, weight: .semibold)).padding(.leading, 5).padding(.top, 2.5)
                                    ForEach(receipts) { receipt in
                                        VStack(spacing: 0) {
                                            detailRow("报销金额", moneyDisplay.amount(receipt.isGroupedReimbursementReceipt ? receipt.amountMinor : receipt.claimAmount(for: entry.id)))
                                            detailRow("报销账户", accountLabel(receipt.accountID))
                                            detailRow("报销时间", receipt.date.formatted(.dateTime.year().month(.wide).day()))
                                            detailRow("报销备注", receipt.note.isEmpty ? "无" : receipt.note, last: true)
                                        }.padding(.bottom, ordinaryIncome ? 1 : 0).background(detailCardBackground, in: RoundedRectangle(cornerRadius: 22))
                                    }
                                }
                            }
                        }
                    }.padding(.top, foreignExpenseAppearance ? 0.5 : 0).padding(.horizontal, ordinaryIncome ? 14 : entry.isReimbursementAdjustment || entry.relatedLoanAccountID != nil ? 12 : 15).padding(.bottom, 16).id(state.refreshID)
                }
                }
            } else {
                Text("找不到这笔流水。").foregroundStyle(.secondary)
                Spacer()
            }
        }
        .frame(width: 616, height: 616)
        .background(colorScheme == .dark ? Color(white: 0.067) : Color(white: 0.957))
        .background {
            ReplicaModalEscapeGuard(active: state.field == nil && !state.showsEditor && !state.showsRefund && !state.showsReimbursement && !state.showsAccounts && !state.showsTaxonomy && !state.showsDelete && state.detailError == nil) {
                if let closeAction { closeAction() } else { store.activeSheet = nil }
            }
        }
        .allowsHitTesting(state.field == nil).accessibilityHidden(state.field != nil)
        .overlay {
            if let field = state.field, let entry {
                ZStack {
                    Color.black.opacity(0.32)
                    switch field {
                    case .category(let opening):
                        ReplicaCategoryPanel(store: store, kind: opening.kind, selectedID: opening.categoryID, selectedName: opening.category, close: { state.field = nil }, manage: { state.taxonomyShowsTags = false; state.showsTaxonomy = true }, confirm: { selected in
                            guard store.activeBookID == opening.bookID,
                                  store.entries.filter({ $0.id == opening.id && $0.bookID == opening.bookID }) == [opening] else {
                                return "原账单已修改或删除，请重新打开账单后编辑。"
                            }
                            if opening.categoryID == selected.id || (opening.categoryID == nil && opening.category == selected.name) { state.field = nil; return nil }
                            let draft = store.makeDraft(kind: opening.kind, editing: entryID)
                            draft.selectCategory(selected)
                            if let error = commitAssetChange({ store.save(draft) }) { return error }
                            state.field = nil; state.refreshID = UUID(); return nil
                        })
                    case .receiptAmount(let original, let selection):
                        ClaimAllocationPanel(store: store, selection: selection, receipt: original,
                            initial: Money.inputString(original.amountMinor), accountID: original.accountID,
                            close: { state.field = nil }) { amount in
                                let error = commitAssetChange {
                                    store.updateReplicaReimbursementReceipt(receiptID: original.id, amountText: amount,
                                        accountID: original.accountID, date: original.date, note: original.note, expectedSelection: selection)
                                }
                                if error == nil { state.field = nil; state.refreshID = UUID() }
                                return error
                            }
                    case .amount(let draft):
                        ReplicaAmountPanel(title: "金额", initialText: draft.amountText, initialAccountID: nil, accounts: [], accountTitle: "", accent: Color(red: 1, green: 0.70, blue: 0.08), heading: "请输入金额", requiresAccount: false, currencyCode: entry.currencyCode, close: { state.field = nil }, confirm: { value, _ in
                            guard let expected = draft.editedEntrySnapshot,
                                  store.activeBookID == expected.bookID,
                                  store.entries.filter({ $0.id == expected.id && $0.bookID == expected.bookID }) == [expected] else {
                                return "原账单已修改或删除，请重新打开账单后编辑。"
                            }
                            if value != draft.amountText { draft.setUserAmountText(value) }
                            if let error = saveInlineDraft(draft) { return error }
                            state.field = nil; state.refreshID = UUID(); return nil
                        })
                    case .date(let draft):
                        VStack(spacing: 4) {
                            ReplicaRecordDatePanel(style: LedgerRecordDateStyle.resolved(recordPreferences.values.recordTimeSelectionStyle), showsTime: recordPreferences.values.preciseTime, uses24Hours: recordPreferences.values.uses24HourTime ?? true, date: $state.pendingDate, close: { state.field = nil }, confirm: {
                                guard let expected = draft.editedEntrySnapshot,
                                      store.activeBookID == expected.bookID,
                                      store.entries.filter({ $0.id == expected.id && $0.bookID == expected.bookID }) == [expected] else {
                                    state.fieldError = "原账单已修改或删除，请重新打开账单后编辑。"
                                    return
                                }
                                draft.date = state.pendingDate
                                if let error = saveInlineDraft(draft) { state.fieldError = error }
                                else { state.field = nil; state.refreshID = UUID() }
                            })
                            if let error = state.fieldError { Text(error).font(.caption).foregroundStyle(.red).padding(8).background(detailCardBackground, in: RoundedRectangle(cornerRadius: 8)) }
                        }
                    case .splitAccounts(let expected):
                        ReplicaSplitAccountsPanel(store: store, lines: store.makeDraft(kind: .expense, editing: expected.id).splitLines,
                            close: { state.field = nil }, add: { state.showsAccounts = true }, confirm: { lines, total in
                                if let message = assetCommitUnavailableMessage { return message }
                                if let preview = store.splitPaymentEditPreview(lines, total: total, confirming: expected) {
                                    state.pendingSplitConfirmation = .split(lines: lines, total: total, expected: expected, preview: preview)
                                    return nil
                                }
                                if let error = commitAssetChange({ store.updateSplitPayment(lines, total: total, confirming: expected) }) {
                                    return error
                                }
                                state.field = nil; state.refreshID = UUID(); return nil
                            }, selectSingle: { id in
                                if let message = assetCommitUnavailableMessage { return message }
                                if let preview = store.switchSplitPaymentToSingleAccountPreview(id, confirming: expected) {
                                    state.pendingSplitConfirmation = .single(accountID: id, expected: expected, preview: preview)
                                    return nil
                                }
                                if let error = commitAssetChange({ store.switchSplitPaymentToSingleAccount(id, confirming: expected) }) {
                                    return error
                                }
                                state.field = nil; state.refreshID = UUID(); return nil
                            })
                    case .account(let target, let draft):
                        ReplicaAccountPanel(store: store, selectedID: accountID(for: target, entry: entry), close: { state.field = nil }, add: { state.showsAccounts = true }, select: { id in
                            guard let expected = draft.editedEntrySnapshot,
                                  store.activeBookID == expected.bookID,
                                  store.entries.filter({ $0.id == expected.id && $0.bookID == expected.bookID }) == [expected] else {
                                return "原账单已修改或删除，请重新打开账单后编辑。"
                            }
                            switch target {
                            case "转出账户": draft.fromAccountID = id
                            case "转入账户": draft.toAccountID = id
                            case "手续费账户": draft.feeAccountID = id
                            case "优惠账户": draft.discountAccountID = id
                            default: store.selectRecordAccount(id, draft: draft)
                            }
                            if let error = saveInlineDraft(draft) { return error }
                            state.field = nil; state.refreshID = UUID(); return nil
                        })
                    case .extraAmount(let isFee, let expected, let opening):
                        let inlineTransfer = isPlainTransfer && entry.fromAccountID != nil
                        let feeEntry = expected ?? opening
                        let nominalAmount = isFee
                            ? feeEntry.originalFeeMinor ?? feeEntry.feeMinor
                            : opening.originalDiscountMinor ?? opening.discountMinor
                        ReplicaAmountPanel(
                            title: isFee ? "手续费" : "优惠",
                            initialText: Money.inputString(nominalAmount),
                            initialAccountID: isFee ? (feeEntry.feeAccountID ?? expected?.fromAccountID)
                                : (opening.discountAccountID ?? opening.accountID ?? opening.fromAccountID),
                            accounts: expected == nil ? store.selectableAccounts(for: isFee ? entry.feeAccountID : entry.discountAccountID) : [],
                            accountTitle: isFee ? "手续费账户" : "优惠入账账户",
                            accent: Color(red: 1, green: 0.70, blue: 0.08),
                            heading: inlineTransfer ? "填写金额" : nil,
                            placeholder: inlineTransfer ? "请输入金额" : nil,
                            requiresAccount: expected == nil && !inlineTransfer,
                            currencyCode: expected?.currencyCode ?? "CNY",
                            usesTransferExtraKeypad: inlineTransfer && (expected ?? entry).currencyCode == "CNY",
                            close: { state.field = nil },
                            confirm: { value, account in
                                guard store.activeBookID == opening.bookID,
                                      store.entries.filter({ $0.id == opening.id && $0.bookID == opening.bookID }) == [opening] else {
                                    return "原账单已修改或删除，请重新打开账单后编辑。"
                                }
                                if let expected {
                                    let error = commitAssetChange {
                                        if expected.currencyCode == "USD" {
                                            return store.setForeignTransferFee(value, confirming: expected)
                                        }
                                        return store.setDomesticTransferExtra(value, confirming: expected, isFee: isFee)
                                    }
                                    if let error { return error }
                                } else {
                                    let draft = store.makeDraft(kind: entry.kind, editing: entryID)
                                    let error = inlineTransfer
                                        ? draft.applyInlineTransferExtraAmount(value, isFee: isFee)
                                        : draft.applyExtraAmount(value, accountID: account, isFee: isFee)
                                    if let error { return error }
                                    if let error = commitAssetChange({ store.save(draft) }) { return error }
                                }
                                state.field = nil
                                state.refreshID = UUID()
                                return nil
                            }
                        )
                    case .remark(let draft):
                        ReplicaRemarkPanel(text: draft.note, close: { state.field = nil }, confirm: { value in
                            guard let expected = draft.editedEntrySnapshot,
                                  store.activeBookID == expected.bookID,
                                  store.entries.filter({ $0.id == expected.id && $0.bookID == expected.bookID }) == [expected] else {
                                return "原账单已修改或删除，请重新打开账单后编辑。"
                            }
                            draft.note = value
                            if let error = saveInlineDraft(draft) { return error }
                            state.field = nil; state.refreshID = UUID(); return nil
                        })
                    case .tags(let opening):
                        ReplicaTagPanel(store: store, selectedIDs: Set(opening.tagIDs), allowsTagCreation: !isPlanManagedEntry, allowsTagManagement: !isPlanManagedEntry, close: { state.field = nil }, manage: { state.taxonomyShowsTags = true; state.showsTaxonomy = true }, confirm: { selected in
                            guard store.activeBookID == opening.bookID,
                                  store.entries.filter({ $0.id == opening.id && $0.bookID == opening.bookID }) == [opening] else {
                                return "原账单已修改或删除，请重新打开账单后编辑。"
                            }
                            let draft = metadataDraft(for: opening)
                            draft.tagIDs = selected
                            if let error = commitAssetChange({ store.save(draft) }) { return error }
                            state.field = nil; state.refreshID = UUID(); return nil
                        })
                    case .books(let opening):
                        ReplicaBookPanel(books: store.books, close: { state.field = nil }, select: { id in
                            guard store.activeBookID == opening.bookID,
                                  store.entries.filter({ $0.id == opening.id && $0.bookID == opening.bookID }) == [opening] else {
                                return "原账单已修改或删除，请重新打开账单后编辑。"
                            }
                            if id == opening.bookID { state.field = nil }
                            else { state.field = .moveCategory(id, opening) }
                            return nil
                        })
                    case .moveCategory(let bookID, let opening):
                        ReplicaCategoryPanel(store: store, kind: opening.kind, selectedID: nil, selectedName: "", bookID: bookID, close: { state.field = .books(opening) }, manage: {
                            guard store.books.contains(where: { $0.id == bookID && !$0.isArchived }) else {
                                state.detailError = "无法打开目标账本分类。"
                                return
                            }
                            state.taxonomyBookID = bookID
                            state.taxonomyShowsTags = false
                            state.showsTaxonomy = true
                        }, confirm: { selected in
                            guard store.activeBookID == opening.bookID,
                                  store.entries.filter({ $0.id == opening.id && $0.bookID == opening.bookID }) == [opening] else {
                                return "原账单已修改或删除，请重新打开账单后编辑。"
                            }
                            if let error = commitAssetChange({ store.moveEntry(entryID, to: bookID, categoryID: selected.id) }) { return error }
                            draftContinuation?.didMove(LedgerSearchEntryIdentity(bookID: bookID, entryID: entryID))
                            state.field = nil; state.refreshID = UUID(); return nil
                        })
                    case .currency:
                        ReplicaCurrencyPanel(selectedCode: entry.currencyCode, showsSelection: false, rate: { code in let rate = store.cachedCurrencyRate(code); return rate.isEmpty ? "—" : rate }, close: { state.field = nil }, select: { code in
                            if code == "CNY" {
                                let draft = store.makeDraft(kind: entry.kind, editing: entryID)
                                draft.currencyCode = "CNY"; draft.exchangeRate = nil
                                if entry.currencyCode == "CNY" { state.field = nil }
                                else if let error = commitAssetChange({ store.save(draft) }) { state.detailError = error }
                                else { state.field = nil; state.refreshID = UUID() }
                            } else { state.field = .exchange(code) }
                        })
                    case .exchange(let code):
                        ReplicaExchangePanel(code: code, amount: Money.inputString(entry.originalAmountMinor ?? entry.amountMinor), rate: code == entry.currencyCode ? (entry.exchangeRate ?? store.cachedCurrencyRate(code)) : store.cachedCurrencyRate(code), close: { state.field = nil }, confirm: { amount, rate in
                            let draft = store.makeDraft(kind: entry.kind, editing: entryID)
                            draft.amountText = amount; draft.currencyCode = code; draft.exchangeRate = rate
                            if let error = commitAssetChange({ store.save(draft) }) { return error }
                            state.field = nil; state.refreshID = UUID(); return nil
                        })
                    case .images:
                        ReplicaImagePanel(store: store, images: (store.splitMembers(of: entry).first ?? entry).attachmentPaths.map(LedgerImageSelection.existing), close: { state.field = nil }, confirm: { selection in
                            if let error = commitAssetChange({ store.replaceImages(for: entryID, with: selection) }) { return error }
                            state.field = nil; state.refreshID = UUID(); return nil
                        })
                    case .template:
                        ReplicaTemplateNamePanel(close: { state.field = nil }, confirm: { name in
                            if let error = commitAssetChange({ store.saveRecordTemplate(entryID: entryID, name: name) }) { return error }
                            state.field = nil; return nil
                        })
                    }
                }
            }
        }
        .alert("原账单已退款或报销，是否继续修改？", isPresented: Binding(get: { state.pendingSplitConfirmation != nil }, set: { if !$0 { state.pendingSplitConfirmation = nil } })) {
            Button("取消", role: .cancel) { state.pendingSplitConfirmation = nil }
            Button("确认修改") {
                guard let confirmation = state.pendingSplitConfirmation else { return }
                state.pendingSplitConfirmation = nil
                let error: String? = switch confirmation {
                case .split(let lines, let total, let expected, let preview):
                    commitAssetChange { store.updateSplitPayment(lines, total: total, confirming: expected, preview: preview) }
                case .single(let accountID, let expected, let preview):
                    commitAssetChange { store.switchSplitPaymentToSingleAccount(accountID, confirming: expected, preview: preview) }
                }
                if let error { state.detailError = error }
                else { state.field = nil; state.refreshID = UUID() }
            }
        } message: {
            Text(state.pendingSplitConfirmation?.message ?? "")
        }
        .confirmationDialog("是否确定删除该条数据", isPresented: $state.showsDelete, titleVisibility: .visible) {
            if let entry, entry.isSplitGroupMember {
                Button("仅删此笔", role: .destructive) { deletePayment(entry, entireGroup: false) }
                Button("删除整组", role: .destructive) { deletePayment(entry, entireGroup: true) }
            } else {
            Button("确定删除", role: .destructive) { if let error = assetCommitUnavailableMessage { state.detailError = error; return }; store.pendingDeleteID = entryID; store.deletePendingEntry(); if let closeAction { closeAction() } else { store.activeSheet = nil } }
            }
            Button("取消", role: .cancel) { }
        } message: {
            let refunds = store.entries.filter { $0.kind == .refund && $0.sourceExpenseID == entryID }.count
            if let entry, let group = store.splitSummary(for: entry) {
                Text(group.summary + "。有退报凭证的子单须先撤销凭证。")
            } else if entry?.isReimbursementAdjustment == true || entry?.isReimbursementReceipt == true { Text("删除这条记录，原始账单的报销状态会变为待报销。") }
            else if refunds > 0 { Text("删除原支出时会同时删除 \(refunds) 笔关联退款，并重新计算账户余额和收支统计。") }
            else if entry?.kind == .transfer { Text("删除这条记录，与其关联的手续费和优惠也会被删除。") }
        }
        .sheet(isPresented: Binding(get: { state.linkedSourceID != nil }, set: { if !$0 { state.linkedSourceID = nil } })) {
            if let id = state.linkedSourceID { OverviewEntryDetail(store: store, entryID: id, closeAction: { state.linkedSourceID = nil }, canCommit: canCommit).frame(width: 616, height: 616) }
        }
        .sheet(isPresented: Binding(get: { state.linkedInstallmentPlanID != nil }, set: { if !$0 { state.linkedInstallmentPlanID = nil } })) {
            if let planID = state.linkedInstallmentPlanID {
                LedgerInstallmentSheet(store: store, close: { state.linkedInstallmentPlanID = nil }, initialPlanID: planID)
                    .frame(width: 616, height: 616)
            }
        }
        .sheet(isPresented: $state.showsEditor, onDismiss: {
            if draftContinuation?.usesActiveBook() == true { closeAction?() }
            else { state.refreshID = UUID() }
        }) {
            EntryEditorView(store: store, entryID: entryID, defaultAccountID: nil, canCommit: editorCanCommit,
                            onCrossBookRepeat: draftContinuation?.didCommit, onCrossBookSave: draftContinuation?.didMove)
                .frame(minWidth: 616, minHeight: 616)
        }
        .sheet(isPresented: $state.showsRefund, onDismiss: { state.refreshID = UUID() }) {
            EntryEditorView(store: store, entryID: nil, defaultAccountID: entry?.accountID, refundSourceID: entryID, canCommit: canCommit)
                .frame(minWidth: 616, minHeight: 616)
        }
        .sheet(isPresented: $state.showsReimbursement, onDismiss: { state.refreshID = UUID() }) {
            ReimbursementEditorView(store: store, expenseID: entryID, canCommit: canCommit).frame(width: 616, height: 616)
        }
        .sheet(isPresented: $state.showsAccounts) { AccountsView(store: store).frame(width: 616, height: 616) }
        .sheet(isPresented: $state.showsTaxonomy, onDismiss: { state.taxonomyBookID = nil }) {
            CategoryTagManagerView(store: store, showTags: state.taxonomyShowsTags, bookID: state.taxonomyBookID)
        }
        .alert(state.cancelLinked == "claim" ? "确定取消报销吗？" : state.cancelLinked == "refund" ? "确定取消退款吗？" : "无法修改账单", isPresented: Binding(get: { state.detailError != nil || state.cancelLinked != nil }, set: { if !$0 { state.detailError = nil;state.cancelLinked = nil } })) {
            if state.cancelLinked != nil {
                Button("确定") {
                    let linked = state.cancelLinked;state.cancelLinked = nil
                    state.detailError = commitAssetChange({ linked == "claim" ? store.cancelReplicaReimbursement(expenseIDs: [entryID]) : store.cancelReplicaRefunds(expenseID: entryID) })
                    state.refreshID = UUID()
                }
                Button("取消", role: .cancel) { state.cancelLinked = nil }
            } else { Button("好") { state.detailError = nil } }
        } message: { Text(state.cancelLinked == "claim" ? "该批次报销相关账单将会同时取消报销" : state.detailError ?? "") }
        .onAppear { recordPreferences.reloadFromStorage() }
        .onReceive(NotificationCenter.default.publisher(for: .ledgerLocalPreferenceStorageChanged).receive(on: RunLoop.main)) { notification in
            guard let source = notification.object as? any LedgerPreferenceStorage,
                  (source as AnyObject) === (LedgerPreferenceContext.active as AnyObject) else { return }
            recordPreferences.reloadFromStorage()
        }
    }
    private var installmentReimbursementToggle: some View {
        Toggle("是否报销", isOn: Binding(
            get: { self.entry?.isReimbursable ?? false },
            set: { enabled in
                guard let current = self.entry, allowsInstallmentPrincipalMetadataEditing else { return }
                let draft = metadataDraft(for: current)
                draft.isReimbursable = enabled
                if let error = commitAssetChange({ store.save(draft) }) { state.detailError = error }
                else { state.refreshID = UUID() }
            }
        ))
        .toggleStyle(.switch).controlSize(.small).font(.system(size: 13))
        .padding(.horizontal, 15).frame(height: 42)
        .background(detailCardBackground, in: RoundedRectangle(cornerRadius: 22))
    }

    private func detailStatisticsToggle(_ title: String, budget: Bool, disabled: Bool = false) -> some View {
        HStack {
            Text(interface[title]).font(.system(size: 14));Spacer()
            Toggle(title, isOn: Binding(get: { budget ? self.entry?.excludeFromBudget ?? false : self.entry?.excludeFromIncomeExpense ?? false }, set: { excluded in
                guard let entry = self.entry else { return }
                let draft = metadataDraft(for: entry)
                if budget { draft.excludeFromBudget = excluded } else { draft.excludeFromIncomeExpense = excluded }
                if let error = commitAssetChange({ store.save(draft) }) { state.detailError = error } else { state.refreshID = UUID() }
            })).labelsHidden().toggleStyle(.switch).controlSize(.small).scaleEffect(x: 1.12, y: 1.06, anchor: .trailing).accessibilityLabel(interface[title]).disabled(disabled)
        }.padding(.leading, ordinaryIncomeAppearance ? 14 : 15).padding(.trailing, ordinaryIncomeAppearance ? 7 : 10).frame(maxWidth: .infinity).frame(height: 42)
    }
    private func amountRow(_ entry: LedgerEntry, action: (() -> Void)?) -> some View {
        multilineDetailRow("金额", amountDescription(entry), action: action)
    }
    private func currencyRow(_ entry: LedgerEntry, action: (() -> Void)?) -> some View {
        let name = LedgerCurrency.name(entry.currencyCode) + " (" + entry.currencyCode + ")"
        let conversion = detailConversion(entry)
        let rate = conversion.map { "\n1\(entry.currencyCode) = \($0.rate)\($0.currencyCode)" } ?? ""
        return multilineDetailRow("货币", name + rate, action: action)
    }
    private func detailConversion(_ entry: LedgerEntry) -> LedgerDisplayConversion? {
        LedgerCurrency.displayConversion(entry, to: comparisonCurrencyCode ?? store.activeBook?.currencyCode ?? "CNY")
    }
    @ViewBuilder private func multilineDetailRow(_ title: String, _ description: String, action: (() -> Void)?) -> some View {
        let parts = description.components(separatedBy: "\n")
        if parts.count == 1 { detailRow(title, description, action: action) }
        else {
            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    Text(interface[title]).font(.system(size: 14));Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 3) { Text(parts[0]).font(.system(size: 13));Text(parts[1]).font(.system(size: 9)) }.foregroundStyle(Color.primary.opacity(0.5)).padding(.trailing, foreignExpenseAppearance && action != nil ? 1.5 : 0)
                    if action != nil { Image(systemName: "chevron.right").font(.system(size: ordinaryIncomeAppearance || foreignExpenseAppearance ? 11 : 10, weight: .semibold)).foregroundStyle(Color.primary.opacity(colorScheme == .dark ? 0.35 : 0.14)) }
                }.padding(.leading, ordinaryIncomeAppearance ? 14 : 16).padding(.trailing, ordinaryIncomeAppearance ? 9 : 12).frame(height: 41).contentShape(Rectangle()).onTapGesture { action?() }.accessibilityElement(children: .ignore).accessibilityLabel(interface[title]).accessibilityValue(description).accessibilityAddTraits(action == nil ? [] : .isButton)
                Rectangle().fill(detailDividerColor).frame(height: 1).padding(.leading, 15)
            }
        }
    }
    private func amountDescription(_ entry: LedgerEntry) -> String {
        let original = moneyDisplay.entryAmount(entry)
        let approximation = detailConversion(entry).map { "≈ " + moneyDisplay.currency($0.amountMinor, code: $0.currencyCode) } ?? ""
        guard entry.kind == .expense else { return original + (approximation.isEmpty ? "" : "\n" + approximation) }
        var related: [String] = []
        if entry.discountMinor > 0 {
            related.append("优惠 " + moneyDisplay.entryDiscount(entry))
            let paid = entry.originalDiscountMinor.flatMap { discount in entry.originalAmountMinor.map { moneyDisplay.currency($0 - discount, code: entry.currencyCode) } } ?? moneyDisplay.amount(entry.expensePaidMinor)
            related.append("实付 " + paid)
        }
        let receipts = store.entries.filter { $0.isClaimIncome(for: entry.id) }
            .reduce(Decimal(0)) { $0 + Decimal($1.claimAmount(for: entry.id)) }
        let refunded = store.exactRefundedMinor(for: entry.id)
        if refunded > 0 {
            related.append("退款 " + moneyDisplay.aggregateAmount(refunded))
            related.append("净额 " + moneyDisplay.amount(store.remainingRefundMinor(for: entry.id)))
            let excess = LedgerRefundIncome.portions(for: entry, in: store.entries, includesExcluded: true)
                .reduce(Decimal(0)) { $0 + Decimal($1.amount) }
            if excess > 0 { related.append("超退收入 " + moneyDisplay.aggregateAmount(excess)) }
        }
        if receipts > 0 { related.append("报销入账 " + moneyDisplay.aggregateAmount(receipts)) }
        let relatedText = related.isEmpty ? "" : "(" + related.joined(separator: ", ") + ")"
        let subtitle = [approximation, relatedText].filter { !$0.isEmpty }.joined(separator: " ")
        return original + (subtitle.isEmpty ? "" : "\n" + subtitle)
    }
    private func categoryDisplayName(_ entry: LedgerEntry) -> String {
        let categories = store.searchDocument.categories
        guard let category = categories.first(where: { $0.id == entry.categoryID }),
              let parentID = category.parentID,
              let parent = categories.first(where: { $0.id == parentID }) else { return entry.category }
        return parent.name + "-" + category.name
    }
    private func detailTypeLabel(_ entry: LedgerEntry) -> String {
        if entry.isInstallmentInterest { return "分期利息" }
        if entry.isGroupedReimbursementReceipt { return "批量报销" }
        if entry.isSingleSourceReimbursementReceipt {
            return "报销入账-" + (store.entries.first { entry.claimSourceIDs.contains($0.id) }.map(categoryDisplayName) ?? "原支出")
        }
        if entry.isReimbursementAdjustment { return reimbursementAdjustmentType(entry) }
        if entry.kind == .transfer { return store.transferDisplayTitle(entry) }
        return "（" + (entry.isReimbursable ? ([ReimbursementStatus.completed, .closed].contains(entry.reimbursementStatus) ? "已报销" : "待报销") : entry.kind.title) + "）" + categoryDisplayName(entry)
    }
    private var foreignExpenseAppearance: Bool {
        guard let entry else { return false }
        return entry.kind == .expense && entry.originalAmountMinor != nil && entry.currencyCode != "CNY"
            && entry.relatedLoanAccountID == nil && !entry.isReimbursable && !entry.isReimbursementAdjustment
            && !entry.isSplitGroupMember && entry.discountMinor == 0 && store.refundedMinor(for: entry.id) == 0
    }
    private var ordinaryIncomeAppearance: Bool {
        guard let entry else { return false }
        return entry.kind == .income && entry.sourceExpenseID == nil && entry.relatedLoanAccountID == nil && !entry.isReimbursementAdjustment && entry.reimbursementBatchID == nil && entry.reimbursementAllocations == nil
    }
    private var detailCardBackground: Color { colorScheme == .dark ? Color(white: 0.11) : Color(nsColor: .textBackgroundColor) }
    private var detailDividerColor: Color {
        let white: Double
        if colorScheme == .dark {
            white = ordinaryIncomeAppearance ? 0.16 : 0.19
        } else {
            white = foreignExpenseAppearance ? 0.94 : 0.88
        }
        return Color(.sRGB, white: white, opacity: 1)
    }
    private func detailAction(_ title: String, icon: String, color: Color, inactive: Bool = false, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) { VStack(spacing: 5) { ReplicaIcon(name: icon, size: 16); Text(interface[title]).font(.system(size: 11.5, weight: .semibold)).offset(y: 4) }.foregroundStyle(color).frame(width: 65, height: 60).background(inactive && colorScheme == .dark ? Color(white: 0.16) : detailCardBackground, in: RoundedRectangle(cornerRadius: 16)) }.buttonStyle(.plain).disabled(disabled)
    }
    private func accountLabel(_ id: UUID?, prefersSavingsBankName: Bool = false) -> String {
        guard let id else { return "无" }
        guard let account = store.accountForHistoricalDisplay(id) else { return store.accountName(id) }
        let type = account.displayType.title
        let bank = account.bankName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let label = prefersSavingsBankName && type == "储蓄卡" && !bank.isEmpty ? bank : type
        return "\(account.name) (\(label))"
    }
    private func installmentInterestAccountLabel(_ id: UUID?) -> String {
        guard let id, let account = store.accounts.first(where: { $0.id == id }) else { return accountLabel(id) }
        let bank = account.bankName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return bank.isEmpty ? account.name : "\(account.name) (\(bank))"
    }
    private func accountID(for target: String, entry: LedgerEntry) -> UUID? {
        switch target {
        case "转出账户": return entry.fromAccountID
        case "转入账户": return entry.toAccountID
        case "手续费账户": return entry.feeAccountID
        case "优惠账户": return entry.discountAccountID
        default: return entry.accountID
        }
    }
    private func reimbursementAdjustmentType(_ entry: LedgerEntry) -> String {
        if entry.groupedReimbursementReceipt(in: store.entries) != nil { return entry.kind == .income ? "报销收入" : "报销支出" }
        if entry.kind == .income,
           let receipt = store.entries.first(where: { $0.id == entry.reimbursementAdjustmentReceiptID }),
           receipt.claimSourceIDs.count == 1,
           let source = store.entries.first(where: { receipt.claimSourceIDs.contains($0.id) && $0.kind == .expense }) {
            return "报销收入-" + categoryDisplayName(source)
        }
        return "（" + entry.kind.title + "）" + categoryDisplayName(entry)
    }
    @ViewBuilder private func imageDetailRow(_ record: LedgerEntry) -> some View {
        if record.attachmentPaths.count == 1, let path = record.attachmentPaths.first,
           let image = store.imageStorage.thumbnail(.existing(path)) {
            let canOpen = !isPlanManagedEntry
            HStack(spacing: 4) {
                Text("图片").foregroundStyle(.primary)
                Spacer(minLength: 8)
                Image(nsImage: image).resizable().scaledToFill().frame(width: 32, height: 32)
                    .clipShape(RoundedRectangle(cornerRadius: 3))
                if canOpen {
                    Image(systemName: "chevron.right").font(.system(size: ordinaryIncomeAppearance ? 11 : 10, weight: .semibold))
                        .foregroundStyle(Color.primary.opacity(colorScheme == .dark ? 0.35 : 0.14))
                }
            }.font(.system(size: 14)).padding(.leading, ordinaryIncomeAppearance ? 14 : 16)
                .padding(.trailing, ordinaryIncomeAppearance ? 9 : 12).padding(.vertical, 5).frame(minHeight: 42)
                .contentShape(Rectangle()).onTapGesture { if canOpen { state.field = .images } }
                .accessibilityElement(children: .ignore).accessibilityLabel("图片").accessibilityValue("1张")
                .accessibilityAddTraits(canOpen ? .isButton : [])
        } else {
            detailRow("图片", record.attachmentPaths.isEmpty ? "无" : "\(record.attachmentPaths.count)张", last: true, action: isPlanManagedEntry ? nil : { state.field = .images })
        }
    }
    private func deletePayment(_ entry: LedgerEntry, entireGroup: Bool) {
        if let error = commitAssetChange({ store.deleteSplitPayment(confirming: entry, entireGroup: entireGroup) }) {
            state.detailError = error
        } else if let closeAction { closeAction() } else { store.activeSheet = nil }
    }

    private func splitAccountRow(_ entry: LedgerEntry, discountOnly: Bool = false) -> some View {
        let value = discountOnly ? Money.display(entry.discountMinor) : store.accountName(entry.accountID)
        return detailRow(discountOnly ? "本户优惠" : "付款账户", value, last: true,
                         action: allowsEditing ? { state.field = .splitAccounts(expected: entry) } : nil)
    }
    private func detailRow(_ title: String, _ value: String, last: Bool = false, readonlyTrailingInset: CGFloat? = nil, action: (() -> Void)? = nil) -> some View {
        let compact = ordinaryIncomeAppearance || entry?.relatedLoanAccountID != nil || foreignExpenseAppearance
        let installmentInterest = entry?.isInstallmentInterest == true
        let mutedValue = entry?.isReimbursementAdjustment == true || entry?.relatedLoanAccountID != nil
        let valueOpacity = mutedValue ? 0.43 : installmentInterest && colorScheme == .dark ? 0.45 : 0.5
        let alignedToEdge = entry?.isReimbursementAdjustment == true || (entry?.relatedLoanAccountID != nil && title == "类型")
        let trailingInset = action == nil
            ? (readonlyTrailingInset ?? (installmentInterest ? 0 : alignedToEdge ? 4 : 16))
            : (entry?.relatedLoanAccountID != nil ? 2 : foreignExpenseAppearance ? 1.5 : 0)
        return VStack(spacing: 0) {
            HStack(alignment: compact ? .center : .top, spacing: 4) {
                Text(interface[title]).foregroundStyle(.primary)
                Spacer(minLength: 8)
                Text(value).font(.system(size: 13))
                    .foregroundStyle(Color.primary.opacity(valueOpacity))
                    .multilineTextAlignment(.trailing).textSelection(.enabled)
                    .padding(.trailing, trailingInset)
                if action != nil {
                    Image(systemName: "chevron.right")
                        .font(.system(size: compact ? 11 : 10, weight: .semibold))
                        .foregroundStyle(Color.primary.opacity(colorScheme == .dark ? 0.35 : 0.14))
                }
            }
                .font(.system(size: 14)).padding(.leading, ordinaryIncomeAppearance ? 14 : 16).padding(.trailing, ordinaryIncomeAppearance ? 9 : 12).padding(.vertical, 11.5).frame(minHeight: last ? 42 : 41)
                .contentShape(Rectangle()).onTapGesture { action?() }.accessibilityElement(children: .ignore).accessibilityLabel(interface[title]).accessibilityValue(value).accessibilityAddTraits(action == nil ? [] : .isButton)
            if !last { Rectangle().fill(detailDividerColor).frame(height: 1).padding(.leading, 15) }
        }
    }
}

private extension View {
    func overviewPanel() -> some View {
        self.padding(16).frame(maxWidth: .infinity, minHeight: 235, alignment: .topLeading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 15))
    }
}

private struct OverviewSummaryCard: View {
    let title: String
    let value: String
    let symbol: String
    let tint: Color
    let details: [(String, String)]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: symbol).font(.subheadline.weight(.semibold)).foregroundStyle(tint)
            Text(value).font(.title2.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 4)
            ForEach(Array(details.enumerated()), id: \.offset) { _, detail in
                HStack(spacing: 8) {
                    Text(detail.0).foregroundStyle(.secondary)
                    Text(detail.1).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                }.font(.caption)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 15))
    }
}

private struct AccountDetailView: View {
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    let account: LedgerAccount
    @ObservedObject var store: LedgerStore
    let onAddEntry: () -> Void

    private var relatedEntries: [LedgerEntry] {
        store.sortedEntries.filter { store.relatedAccountIDs(for: $0).contains(account.id) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 18) {
                Image(systemName: "building.columns.fill")
                    .font(.title2)
                    .foregroundStyle(.tint)
                    .frame(width: 52, height: 52)
                    .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 14))
                VStack(alignment: .leading, spacing: 4) {
                    Text("当前余额").font(.subheadline).foregroundStyle(.secondary)
                    Text(store.displayBalanceMinor(for: account.id).map { moneyDisplay.currency($0, code: account.currencyCode) } ?? "—")
                        .font(.title.weight(.semibold))
                        .monospacedDigit()
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 8) {
                    Text("\(relatedEntries.count) 笔流水")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button("调整余额") {
                        store.activeSheet = .balanceAdjustment(account.id)
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding(18)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))

            if account.kind == .credit {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 18) {
                        Text("信用额度：\(account.creditLimitMinor.map { moneyDisplay.amount($0) } ?? "未设置")")
                        Text("账单日：\(account.billingDay.map { "每月 \($0) 日" } ?? "未设置")")
                        Text("还款日：\(account.dueDay.map { "每月 \($0) 日" } ?? "未设置")")
                    }
                    if let available = store.estimatedCreditAvailableMinor(for: account.id) {
                        Text("账面剩余额度（估算）：\(moneyDisplay.amount(available))")
                        Text("根据账面欠款及未入账分期的预占额度估算，已录入的未来流水也会计入；实际可用额度与应还金额请以银行记录为准。")
                            .font(.caption)
                    } else {
                        Text("设置信用额度后显示账面剩余额度估算。")
                            .font(.caption)
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }

            EntryListView(
                entries: relatedEntries,
                store: store,
                defaultAccountID: account.id,
                showsFilters: false
            ) {
                onAddEntry()
            }
        }
        .padding(24)
    }
}

private struct IncomeExpenseStatisticsView: View {
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @ObservedObject var store: LedgerStore
    @StateObject private var state = StatisticsViewState()

    private var interval: (Date, Date)? {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: state.start)
        let endDay = calendar.startOfDay(for: state.end)
        guard start <= endDay, let end = calendar.date(byAdding: .day, value: 1, to: endDay) else { return nil }
        return (start, end)
    }

    var body: some View {
      ScrollView {
        VStack(alignment: .leading, spacing: 20) {
            GroupBox("收支日历") {
                let calendar = Calendar.current
                let days = store.dailyIncomeExpenseSummaries(for: state.calendarMonth, calendar: calendar)
                let leading = days.first.map { (calendar.component(.weekday, from: $0.start) - calendar.firstWeekday + 7) % 7 } ?? 0
                let weekdays = calendar.veryShortStandaloneWeekdaySymbols
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Button { changeCalendarMonth(-1) } label: { Image(systemName: "chevron.left") }.help("上个月")
                        Text(state.calendarMonth.formatted(.dateTime.year().month(.wide))).fontWeight(.medium)
                        Button { changeCalendarMonth(1) } label: { Image(systemName: "chevron.right") }.help("下个月")
                        Button("本月") { state.calendarMonth = Date(); state.selectedDay = nil }
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
                        ForEach(0..<7, id: \.self) { offset in
                            Text(weekdays[(calendar.firstWeekday - 1 + offset) % 7])
                                .font(.caption).frame(maxWidth: .infinity)
                        }
                        ForEach(0..<leading, id: \.self) { _ in Color.clear.frame(height: 48) }
                        ForEach(days) { day in
                            Button { state.selectedDay = day.start } label: {
                                VStack(spacing: 2) {
                                    Text("\(calendar.component(.day, from: day.start))")
                                    if day.income != 0 { Text("+\(Money.inputString(day.income))").foregroundStyle(.green) }
                                    if day.expense != 0 { Text("−\(Money.inputString(day.expense))").foregroundStyle(.orange) }
                                }
                                .font(.caption).lineLimit(1).frame(maxWidth: .infinity, minHeight: 48)
                                .background(state.selectedDay == day.start ? Color.accentColor.opacity(0.16) : Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(day.start.formatted(date: .abbreviated, time: .omitted))，收入 \(moneyDisplay.amount(day.income))，支出 \(moneyDisplay.amount(day.expense))")
                        }
                    }
                    if let selected = state.selectedDay, let day = days.first(where: { $0.start == selected }) {
                        Text("\(day.start.formatted(date: .abbreviated, time: .omitted))：收入 \(moneyDisplay.amount(day.income)) · 支出 \(moneyDisplay.amount(day.expense))")
                            .font(.callout)
                        let dayEntries = store.entriesForCalendarDay(day.start)
                        if dayEntries.isEmpty {
                            Text("当天没有流水。")
                                .font(.caption).foregroundStyle(.secondary)
                        } else {
                            Text("当日流水（按发生日期）").font(.subheadline).fontWeight(.medium)
                            ForEach(dayEntries) { entry in
                                if entry.kind == .transfer && entry.discountMinor > 0 {
                                    TransferDiscountRow(entry: entry, store: store)
                                    Divider()
                                }
                                EntryRow(entry: entry, store: store) {
                                    store.activeSheet = .entry(entry.id, nil)
                                } onDelete: {
                                    store.pendingDeleteID = entry.id
                                }
                                Divider()
                            }
                        }
                    }
                    Text("退款抵扣归原支出日期；超额收入按退款日期计入。")
                        .font(.caption).foregroundStyle(.secondary)
                }.padding(8)
            }
            Text("日期范围统计")
                .font(.headline)
            Text("下方统计使用单独选择的日期范围，不随日历月份切换。")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                DatePicker("开始", selection: $state.start, displayedComponents: .date)
                DatePicker("结束", selection: $state.end, displayedComponents: .date)
            }
            HStack {
                Button("本月") { selectPeriod(.month) }
                Button("上月") { selectPeriod(.month, offset: -1) }
                Button("今年") { selectPeriod(.year) }
                Button("去年") { selectPeriod(.year, offset: -1) }
            }
            if let interval {
                let totals = store.incomeExpenseStatistics(from: interval.0, to: interval.1)
                HStack(spacing: 14) {
                    MetricCard(title: "收入", value: moneyDisplay.amount(totals.income), symbol: "arrow.down.left", tint: .green)
                    MetricCard(title: "支出", value: moneyDisplay.amount(totals.expense), symbol: "arrow.up.right", tint: .orange)
                    MetricCard(title: "结余", value: moneyDisplay.amount(totals.income - totals.expense), symbol: "equal.circle", tint: .blue)
                }
                let incomeCategories = state.groupIncomeByParent
                    ? store.incomeByParentCategory(from: interval.0, to: interval.1)
                    : store.incomeByCategory(from: interval.0, to: interval.1)
                GroupBox("收入分类明细") {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("按一级分类汇总", isOn: $state.groupIncomeByParent)
                        if incomeCategories.isEmpty { Text("所选期间没有可统计的收入。").foregroundStyle(.secondary) }
                        ForEach(incomeCategories) { category in
                            HStack { Text(category.name); Spacer(); Text(moneyDisplay.amount(category.amount)).monospacedDigit() }
                        }
                    }.padding(8).frame(maxWidth: .infinity, alignment: .leading)
                }
                let categories = state.groupByParent
                    ? store.expenseByParentCategory(from: interval.0, to: interval.1)
                    : store.expenseByCategory(from: interval.0, to: interval.1)
                GroupBox("支出分类明细") {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("按一级分类汇总", isOn: $state.groupByParent)
                        if categories.isEmpty { Text("所选期间没有可统计的支出。").foregroundStyle(.secondary) }
                        ForEach(categories) { category in
                            HStack { Text(category.name); Spacer(); Text(moneyDisplay.amount(category.amount)).monospacedDigit() }
                        }
                        let fees = totals.expense - categories.reduce(Int64(0)) { $0 + $1.amount }
                        if fees > 0 {
                            Divider()
                            HStack { Text("转账手续费"); Spacer(); Text(moneyDisplay.amount(fees)).monospacedDigit() }
                        }
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                GroupBox("近六个月收支趋势") {
                    let trend = store.monthlyIncomeExpenseTrend(endingAt: state.end, count: 6)
                    let maxValue = max(Int64(1), trend.map { max($0.income, $0.expense) }.max() ?? 0)
                    VStack(alignment: .leading, spacing: 10) {
                        Text("截至所选结束日期所在月份，按完整自然月统计；变化额与各自上月比较。")
                            .font(.caption).foregroundStyle(.secondary)
                        Text("绿色：收入    橙色：支出；同一尺度")
                            .font(.caption).foregroundStyle(.secondary)
                        Toggle("显示环比百分比", isOn: $state.showsPercentChange)
                        ForEach(trend.reversed()) { month in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(month.start.formatted(.dateTime.year().month(.wide))).fontWeight(.medium)
                                TrendAmountBar(amount: month.income, maximum: maxValue, color: .green)
                                TrendAmountBar(amount: month.expense, maximum: maxValue, color: .orange)
                                HStack {
                                    Text("收入 \(moneyDisplay.amount(month.income))")
                                    Text("支出 \(moneyDisplay.amount(month.expense))")
                                    Text("结余 \(moneyDisplay.amount(month.income - month.expense))")
                                }.monospacedDigit()
                                Text("较上月：收入 \(moneyDisplay.amount(month.incomeChange)) · 支出 \(moneyDisplay.amount(month.expenseChange))")
                                    .font(.caption).foregroundStyle(.secondary)
                                if state.showsPercentChange {
                                    Text("环比：收入 \(Money.percentChange(current: month.income, previous: month.previousIncome) ?? "无上期基数") · 支出 \(Money.percentChange(current: month.expense, previous: month.previousExpense) ?? "无上期基数")")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Divider()
                        }
                    }.padding(8).frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                Text("开始日期不能晚于结束日期。")
                    .foregroundStyle(.orange)
            }
            Text("按所选日期（含首尾）统计；退款抵扣归原支出日期，超额收入归退款日期。优惠按实付计算，转账手续费计入支出；隐藏账户与排除统计标记沿用账本设置。")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(24)
        .frame(maxWidth: 1120, alignment: .topLeading)
        .frame(maxWidth: .infinity, alignment: .topLeading)
      }
    }

    private func selectPeriod(_ component: Calendar.Component, offset: Int = 0) {
        guard let current = Calendar.current.dateInterval(of: component, for: Date()),
              let selected = Calendar.current.date(byAdding: component, value: offset, to: current.start),
              let period = Calendar.current.dateInterval(of: component, for: selected),
              let lastDay = Calendar.current.date(byAdding: .day, value: -1, to: period.end) else { return }
        state.start = period.start
        state.end = lastDay
    }

    private func changeCalendarMonth(_ offset: Int) {
        guard let start = Calendar.current.dateInterval(of: .month, for: state.calendarMonth)?.start,
              let next = Calendar.current.date(byAdding: .month, value: offset, to: start) else { return }
        state.calendarMonth = next
        state.selectedDay = nil
    }
}

private struct TrendAmountBar: View {
    let amount: Int64
    let maximum: Int64
    let color: Color

    var body: some View {
        GeometryReader { geometry in
            RoundedRectangle(cornerRadius: 3)
                .fill(color.opacity(0.75))
                .frame(width: geometry.size.width * CGFloat(Double(max(0, amount)) / Double(max(1, maximum))))
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

private struct MonthlyBudgetView: View {
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @ObservedObject var store: LedgerStore
    @StateObject private var viewState = MonthlyBudgetViewState()

    private var spent: Int64 { store.budgetSpentMinor(for: viewState.selectedMonth) }
    private var budget: Int64? { store.activeBook?.monthlyBudgetMinor }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Button { changeMonth(-1) } label: { Image(systemName: "chevron.left") }.help("上个月")
                    Text(viewState.selectedMonth.formatted(.dateTime.year().month(.wide)))
                        .font(.subheadline).foregroundStyle(.secondary)
                    Button { changeMonth(1) } label: { Image(systemName: "chevron.right") }.help("下个月")
                    Button("本月") { viewState.selectedMonth = Date() }
                }
                HStack(spacing: 14) {
                    MetricCard(title: "月预算", value: budget.map { moneyDisplay.amount($0) } ?? "未设置", symbol: "chart.pie", tint: .blue)
                    MetricCard(title: "当月已用", value: moneyDisplay.amount(spent), symbol: "arrow.up.right", tint: .orange)
                    MetricCard(title: "预算剩余", value: budget.map { moneyDisplay.amount($0 - spent) } ?? "未设置", symbol: "equal.circle", tint: .green)
                }
                if Calendar.current.isDate(viewState.selectedMonth, equalTo: Date(), toGranularity: .month) {
                  HStack {
                    Text("剩余日均（估算）")
                    Text(store.dailyBudgetSuggestionMinor(for: Date()).map { moneyDisplay.amount($0) } ?? "未设置")
                        .fontWeight(.semibold)
                    Text("包含今天；超支时为零。")
                        .foregroundStyle(.secondary)
                  }.font(.callout)
                }
                Text("各月份使用当前预算设置，修改预算会影响历史月份显示。")
                    .font(.caption).foregroundStyle(.secondary)
                GroupBox("设置月总预算") {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            TextField("预算金额（元）", text: $viewState.amountText)
                                .textFieldStyle(.roundedBorder)
                                .frame(maxWidth: 220)
                            Button("保存预算") {
                                if let error = store.setMonthlyBudget(amountText: viewState.amountText) {
                                    viewState.message = error
                                } else {
                                    viewState.message = "预算已保存。"
                                }
                            }
                        }
                        Text("留空可取消预算；预算按当前账本独立保存。")
                            .font(.caption).foregroundStyle(.secondary)
                        if let message = viewState.message { Text(message).font(.callout).foregroundStyle(.secondary) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                }
                GroupBox("分类月预算") {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Picker("支出分类", selection: $viewState.categoryID) {
                                Text("请选择分类").tag(Optional<UUID>.none)
                                ForEach(store.categories.filter { category in
                                    category.kind == .expense && !category.isArchived
                                        && (category.parentID == nil || store.categories.contains { $0.id == category.parentID && !$0.isArchived })
                                }.sorted { $0.sortOrder < $1.sortOrder }) { category in
                                    Text(store.categoryDisplayName(for: category)).tag(Optional(category.id))
                                }
                            }
                            .pickerStyle(.menu)
                            .frame(maxWidth: 260)
                            TextField("月预算（元，留空清除）", text: $viewState.categoryAmountText)
                                .textFieldStyle(.roundedBorder)
                                .frame(maxWidth: 200)
                            Button("保存分类预算") { saveCategoryBudget() }
                                .disabled(viewState.categoryID == nil)
                        }
                        Text("一级分类包含其二级分类；分类预算彼此独立，父子分类的已用金额可能重叠。")
                            .font(.caption).foregroundStyle(.secondary)
                        if let message = viewState.categoryMessage {
                            Text(message).font(.callout).foregroundStyle(.secondary)
                        }
                        ForEach(store.activeBook?.categoryBudgets ?? []) { item in
                            let category = store.categories.first(where: { $0.id == item.categoryID })
                            let categorySpent = store.categoryBudgetSpentMinor(categoryID: item.categoryID, for: viewState.selectedMonth)
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(category.map { store.categoryDisplayName(for: $0) + ($0.isArchived ? "（已归档）" : "") } ?? "分类已不存在")
                                    if category != nil {
                                        Text("预算 \(moneyDisplay.amount(item.amountMinor)) · 已用 \(moneyDisplay.amount(categorySpent)) · 剩余 \(moneyDisplay.amount(item.amountMinor - categorySpent))")
                                            .font(.caption).foregroundStyle(.secondary)
                                    } else {
                                        Text("该分类已不存在，可移除这项预算。")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                if let category, !category.isArchived {
                                    Button("编辑") {
                                        viewState.categoryID = category.id
                                        viewState.categoryAmountText = Money.inputString(item.amountMinor)
                                    }
                                }
                                Button("移除") {
                                    viewState.categoryMessage = store.setCategoryBudget(categoryID: item.categoryID, amountText: "") ?? "分类预算已移除。"
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                }
                Text("预算已用按所选月份的实付支出和转账手续费计算，扣除归属于原支出的退款；标记为不计入预算的流水不计入。已录入的未来流水也会计入。")
                    .font(.caption).foregroundStyle(.secondary)
                Text("其他预算周期及结转尚未启用。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(24)
            .frame(maxWidth: 1120, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .onAppear { loadBudget() }
        .onChange(of: store.activeBookID) { _ in loadBudget() }
        .onChange(of: viewState.categoryID) { selectedID in
            viewState.categoryAmountText = store.activeBook?.categoryBudgets?
                .first(where: { $0.categoryID == selectedID }).map { Money.inputString($0.amountMinor) } ?? ""
            viewState.categoryMessage = nil
        }
    }

    private func loadBudget() {
        viewState.amountText = store.activeBook?.monthlyBudgetMinor.map(Money.inputString) ?? ""
        viewState.message = nil
        viewState.categoryID = nil
        viewState.categoryAmountText = ""
        viewState.categoryMessage = nil
    }

    private func saveCategoryBudget() {
        guard let categoryID = viewState.categoryID else { return }
        viewState.categoryMessage = store.setCategoryBudget(categoryID: categoryID, amountText: viewState.categoryAmountText) ?? "分类预算已保存。"
    }

    private func changeMonth(_ offset: Int) {
        guard let month = Calendar.current.dateInterval(of: .month, for: viewState.selectedMonth)?.start,
              let next = Calendar.current.date(byAdding: .month, value: offset, to: month) else { return }
        viewState.selectedMonth = next
    }
}

@MainActor private final class RefundNavigation: ObservableObject {
    @Published var panel: String?
    @Published var pendingDate = Date()
    @Published var error: String?
}

private struct ReplicaRefundEditor: View {
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @Environment(\.ledgerAppearance) private var appearance
    @ObservedObject var store: LedgerStore
    @StateObject private var clockPreferences = LedgerClockPreferences()
    @ObservedObject var draft: EntryDraft
    let close: () -> Void
    @StateObject private var state = RefundNavigation()
    @Environment(\.colorScheme) private var scheme
    private var card: Color { Color(white: scheme == .dark ? 0.11 : 1) }
    private var background: Color { Color(white: scheme == .dark ? 0.067 : 0.957) }
    private var secondary: Color { Color.primary.opacity(0.42) }
    private var source: LedgerEntry? { store.entries.first { $0.id == draft.sourceExpenseID && $0.kind == .expense } }
    private var account: LedgerAccount? { store.accountForHistoricalDisplay(draft.accountID) }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: close) { Image(systemName: "chevron.left").font(.system(size: 20)).frame(width: 34, height: 34).background(card, in: Circle()).overlay(Circle().stroke(Color.primary.opacity(0.06), lineWidth: 0.5)) }.accessibilityLabel("取消退款")
                Spacer()
                ReplicaSaveDisc(label: "保存退款") { if let message = store.save(draft) { state.error = message } else { close() } }.frame(width: 34, height: 34).disabled(source == nil)
            }.padding(.horizontal, 8).frame(height: 50).overlay { Text("退款").font(.system(size: 13, weight: .bold)).offset(y: -1).allowsHitTesting(false) }
            ScrollView {
                VStack(spacing: 7.5) {
                    if let source {
                        if let impact = store.refundImpact(for: source, amountText: draft.amountText, currencyCode: "CNY",
                                                           accountID: draft.accountID, date: draft.date) {
                            Text(impact).font(.caption).foregroundStyle(.orange)
                        }
                        if source.isReimbursable { ReplicaClaimSummary(store: store, expense: source) }
                        else { HStack(spacing: 8) {
                            let category = store.categories.first { $0.id == source.categoryID }
                            ReplicaIcon(name: category.map(ReplicaAssets.categoryIcon) ?? ReplicaAssets.categoryNames[source.category] ?? "餐饮", size: 20).foregroundStyle(.white).frame(width: 27, height: 27).background(appearance.expenseColor, in: Circle())
                            Text(source.category).font(.system(size: 13, weight: .semibold));Spacer()
                            VStack(alignment: .trailing, spacing: 3) { Text(moneyDisplay.amount(source.amountMinor, directionRequested: "-")).font(.system(size: 14)).foregroundStyle(appearance.billAmountColor(appearance.expenseColor));Text(store.accountName(source.accountID)).font(.system(size: 10.5)).foregroundStyle(secondary).offset(x: 1.5, y: -1.5) }
                        }.padding(.horizontal, 14).frame(height: 50).background(card, in: RoundedRectangle(cornerRadius: 20)).padding(.bottom, 0) }
                        VStack(spacing: 0) {
                            Button { state.panel = "amount" } label: { row("退款金额") { Text(draft.amountText).offset(x: 5);chevron.offset(x: 5) } }.accessibilityLabel("设置退款金额")
                            line
                            Button { state.pendingDate = draft.date;state.panel = "date" } label: { row("退款时间") { Text(dateText(draft.date)).offset(x: 7);chevron.offset(x: 5) } }.accessibilityLabel("设置退款时间")
                            line
                            Button { state.panel = "account" } label: { row("入账账户") { Text(account.map { $0.name + "(" + $0.displayType.title + ")" } ?? "不选择账户").font(.system(size: 13)).offset(x: 7);chevron.offset(x: 5) } }.accessibilityLabel("选择退款入账账户")
                        }.background(card, in: RoundedRectangle(cornerRadius: 20))
                        row("退款备注") { TextField("", text: $draft.note).multilineTextAlignment(.trailing).overlay(alignment: .trailing) { if draft.note.isEmpty { Text("请输入退款备注").font(.system(size: 12)).foregroundStyle(Color.primary.opacity(0.25)).allowsHitTesting(false) } }.accessibilityLabel("退款备注") }.background(card, in: RoundedRectangle(cornerRadius: 20))
                    } else { Text("找不到原支出。").foregroundStyle(secondary).padding(.top, 80) }
                }.padding(.horizontal, 13).padding(.top, -0.5).padding(.bottom, 15)
            }.scrollIndicators(.hidden)
        }.textFieldStyle(.plain).font(.system(size: 13.5)).frame(width: 616, height: 616).background(background).buttonStyle(.plain)
        .allowsHitTesting(state.panel == nil).accessibilityHidden(state.panel != nil)
        .overlay {
            if let panel = state.panel {
                ZStack {
                    Color.black.opacity(0.3).contentShape(Rectangle()).onTapGesture { state.panel = nil }
                    if panel == "amount" {
                        ReplicaAmountPanel(title: "金额", initialText: draft.amountText, initialAccountID: nil, accounts: [], accountTitle: "", accent: Color(red: 1, green: 0.75, blue: 0.08), heading: "退款金额", requiresAccount: false, close: { state.panel = nil }) { text, _ in draft.setAmountText(text);state.panel = nil;return nil }
                    } else if panel == "date" {
                        ReplicaDatePanel(date: $state.pendingDate, close: { state.panel = nil }, confirm: { draft.date = state.pendingDate;state.panel = nil })
                    } else if panel == "account" {
                        ReplicaAccountPanel(store: store, selectedID: draft.accountID, loanStyle: true, close: { state.panel = nil }, add: {}) { id in draft.accountID = id;state.panel = nil;return nil }
                    }
                }
            }
        }
        .alert("提示", isPresented: Binding(get: { state.error != nil }, set: { if !$0 { state.error = nil } })) { Button("好") { state.error = nil } } message: { Text(state.error ?? "") }
        .background { ReplicaModalEscapeGuard(active: state.error == nil, cancel: { if state.panel != nil { state.panel = nil } else { close() } }) }
    }
    private var line: some View { Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 0.5).padding(.leading, 15) }
    private var chevron: some View { Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.primary.opacity(0.35)) }
    private func row<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View { HStack(spacing: 5) { Text(title);Spacer(minLength: 15);content() }.padding(.horizontal, 15).frame(height: 42) }
    private func dateText(_ date: Date) -> String { LedgerClockDisplay.dated(date, pattern: "yyyy-MM-dd", uses24Hours: clockPreferences.uses24Hours) }
}

@MainActor private final class ClaimListState: ObservableObject {
    @Published var openingBookID: UUID?
    let scopedBookIDs: Set<UUID>?
    init(openingBookID: UUID?, scopedBookIDs: Set<UUID>?, opensCompleted: Bool) {
        self.openingBookID = openingBookID
        self.scopedBookIDs = scopedBookIDs
        self.completed = opensCompleted
    }
    @Published var completed = false
    @Published var query = ""
    @Published var selected: Set<UUID> = []
    @Published var selectedMonths: Set<Date> = []
    @Published var allSelected = false
    @Published var detailIdentity: LedgerSearchEntryIdentity?
    @Published var panel: String?
    @Published var date = ReplicaPreviewClock.now
    @Published var pendingDate = ReplicaPreviewClock.now
    @Published var customAmount: String?
    @Published var showsAccounts = false
    @Published var targetAccountID: UUID?
    @Published var confirmsPartial = false
    @Published var confirms = false
    @Published var error: String?
    var confirmationSelection: LedgerStore.ReimbursementSelection?
}

private extension LedgerEntry {
    var claimListIdentity: LedgerSearchEntryIdentity { LedgerSearchEntryIdentity(self) }
}

@MainActor private final class ClaimAllocationPanelState: ObservableObject {
    @Published var amount: String?
    @Published var error: String?
}

private struct ClaimAllocationPanel: View {
    @ObservedObject var store: LedgerStore
    let selection: LedgerStore.ReimbursementSelection
    let receipt: LedgerEntry?
    let initial: String
    let accountID: UUID?
    let close: () -> Void
    let save: (String) -> String?
    @StateObject private var state = ClaimAllocationPanelState()

    var body: some View {
        let amount = state.amount ?? initial
        let rule = receipt.map { $0.reimbursementAllocationSnapshot?.policy ?? .init() } ?? selection.policy
        let rows = store.previewReimbursementAllocations(selection: selection, amountText: amount, editing: receipt)
        VStack(alignment: .leading, spacing: 14) {
            Text(receipt == nil ? "确认批量报销" : "沿用原凭证规则").font(.headline)
            Text(rule.ruleDescription).foregroundStyle(.secondary)
            HStack {
                if let receipt { Text("原实收 " + Money.display(receipt.amountMinor) + " →") }
                Text("实收 ¥")
                TextField("0.00", text: Binding(get: { amount }, set: { state.amount = $0; state.error = nil }))
                    .textFieldStyle(.roundedBorder).frame(width: 145)
            }
            Text(accountID.map { "到账账户 · " + store.accountName($0) } ?? "仅记录收款，不改变账户余额。")
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(rows ?? []) { item in
                        HStack {
                            Text(item.source.note.isEmpty ? item.source.category : item.source.note).lineLimit(1)
                            Text(item.source.date, style: .date).foregroundStyle(.secondary)
                            Spacer()
                            Text("待报 " + Money.display(item.eligibleMinor))
                        }
                        Text(item.comparisonText(original: receipt)).font(.callout).monospacedDigit()
                        Divider()
                    }
                }
            }.frame(maxHeight: 235)
            if let error = state.error { Text(error).foregroundStyle(.red) }
            else if rows == nil { Text("请核对金额，或关闭后刷新分摊预览。").foregroundStyle(.red) }
            HStack {
                Button("取消", action: close).buttonStyle(.bordered)
                Spacer()
                Button(receipt == nil ? "确认到账并结案" : "确认修改") { state.error = save(amount) }
                    .buttonStyle(.borderedProminent).disabled(rows == nil)
            }
        }.padding(20).frame(width: 480).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }
}

private struct ReimbursementManagementView: View {
    @Environment(\.ledgerInterfaceText) private var interface
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @ObservedObject var store: LedgerStore
    @StateObject private var clockPreferences = LedgerClockPreferences()
    var close: (() -> Void)? = nil
    @StateObject private var state: ClaimListState

    init(store: LedgerStore, close: (() -> Void)? = nil, openingBookID: UUID? = nil,
         scopedBookIDs: Set<UUID>? = nil, opensCompleted: Bool = false) {
        self.store = store; self.close = close
        _state = StateObject(wrappedValue: ClaimListState(openingBookID: openingBookID ?? store.activeBookID,
            scopedBookIDs: scopedBookIDs, opensCompleted: opensCompleted))
    }
    private var allowsReimbursementWrites: Bool {
        LedgerReimbursementDisplayOptions.canCommit(openingBookID: state.openingBookID, activeBookID: store.activeBookID)
    }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    private var card: Color { Color(white: scheme == .dark ? 0.11 : 1) }
    private var background: Color { Color(white: scheme == .dark ? 0.067 : 0.957) }
    private var secondary: Color { Color.primary.opacity(0.42) }
    private var rows: [LedgerEntry] {
        if let bookIDs = state.scopedBookIDs {
            return LedgerReimbursementDisplayOptions.managementRows(in: store.searchDocument,
                bookIDs: bookIDs, completed: state.completed, query: state.query,
                showsHidden: store.showsHiddenAccountsAndBills, includesArchivedBooks: true)
        }
        guard allowsReimbursementWrites else { return [] }
        return store.overviewEntries.filter { entry in
            LedgerReimbursementDisplayOptions.matchesManagementRow(entry, completed: state.completed,
                query: state.query, remaining: { store.remainingReimbursementMinor(for: entry.id) })
        }.sorted { $0.accountingDate == $1.accountingDate ? $0.id.uuidString < $1.id.uuidString : $0.accountingDate > $1.accountingDate }
    }
    private var months: [Date] { Array(Set(rows.map { Calendar.current.dateInterval(of: .month, for: $0.accountingDate)!.start })).sorted(by: >) }
    private var writableRows: [LedgerEntry] { rows.filter(canSelect) }
    private var selectedRows: [LedgerEntry] { writableRows.filter { state.selected.contains($0.id) } }
    private var selectedAmount: Int64 { selectedRows.reduce(0) { addAmount($0, amount($1)) } }
    private func addAmount(_ total: Int64, _ amount: Int64) -> Int64 {
        let next = total.addingReportingOverflow(amount)
        return next.overflow ? .max : next.partialValue
    }
    private func canSelect(_ entry: LedgerEntry) -> Bool {
        allowsReimbursementWrites && entry.bookID == state.openingBookID && store.activeBook?.isArchived == false && !entry.isInstallmentOwned && !entry.isRecurringOwned
    }
    private func amount(_ entry: LedgerEntry) -> Int64 {
        if state.completed { return entry.reimbursementAmountMinor }
        if state.scopedBookIDs != nil {
            return LedgerReimbursementDisplayOptions.remaining(entry, entries: store.searchDocument.entries)
        }
        return store.remainingReimbursementMinor(for: entry.id)
    }
    private func bookName(for entry: LedgerEntry) -> String {
        store.books.first { $0.id == entry.bookID }?.name ?? interface["账本"]
    }
    private func accountName(for entry: LedgerEntry) -> String {
        if state.scopedBookIDs != nil {
            return store.searchDocument.accounts.first { $0.id == entry.accountID }?.name ?? interface["未选择账户"]
        }
        return store.accountName(entry.accountID)
    }
    var body: some View {
        ZStack(alignment: .top) {
            background
            if rows.isEmpty { Text((allowsReimbursementWrites || state.scopedBookIDs != nil) ? (state.completed ? interface["暂无已报销的账单"] : interface["暂无待报销的账单"]) : interface["当前账本已切换，请返回打开时的账本。"]).font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.primary.opacity(0.28)).position(x: 308, y: 304) }
            VStack(spacing: 0) {
                header
                HStack(spacing: 6) { Image(systemName: "magnifyingglass").font(.system(size: 14));TextField(interface["请输入分类/备注/金额等关键词"], text: $state.query).font(.system(size: 13)).accessibilityLabel(interface["搜索报销账单"]) }.foregroundStyle(Color.primary.opacity(0.75)).padding(.horizontal, 10).frame(height: 28).background(card, in: Capsule()).padding(.horizontal, 15).padding(.top, 11).padding(.bottom, 5)
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(months, id: \.self) { month in
                            let items = rows.filter { Calendar.current.isDate($0.accountingDate, equalTo: month, toGranularity: .month) }
                            HStack(spacing: 8) {
                                let eligible = items.filter(canSelect)
                                checkButton(selected: state.selectedMonths.contains(month), label: interface["选择"] + monthText(month)) {
                                    toggle(eligible.map(\.id), month: month)
                                }.disabled(eligible.isEmpty)
                                Text(monthText(month)).font(.system(size: 11, weight: .semibold));Spacer()
                                Text((state.completed ? interface["已报销: "] : interface["待报销: "]) + moneyDisplay.amount(items.reduce(0) { addAmount($0, amount($1)) })).font(.system(size: 11, weight: .semibold))
                            }.foregroundStyle(secondary).padding(.horizontal, 12).frame(height: 24)
                            VStack(spacing: 0) {
                                ForEach(items, id: \.claimListIdentity) { entry in
                                    if entry.claimListIdentity != items.first?.claimListIdentity {
                                        Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 0.5).padding(.leading, 34)
                                    }
                                    claimRow(entry)
                                }
                            }.background(card, in: RoundedRectangle(cornerRadius: 20)).padding(.horizontal, 13).padding(.bottom, 5)
                        }
                    }
                }.scrollIndicators(.hidden)
                if !writableRows.isEmpty && (!state.completed || !selectedRows.isEmpty) { footer }
            }
        }.frame(width: 616, height: 616).textFieldStyle(.plain).buttonStyle(.plain)
        .onChange(of: state.completed) { _ in state.selected = [];state.customAmount = nil }
        .onChange(of: state.query) { _ in state.selected.formIntersection(Set(rows.map(\.id))) }
        .allowsHitTesting(state.panel == nil).accessibilityHidden(state.panel != nil)
        .overlay {
            if let panel = state.panel {
                ZStack {
                    Color.black.opacity(0.3).contentShape(Rectangle()).onTapGesture { state.panel = nil }
                    if panel == "account" {
                        ReplicaAccountPanel(store: store, selectedID: state.targetAccountID, claimStyle: true, close: { state.panel = nil }, add: { state.showsAccounts = true }) { id in
                            state.targetAccountID = id
                            let batch = state.selected.count > 1
                            state.panel = batch ? "allocation" : nil
                            state.confirms = !batch
                            return nil
                        }
                    } else if panel == "allocation", let selection = state.confirmationSelection {
                        ClaimAllocationPanel(store: store, selection: selection, receipt: nil,
                            initial: state.customAmount ?? Money.inputString(selectedAmount), accountID: state.targetAccountID,
                            close: { state.panel = nil }) { amount in
                                state.customAmount = amount
                                state.panel = nil
                                commit()
                                return nil
                            }
                    } else if panel == "date" {
                        ReplicaDatePanel(date: $state.pendingDate, close: { state.panel = nil }, confirm: { state.date = state.pendingDate;state.panel = nil })
                    } else {
                        ReplicaAmountPanel(title: interface["金额"], initialText: state.customAmount ?? Money.inputString(selectedAmount), initialAccountID: nil, accounts: [], accountTitle: "", accent: .blue, heading: interface["报销金额"], requiresAccount: false, close: { state.panel = nil }) { text, _ in state.customAmount = text;state.panel = nil;return nil }
                    }
                }
            }
        }
        .onChange(of: state.completed) { _ in state.selected = [];state.selectedMonths = [];state.allSelected = false;state.customAmount = nil }
        .onChange(of: state.query) { _ in state.selected = [];state.selectedMonths = [];state.allSelected = false;state.customAmount = nil }
        .sheet(isPresented: $state.showsAccounts) { AccountsView(store: store).frame(width: 616, height: 616) }
        .onChange(of: store.activeBookID) { _ in state.detailIdentity = nil }
        .sheet(isPresented: Binding(get: { state.detailIdentity != nil }, set: { if !$0 { state.detailIdentity = nil } })) {
            if let identity = state.detailIdentity, let entry = identity.resolveUnique(in: store.searchDocument.entries) {
                if canSelect(entry) {
                    OverviewEntryDetail(store: store, entryID: entry.id, closeAction: { state.detailIdentity = nil },
                        canCommit: { canSelect(entry) }).frame(width: 616, height: 616)
                } else {
                    VStack(spacing: 16) {
                        HStack {
                            Button { state.detailIdentity = nil } label: { Image(systemName: "xmark") }
                                .accessibilityLabel(interface["关闭账单详情"])
                            Spacer()
                            Text(interface["账单详情"]).fontWeight(.semibold)
                            Spacer()
                        }.padding(16)
                        Text(moneyDisplay.amount(entry.amountMinor)).font(.system(size: 34, weight: .semibold))
                        Text(entry.category)
                        Text(bookName(for: entry) + " · " + accountName(for: entry))
                        Text(dateText(entry.accountingDate))
                        if !entry.note.isEmpty { Text(entry.note) }
                        if let book = store.books.first(where: { $0.id == entry.bookID }), !book.isArchived,
                           !state.completed, !entry.isRecurringOwned, !entry.isInstallmentOwned {
                            Button("切换到「\(book.name)」并处理") { switchToClaim(entry) }.buttonStyle(.borderedProminent)
                        } else {
                            Text(store.books.first(where: { $0.id == entry.bookID })?.isArchived == true
                                 ? "账本已归档，仅可查看" : "当前仅可查看").foregroundStyle(.secondary)
                        }
                        Spacer()
                    }.frame(width: 616, height: 616).background(background)
                }
            }
        }
        .alert(state.error != nil ? interface["提示"] : state.confirmsPartial ? interface["自定义报销金额"] : state.completed ? interface["确定取消报销吗？"] : "", isPresented: Binding(get: { state.error != nil || state.confirms || state.confirmsPartial }, set: { if !$0 { state.error = nil;state.confirms = false;state.confirmsPartial = false } })) {
            if state.error != nil { Button(interface["好"]) { state.error = nil } }
            else if state.confirmsPartial { Button(interface["留在待报销"]) { commit(.keepPending) };Button(interface["直接报销"]) { commit(.closeRemainder) };Button(interface["取消"], role: .cancel) { state.confirmsPartial = false } }
            else { Button(interface["确定"]) { commit() };Button(interface["取消"], role: .cancel) { state.confirms = false } }
        } message: { Text(confirmationMessage) }
        .background {
            ReplicaModalEscapeGuard(active: state.error == nil && !state.confirms && !state.confirmsPartial && state.detailIdentity == nil) {
                if state.panel != nil { state.panel = nil } else { finish() }
            }
        }
    }
    private var confirmationMessage: String {
        if let error = state.error { return interface[error] }
        if state.confirmsPartial {
            let difference = selectedAmount - (state.customAmount.flatMap(Money.parseMinorUnits) ?? selectedAmount)
            return interface.format("检测到填写的金额低于账单应报销金额，是否将差额（%@）留在待报销，以便后续进行二次报销？", LedgerReimbursementDisplayOptions.partialDifferenceText(difference))
        }
        if state.completed { return interface["该批次报销相关账单将会同时取消报销"] }
        if let accountID = state.targetAccountID {
            return interface.format("报销金额将入账到“%@”", store.accountName(accountID))
        }
        return interface["不选择入账账户，确定报销吗？"]
    }
    private var header: some View {
        HStack {
            Button(action: finish) { Image(systemName: "xmark").font(.system(size: 20)).frame(width: 34, height: 34).background(card, in: Circle()).overlay(Circle().stroke(Color.primary.opacity(0.06), lineWidth: 0.5)) }.accessibilityLabel(interface["关闭报销管理"])
            Spacer()
            if !selectedRows.isEmpty { Button(state.completed ? interface["取消报销"] : interface["报销"], action: beginConfirmation).font(.system(size: 13, weight: .semibold)).padding(.horizontal, 13).frame(height: 34).background(card, in: Capsule()).overlay(Capsule().stroke(Color.primary.opacity(0.06), lineWidth: 0.5)) }
        }.padding(.horizontal, 8).frame(height: 50).overlay {
            HStack(spacing: 0) {
                Button { state.completed = false } label: { Text(interface["未报销"]).font(.system(size: 13, weight: state.completed ? .regular : .semibold)).frame(width: interface.usesEnglish ? 88 : 49, height: 24).background(state.completed ? Color.clear : Color(white: scheme == .dark ? 0.02 : 1), in: Capsule()) }
                Button { state.completed = true } label: { Text(interface["已报销"]).font(.system(size: 13, weight: state.completed ? .semibold : .regular)).frame(width: interface.usesEnglish ? 88 : 49, height: 24).background(state.completed ? Color(white: scheme == .dark ? 0.02 : 1) : Color.clear, in: Capsule()) }
            }.padding(2).background(card, in: Capsule()).overlay(Capsule().stroke(Color.primary.opacity(0.1), lineWidth: 0.5))
        }
    }
    private var footer: some View {
        HStack {
            HStack(spacing: 5) { checkButton(selected: state.allSelected, label: interface["全选报销账单"]) { toggleAll() };Text(interface["全选"]).font(.system(size: 13, weight: .semibold)).foregroundStyle(secondary) }.padding(.leading, 23)
            Spacer()
            if !state.completed && !selectedRows.isEmpty {
                VStack(spacing: 0) { Text(interface["报销金额："] + moneyDisplay.amount(Money.parseMinorUnits(state.customAmount ?? "") ?? selectedAmount));Text(dateText(state.date)) }.font(.system(size: 11)).foregroundStyle(Color.primary.opacity(0.5)).frame(maxWidth: .infinity)
                ReplicaNativePopup(label: interface["修改报销"], choices: [(interface["修改金额"], { state.panel = "amount" }), (interface["调整报销时间"], { state.pendingDate = state.date;state.panel = "date" })]).frame(width: interface.usesEnglish ? 135 : 72, height: 32).overlay { Text(interface["修改报销"]).font(.system(size: 13)).foregroundStyle(.blue).allowsHitTesting(false) }.padding(.trailing, 13)
            }
        }.frame(height: 46).background(Color.black.opacity(scheme == .dark ? 0.12 : 0.015)).overlay(alignment: .top) { Rectangle().fill(Color.primary.opacity(0.05)).frame(height: 0.5) }
    }
    private func claimRow(_ entry: LedgerEntry) -> some View {
        HStack(spacing: 8) {
            checkButton(selected: canSelect(entry) && state.selected.contains(entry.id),
                label: interface["选择报销账单"] + entry.note + Money.inputString(entry.amountMinor)) {
                toggle([entry.id])
            }.disabled(!canSelect(entry)).offset(y: -8)
            Button { state.detailIdentity = entry.claimListIdentity } label: {
                HStack(spacing: 5) {
                    VStack(alignment: .leading, spacing: 3) { Text((entry.isSplitGroupMember ? "组合付款 · " : "") + entry.category).font(.system(size: 13, weight: .semibold));Text(shortDate(entry.accountingDate) + (entry.note.isEmpty ? "" : " · " + entry.note)).font(.system(size: 10.5)).foregroundStyle(secondary).lineLimit(1) }
                    Spacer(minLength: 4)
                    VStack(alignment: .trailing, spacing: 3) { Text(moneyDisplay.amount(amount(entry))).font(.system(size: 14));Text(state.scopedBookIDs == nil ? accountName(for: entry) : bookName(for: entry) + " · " + accountName(for: entry)).font(.system(size: 10.5)).foregroundStyle(secondary).lineLimit(1) }
                }
            }.accessibilityLabel(entry.category + "、" + entry.note + "、" + moneyDisplay.amount(amount(entry)))
        }.padding(.horizontal, 12).frame(height: 50)
    }
    private func checkButton(selected: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { ZStack { Circle().stroke(Color.primary.opacity(0.7), lineWidth: 1).frame(width: 14, height: 14);if selected { Circle().fill(Color.blue).frame(width: 14, height: 14);Image(systemName: "checkmark").font(.system(size: 9, weight: .semibold)).foregroundStyle(.white) } }.frame(width: 14, height: 18) }.accessibilityLabel(label).accessibilityAddTraits(selected ? .isSelected : [])
    }
    private func toggle(_ ids: [UUID], month: Date? = nil) {
        let removes = month.map { state.selectedMonths.contains($0) } ?? ids.allSatisfy { state.selected.contains($0) }
        if removes { state.selected.subtract(ids) } else { state.selected.formUnion(ids) }
        if let month { if removes { state.selectedMonths.remove(month) } else { state.selectedMonths.insert(month) } }
        else { for entry in rows where ids.contains(entry.id) { if let month = Calendar.current.dateInterval(of: .month, for: entry.accountingDate)?.start { state.selectedMonths.remove(month) } } }
        state.allSelected = false;state.customAmount = nil
    }
    private func toggleAll() {
        state.allSelected.toggle()
        state.selected = state.allSelected ? Set(writableRows.map(\.id)) : []
        state.selectedMonths = state.allSelected
            ? Set(writableRows.compactMap { Calendar.current.dateInterval(of: .month, for: $0.accountingDate)?.start }) : []
        state.customAmount = nil
    }
    private func finish() { if let close { close() } else { dismiss() } }
    private func monthText(_ date: Date) -> String { let f = DateFormatter();f.locale = Locale(identifier: interface.usesEnglish ? "en_US" : "zh_CN");f.dateFormat = interface.usesEnglish ? "MMM yyyy" : "yyyy/MM";return f.string(from: date) }
    private func shortDate(_ date: Date) -> String { let f = DateFormatter();f.locale = Locale(identifier: interface.usesEnglish ? "en_US" : "zh_CN");f.dateFormat = interface.usesEnglish ? "MMM d" : "MM-dd";return f.string(from: date) }
    private func dateText(_ date: Date) -> String { LedgerClockDisplay.dated(date, pattern: interface.usesEnglish ? "MMM d, yyyy" : "yyyy年MM月dd日", uses24Hours: clockPreferences.uses24Hours, english: interface.usesEnglish) }
    private func switchToClaim(_ entry: LedgerEntry) {
        state.detailIdentity = nil
        state.selected = []
        state.selectedMonths = []
        state.allSelected = false
        state.targetAccountID = nil
        state.customAmount = nil
        state.confirmationSelection = nil
        guard let snapshot = store.switchToPendingReimbursement(entry) else {
            state.error = "账本或待报销账单已变化，请重新打开。"
            return
        }
        state.openingBookID = snapshot.bookID
        state.selected = snapshot.expenseIDs
        state.confirmationSelection = snapshot
        state.panel = "account"
    }
    private func beginConfirmation() {
        let ids = Set(selectedRows.map(\.id))
        guard ids == state.selected, let selection = store.captureReimbursementSelection(expenseIDs: ids, completed: state.completed) else {
            state.error = interface["所选报销账单已变化，请重新选择。"]
            return
        }
        state.confirmationSelection = selection
        if state.completed { state.confirms = true }
        else { state.panel = "account" }
    }

    private func commit(_ policy: ReimbursementRemainderPolicy? = nil) {
        guard allowsReimbursementWrites else {
            state.confirms = false; state.confirmsPartial = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                state.error = interface["当前账本已切换，请返回打开时的账本后再提交。"]
            }
            return
        }
        guard let selection = state.confirmationSelection,
              selection.completed == state.completed, selection.expenseIDs == Set(selectedRows.map(\.id)),
              selection == store.captureReimbursementSelection(expenseIDs: selection.expenseIDs, completed: selection.completed) else {
            state.confirms = false; state.confirmsPartial = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                state.error = interface["所选报销账单已变化，请重新核对后提交。"]
            }
            return
        }
        if !state.completed, selection.expenseIDs.count == 1, let amount = state.customAmount.flatMap(Money.parseMinorUnits), amount < selectedAmount, policy == nil { state.confirms = false;DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { state.confirmsPartial = true };return }
        state.confirmsPartial = false
        state.confirms = false
        let error: String?
        if state.completed { error = store.cancelReplicaReimbursement(expenseIDs: selection.expenseIDs, expectedSelection: selection) }
        else {
            error = store.applyReplicaBatchReimbursement(expenseIDs: selection.expenseIDs, accountID: state.targetAccountID, date: state.date, amountText: state.customAmount, remainderPolicy: policy ?? .closeRemainder, expectedSelection: selection)
        }
        if let error {
            // Let the confirmation dismiss before presenting its validation failure.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { state.error = error }
        } else { state.selected = [];state.selectedMonths = [];state.allSelected = false;state.customAmount = nil }
    }
}

private struct ReimbursementEditorView: View {
    @Environment(\.ledgerInterfaceText) private var interface
    @ObservedObject var store: LedgerStore
    @StateObject private var clockPreferences = LedgerClockPreferences()
    @StateObject private var draft: ReimbursementFormState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    let expenseID: UUID
    private let canCommit: (() -> Bool)?
    init(store: LedgerStore, expenseID: UUID, canCommit: (() -> Bool)? = nil) {
        self.store = store;self.expenseID = expenseID;self.canCommit = canCommit
        let source = store.entries.first { $0.id == expenseID }
        _draft = StateObject(wrappedValue: ReimbursementFormState(
            amountText: Money.inputString(store.remainingReimbursementMinor(for: expenseID)), accountID: source?.accountID,
            selection: store.captureReimbursementSelection(expenseIDs: [expenseID], completed: false)))
    }
    private var expense: LedgerEntry? { store.entries.first { $0.id == expenseID && $0.kind == .expense } }
    private var remaining: Int64 { store.remainingReimbursementMinor(for: expenseID) }
    private var card: Color { Color(white: scheme == .dark ? 0.11 : 1) }
    private var background: Color { Color(white: scheme == .dark ? 0.067 : 0.957) }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { dismiss() } label: { Image(systemName: "chevron.left").font(.system(size: 20)).frame(width: 34, height: 34).background(card, in: Circle()).overlay(Circle().stroke(Color.primary.opacity(0.06), lineWidth: 0.5)) }.accessibilityLabel(interface["取消报销"])
                Spacer()
                ReplicaSaveDisc(label: interface["保存报销"]) { requestSave() }.frame(width: 34, height: 34).disabled(expense == nil)
            }.padding(.horizontal, 8).frame(height: 50).overlay { Text(interface["报销"]).font(.system(size: 13, weight: .bold)).offset(y: -1).allowsHitTesting(false) }
            ScrollView {
                VStack(spacing: 7.5) {
                    if let expense {
                        ReplicaClaimSummary(store: store, expense: expense)
                        if let message = draft.inlineValidationMessage {
                            Text(interface[message]).font(.system(size: 12))
                                .foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 13).padding(.vertical, 8)
                                .background(card, in: RoundedRectangle(cornerRadius: 12))
                        }
                        VStack(spacing: 0) {
                            Button { draft.panel = "amount" } label: { row(interface["报销金额"]) { Text(draft.amountText).offset(x: 5);chevron.offset(x: 5) } }.accessibilityLabel(interface["设置报销金额"])
                            line
                            Button { draft.pendingDate = draft.date;draft.panel = "date" } label: { row(interface["报销时间"]) { Text(dateText(draft.date)).offset(x: 7);chevron.offset(x: 5) } }.accessibilityLabel(interface["设置报销时间"])
                            line
                            Button { draft.panel = "account" } label: { row(interface["入账账户"]) { Text(store.accounts.first { $0.id == draft.accountID }.map { $0.name + "(" + $0.displayType.title + ")" } ?? interface["不选择账户"]).font(.system(size: 13)).lineLimit(1).offset(x: 7);chevron.offset(x: 5) } }.accessibilityLabel(interface["选择报销入账账户"])
                        }.background(card, in: RoundedRectangle(cornerRadius: 20))
                        row(interface["报销备注"]) { TextField("", text: $draft.note).multilineTextAlignment(.trailing).overlay(alignment: .trailing) { if draft.note.isEmpty { Text(interface["请输入报销备注"]).font(.system(size: 12)).foregroundStyle(Color.primary.opacity(0.25)).allowsHitTesting(false) } }.accessibilityLabel(interface["报销备注"]) }.background(card, in: RoundedRectangle(cornerRadius: 20))
                    }
                }.padding(.horizontal, 13).padding(.top, -0.5).padding(.bottom, 15)
            }.scrollIndicators(.hidden)
        }.textFieldStyle(.plain).font(.system(size: 13.5)).frame(width: 616, height: 616).background(background).buttonStyle(.plain)
        .onChange(of: draft.amountText) { _ in draft.inlineValidationMessage = nil }
        .onChange(of: draft.accountID) { _ in draft.inlineValidationMessage = nil }
        .onChange(of: draft.date) { _ in draft.inlineValidationMessage = nil }
        .allowsHitTesting(draft.panel == nil).accessibilityHidden(draft.panel != nil)
        .overlay {
            if let panel = draft.panel {
                ZStack {
                    Color.black.opacity(0.3).contentShape(Rectangle()).onTapGesture { draft.panel = nil }
                    if panel == "amount" {
                        ReplicaAmountPanel(title: interface["金额"], initialText: draft.amountText, initialAccountID: nil, accounts: [], accountTitle: "", accent: Color(red: 1, green: 0.75, blue: 0.08), heading: interface["报销金额"], requiresAccount: false, close: { draft.panel = nil }) { text, _ in draft.amountText = text;draft.panel = nil;return nil }
                    } else if panel == "date" {
                        ReplicaDatePanel(date: $draft.pendingDate, close: { draft.panel = nil }, confirm: { draft.date = draft.pendingDate;draft.panel = nil })
                    } else if panel == "account" {
                        ReplicaAccountPanel(store: store, selectedID: draft.accountID, loanStyle: true, close: { draft.panel = nil }, add: {}) { id in draft.accountID = id;draft.panel = nil;return nil }
                    }
                }
            }
        }
        .alert(draft.confirmsPartial ? interface["自定义报销金额"] : interface["提示"], isPresented: Binding(get: { draft.validationMessage != nil || draft.confirmsPartial }, set: { if !$0 { draft.validationMessage = nil;draft.confirmsPartial = false } })) {
            if draft.confirmsPartial {
                Button(interface["留在待报销"]) { save(.keepPending) }
                Button(interface["直接报销"]) { save(.closeRemainder) }
                Button(interface["取消"], role: .cancel) { draft.confirmsPartial = false }
            } else { Button(interface["好"]) { draft.validationMessage = nil } }
        } message: {
            if draft.confirmsPartial {
                let difference = max(0, remaining - (Money.parseMinorUnits(draft.amountText) ?? 0))
                let differenceText = LedgerReimbursementDisplayOptions.partialDifferenceText(difference)
                Text(interface.format("检测到填写的金额低于账单应报销金额，是否将差额（%@）留在待报销，以便后续进行二次报销？", differenceText))
            } else {
                Text(interface[draft.validationMessage ?? ""])
            }
        }
        .background { ReplicaModalEscapeGuard(active: draft.validationMessage == nil && !draft.confirmsPartial) { if draft.panel != nil { draft.panel = nil } else { dismiss() } } }
    }
    private var line: some View { Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 0.5).padding(.leading, 15) }
    private var chevron: some View { Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.primary.opacity(0.35)) }
    private func row<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View { HStack(spacing: 5) { Text(title);Spacer(minLength: 15);content() }.padding(.horizontal, 15).frame(height: 42) }
    private func dateText(_ date: Date) -> String { LedgerClockDisplay.dated(date, pattern: interface.usesEnglish ? "MMM d, yyyy" : "yyyy-MM-dd", uses24Hours: clockPreferences.uses24Hours, english: interface.usesEnglish) }
    private func requestSave() {
        draft.inlineValidationMessage = nil
        guard let amount = Money.parseMinorUnits(draft.amountText), amount > 0 else { draft.validationMessage = interface["报销金额必须大于 0，最多输入两位小数。"];return }
        if amount < remaining { draft.confirmsPartial = true } else { save(.keepPending) }
    }
    private func save(_ policy: ReimbursementRemainderPolicy) {
        let fromPartialChoice = draft.confirmsPartial
        func showFailure(_ message: String) {
            if fromPartialChoice { draft.inlineValidationMessage = message }
            else { draft.validationMessage = message }
        }
        guard canCommit?() != false else {
            draft.confirmsPartial = false
            showFailure(interface["当前账本已切换，请返回打开时的账本后再提交。"])
            return
        }
        draft.confirmsPartial = false
        guard let selection = draft.selection else { showFailure("账单已变化，请刷新预览。"); return }
        if let message = store.applyReimbursement(expenseID: expenseID, amountText: draft.amountText, date: draft.date,
            accountID: draft.accountID, remainderPolicy: policy, note: draft.note, splitsPendingRemainder: true,
            expectedSelection: selection) { showFailure(message) }
        else { dismiss() }
    }
}

private struct ReplicaClaimSummary: View {
    @Environment(\.ledgerInterfaceText) private var interface
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @ObservedObject var store: LedgerStore
    let expense: LedgerEntry
    @Environment(\.colorScheme) private var scheme
    private var refunded: Decimal { store.exactRefundedMinor(for: expense.id) }
    var body: some View {
        HStack(alignment: .top, spacing: 7) {
            let category = store.categories.first { $0.id == expense.categoryID }
            ReplicaIcon(name: category.map(ReplicaAssets.categoryIcon) ?? ReplicaAssets.categoryNames[expense.category] ?? "餐饮", size: 15).foregroundStyle(.white).frame(width: 27, height: 27).background(Color(red: 1, green: 0.75, blue: 0.08), in: Circle()).padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                Text(expense.category).font(.system(size: 13, weight: .semibold))
                if !expense.note.isEmpty { Text(expense.note).font(.system(size: 10.5)).foregroundStyle(Color.primary.opacity(0.42)).lineLimit(1) }
                HStack(spacing: 3) {
                    Text([ReimbursementStatus.completed, .closed].contains(expense.reimbursementStatus) ? interface["已报销"] : interface["待报销"]).font(.system(size: 9, weight: .semibold)).padding(.horizontal, 3).padding(.vertical, 1).background(Color(red: 0.24, green: 0.4, blue: 0.45), in: RoundedRectangle(cornerRadius: 3))
                    if refunded > 0 { Text(interface["退款 "] + moneyDisplay.aggregateAmount(refunded)).font(.system(size: 9, weight: .semibold)).padding(.horizontal, 3).padding(.vertical, 1).background(Color.orange.opacity(0.4), in: RoundedRectangle(cornerRadius: 3)) }
                }
            }
            Spacer(minLength: 5)
            VStack(alignment: .trailing, spacing: 3) {
                HStack(spacing: 4) { if refunded > 0 { Text(moneyDisplay.amount(expense.amountMinor)).strikethrough().foregroundStyle(Color.primary.opacity(0.42)) };Text(moneyDisplay.aggregateAmount(max(0, Decimal(expense.amountMinor) - refunded))).foregroundStyle(Color(red: 1, green: 0.75, blue: 0.08)) }.font(.system(size: 14))
                Text(store.accountName(expense.accountID)).font(.system(size: 10.5)).foregroundStyle(Color.primary.opacity(0.42)).lineLimit(1)
            }
        }.padding(.horizontal, 13).padding(.vertical, 9).frame(height: 68, alignment: .top).background(Color(white: scheme == .dark ? 0.11 : 1), in: RoundedRectangle(cornerRadius: 20))
    }
}

private struct BalanceAdjustmentEditorView: View {
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @ObservedObject var store: LedgerStore
    @ObservedObject private var draft: BalanceAdjustmentDraft
    private let accountID: UUID

    init(store: LedgerStore, accountID: UUID) {
        self.store = store
        self.accountID = accountID
        _draft = ObservedObject(wrappedValue: BalanceAdjustmentDraft(
            currentBalanceMinor: store.balanceMinor(for: accountID)
        ))
    }

    private var account: LedgerAccount? {
        store.accounts.first(where: { $0.id == accountID && !$0.isArchived })
    }

    var body: some View {
        NavigationStack {
            Form {
                if let account {
                    Section("账户") {
                        LabeledContent("账户", value: account.name)
                        LabeledContent("当前余额", value: moneyDisplay.amount(store.balanceMinor(for: accountID)))
                    }
                    Section("调整后余额") {
                        TextField("余额（元）", text: $draft.targetBalanceText)
                            .textFieldStyle(.roundedBorder)
                            .accessibilityLabel("调整后的账户余额")
                        Text("支持负数余额。保存会在当前时间创建新的余额基准；更早的流水不改变这次调整，之后的流水继续累计。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Section("备注") {
                        TextField("例如：与银行对账", text: $draft.note)
                    }
                    if let message = draft.validationMessage {
                        Text(message)
                            .font(.callout)
                            .foregroundStyle(.red)
                    }
                } else {
                    Text("找不到可调整的账户。")
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("调整余额")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { store.activeSheet = nil }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .disabled(account == nil)
                }
            }
        }
    }

    private func save() {
        guard account != nil else { return }
        if let message = store.recordBalanceAdjustment(
            accountID: accountID,
            targetBalanceText: draft.targetBalanceText,
            note: draft.note
        ) {
            draft.validationMessage = message
        } else {
            store.activeSheet = nil
        }
    }
}

private struct EntryListView: View {
    @StateObject private var clockPreferences = LedgerClockPreferences()
    let entries: [LedgerEntry]
    @ObservedObject var store: LedgerStore
    var defaultAccountID: UUID? = nil
    var showsFilters = true
    var initialCategoryID: UUID? = nil
    var initialKind: EntryKind? = nil
    var initialPeriod: DateInterval? = nil
    let onAddEntry: () -> Void

    @StateObject private var viewState = EntryListViewState()

    private var filteredEntries: [LedgerEntry] {
        store.filterEntries(entries, query: viewState.searchText, kind: viewState.selectedKind,
                            accountID: viewState.selectedAccountID, period: viewState.dateFilter,
                            categoryID: viewState.selectedCategoryID, tagID: viewState.selectedTagID,
                            customStart: viewState.customStart, customEnd: viewState.customEnd,
                            amountQuery: viewState.amountQuery)
    }

    private var currentPresets: [LedgerFilterPreset] {
        store.savedFilters.filter { $0.bookID == store.activeBookID }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func saveCurrentPreset() {
        guard let bookID = store.activeBookID else { viewState.presetMessage = "请先选择账本。"; return }
        let preset = LedgerFilterPreset(bookID: bookID, name: viewState.presetName,
            query: viewState.searchText, amountQuery: viewState.amountQuery, kind: viewState.selectedKind,
            accountID: viewState.selectedAccountID, period: viewState.dateFilter,
            categoryID: viewState.selectedCategoryID, tagID: viewState.selectedTagID,
            customStart: viewState.customStart, customEnd: viewState.customEnd)
        if let error = store.saveFilter(preset) { viewState.presetMessage = error }
        else { viewState.presetName = ""; viewState.presetMessage = "筛选方案已保存。" }
    }

    private func applyPreset(_ preset: LedgerFilterPreset) {
        if let error = store.validateFilter(preset) { viewState.presetMessage = error; return }
        viewState.searchText = preset.query
        viewState.amountQuery = preset.amountQuery
        viewState.selectedKind = preset.kind
        viewState.selectedAccountID = preset.accountID
        viewState.dateFilter = preset.period
        viewState.selectedCategoryID = preset.categoryID
        viewState.selectedTagID = preset.tagID
        if let start = preset.customStart { viewState.customStart = start }
        if let end = preset.customEnd { viewState.customEnd = end }
        viewState.presetMessage = "已应用：\(preset.name)"
    }

    private var dayGroups: [EntryDayGroup] {
        let calendar = Calendar.current
        return Dictionary(grouping: filteredEntries) { calendar.startOfDay(for: $0.accountingDate) }
            .map { EntryDayGroup(date: $0.key, entries: $0.value.sorted { $0.accountingDate > $1.accountingDate }) }
            .sorted { $0.date > $1.date }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                TextField("搜索分类、备注或账户", text: $viewState.searchText)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 360)
                    .accessibilityLabel("搜索流水")
                if showsFilters {
                    Picker("类型", selection: $viewState.selectedKind) {
                        Text("全部类型").tag(Optional<EntryKind>.none)
                        ForEach(EntryKind.allCases) { kind in
                            Text(kind.title).tag(Optional(kind))
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(width: 130)
                    Button(viewState.batchMode ? "退出批量" : "批量编辑") {
                        viewState.batchMode.toggle()
                        viewState.selectedBatchIDs.removeAll()
                        viewState.batchMessage = nil
                    }
                }
                Spacer()
                Text("\(filteredEntries.count) 笔")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)

            if showsFilters {
                HStack(spacing: 12) {
                    Picker("账户", selection: $viewState.selectedAccountID) {
                        Text("全部账户").tag(Optional<UUID>.none)
                        ForEach(store.accounts.filter { store.showsHiddenAccountsAndBills || !$0.isHidden }.sorted { $0.sortOrder < $1.sortOrder }) { account in
                            Text(account.isArchived ? "\(account.name)（已归档）" : account.name).tag(Optional(account.id))
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(width: 200)
                    Picker("日期", selection: $viewState.dateFilter) {
                        ForEach(EntryDateFilter.allCases) { period in Text(period.title).tag(period) }
                    }
                    .pickerStyle(.menu)
                    .frame(width: 160)
                    Button("重置筛选") {
                        viewState.searchText = ""
                        viewState.selectedKind = nil
                        viewState.selectedAccountID = nil
                        viewState.dateFilter = .all
                        viewState.selectedCategoryID = nil
                        viewState.selectedTagID = nil
                        viewState.amountQuery = ""
                        viewState.customStart = Calendar.current.dateInterval(of: .month, for: Date())?.start ?? Date()
                        viewState.customEnd = Date()
                    }
                    Spacer()
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 14)

                HStack(spacing: 12) {
                    Picker("分类", selection: $viewState.selectedCategoryID) {
                        Text("全部分类").tag(Optional<UUID>.none)
                        ForEach(store.categories.sorted { $0.sortOrder < $1.sortOrder }) { category in
                            Text("\(category.kind.title) · \(store.categoryDisplayName(for: category))\(category.isArchived ? "（已归档）" : "")")
                                .tag(Optional(category.id))
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(width: 220)
                    Picker("标签", selection: $viewState.selectedTagID) {
                        Text("全部标签").tag(Optional<UUID>.none)
                        ForEach(store.tags.sorted { $0.sortOrder < $1.sortOrder }) { tag in
                            Text(tag.name).tag(Optional(tag.id))
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(width: 180)
                    Spacer()
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 14)

                HStack(spacing: 12) {
                    TextField("金额包含（元）", text: $viewState.amountQuery)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 180)
                        .accessibilityLabel("金额包含")
                    Text("按账单金额匹配，如 10 或 10.50。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 14)

                HStack(spacing: 12) {
                    TextField("筛选方案名称", text: $viewState.presetName)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 180)
                    Button("保存筛选") { saveCurrentPreset() }
                    Menu("已保存方案") {
                        if currentPresets.isEmpty { Text("暂无保存方案") }
                        ForEach(currentPresets) { preset in
                            Menu(preset.name) {
                                Button("应用") { applyPreset(preset) }
                                Button("删除", role: .destructive) {
                                    if let error = store.deleteFilter(preset.id) { viewState.presetMessage = error }
                                    else { viewState.presetMessage = "筛选方案已删除。" }
                                }
                            }
                        }
                    }
                    Spacer()
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 8)
                if let message = store.filterStorageMessage ?? viewState.presetMessage {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 24)
                        .padding(.bottom, 8)
                }

                if viewState.batchMode {
                    HStack(spacing: 12) {
                        Button("选择当前结果") { viewState.selectedBatchIDs = Set(filteredEntries.map(\.id)) }
                        Button("清空选择") { viewState.selectedBatchIDs.removeAll() }
                        Text("已选 \(viewState.selectedBatchIDs.count) 笔")
                            .font(.caption)
                        TextField("新备注（留空清除）", text: $viewState.batchNote)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 180)
                        Button("应用备注") {
                            if let error = store.batchUpdateNotes(entryIDs: viewState.selectedBatchIDs, note: viewState.batchNote) {
                                viewState.batchMessage = error
                            } else {
                                viewState.selectedBatchIDs.removeAll()
                                viewState.batchMessage = "备注已批量更新。"
                            }
                        }
                        .disabled(viewState.selectedBatchIDs.isEmpty)
                        Spacer()
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 8)
                    HStack(spacing: 12) {
                        Picker("标签", selection: $viewState.batchTagID) {
                            Text("请选择标签").tag(Optional<UUID>.none)
                            ForEach(store.tags.sorted { $0.sortOrder < $1.sortOrder }) { tag in
                                Text(tag.name).tag(Optional(tag.id))
                            }
                        }
                        .pickerStyle(.menu)
                        .frame(width: 200)
                        Button("添加标签") { updateBatchTag(adding: true) }
                            .disabled(viewState.selectedBatchIDs.isEmpty || viewState.batchTagID == nil)
                        Button("移除标签") { updateBatchTag(adding: false) }
                            .disabled(viewState.selectedBatchIDs.isEmpty || viewState.batchTagID == nil)
                        Menu("统计选项") {
                            Button("不计入收支") { updateBatchFlags(incomeExpense: true, budget: nil) }
                            Button("计入收支") { updateBatchFlags(incomeExpense: false, budget: nil) }
                            Divider()
                            Button("不计入预算") { updateBatchFlags(incomeExpense: nil, budget: true) }
                            Button("计入预算") { updateBatchFlags(incomeExpense: nil, budget: false) }
                            Text("预算标记影响月预算统计")
                        }
                        .disabled(viewState.selectedBatchIDs.isEmpty)
                        Spacer()
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 8)
                    HStack(spacing: 12) {
                        Picker("目标分类", selection: $viewState.batchCategoryID) {
                            Text("请选择分类").tag(Optional<UUID>.none)
                            ForEach(store.categories.filter { category in
                                !category.isArchived && (category.kind == .expense || category.kind == .income)
                                    && (category.parentID == nil || store.categories.contains { $0.id == category.parentID && !$0.isArchived })
                            }.sorted { $0.sortOrder < $1.sortOrder }) { category in
                                Text("\(category.kind.title) · \(store.categoryDisplayName(for: category))").tag(Optional(category.id))
                            }
                        }
                        .pickerStyle(.menu)
                        .frame(width: 240)
                        Button("应用分类") { updateBatchCategory() }
                            .disabled(viewState.selectedBatchIDs.isEmpty || viewState.batchCategoryID == nil)
                        Text("仅支持同一收支类型。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 8)
                    HStack(spacing: 12) {
                        DatePicker("日期和时间", selection: $viewState.batchDate, displayedComponents: [.date, .hourAndMinute])
                            .environment(\.locale, LedgerClockDisplay.inputLocale(uses24Hours: clockPreferences.uses24Hours))
                        Button("应用日期") { updateBatchDate() }
                            .disabled(viewState.selectedBatchIDs.isEmpty)
                        Text("日期跨过余额基准时可能改变账户余额。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 8)
                    HStack(spacing: 12) {
                        Picker("目标账户", selection: $viewState.batchAccountID) {
                            Text("请选择账户").tag(Optional<UUID>.none)
                            ForEach(store.selectableAccounts()) { account in
                                Text(account.name).tag(Optional(account.id))
                            }
                        }
                        .pickerStyle(.menu)
                        .frame(width: 200)
                        Button("应用账户") { updateBatchAccount() }
                            .disabled(viewState.selectedBatchIDs.isEmpty || viewState.batchAccountID == nil)
                        Text("仅限单账户收支；余额重算，优惠账户不变。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 8)
                    Text(viewState.batchMessage ?? "退款、报销及余额调整等关联记录请逐笔处理。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 24)
                        .padding(.bottom, 8)
                }

                if viewState.dateFilter == .custom {
                    HStack(spacing: 12) {
                        DatePicker("开始", selection: $viewState.customStart, displayedComponents: .date)
                        DatePicker("结束", selection: $viewState.customEnd, displayedComponents: .date)
                        if Calendar.current.startOfDay(for: viewState.customStart) > Calendar.current.startOfDay(for: viewState.customEnd) {
                            Text("开始日期不能晚于结束日期。")
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 14)
                }
            }

            if filteredEntries.isEmpty {
                EmptyStateView(
                    title: entries.isEmpty ? "还没有流水" : "没有匹配的流水",
                    message: entries.isEmpty ? "记下第一笔后，这里会按日期整理账户活动。" : "试试其他关键词或筛选条件。",
                    symbol: entries.isEmpty ? "list.bullet.rectangle" : "magnifyingglass",
                    actionTitle: entries.isEmpty ? "记一笔" : nil,
                    action: entries.isEmpty ? onAddEntry : nil
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(dayGroups) { group in
                        Section {
                            ForEach(group.entries) { entry in
                                HStack(spacing: 10) {
                                    if viewState.batchMode {
                                        Toggle("选择\(store.entryTitle(entry))", isOn: Binding(
                                            get: { viewState.selectedBatchIDs.contains(entry.id) },
                                            set: { selected in
                                                if selected { viewState.selectedBatchIDs.insert(entry.id) }
                                                else { viewState.selectedBatchIDs.remove(entry.id) }
                                            }
                                        ))
                                        .labelsHidden()
                                    }
                                    EntryRow(entry: entry, store: store) {
                                        store.activeSheet = .entry(entry.id, defaultAccountID)
                                    } onDelete: {
                                        store.pendingDeleteID = entry.id
                                    }
                                    .allowsHitTesting(!viewState.batchMode)
                                }
                                .padding(.vertical, 5)
                            }
                        } header: {
                            Text(group.date.formatted(date: .complete, time: .omitted))
                                .font(.subheadline.weight(.medium))
                        }
                    }
                }
                .listStyle(.inset)
            }
        }
        .onAppear {
            guard !viewState.appliedInitialFilter else { return }
            viewState.appliedInitialFilter = true
            viewState.selectedCategoryID = initialCategoryID
            viewState.selectedKind = initialKind
            if let initialPeriod {
                viewState.dateFilter = .custom
                viewState.customStart = initialPeriod.start
                viewState.customEnd = Calendar.current.date(byAdding: .day, value: -1, to: initialPeriod.end)!
            }
        }
        .onChange(of: store.activeBookID) { _ in
            viewState.selectedAccountID = nil
            viewState.selectedKind = nil
            viewState.dateFilter = .all
            viewState.searchText = ""
            viewState.selectedCategoryID = nil
            viewState.selectedTagID = nil
            viewState.amountQuery = ""
            viewState.presetName = ""
            viewState.presetMessage = nil
            viewState.batchMode = false
            viewState.selectedBatchIDs.removeAll()
            viewState.batchTagID = nil
            viewState.batchCategoryID = nil
            viewState.batchDate = Date()
            viewState.batchAccountID = nil
            viewState.batchMessage = nil
            viewState.customStart = Calendar.current.dateInterval(of: .month, for: Date())?.start ?? Date()
            viewState.customEnd = Date()
        }
        .onChange(of: store.showsHiddenAccountsAndBills) { shows in
            if !shows, let id = viewState.selectedAccountID,
               store.accounts.contains(where: { $0.id == id && $0.isHidden }) {
                viewState.selectedAccountID = nil
            }
        }
        .onChange(of: filteredEntries.map(\.id)) { ids in
            viewState.selectedBatchIDs.formIntersection(Set(ids))
        }
    }

    private func updateBatchTag(adding: Bool) {
        guard let tagID = viewState.batchTagID else { return }
        if let error = store.batchUpdateTag(entryIDs: viewState.selectedBatchIDs, tagID: tagID, adding: adding) {
            viewState.batchMessage = error
        } else {
            viewState.selectedBatchIDs.removeAll()
            viewState.batchMessage = adding ? "标签已批量添加。" : "标签已批量移除。"
        }
    }

    private func updateBatchCategory() {
        guard let categoryID = viewState.batchCategoryID else { return }
        if let error = store.batchUpdateCategory(entryIDs: viewState.selectedBatchIDs, categoryID: categoryID) {
            viewState.batchMessage = error
        } else {
            viewState.selectedBatchIDs.removeAll()
            viewState.batchMessage = "分类已批量更新。"
        }
    }

    private func updateBatchFlags(incomeExpense: Bool?, budget: Bool?) {
        if let error = store.batchUpdateExclusions(entryIDs: viewState.selectedBatchIDs,
                                                   excludeIncomeExpense: incomeExpense, excludeBudget: budget) {
            viewState.batchMessage = error
        } else {
            viewState.selectedBatchIDs.removeAll()
            viewState.batchMessage = "统计选项已批量更新。"
        }
    }

    private func updateBatchDate() {
        if let error = store.batchUpdateDate(entryIDs: viewState.selectedBatchIDs, date: viewState.batchDate) {
            viewState.batchMessage = error
        } else {
            viewState.selectedBatchIDs.removeAll()
            viewState.batchMessage = "日期已批量更新。"
        }
    }

    private func updateBatchAccount() {
        guard let accountID = viewState.batchAccountID else { return }
        if let error = store.batchUpdateAccount(entryIDs: viewState.selectedBatchIDs, accountID: accountID) {
            viewState.batchMessage = error
        } else {
            viewState.selectedBatchIDs.removeAll()
            viewState.batchMessage = "账户已批量更新。"
        }
    }
}

private struct EntryDayGroup: Identifiable {
    let date: Date
    let entries: [LedgerEntry]
    var id: Date { date }
}

@MainActor private final class TransferDiscountRowState: ObservableObject {
    @Published var selectedDetail: LedgerSearchEntryIdentity?
}

struct TransferDiscountRow: View {
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @Environment(\.ledgerAppearance) private var appearance
    let entry: LedgerEntry
    @ObservedObject var store: LedgerStore
    var compact = false
    var replicaStyle = false
    var kind: ReplicaTransferDerivedKind = .discount
    var grouped = false
    private var amount: Int64 { kind == .fee ? entry.feeMinor : entry.discountMinor }
    private var displayAmount: String { kind == .fee ? moneyDisplay.entryFee(entry) : moneyDisplay.entryDiscount(entry) }
    private var accountID: UUID? { kind == .fee ? entry.feeAccountID ?? entry.fromAccountID : entry.discountAccountID }
    private var accent: Color { kind == .fee ? appearance.expenseColor : appearance.incomeColor }
    private var prefix: String { kind == .fee ? "-" : "+" }
    @StateObject private var state = TransferDiscountRowState()

    var body: some View {
        Button { state.selectedDetail = store.activeDetailIdentity(for: entry) } label: {
            if replicaStyle {
                HStack(spacing: 9) {
                    ReplicaIcon(name: "转账", size: 20).foregroundStyle(.white).frame(width: 26, height: 26).background(accent, in: Circle()).replicaSystemIcon(kind == .fee ? "手续费" : "优惠")
                    VStack(alignment: .leading, spacing: 3) {
                        Text(kind.title).font(.system(size: 12, weight: .semibold))
                        Text("转账").font(.system(size: 10)).foregroundStyle(Color.primary.opacity(0.4))
                    }
                    Spacer(minLength: 4)
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(moneyDisplay.direction(prefix, amount: displayAmount)).font(.system(size: 12, weight: .medium)).foregroundStyle(appearance.billAmountColor(accent))
                        Text(store.accountName(accountID)).font(.system(size: 10)).foregroundStyle(Color.primary.opacity(0.4)).lineLimit(1)
                    }
                }.padding(.leading, 14).padding(.trailing, 9).padding(.vertical, 9).background(grouped ? Color.clear : Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 12)).contentShape(Rectangle())
            } else if compact {
                HStack {
                    Text(kind.title)
                    Text("收入").foregroundStyle(.secondary)
                    Spacer()
                    Text(moneyDisplay.direction(prefix, amount: displayAmount)).monospacedDigit().foregroundStyle(appearance.billAmountColor(accent))
                }.font(.caption).contentShape(Rectangle())
            } else {
              HStack(spacing: 12) {
                Image(systemName: "arrow.down.left.circle.fill")
                    .font(.title3).foregroundStyle(accent)
                    .frame(width: 38, height: 38)
                    .background(accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 4) {
                    Text(kind.title).font(.body.weight(.medium))
                    Text(store.accountName(accountID))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Text(moneyDisplay.direction(prefix, amount: displayAmount))
                    .font(.body.weight(.semibold)).monospacedDigit().foregroundStyle(appearance.billAmountColor(accent))
              }.contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .sheet(item: $state.selectedDetail) { identity in
            ReplicaTransferDerivedDetail(store: store, entryID: identity.entryID, kind: kind,
                canCommit: { store.entryInActiveBook(for: identity) != nil },
                close: { state.selectedDetail = nil })
        }
        .onChange(of: store.activeBookID) { bookID in
            if state.selectedDetail?.bookID != bookID { state.selectedDetail = nil }
        }
    }
}

private struct EntryRow: View {
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @Environment(\.ledgerAppearance) private var appearance
    @StateObject private var clockPreferences = LedgerClockPreferences()
    let entry: LedgerEntry
    @ObservedObject var store: LedgerStore
    let onEdit: () -> Void
    let onDelete: () -> Void

    private var tint: Color {
        switch entry.kind {
        case .expense: return appearance.expenseColor
        case .income, .refund: return appearance.incomeColor
        case .transfer: return .accentColor
        case .balanceAdjustment: return .purple
        }
    }

    private var icon: String {
        switch entry.kind {
        case .expense: return "arrow.up.right.circle.fill"
        case .income: return "arrow.down.left.circle.fill"
        case .transfer: return "arrow.left.arrow.right.circle.fill"
        case .refund: return "arrow.uturn.backward.circle.fill"
        case .balanceAdjustment: return "slider.horizontal.3"
        }
    }

    private var amountLabel: String {
        switch entry.kind {
        case .expense: return moneyDisplay.entryAmount(entry, directionRequested: entry.isReimbursable ? "" : "−")
        case .income, .refund: return moneyDisplay.entryAmount(entry, directionRequested: "+")
        case .transfer: return moneyDisplay.amount(entry.amountMinor)
        case .balanceAdjustment: return "调整至 \(moneyDisplay.amount(entry.amountMinor))"
        }
    }

    private var reimbursementLabel: String? {
        guard entry.kind == .expense else { return nil }
        switch entry.reimbursementStatus {
        case .none: return nil
        case .pending: return "待报销"
        case .partial: return "部分报销"
        case .completed: return "已报销"
        case .closed: return "已结案"
        case .refunded: return "已退款"
        }
    }

    private var isReimbursementIncome: Bool {
        entry.kind == .income && entry.sourceExpenseID != nil
            && store.entries.contains { $0.id == entry.sourceExpenseID && $0.kind == .expense }
    }

    private var isBalanceAdjustment: Bool {
        entry.kind == .balanceAdjustment
    }

    private var expenseAccountLabel: String {
        (entry.isSplitGroupMember ? "组合付款 · " : "") + store.accountName(entry.accountID)
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(tint)
                .frame(width: 38, height: 38)
                .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 11))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    Text(store.entryTitle(entry))
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                    Text(entry.kind.title)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(tint)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(tint.opacity(0.10), in: Capsule())
                }
                HStack(spacing: 6) {
                    Text(LedgerClockDisplay.clock(entry.accountingDate, uses24Hours: clockPreferences.uses24Hours))
                    if !entry.note.isEmpty { Text("· \(entry.note)").lineLimit(1) }
                    if entry.kind == .expense || entry.kind == .income || entry.kind == .refund || entry.kind == .balanceAdjustment {
                        Text("· \(entry.kind == .expense ? expenseAccountLabel : store.accountName(entry.accountID))").lineLimit(1)
                    }
                    if entry.kind == .transfer && entry.feeMinor > 0 {
                        Text("· 手续费 \(moneyDisplay.entryFee(entry))")
                    }
                    if entry.discountMinor > 0 {
                        Text("· 优惠 \(moneyDisplay.entryDiscount(entry))")
                    }
                    if entry.excludeFromIncomeExpense { Text("· 不计收支") }
                    if entry.excludeFromBudget { Text("· 不计预算") }
                    if let reimbursementLabel { Text("· \(reimbursementLabel)") }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Text(amountLabel)
                .font(.body.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(appearance.billAmountColor(tint))
        }
        .contentShape(Rectangle())
        .onTapGesture { if !isReimbursementIncome && !isBalanceAdjustment { onEdit() } }
        .contextMenu {
            if !isReimbursementIncome && !isBalanceAdjustment { Button("编辑", action: onEdit) }
            Button("删除…", role: .destructive, action: onDelete)
        }
    }
}

private struct BalanceCard: View {
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Label("净资产", systemImage: "creditcard")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.largeTitle.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(.tint)
        }
        .frame(maxWidth: .infinity, minHeight: 126, alignment: .leading)
        .padding(20)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.primary.opacity(0.06)))
    }
}

private struct MetricCard: View {
    let title: String
    let value: String
    let symbol: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Label(title, systemImage: symbol)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title2.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity, minHeight: 126, alignment: .leading)
        .padding(20)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.primary.opacity(0.06)))
    }
}

private struct AccountCard: View {
    let name: String
    let balance: String

    var body: some View {
        HStack(spacing: 13) {
            Image(systemName: "building.columns.fill")
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 42, height: 42)
                .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 5) {
                Text(name).font(.headline).lineLimit(1)
                Text(balance).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).stroke(Color.primary.opacity(0.06)))
        .contentShape(RoundedRectangle(cornerRadius: 15))
    }
}

private struct SectionHeader: View {
    let title: String
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        HStack {
            Text(title).font(.title3.weight(.semibold))
            Spacer()
            Button(actionTitle, action: action).buttonStyle(.link)
        }
    }
}

private struct EmptyStateView: View {
    let title: String
    let message: String
    let symbol: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 30, weight: .regular))
                .foregroundStyle(.secondary)
                .padding(.bottom, 3)
            Text(title).font(.headline)
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .padding(.top, 4)
            }
        }
        .padding(24)
    }
}

@MainActor private final class TransferPanelState: ObservableObject {
    @Published var showsBooks = false
    @Published var showsCurrency = false
    @Published var pendingCurrency: String?
    @Published var showsImages = false
    @Published var showsFee = false
    @Published var showsDiscount = false
    @Published var showsMarks = false
    @Published var showsAdvanced = false
    @Published var showsPreferences = false
    @Published var showsAccountReminder = false
    @Published var editPreview: LedgerStore.ExpenseEditPreview?
    @Published var repeatAfterPreview = false
    @Published var userSelectedAccount = false
    @Published var showsDate = false
    @Published var pendingDate = Date()
    @Published var showsRemark = false
    @Published var showsCategorySettings = false
    @Published var taxonomyShowsTags = false
    @Published var taxonomyFixedKind: EntryKind?
    @Published var categoryParentID: UUID?
    @Published var showsTags = false
    @Published var accountTarget: String?
    @Published var accountQuery = ""
    @Published var showsAccountManagement = false
    @Published var showsAccountSort = false
    @Published var initializedTransfer = false
    @Published var amountFocusRequest = 0
    var taxonomyReturnBookID: UUID?
    @Published var editingNote = false
}

struct EntryEditorView: View {
    @Environment(\.ledgerInterfaceText) private var interface
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @Environment(\.ledgerAppearance) private var appearance
    @Environment(\.ledgerNumberFonts) private var numberFonts
    @ObservedObject var store: LedgerStore
    @StateObject private var draft: EntryDraft
    @StateObject private var preferences: RecordPreferences
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    private var entryID: UUID? { draft.editingEntryID }
    private let defaultAccountID: UUID?
    private let allowsAutomaticAccountRecommendation: Bool
    private let allowsLastRecordKindMemory: Bool
    @StateObject private var assetEntrySessionState: LedgerAssetEntrySessionState
    @StateObject private var currencySessionState: LedgerRecordCurrencySessionState
    private var assetEntrySession: LedgerAssetEntrySession { assetEntrySessionState.session }
    private let repaymentMode: Bool
    private let loanPaymentAccountID: UUID?
    private let isTemplateEditor: Bool
    private let templateEditingID: UUID?
    private let appliedTemplateID: UUID?
    private let templateRecordSavedAction: ((LedgerTemplateSaveDestination) -> Void)?
    private let externalCloseAction: (() -> Void)?
    private let externalSaveAction: ((UUID?) -> Void)?
    private let copiedSourceBookID: UUID?
    private let templateSourceBookID: UUID?
    private let canCommit: (() -> Bool)?
    private let onCrossBookRepeat: ((UUID) -> Void)?
    private let onCrossBookSave: ((LedgerSearchEntryIdentity) -> Void)?
    private let templateApplicationUnavailableMessage: String?
    @StateObject private var templatePresentation: EntryTemplatePresentationState
    private var transferActionTitle: String { loanPaymentAccountID.flatMap { id in store.accounts.first { $0.id == id } }.map { $0.displayType.usesDebtBalance ? "还款" : "收款" } ?? "还款" }
    @FocusState private var amountFocused: Bool
    @FocusState private var modalTextFocused: Bool
    @FocusState private var noteFocused: Bool

    private var entryCommitUnavailableMessage: String? {
        if draft.hasSameTransferAccount { return "转出与转入账户须不同。" }
        if let canCommit, !canCommit() {
            return onCrossBookRepeat == nil
                ? "此资产会话已不可修改，请回到原账本后重试，或关闭并重新打开。"
                : "账单所在账本已变化，请重新打开该账单。"
        }
        if canCommit != nil, onCrossBookRepeat == nil, let target = draft.targetBookID, target != store.activeBookID {
            return "此资产会话已不可修改，请回到原账本后重试，或关闭并重新打开。"
        }
        if let message = templateApplicationUnavailableMessage { return message }
        if let origin = draft.templateDraftOrigin, origin.bookID != store.activeBookID {
            return LedgerTemplateDraftOrigin.bookMismatchMessage
        }
        return ReplicaEntryCopyPolicy.commitUnavailableReason(
            copiedSourceBookID: copiedSourceBookID, activeBookID: store.activeBookID,
            targetBookID: draft.targetBookID)
            ?? LedgerTemplateUIPolicy.commitUnavailableReason(templateSourceBookID: templateSourceBookID,
                activeBookID: store.activeBookID, targetBookID: draft.targetBookID)
    }

    private var recordCategories: [LedgerCategory] {
        let bookID = draft.templateDraftOrigin?.bookID ?? draft.targetBookID
        return (bookID.map { store.categories(in: $0) } ?? store.categories).filter(\.isOrdinaryEntryCategory)
    }
    private var recordBook: LedgerBook? {
        let id = draft.templateDraftOrigin?.bookID ?? draft.targetBookID ?? store.activeBookID
        return store.books.first { $0.id == id }
    }
    private var isExternalEntry: Bool { draft.externalURLBookID != nil }

    private var entryAccent: Color {
        switch draft.kind {
        case .income: return appearance.incomeColor
        case .transfer: return Color(red: 1, green: 189.0/255, blue: 32.0/255)
        default: return appearance.expenseColor
        }
    }
    @StateObject private var transferPanelState = TransferPanelState()

    init(store: LedgerStore, entryID: UUID?, defaultAccountID: UUID?, initialDate: Date? = nil, refundSourceID: UUID? = nil, templateID: UUID? = nil, isTemplateEditor: Bool = false, templateEditingID: UUID? = nil, initialKind requestedKind: EntryKind? = nil, repaymentAccountID: UUID? = nil, initialRepaymentAmountMinor: Int64? = nil, loanPaymentAccountID: UUID? = nil, initialDraft: EntryDraft? = nil, onExternalClose: (() -> Void)? = nil, onExternalSave: ((UUID?) -> Void)? = nil, copiedSourceBookID: UUID? = nil, templateSourceBookID: UUID? = nil, onTemplateRecordSaved: ((LedgerTemplateSaveDestination) -> Void)? = nil, canCommit: (() -> Bool)? = nil, onCrossBookRepeat: ((UUID) -> Void)? = nil, onCrossBookSave: ((LedgerSearchEntryIdentity) -> Void)? = nil) {
        self.store = store
        self.defaultAccountID = defaultAccountID
        self.isTemplateEditor = isTemplateEditor
        self.templateEditingID = templateEditingID
        let invalidTemplateApplication = templateID != nil && !isTemplateEditor && (initialDraft == nil || templateSourceBookID == nil)
        self.templateSourceBookID = isTemplateEditor ? nil : templateSourceBookID
        self.templateApplicationUnavailableMessage = invalidTemplateApplication ? "此模板草稿暂不可用，请关闭后重新选择模板。" : nil
        self.appliedTemplateID = isTemplateEditor || invalidTemplateApplication ? nil : templateID
        self.templateRecordSavedAction = onTemplateRecordSaved
        self.externalCloseAction = onExternalClose
        self.externalSaveAction = onExternalSave
        self.copiedSourceBookID = copiedSourceBookID
        self.canCommit = canCommit
        self.onCrossBookRepeat = onCrossBookRepeat
        self.onCrossBookSave = onCrossBookSave
        self.repaymentMode = repaymentAccountID != nil && entryID == nil && templateID == nil && !isTemplateEditor
        self.loanPaymentAccountID = loanPaymentAccountID
        self.allowsAutomaticAccountRecommendation = (initialDraft == nil || isTemplateEditor) && entryID == nil && templateID == nil && (!isTemplateEditor || templateEditingID == nil) && defaultAccountID == nil
        let allowsKindMemory = entryID == nil && templateID == nil && !isTemplateEditor && templateEditingID == nil
            && initialDraft == nil && requestedKind == nil && refundSourceID == nil
            && repaymentAccountID == nil && initialRepaymentAmountMinor == nil && loanPaymentAccountID == nil
            && defaultAccountID == nil && onExternalClose == nil && onExternalSave == nil
        self.allowsLastRecordKindMemory = allowsKindMemory
        let recordPreferences = RecordPreferences()
        let isFreshOrdinaryCurrencyFactory = entryID == nil && templateID == nil && !isTemplateEditor
            && templateEditingID == nil && initialDraft == nil && refundSourceID == nil
            && repaymentAccountID == nil && initialRepaymentAmountMinor == nil && loanPaymentAccountID == nil
            && onExternalClose == nil && onExternalSave == nil && copiedSourceBookID == nil
            && templateSourceBookID == nil && canCommit == nil
        var currencySession = LedgerRecordCurrencySession(
            origin: isFreshOrdinaryCurrencyFactory ? .ordinaryFactory : .retainedContext,
            openedBookID: store.activeBookID,
            options: .init(values: .init(mode: recordPreferences.values.recordCurrencySelectionMode,
                defaultCode: recordPreferences.values.defaultRecordCurrencyCode,
                enabledCodes: recordPreferences.values.enabledCurrencyCodes,
                currencyListOrder: recordPreferences.values.currencyListOrder)))
        let assetEntrySession = LedgerAssetEntrySession(
            assetsEnabledAtOpening: recordPreferences.values.assetsEnabled, isOrdinaryNew: allowsKindMemory)
        _assetEntrySessionState = StateObject(wrappedValue: LedgerAssetEntrySessionState(session: assetEntrySession))
        _preferences = StateObject(wrappedValue: recordPreferences)
        let templateEditDraft = isTemplateEditor ? initialDraft : nil
        let contextualKind = entryID.flatMap { id in store.entries.first(where: { $0.id == id })?.kind } ?? templateEditDraft?.kind ?? (loanPaymentAccountID == nil ? requestedKind ?? (refundSourceID == nil ? .expense : .refund) : .transfer)
        let preferredInitialKind = allowsKindMemory
            ? (LedgerEntryUIPolicy.rememberedKind(enabled: recordPreferences.values.remembersLastRecordKind ?? false,
                lastRawValue: recordPreferences.values.lastRecordKind) ?? contextualKind)
            : contextualKind
        let initialKind = assetEntrySession.keepsInitialKind(isTransfer: preferredInitialKind == .transfer)
            ? preferredInitialKind : contextualKind
        let initialDraftToUse: EntryDraft
        if let initialDraft {
            initialDraftToUse = initialDraft
        } else if invalidTemplateApplication {
            // Required StateObject storage only; unavailable UI below never exposes or saves it.
            // Do not invoke the ordinary Store factory as a fallback for a failed template.
            initialDraftToUse = EntryDraft(kind: .expense, accounts: [], editing: nil)
        } else {
            initialDraftToUse = self.repaymentMode
                ? store.makeRepaymentDraft(accountID: repaymentAccountID!, initialAmountMinor: initialRepaymentAmountMinor)
                : store.makeDraft(kind: initialKind, editing: entryID, defaultAccountID: defaultAccountID)
        }
        let kind = initialDraftToUse.kind
        if initialDraft == nil && !invalidTemplateApplication {
            if entryID == nil && templateID == nil && !isTemplateEditor && kind == .transfer && !self.repaymentMode && loanPaymentAccountID == nil {
                initialDraftToUse.fromAccountID = defaultAccountID
                initialDraftToUse.toAccountID = nil
                initialDraftToUse.feeAccountID = nil
                initialDraftToUse.discountAccountID = nil
            }
            if let id = loanPaymentAccountID, let account = store.accounts.first(where: { $0.id == id && $0.kind == .loan }) {
                initialDraftToUse.fromAccountID = account.displayType.usesDebtBalance ? nil : id
                initialDraftToUse.toAccountID = account.displayType.usesDebtBalance ? id : nil
                initialDraftToUse.feeAccountID = nil
                initialDraftToUse.discountAccountID = nil
            }
            if entryID == nil, let refundSourceID {
                initialDraftToUse.sourceExpenseID = refundSourceID
                if let source = store.entries.first(where: { $0.id == refundSourceID }) {
                    initialDraftToUse.amountText = Money.inputString(store.remainingRefundMinor(for: source.id))
                    if let accountID = source.accountID, source.retainsPosting(to: accountID) {
                        initialDraftToUse.accountID = accountID
                    }
                }
            }
            if entryID == nil, let initialDate { initialDraftToUse.date = initialDate }
            if entryID == nil && initialDate == nil, let referenceDate = ReplicaPreviewClock.referenceDate { initialDraftToUse.date = referenceDate }
            if entryID == nil {
                let available = store.ordinaryEntryCategories.filter { $0.kind == kind && !$0.isArchived }
                if !available.contains(where: { $0.name == initialDraftToUse.category }),
                   let first = available.filter({ $0.parentID == nil }).sorted(by: { $0.sortOrder < $1.sortOrder }).first {
                    initialDraftToUse.category = first.name
                }
            }
            if entryID == nil && templateID == nil && (!isTemplateEditor || templateEditingID == nil) && defaultAccountID == nil && (kind == .expense || kind == .income) {
                initialDraftToUse.accountID = recordPreferences.recommendedAccount(store, kind: kind, category: initialDraftToUse.category, fallback: initialDraftToUse.accountID)
            }
        }
        if let code = currencySession.proposal(trigger: .factory, kind: initialDraftToUse.kind.rawValue,
            currentCode: initialDraftToUse.currencyCode,
            amountIsEmpty: initialDraftToUse.amountText.isEmpty && initialDraftToUse.pendingAmountOperation == nil
                && initialDraftToUse.firstAmountMinor == nil
                && Money.parseMinorUnits(initialDraftToUse.feeText) == 0 && Money.parseMinorUnits(initialDraftToUse.discountText) == 0,
            isSplit: initialDraftToUse.isSplitPayment, activeBookID: store.activeBookID,
            targetBookID: initialDraftToUse.targetBookID,
            accountCode: store.accounts.first(where: { $0.id == (kind == .transfer ? initialDraftToUse.fromAccountID : initialDraftToUse.accountID) })?.currencyCode,
            bookCode: store.activeBook?.currencyCode) {
            let error = LedgerRecordCurrencySession.applying(code, cachedRate: store.cachedCurrencyRate(code)) {
                initialDraftToUse.currencyCode = $0; initialDraftToUse.exchangeRate = $1
            }
            if let error { initialDraftToUse.validationMessage = error }
            else { currencySession.didAssignAutomatically(code) }
        }
        _currencySessionState = StateObject(wrappedValue: LedgerRecordCurrencySessionState(session: currencySession))
        _draft = StateObject(wrappedValue: initialDraftToUse)
        let initialTemplateName = templateEditDraft?.templateDraftOrigin?.originalTemplate?.name ?? ""
        _templatePresentation = StateObject(wrappedValue: EntryTemplatePresentationState(name: initialTemplateName))
        if isTemplateEditor && templateEditDraft?.templateDraftOrigin == nil {
            initialDraftToUse.validationMessage = "此模板暂不可编辑，请检查模板和关联账户。"
        }
    }

    @ViewBuilder var body: some View {
        Group {
            if let message = templateApplicationUnavailableMessage {
                VStack(spacing: 16) {
                    Text(message)
                    Button("关闭") { closeEditor() }
                }.padding(24).frame(width: 616, height: 616)
            } else if draft.kind == .refund {
                ReplicaRefundEditor(store: store, draft: draft, close: { closeEditor() })
            } else if transferPanelState.showsPreferences {
                ReplicaRecordSettings(store: store, preferences: preferences,
                    back: { transferPanelState.showsPreferences = false; transferPanelState.editingNote = false; noteFocused = false; amountFocused = true; transferPanelState.amountFocusRequest += 1 },
                    categories: { transferPanelState.taxonomyFixedKind = nil; transferPanelState.taxonomyShowsTags = false; transferPanelState.showsCategorySettings = true },
                    tags: { transferPanelState.taxonomyShowsTags = true; transferPanelState.showsCategorySettings = true },
                    accounts: { transferPanelState.showsAccountSort = true })
                    .sheet(isPresented: $transferPanelState.showsCategorySettings, onDismiss: restoreTaxonomyBook) { CategoryTagManagerView(store: store, showTags: transferPanelState.taxonomyShowsTags, fixedKind: transferPanelState.taxonomyFixedKind).onAppear(perform: useDraftTaxonomyBook) }
                    .sheet(isPresented: $transferPanelState.showsAccountManagement) { AccountsView(store: store).frame(width: 616, height: 616) }
                    .sheet(isPresented: $transferPanelState.showsAccountSort) {
                        ReplicaAccountSortView(store: store, close: { transferPanelState.showsAccountSort = false },
                            accountIDs: preferences.accountChoices(store).map(\.id))
                    }
            } else if (draft.kind == .expense || draft.kind == .income || draft.kind == .transfer) && !transferPanelState.showsAdvanced {
                recordReplica
            } else {
                existingEditor
            }
        }
        .alert("核对改价影响", isPresented: Binding(get: { transferPanelState.editPreview != nil }, set: { if !$0 { transferPanelState.editPreview = nil } }),
               presenting: transferPanelState.editPreview) { preview in
            Button("确认保存") { performRecordSave(again: transferPanelState.repeatAfterPreview, confirming: preview) }
            Button("取消", role: .cancel) {}
        } message: { Text($0.text) }
        .onChange(of: store.activeBookID) { newBookID in
            if isExternalEntry, draft.externalURLBookID != newBookID {
                draft.validationMessage = "当前账本已切换。请关闭此链接草稿后重新打开，不能写入其他账本。"
            }
            if let origin = draft.templateDraftOrigin, origin.bookID == newBookID,
               draft.validationMessage == LedgerTemplateDraftOrigin.bookMismatchMessage {
                draft.validationMessage = nil
            }
        }
        .onChange(of: draft.kind) { _ in applyAutomaticRecordCurrency() }
        .onAppear { preferences.reloadFromStorage() }
        .onReceive(NotificationCenter.default.publisher(for: .ledgerLocalPreferenceStorageChanged).receive(on: RunLoop.main)) { notification in
            guard let source = notification.object as? any LedgerPreferenceStorage,
                  (source as AnyObject) === (LedgerPreferenceContext.active as AnyObject) else { return }
            preferences.reloadFromStorage()
        }
    }

    private var existingEditor: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("类型", selection: recordKindBinding) {
                        ForEach(LedgerRefundEntryPolicy.recordableKinds(refundsEnabled: preferences.values.refundsEnabled, currentKind: draft.kind).filter(recordKindIsVisible)) { kind in Text(interface[kind.title]).tag(kind) }
                    }
                    .pickerStyle(.segmented)
                    .disabled(entryID != nil)

                    HStack(spacing: 10) {
                        Text("¥")
                            .font(.system(size: 27, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                        TextField("0.00", text: Binding(
                            get: { draft.amountText },
                            set: { draft.setUserAmountText($0) }
                        ))
                            .textFieldStyle(.plain)
                            .font(.system(size: 30, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .focused($amountFocused)
                            .accessibilityLabel("金额，人民币元")
                    }
                    .padding(.vertical, 5)

                    DatePicker("日期", selection: binding(\.date), displayedComponents: [.date, .hourAndMinute])
                        .environment(\.locale, LedgerClockDisplay.inputLocale(uses24Hours: preferences.values.uses24HourTime ?? true))
                } header: {
                    Text("记账内容")
                }

                Section("数字键盘") {
                    if let operation = draft.pendingAmountOperation, let first = draft.firstAmountMinor {
                        HStack {
                            Text("\(Money.inputString(first)) \(operation.rawValue) …")
                            Spacer()
                            Button("取消计算") { draft.cancelAmountCalculation() }
                        }.font(.callout)
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                        ForEach(["1", "2", "3", "4", "5", "6", "7", "8", "9", ".", "0", "删除"], id: \.self) { key in
                            Button {
                                if key == "删除" { draft.deleteLastAmountKey() }
                                else { draft.appendAmountKey(key) }
                            } label: {
                                Text(interface[key]).frame(maxWidth: .infinity, minHeight: 28)
                            }
                            .accessibilityLabel(key == "删除" ? "删除金额最后一位" : "输入\(key)")
                        }
                    }
                    HStack {
                        ForEach([AmountOperation.add, .subtract, .multiply, .divide], id: \.rawValue) { operation in
                            Button(operation.rawValue) { draft.validationMessage = draft.beginAmountCalculation(operation) }
                                .frame(maxWidth: .infinity)
                                .disabled(draft.pendingAmountOperation != nil)
                        }
                        Button("＝") { draft.validationMessage = draft.finishAmountCalculation() }
                            .frame(maxWidth: .infinity)
                            .disabled(draft.pendingAmountOperation == nil)
                    }
                    if let message = draft.validationMessage {
                        Text(interface[message]).font(.caption).foregroundStyle(.red)
                    }
                    Text("计算结果必须精确到分；不支持多于两个数的连续运算。")
                        .font(.caption).foregroundStyle(.secondary)
                }

                switch draft.kind {
                case .expense:
                    Section("支出信息") {
                        Toggle("组合付款", isOn: Binding(
                            get: { draft.isSplitPayment },
                            set: { draft.setSplitPayment($0, accounts: store.selectableAccounts()) }
                        ))
                        if draft.isSplitPayment {
                            ForEach(Array(draft.splitLines.enumerated()), id: \.element.id) { index, line in
                                HStack(spacing: 8) {
                                    accountPicker("账户 \(index + 1)", selection: splitAccountBinding(line.id))
                                    TextField("分摊金额", text: splitAmountBinding(line.id))
                                        .textFieldStyle(.roundedBorder)
                                        .frame(width: 120)
                                        .accessibilityLabel("第 \(index + 1) 笔分摊金额")
                                    if draft.splitLines.count > (draft.editedEntrySnapshot?.isSplitGroupMember == true ? 1 : 2) {
                                        Button(role: .destructive) {
                                            draft.removeSplitLine(line.id)
                                        } label: {
                                            Image(systemName: "minus.circle")
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel("移除第 \(index + 1) 笔分摊")
                                    }
                                }
                            }
                            Button {
                                draft.addSplitLine(accounts: store.selectableAccounts())
                            } label: {
                                Label("添加分摊账户", systemImage: "plus.circle")
                            }
                            if let impact = store.splitPaymentImpact(draft.splitLines) { Text(impact).font(.caption).foregroundStyle(.orange) }
                            let splitTotal = splitAllocatedMinor
                            Text(splitTotal.map { "分摊合计：\(moneyDisplay.amount($0)) / \(moneyDisplay.amount(Money.parseMinorUnits(draft.amountText) ?? 0))" }
                                 ?? "请填写有效的分摊金额；各账户分摊合计必须等于总金额。")
                                .font(.caption)
                                .foregroundStyle(splitTotal == Money.parseMinorUnits(draft.amountText) ? Color.secondary : Color.orange)
                            Text("至少选择两个不同账户，分摊合计须等于总金额；保存后每户一笔，关联为一组。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            accountPicker("扣款账户", selection: ordinaryCurrencyAccountBinding(\.accountID, isTransferSource: false))
                        }
                        categoryInput
                    }
                    if LedgerEntryUIPolicy.showsDiscount(kind: draft.kind, isSplitPayment: draft.isSplitPayment,
                        expenseEnabled: preferences.values.expenseDiscountEnabled ?? true) {
                        Section("优惠") { discountFields }
                    } else if let discountMinor = Money.parseMinorUnits(draft.discountText), discountMinor > 0 {
                        Section("优惠") {
                            Text("优惠 " + moneyDisplay.currency(discountMinor, code: draft.currencyCode ?? "CNY"))
                            if let id = draft.discountAccountID { Text("优惠入账账户：" + store.accountName(id)).foregroundStyle(.secondary) }
                        }
                    }
                    Section("报销") {
                        Toggle("标记为待报销", isOn: binding(\.isReimbursable))
                        Text("报销入账会关联原支出；可分次报销，超出待报金额的部分计作收入。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                case .income:
                    Section("收入信息") {
                        accountPicker("收款账户", selection: ordinaryCurrencyAccountBinding(\.accountID, isTransferSource: false))
                        categoryInput
                    }
                case .transfer:
                    Section("转账信息") {
                        accountPicker("转出账户", selection: ordinaryCurrencyAccountBinding(\.fromAccountID, isTransferSource: true), allowsExternal: true)
                        accountPicker("转入账户", selection: binding(\.toAccountID), allowsExternal: true)
                        TextField("手续费（元）", text: binding(\.feeText))
                            .textFieldStyle(.roundedBorder)
                        if (Money.parseMinorUnits(draft.feeText) ?? 0) > 0 {
                            accountPicker("手续费账户", selection: binding(\.feeAccountID))
                        }
                        Text("转出与转入账户须不同。“外部账户”表示资金进出本账本，不计入账户余额合计。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Section("优惠") { discountFields }
                case .refund:
                    Section("退款信息") {
                        Picker("原支出", selection: binding(\.sourceExpenseID)) {
                            Text("请选择原支出").tag(Optional<UUID>.none)
                            ForEach(store.refundableExpenses) { expense in
                                Text("\(expense.date.formatted(date: .abbreviated, time: .omitted)) · \(expense.category) · \(moneyDisplay.amount(expense.amountMinor))")
                                    .tag(Optional(expense.id))
                            }
                        }
                        if let sourceID = draft.sourceExpenseID {
                            Text("原支出尚未退回：\(moneyDisplay.amount(store.remainingRefundMinor(for: sourceID, excluding: entryID)))")
                                .foregroundStyle(.secondary)
                        }
                        accountPicker("退款到账账户", selection: binding(\.accountID))
                        Text("可超过原支出金额；超出部分计作收入，并归入退款月份。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                case .balanceAdjustment:
                    Section("余额调整") {
                        Text("请从账户详情记录余额调整。")
                            .foregroundStyle(.secondary)
                    }
                }

                if draft.kind == .refund || LedgerEntryUIPolicy.showsBillMarks(kind: draft.kind,
                    isReimbursable: draft.isReimbursable, enabled: preferences.values.billMarksEnabled ?? true) {
                    Section("统计口径") {
                        Toggle("不计入收支统计", isOn: binding(\.excludeFromIncomeExpense))
                        if draft.kind != .income { Toggle("不计入预算", isOn: binding(\.excludeFromBudget)) }
                        Text(draft.kind == .income ? "这个选项不改变账户余额。" : "这两个选项彼此独立，不改变账户余额。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("备注") {
                    TextField("可选", text: binding(\.note))
                }
                if !store.tags.isEmpty {
                    Section("标签") {
                        ForEach(store.tags.sorted { $0.sortOrder < $1.sortOrder }) { tag in
                            Toggle(tag.name, isOn: Binding(
                                get: { draft.tagIDs.contains(tag.id) },
                                set: { selected in
                                    if selected { draft.tagIDs.insert(tag.id) }
                                    else { draft.tagIDs.remove(tag.id) }
                                }
                            ))
                        }
                    }
                }
                if let validationMessage = draft.validationMessage {
                    Text(validationMessage).foregroundStyle(.red).font(.callout)
                }
                Text("金额最多两位小数。本机 JSON 数据未加密；原型请使用虚构数据。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .formStyle(.grouped)
            .navigationTitle(isTemplateEditor ? (templateEditingID == nil ? "添加模板" : "编辑模板") : (entryID == nil ? "记一笔" : "编辑流水"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { closeEditor() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isTemplateEditor ? "保存 模板" : "保存") {
                        if !isTemplateEditor { save() }
                        else { showTemplateNamePrompt() }
                    }.keyboardShortcut(.defaultAction)
                }
                if entryID == nil && !isTemplateEditor {
                    ToolbarItem(placement: .automatic) {
                        Button("返回记账面板") { transferPanelState.showsAdvanced = false }
                    }
                    if !isExternalEntry { ToolbarItem(placement: .automatic) {
                        Button("保存再记") {
                            if let message = entryCommitUnavailableMessage {
                                draft.validationMessage = message
                                return
                            }
                            let priorBookID = store.activeBookID
                            if let message = store.saveAndPrepareNext(draft, defaultAccountID: defaultAccountID,
                                                                     allowsHiddenAccounts: preferences.values.allowsHiddenAccounts) {
                                draft.validationMessage = message
                            } else {
                                continueDetailDraft(afterSaveFrom: priorBookID)
                                if let sourceBookID = copiedSourceBookID ?? templateSourceBookID { draft.targetBookID = sourceBookID }
                                applyRecordCurrencyAfterSuccessfulRepeat()
                                amountFocused = true
                            }
                        }
                    } }
                }
            }
            .onAppear { if entryID == nil { amountFocused = true } }
        }
    }

    private var recordReplica: some View {
        VStack(spacing: 0) {
            HStack {
                Button { closeEditor() } label: {
                    ReplicaIcon(name: "record_close", size: 24)
                        .frame(width: 34, height: 34)
                        .background(colorScheme == .dark ? Color(white: 0.11) : .clear, in: Circle())
                        .overlay(Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
                }
                .buttonStyle(.plain).accessibilityLabel(interface["关闭"])
                Spacer()
                Button { transferPanelState.showsBooks = true } label: { Text(recordBook?.name ?? "账本").font(.system(size: 13.5)).foregroundStyle(Color(red: 0.18, green: 0.65, blue: 0.95)).lineLimit(1).offset(x: 4) }
                    .buttonStyle(.plain)
                    .disabled(isTemplateEditor || isExternalEntry)
                    .accessibilityLabel(interface[isTemplateEditor ? "模板所属账本" : "选择账本"])
            }
            .overlay {
                if repaymentMode || loanPaymentAccountID != nil {
                    Text(transferActionTitle).font(.system(size: 13, weight: .semibold)).offset(y: -1.5)
                } else { HStack(spacing: 0) {
                    ForEach([EntryKind.expense, .income, .transfer].filter(recordKindIsVisible)) { kind in
                        Button { recordKindBinding.wrappedValue = kind } label: {
                            Text(interface[kind.title]).font(.system(size: 12, weight: draft.kind == kind ? .semibold : .regular))
                                .frame(width: interface.usesEnglish ? 54 : 32, height: 24)
                                .background(draft.kind == kind ? (colorScheme == .dark ? Color(white: 0.02) : Color.primary.opacity(0.08)) : .clear, in: Capsule())
                                .frame(width: interface.usesEnglish ? 60 : 37, height: 24)
                        }.buttonStyle(.plain).accessibilityAddTraits(draft.kind == kind ? .isSelected : [])
                    }
                }.padding(.horizontal, 1.5).padding(.vertical, 3).background(colorScheme == .dark ? Color(white: 0.125) : .clear, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
                }
            }
            .frame(height: draft.kind == .transfer ? 36 : 35).offset(y: -1)
            .padding(.bottom, draft.kind == .transfer ? 17 : 6)

            if draft.kind == .transfer {
                VStack(spacing: 0) {
                    replicaTransferAccount("转出账户", selection: ordinaryCurrencyAccountBinding(\.fromAccountID, isTransferSource: true))
                    Button {
                        let previous = draft.fromAccountID
                        selectRecordCurrencyAccount(draft.toAccountID, isTransferSource: true)
                        draft.toAccountID = previous
                    } label: { ReplicaIcon(name: "transfer_switch", size: 17).foregroundStyle(Color.primary.opacity(0.6)) }
                    .buttonStyle(.plain).frame(height: 30).accessibilityLabel(interface["交换转出和转入账户"])
                    replicaTransferAccount("转入账户", selection: binding(\.toAccountID))
                    if draft.hasSameTransferAccount { Text("转出与转入账户须不同。").font(.caption).foregroundColor(.red) }
                }.padding(.horizontal, 8).frame(height: 244 - (recordKeyHeight - 44.5) * 4, alignment: .top)
            } else {
                replicaCategoryGrid
            }

            replicaRecordOptions.frame(height: 24).padding(.bottom, 6)

            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Button { transferPanelState.showsCurrency = true } label: { Text(LedgerCurrency.symbol(draft.currencyCode ?? "CNY"))
                            .font(numberFonts.currencyFont(dinSize: 29))
                    }.buttonStyle(.plain).foregroundStyle(entryAccent).accessibilityLabel(interface["选择货币"])
                    if !draft.replicaAmountPrefix.isEmpty { Text(draft.replicaAmountPrefix) }
                    Text(draft.amountText.isEmpty ? "0.00" : draft.amountText)
                        .foregroundStyle(entryAccent).frame(maxWidth: .infinity, alignment: .leading).offset(x: 2.5)
                }.font(numberFonts.titleFont(dinSize: 29)).offset(y: 2.5 + numberFonts.titleOffset(dinSize: 29)).frame(height: 40)
                    .contentShape(Rectangle()).onTapGesture { transferPanelState.editingNote = false; noteFocused = false; if draft.isSplitPayment { transferPanelState.accountTarget = "账户" } else { amountFocused = true; transferPanelState.amountFocusRequest += 1 } }
                    .accessibilityElement(children: .contain).accessibilityLabel("金额，" + LedgerCurrency.name(draft.currencyCode ?? "CNY")).accessibilityValue(draft.replicaAmountDisplay.isEmpty ? "0.00" : draft.replicaAmountDisplay)
                    .background { ReplicaCalculatorKeyboard(active: !transferPanelState.editingNote && !noteFocused && !replicaModalPresented, focusRequest: transferPanelState.amountFocusRequest, key: handleCalculatorKey) }
                if let entry = draft.editedEntrySnapshot, let explanation = moneyDisplay.microRefundExplanation(entry) {
                    Text(explanation).font(.system(size: 10)).foregroundStyle(Color.secondary).lineLimit(1)
                        .accessibilityLabel(explanation)
                }
                Rectangle().fill(colorScheme == .dark ? Color.white.opacity(0.125) : Color.black.opacity(0.06)).frame(height: colorScheme == .dark ? 1 : 0.5).offset(y: colorScheme == .dark ? -1 : 0)
                HStack(spacing: 8) {
                    Button {
                        transferPanelState.pendingDate = draft.date
                        transferPanelState.showsDate = true
                    } label: {
                        HStack(spacing: 4) {
                            ReplicaIcon(name: "keyboard_calendar", size: 12).foregroundStyle(recordMetaForeground)
                            Text(recordDateLabel)
                                .font(.system(size: 12)).foregroundStyle(recordMetaForeground)
                        }.padding(.horizontal, 6).frame(height: 20)
                            .background(Color.primary.opacity(0.04), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("选择时间")
                    TextField("", text: binding(\.note), prompt: Text(interface["点击填写备注"]).foregroundColor(Color(.sRGB, white: 0.5, opacity: 0.5))).textFieldStyle(.plain).font(.system(size: 12)).foregroundStyle(recordRemarkForeground).focused($noteFocused).accessibilityLabel(interface["点击填写备注"]).disabled(replicaModalPresented)
                        .onChange(of: noteFocused) { focused in if focused { transferPanelState.editingNote = true } }
                    Button { transferPanelState.showsRemark = true } label: { ReplicaIcon(name: "record_remark_expand", size: 20, template: false) }
                        .buttonStyle(.plain).accessibilityLabel("全屏输入备注")
                }.frame(height: 33)
            }.padding(.horizontal, 12).frame(height: 74)
                .background(recordOptionBackground, in: RoundedRectangle(cornerRadius: 14))
                .padding(.bottom, 7)
                .offset(y: repaymentMode ? -1.5 : 0)

            if isTemplateEditor {
                replicaTemplateKeyboard
            } else {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 4), spacing: 5) {
                ForEach(preferences.keys.filter { !isExternalEntry || $0 != "保存再记" }, id: \.self) { key in
                    if ["+ ×", "− ÷", "+", "−"].contains(key) {
                        Button {
                            transferPanelState.editingNote = false; noteFocused = false; transferPanelState.amountFocusRequest += 1
                            draft.validationMessage = key.hasPrefix("+")
                                ? draft.replicaOperationKey(.add, alternate: preferences.values.showsMultiply ? .multiply : .add)
                                : draft.replicaOperationKey(.subtract, alternate: preferences.values.showsMultiply ? .divide : .subtract)
                        } label: {
                            Text(interface[key]).font(.system(size: 22)).offset(y: 0.5)
                                .frame(maxWidth: .infinity, minHeight: recordKeyHeight)
                                .background(recordKeyBackground, in: RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(recordKeyForeground)
                        .frame(maxWidth: .infinity, minHeight: recordKeyHeight)
                        .background(recordKeyBackground, in: RoundedRectangle(cornerRadius: 12))
                        .accessibilityLabel(interface[key])
                    } else {
                        Button {
                            transferPanelState.editingNote = false; noteFocused = false; transferPanelState.amountFocusRequest += 1
                            switch key {
                            case "完成":
                                if draft.replicaShowsEquals { draft.validationMessage = draft.finishAmountCalculation() }
                                else { requestRecordSave(again: false) }
                            case "保存再记":
                                requestRecordSave(again: true)
                            case "删除": draft.replicaDeleteAmountKey()
                            default: draft.appendAmountKey(key)
                            }
                        } label: {
                            Group {
                                if key == "删除" { Image(systemName: "delete.left.fill").font(.system(size: 16)) }
                                else { Text(key == "完成" && draft.replicaShowsEquals ? "=" : key) }
                            }
                                .font(.system(size: key == "保存再记" || key == "完成" ? 14 : 22, weight: key == "完成" || key == "保存再记" ? .semibold : .regular))
                                .offset(y: 0.5)
                                .frame(maxWidth: .infinity, minHeight: recordKeyHeight)
                                .background(key == "完成" ? entryAccent : recordKeyBackground, in: RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(key == "完成" ? Color.white : recordKeyForeground)
                        .accessibilityLabel(key == "删除" ? "删除金额最后一位" : (key == "完成" && draft.replicaShowsEquals ? "等于" : key))
                    }
                }
            }
            }
        }
        .padding(EdgeInsets(top: 8, leading: 8, bottom: 6, trailing: 8))
        .frame(width: 616, height: 616)
        .background(colorScheme == .dark ? Color(white: 0.067) : Color(white: 0.957))
        .overlay(alignment: .bottom) {
            if let message = draft.validationMessage {
                Text(interface[message]).font(.system(size: 12)).foregroundStyle(.white)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .background(Color.black.opacity(0.82), in: RoundedRectangle(cornerRadius: 8))
                    .padding(.bottom, 15).allowsHitTesting(false)
            }
        }
        .allowsHitTesting(!replicaModalPresented)
        .accessibilityHidden(replicaModalPresented)
        .overlay {
            if transferPanelState.showsBooks {
                ZStack {
                    Color.black.opacity(0.32)
                    ReplicaBookPanel(books: store.books, close: { transferPanelState.showsBooks = false }, select: { id in
                        if id != (draft.targetBookID ?? store.activeBookID) {
                            if let sourceBookID = copiedSourceBookID ?? templateSourceBookID, id == sourceBookID {
                                draft.targetBookID = sourceBookID
                            } else {
                                draft.targetBookID = id == store.activeBookID ? nil : id
                            }
                            store.reconcileRecordDraftAccounts(draft, in: id,
                                includesHidden: preferences.values.allowsHiddenAccounts)
                            let choices = recordCategories.filter { $0.kind == draft.kind && !$0.isArchived }
                            if draft.editingEntryID != nil, let match = choices.first(where: { $0.name == draft.category }) {
                                draft.selectCategory(match)
                            } else {
                                draft.category = choices.filter { $0.parentID == nil }.min(by: { $0.sortOrder < $1.sortOrder })?.name
                                    ?? draft.kind.defaultCategory
                            }
                        }
                        transferPanelState.showsBooks = false; return nil
                    })
                }
            }
            if transferPanelState.showsCurrency {
                ZStack {
                    Color.black.opacity(0.32)
                    ReplicaCurrencyPanel(selectedCode: draft.currencyCode ?? "CNY",
                        codes: currencySessionState.session.origin == .ordinaryFactory
                            ? currencySessionState.session.options.selectableCodes(preserving: draft.currencyCode)
                            : LedgerCurrency.codes, rate: { code in let rate = store.cachedCurrencyRate(code); return rate.isEmpty ? "—" : rate }, close: { transferPanelState.showsCurrency = false }, select: { code in
                        transferPanelState.showsCurrency = false
                        if code == "CNY" { draft.currencyCode = code; draft.exchangeRate = nil; currencySessionState.session.didSelectCurrency() }
                        else { transferPanelState.pendingCurrency = code }
                    })
                }
            }
            if let code = transferPanelState.pendingCurrency {
                ZStack {
                    Color.black.opacity(0.32)
                    ReplicaExchangePanel(code: code, amount: draft.amountText, rate: code == draft.currencyCode ? (draft.exchangeRate ?? store.cachedCurrencyRate(code)) : store.cachedCurrencyRate(code), close: { transferPanelState.pendingCurrency = nil }, confirm: { amount, rate in
                        draft.setAmountText(amount); draft.currencyCode = code; draft.exchangeRate = rate; currencySessionState.session.didSelectCurrency(); transferPanelState.pendingCurrency = nil; return nil
                    })
                }
            }
            if transferPanelState.showsImages {
                ZStack {
                    Color.black.opacity(0.32)
                    ReplicaImagePanel(store: store, images: draft.imageSelection ?? draft.editingAttachmentPaths.map(LedgerImageSelection.existing), close: { transferPanelState.showsImages = false }, confirm: { selection in draft.imageSelection = selection; transferPanelState.showsImages = false; return nil })
                }
            }
            if transferPanelState.showsFee {
                ZStack {
                    Color.black.opacity(0.32)
                    ReplicaAmountPanel(title: "手续费", initialText: draft.feeText, initialAccountID: draft.defaultExtraAmountAccountID(isFee: true),
                        accounts: recordExtraAccounts(isFee: true), accountTitle: "手续费从哪扣", accent: entryAccent,
                        close: { transferPanelState.showsFee = false },
                        confirm: { value, accountID in
                            if let error = draft.applyExtraAmount(value, accountID: accountID, isFee: true) { return error }
                            transferPanelState.showsFee = false
                            return nil
                        })
                }
            }
            if transferPanelState.showsDiscount {
                ZStack {
                    Color.black.opacity(0.32)
                    ReplicaAmountPanel(title: "优惠", initialText: draft.discountText, initialAccountID: draft.defaultExtraAmountAccountID(isFee: false),
                        accounts: recordExtraAccounts(isFee: false), accountTitle: "优惠入账账户", accent: entryAccent,
                        close: { transferPanelState.showsDiscount = false },
                        confirm: { value, accountID in
                            if let error = draft.applyExtraAmount(value, accountID: accountID, isFee: false) { return error }
                            transferPanelState.showsDiscount = false
                            return nil
                        })
                }
            }
            if transferPanelState.showsMarks {
                ZStack {
                    Color.black.opacity(0.32).contentShape(Rectangle()).onTapGesture { transferPanelState.showsMarks = false }
                    ReplicaBillMarkPanel(initialExcludeIncomeExpense: draft.excludeFromIncomeExpense,
                        initialExcludeBudget: draft.excludeFromBudget, showsBudget: draft.kind == .expense,
                        close: { transferPanelState.showsMarks = false }, confirm: { excludesIncomeExpense, excludesBudget in
                            draft.excludeFromIncomeExpense = excludesIncomeExpense
                            draft.excludeFromBudget = excludesBudget
                        })
                }
            }
            if transferPanelState.showsDate {
                ZStack {
                    Color.black.opacity(0.32)
                    ReplicaRecordDatePanel(style: LedgerRecordDateStyle.resolved(preferences.values.recordTimeSelectionStyle), showsTime: preferences.values.preciseTime, uses24Hours: preferences.values.uses24HourTime ?? true, date: $transferPanelState.pendingDate, close: { transferPanelState.showsDate = false }, confirm: {
                        draft.date = transferPanelState.pendingDate
                        transferPanelState.showsDate = false
                    })
                }
            }
            if transferPanelState.accountTarget != nil {
                ZStack {
                    Color.black.opacity(0.32)
                    replicaAccountPanel
                }
            }
            if transferPanelState.showsTags {
                ZStack { Color.black.opacity(0.32); replicaTagPanel }
            }
            if let parentID = transferPanelState.categoryParentID, !preferences.values.inlineCategories {
                ZStack { Color.black.opacity(0.32); replicaChildCategories(parentID) }
            }
            if transferPanelState.showsRemark {
                VStack(alignment: .leading, spacing: 8) {
                    Button { transferPanelState.showsRemark = false } label: { ReplicaIcon(name: "record_remark_expand_reversed", size: 20, template: false) }
                        .buttonStyle(.plain).accessibilityLabel("收起备注")
                    ZStack(alignment: .topLeading) {
                        TextEditor(text: binding(\.note)).font(.system(size: 14)).scrollContentBackground(.hidden).focused($modalTextFocused)
                        if draft.note.isEmpty { Text(interface["点击填写备注"]).font(.system(size: 14)).foregroundStyle(.tertiary).padding(.top, 5).padding(.leading, 5).allowsHitTesting(false) }
                    }
                }.padding(12).frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(colorScheme == .dark ? Color(white: 0.11) : Color(nsColor: .textBackgroundColor))
                    .background { ReplicaModalEscapeGuard(active: true) { transferPanelState.showsRemark = false } }
                    .onAppear { focusModalInput() }
            }
        }
        .onChange(of: replicaModalPresented) { presented in
            if presented { transferPanelState.editingNote = false; noteFocused = false }
            if !presented { noteFocused = false; modalTextFocused = false; amountFocused = true; transferPanelState.amountFocusRequest += 1 }
        }
        .onChange(of: draft.category) { category in
            transferPanelState.editingNote = false; noteFocused = false; transferPanelState.amountFocusRequest += 1
            if allowsAutomaticAccountRecommendation && crossBookAccountChoices == nil &&
                !transferPanelState.userSelectedAccount && preferences.values.recommendsCategoryAccount &&
                (draft.kind == .expense || draft.kind == .income) {
                let recommended = preferences.recommendedAccount(store, kind: draft.kind, category: category, fallback: draft.accountID)
                if currencySessionState.session.origin == .ordinaryFactory {
                    selectRecordCurrencyAccount(recommended, isTransferSource: false)
                } else { draft.accountID = recommended }
            }
        }
        .alert("未选择账户", isPresented: $transferPanelState.showsAccountReminder) {
            Button("选择账户") { transferPanelState.accountTarget = "账户" }
            Button("取消", role: .cancel) {}
        } message: { Text("这笔账单尚未关联账户。") }
        .sheet(isPresented: $transferPanelState.showsAccountManagement) { AccountsView(store: store).frame(width: 616, height: 616) }
        .sheet(isPresented: $transferPanelState.showsCategorySettings, onDismiss: restoreTaxonomyBook) {
            CategoryTagManagerView(store: store, showTags: transferPanelState.taxonomyShowsTags, fixedKind: transferPanelState.taxonomyFixedKind).onAppear(perform: useDraftTaxonomyBook)
        }
        .overlay {
            if templatePresentation.showsNamePrompt {
                ZStack {
                    Color.black.opacity(0.32).contentShape(Rectangle()).onTapGesture { templatePresentation.showsNamePrompt = false }
                    ReplicaTemplateNamePrompt(initialName: templatePresentation.nameDraft,
                        isInTemplateBook: draft.templateDraftOrigin?.bookID == store.activeBookID,
                        close: { templatePresentation.showsNamePrompt = false }, confirm: saveTemplate(name:))
                }
                .transition(.opacity)
            }
        }
    }

    private var replicaTemplateKeyboard: some View {
        let numbers = preferences.values.descendingNumbers ? ["7", "8", "9", "4", "5", "6", "1", "2", "3"] : ["1", "2", "3", "4", "5", "6", "7", "8", "9"]
        let multiply = preferences.values.showsMultiply ? "+ ×" : "+"
        let divide = preferences.values.showsMultiply ? "− ÷" : "−"
        return VStack(spacing: 5) {
            HStack(spacing: 5) {
                ForEach(numbers[0..<3], id: \.self) { templateNumberKey($0) }
                templateOperationKey(multiply)
            }
            HStack(spacing: 5) {
                ForEach(numbers[3..<6], id: \.self) { templateNumberKey($0) }
                templateOperationKey(divide)
            }
            GeometryReader { geometry in
                let keyWidth = (geometry.size.width - 15) / 4
                HStack(spacing: 5) {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(keyWidth), spacing: 5), count: 3), spacing: 5) {
                        ForEach(Array(numbers[6..<9]) + [".", "0", "删除"], id: \.self) { templateNumberKey($0) }
                    }
                    .frame(width: keyWidth * 3 + 10)

                    Button(action: showTemplateNamePrompt) {
                        Text("保存\n模板")
                            .font(.system(size: 14, weight: .semibold))
                            .multilineTextAlignment(.center)
                            .frame(width: keyWidth, height: recordKeyHeight * 2 + 5)
                            .background(entryAccent, in: RoundedRectangle(cornerRadius: 15))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white)
                    .accessibilityLabel(interface["保存模板"])
                }
            }
            .frame(height: recordKeyHeight * 2 + 5)
        }
    }

    private func templateNumberKey(_ key: String) -> some View {
        Button {
            transferPanelState.editingNote = false
            noteFocused = false
            transferPanelState.amountFocusRequest += 1
            if key == "删除" { draft.replicaDeleteAmountKey() }
            else { draft.appendAmountKey(key) }
        } label: {
            Group {
                if key == "删除" { Image(systemName: "delete.left.fill").font(.system(size: 16)) }
                else { Text(interface[key]).font(.system(size: 22)) }
            }
            .frame(maxWidth: .infinity, minHeight: recordKeyHeight)
            .background(recordKeyBackground, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .foregroundStyle(recordKeyForeground)
        .accessibilityLabel(key == "删除" ? "删除金额最后一位" : "输入\(key)")
    }

    private func templateOperationKey(_ key: String) -> some View {
        Button {
            transferPanelState.editingNote = false
            noteFocused = false
            transferPanelState.amountFocusRequest += 1
            draft.validationMessage = key.hasPrefix("+")
                ? draft.replicaOperationKey(.add, alternate: preferences.values.showsMultiply ? .multiply : .add)
                : draft.replicaOperationKey(.subtract, alternate: preferences.values.showsMultiply ? .divide : .subtract)
        } label: {
            Text(interface[key]).font(.system(size: 22)).offset(y: 0.5)
                .frame(maxWidth: .infinity, minHeight: recordKeyHeight)
                .background(recordKeyBackground, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .foregroundStyle(recordKeyForeground)
        .accessibilityLabel(interface[key])
    }

    private func showTemplateNamePrompt() {
        guard isTemplateEditor else { return }
        if let message = entryCommitUnavailableMessage {
            draft.validationMessage = message
            return
        }
        if draft.pendingAmountOperation != nil {
            draft.validationMessage = draft.finishAmountCalculation()
            guard draft.validationMessage == nil else { return }
        }
        templatePresentation.showsNamePrompt = true
    }

    private func saveTemplate(name: String) -> String? {
        guard isTemplateEditor, draft.templateDraftOrigin != nil else { return "模板编辑状态已失效。" }
        if let error = store.saveRecordTemplate(draft: draft, name: name, editingID: templateEditingID) {
            return error
        }
        templatePresentation.showsNamePrompt = false
        dismiss()
        return nil
    }

    private func useDraftTaxonomyBook() {
        guard let target = draft.targetBookID, target != store.activeBookID else { return }
        transferPanelState.taxonomyReturnBookID = store.activeBookID
        store.selectBook(target)
        if store.activeBookID != target {
            draft.validationMessage = "无法打开目标账本分类。"
            transferPanelState.showsCategorySettings = false
        }
    }
    private func restoreTaxonomyBook() {
        if let previous = transferPanelState.taxonomyReturnBookID {
            transferPanelState.taxonomyReturnBookID = nil
            store.selectBook(previous)
        }
    }

    private func handleCalculatorKey(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
        switch event.keyCode {
        case 51, 117: draft.replicaDeleteAmountKey(); draft.validationMessage = nil; return true
        case 53: if !event.isARepeat { closeEditor() }; return true
        case 36, 76:
            guard !event.isARepeat else { return true }
            if isTemplateEditor { showTemplateNamePrompt() }
            else if draft.pendingAmountOperation != nil { draft.validationMessage = draft.finishAmountCalculation() }
            else { requestRecordSave(again: false) }
            return true
        default: break
        }
        guard let value = event.characters, value.count == 1 else { return false }
        if "0123456789.".contains(value) { draft.appendAmountKey(value); draft.validationMessage = nil; return true }
        let operation: AmountOperation?
        switch value { case "+": operation = .add; case "-", "−": operation = .subtract; case "*", "×": operation = .multiply; case "/", "÷": operation = .divide; default: operation = nil }
        if let operation { draft.validationMessage = draft.replicaOperationKey(operation, alternate: operation); return true }
        if value == "=" { draft.validationMessage = draft.finishAmountCalculation(); return true }
        return false
    }

    private func focusModalInput() {
        DispatchQueue.main.async {
            guard transferPanelState.accountTarget != nil || transferPanelState.showsTags || transferPanelState.showsRemark else { return }
            modalTextFocused = true
        }
    }

    private var replicaModalPresented: Bool {
        templatePresentation.showsNamePrompt || transferPanelState.showsBooks || transferPanelState.showsCurrency || transferPanelState.pendingCurrency != nil || transferPanelState.showsImages || transferPanelState.showsFee || transferPanelState.showsDiscount || transferPanelState.showsMarks || transferPanelState.showsDate || transferPanelState.showsRemark || transferPanelState.showsTags || transferPanelState.accountTarget != nil || (transferPanelState.categoryParentID != nil && !preferences.values.inlineCategories)
    }

    private func recordExtraAccounts(isFee: Bool) -> [LedgerAccount] {
        draft.extraAmountAccountIDs(isFee: isFee).compactMap { id in store.accounts.first { $0.id == id } }
    }

    private var recordKeyHeight: CGFloat { preferences.values.largeKeyboard ? 54.5 : 44.5 }
    private var recordDateLabel: String {
        let isToday = ReplicaPreviewClock.isToday(draft.date)
        let day = isToday ? "今天" : draft.date.formatted(.dateTime.month().day())
        guard preferences.values.preciseTime else { return day }
        // The source main-entry footer remains HH:mm even with the 12-hour picker.
        let clock = LedgerClockDisplay.clock(draft.date, uses24Hours: true)
        return isToday ? clock : day + " " + clock
    }
    @ViewBuilder private var replicaRecordOptions: some View {
        if LedgerRecordOptionsStyle.resolved(preferences.values.recordOptionsStyle) == .simple {
            replicaCompactRecordOptions
        } else {
            replicaStandardRecordOptions
        }
    }

    private var replicaStandardRecordOptions: some View {
        HStack(spacing: 6) {
            ForEach(preferences.values.visibleOptions, id: \.self) { option in
                if !isTemplateEditor || option != "图片" { replicaRecordOption(option) }
            }
            if LedgerEntryUIPolicy.showsBillMarks(kind: draft.kind, isReimbursable: draft.isReimbursable,
                enabled: preferences.values.billMarksEnabled ?? true) {
                Button {
                    preferences.reloadFromStorage()
                    guard LedgerEntryUIPolicy.showsBillMarks(kind: draft.kind, isReimbursable: draft.isReimbursable,
                        enabled: preferences.values.billMarksEnabled ?? true) else { return }
                    transferPanelState.editingNote = false
                    noteFocused = false
                    transferPanelState.showsMarks = true
                } label: {
                    ReplicaIcon(name: "recordType_more", size: 17).frame(width: 17, height: 17)
                        .foregroundStyle(Color.primary.opacity(0.7))
                }
                .accessibilityLabel("账单标记")
                .accessibilityValue([draft.excludeFromIncomeExpense ? "不计收支" : nil,
                    draft.excludeFromBudget ? "不计预算" : nil].compactMap { $0 }.joined(separator: "，"))
            }
            Spacer()
            Button { transferPanelState.editingNote = false; noteFocused = false; transferPanelState.showsPreferences = true } label: { ReplicaIcon(name: "add_record_setup", size: 17).frame(width: 13.5, height: 13.5).offset(x: 0.5, y: -0.5).foregroundStyle(Color.primary.opacity(0.7)) }
                .accessibilityLabel("更多记账设置")
                .contextMenu { if !isTemplateEditor { Button("高级账务编辑") { transferPanelState.showsAdvanced = true } } }
        }.buttonStyle(.plain).padding(.trailing, 4.5)
    }
    // Source simple layout is fixed; standard visibility/order remains independently editable.
    @ViewBuilder private var replicaCompactRecordOptions: some View {
        if isTemplateEditor {
            replicaCompactRecordOptionsRow.accessibilityAction(named: Text("更多记账设置")) {
                transferPanelState.editingNote = false; noteFocused = false; transferPanelState.showsPreferences = true
            }
        } else {
            replicaCompactRecordOptionsRow
                .accessibilityAction(named: Text("更多记账设置")) {
                    transferPanelState.editingNote = false; noteFocused = false; transferPanelState.showsPreferences = true
                }
                .accessibilityAction(named: Text("高级账务编辑")) { transferPanelState.showsAdvanced = true }
        }
    }
    private var compactShowsDiscount: Bool {
        LedgerEntryUIPolicy.showsDiscount(kind: draft.kind, isSplitPayment: draft.isSplitPayment,
            expenseEnabled: preferences.values.expenseDiscountEnabled ?? true)
    }
    private var compactShowsBillMarks: Bool {
        LedgerEntryUIPolicy.showsBillMarks(kind: draft.kind, isReimbursable: draft.isReimbursable,
            enabled: preferences.values.billMarksEnabled ?? true)
    }
    private var compactImageCount: Int {
        draft.imageSelection?.count ?? draft.editingAttachmentPaths.count
    }
    private var replicaCompactRecordOptionsRow: some View {
        let layout = LedgerRecordOptionsStyle.compactLayout(isTransfer: draft.kind == .transfer)
        return GeometryReader { geometry in
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(layout.left, id: \.self) { option in replicaRecordOption(option) }
                    // Keep configured values visible when their existing action guard is unavailable.
                    if draft.kind != .transfer, (Money.parseMinorUnits(draft.feeText) ?? 0) > 0 {
                        compactStoredValue("手续费 (" + draft.feeText + ")")
                    }
                    if !compactShowsDiscount, (Money.parseMinorUnits(draft.discountText) ?? 0) > 0 {
                        compactStoredValue("优惠 (" + draft.discountText + ")")
                    }
                    Spacer(minLength: 4)
                    HStack(spacing: 5) {
                        ForEach(layout.right, id: \.self) { option in
                            if option == "账单标记" { replicaCompactBillMarkOption }
                            else if !isTemplateEditor || option != "图片" { replicaRecordOption(option) }
                        }
                        if store.activeBook?.tagsEnabled == false, !draft.tagIDs.isEmpty {
                            compactStoredValue("标签 \(draft.tagIDs.count)")
                        }
                    }
                }.frame(minWidth: geometry.size.width, alignment: .leading)
            }.scrollIndicators(.hidden)
        }.frame(height: 24).buttonStyle(.plain)
            .contextMenu {
                Button("更多记账设置") { transferPanelState.editingNote = false; noteFocused = false; transferPanelState.showsPreferences = true }
                if !isTemplateEditor { Button("高级账务编辑") { transferPanelState.showsAdvanced = true } }
            }
            .accessibilityElement(children: .contain)
    }
    private var compactMarksSelected: Bool {
        LedgerRecordOptionsStyle.marksAreSelected(excludesIncomeExpense: draft.excludeFromIncomeExpense,
            excludesBudget: draft.excludeFromBudget)
    }
    private var compactMarkSourceBlue: Color {
        Color(red: 0.50, green: 0.74, blue: 0.98)
    }
    @ViewBuilder private var replicaCompactBillMarkOption: some View {
        if compactShowsBillMarks {
            Button {
                preferences.reloadFromStorage()
                guard LedgerEntryUIPolicy.showsBillMarks(kind: draft.kind, isReimbursable: draft.isReimbursable,
                    enabled: preferences.values.billMarksEnabled ?? true) else { return }
                transferPanelState.editingNote = false; noteFocused = false; transferPanelState.showsMarks = true
            } label: {
                Image(systemName: "slider.vertical.3").font(.system(size: 12))
                    .foregroundStyle(compactMarksSelected ? compactMarkSourceBlue : Color.primary.opacity(0.6))
                    .frame(width: 24, height: 24).background(recordOptionBackground, in: Circle())
            }.accessibilityLabel("账单标记")
                .accessibilityValue(compactMarkSummary)
                .accessibilityAddTraits(compactMarksSelected ? .isSelected : [])
        } else if !compactMarkSummary.isEmpty {
            compactStoredValue(compactMarkSummary)
        }
    }
    private var compactMarkSummary: String {
        [draft.excludeFromIncomeExpense ? "不计收支" : nil,
         draft.excludeFromBudget ? "不计预算" : nil].compactMap { $0 }.joined(separator: "，")
    }
    private func compactStoredValue(_ title: String) -> some View {
        ReplicaCompactRecordOptionLabel(option: "已设置", title: title, usesText: true)
            .accessibilityLabel("已设置：" + title).help(title)
    }
    @ViewBuilder private func replicaRecordOption(_ option: String) -> some View {
        if option == "账户" && draft.kind != .transfer { replicaAccountPicker("账户", selection: ordinaryCurrencyAccountBinding(\.accountID, isTransferSource: false)) }
        else if option == "标签" && store.activeBook?.tagsEnabled != false {
            Button { noteFocused = false; transferPanelState.showsTags = true } label: {
                recordOptionLabel(draft.tagIDs.isEmpty ? "标签" : "标签 \(draft.tagIDs.count)", symbol: "tag.fill", color: Color(red: 0.14, green: 0.64, blue: 0.70))
            }.background(recordOptionBackground, in: Capsule())
        } else if option == "手续费" && draft.kind == .transfer {
            Button { if draft.fromAccountID != nil || draft.toAccountID != nil { transferPanelState.showsFee = true } } label: {
                recordOptionLabel((Money.parseMinorUnits(draft.feeText) ?? 0) > 0 ? "手续费 (\(Money.inputString(Money.parseMinorUnits(draft.feeText) ?? 0)))" : "手续费", symbol: "percent", color: Color(red: 1, green: 0.39, blue: 0.43))
            }.background(recordOptionBackground, in: Capsule())
        } else if option == "优惠" && LedgerEntryUIPolicy.showsDiscount(kind: draft.kind,
            isSplitPayment: draft.isSplitPayment, expenseEnabled: preferences.values.expenseDiscountEnabled ?? true) {
            Button {
                preferences.reloadFromStorage()
                guard LedgerEntryUIPolicy.showsDiscount(kind: draft.kind, isSplitPayment: draft.isSplitPayment,
                    expenseEnabled: preferences.values.expenseDiscountEnabled ?? true) else { return }
                if draft.kind != .transfer || draft.fromAccountID != nil || draft.toAccountID != nil { transferPanelState.showsDiscount = true }
            } label: {
                recordOptionLabel((Money.parseMinorUnits(draft.discountText) ?? 0) > 0 ? "优惠 (\(Money.inputString(Money.parseMinorUnits(draft.discountText) ?? 0)))" : "优惠", symbol: "gift.fill", color: .green)
            }.background(recordOptionBackground, in: Capsule())
        } else if option == "报销" && draft.kind == .expense {
            Button { draft.isReimbursable.toggle() } label: { recordOptionLabel(draft.isReimbursable ? "报销 ✓" : "报销", symbol: "arrow.uturn.backward", color: .blue) }.background(recordOptionBackground, in: Capsule())
        } else if option == "图片" {
            Button { transferPanelState.showsImages = true } label: { recordOptionLabel("图片", symbol: "photo", color: .purple) }.background(recordOptionBackground, in: Capsule()).disabled(preferences.values.billImagesEnabled == false)
        }
    }
    private func requestRecordSave(again: Bool) {
        if isTemplateEditor { showTemplateNamePrompt(); return }
        // The reference leaves an unconfigured transfer draft unchanged.
        if draft.kind == .transfer && draft.fromAccountID == nil && draft.toAccountID == nil {
            draft.validationMessage = nil
            return
        }
        if preferences.values.remindsAccount && (draft.kind == .expense || draft.kind == .income) && draft.accountID == nil {
            transferPanelState.showsAccountReminder = true
        } else { performRecordSave(again: isExternalEntry ? false : again) }
    }
    private func performRecordSave(again: Bool, confirming preview: LedgerStore.ExpenseEditPreview? = nil) {
        guard !isTemplateEditor else { showTemplateNamePrompt(); return }
        if let message = entryCommitUnavailableMessage {
            draft.validationMessage = message
            return
        }
        if [.expense, .income, .transfer].contains(draft.kind), draft.pendingAmountOperation == nil,
           draft.amountText.isEmpty, (draft.currencyCode == nil || draft.currencyCode == "CNY"), recordBook?.currencyCode == "CNY" {
            draft.amountText = "0"
        }
        if again && !isExternalEntry {
            if preview == nil, let impact = store.expenseEditPreview(draft) {
                transferPanelState.repeatAfterPreview = true
                transferPanelState.editPreview = impact
                return
            }
            let priorBookID = store.activeBookID
            let wasEditing = draft.editingEntryID != nil
            draft.validationMessage = store.saveAndPrepareNext(draft, defaultAccountID: defaultAccountID,
                                                               allowsHiddenAccounts: preferences.values.allowsHiddenAccounts, confirming: preview)
            if draft.validationMessage == nil {
                continueDetailDraft(afterSaveFrom: priorBookID)
                if let sourceBookID = copiedSourceBookID ?? templateSourceBookID { draft.targetBookID = sourceBookID }
                transferPanelState.userSelectedAccount = false
                transferPanelState.editingNote = false
                noteFocused = false
                amountFocused = true
                transferPanelState.amountFocusRequest += 1
                if !wasEditing && defaultAccountID == nil && (draft.kind == .expense || draft.kind == .income) {
                    draft.accountID = preferences.recommendedAccount(store, kind: draft.kind, category: draft.category, fallback: draft.accountID)
                }
                applyRecordCurrencyAfterSuccessfulRepeat()
            }
        }
        else { save(confirming: preview) }
    }

    private func continueDetailDraft(afterSaveFrom priorBookID: UUID?) {
        guard let committedBookID = store.activeBookID, committedBookID != priorBookID else { return }
        onCrossBookRepeat?(committedBookID)
    }

    private var recordOptionBackground: Color {
        colorScheme == .dark ? Color(white: 0.11) : Color.white
    }
    private var recordKeyBackground: Color { colorScheme == .dark ? Color(white: 0.11) : Color.white }
    private var recordKeyForeground: Color { colorScheme == .dark ? Color.white : Color(red: 0.25, green: 0.28, blue: 0.33) }
    // EO: ICAddRecordRemarkView's dynamic filled-text color is independent
    // of both the date label and its gray/half-alpha placeholder.
    private var recordRemarkForeground: Color {
        colorScheme == .dark
            ? Color(.sRGB, red: 166.0 / 255, green: 174.0 / 255, blue: 179.0 / 255, opacity: 1)
            : Color(.sRGB, red: 66.0 / 255, green: 74.0 / 255, blue: 89.0 / 255, opacity: 1)
    }
    // ES independently recovers the date title and trait-tinted calendar colors.
    private var recordMetaForeground: Color { recordRemarkForeground }

    @ViewBuilder private func recordOptionLabel(_ title: String, symbol: String, color: Color) -> some View {
        if LedgerRecordOptionsStyle.resolved(preferences.values.recordOptionsStyle) == .simple {
            let option = symbol == "photo" ? "图片" : symbol == "tag.fill" ? "标签" : symbol == "percent" ? "手续费" : symbol == "gift.fill" ? "优惠" : "报销"
            let badge: String? = option == "标签" && !draft.tagIDs.isEmpty ? "\(draft.tagIDs.count)"
                : option == "图片" && compactImageCount > 0 ? "\(compactImageCount)" : nil
            let usesText = option == "手续费" || (option == "优惠" &&
                (draft.kind == .transfer || (Money.parseMinorUnits(draft.discountText) ?? 0) > 0))
            ReplicaCompactRecordOptionLabel(option: option, title: title, badge: badge,
                selected: draft.isReimbursable, usesText: usesText)
                .accessibilityElement(children: .ignore).accessibilityLabel(interface[title])
        } else {
            HStack(spacing: 2) {
                Image(systemName: symbol).font(.system(size: 6.5, weight: .semibold)).foregroundStyle(Color.white).offset(y: -1)
                    .frame(width: 12, height: 12).background(color, in: Circle())
                Text(interface[title]).font(.system(size: 12))
            }.padding(.horizontal, 8).padding(.vertical, 3)
        }
    }

    private var replicaCategoryGrid: some View {
        let options = recordCategories.filter { $0.kind == draft.kind && !$0.isArchived }
            .sorted { $0.sortOrder < $1.sortOrder }
        let parents = options.filter { $0.parentID == nil }
        return ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(56), spacing: 35), count: 7), spacing: 6) {
                ForEach(parents) { category in
                    let children = options.filter { $0.parentID == category.id }
                    if children.isEmpty {
                        Button { draft.selectCategory(category) } label: { categoryChoice(category) }
                            .buttonStyle(.plain)
                    } else {
                        Button { transferPanelState.categoryParentID = category.id } label: { categoryChoice(category) }.buttonStyle(.plain)
                        if preferences.values.inlineCategories && transferPanelState.categoryParentID == category.id {
                            ForEach(children) { child in
                                Button { draft.selectCategory(child); transferPanelState.categoryParentID = nil } label: { categoryChoice(child) }.buttonStyle(.plain)
                            }
                        }
                    }
                }
                Button { transferPanelState.taxonomyFixedKind = draft.kind; transferPanelState.taxonomyShowsTags = false; transferPanelState.showsCategorySettings = true } label: {
                    VStack(spacing: 3) {
                        ReplicaIcon(name: "add_record_setup", size: 18).frame(width: 35, height: 35)
                            .background { Circle().fill(colorScheme == .dark ? Color(white: 0.128) : Color.primary.opacity(0.04)).frame(width: 32, height: 32) }
                        Text("设置").font(.system(size: 10))
                    }.frame(maxWidth: .infinity, minHeight: 56, alignment: .top)
                }.buttonStyle(.plain)
            }.offset(x: 0.5)
        }.frame(height: 255 - (recordKeyHeight - 44.5) * 4)
    }

    private func replicaChildCategories(_ parentID: UUID) -> some View {
        let parent = recordCategories.first { $0.id == parentID }
        let orderedChoices = recordCategories.filter { !$0.isArchived && ($0.id == parentID || $0.parentID == parentID) }.sorted { left, right in
            if left.id == right.id { return false }
            if left.id == parentID { return true }
            if right.id == parentID { return false }
            return left.sortOrder < right.sortOrder
        }
        let choices = LedgerEntryUIPolicy.childChoices(orderedChoices, parentID: parentID,
            hidesParent: preferences.values.hidesParentCategoryChoice ?? false)
        return VStack(spacing: 0) {
            HStack {
                Button { transferPanelState.categoryParentID = nil } label: { ReplicaIcon(name: "filter_record_close", size: 20) }.accessibilityLabel("取消选择子分类")
                Spacer(); Text(parent?.name ?? "分类").font(.system(size: 14, weight: .semibold)); Spacer()
                Button { transferPanelState.taxonomyFixedKind = draft.kind; transferPanelState.taxonomyShowsTags = false; transferPanelState.showsCategorySettings = true } label: { ReplicaIcon(name: "main_record_switch_2", size: 14).frame(width: 20, height: 20) }.accessibilityLabel("管理子分类")
            }.buttonStyle(.plain).padding(.horizontal, 16).frame(height: 46)
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 6), spacing: 6) {
                    ForEach(choices) { category in
                        Button { draft.selectCategory(category); transferPanelState.categoryParentID = nil } label: { categoryChoice(category, compact: true) }.buttonStyle(.plain)
                    }
                }.padding(.horizontal, 6).padding(.top, 4)
            }
        }.frame(width: 346, height: 204).background(colorScheme == .dark ? Color(white: 0.11) : Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 20))
            .background { ReplicaModalEscapeGuard(active: true) { transferPanelState.categoryParentID = nil } }
    }

    private func applyRecordCurrencyAfterSuccessfulRepeat() {
        guard currencySessionState.session.origin == .ordinaryFactory else { return }
        currencySessionState.session.resetAfterSuccessfulOrdinaryRepeat()
        applyAutomaticRecordCurrency(trigger: .factory)
    }

    private func applyAutomaticRecordCurrency(trigger: LedgerRecordCurrencySession.Trigger = .accountSelection) {
        let session = currencySessionState.session
        let accountID = draft.kind == .transfer ? draft.fromAccountID : draft.accountID
        guard let code = session.proposal(trigger: trigger, kind: draft.kind.rawValue,
            currentCode: draft.currencyCode,
            amountIsEmpty: draft.amountText.isEmpty && draft.pendingAmountOperation == nil && draft.firstAmountMinor == nil
                && Money.parseMinorUnits(draft.feeText) == 0 && Money.parseMinorUnits(draft.discountText) == 0,
            isSplit: draft.isSplitPayment, activeBookID: store.activeBookID, targetBookID: draft.targetBookID,
            accountCode: store.accounts.first(where: { $0.id == accountID })?.currencyCode,
            bookCode: recordBook?.currencyCode) else { return }
        let error = LedgerRecordCurrencySession.applying(code, cachedRate: store.cachedCurrencyRate(code)) {
            draft.currencyCode = $0; draft.exchangeRate = $1
        }
        if let error { draft.validationMessage = error }
        else { currencySessionState.session.didAssignAutomatically(code) }
    }

    private func selectRecordCurrencyAccount(_ id: UUID?, isTransferSource: Bool) {
        let code = draft.currencyCode, rate = draft.exchangeRate
        if isTransferSource { store.selectTransferSourceAccount(id, draft: draft) }
        else { store.selectRecordAccount(id, draft: draft) }
        guard currencySessionState.session.origin == .ordinaryFactory else { return }
        draft.currencyCode = code; draft.exchangeRate = rate
        applyAutomaticRecordCurrency()
    }

    private func ordinaryCurrencyAccountBinding(_ keyPath: ReferenceWritableKeyPath<EntryDraft, UUID?>,
                                               isTransferSource: Bool) -> Binding<UUID?> {
        Binding(get: { draft[keyPath: keyPath] }, set: { id in
            if currencySessionState.session.origin == .ordinaryFactory {
                selectRecordCurrencyAccount(id, isTransferSource: isTransferSource)
            } else { draft[keyPath: keyPath] = id }
        })
    }

    private func binding<Value>(_ keyPath: ReferenceWritableKeyPath<EntryDraft, Value>) -> Binding<Value> {
        Binding(get: { draft[keyPath: keyPath] }, set: { draft[keyPath: keyPath] = $0 })
    }

    private func recordKindIsVisible(_ kind: EntryKind) -> Bool {
        kind != .transfer || assetEntrySession.showsTransferChoice(currentIsTransfer: draft.kind == .transfer)
    }

    private var recordKindBinding: Binding<EntryKind> {
        Binding(get: { draft.kind }, set: { newKind in
            guard assetEntrySession.permitsKindChange(currentIsTransfer: draft.kind == .transfer,
                requestsTransfer: newKind == .transfer) else { return }
            preferences.reloadFromStorage()
            guard LedgerRefundEntryPolicy.permitsKindChange(from: draft.kind, to: newKind,
                isEditing: entryID != nil, refundsEnabled: preferences.values.refundsEnabled) else { return }
            if allowsLastRecordKindMemory && [.expense, .income, .transfer].contains(newKind) {
                preferences.values.lastRecordKind = newKind.rawValue
            }
            guard draft.kind != newKind else { return }
            transferPanelState.editingNote = false; noteFocused = false; transferPanelState.amountFocusRequest += 1
            draft.changeRecordKind(to: newKind)
            if newKind == .transfer && entryID == nil && !transferPanelState.initializedTransfer {
                draft.fromAccountID = nil
                draft.toAccountID = nil
                if (Money.parseMinorUnits(draft.feeText) ?? 0) == 0 { draft.feeAccountID = nil }
                if (Money.parseMinorUnits(draft.discountText) ?? 0) == 0 { draft.discountAccountID = nil }
                transferPanelState.initializedTransfer = true
            }
            draft.category = recordCategories
                .filter { $0.kind == newKind && !$0.isArchived && $0.parentID == nil }
                .sorted { $0.sortOrder < $1.sortOrder }.first?.name ?? newKind.defaultCategory
        })
    }

    private var categoryInput: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("分类名称", text: binding(\.category))
            let options = recordCategories
                .filter { $0.kind == draft.kind && !$0.isArchived }
                .sorted { $0.sortOrder < $1.sortOrder }
            let parents = options.filter { $0.parentID == nil }
            if !parents.isEmpty {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                    ForEach(parents) { category in
                        let children = options.filter { $0.parentID == category.id }
                        if children.isEmpty {
                            Button { draft.selectCategory(category) } label: { categoryChoice(category) }
                                .buttonStyle(.plain)
                        } else {
                            Menu {
                                if LedgerEntryUIPolicy.showsParentChoice(hasChildren: !children.isEmpty,
                                    hidesParent: preferences.values.hidesParentCategoryChoice ?? false) {
                                    Button(category.name) { draft.selectCategory(category) }
                                }
                                ForEach(children) { child in
                                    Button(child.name) { draft.selectCategory(child) }
                                }
                            } label: { categoryChoice(category) }
                            .menuStyle(.borderlessButton)
                            .accessibilityLabel("选择\(category.name)或其子分类")
                        }
                    }
                }
            }
        }
    }

    private func categoryChoice(_ category: LedgerCategory, compact: Bool = false) -> some View {
        let selectedChild = recordCategories.first {
            $0.parentID == category.id && !$0.isArchived && draft.selectsCategory($0)
        }
        let selected = draft.selectsCategory(category) || (!compact && selectedChild != nil)
        let displayCategory = compact ? category : (selectedChild ?? category)
        let displayTitle = !compact && selectedChild != nil ? category.name + "-" + displayCategory.name : category.name
        return VStack(spacing: 3) {
            Group {
                if let name = ReplicaAssets.categoryNames[displayCategory.name] { ReplicaIcon(name: name, size: compact ? 18 : 19) }
                else { Image(systemName: category.symbolName).font(.system(size: 20)) }
            }
                .frame(width: compact ? 32 : 35, height: compact ? 32 : 35)
                .background { Circle().fill(selected ? entryAccent : (colorScheme == .dark ? Color(white: 0.128) : Color.primary.opacity(0.04))).frame(width: selected && !compact ? 35 : 32, height: selected && !compact ? 35 : 32) }
                .foregroundStyle(selected || colorScheme == .dark ? Color.white : Color.primary.opacity(0.78))
                .overlay(alignment: .bottomTrailing) {
                    if recordCategories.contains(where: { $0.parentID == category.id && !$0.isArchived }) {
                        Image(systemName: "ellipsis").font(.system(size: 6, weight: .bold)).foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
                            .frame(width: 8, height: 8).background(colorScheme == .dark ? Color.white : Color.gray, in: Circle())
                    }
                }
            Text(displayTitle).font(.system(size: 10)).lineLimit(1)
        }
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .top)
        .foregroundStyle(colorScheme == .dark ? Color.white : Color.primary.opacity(0.68))
        .accessibilityLabel(displayTitle)
    }

    private var discountFields: some View {
        Group {
            TextField("优惠金额（元）", text: binding(\.discountText))
                .textFieldStyle(.roundedBorder)
            if (Money.parseMinorUnits(draft.discountText) ?? 0) > 0 {
                accountPicker("优惠入账账户", selection: binding(\.discountAccountID))
            }
            Text(draft.kind == .expense
                 ? "金额按优惠前记录；优惠计入所选账户余额，支出统计和退款额度按实付金额计算。"
                 : "优惠计入所选账户余额及收入统计，不改变转账本金。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func accountPicker(_ title: String, selection: Binding<UUID?>, allowsExternal: Bool = false) -> some View {
        let selectableAccounts = crossBookAccountChoices ?? store.selectableAccounts(for: selection.wrappedValue)
        return Picker(title, selection: selection) {
            Text(allowsExternal ? "外部账户" : "请选择账户").tag(Optional<UUID>.none)
            ForEach(selectableAccounts) { account in Text(account.name).tag(Optional(account.id)) }
        }
        .pickerStyle(.menu)
    }

    private func replicaAccountPicker(_ title: String, selection: Binding<UUID?>, allowsExternal: Bool = false) -> some View {
        let selected = recordAccountSelection(selection.wrappedValue)
        return HStack(spacing: 3) {
          Button {
              transferPanelState.accountQuery = ""
              transferPanelState.accountTarget = title
          } label: {
            HStack(spacing: 4) {
                if title == "账户" { ReplicaIcon(name: selected?.kind == .bank ? "account_储蓄卡" : "account_现金钱包", size: 9).foregroundColor(.white).frame(width: 12, height: 12).background(Color(red: 1, green: 0.76, blue: 0.18), in: Circle()) }
                Text(title == "账户" && draft.isSplitPayment ? "包含\(draft.splitLines.count)个账户" : selected?.name ?? (allowsExternal ? "请选择\(title)" : "请选择账户"))
                    .font(.system(size: 12)).lineLimit(1)
            }.frame(maxWidth: title == "账户" ? nil : .infinity, alignment: .leading)
          }.buttonStyle(.plain).accessibilityLabel(interface[title]).accessibilityValue(title == "账户" && draft.isSplitPayment ? "包含\(draft.splitLines.count)个账户" : selected?.name ?? "请选择账户")
          if title == "账户", selected != nil {
              Button { selection.wrappedValue = nil; if draft.isSplitPayment { draft.isSplitPayment = false; draft.splitLines = []; draft.discountText = "0"; draft.discountAccountID = nil }; transferPanelState.userSelectedAccount = true } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 10)).foregroundStyle(Color.primary.opacity(0.28)) }.buttonStyle(.plain).accessibilityLabel("不选择账户")
          }
        }.padding(.horizontal, title == "账户" ? 6 : 0).padding(.vertical, title == "账户" ? 3 : 0)
            .background(title == "账户" ? recordOptionBackground : .clear, in: Capsule())
    }

    private var replicaTagPanel: some View {
        ReplicaTagPanel(store: store, selectedIDs: draft.tagIDs,
            close: { transferPanelState.showsTags = false },
            manage: { transferPanelState.taxonomyShowsTags = true; transferPanelState.showsCategorySettings = true },
            confirm: { selected in draft.tagIDs = selected; transferPanelState.showsTags = false; return nil })
    }

    private var selectedReplicaAccount: Binding<UUID?> {
        switch transferPanelState.accountTarget {
        case "转出账户": return ordinaryCurrencyAccountBinding(\.fromAccountID, isTransferSource: true)
        case "转入账户": return binding(\.toAccountID)
        case "手续费账户": return binding(\.feeAccountID)
        case "优惠入账账户": return binding(\.discountAccountID)
        default: return ordinaryCurrencyAccountBinding(\.accountID, isTransferSource: false)
        }
    }

    private var crossBookAccountChoices: [LedgerAccount]? {
        guard let destination = draft.targetBookID, destination != store.activeBookID else { return nil }
        return store.crossBookRecordAccounts(in: destination, includesHidden: preferences.values.allowsHiddenAccounts)
    }

    private func recordAccountSelection(_ id: UUID?) -> LedgerAccount? {
        guard let id else { return nil }
        if let entryID = draft.editingEntryID,
           let original = store.entries.first(where: { $0.id == entryID && $0.kind == draft.kind }),
           original.retainsPosting(to: id) || (crossBookAccountChoices != nil && original.referencedAccountIDs.contains(id)) {
            return store.accountForHistoricalDisplay(id)
        }
        let choices = crossBookAccountChoices ?? preferences.accountChoices(store, selectedID: id)
        return choices.first { $0.id == id }
    }

    private func selectSingleRecordAccount(_ id: UUID?) {
        if draft.isSplitPayment {
            draft.isSplitPayment = false
            draft.splitLines = []
            draft.discountText = "0"
            draft.discountAccountID = nil
        }
        selectRecordCurrencyAccount(id, isTransferSource: false)
        draft.validationMessage = nil
        transferPanelState.userSelectedAccount = true
        transferPanelState.accountTarget = nil
    }

    @ViewBuilder private var replicaAccountPanel: some View {
        if crossBookAccountChoices == nil && draft.kind == .expense && transferPanelState.accountTarget == "账户" && (draft.currencyCode ?? recordBook?.currencyCode ?? "CNY") == "CNY" {
            ReplicaSplitAccountsPanel(store: store, lines: draft.isSplitPayment ? draft.splitLines : [], combination: draft.isSplitPayment, selectedID: draft.accountID, bookID: recordBook?.id, includesHidden: preferences.values.allowsHiddenAccounts,
                close: { transferPanelState.accountTarget = nil }, add: { transferPanelState.showsAccountManagement = true },
                confirm: { lines, total in
                    if let error = draft.applySplitPayment(lines, total: total) { return error }
                    transferPanelState.userSelectedAccount = true; transferPanelState.accountTarget = nil; return nil
                }, selectSingle: { id in
                    selectSingleRecordAccount(id); return nil
                })
        } else {
        ReplicaAccountPanel(store: store, selectedID: selectedReplicaAccount.wrappedValue, includesHidden: preferences.values.allowsHiddenAccounts,
            accountsOverride: crossBookAccountChoices,
            close: { transferPanelState.accountTarget = nil },
            add: { transferPanelState.showsAccountManagement = true },
            select: { accountID in
                if transferPanelState.accountTarget == "账户" {
                    selectSingleRecordAccount(accountID)
                    return nil
                }
                if transferPanelState.accountTarget == "转出账户" { selectRecordCurrencyAccount(accountID, isTransferSource: true) }
                else { selectedReplicaAccount.wrappedValue = accountID }
                draft.validationMessage = nil
                transferPanelState.accountTarget = nil
                return nil
            })
        }
    }

    private func replicaTransferAccount(_ title: String, selection: Binding<UUID?>) -> some View {
        let account = recordAccountSelection(selection.wrappedValue)
        return HStack(spacing: 8) {
            Button {
                transferPanelState.accountQuery = ""
                transferPanelState.accountTarget = title
            } label: {
                HStack(spacing: 10) {
                    if let account {
                        ReplicaAccountGlyph(account: account, size: account.kind == .credit ? 28 : 26).frame(width: 26).offset(x: account.kind == .credit ? -2 : 0)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(account.name).font(.system(size: 13, weight: .semibold))
                            Text(account.displayType.title).font(.system(size: account.kind == .credit ? 10 : 11, weight: .regular)).foregroundStyle(.secondary)
                        }.offset(x: account.kind == .credit ? -1.5 : 0)
                    } else { Text(isExternalEntry ? "外部账户" : "请选择\(title)").font(.system(size: 13, weight: .semibold)) }
                    Spacer(minLength: 0)
                }.frame(maxHeight: .infinity).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(interface[title])
                .accessibilityValue(account?.name ?? (isExternalEntry ? "外部账户" : "请选择\(title)"))
            if let account {
                VStack(alignment: .trailing, spacing: 3) {
                    HStack(spacing: 5) {
                    Text(store.displayBalanceMinor(for: account.id).map { moneyDisplay.currency($0, code: account.currencyCode) } ?? "—").font(.system(size: 13))
                if ((account.kind == .credit && account.displayType.title == "信用卡" && draft.editingEntryID == nil && store.balanceMinor(for: account.id) < 0) || (repaymentMode && account.kind == .credit && account.displayType.title != "信用卡") || loanPaymentAccountID != nil && account.kind == .loan && account.displayType.usesDebtBalance) && title == "转入账户" {
                    Button("全部还款") {
                        let value = store.balanceMinor(for: account.id)
                        let amount: Int64
                        if account.kind == .credit {
                            guard let repayment = store.repaymentAmountMinor(for: account.id) else { draft.validationMessage = "欠款金额超出支持范围。";return }
                            if account.displayType.title == "信用卡" {
                                draft.validationMessage = draft.applyFullCreditRepayment(amountMinor: repayment, currencyCode: account.currencyCode)
                                return
                            }
                            amount = repayment
                        } else {
                            guard value != Int64.min else { draft.validationMessage = "欠款金额超出支持范围。";return }
                            amount = max(0, -value)
                        }
                        draft.cancelAmountCalculation()
                        draft.setAmountText(Money.inputString(amount))
                        draft.validationMessage = nil
                    }.buttonStyle(.plain).font(.system(size: 8.5, weight: .semibold)).foregroundStyle(.blue)
                        .padding(.horizontal, 4).padding(.vertical, 1.5).background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 5))
                }
                // EL: ordinary source cards hide the action for zero or negative
                // transferAllPrice. Dedicated loan payment modes retain their form.
                if title == "转出账户" && (loanPaymentAccountID != nil || store.balanceMinor(for: account.id) > 0) {
                    Button(loanPaymentAccountID != nil && account.kind == .loan && !account.displayType.usesDebtBalance ? "全部收款" : "全部转出") {
                        draft.cancelAmountCalculation()
                        draft.setAmountText(Money.inputString(max(0, store.balanceMinor(for: account.id))))
                        draft.validationMessage = nil
                    }.buttonStyle(.plain).font(.system(size: 10, weight: .semibold)).foregroundStyle(.blue)
                        .padding(.horizontal, 4).padding(.vertical, 3).background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 5))
                }
                    }.offset(x: repaymentMode && title == "转入账户" && account.kind == .credit ? 4 : 0, y: repaymentMode && title == "转入账户" && account.kind == .credit ? 2 : 0)
                    if let available = store.estimatedCreditAvailableMinor(for: account.id) {
                        Text("可用额度: " + moneyDisplay.amount(available)).font(.system(size: 10, weight: .regular)).foregroundStyle(Color.primary.opacity(0.35)).offset(x: repaymentMode ? -1 : 0)
                    }
                }
            }
        }.frame(maxWidth: .infinity, minHeight: 50, maxHeight: 50).padding(.horizontal, 14)
            .background(recordOptionBackground, in: RoundedRectangle(cornerRadius: 16))
    }

    private var splitAllocatedMinor: Int64? {
        var total: Int64 = 0
        for line in draft.splitLines {
            guard let amount = Money.parseMinorUnits(line.amountText) else { return nil }
            let (nextTotal, overflow) = total.addingReportingOverflow(amount)
            guard !overflow else { return nil }
            total = nextTotal
        }
        return total
    }

    private func splitAccountBinding(_ id: UUID) -> Binding<UUID?> {
        Binding(
            get: { draft.splitLines.first(where: { $0.id == id })?.accountID },
            set: { draft.setSplitAccount($0, for: id) }
        )
    }

    private func splitAmountBinding(_ id: UUID) -> Binding<String> {
        Binding(
            get: { draft.splitLines.first(where: { $0.id == id })?.amountText ?? "" },
            set: { draft.setSplitAmountText($0, for: id) }
        )
    }

    private func closeEditor() {
        if isExternalEntry { externalCloseAction?() }
        dismiss()
    }

    private func save(confirming preview: LedgerStore.ExpenseEditPreview? = nil) {
        guard !isTemplateEditor else { showTemplateNamePrompt(); return }
        if let message = entryCommitUnavailableMessage {
            draft.validationMessage = message
            return
        }
        if isExternalEntry, draft.externalURLBookID != store.activeBookID {
            draft.validationMessage = "当前账本已切换。请关闭此链接草稿后重新打开，不能写入其他账本。"
            return
        }
        if preview == nil, let impact = store.expenseEditPreview(draft) {
            transferPanelState.repeatAfterPreview = false
            transferPanelState.editPreview = impact
            return
        }
        let priorBookID = store.activeBookID
        if let message = store.save(draft, confirming: preview) {
            draft.validationMessage = message
        } else {
            if let entryID = draft.editingEntryID, let destinationBookID = store.activeBookID,
               destinationBookID != priorBookID {
                onCrossBookSave?(LedgerSearchEntryIdentity(bookID: destinationBookID, entryID: entryID))
            }
            if isExternalEntry { externalSaveAction?(draft.externalRequestID) }
            // HG: only completion save reaches here. Template naming and save-and-record-again
            // keep their existing paths; failure above emits no navigation completion.
            preferences.reloadFromStorage()
            let templateDestination = LedgerTemplateUIPolicy.destinationAfterSave(
                templateID: appliedTemplateID, isTemplateEditor: isTemplateEditor, succeeded: true,
                returnsHomeAfterTemplateEntry: preferences.values.returnsHomeAfterTemplateEntry)
            if templateDestination != .unchanged { templateRecordSavedAction?(templateDestination) }
            dismiss()
        }
    }
}

private struct AccountsView: View {
    @ObservedObject var store: LedgerStore
    @Environment(\.dismiss) private var dismiss
    var body: some View { ReplicaAccountCreation(store: store, close: { dismiss() }) }
}

private struct CategoryTagManagerView: View {
    @ObservedObject var store: LedgerStore
    var showTags = false
    var fixedKind: EntryKind? = nil
    var bookID: UUID? = nil
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        Group {
            if showTags { ReplicaTagManager(store: store, close: { dismiss() }) }
            else { ReplicaCategoryManager(store: store, close: { dismiss() }, fixedKind: fixedKind, bookID: bookID) }
        }.frame(width: 616, height: 616)
    }
}

private struct BookManagerView: View {
    @ObservedObject var store: LedgerStore

    var body: some View {
        ReplicaBookManager(store: store)
    }
}

#if APOLLOCOST_SNAPSHOT
@MainActor enum Stage1SnapshotViews {
    static func page(_ name: String, store: LedgerStore) -> AnyView {
        switch name {
        case "books":
            let books = ["开支", "投资", "借贷", "汇兑", "实验iCost1024"].enumerated().map { LedgerBook(name: $0.element, symbolName: "lightbulb", sortOrder: $0.offset) }
            return AnyView(ReplicaBookPanel(books: books, close: {}, select: { _ in nil }))
        case "currency":
            return AnyView(ReplicaCurrencyPanel(selectedCode: "CNY", rate: { ["CNY": "1.00000000", "USD": "6.68391185", "HKD": "0.85193385", "GBP": "8.90744917"][$0] ?? "" }, close: {}, select: { _ in }))
        case "exchange":
            return AnyView(ReplicaExchangePanel(code: "USD", amount: "2", rate: "6.68391185", close: {}, confirm: { _, _ in nil }))
        case "expense", "income", "transfer":
            let kind: EntryKind = name == "income" ? .income : name == "transfer" ? .transfer : .expense
            return AnyView(EntryEditorView(store: store, entryID: nil, defaultAccountID: nil, initialDate: Date(timeIntervalSince1970: 1794405600), initialKind: kind).frame(width: 616, height: 616))
        case "detail":
            guard let entry = store.entries.first(where: { $0.kind == .expense && $0.category == "烟酒" }) else { fatalError("Missing fictional detail sample") }
            return AnyView(OverviewEntryDetail(store: store, entryID: entry.id))
        default:
            return AnyView(LedgerView(store: store, externalURLCoordinator: ExternalEntryURLCoordinator()).frame(width: 1335, height: 995))
        }
    }
}
#endif
