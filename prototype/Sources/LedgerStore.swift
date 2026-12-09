import Combine
import Foundation
import Darwin

private typealias AssetGroupOrderPreferences = LedgerBackupGroupOrderSnapshot

private extension LedgerBackupGroupOrderSnapshot {
    var isValid: Bool {
        do {
            try LedgerBackupGroupOrderCodec.validate(self,
                allowedDefaultGroupKeys: Set(LedgerAccountType.groups + ["投资账户", "借贷账户"]))
            return true
        } catch { return false }
    }
}

public struct CategoryExpenseSummary: Identifiable {
    public let id: String
    public let categoryID: UUID?
    public let name: String
    public var exactAmount: Decimal
    public var amount: Int64 { Money.boundedMinor(exactAmount) }
}

public struct CategorySourceSummary: Identifiable {
    public var id: UUID { entry.id }
    public let entry: LedgerEntry
    public let amount: Int64
}

public struct MonthlyIncomeExpenseSummary: Identifiable {
    public var id: Date { start }
    public let start: Date
    public let income: Int64
    public let expense: Int64
    public let incomeChange: Int64
    public let expenseChange: Int64
    public let previousIncome: Int64
    public let previousExpense: Int64
}

public struct DailyIncomeExpenseSummary: Identifiable {
    public var id: Date { start }
    public let start: Date
    public let end: Date
    public let income: Int64
    public let expense: Int64
}

public struct LedgerScreenshotRowPreview {
    let entry: LedgerEntry
    public var baseAmountMinor: Int64 { entry.amountMinor }
    public let needsSimilarBillConfirmation: Bool
    fileprivate let identity: LedgerScreenshotRowIdentity
    fileprivate let snapshotToken: String
}

struct LedgerScreenshotRowError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

public enum LedgerScreenshotRowStatus {
    case available, confirmed, layoutChanged, otherBook
}

@MainActor public final class LedgerStore: ObservableObject {
    @Published public private(set) var books: [LedgerBook] = []
    @Published public private(set) var activeBookID: UUID?
    @Published public private(set) var categories: [LedgerCategory] = []
    public var ordinaryEntryCategories: [LedgerCategory] { categories.filter(\.isOrdinaryEntryCategory) }
    @Published public private(set) var tags: [LedgerTag] = []
    @Published public private(set) var accounts: [LedgerAccount] = []
    @Published public private(set) var entries: [LedgerEntry] = []
    @Published public private(set) var savedFilters: [LedgerFilterPreset] = []
    @Published public private(set) var savedRecordTemplates: [LedgerRecordTemplate] = []
    @Published public private(set) var recurringPlanRevision = 0
    @Published public private(set) var automaticallyExecutingRecurringBooks: Set<UUID> = []
    @Published public private(set) var recurringExecutionMessage: String?
    @Published public private(set) var templateMessage: String?
    @Published public private(set) var assetGroupOrderMessage: String?
    @Published private var assetGroupOrders = AssetGroupOrderPreferences(byBook: [:])
    private var assetGroupOrderStorageUsable = true
    private var assetGroupOrderURL: URL { fileURL.deletingPathExtension().appendingPathExtension("asset-groups.json") }
    @Published public private(set) var filterStorageMessage: String?
    @Published public private(set) var showsHiddenAccountsAndBills = false
    @Published var activeSheet: LedgerSheet?
    @Published public var pendingDeleteID: UUID?
    @Published var pendingBookDeletionID: UUID?
    @Published var bookNameDraft = ""
    @Published var accountNameDraft = ""
    @Published var accountOpeningBalanceDraft = "0"
    @Published var accountKindDraft: LedgerAccountKind = .cash
    @Published public var editingCreditAccountID: UUID?
    @Published public var creditLimitDraft = ""
    @Published public var billingDayDraft = ""
    @Published public var dueDayDraft = ""
    @Published public var creditSettingsMessage: String?
    @Published var categoryNameDraft = ""
    @Published var categoryKindDraft: EntryKind = .expense
    @Published var editingCategoryID: UUID?
    @Published var categoryParentDraftID: UUID?
    @Published var categorySymbolDraft = "tag.fill"
    @Published var categoryColorDraft = "#808080"
    @Published var tagNameDraft = ""
    @Published var tagGroupDraft = ""
    @Published public var bookMessage: String?
    @Published public var accountMessage: String?
    @Published public var taxonomyMessage: String?
    @Published public var storageMessage: String?

    // Explicit whole-ledger reset is offered only for the host-selected local app store.
    var allowsLocalReplacement = false
    private let fileURL: URL
    private var lastOrdinaryAccountByBook: [UUID: UUID] = [:]
    private let persistence: LedgerPersistence
    public let preferences: any LedgerPreferenceStorage
    private let filterPersistence: FilterPresetPersistence
    private var storedDocument = LedgerDocument.starter()
    public private(set) var storageUsable = true
    private var filterStorageUsable = true
    private var templateStorageUsable = true
    private var templateURL: URL { fileURL.deletingPathExtension().appendingPathExtension("templates.json") }

    static func defaultFileURL() -> URL {
        #if os(iOS)
        return URL.documentsDirectory.appendingPathComponent("ApolloCost/ledger.json")
        #else
        if LedgerPortablePreview.isEnabled {
            return LedgerPortablePreview.ledgerURL(beside: Bundle.main.bundleURL)
        }
        if let path = Bundle.main.object(forInfoDictionaryKey: "ApolloCostPreviewLedger") as? String {
            return URL(fileURLWithPath: path)
        }
        if Bundle.main.object(forInfoDictionaryKey: "ApolloCostLegacyLedger") is String {
            return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("ApolloCost/ledger.json")
        }
        return Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("local-data/ledger.json")
        #endif
    }

    public init(fileURL: URL? = nil, preferences: any LedgerPreferenceStorage = UserDefaults.standard,
         startupMigrationError: Error? = nil, allowSeeding: Bool = true,
         seed: () throws -> LedgerDocument = LedgerDocument.starter) {
        let portableURL = fileURL == nil && LedgerPortablePreview.isEnabled ? Self.defaultFileURL() : nil
        let startup = portableURL.map {
            LedgerStartup.prepare(legacySource: nil, destination: $0, fallback: preferences, portablePreview: true)
        }
        let preferences = startup?.preferences ?? preferences
        self.preferences = preferences
        var migrationError = startupMigrationError ?? startup?.migrationError
        #if os(iOS)
        self.fileURL = fileURL ?? Self.defaultFileURL()
        #else
        if let fileURL = fileURL ?? portableURL {
            self.fileURL = fileURL
        } else if let previewPath = Bundle.main.object(forInfoDictionaryKey: "ApolloCostPreviewLedger") as? String {
            self.fileURL = URL(fileURLWithPath: previewPath)
        } else if let legacyPath = Bundle.main.object(forInfoDictionaryKey: "ApolloCostLegacyLedger") as? String {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            let destination = support.appendingPathComponent("ApolloCost/ledger.json")
            self.fileURL = destination
            do { try InstalledLedgerMigration.copyIfNeeded(from: URL(fileURLWithPath: legacyPath), to: destination) }
            catch { migrationError = error }
        } else {
            let prototypeRoot = Bundle.main.bundleURL
                .deletingLastPathComponent()
                .deletingLastPathComponent()
            self.fileURL = prototypeRoot.appendingPathComponent("local-data/ledger.json")
        }
        #endif
        self.persistence = LedgerPersistence(fileURL: self.fileURL)
        let filterURL = self.fileURL.deletingLastPathComponent()
            .appendingPathComponent(self.fileURL.deletingPathExtension().lastPathComponent + ".filters.json")
        self.filterPersistence = FilterPresetPersistence(fileURL: filterURL)
        if let error = preferences.lastErrorMessage {
            storageUsable = false
            filterStorageUsable = false
            storageMessage = error
            return
        }
        self.showsHiddenAccountsAndBills = preferences.bool(forKey: "ApolloCost.showsHiddenAccountsAndBills")
        if let migrationError {
            storageUsable = false
            filterStorageUsable = false
            storageMessage = "原账本复制失败，已停止写入：\(migrationError.localizedDescription)"
            return
        }
        loadOrSeed(allowSeeding: allowSeeding, seed: seed)
        let automaticKey = LedgerLocalPreferenceSnapshot.automaticRecurringExecutionKey
        if let data = preferences.data(forKey: automaticKey),
           let execution = try? JSONDecoder().decode(LedgerLocalPreferenceSnapshot.AutomaticRecurringExecution.self, from: data),
           execution.isValid, execution.ledgerPath == recurringLedgerPath {
            automaticallyExecutingRecurringBooks = Set(execution.bookIDs)
        }
        do {
            if let saved = try readAssetGroupOrder() {
                assetGroupOrders = saved
            }
        } catch {
            assetGroupOrderStorageUsable = false
            assetGroupOrderMessage = "分组顺序暂时无法读取，已保留原文件并停止排序：" + error.localizedDescription
        }
        do {
            savedFilters = try filterPersistence.load()
        } catch {
            filterStorageUsable = false
            filterStorageMessage = "筛选方案读取失败，已停止修改：\(error.localizedDescription)"
        }
        do {
            savedRecordTemplates = try readRecordTemplates()
        } catch {
            templateStorageUsable = false
            templateMessage = "模板暂时无法读取，请保留原文件后检查。"
        }
    }

    public var currentBookTemplates: [LedgerRecordTemplate] { savedRecordTemplates.filter { $0.bookID == activeBookID }.sorted { $0.createdAt > $1.createdAt } }

    public var currentInstallmentPlans: [LedgerInstallmentPlan] {
        guard let activeBookID else { return [] }
        return (storedDocument.installmentPlans ?? []).filter { $0.bookID == activeBookID && $0.archivedAt == nil }
            .sorted { $0.createdAt > $1.createdAt }
    }

    public var archivedInstallmentPlans: [LedgerInstallmentPlan] {
        guard let activeBookID else { return [] }
        return (storedDocument.installmentPlans ?? []).filter { $0.bookID == activeBookID && $0.archivedAt != nil }
            .sorted { ($0.archivedAt ?? .distantPast) > ($1.archivedAt ?? .distantPast) }
    }

    /// Resolves a valid live owner entry to its plan context, or returns the
    /// read-only context retained after an archived plan was removed. A
    /// retained context never restores plan ownership or navigation.
    public func installmentDisplayContext(for entry: LedgerEntry) -> LedgerInstallmentRetainedContext? {
        let retained = entry.retainedInstallmentContext
        guard storageUsable,
              let planID = entry.installmentPlanID,
              let termID = entry.installmentTermID,
              let component = entry.installmentComponent,
              let expectedBookID = entry.bookID ?? activeBookID else { return retained }
        let document = documentByReplacingActiveBook()
        guard let plan = (document.installmentPlans ?? []).first(where: {
            $0.id == planID && $0.bookID == expectedBookID
        }),
        let term = plan.terms.first(where: { $0.id == termID }),
        (component == .principal ? term.postedPrincipalEntryID : term.postedInterestEntryID) == entry.id else {
            return retained
        }
        return LedgerInstallmentRetainedContext(
            planName: plan.name, sequence: term.sequence, termCount: plan.terms.count, component: component
        )
    }

    /// Uses the user's raw note when present; otherwise derives a display-only
    /// installment label without changing the stored note or searchable text.
    public func installmentDisplayNote(for entry: LedgerEntry) -> String {
        guard entry.note.isEmpty,
              let context = installmentDisplayContext(for: entry) else { return entry.note }
        return "消费分期 · \(context.planName)"
    }

    public var currentRecurringPlans: [LedgerRecurringPlan] {
        guard let activeBookID else { return [] }
        return (storedDocument.recurringPlans ?? []).filter { $0.bookID == activeBookID }
            .sorted { $0.createdAt > $1.createdAt }
    }

    private func installmentAccountSnapshots(for document: LedgerDocument) -> [LedgerInstallmentAccountSnapshot] {
        var balances: [UUID: Int64] = [:]
        for account in document.accounts where balances[account.id] == nil {
            balances[account.id] = balanceMinor(for: account.id)
        }
        return LedgerInstallmentLedger.accountSnapshots(in: document, balances: balances)
    }

    private func validateInstallmentDocument(_ document: LedgerDocument) -> String? {
        LedgerInstallmentLedger.validationMessage(document)
    }

    // JSONEncoder's .iso8601 strategy persists whole seconds. Normalize new
    // installment-owned dates to that same precision before publishing them so
    // later read/modify/write transitions compare the in-memory and disk graph.
    private func installmentPersistenceDate(_ date: Date) -> Date {
        Date(timeIntervalSince1970: floor(date.timeIntervalSince1970))
    }

    private func installmentCandidateError(_ document: LedgerDocument) -> String? {
        if let error = validateInstallmentDocument(document) { return error }
        if let error = LedgerAccountValuation.validationError(in: document) {
            return "分期操作后的账户币种或估值校验失败：\(error)"
        }
        guard accountDocumentFitsAssetTotals(document) else {
            return "分期操作后的账户余额或人民币资产合计超出支持范围。"
        }
        return nil
    }

    /// True only for a live posted installment owner whose narrow metadata edit
    /// can be validated without permitting changes to its financial identity.
    public func canEditInstallmentOwnerMetadata(for entry: LedgerEntry) -> Bool {
        guard storageUsable, let activeBookID,
              entry.bookID == activeBookID,
              entry.kind == .expense,
              entry.currencyCode == "CNY",
              let planID = entry.installmentPlanID,
              let termID = entry.installmentTermID,
              let component = entry.installmentComponent,
              !entry.isRecurringOwned,
              let plan = (storedDocument.installmentPlans ?? []).first(where: {
                  $0.id == planID && $0.bookID == activeBookID && $0.archivedAt == nil
              }),
              let term = plan.terms.first(where: { $0.id == termID }),
              (component == .principal ? term.postedPrincipalEntryID : term.postedInterestEntryID) == entry.id,
              entry.attachmentPaths.isEmpty, entry.location == nil,
              entry.sourceExpenseID == nil, entry.claimSourceIDs.isEmpty,
              entry.reimbursementAdjustmentReceiptID == nil,
              entry.reimbursementBatchID == nil, entry.reimbursementAllocations == nil,
              entry.reimbursementSettled == nil, entry.reimbursementAmountMinor == 0,
              !entry.isReimbursementAdjustment,
              !storedDocument.entries.contains(where: {
                  $0.id != entry.id && ($0.sourceExpenseID == entry.id || $0.claimSourceIDs.contains(entry.id))
              }) else { return false }
        switch component {
        case .principal:
            return entry.reimbursementStatus == .none || entry.reimbursementStatus == .pending
        case .interest:
            return !entry.isReimbursable && entry.reimbursementStatus == .none && entry.tagIDs.isEmpty
        }
    }

    public func updateInstallmentEntryMetadata(confirming entry: LedgerEntry, reimbursable: Bool,
                                               excludeFromIncomeExpense: Bool, excludeFromBudget: Bool,
                                               tagIDs: Set<UUID>) -> String? {
        guard entryInActiveBook(for: LedgerSearchEntryIdentity(entry)) == entry else {
            return "分期账单已变化，请重新打开后再编辑。"
        }
        let draft = EntryDraft(kind: entry.kind, accounts: accounts, editing: entry)
        draft.discountAccountID = entry.discountAccountID
        draft.isReimbursable = reimbursable
        draft.excludeFromIncomeExpense = excludeFromIncomeExpense
        draft.excludeFromBudget = excludeFromBudget
        draft.tagIDs = tagIDs
        return saveInstallmentOwnerMetadata(draft, existing: entry)
    }

    private func saveInstallmentOwnerMetadata(_ draft: EntryDraft, existing: LedgerEntry) -> String? {
        guard canEditInstallmentOwnerMetadata(for: existing),
              let activeBookID,
              draft.targetBookID == nil,
              draft.editingEntryID == existing.id,
              draft.kind == .expense,
              Money.parseMinorUnits(draft.amountText) == existing.amountMinor,
              draft.date == existing.date,
              draft.accountID == existing.accountID,
              draft.fromAccountID == existing.fromAccountID,
              draft.toAccountID == existing.toAccountID,
              draft.feeAccountID == existing.feeAccountID,
              Money.parseMinorUnits(draft.feeText) == existing.feeMinor,
              draft.discountAccountID == existing.discountAccountID,
              Money.parseMinorUnits(draft.discountText) == existing.discountMinor,
              draft.category == existing.category,
              draft.note == existing.note,
              draft.sourceExpenseID == existing.sourceExpenseID,
              !draft.isSplitPayment, draft.splitLines.isEmpty,
              draft.currencyCode == nil || draft.currencyCode == "CNY",
              draft.exchangeRate == nil,
              draft.imageSelection == nil,
              draft.pendingAmountOperation == nil else {
            return "分期流水仅支持修改经验证的元数据，金额、日期、账户、分类和关联信息必须保持不变。"
        }
        var document = documentByReplacingActiveBook()
        guard let index = document.entries.firstIndex(where: { $0.id == existing.id && $0 == existing }),
              let component = existing.installmentComponent else {
            return "分期流水已变化，请重新打开后再编辑。"
        }
        let selectedTagIDs = draft.tagIDs.sorted { $0.uuidString < $1.uuidString }
        guard Set(selectedTagIDs).count == selectedTagIDs.count,
              selectedTagIDs.allSatisfy({ id in
                  document.tags.contains { $0.id == id && $0.isAvailable(in: activeBookID) && $0.isArchived != true }
              }) else {
            return "请选择当前账本中未归档的标签。"
        }
        switch component {
        case .principal:
            guard existing.reimbursementStatus == .none || existing.reimbursementStatus == .pending,
                  !document.entries.contains(where: {
                      $0.id != existing.id && ($0.sourceExpenseID == existing.id || $0.claimSourceIDs.contains(existing.id))
                  }) else {
                return "已有报销或退款关联的分期本金不能更改报销设置。"
            }
            document.entries[index].excludeFromIncomeExpense = draft.excludeFromIncomeExpense
            document.entries[index].excludeFromBudget = draft.excludeFromBudget
            document.entries[index].isReimbursable = draft.isReimbursable
            document.entries[index].reimbursementStatus = draft.isReimbursable ? .pending : .none
            document.entries[index].reimbursementAmountMinor = 0
            document.entries[index].tagIDs = selectedTagIDs
        case .interest:
            guard !draft.isReimbursable, selectedTagIDs.isEmpty,
                  !existing.isReimbursable, existing.reimbursementStatus == .none else {
                return "分期利息暂只支持修改收支统计和预算排除选项。"
            }
            document.entries[index].excludeFromIncomeExpense = draft.excludeFromIncomeExpense
            document.entries[index].excludeFromBudget = draft.excludeFromBudget
        }
        document.entries[index].updatedAt = installmentPersistenceDate(Date())
        let requiredSchemaVersion = LedgerInstallmentLedger.requiredSchemaVersion(for: document)
        document.schemaVersion = max(document.schemaVersion, requiredSchemaVersion)
        if let error = installmentCandidateError(document) { return error }
        do {
            if document.schemaVersion >= 24 && storedDocument.schemaVersion < 24 {
                _ = try persistence.createBackup(label: "before-installment-metadata")
            }
            try persistence.save(document)
            storedDocument = document
            books = document.books.sorted { $0.sortOrder < $1.sortOrder }
            publishActiveBook(activeBookID)
            return nil
        } catch {
            return "分期流水元数据未保存：\(error.localizedDescription)"
        }
    }

    private func installmentOwnedEntryIDs(in document: LedgerDocument) -> Set<UUID> {
        Set((document.installmentPlans ?? []).flatMap { plan in
            plan.terms.flatMap { [$0.postedPrincipalEntryID, $0.postedInterestEntryID].compactMap { $0 } }
        })
    }

    private func recurringOwnedEntryIDs(in document: LedgerDocument) -> Set<UUID> {
        Set((document.recurringPlans ?? []).flatMap { $0.occurrences.map(\.entryID) })
    }

    private func planOwnedEntryIDs(in document: LedgerDocument) -> Set<UUID> {
        installmentOwnedEntryIDs(in: document).union(recurringOwnedEntryIDs(in: document))
    }

    private func recurringCandidateError(_ document: LedgerDocument) -> String? {
        if let error = LedgerRecurringLedger.validationMessage(document) { return error }
        if let error = LedgerAccountValuation.validationError(in: document) {
            return "周期操作后的账户币种或估值校验失败：\(error)"
        }
        guard accountDocumentFitsAssetTotals(document) else {
            return "周期操作后的账户余额或人民币资产合计超出支持范围。"
        }
        return nil
    }

    private func recurringTagSelectionError(
        _ requestedIDs: [UUID]?,
        preservingArchivedIDs: Set<UUID> = [],
        in document: LedgerDocument,
        bookID: UUID
    ) -> String? {
        let ids = requestedIDs ?? []
        guard Set(ids).count == ids.count else { return "标签不能重复选择。" }
        for id in ids {
            guard let tag = document.tags.first(where: { $0.id == id }), tag.isAvailable(in: bookID) else {
                return "请选择当前账本可用的标签。"
            }
            if tag.isArchived == true && !preservingArchivedIDs.contains(id) {
                return "新选择的标签已归档，请改选未归档标签。"
            }
        }
        return nil
    }

    private func prepareRecurringSchema(in document: inout LedgerDocument) -> String? {
        let required = (document.recurringPlans ?? []).map(LedgerRecurringLedger.requiredSchemaVersion(for:)).max()
            ?? document.schemaVersion
        document.schemaVersion = max(document.schemaVersion, required)
        let version = document.schemaVersion
        let previous = storedDocument.schemaVersion
        if version >= LedgerRecurringDomain.incomeSchemaVersion && document.screenshotImportReceipts == nil {
            document.screenshotImportReceipts = []
        }
        if previous < LedgerRecurringDomain.foreignTransferSchemaVersion && version >= LedgerRecurringDomain.foreignTransferSchemaVersion {
            return "before-recurring-foreign-transfer"
        }
        if previous < LedgerRecurringDomain.externalTransferSchemaVersion && version >= LedgerRecurringDomain.externalTransferSchemaVersion {
            return "before-recurring-external-transfer"
        }
        if previous < LedgerRecurringDomain.transferSchemaVersion && version >= LedgerRecurringDomain.transferSchemaVersion {
            return "before-recurring-transfer"
        }
        if previous < LedgerRecurringDomain.foreignAmountSchemaVersion && version >= LedgerRecurringDomain.foreignAmountSchemaVersion {
            return "before-recurring-foreign"
        }
        if previous < LedgerRecurringDomain.incomeSchemaVersion && version >= LedgerRecurringDomain.incomeSchemaVersion {
            return "before-recurring-income"
        }
        if previous < LedgerRecurringDomain.metadataSchemaVersion && version >= LedgerRecurringDomain.metadataSchemaVersion {
            return "before-recurring-metadata"
        }
        if previous < 15 && version >= 15 { return "before-recurring-rules" }
        if previous < 14 && version >= 14 { return "before-recurring-plans" }
        return nil
    }

    private func publishRecurringPlans() {
        recurringPlanRevision &+= 1
    }

    private func planUsesAccount(_ id: UUID, in document: LedgerDocument) -> Bool {
        (document.installmentPlans ?? []).contains { $0.creditAccountID == id } ||
            (document.recurringPlans ?? []).contains { $0.accountID == id || $0.transfer?.usesAccount(id) == true }
    }

    private func planUsesCategory(_ id: UUID, in document: LedgerDocument) -> Bool {
        (document.installmentPlans ?? []).contains { $0.categoryID == id } ||
            (document.recurringPlans ?? []).contains { $0.categoryID == id }
    }

    public func createInstallmentPlan(_ draft: LedgerInstallmentPlanDraft, now: Date = Date()) -> String? {
        guard storageUsable, let activeBookID else { return "本地账本未能安全读取，当前不能创建分期计划。" }
        guard draft.firstPlannedAt.timeIntervalSinceReferenceDate.isFinite,
              now.timeIntervalSinceReferenceDate.isFinite,
              (1900...2100).contains(Calendar.current.component(.year, from: draft.firstPlannedAt)) else {
            return "请选择有效的首期日期和创建时间。"
        }
        var normalizedDraft = draft
        normalizedDraft.firstPlannedAt = installmentPersistenceDate(draft.firstPlannedAt)
        let persistedNow = installmentPersistenceDate(now)
        var document = documentByReplacingActiveBook()
        let plans = document.installmentPlans ?? []
        let requestedTagIDs = draft.tagIDs ?? []
        guard Set(requestedTagIDs).count == requestedTagIDs.count else {
            return "标签重复，请重新选择后再创建分期计划。"
        }
        guard requestedTagIDs.allSatisfy({ id in
            document.tags.contains { $0.id == id && $0.isAvailable(in: activeBookID) && $0.isArchived != true }
        }) else {
            return "请选择当前账本中未归档的分期标签。"
        }
        do {
            let snapshots = installmentAccountSnapshots(for: document)
            let plan = try LedgerInstallmentDomain.makePlan(
                from: normalizedDraft,
                activeBookID: activeBookID,
                bookIDs: Set(document.books.filter { !$0.isArchived }.map(\.id)),
                accounts: snapshots,
                categories: LedgerInstallmentLedger.categorySnapshots(in: document),
                existingPlans: plans,
                entries: LedgerInstallmentLedger.entrySnapshots(in: document),
                now: persistedNow,
                calendar: .current
            )
            guard let account = snapshots.first(where: { $0.id == plan.creditAccountID }) else {
                return "找不到分期计划的信用卡账户。"
            }
            let entrySnapshots = LedgerInstallmentLedger.entrySnapshots(in: document)
            let available = try LedgerInstallmentDomain.availableCreditMinor(
                for: account, plans: plans, entries: entrySnapshots, asOf: nil
            )
            let requiredReservation = try LedgerInstallmentDomain.requiredCreditReservationMinor(for: plan)
            guard available >= requiredReservation else { return "可用额度不足以预留这笔分期本金及按设置占用的利息。" }
            document.installmentPlans = plans + [plan]
            let requiredVersion = LedgerInstallmentLedger.requiredSchemaVersion(for: plan)
            document.schemaVersion = max(document.schemaVersion, requiredVersion)
            if let error = installmentCandidateError(document) { return error }
            if requiredVersion >= 24 && storedDocument.schemaVersion < 24 {
                _ = try persistence.createBackup(label: "before-installment-metadata")
            } else if requiredVersion >= 23 && storedDocument.schemaVersion < 23 {
                _ = try persistence.createBackup(label: "before-installment-lifecycle")
            } else if requiredVersion >= 22 && storedDocument.schemaVersion < 22 {
                _ = try persistence.createBackup(label: "before-installment-debt-modes")
            } else if requiredVersion >= 21 && storedDocument.schemaVersion < 21 {
                _ = try persistence.createBackup(label: "before-installment-start")
            } else if requiredVersion >= 20 && storedDocument.schemaVersion < 20 {
                _ = try persistence.createBackup(label: "before-installment-milles")
            } else if requiredVersion >= 19 && storedDocument.schemaVersion < 19 {
                _ = try persistence.createBackup(label: "before-installment-precision")
            } else if requiredVersion >= 17 && storedDocument.schemaVersion < 17 {
                _ = try persistence.createBackup(label: "before-installment-interest")
            } else if requiredVersion >= 16 && storedDocument.schemaVersion < 16 {
                _ = try persistence.createBackup(label: "before-installment-rules")
            } else if storedDocument.schemaVersion < 13 {
                _ = try persistence.createBackup(label: "before-installment-plans")
            }
            try persistence.save(document)
            storedDocument = document
            books = document.books.sorted { $0.sortOrder < $1.sortOrder }
            return nil
        } catch {
            return "分期计划未保存：\(error.localizedDescription)"
        }
    }

    /// Atomically changes flags, tags, and/or note on a wholly unposted
    /// supported plan. Economic fields and term identities come only from the
    /// captured expectedPlan; callers cannot mix a core edit into this action.
    public func updateUnpostedInstallmentMetadata(
        expectedPlan: LedgerInstallmentPlan,
        expectedBookID: UUID,
        metadata: LedgerInstallmentPlanMetadataDraft,
        now: Date
    ) -> String? {
        guard storageUsable, let activeBookID, activeBookID == expectedBookID else {
            return "账本已切换或本地数据不可用，请重新打开分期计划后再编辑。"
        }
        guard expectedPlan.bookID == expectedBookID,
              now.timeIntervalSinceReferenceDate.isFinite,
              (1900...2100).contains(Calendar.current.component(.year, from: now)) else {
            return "编辑计划或操作时间无效，请重新打开后再试。"
        }

        var document = documentByReplacingActiveBook()
        let plans = document.installmentPlans ?? []
        guard let current = plans.first(where: { $0.id == expectedPlan.id }), current == expectedPlan else {
            return "分期计划已变化，请重新打开后编辑。"
        }
        let requestedTagIDs = metadata.tagIDs
        guard Set(requestedTagIDs).count == requestedTagIDs.count,
              requestedTagIDs.allSatisfy({ id in
                  document.tags.contains {
                      $0.id == id && $0.isAvailable(in: expectedBookID) && $0.isArchived != true
                  }
              }) else {
            return "请选择当前账本中未归档且不重复的标签。"
        }

        let persistedNow = installmentPersistenceDate(now)
        do {
            let updatedPlans = try LedgerInstallmentDomain.updatingUnpostedMetadata(
                expectedPlan: current,
                metadata: metadata,
                plans: plans,
                entries: LedgerInstallmentLedger.entrySnapshots(in: document),
                bookIDs: Set(document.books.filter { !$0.isArchived }.map(\.id)),
                accounts: installmentAccountSnapshots(for: document),
                categories: LedgerInstallmentLedger.categorySnapshots(in: document),
                now: persistedNow,
                calendar: .current
            )
            guard updatedPlans.contains(where: { $0.id == current.id }) else {
                return "元数据更新结果缺少分期计划，已取消保存。"
            }
            document.installmentPlans = updatedPlans
            document.schemaVersion = max(
                document.schemaVersion,
                LedgerInstallmentLedger.requiredSchemaVersion(for: document)
            )
            if let error = installmentCandidateError(document) { return error }

            if document.schemaVersion >= 24 && storedDocument.schemaVersion < 24 {
                _ = try persistence.createBackup(label: "before-installment-metadata")
            } else if document.schemaVersion >= 25 && storedDocument.schemaVersion < 25 {
                _ = try persistence.createBackup(label: "before-installment-metadata")
            }
            try persistence.save(document, allowingLifecycleAction: .updateUnpostedMetadata(
                planID: current.id, expectedPlan: current
            ))
            storedDocument = document
            books = document.books.sorted { $0.sortOrder < $1.sortOrder }
            publishActiveBook(activeBookID)
            return nil
        } catch {
            return "分期属性未保存，原计划保持不变：\(error.localizedDescription)"
        }
    }

    /// Updates only the note on a wholly unposted default plan. The caller must
    /// pass the exact plan snapshot captured when editing began.
    public func updateUnpostedInstallmentNote(
        expectedPlan: LedgerInstallmentPlan,
        expectedBookID: UUID,
        note: String,
        now: Date
    ) -> String? {
        guard storageUsable, let activeBookID, activeBookID == expectedBookID else {
            return "账本已切换或本地数据不可用，请重新打开分期计划后再编辑。"
        }
        guard expectedPlan.bookID == expectedBookID,
              now.timeIntervalSinceReferenceDate.isFinite,
              (1900...2100).contains(Calendar.current.component(.year, from: now)) else {
            return "编辑计划或操作时间无效，请重新打开后再试。"
        }
        var document = documentByReplacingActiveBook()
        let plans = document.installmentPlans ?? []
        guard let current = plans.first(where: { $0.id == expectedPlan.id }), current == expectedPlan else {
            return "分期计划已变化，请重新打开后编辑。"
        }
        let persistedNow = installmentPersistenceDate(now)
        do {
            let updatedPlans = try LedgerInstallmentDomain.updatingUnpostedNote(
                expectedPlan: current,
                newNote: note,
                plans: plans,
                entries: LedgerInstallmentLedger.entrySnapshots(in: document),
                bookIDs: Set(document.books.filter { !$0.isArchived }.map(\.id)),
                accounts: installmentAccountSnapshots(for: document),
                categories: LedgerInstallmentLedger.categorySnapshots(in: document),
                now: persistedNow,
                calendar: .current
            )
            guard updatedPlans.contains(where: { $0.id == current.id }) else {
                return "备注更新结果缺少分期计划，已取消保存。"
            }
            document.installmentPlans = updatedPlans
            document.schemaVersion = max(
                document.schemaVersion,
                LedgerInstallmentLedger.requiredSchemaVersion(for: document)
            )
            if let error = installmentCandidateError(document) { return error }
            if document.schemaVersion >= 24 && storedDocument.schemaVersion < 24 {
                _ = try persistence.createBackup(label: "before-installment-metadata")
            } else if document.schemaVersion >= 25 && storedDocument.schemaVersion < 25 {
                _ = try persistence.createBackup(label: "before-installment-metadata")
            }
            try persistence.save(document, allowingLifecycleAction: .updateUnpostedNote(
                planID: current.id, expectedPlan: current
            ))
            storedDocument = document
            books = document.books.sorted { $0.sortOrder < $1.sortOrder }
            publishActiveBook(activeBookID)
            return nil
        } catch {
            return "备注未保存，原分期计划保持不变：\(error.localizedDescription)"
        }
    }

    /// Changes only the three source-supported settings on a wholly unposted
    /// 2-decimal plan. The ledger candidate is validated and atomically saved
    /// before any published in-memory state changes.
    public func updateUnpostedInstallmentSettings(
        planID: UUID,
        roundingMode: String,
        interestBookingMode: String,
        interestCreditOccupancyMode: String,
        expectedPlan: LedgerInstallmentPlan? = nil
    ) -> String? {
        guard storageUsable, let activeBookID else {
            return "本地账本未能安全读取，当前不能编辑分期设置。"
        }
        var document = documentByReplacingActiveBook()
        let plans = document.installmentPlans ?? []
        guard let oldPlan = plans.first(where: { $0.id == planID }), oldPlan.bookID == activeBookID else {
            return "分期计划不属于当前账本。"
        }
        if let expectedPlan, oldPlan != expectedPlan { return "分期计划已变化，请重新打开后编辑。" }
        guard oldPlan.archivedAt == nil,
              oldPlan.terms.allSatisfy({ $0.closedWithoutPostingAt == nil }) else {
            return "已完成或归档的分期计划不能更改未入账设置。"
        }
        guard LedgerInstallmentDomain.effectivePrecisionDigits(for: oldPlan) == 2 else {
            return "目前仅支持编辑 2 位精度的未入账分期设置。"
        }
        guard (oldPlan.startTerm ?? 1) == 1,
              oldPlan.terms.allSatisfy({ $0.isHistoricalBeforeStart != true }) else {
            return "从第 2 期或更后期开始的计划不能使用当前设置编辑。"
        }
        guard !LedgerInstallmentDomain.hasNonDefaultDebtSettings(oldPlan) else {
            return "本次仅支持创建、入账和删除新的欠款模式；此类计划暂不能编辑设置。"
        }
        guard oldPlan.terms.allSatisfy({
            $0.postedPrincipalEntryID == nil && $0.postedInterestEntryID == nil
        }) else {
            return "计划已有期数入账，不能更改其分配设置。"
        }
        if oldPlan.roundingMode == roundingMode,
           oldPlan.interestBookingMode == interestBookingMode,
           oldPlan.interestCreditOccupancyMode == interestCreditOccupancyMode {
            return nil
        }

        do {
            let accounts = installmentAccountSnapshots(for: document)
            let updatedPlans = try LedgerInstallmentDomain.replacingUnpostedPlanSettings(
                planID: planID,
                roundingMode: roundingMode,
                interestBookingMode: interestBookingMode,
                interestCreditOccupancyMode: interestCreditOccupancyMode,
                plans: plans,
                entries: LedgerInstallmentLedger.entrySnapshots(in: document),
                bookIDs: Set(document.books.filter { !$0.isArchived }.map(\.id)),
                accounts: accounts,
                categories: LedgerInstallmentLedger.categorySnapshots(in: document),
                calendar: .current
            )
            guard let updatedPlan = updatedPlans.first(where: { $0.id == planID }),
                  let account = accounts.first(where: { $0.id == updatedPlan.creditAccountID }) else {
                return "分期设置更新结果缺少计划或信用卡。"
            }
            let otherPlans = plans.filter { $0.id != planID }
            let availableWithoutTarget = try LedgerInstallmentDomain.availableCreditMinor(
                for: account, plans: otherPlans,
                entries: LedgerInstallmentLedger.entrySnapshots(in: document), asOf: nil
            )
            let requiredReservation = try LedgerInstallmentDomain.requiredCreditReservationMinor(for: updatedPlan)
            guard availableWithoutTarget >= requiredReservation else {
                return "可用额度不足以按新设置预留分期本金及利息。"
            }

            document.installmentPlans = updatedPlans
            let requiredVersion = LedgerInstallmentLedger.requiredSchemaVersion(for: updatedPlan)
            document.schemaVersion = max(document.schemaVersion, requiredVersion)
            if let error = installmentCandidateError(document) { return error }
            if requiredVersion >= 19 && storedDocument.schemaVersion < 19 {
                _ = try persistence.createBackup(label: "before-installment-precision")
            } else if requiredVersion >= 17 && storedDocument.schemaVersion < 17 {
                _ = try persistence.createBackup(label: "before-installment-interest")
            } else if requiredVersion >= 16 && storedDocument.schemaVersion < 16 {
                _ = try persistence.createBackup(label: "before-installment-rules")
            }
            try persistence.save(document, allowingUnpostedInstallmentSettingsUpdate: planID)
            storedDocument = document
            books = document.books.sorted { $0.sortOrder < $1.sortOrder }
            publishActiveBook(activeBookID)
            return nil
        } catch {
            return "分期设置未保存，原计划保持不变：\(error.localizedDescription)"
        }
    }

    /// Atomically replaces the source-tested core fields of one unposted plan.
    /// The caller must return the full plan snapshot captured when editing began;
    /// any concurrent change or book switch invalidates the operation.
    public func replaceUnpostedInstallmentPlan(
        expectedPlan: LedgerInstallmentPlan,
        expectedBookID: UUID,
        draft: LedgerInstallmentPlanDraft,
        now: Date
    ) -> String? {
        guard storageUsable, let activeBookID, activeBookID == expectedBookID else {
            return "账本已切换或本地数据不可用，请重新打开分期计划后再编辑。"
        }
        guard expectedPlan.bookID == expectedBookID,
              draft.bookID == expectedBookID,
              draft.id == expectedPlan.id else {
            return "编辑计划或账本信息已变化，请重新打开后再试。"
        }
        guard now.timeIntervalSinceReferenceDate.isFinite,
              draft.firstPlannedAt.timeIntervalSinceReferenceDate.isFinite,
              (1900...2100).contains(Calendar.current.component(.year, from: now)),
              (1900...2100).contains(Calendar.current.component(.year, from: draft.firstPlannedAt)) else {
            return "编辑时间或首期日期无效，计划未保存。"
        }

        var document = documentByReplacingActiveBook()
        let plans = document.installmentPlans ?? []
        guard let oldPlan = plans.first(where: { $0.id == expectedPlan.id }),
              oldPlan == expectedPlan,
              oldPlan.bookID == activeBookID else {
            return "分期计划已变化，请重新打开后编辑。"
        }
        guard LedgerInstallmentDomain.canReplaceUnpostedCore(oldPlan) else {
            return "仅支持编辑 2 位精度、无实际入账且未完结或归档的默认分期计划。"
        }

        var normalizedDraft = draft
        normalizedDraft.firstPlannedAt = installmentPersistenceDate(draft.firstPlannedAt)
        let persistedNow = installmentPersistenceDate(now)
        do {
            let priorEntries = LedgerInstallmentLedger.entrySnapshots(in: document)
            let accounts = installmentAccountSnapshots(for: document)
            let updatedPlans = try LedgerInstallmentDomain.replacingUnpostedPlanCore(
                expectedPlan: oldPlan,
                draft: normalizedDraft,
                plans: plans,
                entries: priorEntries,
                bookIDs: Set(document.books.filter { !$0.isArchived }.map(\.id)),
                accounts: accounts,
                categories: LedgerInstallmentLedger.categorySnapshots(in: document),
                now: persistedNow,
                calendar: .current
            )
            guard updatedPlans.count == plans.count,
                  let updatedPlan = updatedPlans.first(where: { $0.id == oldPlan.id }),
                  LedgerInstallmentLedger.entrySnapshots(in: document) == priorEntries,
                  plans.filter({ $0.id != oldPlan.id }) == updatedPlans.filter({ $0.id != oldPlan.id }) else {
                return "编辑结果改动了其他计划或账单，已取消保存。"
            }
            if updatedPlan == oldPlan { return nil }

            guard let account = accounts.first(where: { $0.id == updatedPlan.creditAccountID }) else {
                return "新选择的信用卡不存在，计划未保存。"
            }
            let otherPlans = plans.filter { $0.id != oldPlan.id }
            let availableWithoutTarget = try LedgerInstallmentDomain.availableCreditMinor(
                for: account,
                plans: otherPlans,
                entries: priorEntries,
                asOf: nil
            )
            let requiredReservation = try LedgerInstallmentDomain.requiredCreditReservationMinor(for: updatedPlan)
            guard availableWithoutTarget >= requiredReservation else {
                return "新信用卡的可用额度不足，原计划保持不变。"
            }

            document.installmentPlans = updatedPlans
            let requiredVersion = LedgerInstallmentLedger.requiredSchemaVersion(for: updatedPlan)
            document.schemaVersion = max(document.schemaVersion, requiredVersion)
            if let error = installmentCandidateError(document) { return error }
            if requiredVersion >= 23 && storedDocument.schemaVersion < 23 {
                _ = try persistence.createBackup(label: "before-installment-lifecycle")
            } else if requiredVersion >= 22 && storedDocument.schemaVersion < 22 {
                _ = try persistence.createBackup(label: "before-installment-debt-modes")
            } else if requiredVersion >= 21 && storedDocument.schemaVersion < 21 {
                _ = try persistence.createBackup(label: "before-installment-start")
            } else if requiredVersion >= 20 && storedDocument.schemaVersion < 20 {
                _ = try persistence.createBackup(label: "before-installment-milles")
            } else if requiredVersion >= 19 && storedDocument.schemaVersion < 19 {
                _ = try persistence.createBackup(label: "before-installment-precision")
            } else if requiredVersion >= 17 && storedDocument.schemaVersion < 17 {
                _ = try persistence.createBackup(label: "before-installment-interest")
            } else if requiredVersion >= 16 && storedDocument.schemaVersion < 16 {
                _ = try persistence.createBackup(label: "before-installment-rules")
            }
            try persistence.save(
                document,
                allowingLifecycleAction: .replaceUnpostedCore(planID: oldPlan.id, expectedPlan: oldPlan)
            )
            storedDocument = document
            books = document.books.sorted { $0.sortOrder < $1.sortOrder }
            publishActiveBook(activeBookID)
            return nil
        } catch {
            return "分期计划未保存，原计划和流水均已保留：\(error.localizedDescription)"
        }
    }

    /// Directly closes the still-pending tail of a plan without creating
    /// ledger entries. The caller supplies the book and the exact pending
    /// term IDs captured by the confirmation UI to reject stale actions.
    public func closePendingInstallmentTerms(
        planID: UUID,
        bookID: UUID,
        capturedTermIDs: [UUID],
        now: Date
    ) -> String? {
        guard storageUsable, let activeBookID, activeBookID == bookID else {
            return "账本已切换或本地数据不可用，不能完结此分期计划。"
        }
        guard now.timeIntervalSinceReferenceDate.isFinite,
              (1900...2100).contains(Calendar.current.component(.year, from: now)) else {
            return "请选择有效的计划完结时间。"
        }
        let persistedNow = installmentPersistenceDate(now)
        var document = documentByReplacingActiveBook()
        let plans = document.installmentPlans ?? []
        guard let plan = plans.first(where: { $0.id == planID && $0.bookID == bookID }),
              plan.archivedAt == nil else {
            return "找不到当前账本中的活动分期计划。"
        }
        do {
            let priorEntrySnapshots = LedgerInstallmentLedger.entrySnapshots(in: document)
            let result = try LedgerInstallmentDomain.closePendingTerms(
                planID: planID,
                capturedTermIDs: capturedTermIDs,
                plans: plans,
                entries: priorEntrySnapshots,
                bookIDs: Set(document.books.filter { !$0.isArchived }.map(\.id)),
                accounts: installmentAccountSnapshots(for: document),
                categories: LedgerInstallmentLedger.categorySnapshots(in: document),
                now: persistedNow,
                calendar: .current
            )
            guard result.entries == priorEntrySnapshots,
                  let updatedPlan = result.plans.first(where: { $0.id == planID }) else {
                return "完结结果改动了流水或缺少计划，已取消保存。"
            }
            document.installmentPlans = result.plans
            document.schemaVersion = max(document.schemaVersion,
                                         LedgerInstallmentLedger.requiredSchemaVersion(for: updatedPlan))
            if let error = installmentCandidateError(document) { return error }
            if document.schemaVersion >= 23 && storedDocument.schemaVersion < 23 {
                _ = try persistence.createBackup(label: "before-installment-lifecycle")
            }
            try persistence.save(document, allowingLifecycleAction: .close(planID: planID))
            storedDocument = document
            books = document.books.sorted { $0.sortOrder < $1.sortOrder }
            publishActiveBook(activeBookID)
            return nil
        } catch {
            return "完结分期计划失败，原计划和流水均已保留：\(error.localizedDescription)"
        }
    }

    /// Archives or restores a completed plan. Restoration clears only the
    /// archive timestamp and never changes the plan's execution status.
    public func setInstallmentPlanArchived(
        planID: UUID,
        bookID: UUID,
        archived: Bool,
        now: Date
    ) -> String? {
        guard storageUsable, let activeBookID, activeBookID == bookID else {
            return "账本已切换或本地数据不可用，不能修改分期归档状态。"
        }
        guard now.timeIntervalSinceReferenceDate.isFinite,
              (1900...2100).contains(Calendar.current.component(.year, from: now)) else {
            return "请选择有效的归档操作时间。"
        }
        let persistedNow = installmentPersistenceDate(now)
        var document = documentByReplacingActiveBook()
        let plans = document.installmentPlans ?? []
        guard let plan = plans.first(where: { $0.id == planID && $0.bookID == bookID }) else {
            return "找不到当前账本中的分期计划。"
        }
        guard archived ? plan.archivedAt == nil : plan.archivedAt != nil else {
            return archived ? "此分期计划已经归档。" : "此分期计划当前未归档。"
        }
        do {
            let priorEntrySnapshots = LedgerInstallmentLedger.entrySnapshots(in: document)
            let result: LedgerInstallmentPlanLifecycleResult
            let action: LedgerInstallmentPlanLifecycleAction
            if archived {
                result = try LedgerInstallmentDomain.archivePlan(
                    planID: planID, plans: plans, entries: priorEntrySnapshots,
                    bookIDs: Set(document.books.map(\.id)),
                    accounts: installmentAccountSnapshots(for: document),
                    categories: LedgerInstallmentLedger.categorySnapshots(in: document),
                    now: persistedNow, calendar: .current
                )
                action = .archive(planID: planID)
            } else {
                result = try LedgerInstallmentDomain.unarchivePlan(
                    planID: planID, plans: plans, entries: priorEntrySnapshots,
                    bookIDs: Set(document.books.map(\.id)),
                    accounts: installmentAccountSnapshots(for: document),
                    categories: LedgerInstallmentLedger.categorySnapshots(in: document),
                    calendar: .current
                )
                action = .unarchive(planID: planID)
            }
            guard result.entries == priorEntrySnapshots,
                  let updatedPlan = result.plans.first(where: { $0.id == planID }) else {
                return "归档操作改动了流水或缺少计划，已取消保存。"
            }
            document.installmentPlans = result.plans
            document.schemaVersion = max(document.schemaVersion,
                                         LedgerInstallmentLedger.requiredSchemaVersion(for: updatedPlan))
            if let error = installmentCandidateError(document) { return error }
            if document.schemaVersion >= 23 && storedDocument.schemaVersion < 23 {
                _ = try persistence.createBackup(label: "before-installment-lifecycle")
            }
            try persistence.save(document, allowingLifecycleAction: action)
            storedDocument = document
            books = document.books.sorted { $0.sortOrder < $1.sortOrder }
            publishActiveBook(activeBookID)
            return nil
        } catch {
            return "修改分期归档状态失败：\(error.localizedDescription)"
        }
    }

    /// Removes an archived plan while preserving its actual posted bills as
    /// ordinary entries with read-only, non-owning installment context.
    public func deleteArchivedInstallmentPlanKeepingBills(planID: UUID, bookID: UUID) -> String? {
        guard storageUsable, let activeBookID, activeBookID == bookID else {
            return "账本已切换或本地数据不可用，不能删除此归档计划。"
        }
        var document = documentByReplacingActiveBook()
        let plans = document.installmentPlans ?? []
        guard let plan = plans.first(where: { $0.id == planID && $0.bookID == bookID }),
              plan.archivedAt != nil else {
            return "只可在当前账本的归档列表中执行此操作。"
        }
        do {
            let result = try LedgerInstallmentDomain.deleteArchivedPlanKeepingBills(
                planID: planID, plans: plans,
                entries: LedgerInstallmentLedger.entrySnapshots(in: document),
                bookIDs: Set(document.books.map(\.id)),
                accounts: installmentAccountSnapshots(for: document),
                categories: LedgerInstallmentLedger.categorySnapshots(in: document),
                calendar: .current
            )
            let returnedEntries = Dictionary(uniqueKeysWithValues: result.entries.map { ($0.id, $0) })
            let expectedOwnerIDs = Set(plan.terms.flatMap {
                [$0.postedPrincipalEntryID, $0.postedInterestEntryID].compactMap { $0 }
            })
            guard result.detachedEntryIDs == expectedOwnerIDs,
                  result.detachedEntryIDs.allSatisfy({ returnedEntries[$0] != nil }),
                  !result.plans.contains(where: { $0.id == planID }) else {
                return "保留账单的删除结果与目标计划不一致，已取消保存。"
            }
            for index in document.entries.indices where result.detachedEntryIDs.contains(document.entries[index].id) {
                guard let snapshot = returnedEntries[document.entries[index].id] else {
                    return "找不到待解除关联的账单，已取消保存。"
                }
                document.entries[index].installmentPlanID = snapshot.installmentPlanID
                document.entries[index].installmentTermID = snapshot.installmentTermID
                document.entries[index].installmentComponent = snapshot.installmentComponent
                document.entries[index].retainedInstallmentContext = snapshot.retainedInstallmentContext
            }
            document.installmentPlans = result.plans
            if let error = installmentCandidateError(document) { return error }
            try persistence.save(document, allowingLifecycleAction: .deleteKeepingBills(planID: planID))
            storedDocument = document
            books = document.books.sorted { $0.sortOrder < $1.sortOrder }
            publishActiveBook(activeBookID)
            return nil
        } catch {
            return "保留账单并删除计划失败：\(error.localizedDescription)"
        }
    }

    public func postInstallmentTerms(planID: UUID, capturedTermIDs: [UUID], now: Date) -> String? {
        guard storageUsable, let activeBookID else { return "本地账本未能安全读取，当前不能入账分期。" }
        guard now.timeIntervalSinceReferenceDate.isFinite,
              (1900...2100).contains(Calendar.current.component(.year, from: now)) else {
            return "请选择有效的分期入账时间。"
        }
        let persistedNow = installmentPersistenceDate(now)
        var document = documentByReplacingActiveBook()
        let plans = document.installmentPlans ?? []
        guard let plan = plans.first(where: { $0.id == planID }), plan.bookID == activeBookID else {
            return "分期计划不属于当前账本。"
        }
        do {
            let result = try LedgerInstallmentDomain.postTerms(
                planID: planID,
                capturedTermIDs: capturedTermIDs,
                plans: plans,
                entries: LedgerInstallmentLedger.entrySnapshots(in: document),
                bookIDs: Set(document.books.filter { !$0.isArchived }.map(\.id)),
                accounts: installmentAccountSnapshots(for: document),
                categories: LedgerInstallmentLedger.categorySnapshots(in: document),
                now: persistedNow,
                calendar: .current
            )
            if result.wasIdempotentNoOp { return "所选期数已入账，账单未重复生成。" }
            guard let updatedPlan = result.plans.first(where: { $0.id == planID }) else {
                return "分期计划入账结果不完整。"
            }
            let category = document.categories.first(where: { $0.id == updatedPlan.categoryID && $0.bookID == activeBookID })
            for snapshot in result.newEntries {
                let isInterest = snapshot.installmentComponent == .interest
                let isReimbursable = !isInterest && (updatedPlan.isReimbursable == true)
                var entry = LedgerEntry(
                    id: snapshot.id,
                    date: persistedNow,
                    kind: .expense,
                    amountMinor: snapshot.amountMinor,
                    accountID: updatedPlan.creditAccountID,
                    category: isInterest ? "分期利息" : (category?.name ?? ""),
                    note: updatedPlan.note,
                    bookID: updatedPlan.bookID,
                    categoryID: isInterest ? nil : updatedPlan.categoryID,
                    tagIDs: isInterest ? [] : (updatedPlan.tagIDs ?? []),
                    currencyCode: "CNY",
                    excludeFromIncomeExpense: updatedPlan.excludeFromIncomeExpense == true,
                    excludeFromBudget: updatedPlan.excludeFromBudget == true,
                    isReimbursable: isReimbursable,
                    reimbursementStatus: isReimbursable ? .pending : .none,
                    reimbursementAmountMinor: 0,
                    createdAt: persistedNow,
                    updatedAt: persistedNow
                )
                entry.installmentPlanID = updatedPlan.id
                entry.installmentTermID = snapshot.installmentTermID
                entry.installmentComponent = snapshot.installmentComponent
                document.entries.append(entry)
            }
            document.installmentPlans = result.plans
            document.schemaVersion = max(document.schemaVersion, 13)
            if let error = installmentCandidateError(document) { return error }
            try persistence.save(document)
            storedDocument = document
            books = document.books.sorted { $0.sortOrder < $1.sortOrder }
            publishActiveBook(activeBookID)
            return nil
        } catch {
            return "分期入账失败，计划和流水均未保存：\(error.localizedDescription)"
        }
    }

    public func deleteInstallmentPlan(_ id: UUID) -> String? {
        guard storageUsable, let activeBookID else { return "本地账本未能安全读取，当前不能删除分期计划。" }
        var document = documentByReplacingActiveBook()
        let plans = document.installmentPlans ?? []
        guard let plan = plans.first(where: { $0.id == id }), plan.bookID == activeBookID else {
            return "分期计划不属于当前账本。"
        }
        do {
            let result = try LedgerInstallmentDomain.deletePlan(
                planID: id,
                plans: plans,
                entries: LedgerInstallmentLedger.entrySnapshots(in: document),
                bookIDs: Set(document.books.map(\.id)),
                accounts: installmentAccountSnapshots(for: document),
                categories: LedgerInstallmentLedger.categorySnapshots(in: document),
                calendar: .current
            )
            let deletedIDs = result.deletedEntryIDs
            document.entries.removeAll { deletedIDs.contains($0.id) }
            document.installmentPlans = result.plans
            if let error = installmentCandidateError(document) { return error }
            try persistence.save(document, allowingInstallmentPlanRemoval: true)
            storedDocument = document
            books = document.books.sorted { $0.sortOrder < $1.sortOrder }
            publishActiveBook(activeBookID)
            return nil
        } catch {
            return "删除分期计划失败，原计划和流水均已保留：\(error.localizedDescription)"
        }
    }

    public func createRecurringPlan(_ draft: LedgerRecurringPlanDraft, now: Date = Date(), originatingBookID: UUID? = nil) -> String? {
        guard storageUsable, let activeBookID else { return "本地账本未能安全读取，当前不能创建周期计划。" }
        guard (originatingBookID ?? draft.bookID) == activeBookID else { return "当前账本已变化，请重新打开周期表单。" }
        // Keep unrelated records in their persisted order and retain their original values.
        var document = storedDocument
        let plans = document.recurringPlans ?? []
        if let error = recurringTagSelectionError(draft.tagIDs, in: document, bookID: draft.bookID) {
            return error
        }
        do {
            let plan = try LedgerRecurringDomain.makePlan(
                from: draft,
                context: LedgerRecurringLedger.context(in: document, activeBookID: draft.bookID),
                existingPlans: plans,
                now: now
            )
            document.recurringPlans = plans + [plan]
            let backupLabel = prepareRecurringSchema(in: &document)
            if let error = recurringCandidateError(document) { return error }
            try persistence.save(document, recurringAction: .create(plan.id), backupLabel: backupLabel)
            storedDocument = document
            books = document.books.sorted { $0.sortOrder < $1.sortOrder }
            publishRecurringPlans()
            return nil
        } catch {
            return "周期计划未保存：\(error.localizedDescription)"
        }
    }

    public func updateRecurringPlan(_ draft: LedgerRecurringPlanDraft, now: Date = Date(), originatingBookID: UUID? = nil) -> String? {
        guard storageUsable, let activeBookID else { return "本地账本未能安全读取，当前不能修改周期计划。" }
        guard (originatingBookID ?? draft.bookID) == activeBookID else { return "当前账本已变化，请重新打开周期表单。" }
        var document = storedDocument
        let plans = document.recurringPlans ?? []
        guard let current = plans.first(where: { $0.id == draft.id && $0.bookID == activeBookID }) else {
            return "周期计划不属于当前账本。"
        }
        if let error = recurringTagSelectionError(
            draft.tagIDs,
            preservingArchivedIDs: current.bookID == draft.bookID ? Set(current.tagIDs ?? []) : [],
            in: document,
            bookID: draft.bookID
        ) {
            return error
        }
        do {
            let updated = try LedgerRecurringDomain.replaceUnexecutedPlan(
                planID: current.id,
                draft: draft,
                plans: plans,
                context: LedgerRecurringLedger.context(in: document, activeBookID: activeBookID),
                now: now,
                destinationBookID: draft.bookID
            )
            document.recurringPlans = updated
            guard updated.contains(where: { $0.id == current.id }) else {
                return "周期修改结果不完整，原计划已保留。"
            }
            let backupLabel = prepareRecurringSchema(in: &document)
            if let error = recurringCandidateError(document) { return error }
            try persistence.save(document, recurringAction: .update(current.id, destinationBookID: draft.bookID), backupLabel: backupLabel)
            storedDocument = document
            books = document.books.sorted { $0.sortOrder < $1.sortOrder }
            publishRecurringPlans()
            return nil
        } catch {
            return "周期计划未修改：\(error.localizedDescription)"
        }
    }

    public func setRecurringPlanPaused(_ id: UUID, paused: Bool, now: Date = Date()) -> String? {
        guard storageUsable, let activeBookID else { return "本地账本未能安全读取，当前不能更改周期状态。" }
        var document = storedDocument
        let plans = document.recurringPlans ?? []
        guard let current = plans.first(where: { $0.id == id && $0.bookID == activeBookID }) else {
            return "周期计划不属于当前账本。"
        }
        do {
            let context = LedgerRecurringLedger.context(in: document, activeBookID: activeBookID)
            let updated = try paused
                ? LedgerRecurringDomain.pause(planID: id, plans: plans, context: context, now: now)
                : LedgerRecurringDomain.resume(planID: id, plans: plans, context: context, now: now)
            document.recurringPlans = updated
            document.schemaVersion = max(document.schemaVersion, 14)
            if let error = recurringCandidateError(document) { return error }
            try persistence.save(document, recurringAction: .pause(current.id))
            storedDocument = document
            books = document.books.sorted { $0.sortOrder < $1.sortOrder }
            publishRecurringPlans()
            return nil
        } catch {
            return paused
                ? "暂停周期计划失败，计划未改变：\(error.localizedDescription)"
                : "继续周期计划失败，计划未改变：\(error.localizedDescription)"
        }
    }

    public func recurringExecutionRate(_ foreign: LedgerRecurringForeignAmount, bookID: UUID) -> String {
        let current = cachedCurrencyRate(foreign.currencyCode, in: bookID)
        return LedgerCurrency.isValidCustomRate(current, for: foreign.currencyCode) ? current : foreign.exchangeRate
    }

    public func postRecurringOccurrence(planID: UUID, capturedOccurrenceID: UUID, now: Date,
                                 confirmedRate: String? = nil) -> String? {
        guard storageUsable, let activeBookID else { return "本地账本未能安全读取，当前不能执行周期账单。" }
        var document = storedDocument
        let plans = document.recurringPlans ?? []
        guard let plan = plans.first(where: { $0.id == planID && $0.bookID == activeBookID }) else {
            return "周期计划不属于当前账本。"
        }
        let rate = plan.foreignAmount.map { recurringExecutionRate($0, bookID: activeBookID) }
        if let confirmedRate, confirmedRate != rate {
            return "周期执行汇率已变化，请重新核对后确认入账。"
        }
        do {
            let result = try LedgerRecurringDomain.postNext(
                planID: planID,
                capturedOccurrenceID: capturedOccurrenceID,
                plans: plans,
                context: LedgerRecurringLedger.context(in: document, activeBookID: activeBookID),
                now: now,
                executionExchangeRate: rate
            )
            if result.wasIdempotentNoOp {
                return "该周期已执行这笔账单，没有重复记账。"
            }
            guard let occurrence = result.occurrence,
                  let updatedPlan = result.plans.first(where: { $0.id == planID }) else {
                return "周期账单生成结果不完整，未保存。"
            }
            let foreign = updatedPlan.foreignAmount?.usingRate(occurrence.executionExchangeRate)
            guard let posting = updatedPlan.postingAmounts(at: occurrence.executionExchangeRate) else {
                return "周期本金、手续费或优惠折算后超出可保存范围。"
            }
            let transfer = updatedPlan.transfer
            let fee = transfer?.feeMinor ?? 0
            let discount = transfer?.discountMinor ?? 0
            let categoryName: String
            if transfer != nil {
                categoryName = EntryKind.transfer.defaultCategory
            } else if let category = document.categories.first(where: {
                $0.id == updatedPlan.categoryID && $0.bookID == activeBookID && !$0.isArchived
            }) {
                categoryName = category.name
            } else {
                return "周期账单生成结果不完整，未保存。"
            }
            var entry = LedgerEntry(
                id: occurrence.entryID,
                date: occurrence.postedAt,
                kind: updatedPlan.kind.ledgerEntryKind,
                amountMinor: posting.principal,
                accountID: updatedPlan.accountID,
                fromAccountID: transfer?.fromAccountID,
                toAccountID: transfer?.toAccountID,
                feeMinor: posting.fee,
                feeAccountID: transfer?.feeAccountID,
                category: categoryName,
                note: updatedPlan.note,
                bookID: updatedPlan.bookID,
                categoryID: updatedPlan.categoryID,
                currencyCode: foreign?.currencyCode ?? LedgerRecurringDomain.supportedCurrencyCode,
                exchangeRate: foreign?.exchangeRate,
                originalAmountMinor: foreign?.originalMinor,
                discountMinor: posting.discount,
                discountAccountID: transfer?.discountAccountID,
                createdAt: occurrence.postedAt,
                updatedAt: occurrence.postedAt
            )
            if updatedPlan.foreignAmount != nil {
                entry.originalFeeMinor = fee > 0 ? fee : nil
                entry.originalDiscountMinor = discount > 0 ? discount : nil
            }
            entry.isReimbursable = updatedPlan.isReimbursable == true
            entry.reimbursementStatus = entry.isReimbursable ? .pending : .none
            entry.reimbursementAmountMinor = 0
            entry.excludeFromIncomeExpense = updatedPlan.excludeFromIncomeExpense == true
            entry.excludeFromBudget = updatedPlan.excludeFromBudget == true
            entry.tagIDs = updatedPlan.tagIDs ?? []
            entry.recurringPlanID = updatedPlan.id
            entry.recurringOccurrenceID = occurrence.id
            document.entries.append(entry)
            document.recurringPlans = result.plans
            document.schemaVersion = max(document.schemaVersion, 14)
            if let error = recurringCandidateError(document) { return error }
            try persistence.save(document, recurringAction: .post(planID: planID, occurrenceID: occurrence.id))
            storedDocument = document
            books = document.books.sorted { $0.sortOrder < $1.sortOrder }
            publishActiveBook(activeBookID)
            publishRecurringPlans()
            return nil
        } catch {
            return "周期账单未生成，计划和流水均未保存：\(error.localizedDescription)"
        }
    }

    private var recurringLedgerPath: String { fileURL.resolvingSymlinksInPath().standardizedFileURL.path }

    public func setAutomaticRecurringExecution(_ enabled: Bool, bookID: UUID) -> String? {
        guard storageUsable, activeBookID == bookID, activeBook?.isArchived == false else {
            return "当前账本不可用，周期执行设置未保存。"
        }
        var books = automaticallyExecutingRecurringBooks.intersection(Set(self.books.map(\.id)))
        if enabled { books.insert(bookID) } else { books.remove(bookID) }
        let key = LedgerLocalPreferenceSnapshot.automaticRecurringExecutionKey
        let saved: Bool
        if books.isEmpty {
            saved = preferences.removeObject(forKey: key)
        } else {
            let execution = LedgerLocalPreferenceSnapshot.AutomaticRecurringExecution(
                ledgerPath: recurringLedgerPath, bookIDs: books.sorted { $0.uuidString < $1.uuidString })
            guard let data = try? JSONEncoder().encode(execution) else { return "周期执行设置格式无效。" }
            saved = preferences.set(data, forKey: key)
        }
        guard saved else {
            if !enabled {
                automaticallyExecutingRecurringBooks.remove(bookID)
                return "本次启动已停用，但设置未能保存。请重试，避免重开后恢复自动执行。"
            }
            return "周期执行设置未保存，请重试。"
        }
        automaticallyExecutingRecurringBooks = books
        recurringExecutionMessage = nil
        return nil
    }

    @discardableResult
    public func runDueRecurringPlans(now: Date) -> Int {
        guard storageUsable, preferences.lastErrorMessage == nil, let bookID = activeBookID,
              automaticallyExecutingRecurringBooks.contains(bookID), activeBook?.isArchived == false else { return 0 }
        var count = 0
        for plan in currentRecurringPlans where LedgerRecurringDomain.isDueForAutomaticExecution(plan, now: now) {
            guard let occurrenceID = plan.pendingOccurrenceID else { continue }
            if let error = postRecurringOccurrence(planID: plan.id, capturedOccurrenceID: occurrenceID, now: now) {
                recurringExecutionMessage = error
                return count
            }
            count += 1
        }
        if recurringExecutionMessage != nil { recurringExecutionMessage = nil }
        return count
    }

    public func deleteRecurringPlan(_ id: UUID) -> String? {
        guard storageUsable, let activeBookID else { return "本地账本未能安全读取，当前不能删除周期计划。" }
        var document = storedDocument
        let plans = document.recurringPlans ?? []
        guard let plan = plans.first(where: { $0.id == id && $0.bookID == activeBookID }) else {
            return "周期计划不属于当前账本。"
        }
        let ownedEntryIDs = Set(plan.occurrences.map(\.entryID))
        let ownedIndices = document.entries.indices.filter { index in
            let entry = document.entries[index]
            return entry.bookID == plan.bookID && entry.recurringPlanID == id && ownedEntryIDs.contains(entry.id)
        }
        guard ownedIndices.count == ownedEntryIDs.count,
              Set(ownedIndices.map { document.entries[$0].id }) == ownedEntryIDs else {
            return "周期生成流水关联不完整，已停止删除。"
        }
        document.recurringPlans = plans.filter { $0.id != id }
        for index in ownedIndices {
            document.entries[index].recurringPlanID = nil
            document.entries[index].recurringOccurrenceID = nil
        }
        document.schemaVersion = max(document.schemaVersion, 14)
        if let error = recurringCandidateError(document) { return error }
        do {
            try persistence.save(document, recurringAction: .delete(id))
            storedDocument = document
            books = document.books.sorted { $0.sortOrder < $1.sortOrder }
            publishActiveBook(activeBookID)
            publishRecurringPlans()
            return nil
        } catch {
            return "周期计划删除失败，计划和历史流水均已保留：\(error.localizedDescription)"
        }
    }

    private func normalizedTemplateName(_ rawName: String) -> String? {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        return !name.isEmpty && name.count <= 60 ? name : nil
    }

    private func availableCategory(_ id: UUID, kind: EntryKind, bookID: UUID, in candidates: [LedgerCategory]) -> LedgerCategory? {
        guard let category = candidates.first(where: {
            $0.id == id && $0.bookID == bookID && $0.kind == kind && $0.isOrdinaryEntryCategory && !$0.isArchived
        }) else { return nil }
        if let parentID = category.parentID {
            guard candidates.contains(where: { $0.id == parentID && $0.bookID == bookID && $0.kind == kind && !$0.isArchived }) else { return nil }
        }
        return category
    }

    private func templateCategory(for entry: LedgerEntry, in bookID: UUID) -> LedgerCategory? {
        entry.categoryID.flatMap { availableCategory($0, kind: entry.kind, bookID: bookID, in: categories) }
    }

    // Templates are snapshots for ordinary CNY records. Reject legacy snapshots
    // whose account, category, tag, or linked-record meaning cannot be restored.
    public func templateSnapshotIsRestorable(_ entry: LedgerEntry, in bookID: UUID, requireVisibleAccounts: Bool) -> Bool {
        guard entry.bookID == bookID, !entry.isRecurringOwned,
              entry.installmentPlanID == nil, entry.installmentTermID == nil, entry.installmentComponent == nil,
              entry.retainedInstallmentContext == nil,
              [.expense, .income, .transfer].contains(entry.kind),
              entry.currencyCode == "CNY",
              entry.exchangeRate == nil || entry.exchangeRate.flatMap({ Decimal(string: $0) }) == Decimal(1),
              entry.originalAmountMinor == nil, entry.originalFeeMinor == nil, entry.originalDiscountMinor == nil,
              entry.foreignTransfer == nil, entry.sourceExpenseID == nil, entry.relatedLoanAccountID == nil,
              entry.reimbursementBatchID == nil, entry.reimbursementAllocations == nil,
              entry.reimbursementSettled == nil, entry.reimbursementAdjustmentReceiptID == nil,
              entry.refundIncomeExcluded == nil, !entry.isReimbursementAdjustment,
              entry.claimSourceIDs.isEmpty, entry.reimbursementAmountMinor == 0,
              entry.isReimbursable ? entry.reimbursementStatus == .pending : entry.reimbursementStatus == .none,
              entry.attachmentPaths.isEmpty, entry.location == nil,
              Set(entry.tagIDs).count == entry.tagIDs.count,
              entry.tagIDs.allSatisfy({ id in tags.contains { $0.id == id && $0.isAvailable(in: bookID) && $0.isArchived != true } }) else { return false }

        if entry.kind == .expense || entry.kind == .income {
            guard templateCategory(for: entry, in: bookID) != nil else { return false }
        } else if entry.categoryID != nil {
            guard templateCategory(for: entry, in: bookID) != nil else { return false }
        }

        let currentSelectable = Set(selectableAccounts().map(\.id))
        func accountIsUsable(_ id: UUID?, mayKeepExisting: Bool = false) -> Bool {
            guard let id else { return true }
            guard let account = accounts.first(where: { $0.id == id }),
                  account.bookID == bookID || account.sharedAcrossBooks == true,
                  account.currencyCode == "CNY", !account.isArchived else { return false }
            return !requireVisibleAccounts || currentSelectable.contains(id) || mayKeepExisting
        }

        switch entry.kind {
        case .expense, .income:
            guard entry.fromAccountID == nil, entry.toAccountID == nil,
                  entry.feeMinor == 0, entry.feeAccountID == nil,
                  (entry.kind == .expense || entry.discountMinor == 0),
                  entry.splitLines.isEmpty ? accountIsUsable(entry.accountID) : entry.accountID == entry.splitLines.first?.accountID else { return false }
        case .transfer:
            guard entry.accountID == nil, entry.splitLines.isEmpty, !entry.isReimbursable,
                  entry.fromAccountID != nil || entry.toAccountID != nil,
                  accountIsUsable(entry.fromAccountID), accountIsUsable(entry.toAccountID) else { return false }
        default:
            return false
        }
        guard accountIsUsable(entry.feeAccountID), accountIsUsable(entry.discountAccountID) else { return false }
        if entry.feeMinor > 0 && entry.kind != .transfer { return false }
        if entry.feeMinor > 0 && entry.feeAccountID == nil { return false }
        if entry.feeMinor == 0 && entry.feeAccountID != nil { return false }
        if entry.discountMinor > 0 && ![.expense, .transfer].contains(entry.kind) { return false }
        if entry.discountMinor > 0 && entry.discountAccountID == nil { return false }
        if entry.discountMinor == 0 && entry.discountAccountID != nil { return false }
        if entry.discountMinor > entry.amountMinor || entry.feeMinor < 0 || entry.discountMinor < 0 || entry.amountMinor < 0 { return false }
        if entry.kind != .expense && !entry.splitLines.isEmpty { return false }
        if !entry.splitLines.isEmpty {
            guard entry.splitLines.count >= 2,
                  Set(entry.splitLines.map(\.id)).count == entry.splitLines.count,
                  Set(entry.splitLines.compactMap(\.accountID)).count >= 2,
                  entry.splitLines.allSatisfy({ line in
                      accountIsUsable(line.accountID) && line.category == entry.category && line.categoryID == entry.categoryID && line.amountMinor > 0
                  }) else { return false }
            let sum = entry.splitLines.reduce(Int64(0)) { $0 &+ $1.amountMinor }
            guard sum == entry.amountMinor else { return false }
        }
        return true
    }

    private func readRecordTemplates() throws -> [LedgerRecordTemplate] {
        try LedgerBackupTemplateCodec.loadIfPresent(from: templateURL)
    }

    private func verifyRecordTemplateSnapshot() throws {
        // Both collections use the same on-disk date precision for comparison.
        guard try LedgerBackupTemplateCodec.encodeWithoutLimit(readRecordTemplates()) ==
                LedgerBackupTemplateCodec.encodeWithoutLimit(savedRecordTemplates) else {
            throw LedgerPersistence.PersistenceError.changedCompanionFile("模板")
        }
    }

    private func persistRecordTemplates(_ updated: [LedgerRecordTemplate]) -> String? {
        guard storageUsable && templateStorageUsable else { return templateMessage ?? "当前无法保存模板。" }
        do {
            let bytes = try LedgerBackupTemplateCodec.encodeWithoutLimit(updated)
            guard bytes.count <= LedgerBackupTemplateCodec.maximumBytes else {
                return "模板内容过多，请减少备注内容或整理模板后再保存。"
            }
            try persistence.withCurrentSnapshot(exclusive: true) {
                try verifyRecordTemplateSnapshot()
                try bytes.write(to: templateURL, options: .atomic)
            }
            savedRecordTemplates = updated
            templateMessage = nil
            return nil
        } catch { return "保存模板失败：\(error.localizedDescription)" }
    }

    public func saveRecordTemplate(entryID: UUID, name rawName: String) -> String? {
        guard storageUsable && templateStorageUsable else { return templateMessage ?? "当前无法保存模板。" }
        guard let name = normalizedTemplateName(rawName) else { return rawName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "请输入模板名称。" : "模板名称不能超过60个字。" }
        guard let bookID = activeBookID, let source = entries.first(where: { $0.id == entryID && $0.bookID == bookID }) else { return "找不到当前账本的原始账单。" }
        guard source.isReimbursable == false || source.reimbursementAmountMinor == 0,
              !(source.kind == .expense && entries.contains(where: { $0.sourceExpenseID == source.id || $0.claimSourceIDs.contains(source.id) })) else { return "此账单含模板暂不支持的关联信息。" }
        var snapshot = source
        // Receipt images and location are intentionally not carried into a new
        // template; all financial and identity references must remain restorable.
        snapshot.attachmentPaths = []; snapshot.location = nil
        snapshot.priceSearchRepresentation = nil
        snapshot.reimbursementAmountMinor = 0
        snapshot.reimbursementStatus = snapshot.isReimbursable ? .pending : .none
        guard templateSnapshotIsRestorable(snapshot, in: bookID, requireVisibleAccounts: false) else { return "此账单含模板暂不支持的关联信息或不可恢复引用。" }
        guard !currentBookTemplates.contains(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else { return "当前账本已有同名模板。" }
        let updated = savedRecordTemplates + [LedgerRecordTemplate(bookID: bookID, name: name, source: snapshot)]
        return persistRecordTemplates(updated)
    }

    public func saveRecordTemplate(draft: EntryDraft, name rawName: String, editingID: UUID? = nil) -> String? {
        guard storageUsable && templateStorageUsable else { return templateMessage ?? "当前无法保存模板。" }
        guard let bookID = activeBookID else { return "请先选择账本。" }
        if let origin = draft.templateDraftOrigin, origin.bookID != bookID {
            return LedgerTemplateDraftOrigin.bookMismatchMessage
        }
        guard let name = normalizedTemplateName(rawName) else { return rawName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "请输入模板名称。" : "模板名称不能超过60个字。" }
        guard draft.editingEntryID == nil, draft.targetBookID == nil,
              draft.pendingAmountOperation == nil,
              [.expense, .income, .transfer].contains(draft.kind),
              draft.currencyCode == nil || draft.currencyCode == "CNY",
              draft.exchangeRate == nil || Decimal(string: draft.exchangeRate ?? "") == Decimal(1),
              draft.sourceExpenseID == nil, draft.imageSelection?.isEmpty != false else { return "模板仅支持人民币普通收支或转账，请先移除不支持的关联或附件。" }

        let existing: LedgerRecordTemplate?
        if let editingID {
            guard let found = savedRecordTemplates.first(where: { $0.id == editingID }), found.bookID == bookID else { return "找不到当前账本中的模板。" }
            guard draft.templateDraftOrigin?.originalTemplate == found else {
                return "模板已在其他窗口更改，请关闭草稿并重新打开模板。"
            }
            guard templateSnapshotIsRestorable(found.entry, in: bookID, requireVisibleAccounts: false) else { return "此模板含无法安全保留的旧字段或账户引用，请勿覆盖。" }
            existing = found
        } else {
            guard draft.templateDraftOrigin?.originalTemplate == nil else { return "请重新打开此模板进行编辑。" }
            existing = nil
        }
        guard !savedRecordTemplates.contains(where: { $0.bookID == bookID && $0.id != editingID && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else { return "当前账本已有同名模板。" }

        guard let amount = Money.parseMinorUnits(draft.amountText), amount >= 0,
              let fee = Money.parseMinorUnits(draft.feeText), fee >= 0,
              let discount = Money.parseMinorUnits(draft.discountText), discount >= 0,
              discount <= amount,
              (draft.kind == .transfer || fee == 0),
              ([.expense, .transfer].contains(draft.kind) || discount == 0),
              (draft.kind == .expense || !draft.isSplitPayment),
              (!draft.isReimbursable || draft.kind == .expense) else { return "金额、手续费或优惠设置不符合普通模板规则。" }

        let previous = existing?.entry
        func accountIsAvailable(_ id: UUID?, previousID: UUID? = nil) -> Bool {
            guard let id else { return true }
            guard let account = accounts.first(where: { $0.id == id }), account.bookID == bookID || account.sharedAcrossBooks == true,
                  account.currencyCode == "CNY", !account.isArchived else { return false }
            return selectableAccounts().contains(where: { $0.id == id }) || id == previousID
        }
        if draft.kind == .expense || draft.kind == .income {
            if draft.isSplitPayment {
                guard draft.splitLines.count >= 2,
                      Set(draft.splitLines.map(\.id)).count == draft.splitLines.count,
                      draft.splitLines.allSatisfy({ line in
                          line.accountID != nil && accountIsAvailable(line.accountID, previousID: previous?.splitLines.first(where: { $0.id == line.id })?.accountID) &&
                              Money.parseMinorUnits(line.amountText).map { $0 > 0 } == true &&
                              Money.parseMinorUnits(line.discountText.isEmpty ? "0" : line.discountText).map { $0 >= 0 } == true
                      }),
                      Set(draft.splitLines.compactMap(\.accountID)).count >= 2 else { return "组合付款账户或金额无效。" }
                var total: Int64 = 0
                for line in draft.splitLines {
                    guard let value = Money.parseMinorUnits(line.amountText) else { return "组合付款金额无效。" }
                    let (next, overflow) = total.addingReportingOverflow(value)
                    guard !overflow else { return "组合付款金额超出可用范围。" }
                    total = next
                }
                guard total == amount else { return "组合付款分配合计必须等于总金额。" }
            } else {
                guard accountIsAvailable(draft.accountID, previousID: previous?.accountID) else { return "请选择当前账本中可用的人民币账户。" }
            }
        } else {
            guard draft.fromAccountID != nil || draft.toAccountID != nil,
                  accountIsAvailable(draft.fromAccountID, previousID: previous?.fromAccountID),
                  accountIsAvailable(draft.toAccountID, previousID: previous?.toAccountID) else { return "转账至少需要一个当前账本可用的人民币账户。" }
        }
        guard accountIsAvailable(draft.feeAccountID, previousID: previous?.feeAccountID),
              accountIsAvailable(draft.discountAccountID, previousID: previous?.discountAccountID) else { return "手续费或优惠账户不可用。" }
        if fee > 0 && draft.feeAccountID == nil { return "请选择手续费扣款账户。" }
        if discount > 0 && draft.discountAccountID == nil { return "请选择优惠归属账户。" }
        guard draft.tagIDs.allSatisfy({ id in tags.contains { $0.id == id && $0.isAvailable(in: bookID) && $0.isArchived != true } }) else { return "所选标签已失效，不能保存模板。" }

        let categoryName = draft.category.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !categoryName.isEmpty else { return "请选择有效分类。" }
        let category: LedgerCategory?
        if let selectedID = draft.selectedCategoryID {
            guard let selected = availableCategory(selectedID, kind: draft.kind, bookID: bookID, in: categories) else {
                return "所选分类已不可用，请重新选择分类。"
            }
            category = selected
        } else if let previous, previous.category == categoryName,
           let preserved = templateCategory(for: previous, in: bookID), preserved.kind == draft.kind {
            category = preserved
        } else {
            let candidates = categories.filter { $0.bookID == bookID && $0.kind == draft.kind && $0.isOrdinaryEntryCategory && !$0.isArchived && $0.name == categoryName }
            if draft.kind == .transfer && candidates.isEmpty { category = nil }
            else if candidates.count == 1 { category = candidates[0] }
            else { return "分类不存在或名称不唯一，请先选择当前账本中的有效分类。" }
        }
        if discount > amount { return "优惠不能超过交易金额。" }
        if draft.isSplitPayment {
            guard let allocation = EntrySplitDraft.discountAllocation(in: draft.splitLines),
                  allocation.amount == discount,
                  discount == 0 || allocation.accountID == draft.discountAccountID else { return "组合付款优惠归属与金额不一致。" }
        }

        let savedCategoryName = category?.name ?? categoryName
        var snapshot = previous ?? LedgerEntry(
            id: UUID(), date: draft.date, kind: draft.kind, amountMinor: amount,
            category: savedCategoryName, note: draft.note.trimmingCharacters(in: .whitespacesAndNewlines),
            bookID: bookID, categoryID: category?.id
        )
        snapshot.date = draft.date
        snapshot.kind = draft.kind
        snapshot.amountMinor = amount
        snapshot.accountID = draft.isSplitPayment ? draft.splitLines.first?.accountID : (draft.kind == .transfer ? nil : draft.accountID)
        snapshot.fromAccountID = draft.kind == .transfer ? draft.fromAccountID : nil
        snapshot.toAccountID = draft.kind == .transfer ? draft.toAccountID : nil
        snapshot.feeMinor = draft.kind == .transfer ? fee : 0
        snapshot.feeAccountID = fee > 0 ? draft.feeAccountID : nil
        snapshot.sourceExpenseID = nil
        snapshot.category = savedCategoryName
        snapshot.note = draft.note.trimmingCharacters(in: .whitespacesAndNewlines)
        snapshot.bookID = bookID
        snapshot.categoryID = category?.id
        snapshot.tagIDs = draft.tagIDs.sorted { $0.uuidString < $1.uuidString }
        snapshot.currencyCode = "CNY"; snapshot.exchangeRate = nil
        snapshot.originalAmountMinor = nil; snapshot.originalFeeMinor = nil; snapshot.originalDiscountMinor = nil
        snapshot.discountMinor = [.expense, .transfer].contains(draft.kind) ? discount : 0
        snapshot.discountAccountID = discount > 0 ? draft.discountAccountID : nil
        snapshot.excludeFromIncomeExpense = draft.excludeFromIncomeExpense
        snapshot.excludeFromBudget = draft.excludeFromBudget
        snapshot.isReimbursable = draft.kind == .expense && draft.isReimbursable
        snapshot.reimbursementStatus = snapshot.isReimbursable ? .pending : .none
        snapshot.reimbursementAmountMinor = 0
        snapshot.relatedLoanAccountID = nil; snapshot.reimbursementBatchID = nil
        snapshot.reimbursementAllocations = nil; snapshot.reimbursementSettled = nil
        snapshot.reimbursementAdjustmentReceiptID = nil; snapshot.refundIncomeExcluded = nil; snapshot.foreignTransfer = nil
        snapshot.splitLines = draft.isSplitPayment ? draft.splitLines.compactMap { line in
            guard let accountID = line.accountID, let lineAmount = Money.parseMinorUnits(line.amountText) else { return nil }
            return LedgerSplitLine(id: line.id, accountID: accountID, categoryID: category?.id, category: savedCategoryName, amountMinor: lineAmount)
        } : []
        snapshot.attachmentPaths = []; snapshot.location = nil
        snapshot.priceSearchRepresentation = nil
        snapshot.createdAt = previous?.createdAt ?? Date(); snapshot.updatedAt = Date()

        var updated = savedRecordTemplates
        let template: LedgerRecordTemplate
        if let existing {
            template = LedgerRecordTemplate(id: existing.id, bookID: existing.bookID, name: name, createdAt: existing.createdAt, entry: snapshot)
            guard let index = updated.firstIndex(where: { $0.id == existing.id }) else { return "找不到当前账本中的模板。" }
            updated[index] = template
        } else {
            template = LedgerRecordTemplate(id: UUID(), bookID: bookID, name: name, createdAt: Date(), entry: snapshot)
            updated.append(template)
        }
        guard templateSnapshotIsRestorable(snapshot, in: bookID, requireVisibleAccounts: false) else { return "模板包含无法恢复的账户或分类引用。" }
        return persistRecordTemplates(updated)
    }

    public func deleteRecordTemplate(_ id: UUID, expected: LedgerRecordTemplate? = nil) -> String? {
        guard storageUsable && templateStorageUsable else { return templateMessage ?? "当前无法删除模板。" }
        guard let bookID = activeBookID,
              let template = savedRecordTemplates.first(where: { $0.id == id && $0.bookID == bookID })
        else { return "找不到当前账本中的模板。" }
        if let expected, expected != template {
            return "模板已在其他窗口更改，请查看修改后的模板再决定是否删除。"
        }
        return persistRecordTemplates(savedRecordTemplates.filter { $0.id != id })
    }

    public func makeDraftForNewRecordTemplate() -> EntryDraft? {
        guard let bookID = activeBookID else { return nil }
        let draft = makeDraft(kind: .expense)
        draft.templateDraftOrigin = LedgerTemplateDraftOrigin(bookID: bookID, originalTemplate: nil)
        return draft
    }

    public func makeDraftForTemplateEditing(_ templateID: UUID) -> EntryDraft? {
        guard let bookID = activeBookID,
              let template = savedRecordTemplates.first(where: { $0.id == templateID && $0.bookID == bookID }),
              templateSnapshotIsRestorable(template.entry, in: bookID, requireVisibleAccounts: false) else { return nil }
        let draft = EntryDraft(templateEntry: template.entry, accounts: accounts)
        if let category = templateCategory(for: template.entry, in: bookID) { draft.selectCategory(category) }
        draft.templateDraftOrigin = LedgerTemplateDraftOrigin(bookID: bookID, originalTemplate: template)
        return draft.editingEntryID == nil ? draft : nil
    }

    public func makeDraftFromTemplate(_ templateID: UUID) -> EntryDraft? {
        guard let bookID = activeBookID,
              let template = currentBookTemplates.first(where: { $0.id == templateID }),
              templateSnapshotIsRestorable(template.entry, in: bookID, requireVisibleAccounts: true) else { return nil }
        let source = template.entry
        let draft = makeDraft(kind: source.kind)
        let available = Set(selectableAccounts().map(\.id))
        // Any unavailable non-nil reference invalidates the template. It must
        // not be silently converted into an external side or another account.
        let references = [source.accountID, source.fromAccountID, source.toAccountID, source.feeAccountID, source.discountAccountID] + source.splitLines.map(\.accountID)
        guard references.compactMap({ $0 }).allSatisfy(available.contains) else { return nil }
        func usable(_ id: UUID?) -> UUID? { id.flatMap { available.contains($0) ? $0 : nil } }
        draft.amountText = Money.inputString(source.amountMinor)
        draft.currencyCode = nil; draft.exchangeRate = nil
        draft.feeText = Money.inputString(source.feeMinor); draft.discountText = Money.inputString(source.discountMinor)
        draft.accountID = usable(source.accountID); draft.fromAccountID = usable(source.fromAccountID); draft.toAccountID = usable(source.toAccountID)
        draft.feeAccountID = usable(source.feeAccountID); draft.discountAccountID = usable(source.discountAccountID)
        if source.categoryID != nil {
            guard let category = templateCategory(for: source, in: bookID) else { return nil }
            draft.selectCategory(category)
        } else if source.kind == .transfer { draft.category = source.category }
        else { return nil }
        draft.note = source.note; draft.tagIDs = Set(source.tagIDs)
        draft.excludeFromIncomeExpense = source.excludeFromIncomeExpense; draft.excludeFromBudget = source.excludeFromBudget
        draft.isReimbursable = source.isReimbursable
        draft.isSplitPayment = source.kind == .expense && !source.splitLines.isEmpty
        draft.splitLines = EntrySplitDraft.editingLines(source).map { EntrySplitDraft(accountID: usable($0.accountID), amountText: $0.amountText, discountText: $0.discountText) }
        return draft
    }

    public var activeBook: LedgerBook? {
        books.first(where: { $0.id == activeBookID })
    }

    public var visibleAccounts: [LedgerAccount] {
        accounts
            .filter { !$0.isArchived && (showsHiddenAccountsAndBills || !$0.isHidden) }
            .sorted { $0.sortOrder < $1.sortOrder }
    }

    public var overviewEntries: [LedgerEntry] {
        guard !showsHiddenAccountsAndBills else { return sortedEntries }
        return sortedEntries.filter { !referencesHiddenAccount($0) }
    }

    public func selectableAccounts(for selectedID: UUID? = nil, includesHidden: Bool? = nil) -> [LedgerAccount] {
        let allowsHidden = includesHidden ?? showsHiddenAccountsAndBills
        return accounts
            .filter { account in
                !account.isArchived && (account.selectableForRecords != false || account.id == selectedID) && (allowsHidden || !account.isHidden || account.id == selectedID)
            }
            .sorted { $0.sortOrder < $1.sortOrder }
    }

    public func crossBookRecordAccounts(in targetBookID: UUID, includesHidden: Bool) -> [LedgerAccount] {
        guard storageUsable, activeBookID != nil, activeBookID != targetBookID,
              books.contains(where: { $0.id == targetBookID && !$0.isArchived && $0.currencyCode == "CNY" }) else {
            return []
        }
        let document = storedDocument
        return document.accounts.filter { account in
            (account.bookID == targetBookID || account.sharedAcrossBooks == true) &&
                !account.isArchived && (includesHidden || !account.isHidden) && account.selectableForRecords != false &&
                account.currencyCode == "CNY" && !planUsesAccount(account.id, in: document)
        }.sorted { $0.sortOrder < $1.sortOrder }
    }

    public func reconcileRecordDraftAccounts(_ draft: EntryDraft, in bookID: UUID, includesHidden: Bool) {
        let options = bookID == activeBookID
            ? selectableAccounts(includesHidden: includesHidden)
            : crossBookRecordAccounts(in: bookID, includesHidden: includesHidden)
        var allowed = Set(options.map(\.id))
        if let original = entries.first(where: { $0.id == draft.editingEntryID && $0.kind == draft.kind }) {
            allowed.formUnion(original.referencedAccountIDs)
        }
        for key in [\EntryDraft.accountID, \.fromAccountID, \.toAccountID, \.feeAccountID, \.discountAccountID] {
            if let id = draft[keyPath: key], !allowed.contains(id) { draft[keyPath: key] = nil }
        }
    }

    /// Read-only account choices for a draft. The explicit book scope
    /// avoids changing activeBookID or consulting global preference storage.
    public func selectableAccounts(in bookID: UUID?, selectedID: UUID? = nil) -> [LedgerAccount] {
        guard storageUsable, let bookID,
              storedDocument.books.contains(where: { $0.id == bookID && !$0.isArchived }) else { return [] }
        return storedDocument.accounts.filter { account in
            guard account.bookID == bookID || account.sharedAcrossBooks == true else { return false }
            let keepsSelection = account.id == selectedID
            return !account.isArchived
                && (account.selectableForRecords != false || keepsSelection)
                && (showsHiddenAccountsAndBills || !account.isHidden || keepsSelection)
        }.sorted { $0.sortOrder < $1.sortOrder }
    }

    /// The record order is a book preference. Asset rows keep using the account sort order.
    public func recordAccounts(in bookID: UUID?, selectedID: UUID? = nil) -> [LedgerAccount] {
        let eligible = selectableAccounts(in: bookID, selectedID: selectedID)
        let order = storedDocument.books.first { $0.id == bookID }?.recordAccountOrder ?? []
        let byID = Dictionary(eligible.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let ids = orderedRecordAccountIDs(eligible.map(\.id), preferred: order)
        return ids.compactMap { byID[$0] }
    }

    public func reorderRecordAccounts(_ ids: [UUID], in bookID: UUID?) -> String? {
        if let error = assetManagementWriteError(in: bookID) { return error }
        let visible = recordAccounts(in: bookID).map(\.id)
        let visibleIDs = Set(visible)
        guard ids.count == visibleIDs.count, Set(ids) == visibleIDs else {
            return "记账账户列表已变化，请重新打开排序。"
        }
        guard ids != visible else { return nil }
        let preferred = storedDocument.books.first { $0.id == bookID }?.recordAccountOrder ?? []
        let scoped = accounts.sorted { $0.sortOrder < $1.sortOrder }.map(\.id)
        // Retain positions for hidden, disabled, or archived accounts that the user may re-enable.
        let allIDs = orderedRecordAccountIDs(scoped, preferred: preferred)
        var reordered = ids.makeIterator()
        let updated = allIDs.map { id in visibleIDs.contains(id) ? (reordered.next() ?? id) : id }
        return saveRecordAccountOrder(updated, in: bookID)
    }

    public func resetRecordAccountOrder(in bookID: UUID?) -> String? {
        if let error = assetManagementWriteError(in: bookID) { return error }
        return saveRecordAccountOrder(nil, in: bookID)
    }

    private func orderedRecordAccountIDs(_ ids: [UUID], preferred: [UUID]) -> [UUID] {
        let eligible = Set(ids)
        var seen: Set<UUID> = []
        return (preferred + ids).filter { eligible.contains($0) && seen.insert($0).inserted }
    }

    private func saveRecordAccountOrder(_ order: [UUID]?, in bookID: UUID?) -> String? {
        var document = storedDocument
        guard let index = document.books.firstIndex(where: { $0.id == bookID }) else { return "找不到当前账本。" }
        guard document.books[index].recordAccountOrder != order else { return nil }
        document.books[index].recordAccountOrder = order
        do {
            try writeLedger(document)
            storedDocument = document
            books = document.books.sorted { $0.sortOrder < $1.sortOrder }
            return nil
        } catch {
            return "保存记账账户顺序失败：" + error.localizedDescription
        }
    }

    public func setShowsHiddenAccountsAndBills(_ shows: Bool) {
        guard preferences.apply(updates: ["ApolloCost.showsHiddenAccountsAndBills": shows], removing: []) else { return }
        showsHiddenAccountsAndBills = shows
    }

    public func entryInActiveBook(for identity: LedgerSearchEntryIdentity) -> LedgerEntry? {
        guard let bookID = identity.bookID, activeBookID == bookID else { return nil }
        return identity.resolveUnique(in: entries)
    }

    public func activeDetailIdentity(for entry: LedgerEntry) -> LedgerSearchEntryIdentity? {
        let identity = LedgerSearchEntryIdentity(entry)
        return entryInActiveBook(for: identity) != nil ? identity : nil
    }

    public func openEntryBook(for identity: LedgerSearchEntryIdentity) -> Bool {
        guard let bookID = identity.bookID else { return false }
        if activeBookID != bookID {
            guard identity.resolveUnique(in: storedDocument.entries) != nil else { return false }
            selectBook(bookID)
        }
        return entryInActiveBook(for: identity) != nil
    }

    public func selectBook(_ bookID: UUID) {
        guard storageUsable else {
            storageMessage = "本地数据未能安全读取，当前无法切换账本。"
            return
        }
        guard books.contains(where: { $0.id == bookID && !$0.isArchived }) else { return }
        if bookID == activeBookID {
            if committedBookSelectionWarning != nil { rememberBookAfterRecordCommit(bookID) }
            return
        }
        let failurePrefix = "切换账本失败："
        do {
            try storeActiveBookPreference(bookID)
            publishActiveBook(bookID)
            if storageMessage?.hasPrefix(failurePrefix) == true || committedBookSelectionWarning != nil {
                storageMessage = nil
            }
        } catch {
            if committedBookSelectionWarning == nil { storageMessage = failurePrefix + error.localizedDescription }
        }
    }

    private static let committedBookSelectionPrefix = "账单已保存到"

    public var committedBookSelectionWarning: String? {
        guard let storageMessage, storageMessage.hasPrefix(Self.committedBookSelectionPrefix) else { return nil }
        return storageMessage
    }

    private func storeActiveBookPreference(_ bookID: UUID) throws {
        let updates = [LedgerLocalPreferenceSnapshot.activeBookIDKey: bookID.uuidString]
        let saved: Bool
        if let filePreferences = preferences as? LedgerFilePreferences, filePreferences.sharesDirectory(with: fileURL) {
            saved = filePreferences.apply(updates: updates, removing: [], validating: persistence.verifyCurrentRevision)
        } else {
            saved = try persistence.withCurrentSnapshot { preferences.apply(updates: updates, removing: []) }
        }
        guard saved else {
            throw NSError(domain: "ApolloCost.BookSelection", code: 1, userInfo: [
                NSLocalizedDescriptionKey: preferences.lastErrorMessage ?? "未能保存当前账本设置。"
            ])
        }
    }

    private func rememberBookAfterRecordCommit(_ bookID: UUID) {
        do {
            try storeActiveBookPreference(bookID)
            if committedBookSelectionWarning != nil { storageMessage = nil }
        } catch {
            let name = books.first { $0.id == bookID }?.name ?? "目标账本"
            storageMessage = "\(Self.committedBookSelectionPrefix)「\(name)」，当前账本设置未保存。可重试保存当前账本，或在重开后选择该账本查看。\(error.localizedDescription)"
        }
    }

    public func addBook(name rawName: String, symbolName: String = "lightbulb", colorHex: String = "#FFCC46", categoryPreset: ((UUID) -> [LedgerCategory])? = nil) -> String? {
        guard storageUsable else { return "本地数据未能读取，当前不能新建账本。" }
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return "请输入账本名称。" }
        guard !books.contains(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else {
            bookMessage = "已有同名账本。"
            return bookMessage
        }

        var updated = storedDocument
        let book = LedgerBook(name: name, symbolName: symbolName, colorHex: colorHex, sortOrder: (books.map(\.sortOrder).max() ?? -1) + 1)
        updated.books.append(book)
        let categories = categoryPreset?(book.id) ?? LedgerDocument.defaultCategories(bookID: book.id)
        guard !categories.isEmpty, categories.allSatisfy({ $0.bookID == book.id && (categoryPreset == nil || [.expense, .income].contains($0.kind)) }), Set(categories.map(\.id)).count == categories.count,
              categories.allSatisfy({ category in category.parentID == nil || categories.contains(where: { $0.id == category.parentID && $0.kind == category.kind && $0.parentID == nil }) }) else {
            return "账本分类配置无效。"
        }
        updated.categories.append(contentsOf: categories)
        do {
            try persistence.save(updated)
            storedDocument = updated
            books = updated.books.sorted { $0.sortOrder < $1.sortOrder }
            publishActiveBook(book.id)
            preferences.set(book.id.uuidString, forKey: "ApolloCost.activeBookID")
            bookNameDraft = ""
            bookMessage = nil
            return nil
        } catch {
            bookMessage = "新建账本失败：\(error.localizedDescription)"
            return bookMessage
        }
    }

    public func updateBook(_ bookID: UUID, name rawName: String, symbolName: String, colorHex: String) -> String? {
        guard storageUsable else { return "本地数据未能读取，当前不能编辑账本。" }
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return "请输入账本名称。" }
        guard !books.contains(where: { $0.id != bookID && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else { return "已有同名账本。" }
        var updated = storedDocument
        guard let index = updated.books.firstIndex(where: { $0.id == bookID }) else { return "找不到账本。" }
        updated.books[index].name = name
        updated.books[index].symbolName = symbolName
        updated.books[index].colorHex = colorHex
        do {
            try persistence.save(updated)
            storedDocument = updated
            books = updated.books.sorted { $0.sortOrder < $1.sortOrder }
            return nil
        } catch { return "编辑账本失败：\(error.localizedDescription)" }
    }

    func isDefaultBook(_ bookID: UUID) -> Bool {
        books.sorted { $0.sortOrder < $1.sortOrder }.first?.id == bookID
    }

    func canDeleteBook(_ bookID: UUID) -> Bool {
        !isDefaultBook(bookID) && books.contains { $0.id != bookID && !$0.isArchived }
    }

    func copyBook(_ bookID: UUID) -> String? {
        guard storageUsable else { return "本地数据未能读取，当前不能复制账本。" }
        var updated = storedDocument
        guard let source = updated.books.first(where: { $0.id == bookID }) else { return "找不到要复制的账本。" }
        let sourceCategories = updated.categories.filter { $0.bookID == source.id }
        guard Set(sourceCategories.map(\.id)).count == sourceCategories.count else {
            return "账本中有重复的分类编号，无法安全复制。"
        }
        var copy = source
        copy.id = UUID()
        copy.name = source.name
        copy.createdAt = Date()
        copy.isArchived = false
        copy.sortOrder = (updated.books.map(\.sortOrder).max() ?? -1) + 1
        copy.savingsPlans = nil

        let idMap = Dictionary(uniqueKeysWithValues: sourceCategories.map { ($0.id, UUID()) })
        let copiedCategories = sourceCategories.map { category in
            LedgerCategory(
                id: idMap[category.id]!,
                bookID: copy.id,
                name: category.name,
                kind: category.kind,
                parentID: category.parentID.flatMap { idMap[$0] },
                symbolName: category.symbolName,
                colorHex: category.colorHex,
                isArchived: category.isArchived,
                sortOrder: category.sortOrder,
                isReimbursementSystemCategory: category.isReimbursementSystemCategory
            )
        }
        copy.categoryBudgets = source.categoryBudgets.map { values in values.compactMap { value in idMap[value.categoryID].map { LedgerCategoryBudget(categoryID: $0, amountMinor: value.amountMinor) } } }
        copy.periodBudgets = source.periodBudgets.map { records in records.map { record in
            var result = record
            result.categories = record.categories.compactMap { value in idMap[value.categoryID].map { LedgerCategoryBudget(categoryID: $0, amountMinor: value.amountMinor) } }
            result.excludedCategoryIDs = record.excludedCategoryIDs.map { $0.compactMap { idMap[$0] } }
            return result
        } }
        updated.books.append(copy)
        updated.categories.append(contentsOf: copiedCategories)
        do {
            try persistence.save(updated)
            storedDocument = updated
            books = updated.books.sorted { $0.sortOrder < $1.sortOrder }
            bookMessage = "已复制账本分类；账户、流水、分期、周期和存钱计划未复制。"
            return nil
        } catch {
            bookMessage = "复制账本失败：\(error.localizedDescription)"
            return bookMessage
        }
    }

    func setBookArchived(_ bookID: UUID, archived: Bool) {
        guard storageUsable else { bookMessage = "本地数据未能读取，当前不能修改账本。"; return }
        guard books.contains(where: { $0.id == bookID }) else { return }
        if archived && ((storedDocument.installmentPlans ?? []).contains(where: { $0.bookID == bookID }) ||
                        (storedDocument.recurringPlans ?? []).contains(where: { $0.bookID == bookID })) {
            bookMessage = "账本仍有分期或周期计划，请先删除计划或保留账本。"
            return
        }
        let nextActiveBook = books.first(where: { $0.id != bookID && !$0.isArchived })?.id
        if archived && activeBookID == bookID && nextActiveBook == nil {
            bookMessage = "请先创建或恢复另一个账本，再归档当前账本。"
            return
        }
        var updated = storedDocument
        guard let updatedIndex = updated.books.firstIndex(where: { $0.id == bookID }) else { return }
        updated.books[updatedIndex].isArchived = archived
        do {
            try persistence.save(updated)
            storedDocument = updated
            books = updated.books.sorted { $0.sortOrder < $1.sortOrder }
            if archived && activeBookID == bookID, let nextActiveBook {
                publishActiveBook(nextActiveBook)
                preferences.set(nextActiveBook.uuidString, forKey: "ApolloCost.activeBookID")
            }
            bookMessage = archived ? "账本已归档；可在归档列表中恢复。" : "账本已恢复。"
        } catch {
            bookMessage = "更新账本归档状态失败：\(error.localizedDescription)"
        }
    }

    func deleteBook(_ bookID: UUID) -> String? {
        guard storageUsable else { return "本地数据未能读取，当前不能删除账本。" }
        guard canDeleteBook(bookID) else { return "默认账本不能删除；请保留至少一个可用账本。" }
        guard !storedDocument.accounts.contains(where: { $0.bookID == bookID && $0.sharedAcrossBooks == true }) else { return "账本仍有跨账本共用账户，请先处理这些账户及关联账单。" }
        guard !storedDocument.tags.contains(where: { $0.bookID == bookID && $0.sharedAcrossBooks == true }) else { return "账本仍有跨账本共用标签，请先处理这些标签及关联账单。" }
        guard let nextActiveBook = books.first(where: { $0.id != bookID && !$0.isArchived })?.id else {
            return "请先创建或恢复另一个账本，再删除该账本。"
        }
        do {
            var updated = storedDocument
            updated.books.removeAll { $0.id == bookID }
            updated.accounts.removeAll { $0.bookID == bookID }
            updated.entries.removeAll { $0.bookID == bookID }
            updated.categories.removeAll { $0.bookID == bookID }
            updated.tags.removeAll { $0.bookID == bookID }
            updated.installmentPlans?.removeAll { $0.bookID == bookID }
            updated.recurringPlans?.removeAll { $0.bookID == bookID }
            try persistence.save(updated, allowingInstallmentPlanRemoval: true,
                recurringAction: .deleteBook(bookID), backupLabel: "before-book-delete")
            storedDocument = updated
            books = updated.books.sorted { $0.sortOrder < $1.sortOrder }
            if activeBookID == bookID {
                publishActiveBook(nextActiveBook)
                preferences.set(nextActiveBook.uuidString, forKey: "ApolloCost.activeBookID")
            }
            bookMessage = "账本及其账户、分类、标签、流水和计划已删除；删除前备份已保存。"
            return nil
        } catch {
            let message = "删除账本失败：\(error.localizedDescription)"
            bookMessage = message
            return message
        }
    }

    private func publishActiveBook(_ bookID: UUID) {
        if activeBookID != bookID { recurringExecutionMessage = nil }
        activeBookID = bookID
        accounts = storedDocument.accounts.filter { $0.bookID == bookID || $0.sharedAcrossBooks == true }
        categories = storedDocument.categories.filter { $0.bookID == bookID }
        tags = storedDocument.tags.filter { $0.isAvailable(in: bookID) }.sorted { $0.sortOrder < $1.sortOrder }
        publishActiveBookEntries()
    }

    private func publishActiveBookEntries() {
        var visible = storedDocument.entries.filter { $0.bookID == activeBookID }
        let affected = visible.filter { expense in
            expense.kind == .expense && expense.isReimbursable
                && visible.contains { $0.kind == .refund && $0.sourceExpenseID == expense.id }
                && (expense.reimbursementAmountMinor == 0
                    || visible.contains { $0.isClaimIncome(for: expense.id) })
        }.map(\.id)
        for expenseID in affected {
            Self.refreshReimbursement(for: expenseID, in: &visible, touchUpdatedAt: false)
        }
        entries = visible
    }

    private func documentByReplacingActiveBook() -> LedgerDocument {
        guard let activeBookID else { return storedDocument }
        var updated = storedDocument
        let visibleAccountIDs = Set(accounts.map(\.id))
        updated.accounts.removeAll { visibleAccountIDs.contains($0.id) }
        updated.accounts.append(contentsOf: accounts)
        updated.entries.removeAll { $0.bookID == activeBookID }
        updated.entries.append(contentsOf: entries)
        updated.categories.removeAll { $0.bookID == activeBookID }
        updated.categories.append(contentsOf: categories)
        let visibleTagIDs = Set(tags.map(\.id))
        updated.tags.removeAll { visibleTagIDs.contains($0.id) }
        updated.tags.append(contentsOf: tags)
        normalizeEntryStorage(&updated)
        return updated
    }

    private func normalizeEntryStorage(_ updated: inout LedgerDocument) {
        let previousVersion = updated.schemaVersion
        if updated.entries.contains(where: { $0.importedRefundFX != nil || ($0.kind == .refund && $0.currencyCode != "CNY") }) { updated.schemaVersion = max(updated.schemaVersion, LedgerDocument.importedRefundFXSchemaVersion) }
        if updated.entries.contains(where: { $0.crossCurrencyRefund != nil }) { updated.schemaVersion = max(updated.schemaVersion, LedgerDocument.crossCurrencyRefundSchemaVersion) }
        if updated.entries.contains(where: { $0.thirdCurrencyRefundPosting != nil }) { updated.schemaVersion = max(updated.schemaVersion, LedgerDocument.thirdCurrencyRefundSchemaVersion) }
        if updated.entries.contains(where: { $0.crossCurrencyRefund?.roundedTargetMinor == 0 }) { updated.schemaVersion = max(updated.schemaVersion, LedgerDocument.microRefundSchemaVersion) }
        if updated.entries.contains(where: { LedgerImportedRefundSnapshots.usesNativeAccount($0, accounts: updated.accounts) }) { updated.schemaVersion = max(updated.schemaVersion, LedgerDocument.nativeImportedRefundSchemaVersion) }
        if updated.entries.contains(where: { $0.importedRefundFX != nil && $0.thirdCurrencyRefundPosting != nil }) { updated.schemaVersion = max(updated.schemaVersion, LedgerDocument.cnyThirdCurrencyRefundSchemaVersion) }
        if updated.entries.contains(where: { $0.foreignTransfer?.hasSourceSnapshot == true }) { updated.schemaVersion = max(updated.schemaVersion, 12) }
        else if updated.entries.contains(where: { $0.foreignTransfer != nil }) { updated.schemaVersion = max(updated.schemaVersion, 9) }
        if updated.entries.contains(where: { $0.externalRequestID != nil }) { updated.schemaVersion = max(updated.schemaVersion, 18) }
        for index in updated.entries.indices {
            if let value = updated.entries[index].priceSearchRepresentation,
               !value.matches(updated.entries[index].retainedSearchPriceContext) {
                updated.entries[index].priceSearchRepresentation = nil
            }
        }
        if updated.entries.contains(where: { $0.isReimbursable && $0.priceSearchRepresentation != nil }) {
            updated.schemaVersion = max(updated.schemaVersion, LedgerDocument.reimbursablePriceSchemaVersion)
            if updated.importHistory == nil { updated.importHistory = [] }
            if updated.screenshotImportReceipts == nil { updated.screenshotImportReceipts = [] }
        }
        if updated.entries.contains(where: { $0.priceSearchRepresentation != nil }) {
            updated.schemaVersion = max(updated.schemaVersion, LedgerPriceSearchRepresentation.schemaVersion)
        }
        if previousVersion < LedgerScreenshotImportReceipt.schemaVersion,
           updated.schemaVersion > LedgerScreenshotImportReceipt.schemaVersion, updated.screenshotImportReceipts == nil {
            updated.screenshotImportReceipts = []
        }
    }

    public func validateFilter(_ preset: LedgerFilterPreset) -> String? {
        guard preset.bookID == activeBookID else { return "筛选方案不属于当前账本。" }
        if let accountID = preset.accountID {
            guard let account = accounts.first(where: { $0.id == accountID }) else { return "筛选方案中的账户不存在。" }
            if account.isHidden && !showsHiddenAccountsAndBills { return "请先开启显示隐藏账户和账单。" }
        }
        if let categoryID = preset.categoryID, !categories.contains(where: { $0.id == categoryID }) {
            return "筛选方案中的分类不存在。"
        }
        if let tagID = preset.tagID, !tags.contains(where: { $0.id == tagID }) {
            return "筛选方案中的标签不存在。"
        }
        if preset.period == .custom {
            guard let start = preset.customStart, let end = preset.customEnd,
                  Calendar.current.startOfDay(for: start) <= Calendar.current.startOfDay(for: end) else {
                return "请选择有效的起止日期。"
            }
        }
        return nil
    }

    @_spi(RecordEditing) public func batchEditError(entryIDs: Set<UUID>) -> String? {
        guard storageUsable, let activeBookID else { return "本地数据未能安全读取，不能批量修改。" }
        guard !entryIDs.isEmpty else { return "请先选择流水。" }
        let selected = entries.filter { entryIDs.contains($0.id) && $0.bookID == activeBookID }
        guard selected.count == entryIDs.count, Set(selected.map(\.id)) == entryIDs else {
            return "所选流水中有记录不存在、编号重复或不属于当前账本。"
        }
        guard selected.allSatisfy({ $0.installmentPlanID == nil && $0.installmentTermID == nil && $0.installmentComponent == nil && !$0.isRecurringOwned }) else {
            return selected.contains(where: \.isRecurringOwned)
                ? "周期生成的账单由计划管理，暂不支持批量修改或删除。"
                : "分期本金和利息由计划统一管理，暂不支持批量修改或删除。"
        }
        let hasLinked = selected.contains { entry in
            entry.kind == .refund || entry.kind == .balanceAdjustment || entry.foreignTransfer != nil
                || entry.isReimbursementAdjustment || !entry.claimSourceIDs.isEmpty
                || entry.relatedLoanAccountID != nil
                || (entry.kind == .income && entry.sourceExpenseID != nil)
                || (entry.kind == .expense && entries.contains {
                    ($0.sourceExpenseID == entry.id && ($0.kind == .refund || $0.kind == .income)) || $0.claimSourceIDs.contains(entry.id)
                })
        }
        guard !hasLinked else { return "所选流水包含退款、报销或余额调整等关联记录，请逐笔处理。" }
        return nil
    }

    public func batchUpdateAccount(entryIDs: Set<UUID>, accountID: UUID) -> String? {
        if let error = batchEditError(entryIDs: entryIDs) { return error }
        guard let target = accounts.first(where: {
            $0.id == accountID && ($0.bookID == activeBookID || $0.sharedAcrossBooks == true) && !$0.isArchived
                && $0.selectableForRecords != false
                && (showsHiddenAccountsAndBills || !$0.isHidden)
        }) else { return "请选择当前账本中可用的账户。" }
        let selected = entries.filter { entryIDs.contains($0.id) }
        guard selected.allSatisfy({ ($0.kind == .expense || $0.kind == .income) && $0.splitLines.isEmpty }) else {
            return "批量改账户目前仅支持单账户收入或支出；转账及组合付款请逐笔处理。"
        }
        guard selected.allSatisfy({ $0.currencyCode == target.currencyCode }) else {
            return "流水与目标账户币种不同，暂不能批量修改。"
        }
        var document = storedDocument
        let now = Date()
        for index in document.entries.indices where document.entries[index].bookID == activeBookID && entryIDs.contains(document.entries[index].id) {
            let retained = Set(document.entries[index].retainedAccountPostingIDs ?? [])
            document.entries[index].accountID = accountID
            document.entries[index].retainAccountPostings(retained)
            document.entries[index].updatedAt = now
        }
        guard accountDocumentFitsAssetTotals(document) else { return "批量修改后的账户余额或资产合计超出支持范围。" }
        do {
            try persistence.save(document);storedDocument = document
            publishActiveBookEntries()
            return nil
        }
        catch { return "批量修改失败：\(error.localizedDescription)" }
    }

    public func confirmCurrentLedgerRevision() -> String? {
        guard storageUsable else { return "本地数据未能安全读取，请重新打开账本后再操作。" }
        do {
            try persistence.withCurrentSnapshot {}
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    public func batchUpdateCurrency(entryIDs: Set<UUID>, currencyCode: String, rate: String) -> String? {
        if let error = batchEditError(entryIDs: entryIDs) { return error }
        // The visible entries can carry derived reimbursement status. Save only the selected rows.
        var document = storedDocument
        // BX, CA, CC and CE runtime: plain cash expenses and income retain their displayed
        // numbers when changed together, with each CNY cash posting revalued once.
        let selected = entries.filter { entryIDs.contains($0.id) }
        guard ["CNY", "USD", "HKD", "GBP"].contains(currencyCode),
              books.first(where: { $0.id == activeBookID })?.currencyCode == "CNY" else {
            return "当前仅支持普通现金收支在人民币、美元、港币和英镑之间批量修改货币，其他组合请逐笔处理。"
        }
        let now = Date()
        var changed = false
        let availableTagIDs = Set(document.tags.filter {
            $0.isAvailable(in: activeBookID) && (currencyCode == "CNY" || $0.isArchived != true)
        }.map(\.id))
        var validatedImages: Set<String> = []
        for entry in selected {
            if entry.kind == .transfer {
                guard ["CNY", "USD"].contains(currencyCode),
                      LedgerAccountValuation.supportsBatchCashTransfer(entry, in: document) else {
                    return "所选转账须在本账本的人民币现金账户之间进行，手续费须由转出或转入账户支付。仅支持人民币和美元之间换币。未修改任何账单。"
                }
                if entry.currencyCode == currencyCode { continue }
                let nominal = entry.originalAmountMinor ?? entry.amountMinor
                let nominalFee = entry.originalFeeMinor ?? entry.feeMinor
                guard let amount = currencyCode == "CNY" ? nominal : LedgerCurrency.convert(nominal, rate: rate), amount > 0,
                      let fee = currencyCode == "CNY" ? nominalFee : LedgerCurrency.convert(nominalFee, rate: rate),
                      nominalFee == 0 || fee > 0,
                      let index = document.entries.firstIndex(where: { $0.id == entry.id && $0.bookID == entry.bookID }) else {
                    return "转账本金和手续费折算后须大于零且在可保存范围内。未修改任何账单。"
                }
                document.entries[index].priceSearchRepresentation = nil
                document.entries[index].currencyCode = currencyCode
                document.entries[index].amountMinor = amount
                document.entries[index].feeMinor = fee
                document.entries[index].originalAmountMinor = currencyCode == "CNY" ? nil : nominal
                document.entries[index].originalFeeMinor = currencyCode == "USD" && nominalFee > 0 ? nominalFee : nil
                document.entries[index].exchangeRate = currencyCode == "CNY" ? nil : rate
                document.entries[index].updatedAt = now
                document.schemaVersion = max(document.schemaVersion, 11)
                changed = true
                continue
            }
            let hasDiscount = entry.discountMinor > 0 || entry.originalDiscountMinor != nil
            let discountSupported = !hasDiscount ? entry.discountAccountID == nil :
                entry.kind == .expense && ["CNY", "USD"].contains(entry.currencyCode) && ["CNY", "USD"].contains(currencyCode) &&
                entry.discountAccountID == entry.accountID && (entry.originalDiscountMinor ?? entry.discountMinor) > 0 &&
                entry.discountMinor >= 0 && entry.discountMinor <= entry.amountMinor
            let supportsExpenseMetadata = entry.kind == .expense &&
                ["CNY", "USD"].contains(entry.currencyCode) && ["CNY", "USD"].contains(currencyCode)
            let tagIDs = Set(entry.tagIDs)
            let images = Set(entry.attachmentPaths)
            guard tagIDs.isEmpty || (supportsExpenseMetadata && tagIDs.count == entry.tagIDs.count &&
                tagIDs.isSubset(of: availableTagIDs)) else {
                return "所选支出的标签有重复、已归档或不属于当前账本，或该币种组合不支持保留标签。未修改任何账单。"
            }
            guard images.isEmpty || (supportsExpenseMetadata && images.count == entry.attachmentPaths.count &&
                images.count <= LedgerImageStorage.maximumAttachmentCount) else {
                return "所选支出的图片有重复、超出数量上限，或该币种组合不支持保留图片。未修改任何账单。"
            }
            guard (entry.kind == .expense || entry.kind == .income), entry.amountMinor > 0,
                  ["CNY", "USD", "HKD", "GBP"].contains(entry.currencyCode),
                  let account = document.accounts.first(where: { $0.id == entry.accountID }),
                  account.kind == .cash, account.currencyCode == "CNY", !account.isArchived, !account.isHidden,
                  account.selectableForRecords != false,
                  account.bookID == activeBookID || account.sharedAcrossBooks == true || entry.retainsPosting(to: account.id),
                  entry.fromAccountID == nil, entry.toAccountID == nil,
                  entry.feeMinor == 0, entry.feeAccountID == nil, entry.originalFeeMinor == nil,
                  discountSupported,
                  entry.splitLines.isEmpty, entry.location == nil,
                  images.isEmpty || account.bookID == activeBookID,
                  !entry.isReimbursable, entry.reimbursementStatus == .none, entry.reimbursementAmountMinor == 0,
                  entry.reimbursementBatchID == nil, entry.reimbursementAllocations == nil,
                  entry.reimbursementSettled == nil,
                  entry.sourceExpenseID == nil, entry.relatedLoanAccountID == nil,
                  !document.entries.contains(where: {
                      $0.bookID == entry.bookID && ($0.sourceExpenseID == entry.id || $0.claimSourceIDs.contains(entry.id))
                  }),
                  !entry.excludeFromIncomeExpense, !entry.excludeFromBudget,
                  categories.contains(where: { $0.id == entry.categoryID && $0.kind == entry.kind && !$0.isArchived && $0.isOrdinaryEntryCategory }) else {
                return "当前仅支持普通现金收支在人民币、美元、港币和英镑之间批量修改货币，其他组合请逐笔处理。"
            }
            for path in images.subtracting(validatedImages) {
                guard let url = imageStorage.ownedURL(path), (try? imageStorage.decoded(url)) != nil else {
                    return "所选支出的图片缺失或无法读取。未修改任何账单。"
                }
                validatedImages.insert(path)
            }
            let nominal: Int64
            let nominalDiscount: Int64
            if entry.currencyCode == "CNY" {
                guard entry.originalAmountMinor == nil, entry.originalDiscountMinor == nil, entry.exchangeRate == nil else { return "原账单的货币换算信息不完整。" }
                nominal = entry.amountMinor
                nominalDiscount = entry.discountMinor
            } else {
                guard let original = entry.originalAmountMinor, original > 0,
                      LedgerCurrency.convert(original, rate: entry.exchangeRate ?? "") == entry.amountMinor else { return "原账单的货币换算信息不完整。" }
                nominal = original
                if hasDiscount {
                    guard let originalDiscount = entry.originalDiscountMinor, entry.foreignExpensePaidMinor != nil else { return "原账单的优惠换算信息不完整。" }
                    nominalDiscount = originalDiscount
                } else {
                    guard entry.originalDiscountMinor == nil else { return "原账单的优惠换算信息不完整。" }
                    nominalDiscount = 0
                }
            }
            if entry.currencyCode == currencyCode { continue }
            let amount: Int64
            if currencyCode == "CNY" { amount = nominal }
            else {
                guard let converted = LedgerCurrency.convert(nominal, rate: rate), converted > 0 else { return "请选择有效汇率，且换算金额须在可保存范围内。" }
                amount = converted
            }
            guard let index = document.entries.firstIndex(where: { $0.id == entry.id && $0.bookID == entry.bookID }) else { return "找不到所选账单。" }
            document.entries[index].priceSearchRepresentation = nil
            document.entries[index].currencyCode = currencyCode
            document.entries[index].amountMinor = amount
            document.entries[index].originalAmountMinor = currencyCode == "CNY" ? nil : nominal
            document.entries[index].exchangeRate = currencyCode == "CNY" ? nil : rate
            if hasDiscount {
                guard let convertedDiscount = currencyCode == "CNY" ? nominalDiscount : LedgerCurrency.convert(nominalDiscount, rate: rate),
                      let net = currencyCode == "CNY" ? nominal - nominalDiscount : LedgerCurrency.convert(nominal - nominalDiscount, rate: rate),
                      convertedDiscount > 0, convertedDiscount <= amount, net >= 0 else {
                    return "优惠折算后须大于零且不超过账单金额。未修改任何账单。"
                }
                document.entries[index].discountMinor = convertedDiscount
                document.entries[index].originalDiscountMinor = currencyCode == "CNY" ? nil : nominalDiscount
                document.schemaVersion = max(document.schemaVersion, 11)
            }
            document.entries[index].updatedAt = now
            changed = true
        }
        guard changed else { return confirmCurrentLedgerRevision() }
        guard accountDocumentFitsAssetTotals(document) else { return "货币修改后的账户余额或资产合计超出支持范围。" }
        do {
            try persistence.save(document)
            storedDocument = document
            publishActiveBookEntries()
            return nil
        } catch { return "批量修改货币失败：" + error.localizedDescription }
    }

    public func updateSplitPayment(_ lines: [EntrySplitDraft], total: Int64, confirming expected: LedgerEntry) -> String? {
        if let error = splitPaymentEditError(confirming: expected) { return error }
        if lines == EntrySplitDraft.editingLines(expected) && total == expected.amountMinor {
            do {
                try persistence.verifyCurrentRevision()
                return nil
            } catch {
                return error.localizedDescription
            }
        }
        guard expected.discountMinor == 0 || expected.splitLines.contains(where: { $0.accountID == expected.discountAccountID }) else {
            return "这笔组合付款的优惠在其他账户，请保留原记录。"
        }
        let draft = makeDraft(kind: .expense, editing: expected.id)
        if let error = draft.applySplitPayment(lines, total: total) { return error }
        return save(draft)
    }

    public func switchSplitPaymentToSingleAccount(_ accountID: UUID?, confirming expected: LedgerEntry) -> String? {
        if let error = splitPaymentEditError(confirming: expected) { return error }
        let draft = makeDraft(kind: .expense, editing: expected.id)
        draft.isSplitPayment = false
        draft.splitLines = []
        selectRecordAccount(accountID, draft: draft)
        return save(draft)
    }

    private func splitPaymentEditError(confirming expected: LedgerEntry) -> String? {
        guard storageUsable, let bookID = activeBookID, expected.bookID == bookID else {
            return "账单所在账本已变化，请重新打开该账单。"
        }
        guard expected.kind == .expense, !expected.splitLines.isEmpty,
              entries.filter({ $0.id == expected.id && $0.bookID == bookID }) == [expected] else {
            return "原组合付款已变化，请重新打开账单后编辑。"
        }
        return nil
    }

    public func removeTransferFee(confirming expected: LedgerEntry) -> String? {
        if expected.originalFeeMinor != nil { return setForeignTransferFee("0", confirming: expected) }
        guard expected.feeMinor > 0 else { return "转账或手续费已变化，请重新打开该账单。" }
        return updateDomesticTransferExtra(0, confirming: expected, isFee: true)
    }

    public func removeTransferDiscount(confirming expected: LedgerEntry) -> String? {
        guard expected.discountMinor > 0 else { return "转账或优惠已变化，请重新打开该账单。" }
        return updateDomesticTransferExtra(0, confirming: expected, isFee: false)
    }

    public func setDomesticTransferExtra(_ text: String, confirming expected: LedgerEntry, isFee: Bool) -> String? {
        guard let amount = Money.parseMinorUnits(text) else {
            return "请输入有效金额，最多两位小数。"
        }
        return updateDomesticTransferExtra(amount, confirming: expected, isFee: isFee)
    }

    private func updateDomesticTransferExtra(_ amount: Int64, confirming expected: LedgerEntry, isFee: Bool) -> String? {
        guard storageUsable, let bookID = activeBookID, expected.bookID == bookID, expected.kind == .transfer else {
            return "账单所在账本已变化，请重新打开该账单。"
        }
        let name = isFee ? "手续费" : "优惠"
        let previousAmount = isFee ? expected.feeMinor : expected.discountMinor
        let previousAccount = isFee ? expected.feeAccountID : expected.discountAccountID
        var document = storedDocument
        let matches = document.entries.indices.filter {
            document.entries[$0].id == expected.id && document.entries[$0].bookID == bookID
        }
        guard matches.count == 1, let index = matches.first, document.entries[index] == expected else {
            return "转账或\(name)已变化，请重新打开该账单。"
        }
        guard expected.currencyCode == "CNY", expected.foreignTransfer == nil,
              expected.originalFeeMinor == nil, expected.originalDiscountMinor == nil else {
            return "此外币转账的\(name)暂不支持此操作。"
        }
        guard !expected.isRecurringOwned, expected.installmentPlanID == nil, expected.installmentTermID == nil,
              expected.installmentComponent == nil, expected.retainedInstallmentContext == nil else {
            return "这笔账单由计划管理，请通过原计划处理。"
        }
        guard isFee || amount <= expected.amountMinor else { return "优惠金额不能超过交易金额。" }
        let postingAccount: UUID?
        if amount == 0 {
            postingAccount = nil
        } else {
            let accountID = (previousAmount > 0 ? previousAccount : nil) ?? expected.fromAccountID
            guard let accountID, document.accounts.contains(where: {
                $0.id == accountID && $0.currencyCode == "CNY" &&
                    ($0.bookID == bookID || $0.sharedAcrossBooks == true || expected.retainsPosting(to: accountID))
            }) else {
                return isFee ? "请选择手续费账户。" : "请选择优惠入账账户。"
            }
            postingAccount = accountID
        }
        if amount == previousAmount && postingAccount == previousAccount {
            do {
                try persistence.withCurrentSnapshot {}
                return nil
            } catch {
                return error.localizedDescription
            }
        }
        if isFee {
            document.entries[index].feeMinor = amount
            document.entries[index].feeAccountID = postingAccount
        } else {
            document.entries[index].discountMinor = amount
            document.entries[index].discountAccountID = postingAccount
        }
        document.entries[index].retainAccountPostings(Set(expected.retainedAccountPostingIDs ?? []))
        document.entries[index].updatedAt = Date()
        guard accountDocumentFitsAssetTotals(document) else {
            return "修改\(name)后的账户余额或资产合计超出支持范围。"
        }
        do {
            try writeLedger(document)
            storedDocument = document
            publishActiveBookEntries()
            return nil
        } catch {
            return "保存\(name)失败：\(error.localizedDescription)"
        }
    }

    public func setForeignTransferFee(_ text: String, confirming expected: LedgerEntry) -> String? {
        guard storageUsable, expected.bookID == activeBookID, expected.kind == .transfer else {
            return "账单所在账本已变化，请重新打开该账单。"
        }
        guard entries.filter({ $0.id == expected.id && $0.bookID == expected.bookID }) == [expected] else {
            return "转账或手续费已变化，请重新打开该账单。"
        }
        guard let nominalFee = Money.parseMinorUnits(text) else { return "手续费金额无效。" }
        if let error = batchEditError(entryIDs: [expected.id]) { return error }
        var document = storedDocument
        guard expected.currencyCode == "USD", let rate = expected.exchangeRate,
              let sourceID = expected.fromAccountID,
              LedgerAccountValuation.supportsBatchCashTransfer(expected, in: document, requiresSelectableAccounts: false),
              let index = document.entries.firstIndex(where: { $0.id == expected.id && $0.bookID == expected.bookID }) else {
            return "转账的原币、手续费或账户信息不完整，无法修改手续费。"
        }
        guard let fee = LedgerCurrency.convert(nominalFee, rate: rate), nominalFee == 0 || fee > 0 else {
            return "手续费折算后须大于零且在可保存范围内。"
        }
        guard nominalFee != (expected.originalFeeMinor ?? 0) else { return confirmCurrentLedgerRevision() }
        document.entries[index].feeMinor = fee
        document.entries[index].feeAccountID = fee > 0 ? (expected.feeAccountID ?? sourceID) : nil
        document.entries[index].originalFeeMinor = fee > 0 ? nominalFee : nil
        document.entries[index].retainAccountPostings(Set(expected.retainedAccountPostingIDs ?? []))
        document.entries[index].updatedAt = Date()
        guard accountDocumentFitsAssetTotals(document) else { return "修改手续费后的账户余额或资产合计超出支持范围。" }
        do {
            try persistence.save(document)
            storedDocument = document
            publishActiveBookEntries()
            return nil
        } catch {
            return "保存手续费失败：" + error.localizedDescription
        }
    }

    public func batchUpdateDate(entryIDs: Set<UUID>, date: Date) -> String? {
        if let error = batchEditError(entryIDs: entryIDs) { return error }
        guard date.timeIntervalSinceReferenceDate.isFinite else { return "请选择有效的日期和时间。" }
        var document = storedDocument
        let now = Date()
        for index in document.entries.indices where document.entries[index].bookID == activeBookID && entryIDs.contains(document.entries[index].id) {
            document.entries[index].date = date
            document.entries[index].updatedAt = now
        }
        guard accountDocumentFitsAssetTotals(document) else { return "批量修改后的账户余额或资产合计超出支持范围。" }
        do {
            try persistence.save(document);storedDocument = document
            publishActiveBookEntries()
            return nil
        }
        catch { return "批量修改失败：\(error.localizedDescription)" }
    }

    public func setRefundIncomeExcluded(refundID: UUID, excluded: Bool) -> String? {
        guard storageUsable else { return "本地数据未能读取，当前不能修改。" }
        var document = storedDocument
        let matches = document.entries.indices.filter {
            document.entries[$0].id == refundID && document.entries[$0].bookID == activeBookID
        }
        guard matches.count == 1, let index = matches.first,
              LedgerRefundIncome.portion(forRefund: document.entries[index], in: document.entries,
                 includesExcluded: true) != nil else { return "该退款收入已不存在。" }
        document.entries[index].refundIncomeExcluded = excluded ? true : nil
        do {
            try writeLedger(document)
            storedDocument = document
            publishActiveBookEntries()
            return nil
        } catch {
            return "修改失败：\(error.localizedDescription)"
        }
    }

    @_spi(RecordEditing) public func writeBatchFields(entryIDs: Set<UUID>, update: (inout LedgerEntry) -> Void) -> String? {
        var document = storedDocument
        let now = Date()
        for index in document.entries.indices
        where document.entries[index].bookID == activeBookID && entryIDs.contains(document.entries[index].id) {
            update(&document.entries[index])
            document.entries[index].updatedAt = now
        }
        do {
            try writeLedger(document)
            storedDocument = document
            publishActiveBookEntries()
            return nil
        } catch {
            return "批量修改失败：\(error.localizedDescription)"
        }
    }

    public func batchUpdateExclusions(entryIDs: Set<UUID>, excludeIncomeExpense: Bool?, excludeBudget: Bool?) -> String? {
        if let error = batchEditError(entryIDs: entryIDs) { return error }
        guard excludeIncomeExpense != nil || excludeBudget != nil else { return "请选择要修改的统计选项。" }
        guard entries.filter({ entryIDs.contains($0.id) }).allSatisfy({ $0.kind == .expense || $0.kind == .income }) else {
            return "批量统计设置目前仅支持收入和支出。"
        }
        return writeBatchFields(entryIDs: entryIDs) { entry in
            if let excludeIncomeExpense { entry.excludeFromIncomeExpense = excludeIncomeExpense }
            if let excludeBudget { entry.excludeFromBudget = excludeBudget }
        }
    }

    public func batchUpdateCategory(entryIDs: Set<UUID>, categoryID: UUID) -> String? {
        if let error = batchEditError(entryIDs: entryIDs) { return error }
        guard let category = categories.first(where: {
            $0.id == categoryID && $0.bookID == activeBookID && !$0.isArchived
                && ($0.kind == .expense || $0.kind == .income)
        }) else { return "请选择当前账本中未归档的收支分类。" }
        if let parentID = category.parentID,
           !categories.contains(where: { $0.id == parentID && !$0.isArchived }) {
            return "分类的上级已归档或不存在。"
        }
        guard entries.filter({ entryIDs.contains($0.id) }).allSatisfy({ $0.kind == category.kind }) else {
            return "所选流水须全部为同一收支类型，且与目标分类类型一致。"
        }
        return writeBatchFields(entryIDs: entryIDs) { entry in
            entry.categoryID = category.id
            entry.category = category.name
            for lineIndex in entry.splitLines.indices {
                entry.splitLines[lineIndex].categoryID = category.id
                entry.splitLines[lineIndex].category = category.name
            }
        }
    }

    public func batchUpdateTag(entryIDs: Set<UUID>, tagID: UUID, adding: Bool) -> String? {
        if let error = batchEditError(entryIDs: entryIDs) { return error }
        guard tags.contains(where: { $0.id == tagID && $0.isAvailable(in: activeBookID) }) else { return "请选择当前账本中的标签。" }
        return writeBatchFields(entryIDs: entryIDs) { entry in
            if adding {
                if !entry.tagIDs.contains(tagID) { entry.tagIDs.append(tagID) }
            } else {
                entry.tagIDs.removeAll { $0 == tagID }
            }
        }
    }

    public func batchUpdateNotes(entryIDs: Set<UUID>, note: String) -> String? {
        if let error = batchEditError(entryIDs: entryIDs) { return error }
        let normalized = note.trimmingCharacters(in: .whitespacesAndNewlines)
        return writeBatchFields(entryIDs: entryIDs) { $0.note = normalized }
    }

    public func batchUpdateTags(entryIDs: Set<UUID>, tagIDs: Set<UUID>, adding: Bool) -> String? {
        if let error = batchEditError(entryIDs: entryIDs) { return error }
        guard !tagIDs.isEmpty, tagIDs.allSatisfy({ id in tags.contains { $0.id == id && $0.isAvailable(in: activeBookID) && $0.isArchived != true } }) else { return "请选择当前账本中未归档的标签。" }
        return writeBatchFields(entryIDs: entryIDs) { entry in
            if adding {
                entry.tagIDs.append(contentsOf: tagIDs.subtracting(entry.tagIDs).sorted { $0.uuidString < $1.uuidString })
            } else {
                entry.tagIDs.removeAll { tagIDs.contains($0) }
            }
        }
    }

    public func batchMarkRecords(entryIDs: Set<UUID>, excludeIncomeExpense: Bool, excludeBudget: Bool, pendingReimbursement: Bool) -> String? {
        if let error = batchEditError(entryIDs: entryIDs) { return error }
        guard entries.filter({ entryIDs.contains($0.id) }).allSatisfy({ ($0.kind == .expense || $0.kind == .income) && (!pendingReimbursement || $0.kind == .expense) }) else { return "请选择可标记的收支记录；待报销仅适用于支出。" }
        if pendingReimbursement, entries.filter({ entryIDs.contains($0.id) }).contains(where: { entry in accounts.contains { $0.id == entry.accountID && $0.currencyCode != "CNY" } }) { return "外币账户的报销流程尚未开放。" }
        guard excludeIncomeExpense || excludeBudget || pendingReimbursement else { return nil }
        return writeBatchFields(entryIDs: entryIDs) { entry in
            if excludeIncomeExpense { entry.excludeFromIncomeExpense = true }
            if excludeBudget { entry.excludeFromBudget = true }
            if pendingReimbursement {
                entry.isReimbursable = true
                entry.reimbursementStatus = .pending
                entry.reimbursementAmountMinor = 0
            }
        }
    }

    public var importHistory: [LedgerImportHistory] {
        guard let activeBookID else { return [] }
        return (storedDocument.importHistory ?? []).filter { $0.bookID == activeBookID }
            .sorted { $0.createdAt > $1.createdAt }
    }

    public func deleteImportHistory(_ expected: LedgerImportHistory, deleteBills: Bool) -> String? {
        guard storageUsable, let bookID = activeBookID, expected.bookID == bookID,
              let history = storedDocument.importHistory,
              history.filter({ $0.id == expected.id }) == [expected] else {
            return "导入记录已变化或不属于当前账本，请重新打开。"
        }
        var document = storedDocument
        if deleteBills {
            let requested = Set(expected.entryIDs)
            let selected = document.entries.filter { requested.contains($0.id) }
            guard selected.allSatisfy({ $0.bookID == bookID }),
                  Set(selected.map(\.id)).count == selected.count else {
                return "导入账单已跨账本移动或编号冲突，请逐笔处理。"
            }
            let ids = Set(selected.map(\.id))
            guard selected.allSatisfy({ !$0.isRecurringOwned && $0.installmentPlanID == nil && $0.installmentTermID == nil && $0.installmentComponent == nil && $0.retainedInstallmentContext == nil }) else {
                return "导入账单已关联计划，请先在计划中处理。"
            }
            for entry in document.entries {
                let references = entry.claimSourceIDs.union(entry.sourceExpenseID.map { [$0] } ?? [])
                    .union(entry.reimbursementAdjustmentReceiptID.map { [$0] } ?? [])
                if ids.contains(entry.id) {
                    guard references.isSubset(of: ids) else { return "导入账单关联了批次之外的流水，请先处理关联。" }
                } else if !references.isDisjoint(with: ids) {
                    return "其他流水关联了导入账单，请先处理关联。"
                }
            }
            guard !(document.importHistory ?? []).contains(where: { $0.id != expected.id && !Set($0.entryIDs).isDisjoint(with: ids) }) else {
                return "其他导入记录引用了这些账单，请先处理重叠记录。"
            }
            document.entries.removeAll { ids.contains($0.id) }
            guard LedgerAccountValuation.validationError(in: document) == nil, accountDocumentFitsAssetTotals(document) else {
                return "删除后的账户余额或资产合计超出支持范围。"
            }
        }
        document.importHistory?.removeAll { $0.id == expected.id }
        do {
            try writeLedger(document, historyAction: .delete(expected.id))
            storedDocument = document
            publishActiveBook(bookID)
            return nil
        } catch { return "删除导入记录失败：\(error.localizedDescription)" }
    }

    public func batchDeleteRecords(entryIDs: Set<UUID>) -> String? {
        if let error = batchEditError(entryIDs: entryIDs) { return error }
        var document = storedDocument
        document.entries.removeAll { $0.bookID == activeBookID && entryIDs.contains($0.id) }
        guard accountDocumentFitsAssetTotals(document) else { return "批量删除后的账户余额或资产合计超出支持范围。" }
        do {
            try persistence.save(document);storedDocument = document
            publishActiveBookEntries()
            return nil
        }
        catch { return "批量删除失败：\(error.localizedDescription)" }
    }

    func exportBackup(to destination: URL) -> String? {
        guard storageUsable && filterStorageUsable && templateStorageUsable && assetGroupOrderStorageUsable else {
            return "账本、筛选、模板或分组顺序读取失败，未生成完整备份。"
        }
        // A complete backup must preserve the saved ledger independently of the active book's display state.
        let document = storedDocument
        let templateWarnings = LedgerBackupInspector.templateWarnings(savedRecordTemplates, in: document)
        guard templateWarnings.isEmpty else {
            return "模板关联检查未通过，未生成备份：\n" + templateWarnings.joined(separator: "\n")
        }
        do {
            try persistence.withCurrentSnapshot {
                try filterPersistence.verifySnapshot(savedFilters)
                try verifyRecordTemplateSnapshot()
                try writeBackup(of: document, to: destination)
            }
            return nil
        } catch {
            return "备份未保存：\(error.localizedDescription)"
        }
    }

    private func writeBackup(of document: LedgerDocument, to destination: URL) throws {
        if let error = preferences.lastErrorMessage {
            throw NSError(domain: "ApolloCost.Preferences", code: 1,
                userInfo: [NSLocalizedDescriptionKey: error])
        }
        let assets = try LedgerBackupAssets.capture(snapshot: document.entries.flatMap(\.attachmentPaths),
            directory: fileURL.deletingLastPathComponent())
        let groups = try verifiedAssetGroupOrder()
        var preferenceSnapshot: LedgerLocalPreferenceSnapshot
        if let local = preferences as? LedgerFilePreferences { preferenceSnapshot = try local.snapshot() }
        else { preferenceSnapshot = try LedgerLocalPreferenceSnapshot.capture(readValue: { preferences.object(forKey: $0) }) }
        preferenceSnapshot.automaticRecurringExecution = nil
        let backup = LedgerBackupDocument(format: "ApolloCostBackup", schemaVersion: LedgerBackupDocument.currentSchemaVersion,
            createdAt: Date(), ledger: document, filters: savedFilters, templates: savedRecordTemplates,
            supplement: LedgerBackupSupplement(attachments: assets, assetGroupOrder: groups, preferences: preferenceSnapshot))
        try LedgerBackupExporter.write(backup, to: destination)
    }

    func exportExcel(to destination: URL) -> String? {
        guard storageUsable else { return "账本读取失败，无法导出。" }
        do {
            try persistence.withCurrentSnapshot {
                try LedgerExcelExporter.write(documentByReplacingActiveBook(), to: destination)
            }
            return nil
        } catch {
            return "Excel 未保存：\(error.localizedDescription)"
        }
    }

    public func saveFilter(_ preset: LedgerFilterPreset) -> String? {
        guard storageUsable, filterStorageUsable else { return filterStorageMessage ?? "本地数据未能读取，不能保存筛选方案。" }
        if let error = validateFilter(preset) { return error }
        var normalized = preset
        normalized.name = preset.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.name.isEmpty else { return "请输入筛选方案名称。" }
        guard !savedFilters.contains(where: {
            $0.bookID == normalized.bookID && $0.id != normalized.id
                && $0.name.localizedCaseInsensitiveCompare(normalized.name) == .orderedSame
        }) else { return "当前账本已有同名筛选方案。" }
        var updated = savedFilters
        if let index = updated.firstIndex(where: { $0.id == normalized.id }) {
            guard updated[index].bookID == normalized.bookID else { return "筛选方案不属于当前账本。" }
            updated[index] = normalized
        } else { updated.append(normalized) }
        do { try persistFilters(updated); return nil }
        catch { return "保存筛选方案失败：\(error.localizedDescription)" }
    }

    public func deleteFilter(_ presetID: UUID) -> String? {
        guard storageUsable, filterStorageUsable else { return filterStorageMessage ?? "本地数据未能读取，不能删除筛选方案。" }
        guard savedFilters.contains(where: { $0.id == presetID && $0.bookID == activeBookID }) else { return "找不到当前账本的筛选方案。" }
        do { try persistFilters(savedFilters.filter { $0.id != presetID }); return nil }
        catch { return "删除筛选方案失败：\(error.localizedDescription)" }
    }

    private func persistFilters(_ updated: [LedgerFilterPreset]) throws {
        try persistence.withCurrentSnapshot(exclusive: true) {
            try filterPersistence.verifySnapshot(savedFilters)
            try filterPersistence.save(updated)
        }
        savedFilters = updated
    }

    public func transferDisplayTitle(_ entry: LedgerEntry) -> String {
        guard entry.kind == .transfer else { return entry.category }
        let from = accountForHistoricalDisplay(entry.fromAccountID)?.displayType
        let to = accountForHistoricalDisplay(entry.toAccountID)?.displayType
        if from?.id == "其他应付" { return "增加债务" }
        if to?.id == "其他应收" { return "增加债权" }
        if from?.id == "借入" { return "借入" }
        if to?.id == "借出" { return "借出" }
        if to?.usesDebtBalance == true { return "还款" }
        if from?.kind == .loan && from?.usesDebtBalance == false { return "收款" }
        return "转账"
    }

    public func relatedAccountIDs(for entry: LedgerEntry) -> Set<UUID> {
        entry.referencedAccountIDs
    }

    public var searchDocument: LedgerDocument { documentByReplacingActiveBook() }

    public func filterEntries(_ input: [LedgerEntry], query: String, kind: EntryKind?, accountID: UUID?, period: EntryDateFilter, categoryID: UUID? = nil, tagID: UUID? = nil, customStart: Date? = nil, customEnd: Date? = nil, amountQuery: String = "", referenceDate: Date = Date(), calendar: Calendar = .current) -> [LedgerEntry] {
        let range: DateInterval?
        switch period {
        case .all: range = nil
        case .currentMonth: range = calendar.dateInterval(of: .month, for: referenceDate)
        case .previousMonth:
            range = calendar.date(byAdding: .month, value: -1, to: referenceDate)
                .flatMap { calendar.dateInterval(of: .month, for: $0) }
        case .currentYear: range = calendar.dateInterval(of: .year, for: referenceDate)
        case .custom:
            if let customStart, let customEnd {
                let first = calendar.startOfDay(for: customStart)
                let last = calendar.startOfDay(for: customEnd)
                if first <= last, let endExclusive = calendar.date(byAdding: .day, value: 1, to: last) {
                    range = DateInterval(start: first, end: endExclusive)
                } else { range = nil }
            } else { range = nil }
        }
        if period != .all && range == nil { return [] }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let amountNeedle = amountQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let categoryIDs = categoryID.map { selected in
            Set([selected] + categories.filter { $0.parentID == selected }.map(\.id))
        }
        return input.filter { entry in
            if let kind, entry.kind != kind { return false }
            let ids = relatedAccountIDs(for: entry)
            if let accountID, !ids.contains(accountID) { return false }
            if let range, !(entry.date >= range.start && entry.date < range.end) { return false }
            if let categoryIDs {
                let entryCategories = [entry.categoryID].compactMap { $0 } + entry.splitLines.compactMap(\.categoryID)
                if !entryCategories.contains(where: categoryIDs.contains) { return false }
            }
            if let tagID, !entry.tagIDs.contains(tagID) { return false }
            if !amountNeedle.isEmpty {
                let magnitude = entry.amountMinor.magnitude
                let cents = magnitude % 100
                let amount = "\(entry.amountMinor < 0 ? "-" : "")\(magnitude / 100).\(cents < 10 ? "0" : "")\(cents)"
                if !amount.contains(amountNeedle) { return false }
            }
            guard !trimmed.isEmpty else { return true }
            let fields = [entryTitle(entry), entry.category, entry.note] + ids.map { accountName($0) }
            return fields.contains { $0.localizedCaseInsensitiveContains(trimmed) }
        }
    }

    public var sortedEntries: [LedgerEntry] {
        entries.sorted { $0.date > $1.date }
    }

    public var totalBalanceMinor: Int64 {
        accounts
            .filter { $0.includesInAssets != false && ($0.visibleInAllBooks == true || $0.sharedAcrossBooks != true || $0.bookID == activeBookID) }
            .reduce(Int64(0)) { $0 + assetBalanceMinor(for: $1.id) }
    }

    public var totalAssetsMinor: Int64 {
        accounts.filter { $0.includesInAssets != false && ($0.visibleInAllBooks == true || $0.sharedAcrossBooks != true || $0.bookID == activeBookID) }.reduce(Int64(0)) { total, account in
            total + max(0, assetBalanceMinor(for: account.id))
        }
    }

    public var totalLiabilitiesMinor: Int64 {
        accounts.filter { $0.includesInAssets != false && ($0.visibleInAllBooks == true || $0.sharedAcrossBooks != true || $0.bookID == activeBookID) }.reduce(Int64(0)) { total, account in
            let balance = assetBalanceMinor(for: account.id)
            return total + (balance < 0 ? -balance : 0)
        }
    }

    public func assetTotals(asOf cutoff: Date) -> (net: Int64, assets: Int64, liabilities: Int64) {
        accounts.filter { $0.includesInAssets != false && ($0.visibleInAllBooks == true || $0.sharedAcrossBooks != true || $0.bookID == activeBookID) }.reduce((net: Int64(0), assets: Int64(0), liabilities: Int64(0))) { result, account in
            let balance = assetBalanceMinor(for: account.id, asOf: cutoff)
            return (result.net + balance, result.assets + max(0, balance), result.liabilities + (balance < 0 ? -balance : 0))
        }
    }

    // HL: additive, read-only display adapters. They deliberately do not alter
    // accounts, selectableAccounts, publishActiveBook, or any write API.
    private func assetDisplayDocument() -> LedgerDocument? {
        guard storageUsable, let activeBookID else { return nil }
        let document = documentByReplacingActiveBook()
        guard document.books.contains(where: { $0.id == activeBookID && !$0.isArchived }) else { return nil }
        return document
    }

    public func assetDisplayAccounts(options: LedgerAssetOwnerOptions,
                              includesArchived: Bool = false,
                              showsHidden: Bool? = nil) -> [LedgerAccount] {
        guard let document = assetDisplayDocument() else { return [] }
        let hiddenVisible = showsHidden ?? showsHiddenAccountsAndBills
        return document.accounts.enumerated().filter { item in
            let account = item.element
            return (hiddenVisible || !account.isHidden) && LedgerAssetOwnerDisplay.includes(
                ownerBookID: LedgerAssetOwnerDisplay.ownerBookID(
                    bookID: account.bookID, visibleInAllBooks: account.visibleInAllBooks),
                isArchived: account.isArchived, activeBookID: activeBookID,
                options: options, includesArchived: includesArchived)
        }.sorted {
            $0.element.sortOrder == $1.element.sortOrder
                ? $0.offset < $1.offset : $0.element.sortOrder < $1.element.sortOrder
        }.map(\.element)
    }

    /// Lookup is still bounded by the owner predicate. Hidden/archived history
    /// may be read explicitly; this is not a record-selectability grant.
    public func assetDisplayAccount(id: UUID, options: LedgerAssetOwnerOptions,
                             includesArchived: Bool = true) -> LedgerAccount? {
        assetDisplayAccounts(options: options, includesArchived: includesArchived,
                             showsHidden: true).first { $0.id == id }
    }

    /// Read-only native balance of a display candidate, including another
    /// book's private account when owner filtering is off. Posting is delegated
    /// to the unchanged accountBalance(after:...accountContext:) implementation.
    public func assetDisplayBalanceMinor(for accountID: UUID, options: LedgerAssetOwnerOptions,
                                  asOf cutoff: Date? = nil) -> Int64? {
        guard let document = assetDisplayDocument(),
              let account = assetDisplayAccount(id: accountID, options: options) else { return nil }
        let actual = assetDisplayActualBalance(account, in: document, asOf: cutoff)
        let plans = document.installmentPlans ?? []
        guard plans.contains(where: {
            $0.creditAccountID == accountID && LedgerInstallmentDomain.hasNonDefaultDebtSettings($0)
        }) else { return actual }
        do {
            let virtualDebt = try LedgerInstallmentDomain.virtualDebtMinor(
                for: plans, accountID: accountID,
                entries: LedgerInstallmentLedger.entrySnapshots(in: document), asOf: cutoff)
            let (value, overflow) = actual.subtractingReportingOverflow(virtualDebt)
            return overflow || value == Int64.min ? nil : value
        } catch { return nil }
    }

    public func assetDisplayBaseBalanceMinor(for accountID: UUID, options: LedgerAssetOwnerOptions,
                                      asOf cutoff: Date? = nil) -> Int64? {
        guard let account = assetDisplayAccount(id: accountID, options: options),
              let native = assetDisplayBalanceMinor(for: accountID, options: options, asOf: cutoff) else { return nil }
        return LedgerAccountValuation.baseMinor(native, account: account)
    }

    /// Outstanding principal in the chosen display scope. Archiving keeps the
    /// contract in this total unless its asset participation is also disabled.
    public func borrowContractSummary(typeID: String, options: LedgerAssetOwnerOptions,
                                      asOf cutoff: Date? = nil) -> (amountMinor: Int64?, unavailableReason: String?) {
        guard typeID == "借入" || typeID == "借出", assetDisplayDocument() != nil else {
            return (nil, "当前账本的借贷汇总暂不可用")
        }
        let contracts = assetDisplayAccounts(options: options, includesArchived: true, showsHidden: true)
            .filter { $0.displayType.id == typeID }
        guard !contracts.contains(where: \.isHidden) else {
            return (nil, "包含隐藏账户，汇总暂不可用")
        }
        var total: Int64 = 0
        for account in contracts where account.includesInAssets != false {
            guard let value = assetDisplayBaseBalanceMinor(for: account.id, options: options, asOf: cutoff) else {
                return (nil, "当前合同估值暂不可用")
            }
            guard typeID == "借入" ? value < 0 : value > 0 else { continue }
            guard value != Int64.min else { return (nil, "金额超出支持范围") }
            let sum = total.addingReportingOverflow(abs(value))
            guard !sum.overflow else { return (nil, "金额超出支持范围") }
            total = sum.partialValue
        }
        return (total, nil)
    }

    /// Preserve the pre-existing summary's archive/hidden counting convention;
    /// this candidate changes only the owner predicate. List/manager archive
    /// state remains explicit in assetDisplayAccounts. Hidden loan totals keep
    /// the earlier GX unavailable policy in their own consumer.
    public func assetDisplayTotals(options: LedgerAssetOwnerOptions,
                            asOf cutoff: Date? = nil) -> (net: Int64, assets: Int64, liabilities: Int64)? {
        guard assetDisplayDocument() != nil else { return nil }
        let members = assetDisplayAccounts(options: options, includesArchived: true,
                                          showsHidden: true).filter { $0.includesInAssets != false }
        var net: Int64 = 0, assets: Int64 = 0, liabilities: Int64 = 0
        for account in members {
            guard let value = assetDisplayBaseBalanceMinor(for: account.id, options: options, asOf: cutoff) else { return nil }
            let sum = net.addingReportingOverflow(value)
            guard !sum.overflow else { return nil }; net = sum.partialValue
            if value > 0 {
                let sum = assets.addingReportingOverflow(value)
                guard !sum.overflow else { return nil }; assets = sum.partialValue
            } else if value < 0 {
                guard value != Int64.min else { return nil }
                let sum = liabilities.addingReportingOverflow(-value)
                guard !sum.overflow else { return nil }; liabilities = sum.partialValue
            }
        }
        return (net, assets, liabilities)
    }

    /// An opening balance is a snapshot: on its calendar day, postings already
    /// recorded at the snapshot are included in that balance. New postings
    /// recorded afterwards must still count even when their selected day was
    /// stored at midnight. Other days retain their existing business date.
    private func accountPostingDate(_ entry: LedgerEntry, for account: LedgerAccount) -> Date? {
        if Calendar.current.isDate(entry.date, inSameDayAs: account.openingBalanceDate) {
            return entry.createdAt >= account.openingBalanceDate ? entry.createdAt : nil
        }
        return entry.date >= account.openingBalanceDate ? entry.date : nil
    }

    private func accountOrderedEntries(_ entries: [LedgerEntry], for account: LedgerAccount) -> [LedgerEntry] {
        let keyed = entries.enumerated().map { item in
            (offset: item.offset, entry: item.element,
             date: accountPostingDate(item.element, for: account) ?? item.element.date)
        }
        return keyed.sorted {
            if $0.date != $1.date { return $0.date < $1.date }
            if $0.entry.createdAt != $1.entry.createdAt { return $0.entry.createdAt < $1.entry.createdAt }
            return $0.offset < $1.offset
        }.map(\.entry)
    }

    public func assetDisplayLedgerRows(for accountID: UUID, options: LedgerAssetOwnerOptions) -> [AccountLedgerRow] {
        guard let document = assetDisplayDocument(),
              let account = assetDisplayAccount(id: accountID, options: options) else { return [] }
        let input = assetDisplayEntries(for: account, in: document)
        let ordered = accountOrderedEntries(input, for: account)
        var running = account.nativeOpeningBalanceMinor
        var rows: [AccountLedgerRow] = []
        for entry in ordered where !entry.isReimbursementAdjustment && relatedAccountIDs(for: entry).contains(accountID) {
            let next = accountPostingDate(entry, for: account) != nil
                ? accountBalance(after: entry, accountID: accountID, previous: running, accountContext: account) : running
            let change = next.subtractingReportingOverflow(running)
            rows.append(AccountLedgerRow(entry: entry, balance: next,
                                         change: change.overflow ? nil : change.partialValue))
            running = next
        }
        return rows.reversed()
    }

    private func assetDisplayEntries(for account: LedgerAccount, in document: LedgerDocument) -> [LedgerEntry] {
        account.sharedAcrossBooks == true ? document.entries
            : document.entries.filter { $0.bookID == account.bookID || $0.retainsPosting(to: account.id) }
    }

    private func assetDisplayActualBalance(_ account: LedgerAccount, in document: LedgerDocument,
                                            asOf cutoff: Date?) -> Int64 {
        if let cutoff, account.openingBalanceDate >= cutoff { return 0 }
        let eligible = assetDisplayEntries(for: account, in: document).filter { entry in
            guard let posting = accountPostingDate(entry, for: account) else { return false }
            return cutoff == nil || posting < cutoff!
        }
        let ordered = accountOrderedEntries(eligible, for: account)
        return ordered.reduce(account.nativeOpeningBalanceMinor) { balance, entry in
            return accountBalance(after: entry, accountID: account.id, previous: balance, accountContext: account)
        }
    }

    /// Read-only account display balance. `balanceMinor` remains the actual
    /// ledger projection used by writes, repayments, and balance adjustments.
    /// A nil result means the account or installment projection cannot be
    /// safely displayed; callers should show a placeholder rather than a real
    /// balance that omits virtual debt.
    public func displayBalanceMinor(for accountID: UUID, asOf cutoff: Date? = nil) -> Int64? {
        guard storageUsable else { return nil }
        let document = documentByReplacingActiveBook()
        guard let account = document.accounts.first(where: { $0.id == accountID }) else { return nil }
        let actualBalance = accounts.contains(where: { $0.id == accountID })
            ? balanceMinor(for: accountID, asOf: cutoff)
            : assetDisplayActualBalance(account, in: document, asOf: cutoff)
        let plans = document.installmentPlans ?? []
        guard plans.contains(where: {
            $0.creditAccountID == accountID && LedgerInstallmentDomain.hasNonDefaultDebtSettings($0)
        }) else { return actualBalance }
        do {
            let virtualDebt = try LedgerInstallmentDomain.virtualDebtMinor(
                for: plans, accountID: accountID,
                entries: LedgerInstallmentLedger.entrySnapshots(in: document), asOf: cutoff
            )
            let (displayBalance, overflow) = actualBalance.subtractingReportingOverflow(virtualDebt)
            guard !overflow, displayBalance != Int64.min else { return nil }
            return displayBalance
        } catch {
            return nil
        }
    }

    /// Read-only display balance converted to the ledger's base currency.
    public func displayAssetBalanceMinor(for accountID: UUID, asOf cutoff: Date? = nil) -> Int64? {
        let document = documentByReplacingActiveBook()
        guard let account = document.accounts.first(where: { $0.id == accountID }),
              let native = displayBalanceMinor(for: accountID, asOf: cutoff) else { return nil }
        return LedgerAccountValuation.baseMinor(native, account: account)
    }

    public func displayAssetTotals(asOf cutoff: Date? = nil) -> (net: Int64, assets: Int64, liabilities: Int64)? {
        let members = accounts.filter {
            $0.includesInAssets != false &&
                ($0.visibleInAllBooks == true || $0.sharedAcrossBooks != true || $0.bookID == activeBookID)
        }
        var net: Int64 = 0
        var assets: Int64 = 0
        var liabilities: Int64 = 0
        for account in members {
            guard let balance = displayAssetBalanceMinor(for: account.id, asOf: cutoff) else { return nil }
            let (nextNet, netOverflow) = net.addingReportingOverflow(balance)
            guard !netOverflow else { return nil }
            net = nextNet
            if balance > 0 {
                let (nextAssets, overflow) = assets.addingReportingOverflow(balance)
                guard !overflow else { return nil }
                assets = nextAssets
            } else if balance < 0 {
                guard balance != Int64.min else { return nil }
                let (nextLiabilities, overflow) = liabilities.addingReportingOverflow(-balance)
                guard !overflow else { return nil }
                liabilities = nextLiabilities
            }
        }
        return (net, assets, liabilities)
    }

    public var displayTotalBalanceMinor: Int64? { displayAssetTotals()?.net }
    public var displayTotalAssetsMinor: Int64? { displayAssetTotals()?.assets }
    public var displayTotalLiabilitiesMinor: Int64? { displayAssetTotals()?.liabilities }

    public func categoryBudgetSpentMinor(categoryID: UUID, for date: Date, calendar: Calendar = .current) -> Int64 {
        guard categories.contains(where: { $0.id == categoryID && $0.kind == .expense }) else { return 0 }
        let ids = Set([categoryID] + categories.filter { $0.parentID == categoryID }.map(\.id))
        return calculateBudgetSpent(for: date, calendar: calendar, categoryIDs: ids, includesFees: false)
    }

    public func setCategoryBudget(categoryID: UUID, amountText: String) -> String? {
        guard storageUsable, let activeBookID else { return "本地数据未能安全读取，不能保存预算。" }
        let text = amountText.trimmingCharacters(in: .whitespacesAndNewlines)
        let category = categories.first(where: { $0.id == categoryID && $0.bookID == activeBookID && $0.kind == .expense })
        let amount: Int64?
        if text.isEmpty {
            guard category != nil || activeBook?.categoryBudgets?.contains(where: { $0.categoryID == categoryID }) == true else {
                return "找不到该分类预算。"
            }
            amount = nil
        }
        else {
            guard let category else { return "请选择当前账本的支出分类。" }
            guard !category.isArchived,
                  category.parentID == nil || categories.contains(where: { $0.id == category.parentID && !$0.isArchived }) else {
                return "已归档分类不能新增或修改预算，可清空已有预算。"
            }
            guard let parsed = Money.parseMinorUnits(text) else { return "预算须为非负金额，最多两位小数。" }
            amount = parsed
        }
        return updateBudgetBook(failurePrefix: "保存分类预算失败：") { book in
            var budgets = book.categoryBudgets ?? []
            budgets.removeAll { $0.categoryID == categoryID }
            if let amount { budgets.append(LedgerCategoryBudget(categoryID: categoryID, amountMinor: amount)) }
            book.categoryBudgets = budgets.isEmpty ? nil : budgets
        }
    }

    public func budgetSpentMinor(for date: Date, calendar: Calendar = .current) -> Int64 {
        budgetSpentMinor(cycle: .month, for: date, calendar: calendar)
    }

    public func budgetAmount(cycle: LedgerBudgetCycle, for date: Date, calendar: Calendar = .current) -> Int64? {
        budgetSnapshot(cycle: cycle, for: date, calendar: calendar).totalMinor
    }

    public func categoryBudgetAmount(_ categoryID: UUID, cycle: LedgerBudgetCycle, for date: Date, calendar: Calendar = .current) -> Int64? {
        budgetSnapshot(cycle: cycle, for: date, calendar: calendar).categories.first(where: { $0.categoryID == categoryID })?.amountMinor
    }

    private func budgetSnapshot(cycle: LedgerBudgetCycle, for date: Date, defaultsOnly: Bool = false, latestDefault: Bool = false, calendar: Calendar) -> LedgerPeriodBudget {
        let key = cycle.key(for: date, calendar: calendar, rules: periodRules)
        let records = activeBook?.periodBudgets ?? []
        if !defaultsOnly, let record = records.first(where: { $0.cycle == cycle && $0.periodKey == key }) { return record }
        let defaults = records.filter { $0.cycle == cycle && $0.periodKey.hasPrefix("default") }.sorted { $0.periodKey > $1.periodKey }
        if let record = latestDefault ? defaults.first : (defaults.first(where: { String($0.periodKey.dropFirst("default:".count)) <= key }) ?? defaults.last) { return record }
        return LedgerPeriodBudget(cycle: cycle, periodKey: key, totalMinor: cycle == .month ? activeBook?.monthlyBudgetMinor : nil, categories: cycle == .month ? activeBook?.categoryBudgets ?? [] : [])
    }

    public func budgetSpentMinor(cycle: LedgerBudgetCycle, for date: Date, categoryID: UUID? = nil, calendar: Calendar = .current) -> Int64 {
        guard let interval = cycle.interval(containing: date, calendar: calendar, rules: periodRules) else { return 0 }
        let ids = categoryID.map { selected in Set([selected] + categories.filter { $0.parentID == selected }.map(\.id)) }
        let snapshot = budgetSnapshot(cycle: cycle, for: date, calendar: calendar)
        let excluded = Set(categories.filter { budgetCategoryExcluded($0.id, in: snapshot) }.map(\.id))
        return calculateBudgetSpent(in: interval, categoryIDs: ids, includesFees: categoryID == nil, excludedCategoryIDs: excluded)
    }

    public func setBudget(amountText: String, cycle: LedgerBudgetCycle, for date: Date, categoryID: UUID? = nil, calendar: Calendar = .current) -> String? {
        let text = amountText.trimmingCharacters(in: .whitespacesAndNewlines)
        let amount = text.isEmpty ? nil : Money.parseMinorUnits(text)
        guard text.isEmpty || amount != nil else { return "预算须为非负金额，最多两位小数。" }
        let key = cycle.key(for: date, calendar: calendar, rules: periodRules)
        guard !key.isEmpty else { return "无法确定预算周期。" }
        if let categoryID {
            guard categories.contains(where: { category in category.id == categoryID && category.bookID == activeBookID && category.kind == .expense && !category.isArchived && (category.parentID == nil || categories.contains(where: { $0.id == category.parentID && !$0.isArchived })) }) else { return "请选择当前账本可用的支出分类。" }
            guard !isBudgetCategoryExcluded(categoryID, cycle: cycle, for: date, calendar: calendar) else { return "该分类已设为不计入预算" }
        }
        let inherited = budgetSnapshot(cycle: cycle, for: date, calendar: calendar)
        let roots = categories.filter { $0.kind == .expense && $0.parentID == nil && !$0.isArchived }
        if let categoryID, let category = roots.first(where: { $0.id == categoryID }) {
            let children = Set(categories.filter { $0.parentID == category.id && !$0.isArchived }.map(\.id))
            guard let sum = checkedBudgetSum(children, in: inherited) else { return "合计预算超出支持范围。" }
            guard (amount ?? 0) >= sum else { return "总预算不能小于二级分类预算之和" }
        } else if categoryID == nil {
            guard let sum = checkedBudgetSum(Set(roots.map(\.id)), in: inherited) else { return "合计预算超出支持范围。" }
            guard (amount ?? 0) >= sum else { return "总预算不能小于分类预算之和" }
        }
        var record = inherited
        record.periodKey = key
        if let categoryID {
            record.categories.removeAll { $0.categoryID == categoryID }
            if let amount { record.categories.append(LedgerCategoryBudget(categoryID: categoryID, amountMinor: amount)) }
            for parent in roots {
                let children = Set(categories.filter { $0.parentID == parent.id && !$0.isArchived }.map(\.id))
                guard let sum = checkedBudgetSum(children, in: record) else { return "合计预算超出支持范围。" }
                if sum > (record.categories.first(where: { $0.categoryID == parent.id })?.amountMinor ?? 0) {
                    record.categories.removeAll { $0.categoryID == parent.id }
                    record.categories.append(LedgerCategoryBudget(categoryID: parent.id, amountMinor: sum))
                }
            }
            guard let sum = checkedBudgetSum(Set(roots.map(\.id)), in: record) else { return "合计预算超出支持范围。" }
            if sum > (record.totalMinor ?? 0) { record.totalMinor = sum }
        } else { record.totalMinor = amount }
        return updateBudgetBook { book in
            var records = book.periodBudgets ?? []
            records.removeAll { $0.cycle == cycle && $0.periodKey == key }
            records.append(record)
            book.periodBudgets = records.isEmpty ? nil : records
        }
    }

    private func checkedBudgetSum(_ categoryIDs: Set<UUID>, in record: LedgerPeriodBudget) -> Int64? {
        var total: Int64 = 0
        var seen: Set<UUID> = []
        for value in record.categories where categoryIDs.contains(value.categoryID) {
            if budgetCategoryExcluded(value.categoryID, in: record) { continue }
            guard value.amountMinor >= 0, seen.insert(value.categoryID).inserted else { return nil }
            let (next, overflow) = total.addingReportingOverflow(value.amountMinor)
            guard !overflow else { return nil }
            total = next
        }
        return total
    }

    public func useBudgetAsDefault(cycle: LedgerBudgetCycle, for date: Date, calendar: Calendar = .current) -> String? {
        let key = cycle.key(for: date, calendar: calendar, rules: periodRules)
        guard !key.isEmpty else { return "无法确定预算周期。" }
        var snapshot = budgetSnapshot(cycle: cycle, for: date, calendar: calendar)
        snapshot.periodKey = "default:" + key
        return updateBudgetBook { book in
            var records = book.periodBudgets ?? []
            records.removeAll { $0.cycle == cycle && $0.periodKey.hasPrefix("default:") && String($0.periodKey.dropFirst("default:".count)) >= key }
            records.append(snapshot)
            book.periodBudgets = records.isEmpty ? nil : records
        }
    }

    public func sumCategoryBudgets(cycle: LedgerBudgetCycle, for date: Date, parentID: UUID? = nil, calendar: Calendar = .current) -> String? {
        let selected = categories.filter { $0.kind == .expense && !$0.isArchived && $0.parentID == parentID }
        var amount: Int64 = 0
        for category in selected {
            if isBudgetCategoryExcluded(category.id, cycle: cycle, for: date, calendar: calendar) { continue }
            let value = categoryBudgetAmount(category.id, cycle: cycle, for: date, calendar: calendar) ?? 0
            let (next, overflow) = amount.addingReportingOverflow(value)
            guard !overflow else { return "合计预算超出支持范围。" }
            amount = next
        }
        return setBudget(amountText: Money.inputString(amount), cycle: cycle, for: date, categoryID: parentID, calendar: calendar)
    }

    public var savingsPlans: [LedgerSavingsPlan] { activeBook?.savingsPlans ?? [] }

    public func savingsAccountChoices(for bookID: UUID) -> [LedgerAccount] {
        guard storageUsable, activeBookID == bookID, activeBook?.currencyCode == "CNY" else { return [] }
        let eligibleKinds: Set<LedgerAccountKind> = [.cash, .bank, .wallet, .savings]
        return selectableAccounts().filter { account in
            account.bookID == bookID && account.currencyCode == "CNY" &&
            !account.isHidden && eligibleKinds.contains(account.kind)
        }
    }

    @discardableResult
    public func createSavingsPlan(name: String, targetText: String, expectedBookID: UUID,
                           associatedAccountID: UUID? = nil) throws -> UUID {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw LedgerSavingsPlan.SavingsError.missingName }
        guard let amount = Money.parseMinorUnits(targetText), amount > 0 else {
            throw LedgerSavingsPlan.SavingsError.invalidAmount
        }
        let plan = LedgerSavingsPlan(id: UUID(), name: name, targetMinor: amount, createdAt: Date(),
                                     associatedAccountID: associatedAccountID)
        try updateSavingsPlans(expectedBookID: expectedBookID) { plans in
            try validateSavingsAccount(associatedAccountID, bookID: expectedBookID)
            guard !plans.contains(where: { $0.name.lowercased() == name.lowercased() }) else {
                throw LedgerSavingsPlan.SavingsError.duplicateName
            }
            plans.append(plan)
        }
        return plan.id
    }

    public func updateSavingsAccount(planID: UUID, expectedAccountID: UUID?, accountID: UUID?,
                              expectedBookID: UUID) throws {
        try updateSavingsPlans(expectedBookID: expectedBookID) { plans in
            guard let index = plans.firstIndex(where: { $0.id == planID }) else {
                throw LedgerSavingsPlan.SavingsError.missingPlan
            }
            guard plans[index].associatedAccountID == expectedAccountID else {
                throw LedgerSavingsPlan.SavingsError.associationChanged
            }
            guard accountID != expectedAccountID else { return }
            try validateSavingsAccount(accountID, bookID: expectedBookID)
            plans[index].associatedAccountID = accountID
        }
    }

    public func updateSavingsPlan(expected: LedgerSavingsPlan, name: String, targetText: String,
                                  expectedBookID: UUID) throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw LedgerSavingsPlan.SavingsError.missingName }
        guard let target = Money.parseMinorUnits(targetText), target > 0 else {
            throw LedgerSavingsPlan.SavingsError.invalidAmount
        }
        try updateSavingsPlans(expectedBookID: expectedBookID) { plans in
            guard let index = plans.firstIndex(where: { $0.id == expected.id }) else {
                throw LedgerSavingsPlan.SavingsError.missingPlan
            }
            guard plans[index] == expected else { throw LedgerSavingsPlan.SavingsError.planChanged }
            guard !plans.contains(where: { $0.id != expected.id && $0.name.lowercased() == name.lowercased() }) else {
                throw LedgerSavingsPlan.SavingsError.duplicateName
            }
            plans[index] = LedgerSavingsPlan(id: expected.id, name: name, targetMinor: target,
                                            createdAt: expected.createdAt, movements: expected.movements,
                                            associatedAccountID: expected.associatedAccountID)
        }
    }

    public func deleteSavingsPlan(expected: LedgerSavingsPlan, expectedBookID: UUID) throws {
        try updateSavingsPlans(expectedBookID: expectedBookID) { plans in
            guard let index = plans.firstIndex(where: { $0.id == expected.id }) else {
                throw LedgerSavingsPlan.SavingsError.missingPlan
            }
            guard plans[index] == expected else { throw LedgerSavingsPlan.SavingsError.planChanged }
            plans.remove(at: index)
        }
    }

    private func validateSavingsAccount(_ accountID: UUID?, bookID: UUID) throws {
        if let accountID, !savingsAccountChoices(for: bookID).contains(where: { $0.id == accountID }) {
            throw LedgerSavingsPlan.SavingsError.unavailableAccount
        }
    }

    public func recordSavingsMovement(planID: UUID, direction: LedgerSavingsMovement.Direction,
                               amountText: String, expectedBookID: UUID) throws {
        guard let amount = Money.parseMinorUnits(amountText), amount > 0 else {
            throw LedgerSavingsPlan.SavingsError.invalidAmount
        }
        try updateSavingsPlans(expectedBookID: expectedBookID) { plans in
            guard let index = plans.firstIndex(where: { $0.id == planID }) else {
                throw LedgerSavingsPlan.SavingsError.missingPlan
            }
            guard let balance = plans[index].balanceMinor else { throw LedgerSavingsPlan.SavingsError.invalidPlan }
            guard direction.applying(amount, to: balance) != nil else {
                throw direction == .withdrawal ? LedgerSavingsPlan.SavingsError.insufficientFunds : .overflow
            }
            plans[index].movements.append(.init(id: UUID(), direction: direction, amountMinor: amount, date: Date()))
        }
    }

    private func updateSavingsPlans(expectedBookID: UUID, _ change: (inout [LedgerSavingsPlan]) throws -> Void) throws {
        guard storageUsable else { throw LedgerSavingsPlan.SavingsError.unavailable }
        guard activeBookID == expectedBookID,
              let index = storedDocument.books.firstIndex(where: { $0.id == expectedBookID && !$0.isArchived }) else {
            throw LedgerSavingsPlan.SavingsError.scopeChanged
        }
        guard storedDocument.books[index].currencyCode == "CNY" else {
            throw LedgerSavingsPlan.SavingsError.unsupportedCurrency
        }
        var updated = storedDocument
        let existing = updated.books[index].savingsPlans ?? []
        var plans = existing
        try change(&plans)
        guard plans != existing else { return }
        updated.books[index].savingsPlans = plans
        let requiredVersion = plans.contains { $0.associatedAccountID != nil }
            ? LedgerSavingsPlan.associatedAccountSchemaVersion : LedgerSavingsPlan.schemaVersion
        updated.schemaVersion = max(updated.schemaVersion, requiredVersion)
        if updated.schemaVersion >= LedgerSavingsPlan.associatedAccountSchemaVersion,
           updated.screenshotImportReceipts == nil {
            updated.screenshotImportReceipts = []
        }
        do {
            if storedDocument.schemaVersion < requiredVersion {
                let label = requiredVersion == LedgerSavingsPlan.associatedAccountSchemaVersion
                    ? "before-savings-account-link" : "before-savings-plans"
                _ = try persistence.createBackup(label: label)
            }
            try persistence.save(updated)
        } catch { throw LedgerSavingsPlan.SavingsError.saveFailed(error.localizedDescription) }
        storedDocument = updated
        books = updated.books.sorted { $0.sortOrder < $1.sortOrder }
    }

    private func updateBudgetBook(
        failurePrefix: String = "保存预算失败：",
        _ change: (inout LedgerBook) -> Void
    ) -> String? {
        guard storageUsable, let activeBookID else { return "本地数据未能安全读取，不能保存预算。" }
        // A budget change must not persist values calculated only for the active ledger view.
        var updated = storedDocument
        guard let index = updated.books.firstIndex(where: { $0.id == activeBookID }) else { return "找不到当前账本。" }
        change(&updated.books[index])
        do {
            try persistence.save(updated)
            storedDocument = updated
            books = updated.books.sorted { $0.sortOrder < $1.sortOrder }
            return nil
        } catch { return failurePrefix + error.localizedDescription }
    }

    public func resetBudget(cycle: LedgerBudgetCycle, for date: Date, calendar: Calendar = .current) -> String? {
        let key = cycle.key(for: date, calendar: calendar, rules: periodRules)
        guard !key.isEmpty else { return "无法确定预算周期。" }
        var snapshot = budgetSnapshot(cycle: cycle, for: date, defaultsOnly: true, latestDefault: true, calendar: calendar)
        snapshot.periodKey = key
        return updateBudgetBook { book in
            var records = (book.periodBudgets ?? []).filter { !($0.cycle == cycle && $0.periodKey == key) }
            records.append(snapshot)
            book.periodBudgets = records
        }
    }

    public func clearBudget(cycle: LedgerBudgetCycle, for date: Date, calendar: Calendar = .current) -> String? {
        let key = cycle.key(for: date, calendar: calendar, rules: periodRules)
        guard !key.isEmpty else { return "无法确定预算周期。" }
        return updateBudgetBook { book in
            var records = (book.periodBudgets ?? []).filter { !($0.cycle == cycle && $0.periodKey == key) }
            records.append(LedgerPeriodBudget(cycle: cycle, periodKey: key, totalMinor: 0, categories: []))
            book.periodBudgets = records
        }
    }

    public func budgetCarrySettings(cycle: LedgerBudgetCycle, calendar: Calendar = .current) -> LedgerBudgetCarrySettings {
        var settings = activeBook?.budgetCarrySettings?.first { $0.cycle == cycle }
            ?? LedgerBudgetCarrySettings(cycle: cycle, enabled: false, startDate: nil)
        settings.startDate = settings.startDate.flatMap {
            cycle.displayStart(forStorageAnchor: $0, calendar: calendar, rules: periodRules)
        }
        return settings
    }

    // The original combined switch changes the date or enables/disables both directions
    // together. Keep any sign choices the user has already made on another device.
    public func setBudgetCarrySettings(cycle: LedgerBudgetCycle, enabled: Bool, startDate: Date?, calendar: Calendar = .current) -> String? {
        let current = activeBook?.budgetCarrySettings?.first { $0.cycle == cycle }
        return setBudgetCarrySettings(cycle: cycle, enabled: enabled, startDate: startDate, calendar: calendar,
                                      carriesSurplus: current?.positiveEnabled != false,
                                      carriesDeficit: current?.negativeEnabled != false)
    }

    public func setBudgetCarrySettings(cycle: LedgerBudgetCycle, enabled: Bool, startDate: Date?, calendar: Calendar = .current,
                                       carriesSurplus: Bool, carriesDeficit: Bool) -> String? {
        let normalized = startDate.flatMap { cycle.storageAnchor(for: $0, calendar: calendar, rules: periodRules) }
        guard startDate == nil || normalized != nil else { return "无法确定开始结转时间。" }
        return updateBudgetBook { book in
            var settings = book.budgetCarrySettings ?? []
            settings.removeAll { $0.cycle == cycle }
            let hasDirection = carriesSurplus || carriesDeficit
            settings.append(LedgerBudgetCarrySettings(cycle: cycle, enabled: enabled && hasDirection, startDate: normalized,
                                                      positiveEnabled: hasDirection && !carriesSurplus ? false : nil,
                                                      negativeEnabled: hasDirection && !carriesDeficit ? false : nil))
            book.budgetCarrySettings = settings
        }
    }

    private func budgetCategoryExcluded(_ categoryID: UUID, in snapshot: LedgerPeriodBudget) -> Bool {
        let excluded = Set(snapshot.excludedCategoryIDs ?? [])
        if excluded.contains(categoryID) { return true }
        return categories.first { $0.id == categoryID }?.parentID.map { excluded.contains($0) } ?? false
    }

    public func isBudgetCategoryExcluded(_ categoryID: UUID, cycle: LedgerBudgetCycle, for date: Date, calendar: Calendar = .current) -> Bool {
        budgetCategoryExcluded(categoryID, in: budgetSnapshot(cycle: cycle, for: date, calendar: calendar))
    }

    public func setBudgetCategoryExcluded(_ categoryID: UUID, excluded: Bool, cycle: LedgerBudgetCycle, for date: Date, calendar: Calendar = .current) -> String? {
        guard let category = categories.first(where: { $0.id == categoryID && $0.kind == .expense && !$0.isArchived && $0.bookID == activeBookID }) else { return "请选择当前账本可用的支出分类。" }
        var snapshot = budgetSnapshot(cycle: cycle, for: date, calendar: calendar)
        if let parentID = category.parentID, budgetCategoryExcluded(parentID, in: snapshot) { return "一级分类已设为不计入预算" }
        var ids = Set(snapshot.excludedCategoryIDs ?? [])
        if excluded { ids.insert(categoryID) } else { ids.remove(categoryID) }
        snapshot.excludedCategoryIDs = ids.isEmpty ? nil : ids.sorted { $0.uuidString < $1.uuidString }
        snapshot.periodKey = cycle.key(for: date, calendar: calendar, rules: periodRules)
        guard !snapshot.periodKey.isEmpty else { return "无法确定预算周期。" }
        return updateBudgetBook { book in
            var records = book.periodBudgets ?? []
            records.removeAll { $0.cycle == cycle && $0.periodKey == snapshot.periodKey }
            records.append(snapshot)
            book.periodBudgets = records
        }
    }

    /// Shipped carry rule: each configured prior period adds budget minus net spending.
    /// A missing budget or excluded category resets that running balance; deficits carry too.
    public func budgetCarryoverMinor(cycle: LedgerBudgetCycle, for date: Date, categoryID: UUID? = nil, calendar: Calendar = .current) -> Int64? {
        let settings = budgetCarrySettings(cycle: cycle, calendar: calendar)
        guard settings.enabled, let start = settings.startDate,
              let target = cycle.interval(containing: date, calendar: calendar, rules: periodRules)?.start, start < target else { return 0 }
        var cursor = start
        var carried: Int64 = 0
        while cursor < target {
            let snapshot = budgetSnapshot(cycle: cycle, for: cursor, calendar: calendar)
            let budget: Int64?
            if let categoryID {
                budget = budgetCategoryExcluded(categoryID, in: snapshot) ? nil : snapshot.categories.first { $0.categoryID == categoryID }?.amountMinor
            } else { budget = snapshot.totalMinor }
            if let budget {
                let spent = budgetSpentMinor(cycle: cycle, for: cursor, categoryID: categoryID, calendar: calendar)
                let (remaining, subtractionOverflow) = budget.subtractingReportingOverflow(spent)
                let (next, additionOverflow) = carried.addingReportingOverflow(remaining)
                guard !subtractionOverflow, !additionOverflow else { return nil }
                if (next > 0 && !settings.carriesSurplus) || (next < 0 && !settings.carriesDeficit) {
                    carried = 0
                } else {
                    carried = next
                }
            } else { carried = 0 }
            guard let next = cycle.interval(containing: cursor, calendar: calendar, rules: periodRules)?.end, next > cursor else { return nil }
            cursor = next
        }
        return carried
    }

    public func budgetBalance(cycle: LedgerBudgetCycle, for date: Date, categoryID: UUID? = nil,
                              calendar: Calendar = .current) -> LedgerBudgetBalance {
        let snapshot = budgetSnapshot(cycle: cycle, for: date, calendar: calendar)
        let budget: Int64?
        if let categoryID {
            budget = snapshot.categories.first { $0.categoryID == categoryID }?.amountMinor
            if budgetCategoryExcluded(categoryID, in: snapshot) {
                return LedgerBudgetBalance(budget: budget, spent: 0, carried: 0, excluded: true)
            }
        } else {
            budget = snapshot.totalMinor
        }
        return LedgerBudgetBalance(
            budget: budget,
            spent: budgetSpentMinor(cycle: cycle, for: date, categoryID: categoryID, calendar: calendar),
            carried: budgetCarryoverMinor(cycle: cycle, for: date, categoryID: categoryID, calendar: calendar),
            excluded: false
        )
    }

    public func availableBudgetMinor(cycle: LedgerBudgetCycle, for date: Date, categoryID: UUID? = nil, calendar: Calendar = .current) -> Int64? {
        budgetBalance(cycle: cycle, for: date, categoryID: categoryID, calendar: calendar).remaining
    }

    public func dailyBudgetSuggestionMinor(for date: Date, calendar: Calendar = .current) -> Int64? {
        guard budgetAmount(cycle: .month, for: date, calendar: calendar) != nil,
              let remaining = availableBudgetMinor(cycle: .month, for: date, calendar: calendar),
              let period = LedgerBudgetCycle.month.interval(containing: date, calendar: calendar, rules: periodRules) else { return nil }
        let remainingDays = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: period.end).day ?? 0
        guard remainingDays > 0 else { return nil }
        return max(0, remaining) / Int64(remainingDays)
    }

    private func calculateBudgetSpent(for date: Date, calendar: Calendar, categoryIDs: Set<UUID>?, includesFees: Bool) -> Int64 {
        guard let month = LedgerBudgetCycle.month.interval(containing: date, calendar: calendar, rules: periodRules) else { return 0 }
        return calculateBudgetSpent(in: month, categoryIDs: categoryIDs, includesFees: includesFees)
    }

    private func calculateBudgetSpent(in month: DateInterval, categoryIDs: Set<UUID>?, includesFees: Bool, excludedCategoryIDs: Set<UUID> = []) -> Int64 {
        let visible = overviewEntries
        let expenses = visible.filter {
            $0.kind == .expense && !$0.isReimbursable && !$0.excludeFromBudget && $0.date >= month.start && $0.date < month.end
                && !($0.categoryID.map { excludedCategoryIDs.contains($0) } ?? false)
                && (categoryIDs == nil || $0.categoryID.map { categoryIDs!.contains($0) } == true)
        }
        let spending = expenses.reduce(Decimal(0)) { total, expense in
            let paid = expense.expensePaidMinor
            let refunded = Self.totalRefundedMinor(for: expense.id, in: visible) { !$0.excludeFromBudget }
            if let applied = LedgerRefundIncome.preciseAppliedBaseMinor(for: expense, in: visible, matching: { !$0.excludeFromBudget }) {
                return total + Decimal(paid - min(paid, applied))
            }
            return total + (Decimal(paid) - min(Decimal(paid), refunded))
        }
        let fees = includesFees ? visible.reduce(Decimal(0)) { total, entry in
            guard entry.kind == .transfer && !entry.excludeFromBudget && entry.date >= month.start && entry.date < month.end else { return total }
            return total + Decimal(entry.feeMinor)
        } : 0
        return Money.boundedMinor(spending + fees)
    }

    public func setMonthlyBudget(amountText: String) -> String? {
        guard storageUsable, activeBookID != nil else { return "本地数据未能安全读取，不能保存预算。" }
        let text = amountText.trimmingCharacters(in: .whitespacesAndNewlines)
        let amount: Int64?
        if text.isEmpty { amount = nil }
        else {
            guard let parsed = Money.parseMinorUnits(text) else { return "预算须为非负金额，最多两位小数。" }
            amount = parsed
        }
        return updateBudgetBook { $0.monthlyBudgetMinor = amount }
    }

    // Applied refunds reduce the original expense period; excess income belongs to the refund date.
    public func incomeExpenseStatistics(from start: Date, to end: Date) -> (income: Int64, expense: Int64) {
        let totals = exactIncomeExpenseStatistics(from: start, to: end)
        return (Money.boundedMinor(totals.income), Money.boundedMinor(totals.expense))
    }

    public func exactIncomeExpenseStatistics(from start: Date, to end: Date) -> (income: Decimal, expense: Decimal) {
        guard start < end else { return (0, 0) }
        let visible = overviewEntries
        let inPeriod = { (entry: LedgerEntry) in entry.date >= start && entry.date < end }
        let income = visible.filter { $0.kind == .income && $0.sourceExpenseID == nil && !$0.excludeFromIncomeExpense && inPeriod($0) }
            .reduce(Decimal(0)) { $0 + Decimal($1.amountMinor) }
        let expenses = visible.filter { $0.kind == .expense && !$0.isReimbursable && !$0.excludeFromIncomeExpense && inPeriod($0) }
        let netExpenses = expenses.reduce(Decimal(0)) { result, expense in
            let paid = expense.expensePaidMinor
            let refunded = countedRefundMinor(for: expense.id, in: visible)
            let applied = LedgerRefundIncome.preciseAppliedBaseMinor(for: expense, in: visible) ?? min(paid, refunded)
            return result + Decimal(paid - min(paid, applied))
        }
        let fees = visible.filter { $0.kind == .transfer && !$0.excludeFromIncomeExpense && inPeriod($0) }
            .reduce(Decimal(0)) { $0 + Decimal($1.feeMinor) }
        let transferDiscount = visible.filter { $0.kind == .transfer && !$0.excludeFromIncomeExpense && inPeriod($0) }
            .reduce(Decimal(0)) { $0 + Decimal($1.discountMinor) }
        let refundIncome = LedgerRefundIncome.portions(in: visible, from: start, to: end)
            .reduce(Decimal(0)) { $0 + Decimal($1.amount) }
        return (income + refundIncome + transferDiscount, netExpenses + fees)
    }

    public func monthlyIncomeExpenseTrend(endingAt date: Date, count: Int, calendar: Calendar = .current) -> [MonthlyIncomeExpenseSummary] {
        guard count > 0, count <= 120,
              let last = calendar.dateInterval(of: .month, for: date)?.start else { return [] }
        var results: [MonthlyIncomeExpenseSummary] = []
        for offset in (0..<count).reversed() {
            guard let start = calendar.date(byAdding: .month, value: -offset, to: last),
                  let end = calendar.date(byAdding: .month, value: 1, to: start),
                  let prior = calendar.date(byAdding: .month, value: -1, to: start) else { return [] }
            let current = incomeExpenseStatistics(from: start, to: end)
            let previous = incomeExpenseStatistics(from: prior, to: start)
            results.append(MonthlyIncomeExpenseSummary(start: start, income: current.income, expense: current.expense,
                incomeChange: current.income - previous.income, expenseChange: current.expense - previous.expense,
                previousIncome: previous.income, previousExpense: previous.expense))
        }
        return results
    }

    public func incomeExpenseDailyAverage(for date: Date, asOf: Date = Date(), calendar: Calendar = .current) -> (income: Int64, expense: Int64, balance: Int64, days: Int) {
        guard let month = calendar.dateInterval(of: .month, for: date), asOf >= month.start else { return (0, 0, 0, 0) }
        let end = min(month.end, calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: asOf)) ?? month.end)
        let days = max(1, calendar.dateComponents([.day], from: month.start, to: end).day ?? 1)
        let totals = exactIncomeExpenseStatistics(from: month.start, to: end)
        func rounded(_ value: Decimal) -> Int64 {
            var average = value / Decimal(days), result = Decimal()
            NSDecimalRound(&result, &average, 0, .plain)
            return Money.boundedMinor(result)
        }
        return (rounded(totals.income), rounded(totals.expense), rounded(totals.income - totals.expense), days)
    }

    public func dailyIncomeExpenseSummaries(for date: Date, calendar: Calendar = .current) -> [DailyIncomeExpenseSummary] {
        guard let month = calendar.dateInterval(of: .month, for: date) else { return [] }
        var cursor = month.start
        var results: [DailyIncomeExpenseSummary] = []
        while cursor < month.end {
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor), next > cursor else { return [] }
            let totals = incomeExpenseStatistics(from: cursor, to: min(next, month.end))
            results.append(DailyIncomeExpenseSummary(start: cursor, end: min(next, month.end), income: totals.income, expense: totals.expense))
            cursor = next
        }
        return results
    }

    public func entriesForCalendarDay(_ date: Date, calendar: Calendar = .current) -> [LedgerEntry] {
        guard let day = calendar.dateInterval(of: .day, for: date) else { return [] }
        return overviewEntries.filter { $0.date >= day.start && $0.date < day.end }
    }

    public func expenseByCategory(from start: Date, to end: Date, includesTransferFees: Bool = false) -> [CategoryExpenseSummary] {
        guard start < end else { return [] }
        let visible = overviewEntries
        var groups: [String: CategoryExpenseSummary] = [:]
        for entry in visible where entry.kind == .expense && !entry.isReimbursable && !entry.excludeFromIncomeExpense && entry.date >= start && entry.date < end {
            let key = entry.categoryID.map { "id:" + $0.uuidString } ?? "name:" + entry.category
            let paid = entry.expensePaidMinor
            let refunded = countedRefundMinor(for: entry.id, in: visible)
            let applied = LedgerRefundIncome.preciseAppliedBaseMinor(for: entry, in: visible) ?? min(paid, refunded)
            let amount = paid - min(paid, applied)
            let category = categories.first { $0.id == entry.categoryID }
            let name = category.map { categoryDisplayName(for: $0) } ?? (entry.category.isEmpty ? "未分类" : entry.category)
            if groups[key] == nil { groups[key] = CategoryExpenseSummary(id: key, categoryID: entry.categoryID, name: name, exactAmount: 0) }
            groups[key]!.exactAmount += Decimal(amount)
        }
        if includesTransferFees {
            let fees = visible.filter { $0.kind == .transfer && !$0.excludeFromIncomeExpense && $0.date >= start && $0.date < end }
                .reduce(Decimal(0)) { $0 + Decimal($1.feeMinor) }
            if fees > 0 { groups["transfer-fee"] = CategoryExpenseSummary(id: "transfer-fee", categoryID: nil, name: "转账手续费", exactAmount: fees) }
        }
        return groups.values.sorted { $0.amount == $1.amount ? $0.name < $1.name : $0.amount > $1.amount }
    }

    public func incomeByCategory(from start: Date, to end: Date) -> [CategoryExpenseSummary] {
        guard start < end else { return [] }
        let visible = overviewEntries
        var groups: [String: CategoryExpenseSummary] = [:]
        for entry in visible where entry.kind == .income && entry.sourceExpenseID == nil && !entry.excludeFromIncomeExpense && entry.date >= start && entry.date < end {
            let key = entry.categoryID.map { "id:" + $0.uuidString } ?? "name:" + entry.category
            let category = categories.first { $0.id == entry.categoryID }
            let name = category.map { categoryDisplayName(for: $0) } ?? (entry.category.isEmpty ? "未分类" : entry.category)
            if groups[key] == nil { groups[key] = CategoryExpenseSummary(id: key, categoryID: entry.categoryID, name: name, exactAmount: 0) }
            groups[key]!.exactAmount += Decimal(entry.amountMinor)
        }
        let excess = LedgerRefundIncome.portions(in: visible, from: start, to: end)
            .reduce(Decimal(0)) { $0 + Decimal($1.amount) }
        if excess > 0 { groups["refund-excess"] = CategoryExpenseSummary(id: "refund-excess", categoryID: nil, name: "退款收入", exactAmount: excess) }
        let transferDiscount = visible.filter { $0.kind == .transfer && !$0.excludeFromIncomeExpense && $0.date >= start && $0.date < end }
            .reduce(Decimal(0)) { $0 + Decimal($1.discountMinor) }
        if transferDiscount > 0 { groups["transfer-discount"] = CategoryExpenseSummary(id: "transfer-discount", categoryID: nil, name: "转账优惠", exactAmount: transferDiscount) }
        return groups.values.sorted { $0.amount == $1.amount ? $0.name < $1.name : $0.amount > $1.amount }
    }

    public func expenseByParentCategory(from start: Date, to end: Date, includesTransferFees: Bool = false) -> [CategoryExpenseSummary] {
        groupByParentCategory(expenseByCategory(from: start, to: end, includesTransferFees: includesTransferFees))
    }

    public func incomeByParentCategory(from start: Date, to end: Date) -> [CategoryExpenseSummary] {
        groupByParentCategory(incomeByCategory(from: start, to: end))
    }

    public func sourcesForDerivedCategory(_ summaryID: String, from start: Date, to end: Date) -> [CategorySourceSummary] {
        guard start < end else { return [] }
        let visible = overviewEntries
        if summaryID == "refund-excess" {
            return LedgerRefundIncome.portions(in: visible, from: start, to: end).map { CategorySourceSummary(entry: $0.refund, amount: $0.amount) }.sorted { $0.entry.date > $1.entry.date }
        }
        return visible.filter { !$0.excludeFromIncomeExpense && $0.date >= start && $0.date < end }.compactMap { entry in
            let amount: Int64
            switch summaryID {
            case "transfer-fee": guard entry.kind == .transfer else { return nil }; amount = entry.feeMinor
            case "transfer-discount": guard entry.kind == .transfer else { return nil }; amount = entry.discountMinor
            default: return nil
            }
            return amount > 0 ? CategorySourceSummary(entry: entry, amount: amount) : nil
        }.sorted { $0.entry.date > $1.entry.date }
    }

    private func groupByParentCategory(_ items: [CategoryExpenseSummary]) -> [CategoryExpenseSummary] {
        var groups: [String: CategoryExpenseSummary] = [:]
        for item in items {
            let category = categories.first { $0.id == item.categoryID }
            let parent = category?.parentID.flatMap { id in categories.first { $0.id == id } }
            let key = parent.map { "id:" + $0.id.uuidString } ?? item.id
            if groups[key] == nil {
                groups[key] = CategoryExpenseSummary(id: key, categoryID: parent?.id ?? item.categoryID, name: parent?.name ?? item.name, exactAmount: 0)
            }
            groups[key]!.exactAmount += item.exactAmount
        }
        return groups.values.sorted { $0.amount == $1.amount ? $0.name < $1.name : $0.amount > $1.amount }
    }

    public var currentMonthIncomeMinor: Int64 {
        guard let month = Calendar.current.dateInterval(of: .month, for: Date()) else { return 0 }
        return incomeExpenseStatistics(from: month.start, to: month.end).income
    }

    public var currentMonthExpenseMinor: Int64 {
        guard let month = Calendar.current.dateInterval(of: .month, for: Date()) else { return 0 }
        return incomeExpenseStatistics(from: month.start, to: month.end).expense
    }

    public var refundableExpenses: [LedgerEntry] {
        entries.filter { $0.kind == .expense }.sorted { $0.date > $1.date }
    }

    // Workflow totals use the same active-book visibility as the home page.
    // Applied reimbursement and actual cash income are separate amounts.
    public var reimbursementOverviewTotals: (pending: Int64, reimbursed: Int64, income: Int64) {
        let visible = overviewEntries
        let pendingIDs = Set(pendingReimbursementExpenses.map(\.id))
        func sum(_ amounts: [Int64]) -> Int64 {
            amounts.reduce(0) { total, amount in
                let result = total.addingReportingOverflow(amount)
                return result.overflow ? Int64.max : result.partialValue
            }
        }
        return (
            sum(visible.filter { pendingIDs.contains($0.id) }.map { remainingReimbursementMinor(for: $0.id) }),
            sum(visible.filter { $0.kind == .expense && $0.isReimbursable }.map(\.reimbursementAmountMinor)),
            sum(visible.filter { $0.kind == .income && $0.sourceExpenseID != nil }.map(\.amountMinor))
        )
    }

    public var pendingReimbursementExpenses: [LedgerEntry] {
        entries
            .filter {
                $0.kind == .expense && $0.isReimbursable
                    && ($0.reimbursementStatus == .pending || $0.reimbursementStatus == .partial)
                    && remainingReimbursementMinor(for: $0.id) > 0
            }
            .sorted { $0.date > $1.date }
    }

    public var reimbursementIncomeEntries: [LedgerEntry] {
        entries
            .filter { $0.kind == .income && $0.sourceExpenseID != nil }
            .sorted { $0.date > $1.date }
    }

    public func canTogglePendingReimbursement(for source: LedgerEntry) -> Bool {
        guard storageUsable, let book = activeBook, !book.isArchived, source.bookID == book.id,
              source.kind == .expense, source.sourceExpenseID == nil, !source.isReimbursementAdjustment,
              source.relatedLoanAccountID == nil, source.reimbursementBatchID == nil,
              source.reimbursementAmountMinor == 0, source.reimbursementSettled != true,
              source.reimbursementStatus == (source.isReimbursable ? .pending : .none),
              !source.isRecurringOwned, source.installmentPlanID == nil, source.installmentTermID == nil,
              source.installmentComponent == nil, source.retainedInstallmentContext == nil,
              !planOwnedEntryIDs(in: storedDocument).contains(source.id),
              !entries.contains(where: { $0.isClaimIncome(for: source.id) }),
              remainingReimbursementMinor(for: source.id) > 0 else { return false }
        return source.referencedAccountIDs.allSatisfy { id in
            storedDocument.accounts.contains { $0.id == id && $0.kind != .loan && $0.currencyCode == "CNY" }
        }
    }

    public func setPendingReimbursement(_ enabled: Bool, confirming source: LedgerEntry,
                                         expectedRemainingMinor: Int64) -> String? {
        guard canTogglePendingReimbursement(for: source), let bookID = source.bookID,
              entries.filter({ $0.id == source.id }) == [source],
              remainingReimbursementMinor(for: source.id) == expectedRemainingMinor else {
            return "账本、支出或关联收款已变化，无法修改待报销标记。"
        }
        guard enabled != source.isReimbursable else { return confirmCurrentLedgerRevision() }
        var document = storedDocument
        guard let index = document.entries.firstIndex(where: { $0.id == source.id && $0.bookID == bookID }) else {
            return "找不到原支出。"
        }
        document.entries[index].isReimbursable = enabled
        document.entries[index].reimbursementStatus = enabled ? .pending : .none
        document.entries[index].updatedAt = Date()
        normalizeEntryStorage(&document)
        do {
            try commitRecordDocument(document, bookID: bookID)
            return nil
        } catch { return "待报销标记保存失败：\(error.localizedDescription)" }
    }

    public func remainingReimbursementMinor(for expenseID: UUID) -> Int64 {
        guard let expense = entries.first(where: { $0.id == expenseID && $0.kind == .expense }) else { return 0 }
        return LedgerReimbursementDisplayOptions.remaining(expense, entries: entries)
    }

    private func refreshReimbursement(for expenseID: UUID, preserveClosed: Bool = true, touchUpdatedAt: Bool = true) {
        Self.refreshReimbursement(for: expenseID, in: &entries, preserveClosed: preserveClosed, touchUpdatedAt: touchUpdatedAt)
    }

    private static func refreshReimbursement(for expenseID: UUID, in entries: inout [LedgerEntry],
                                             preserveClosed: Bool = true, touchUpdatedAt: Bool = true) {
        guard let index = entries.firstIndex(where: { $0.id == expenseID && $0.kind == .expense }),
              entries[index].isReimbursable else { return }
        let expense = entries[index]
        let eligibleMinor = LedgerReimbursementDisplayOptions.eligible(expense, entries: entries)
        let incomeMinor = entries.filter { $0.isClaimIncome(for: expenseID) }
            .reduce(Int64(0)) { total, income in
                let (sum, overflow) = total.addingReportingOverflow(income.claimAmount(for: expenseID))
                return overflow ? Int64.max : sum
            }
        let linkedReceipts = entries.contains { $0.isClaimIncome(for: expenseID) }
        let appliedMinor = expense.reimbursementSettled == true && linkedReceipts ? eligibleMinor : min(eligibleMinor, incomeMinor)
        if !linkedReceipts { entries[index].reimbursementSettled = nil }
        entries[index].reimbursementAmountMinor = appliedMinor
        if preserveClosed && expense.reimbursementStatus == .closed {
            entries[index].reimbursementStatus = .closed
        } else if eligibleMinor == 0 && entries.contains(where: { $0.kind == .refund && $0.sourceExpenseID == expenseID }) {
            entries[index].reimbursementStatus = .refunded
        } else if appliedMinor >= eligibleMinor {
            entries[index].reimbursementStatus = .completed
        } else {
            entries[index].reimbursementStatus = appliedMinor == 0 ? .pending : .partial
        }
        if touchUpdatedAt { entries[index].updatedAt = Date() }
    }

    private func reimbursementSystemCategory(kind: EntryKind, bookID: UUID) -> LedgerCategory {
        Self.reimbursementSystemCategory(kind: kind, bookID: bookID, categories: categories)
    }

    private static func reimbursementSystemCategory(kind: EntryKind, bookID: UUID, categories: [LedgerCategory]) -> LedgerCategory {
        let name = kind == .income ? "报销收入" : "报销支出"
        return categories.first { $0.bookID == bookID && $0.kind == kind && $0.isReimbursementSystemCategory == true }
            ?? LedgerCategory(bookID: bookID, name: name, kind: kind,
                              sortOrder: categories.filter { $0.kind == kind }.count,
                              isReimbursementSystemCategory: true)
    }

    // A settled claim keeps its cash receipt when a later refund changes the net
    // expense. Its separate statistical difference must follow that new amount.
    private static func refreshReplicaReimbursementAdjustments(for expenseIDs: Set<UUID>, entries: inout [LedgerEntry],
                                                              categories: inout [LedgerCategory]) {
        let receipts = entries.filter { $0.kind == .income && !$0.claimSourceIDs.isDisjoint(with: expenseIDs) }
        for receipt in receipts {
            let sources = entries.filter { receipt.claimSourceIDs.contains($0.id) && $0.kind == .expense }
            guard let receiptBookID = receipt.bookID, !sources.isEmpty, sources.allSatisfy({ $0.reimbursementSettled == true }) else { continue }
            let eligible = sources.reduce(Decimal(0)) { sum, source in
                sum + Decimal(LedgerReimbursementDisplayOptions.eligible(source, entries: entries))
            }
            let delta = Decimal(receipt.amountMinor) - eligible
            guard abs(delta) <= Decimal(Int64.max) else { continue }
            if delta == 0 {
                entries.removeAll { $0.reimbursementAdjustmentReceiptID == receipt.id }
                continue
            }
            let underpaid = delta < 0, single = sources.count == 1 && receipt.reimbursementAllocations == nil
            let source = sources[0], kind: EntryKind = underpaid ? .expense : .income
            let category: LedgerCategory
            if underpaid && single, let original = categories.first(where: { $0.id == source.categoryID }) { category = original }
            else if !underpaid, let original = categories.first(where: { $0.id == receipt.categoryID && $0.bookID == receiptBookID && $0.kind == .income }) { category = original }
            else {
                category = reimbursementSystemCategory(kind: kind, bookID: receiptBookID, categories: categories)
                if !categories.contains(where: { $0.id == category.id }) { categories.append(category) }
            }
            let existing = entries.first { $0.reimbursementAdjustmentReceiptID == receipt.id }
            var adjustment = existing ?? LedgerEntry(date: receipt.date, kind: kind, amountMinor: 0, category: category.name, note: "", bookID: receiptBookID)
            adjustment.kind = kind
            adjustment.amountMinor = NSDecimalNumber(decimal: abs(delta)).int64Value
            adjustment.date = (underpaid && single ? source.date : receipt.date).addingTimeInterval(1)
            adjustment.accountID = underpaid && single ? source.accountID : receipt.accountID
            let postingSource = underpaid && single ? source : receipt
            adjustment.retainAccountPostings(Set(postingSource.retainedAccountPostingIDs ?? []))
            adjustment.category = category.name;adjustment.categoryID = category.id
            adjustment.currencyCode = receipt.currencyCode
            adjustment.note = single && receipt.note.isEmpty ? source.note : receipt.note
            adjustment.reimbursementAdjustmentReceiptID = receipt.id
            adjustment.updatedAt = Date()
            if let index = entries.firstIndex(where: { $0.id == adjustment.id }) { entries[index] = adjustment }
            else { entries.append(adjustment) }
        }
    }

    // A cross-book move still requires its verified two-cash-source shape.
    // Receipt edits can use additional sources and optional RMB endpoints.
    private static func reimbursementSourceOrder(_ lhs: LedgerEntry, _ rhs: LedgerEntry) -> Bool {
        let first = lhs.date.timeIntervalSince1970.rounded(.down)
        let second = rhs.date.timeIntervalSince1970.rounded(.down)
        return first == second ? lhs.id.uuidString < rhs.id.uuidString : first < second
    }

    private static func reimbursementAllocations(amount: Int64, sources: [LedgerEntry],
                                                  eligible: (LedgerEntry) -> Int64) -> [String: Int64] {
        var remaining = amount
        var allocations: [String: Int64] = [:]
        for (index, source) in sources.enumerated() {
            let share = index == sources.count - 1 ? remaining : min(remaining, eligible(source))
            allocations[source.id.uuidString] = share
            remaining -= share
        }
        return allocations
    }

    private func validatedGroupedClaim(_ receipt: LedgerEntry, in document: LedgerDocument, forBookMove: Bool) -> (sources: [LedgerEntry], difference: LedgerEntry?)? {
        guard receipt.isGroupedReimbursementReceipt, let bookID = receipt.bookID,
              let batchID = receipt.reimbursementBatchID,
              let allocations = receipt.reimbursementAllocations, allocations.count >= 2,
              !forBookMove || allocations.count == 2, receipt.claimSourceIDs.count == allocations.count,
              receipt.sourceExpenseID.map(receipt.claimSourceIDs.contains) == true,
              receipt.amountMinor > 0, !receipt.isReimbursable,
              receipt.reimbursementStatus == .none, receipt.reimbursementAmountMinor == 0 else { return nil }
        func validEndpoint(_ id: UUID?) -> Bool {
            guard let id else { return !forBookMove }
            return document.accounts.contains {
                $0.id == id && $0.currencyCode == "CNY" && (forBookMove ? $0.kind == .cash : $0.kind != .loan)
            }
        }
        func plain(_ row: LedgerEntry) -> Bool {
            row.bookID == bookID && row.currencyCode == "CNY" && row.originalAmountMinor == nil && row.exchangeRate == nil &&
            row.relatedLoanAccountID == nil && row.fromAccountID == nil && row.toAccountID == nil &&
            row.feeMinor == 0 && row.feeAccountID == nil && row.discountMinor == 0 && row.discountAccountID == nil &&
            row.splitLines.isEmpty && row.tagIDs.isEmpty && row.attachmentPaths.isEmpty &&
            !row.excludeFromBudget && !row.excludeFromIncomeExpense &&
            validEndpoint(row.accountID)
        }
        guard plain(receipt), !receipt.isReimbursementAdjustment,
              document.categories.contains(where: { $0.id == receipt.categoryID && $0.bookID == bookID && $0.kind == .income && $0.isReimbursementSystemCategory == true }) else { return nil }
        let sources = document.entries.filter { receipt.claimSourceIDs.contains($0.id) }.sorted(by: Self.reimbursementSourceOrder)
        guard sources.count == allocations.count, sources.allSatisfy({ source in
            source.kind == .expense && plain(source) && source.amountMinor > 0 && source.sourceExpenseID == nil &&
            !source.isReimbursementAdjustment && source.isReimbursable && source.reimbursementStatus == .completed &&
            source.reimbursementSettled == true && source.reimbursementAmountMinor == source.amountMinor &&
            source.reimbursementBatchID == batchID && source.reimbursementAllocations == nil &&
            document.categories.contains { $0.id == source.categoryID && $0.bookID == bookID && $0.kind == .expense && $0.isOrdinaryEntryCategory }
        }) else { return nil }
        let total = sources.reduce(Decimal(0)) { $0 + Decimal($1.amountMinor) }
        guard total <= Decimal(Int64.max), allocations.values.allSatisfy({ $0 >= 0 }),
              allocations.values.reduce(Decimal(0), { $0 + Decimal($1) }) == Decimal(receipt.amountMinor) else { return nil }
        let differences = document.entries.filter { $0.reimbursementAdjustmentReceiptID == receipt.id }
        let delta = Decimal(receipt.amountMinor) - total
        if delta == 0 {
            guard differences.isEmpty else { return nil }
        } else {
            guard differences.count == 1, let difference = differences.first, plain(difference),
                  difference.kind == (delta < 0 ? .expense : .income), Decimal(difference.amountMinor) == abs(delta),
                  difference.accountID == receipt.accountID, difference.sourceExpenseID == nil,
                  !difference.isReimbursable, difference.reimbursementStatus == .none, difference.reimbursementAmountMinor == 0,
                  difference.reimbursementBatchID == nil, difference.reimbursementAllocations == nil,
                  document.categories.contains(where: { $0.id == difference.categoryID && $0.bookID == bookID && $0.kind == difference.kind && $0.isReimbursementSystemCategory == true }) else { return nil }
        }
        let closureIDs = receipt.claimSourceIDs.union([receipt.id]).union(differences.map(\.id))
        guard !document.entries.contains(where: { row in
            !closureIDs.contains(row.id) && (row.sourceExpenseID.map(closureIDs.contains) == true ||
            !row.claimSourceIDs.isDisjoint(with: closureIDs) || row.reimbursementAdjustmentReceiptID.map(closureIDs.contains) == true || row.reimbursementBatchID == batchID)
        }) else { return nil }
        return (sources, differences.first)
    }

    private func updateReplicaGroupedReimbursementReceipt(_ receipt: LedgerEntry, amountText: String, accountID: UUID?, date: Date, note: String) -> String? {
        guard let closure = validatedGroupedClaim(receipt, in: storedDocument, forBookMove: false) else { return "这笔报销入账含尚未支持的关联，暂不能修改。" }
        guard let amount = Money.parseMinorUnits(amountText), amount > 0 else { return "报销金额必须大于 0，最多输入两位小数。" }
        guard date.timeIntervalSince1970.isFinite else { return "报销日期无效。" }
        if let accountID, !accounts.contains(where: {
            $0.id == accountID && $0.kind != .loan && $0.currencyCode == "CNY" &&
                (accountID == receipt.accountID || (!$0.isArchived && $0.selectableForRecords != false))
        }) { return "请选择有效的人民币报销到账账户。" }
        return saveReimbursementReceipt(receipt, sources: closure.sources, amount: amount, accountID: accountID, date: date, note: note)
    }

    private func saveReimbursementReceipt(_ receipt: LedgerEntry, sources: [LedgerEntry], amount: Int64,
                                          accountID: UUID?, date: Date, note: String) -> String? {
        guard let bookID = receipt.bookID else { return "找不到凭证所属账本。" }
        if receipt.amountMinor == amount && receipt.accountID == accountID && receipt.date == date && receipt.note == note {
            return confirmCurrentLedgerRevision()
        }
        // BN runtime: note-only edits preserve the generated difference's own
        // note. A monetary, account or date change refreshes that difference.
        let refreshDifference = receipt.amountMinor != amount || receipt.accountID != accountID || receipt.date != date
        var rows = storedDocument.entries.filter { $0.bookID == bookID }
        var bookCategories = categories
        guard let index = rows.firstIndex(where: { $0.id == receipt.id }) else { return "找不到这笔报销入账。" }
        rows[index].amountMinor = amount; rows[index].accountID = accountID
        rows[index].date = date; rows[index].note = note; rows[index].updatedAt = Date()
        if refreshDifference {
            if receipt.isGroupedReimbursementReceipt {
                rows[index].reimbursementAllocations = Self.reimbursementAllocations(amount: amount, sources: sources) {
                    LedgerReimbursementDisplayOptions.eligible($0, entries: rows)
                }
            }
            Self.refreshReplicaReimbursementAdjustments(for: receipt.claimSourceIDs, entries: &rows, categories: &bookCategories)
        }
        return commitReimbursementRows(rows, for: bookID, addingCategories: bookCategories.dropFirst(categories.count),
                                       failurePrefix: "保存报销入账失败")
    }

    // BD runtime: the receipt's top-level Edit is disabled, but its date,
    // amount, account and note rows edit the same receipt independently.
    // Keep the settled source principal and refresh its statistical difference.
    public func updateReplicaReimbursementReceipt(receiptID: UUID, amountText: String, accountID: UUID?, date: Date, note: String,
                                                   expectedSelection: ReimbursementSelection? = nil) -> String? {
        guard storageUsable, let activeBookID else { return "找不到当前账本中的报销入账。" }
        let matches = entries.filter { $0.id == receiptID && $0.bookID == activeBookID }
        guard matches.count == 1, let receipt = matches.first else { return "找不到当前账本中唯一的报销入账。" }
        if let expectedSelection {
            return updateReimbursementReceipt(receipt, confirming: expectedSelection, amountText: amountText,
                                              accountID: accountID, date: date, note: note)
        }
        if receipt.isGroupedReimbursementReceipt {
            return updateReplicaGroupedReimbursementReceipt(receipt, amountText: amountText, accountID: accountID, date: date, note: note)
        }
        guard receipt.isSingleSourceReimbursementReceipt, receipt.currencyCode == "CNY", receipt.originalAmountMinor == nil,
              receipt.relatedLoanAccountID == nil, receipt.splitLines.isEmpty, receipt.tagIDs.isEmpty,
              receipt.feeMinor == 0, receipt.discountMinor == 0,
              let sourceID = receipt.sourceExpenseID,
              let source = entries.first(where: { $0.id == sourceID && $0.kind == .expense && $0.bookID == activeBookID }),
              source.isReimbursable, source.reimbursementSettled == true, source.reimbursementStatus == .completed,
              source.currencyCode == "CNY", source.originalAmountMinor == nil, source.splitLines.isEmpty,
              source.relatedLoanAccountID == nil, source.reimbursementBatchID == nil, source.reimbursementAllocations == nil,
              source.feeMinor == 0, source.discountMinor == 0,
              entries.filter({ $0.isClaimIncome(for: sourceID) }).map(\.id) == [receiptID],
              !entries.contains(where: { $0.kind == .refund && $0.sourceExpenseID == sourceID }),
              !entries.contains(where: { $0.sourceExpenseID == receiptID }) else {
            return "这笔报销入账含尚未支持的关联，暂不能修改。"
        }
        guard let amount = Money.parseMinorUnits(amountText), amount > 0 else { return "报销金额必须大于 0，最多输入两位小数。" }
        guard date.timeIntervalSince1970.isFinite else { return "报销日期无效。" }
        if let accountID {
            guard let account = accounts.first(where: { $0.id == accountID }), account.currencyCode == "CNY", account.kind != .loan,
                  accountID == receipt.accountID || (!account.isArchived && account.selectableForRecords != false) else {
                return "请选择有效的人民币报销到账账户。"
            }
        }
        if receipt.amountMinor == amount && receipt.accountID == accountID && receipt.date == date && receipt.note == note {
            return confirmCurrentLedgerRevision()
        }
        var rows = storedDocument.entries.filter { $0.bookID == activeBookID }
        var bookCategories = categories
        guard let index = rows.firstIndex(where: { $0.id == receiptID }) else { return "找不到这笔报销入账。" }
        rows[index].amountMinor = amount; rows[index].accountID = accountID
        rows[index].date = date; rows[index].note = note; rows[index].updatedAt = Date()
        Self.refreshReplicaReimbursementAdjustments(for: [sourceID], entries: &rows, categories: &bookCategories)
        return commitReimbursementRows(rows, for: activeBookID, addingCategories: bookCategories.dropFirst(categories.count),
                                       failurePrefix: "保存报销入账失败")
    }

    public var reimbursementReceiptAccounts: [LedgerAccount] {
        selectableAccounts().filter { $0.currencyCode == "CNY" && $0.kind != .credit && $0.kind != .loan }
    }

    private func updateReimbursementReceipt(_ receipt: LedgerEntry, confirming selection: ReimbursementSelection,
                                            amountText: String, accountID: UUID?, date: Date, note: String) -> String? {
        guard activeBook?.isArchived == false, selection.completed,
              selection == captureReimbursementSelection(expenseIDs: receipt.claimSourceIDs, completed: true),
              receipt.isReimbursementReceipt, receipt.currencyCode == "CNY", receipt.originalAmountMinor == nil,
              receipt.relatedLoanAccountID == nil, receipt.splitLines.isEmpty,
              receipt.feeMinor == 0, receipt.discountMinor == 0,
              receipt.reimbursementAllocations?.count == receipt.claimSourceIDs.count || receipt.isSingleSourceReimbursementReceipt
        else { return "报销凭证或关联账单已变化，请重新打开后核对。" }
        let sources = entries.filter { receipt.claimSourceIDs.contains($0.id) }.sorted(by: Self.reimbursementSourceOrder)
        let relatedReceipts = entries.filter { !$0.claimSourceIDs.isDisjoint(with: receipt.claimSourceIDs) }
        guard sources.count == receipt.claimSourceIDs.count, relatedReceipts.map(\.id) == [receipt.id],
              sources.allSatisfy({ $0.kind == .expense && $0.isReimbursable && $0.isSettledReimbursement &&
                  $0.reimbursementSettled == true && $0.reimbursementBatchID == receipt.reimbursementBatchID &&
                  $0.bookID == receipt.bookID && !$0.isReimbursementAdjustment }),
              Set(entries.filter { $0.kind == .expense && receipt.reimbursementBatchID != nil &&
                  $0.reimbursementBatchID == receipt.reimbursementBatchID }.map(\.id)).isSubset(of: receipt.claimSourceIDs),
              entries.filter({ $0.reimbursementAdjustmentReceiptID == receipt.id }).count <= 1,
              !entries.contains(where: { $0.sourceExpenseID == receipt.id }) else {
            return "这张凭证的源单或其他关联收款不完整，无法重新分摊。"
        }
        guard let amount = Money.parseMinorUnits(amountText), amount > 0 else { return "请输入大于零的金额，最多两位小数。" }
        guard date.timeIntervalSinceReferenceDate.isFinite, date <= Date(), sources.allSatisfy({ $0.date <= date }) else {
            return "报销时间必须在原支出时间至当前时间之间。"
        }
        if let accountID, !reimbursementReceiptAccounts.contains(where: { $0.id == accountID }) {
            return "请选择可用的人民币收款账户。"
        }
        return saveReimbursementReceipt(receipt, sources: sources, amount: amount, accountID: accountID, date: date, note: note)
    }

    /// The mobile confirmation sheet binds the originating book and complete claim selection.
    public func registerReimbursement(confirming selection: ReimbursementSelection, amountText: String,
                                      accountID: UUID?, date: Date, note: String,
                                      remainderPolicy: ReimbursementRemainderPolicy) -> String? {
        guard activeBook?.isArchived == false, selection.bookID == activeBookID, !selection.completed else {
            return "当前账本或报销状态已变化。"
        }
        if let accountID, !reimbursementReceiptAccounts.contains(where: { $0.id == accountID }) {
            return "请选择可用的人民币收款账户。"
        }
        if selection.expenseIDs.count == 1, let source = selection.expenseIDs.first {
            return applyReimbursement(expenseID: source, amountText: amountText, date: date, accountID: accountID,
                                      remainderPolicy: remainderPolicy, note: note, splitsPendingRemainder: true,
                                      expectedSelection: selection)
        }
        return applyReplicaBatchReimbursement(expenseIDs: selection.expenseIDs, accountID: accountID, date: date,
                                              amountText: amountText, expectedSelection: selection)
    }

    public func applyReimbursement(
        expenseID: UUID,
        amountText: String,
        date: Date,
        accountID: UUID?,
        remainderPolicy: ReimbursementRemainderPolicy,
        note suppliedNote: String? = nil,
        splitsPendingRemainder: Bool = false,
        expectedSelection: ReimbursementSelection? = nil
    ) -> String? {
        guard storageUsable else { return "本地数据未能安全读取，当前不能保存报销。" }
        guard let activeBookID else { return "找不到当前账本中的原支出。" }
        let matches = entries.filter { $0.id == expenseID && $0.bookID == activeBookID }
        guard matches.count == 1, let sourceExpense = matches.first, sourceExpense.kind == .expense else {
            return "找不到当前账本中的原支出。"
        }
        guard !sourceExpense.isInstallmentOwned && !sourceExpense.isRecurringOwned else { return "计划管理的流水不能直接报销。" }
        guard sourceExpense.isReimbursable,
              sourceExpense.reimbursementStatus == .pending || sourceExpense.reimbursementStatus == .partial else {
            return "这笔支出当前不在待报销状态。"
        }
        if let expectedSelection, expectedSelection != captureReimbursementSelection(expenseIDs: [expenseID], completed: false) {
            return "报销账单已变化，请重新打开后核对。"
        }
        let remainingMinor = remainingReimbursementMinor(for: expenseID)
        guard remainingMinor > 0 else { return "这笔支出没有剩余待报销金额。" }
        guard let amount = Money.parseMinorUnits(amountText), amount > 0 else {
            return "报销金额必须大于 0，最多输入两位小数。"
        }
        if let accountID {
            guard accounts.contains(where: { $0.id == accountID && !$0.isArchived && $0.currencyCode == "CNY" }) else { return "请选择有效的人民币报销到账账户。" }
        } else if !splitsPendingRemainder { return "请选择有效的报销到账账户。" }
        let now = Date()
        guard date >= sourceExpense.date, date <= now else {
            return "报销日期必须在原支出日期至当前日期之间。"
        }
        let reimbursedPart = min(amount, remainingMinor)
        var updatedExpense = sourceExpense
        updatedExpense.reimbursementAmountMinor += reimbursedPart
        updatedExpense.updatedAt = now
        if amount >= remainingMinor {
            updatedExpense.reimbursementStatus = .completed
        } else if remainderPolicy == .closeRemainder {
            updatedExpense.reimbursementStatus = .closed
        } else {
            updatedExpense.reimbursementStatus = .partial
        }

        // Stage 2 matches the original: completing part of a claim retains this
        // identity and creates a separate pending expense. Existing legacy callers
        // retain their pre-reconstruction partial-record semantics.
        var pendingRemainder: LedgerEntry?
        if splitsPendingRemainder && amount < remainingMinor && remainderPolicy == .keepPending {
            guard sourceExpense.splitLines.isEmpty, sourceExpense.currencyCode == "CNY", sourceExpense.originalAmountMinor == nil else {
                return "这笔账单包含外币或分账，请先按原金额报销。"
            }
            let difference = remainingMinor - amount
            updatedExpense.amountMinor -= difference
            // Both split amounts differ from the original typed amount. Keeping
            // its search representation would make each persisted row invalid.
            updatedExpense.priceSearchRepresentation = nil
            updatedExpense.reimbursementStatus = .completed
            var remainder = sourceExpense
            remainder.id = UUID();remainder.amountMinor = difference
            remainder.priceSearchRepresentation = nil
            remainder.discountMinor = 0;remainder.discountAccountID = nil
            remainder.feeMinor = 0;remainder.feeAccountID = nil
            remainder.retainAccountPostings(Set(sourceExpense.retainedAccountPostingIDs ?? []))
            remainder.reimbursementAmountMinor = 0;remainder.reimbursementStatus = .pending
            remainder.reimbursementSettled = nil;remainder.reimbursementBatchID = nil
            remainder.createdAt = now;remainder.updatedAt = now
            pendingRemainder = remainder
        }

        if splitsPendingRemainder {
            updatedExpense.reimbursementSettled = true
            updatedExpense.reimbursementAmountMinor = sourceExpense.reimbursementAmountMinor + (pendingRemainder == nil ? remainingMinor : amount)
            updatedExpense.reimbursementStatus = .completed
        }

        let incomeCategory = reimbursementSystemCategory(kind: .income, bookID: activeBookID)
        let categoryIsNew = !categories.contains(where: { $0.id == incomeCategory.id })
        let overageMinor = max(0, amount - remainingMinor)
        var note = suppliedNote ?? "报销：\(sourceExpense.category)"
        if overageMinor > 0 && !splitsPendingRemainder { note += "（登记时超额 \(Money.display(overageMinor))）" }
        var income = LedgerEntry(
            date: date,
            kind: .income,
            amountMinor: amount,
            accountID: accountID,
            sourceExpenseID: expenseID,
            category: incomeCategory.name,
            note: note,
            bookID: activeBookID,
            categoryID: incomeCategory.id,
            currencyCode: activeBook?.currencyCode ?? "CNY",
            excludeFromIncomeExpense: sourceExpense.excludeFromIncomeExpense,
            excludeFromBudget: sourceExpense.excludeFromBudget
        )
        income.createdAt = now
        income.updatedAt = now

        var rows = storedDocument.entries.filter { $0.bookID == activeBookID }
        guard let expenseIndex = rows.firstIndex(where: { $0.id == expenseID }) else { return "找不到当前账本中的原支出。" }
        rows[expenseIndex] = updatedExpense
        if let pendingRemainder { rows.append(pendingRemainder) }
        rows.append(income)
        if splitsPendingRemainder && pendingRemainder == nil && amount != remainingMinor {
            let underpaid = amount < remainingMinor
            var adjustment = LedgerEntry(date: (underpaid ? sourceExpense.date : date).addingTimeInterval(1), kind: underpaid ? .expense : .income, amountMinor: underpaid ? remainingMinor - amount : amount - remainingMinor, accountID: underpaid ? sourceExpense.accountID : accountID, category: underpaid ? sourceExpense.category : incomeCategory.name, note: suppliedNote.flatMap { $0.isEmpty ? nil : $0 } ?? sourceExpense.note, bookID: activeBookID, categoryID: underpaid ? sourceExpense.categoryID : incomeCategory.id, createdAt: now, updatedAt: now)
            adjustment.reimbursementAdjustmentReceiptID = income.id
            rows.append(adjustment)
        }
        let newCategories = categoryIsNew ? [incomeCategory] : []
        return commitReimbursementRows(rows, for: activeBookID, addingCategories: newCategories[...],
                                       failurePrefix: "保存报销失败")
    }

    public struct ReimbursementSelection: Equatable {
        let bookID: UUID
        public let expenseIDs: Set<UUID>
        public let completed: Bool
        public let pendingTotalMinor: Int64?
        fileprivate let rows: [LedgerEntry]
    }

    public struct ReimbursementAllocationPreview: Identifiable {
        public let source: LedgerEntry
        public let eligibleMinor: Int64
        public let receivedMinor: Int64
        public var id: UUID { source.id }
    }

    private func pendingReimbursementAmounts(_ sources: [LedgerEntry]) -> (total: Int64, byID: [UUID: Int64])? {
        var total: Int64 = 0
        var byID: [UUID: Int64] = [:]
        for source in sources {
            let remaining = remainingReimbursementMinor(for: source.id)
            let next = total.addingReportingOverflow(remaining)
            guard !next.overflow, byID.updateValue(remaining, forKey: source.id) == nil else { return nil }
            total = next.partialValue
        }
        return (total, byID)
    }

    public func previewReimbursementAllocations(selection: ReimbursementSelection,
                                                 amountText: String) -> [ReimbursementAllocationPreview]? {
        guard !selection.completed, selection.bookID == activeBookID,
              let amount = Money.parseMinorUnits(amountText), amount > 0 else { return nil }
        let sources = entries.filter { selection.expenseIDs.contains($0.id) }.sorted(by: Self.reimbursementSourceOrder)
        guard sources.count == selection.expenseIDs.count,
              sources.allSatisfy({ $0.bookID == activeBookID && $0.currencyCode == "CNY" && $0.originalAmountMinor == nil &&
                  [.pending, .partial].contains($0.reimbursementStatus) }),
              let eligible = pendingReimbursementAmounts(sources) else { return nil }
        let shares = Self.reimbursementAllocations(amount: amount, sources: sources) { eligible.byID[$0.id] ?? 0 }
        return sources.map { source in
            ReimbursementAllocationPreview(source: source, eligibleMinor: eligible.byID[source.id] ?? 0,
                                          receivedMinor: shares[source.id.uuidString] ?? 0)
        }
    }

    public func captureReimbursementSelection(expenseIDs: Set<UUID>, completed: Bool) -> ReimbursementSelection? {
        guard let bookID = activeBookID, !expenseIDs.isEmpty else { return nil }
        let sources = entries.filter { expenseIDs.contains($0.id) && $0.bookID == bookID && $0.kind == .expense && $0.isReimbursable }
        guard sources.allSatisfy({ !$0.isInstallmentOwned && !$0.isRecurringOwned }), sources.count == expenseIDs.count, sources.allSatisfy({
            completed ? $0.isSettledReimbursement : [.pending, .partial].contains($0.reimbursementStatus)
        }) else { return nil }
        let batches = completed ? Set(sources.compactMap(\.reimbursementBatchID)) : []
        let memberIDs = expenseIDs.union(entries.filter {
            $0.kind == .expense && $0.reimbursementBatchID.map(batches.contains) == true
        }.map(\.id))
        let receipts = Set(entries.filter { $0.kind == .income && !$0.claimSourceIDs.isDisjoint(with: memberIDs) }.map(\.id))
        let related = entries.filter {
            memberIDs.contains($0.id) || receipts.contains($0.id)
                || $0.reimbursementAdjustmentReceiptID.map(receipts.contains) == true
                || ($0.kind == .refund && $0.sourceExpenseID.map(memberIDs.contains) == true)
        }.sorted { $0.id.uuidString < $1.id.uuidString }
        let total = completed ? nil : pendingReimbursementAmounts(sources)?.total
        return ReimbursementSelection(bookID: bookID, expenseIDs: expenseIDs, completed: completed, pendingTotalMinor: total, rows: related)
    }

    public func applyReplicaBatchReimbursement(expenseIDs: Set<UUID>, accountID: UUID?, date: Date, amountText: String? = nil, remainderPolicy: ReimbursementRemainderPolicy = .closeRemainder, expectedSelection: ReimbursementSelection? = nil) -> String? {
        guard storageUsable, let activeBookID, !expenseIDs.isEmpty else { return "请选择待报销账单。" }
        if let expectedSelection, expectedSelection != captureReimbursementSelection(expenseIDs: expenseIDs, completed: false) {
            return "所选报销账单已变化，请重新核对后提交。"
        }
        // Ledger dates are persisted at whole-second precision. Sort using the
        // same precision before and after a reload so allocations remain stable.
        let sources = entries.filter { expenseIDs.contains($0.id) }.sorted(by: Self.reimbursementSourceOrder)
        guard sources.allSatisfy({ !$0.isInstallmentOwned && !$0.isRecurringOwned }), sources.count == expenseIDs.count, sources.allSatisfy({ $0.kind == .expense && $0.isReimbursable && $0.bookID == activeBookID && [.pending, .partial].contains($0.reimbursementStatus) && remainingReimbursementMinor(for: $0.id) > 0 }) else { return "部分账单已不在待报销状态。" }
        guard sources.allSatisfy({ $0.currencyCode == "CNY" && $0.originalAmountMinor == nil }) else { return "请先分别处理外币账单。" }
        if let accountID, !selectableAccounts(for: accountID).contains(where: { $0.id == accountID && !$0.isArchived && $0.currencyCode == "CNY" }) { return "请选择有效的人民币报销到账账户。" }
        guard date <= Date(), sources.allSatisfy({ $0.date <= date }) else { return "报销时间必须在原支出时间至当前时间之间。" }
        guard let (total, eligible) = pendingReimbursementAmounts(sources) else { return "报销合计超出范围。" }
        guard let amount = amountText.map(Money.parseMinorUnits) ?? total, amount > 0 else { return "报销金额必须大于0，最多输入两位小数。" }
        if sources.count == 1 {
            return applyReimbursement(expenseID: sources[0].id, amountText: Money.inputString(amount), date: date, accountID: accountID, remainderPolicy: remainderPolicy, note: "", splitsPendingRemainder: true)
        }
        // Allocations identify every source, including members with no cash allocation.
        // Settlement totals are independent from the aggregate actual receipt.
        let allocations = Self.reimbursementAllocations(amount: amount, sources: sources) { eligible[$0.id] ?? 0 }
        var rows = storedDocument.entries.filter { $0.bookID == activeBookID }
        var newCategories: [LedgerCategory] = []
        let batchID = UUID(), now = Date()
        let category = reimbursementSystemCategory(kind: .income, bookID: activeBookID)
        for index in rows.indices where expenseIDs.contains(rows[index].id) {
            guard let source = sources.first(where: { $0.id == rows[index].id }),
                  let remaining = eligible[source.id] else { return "部分账单已不在待报销状态。" }
            rows[index].reimbursementAmountMinor = source.reimbursementAmountMinor + remaining
            rows[index].reimbursementSettled = true
            rows[index].reimbursementStatus = .completed
            rows[index].reimbursementBatchID = batchID
            rows[index].updatedAt = now
        }
        var receipt = LedgerEntry(date: date, kind: .income, amountMinor: amount, accountID: accountID, sourceExpenseID: sources[0].id, category: category.name, note: "", bookID: activeBookID, categoryID: category.id, createdAt: now, updatedAt: now)
        receipt.reimbursementBatchID = batchID;receipt.reimbursementAllocations = allocations
        rows.append(receipt)
        if !categories.contains(where: { $0.id == category.id }) { newCategories.append(category) }
        if amount != total {
            let underpaid = amount < total
            let adjustmentCategory = underpaid ? reimbursementSystemCategory(kind: .expense, bookID: activeBookID) : category
            var adjustment = LedgerEntry(date: date.addingTimeInterval(1), kind: underpaid ? .expense : .income, amountMinor: underpaid ? total - amount : amount - total, accountID: accountID, category: adjustmentCategory.name, note: "", bookID: activeBookID, categoryID: adjustmentCategory.id, createdAt: now, updatedAt: now)
            adjustment.reimbursementAdjustmentReceiptID = receipt.id
            rows.append(adjustment)
            if !categories.contains(where: { $0.id == adjustmentCategory.id }),
               !newCategories.contains(where: { $0.id == adjustmentCategory.id }) {
                newCategories.append(adjustmentCategory)
            }
        }
        return commitReimbursementRows(rows, for: activeBookID, addingCategories: newCategories[...],
                                       failurePrefix: "保存报销失败")
    }

    public func cancelReplicaReimbursement(expenseIDs: Set<UUID>, expectedSelection: ReimbursementSelection? = nil) -> String? {
        guard storageUsable, let activeBookID, !expenseIDs.isEmpty else { return "请选择已报销账单。" }
        if let expectedSelection, expectedSelection != captureReimbursementSelection(expenseIDs: expenseIDs, completed: true) {
            return "所选报销账单已变化，请重新核对后提交。"
        }
        var rows = storedDocument.entries.filter { $0.bookID == activeBookID }
        let selected = rows.filter { expenseIDs.contains($0.id) && $0.kind == .expense && $0.isReimbursable }
        guard selected.count == expenseIDs.count, Set(selected.map(\.id)) == expenseIDs else {
            return "找不到当前账本中的报销账单。"
        }
        let batches = Set(selected.compactMap(\.reimbursementBatchID))
        let members = rows.filter {
            $0.kind == .expense && $0.isReimbursable && (expenseIDs.contains($0.id) || $0.reimbursementBatchID.map(batches.contains) == true)
        }
        let affected = Set(members.map(\.id))
        guard affected.count == members.count else { return "发现重号的关联报销账单，无法取消报销。" }
        let receipts = Set(rows.filter { $0.kind == .income && !$0.claimSourceIDs.isDisjoint(with: affected) }.map(\.id))
        rows.removeAll { receipts.contains($0.id) || $0.reimbursementAdjustmentReceiptID.map(receipts.contains) == true }
        for id in affected {
            if let index = rows.firstIndex(where: { $0.id == id && $0.kind == .expense }) {
                rows[index].reimbursementBatchID = nil
                rows[index].reimbursementSettled = nil
            }
            Self.refreshReimbursement(for: id, in: &rows, preserveClosed: false)
        }
        return commitReimbursementRows(rows, for: activeBookID, failurePrefix: "取消报销失败",
                                       balanceError: "取消报销后的账户余额超出范围。")
    }

    private func commitReimbursementRows(_ rows: [LedgerEntry], for bookID: UUID,
                                         addingCategories: ArraySlice<LedgerCategory> = [],
                                         failurePrefix: String,
                                         balanceError: String = "报销后的账户余额超出可保存范围，或账户币种不匹配。") -> String? {
        var document = storedDocument
        replaceRecordRows(rows, for: bookID, in: &document)
        document.categories.append(contentsOf: addingCategories)
        guard accountDocumentFitsAssetTotals(document) else { return balanceError }
        do {
            try commitRecordDocument(document, bookID: bookID)
            return nil
        } catch {
            return "\(failurePrefix)：\(error.localizedDescription)"
        }
    }

    public func canRecordRefund(for source: LedgerEntry) -> Bool {
        storageUsable && activeBook?.isArchived == false && source.bookID == activeBookID &&
            source.kind == .expense && !source.isReimbursementAdjustment &&
            !planOwnedEntryIDs(in: storedDocument).contains(source.id)
    }

    /// Store the independent payment, expense and destination currencies before calculating offsets.
    public func recordRefund(confirming source: LedgerEntry, amountText: String, currencyCode: String,
                             accountID: UUID, date: Date, note: String) -> String? {
        guard storageUsable, let book = activeBook, !book.isArchived, source.bookID == book.id,
              source.kind == .expense, entries.filter({ $0.id == source.id }) == [source] else {
            return "原支出或当前账本已变化，请重新打开。"
        }
        guard canRecordRefund(for: source) else {
            return "计划流水或报销差额不支持关联退款。"
        }
        guard date.timeIntervalSinceReferenceDate.isFinite,
              Calendar.current.startOfDay(for: date) >= Calendar.current.startOfDay(for: source.date) else { return "退款日期不能早于原支出。" }
        guard note.count <= 500 else { return "退款备注不能超过500个字。" }
        guard let account = selectableAccounts().first(where: { $0.id == accountID }),
              LedgerCurrency.codes.contains(currencyCode), book.currencyCode == "CNY" else {
            return "请选择可用的币种和退款到账账户。"
        }
        guard let input = Money.parseMinorUnits(amountText), input > 0 else { return "请输入大于零的退款金额，最多两位小数。" }
        let rate = currencyCode == source.currencyCode && currencyCode != "CNY"
            ? source.exchangeRate : cachedCurrencyRate(currencyCode)
        guard let rate, let base = LedgerCurrency.convert(input, rate: rate), base > 0 else {
            return "退款汇率无效或折合人民币不足一分。"
        }
        let recordedAt = Date()
        var refund = LedgerEntry(date: date, kind: .refund, amountMinor: base, accountID: accountID,
            sourceExpenseID: source.id, category: source.category, note: note, bookID: book.id,
            categoryID: source.categoryID, currencyCode: currencyCode, exchangeRate: currencyCode == "CNY" ? nil : rate,
            originalAmountMinor: currencyCode == "CNY" ? nil : input, createdAt: recordedAt, updatedAt: recordedAt)
        refund.tagIDs = source.tagIDs
        if let error = refund.captureRefundCurrency(for: source, account: account, accountRate: { cachedCurrencyRate($0) }) {
            return error
        }
        if account.currencyCode != "CNY", LedgerAccountValuation.nativeOrdinaryAmount(refund, account: account) == nil {
            return "所选到账账户无法记录此退款币种。"
        }
        var document = storedDocument
        var rows = entries + [refund]
        var categories = self.categories
        let count = categories.count
        Self.refreshReimbursement(for: source.id, in: &rows)
        Self.refreshReplicaReimbursementAdjustments(for: [source.id], entries: &rows, categories: &categories)
        replaceRecordRows(rows, for: book.id, in: &document)
        document.categories.append(contentsOf: categories.dropFirst(count))
        normalizeEntryStorage(&document)
        guard LedgerAccountValuation.validationError(in: document) == nil, accountDocumentFitsAssetTotals(document) else {
            return "退款后的账户余额或资产合计超出范围。"
        }
        do {
            try commitRecordDocument(document, bookID: book.id)
            return nil
        } catch { return error.localizedDescription }
    }

    public func cancelReplicaRefunds(expenseID: UUID) -> String? {
        guard storageUsable, let activeBookID else { return "找不到当前账本中的原支出。" }
        var document = storedDocument
        var rows = document.entries.filter { $0.bookID == activeBookID }
        let targets = rows.filter { $0.id == expenseID }
        guard targets.count == 1, targets.first?.kind == .expense else { return "找不到唯一的当前账本原支出。" }
        let oldCount = rows.count
        rows.removeAll { $0.kind == .refund && $0.sourceExpenseID == expenseID }
        guard rows.count < oldCount else { return confirmCurrentLedgerRevision() }
        var bookCategories = document.categories.filter { $0.bookID == activeBookID }
        let storedCategoryCount = bookCategories.count
        Self.refreshReimbursement(for: expenseID, in: &rows)
        Self.refreshReplicaReimbursementAdjustments(for: [expenseID], entries: &rows, categories: &bookCategories)
        replaceRecordRows(rows, for: activeBookID, in: &document)
        document.categories.append(contentsOf: bookCategories.dropFirst(storedCategoryCount))
        guard accountDocumentFitsAssetTotals(document) else { return "取消退款后的账户余额超出范围。" }
        do {
            try commitRecordDocument(document, bookID: activeBookID)
            return nil
        } catch {
            return "取消退款失败：\(error.localizedDescription)"
        }
    }

    public func recordBalanceAdjustment(accountID: UUID, targetBalanceText: String, note: String,
                                 countsAsIncomeExpense: Bool = false, balanceCutoff: Date? = nil) -> String? {
        guard storageUsable else { return "本地数据未能安全读取，当前不能调整余额。" }
        guard let activeBookID,
              let account = accounts.first(where: {
                  $0.id == accountID && ($0.bookID == activeBookID || $0.sharedAcrossBooks == true) && !$0.isArchived
              }) else {
            return "找不到当前账本中的可用账户。"
        }
        guard let targetBalance = Money.parseSignedMinorUnits(targetBalanceText) else {
            return "请输入有效余额，最多两位小数；负数请以减号开头。"
        }
        let now = Date()
        if let balanceCutoff, now >= balanceCutoff {
            return "余额统计日期已变化，请重新打开调整面板。"
        }

        var kind: EntryKind = .balanceAdjustment
        var amount = targetBalance
        var categoryID: UUID?
        var document = storedDocument
        if countsAsIncomeExpense {
            guard account.currencyCode == "CNY" else { return "此账户暂不支持将余额差额记为收支。" }
            let balance = assetDisplayActualBalance(account, in: document, asOf: balanceCutoff)
            let difference = targetBalance.subtractingReportingOverflow(balance)
            guard !difference.overflow, difference.partialValue != Int64.min else { return "余额差额过大，无法记为收支。" }
            if difference.partialValue == 0 { return confirmCurrentLedgerRevision() }
            kind = difference.partialValue > 0 ? .income : .expense
            amount = abs(difference.partialValue)
            if let category = categories.first(where: { $0.kind == kind && $0.name == "余额调整" && !$0.isArchived }) { categoryID = category.id }
            else {
                let category = LedgerCategory(bookID: activeBookID, name: "余额调整", kind: kind)
                document.categories.append(category)
                categoryID = category.id
            }
        }
        let adjustment = LedgerEntry(
            date: now,
            kind: kind,
            amountMinor: amount,
            accountID: accountID,
            category: EntryKind.balanceAdjustment.defaultCategory,
            note: note.trimmingCharacters(in: .whitespacesAndNewlines),
            bookID: activeBookID,
            categoryID: categoryID,
            currencyCode: account.currencyCode,
            createdAt: now,
            updatedAt: now
        )
        document.entries.append(adjustment)
        guard accountDocumentFitsAssetTotals(document) else { return "调整后的原币余额或人民币资产合计超出范围。" }
        if let balanceCutoff, assetDisplayActualBalance(account, in: document, asOf: balanceCutoff) != targetBalance {
            return "截止日期内还有影响余额的后续账单，请先核对这部分流水。"
        }
        do {
            try writeLedger(document)
            storedDocument = document
            publishActiveBook(activeBookID)
            return nil
        } catch {
            return "保存余额调整失败：\(error.localizedDescription)"
        }
    }

    public func repaymentAmountMinor(for accountID: UUID) -> Int64? {
        guard accounts.contains(where: { $0.id == accountID && $0.kind == .credit }) else { return nil }
        let balance = balanceMinor(for: accountID)
        guard balance != Int64.min else { return nil }
        return max(0, -balance)
    }

    public func creditStatementOutstandingMinor(for accountID: UUID, asOf now: Date, calendar: Calendar = .current,
                                               options: LedgerAssetOwnerOptions? = nil) -> Int64? {
        guard let account = creditAccount(accountID, options: options),
              let closed = CreditBillingCalendar(calendar: calendar).latestClosedStatement(account: account, asOf: now) else { return nil }
        let initial = assetDisplayActualBalance(account, in: storedDocument, asOf: closed.interval.end)
        var remaining = max(Decimal(0), -Decimal(initial))
        for row in creditRows(accountID, options: options) where row.entry.date >= closed.interval.end && row.entry.date <= now && accountPostingDate(row.entry, for: account) != nil {
            guard row.entry.kind != .balanceAdjustment, let change = row.change else { return nil }
            if change > 0 { remaining = max(0, remaining - Decimal(change)) }
        }
        guard remaining <= Decimal(Int64.max) else { return nil }
        return NSDecimalNumber(decimal: remaining).int64Value
    }

    public func creditUnbilledChargesMinor(for accountID: UUID, asOf now: Date, calendar: Calendar = .current,
                                        options: LedgerAssetOwnerOptions? = nil) -> Int64? {
        guard let account = creditAccount(accountID, options: options),
              let month = CreditBillingCalendar(calendar: calendar).statementMonth(containing: now, account: account),
              let interval = CreditBillingCalendar(calendar: calendar).interval(statementMonth: month, account: account) else { return nil }
        var charges: Decimal = 0
        if account.openingBalanceDate >= interval.start && account.openingBalanceDate <= now && account.openingBalanceDate < interval.end { charges -= Decimal(account.openingBalanceMinor) }
        for row in creditRows(accountID, options: options) where row.entry.date >= interval.start && row.entry.date < interval.end && row.entry.date <= now && accountPostingDate(row.entry, for: account) != nil {
            guard let change = row.change else { return nil }
            var cashChange = Decimal(change)
            // Payments affect total debt and the previous statement, not this
            // unbilled charge subtotal. Fees/discounts retain their own effects.
            if row.entry.kind == .transfer && row.entry.toAccountID == accountID { cashChange -= Decimal(row.entry.amountMinor) }
            charges -= cashChange
        }
        charges = max(0, charges)
        guard charges <= Decimal(Int64.max) else { return nil }
        return NSDecimalNumber(decimal: charges).int64Value
    }

    private func creditAccount(_ id: UUID, options: LedgerAssetOwnerOptions?) -> LedgerAccount? {
        let account: LedgerAccount?
        if let options { account = assetDisplayAccount(id: id, options: options) }
        else { account = accounts.first { $0.id == id } }
        return account?.kind == .credit ? account : nil
    }

    private func creditRows(_ id: UUID, options: LedgerAssetOwnerOptions?) -> [AccountLedgerRow] {
        if let options { return assetDisplayLedgerRows(for: id, options: options) }
        return accountLedgerRows(id)
    }

    public func makeRepaymentDraft(accountID: UUID, initialAmountMinor: Int64? = nil) -> EntryDraft {
        let draft = makeDraft(kind: .transfer)
        draft.fromAccountID = nil
        draft.toAccountID = accounts.first { $0.id == accountID && $0.kind == .credit && !$0.isArchived }?.id
        draft.feeAccountID = nil
        draft.discountAccountID = nil
        draft.amountText = initialAmountMinor.map { Money.inputString(max(0, $0)) } ?? ""
        return draft
    }

    /// Confirm and pay the latest closed statement in one store operation.
    public func repayCreditStatement(accountID: UUID, from fundingID: UUID,
                                     expectedAmountMinor: Int64, in bookID: UUID) -> String? {
        guard activeBookID == bookID, activeBook?.isArchived == false else { return "账本已切换，请重新打开账单。" }
        let choices = selectableAccounts(in: bookID)
        guard choices.contains(where: { $0.id == accountID && $0.kind == .credit && $0.currencyCode == "CNY" }),
              creditRepaymentSources(in: bookID).contains(where: { $0.id == fundingID }),
              fundingID != accountID else { return "请选择当前账本可用的付款账户和信用账户。" }
        guard expectedAmountMinor > 0,
              creditStatementOutstandingMinor(for: accountID, asOf: Date()) == expectedAmountMinor else {
            return "本期应还金额已变化，请重新打开账单。"
        }
        let draft = makeRepaymentDraft(accountID: accountID, initialAmountMinor: expectedAmountMinor)
        selectTransferSourceAccount(fundingID, draft: draft)
        if let error = draft.applyFullCreditRepayment(amountMinor: expectedAmountMinor, currencyCode: "CNY") { return error }
        return save(draft)
    }

    public func creditRepaymentSources(in bookID: UUID) -> [LedgerAccount] {
        selectableAccounts(in: bookID).filter { $0.kind != .credit && $0.kind != .loan }
    }

    /// Uses the same exclusive cutoff as the account balance and available credit.
    public func installmentDebtProjection(for accountID: UUID, asOf cutoff: Date? = nil,
                                          options: LedgerAssetOwnerOptions? = nil) -> LedgerInstallmentDebtProjection? {
        guard creditAccount(accountID, options: options) != nil else { return nil }
        let document = documentByReplacingActiveBook()
        let plans = LedgerInstallmentLedger.plans(in: document).filter { $0.creditAccountID == accountID }
        guard !plans.isEmpty else { return nil }
        return try? LedgerInstallmentDomain.debtProjection(
            for: plans, accountID: accountID, entries: LedgerInstallmentLedger.entrySnapshots(in: document), asOf: cutoff
        )
    }

    public func estimatedCreditAvailableMinor(for accountID: UUID, asOf cutoff: Date? = nil,
                                              options: LedgerAssetOwnerOptions? = nil) -> Int64? {
        guard let account = creditAccount(accountID, options: options),
              let limit = account.creditLimitMinor, limit >= 0 else { return nil }
        let balance = assetDisplayActualBalance(account, in: storedDocument, asOf: cutoff)
        let (available, overflow) = limit.addingReportingOverflow(balance)
        guard !overflow else { return nil }
        let document = documentByReplacingActiveBook()
        let plans = (document.installmentPlans ?? []).filter { $0.creditAccountID == accountID }
        guard !plans.isEmpty else { return available }
        let snapshot = LedgerInstallmentLedger.accountSnapshots(
            in: document, balances: [accountID: balance]
        ).first { $0.id == accountID }
        guard let snapshot else { return nil }
        return try? LedgerInstallmentDomain.availableCreditMinor(
            for: snapshot, plans: plans,
            entries: LedgerInstallmentLedger.entrySnapshots(in: document),
            asOf: cutoff
        )
    }

    public func balanceMinor(for accountID: UUID, asOf cutoff: Date? = nil) -> Int64 {
        guard let account = accounts.first(where: { $0.id == accountID }) else { return 0 }
        return assetDisplayActualBalance(account, in: storedDocument, asOf: cutoff)
    }

    /// Current balance for an account that is selectable in the requested book.
    public func balanceMinor(for accountID: UUID, in bookID: UUID?) -> Int64? {
        guard storageUsable, let bookID,
              storedDocument.books.contains(where: { $0.id == bookID && !$0.isArchived }),
              let account = storedDocument.accounts.first(where: {
                  $0.id == accountID && !$0.isArchived
                      && ($0.bookID == bookID || $0.sharedAcrossBooks == true)
              }) else { return nil }

        return assetDisplayActualBalance(account, in: storedDocument, asOf: nil)
    }

    public func assetBalanceMinor(for accountID: UUID, asOf cutoff: Date? = nil) -> Int64 {
        guard let account = accounts.first(where: { $0.id == accountID }) else { return 0 }
        let native = balanceMinor(for: accountID, asOf: cutoff)
        if account.currencyCode == "CNY" { return native }
        // Foreign-account writes require a validated persisted valuation snapshot.
        return LedgerAccountValuation.baseMinor(native, account: account) ?? 0
    }


    public struct AccountLedgerRow: Identifiable {
        public var id: UUID { entry.id }
        public let entry: LedgerEntry
        public let balance: Int64
        public let change: Int64?
    }

    public func accountLedgerRows(_ accountID: UUID) -> [AccountLedgerRow] {
        guard let account = accounts.first(where: { $0.id == accountID }) else { return [] }
        let input = assetDisplayEntries(for: account, in: storedDocument)
        let ordered = accountOrderedEntries(input, for: account)
        var running = account.nativeOpeningBalanceMinor
        var rows: [AccountLedgerRow] = []
        for entry in ordered where !entry.isReimbursementAdjustment && relatedAccountIDs(for: entry).contains(accountID) {
            let next = accountPostingDate(entry, for: account) != nil ? accountBalance(after: entry, accountID: accountID, previous: running) : running
            let change = next.subtractingReportingOverflow(running)
            rows.append(AccountLedgerRow(entry: entry, balance: next, change: change.overflow ? nil : change.partialValue))
            running = next
        }
        return rows.reversed()
    }

    public func accountFlowTotal(_ rows: [AccountLedgerRow], incoming: Bool) -> Int64? {
        var total: Int64 = 0
        for row in rows where row.entry.kind != .balanceAdjustment {
            guard let change = row.change else { return nil }
            if incoming ? change > 0 : change < 0 {
                guard change != Int64.min else { return nil }
                let amount = incoming ? change : -change
                let next = total.addingReportingOverflow(amount)
                guard !next.overflow else { return nil };total = next.partialValue
            }
        }
        return total
    }

    private func accountBalance(after entry: LedgerEntry, accountID: UUID, previous balance: Int64,
                                accountContext: LedgerAccount? = nil) -> Int64 {
        if entry.isReimbursementAdjustment { return balance }
        let account = accountContext ?? accounts.first { $0.id == accountID }
        let movement = account.flatMap { LedgerAccountValuation.nativePostingAmount(entry, account: $0) } ?? entry.amountMinor
            switch entry.kind {
            case .expense:
                if let paid = entry.foreignExpensePaidMinor {
                    return balance - (entry.accountID == accountID ? paid : 0)
                }
                let debitMinor: Int64
                if entry.splitLines.isEmpty {
                    debitMinor = entry.accountID == accountID ? movement : 0
                } else {
                    debitMinor = entry.splitLines
                        .filter { $0.accountID == accountID }
                        .reduce(Int64(0)) { $0 + $1.amountMinor }
                }
                var result = balance - debitMinor
                if entry.discountAccountID == accountID { result += entry.discountMinor }
                return result
            case .income:
                return balance + (entry.accountID == accountID ? movement : 0)
            case .refund:
                return balance + (entry.accountID == accountID ? movement : 0)
            case .transfer:
                var result = balance
                if entry.fromAccountID == accountID { result -= movement }
                if entry.toAccountID == accountID { result += movement }
                if entry.feeAccountID == accountID { result -= entry.feeMinor }
                if entry.discountAccountID == accountID { result += entry.discountMinor }
                return result
            case .balanceAdjustment:
                let currency = account?.currencyCode ?? "CNY"
                return entry.accountID == accountID && entry.currencyCode == currency ? entry.amountMinor : balance
            }
    }

    public func saveAccountProfile(_ id: UUID, name rawName: String, note: String, includesInAssets: Bool, selectableForRecords: Bool) -> String? {
        guard storageUsable else { return "本地数据未能读取。" }
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 60 else { return "请输入不超过60个字的账户名称。" }
        guard note.count <= 500 else { return "账户备注不能超过500个字。" }
        var document = storedDocument
        guard accounts.contains(where: { $0.id == id }), let index = document.accounts.firstIndex(where: { $0.id == id }) else { return "找不到当前账本中的账户。" }
        guard !document.accounts.contains(where: { $0.id != id && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else { return "已有同名账户。" }
        document.accounts[index].name = name
        document.accounts[index].note = note.isEmpty ? nil : note
        document.accounts[index].includesInAssets = includesInAssets ? nil : false
        document.accounts[index].selectableForRecords = selectableForRecords ? nil : false
        return commitAccountDocument(document)
    }

    public func accountForHistoricalDisplay(_ id: UUID?) -> LedgerAccount? {
        guard let id else { return nil }
        return accounts.first { $0.id == id } ?? storedDocument.accounts.first { $0.id == id }
    }

    public func accountName(_ id: UUID?) -> String {
        accountForHistoricalDisplay(id)?.name ?? "未选择账户"
    }

    public func entryTitle(_ entry: LedgerEntry) -> String {
        if entry.isReimbursementAdjustment { return entry.kind == .expense ? "报销支出" : "报销收入" }
        if entry.claimSourceIDs.count > 1 { return "批量报销" }
        if entry.kind == .income && entry.sourceExpenseID != nil { return "报销入账" }
        switch entry.kind {
        case .expense, .income:
            return entry.category.isEmpty ? entry.kind.title : entry.category
        case .transfer:
            return "\(transferEndpoint(entry.fromAccountID)) → \(transferEndpoint(entry.toAccountID))"
        case .refund:
            return "退款入账"
        case .balanceAdjustment:
            return EntryKind.balanceAdjustment.title
        }
    }

    public func remainingRefundMinor(for expenseID: UUID, excluding entryID: UUID? = nil) -> Int64 {
        guard let expense = entries.first(where: { $0.id == expenseID && $0.kind == .expense }) else { return 0 }
        if let applied = LedgerRefundIncome.preciseAppliedBaseMinor(for: expense, in: entries, matching: { $0.id != entryID }) {
            return max(0, expense.expensePaidMinor - applied)
        }
        let alreadyRefunded = Self.totalRefundedMinor(for: expenseID, in: entries) { $0.id != entryID }
        return Money.boundedMinor(max(0, Decimal(expense.expensePaidMinor) - alreadyRefunded))
    }

    public func refundedMinor(for expenseID: UUID, in sourceEntries: [LedgerEntry]? = nil) -> Int64 {
        Money.boundedMinor(Self.totalRefundedMinor(for: expenseID, in: sourceEntries ?? entries))
    }

    public func exactRefundedMinor(for expenseID: UUID) -> Decimal {
        Self.totalRefundedMinor(for: expenseID, in: entries)
    }

    private static func totalRefundedMinor(for expenseID: UUID, in entries: [LedgerEntry],
                                           matching: (LedgerEntry) -> Bool = { _ in true }) -> Decimal {
        entries
            .filter { $0.kind == .refund && $0.sourceExpenseID == expenseID && matching($0) }
            .reduce(Decimal(0)) { $0 + Decimal(max(0, $1.amountMinor)) }
    }

    private func countedRefundMinor(for expenseID: UUID, in sourceEntries: [LedgerEntry]? = nil) -> Int64 {
        Money.boundedMinor(Self.totalRefundedMinor(for: expenseID, in: sourceEntries ?? entries) {
            !$0.excludeFromIncomeExpense
        })
    }

    private func transferEndpoint(_ accountID: UUID?) -> String {
        guard let accountID else { return "外部账户" }
        return accountName(accountID)
    }

    private func referencesHiddenAccount(_ entry: LedgerEntry) -> Bool {
        let accountIDs: [UUID?]
        switch entry.kind {
        case .expense, .income, .refund:
            accountIDs = [entry.accountID, entry.discountAccountID] + entry.splitLines.map(\.accountID)
        case .transfer:
            accountIDs = [entry.fromAccountID, entry.toAccountID, entry.feeAccountID, entry.discountAccountID]
        case .balanceAdjustment:
            accountIDs = [entry.accountID]
        }
        let hiddenIDs = Set(storedDocument.accounts.filter(\.isHidden).map(\.id))
        return accountIDs.compactMap { $0 }.contains(where: hiddenIDs.contains)
    }

    public var imageStorage: LedgerImageStorage { LedgerImageStorage(directory: fileURL.deletingLastPathComponent()) }
    private var cachedPeriodRuleData: Data?
    private var cachedPeriodRules = LedgerPeriodRules()
    public var periodRules: LedgerPeriodRules {
        let data = preferences.data(forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
        if data != cachedPeriodRuleData {
            let values = data.flatMap { try? JSONDecoder().decode(LedgerLocalPreferenceSnapshot.RecordValues.self, from: $0) }
            cachedPeriodRules = LedgerPeriodRules(firstWeekday: values?.periodFirstWeekday,
                                                  monthStartDay: values?.periodMonthStartDay)
            cachedPeriodRuleData = data
        }
        return cachedPeriodRules
    }

    public var recordPreferencesSnapshot: LedgerLocalPreferenceSnapshot.RecordValues {
        preferences.data(forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey)
            .flatMap { try? JSONDecoder().decode(LedgerLocalPreferenceSnapshot.RecordValues.self, from: $0) }
            ?? .init()
    }
    private func prepareLedgerImages(_ selections: [LedgerImageSelection], allowedExisting: [String]) throws -> PreparedLedgerImages {
        if recordPreferencesSnapshot.billImagesEnabled == false,
           selections.contains(where: { if case .file = $0 { return true }; return false }) {
            throw NSError(domain: "ApolloCost.Images", code: 2, userInfo: [NSLocalizedDescriptionKey: "账单图片已关闭。请先在设置中开启，已有图片不会被删除。"])
        }
        return try imageStorage.prepare(selections, allowedExisting: allowedExisting,
            quality: LedgerImageQuality.normalized(recordPreferencesSnapshot.billImageQuality ?? "标准"))
    }
    var imagePickerDirectory: URL {
        if ["local.apollo.apollocost.stage1", "local.apollo.apollocost.stage2"].contains(Bundle.main.bundleIdentifier ?? "") { return fileURL.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("fictional-images", isDirectory: true) }
        return fileURL.deletingLastPathComponent().appendingPathComponent("image-import", isDirectory: true)
    }
    public func replaceImages(for entryID: UUID, with selection: [LedgerImageSelection]) -> String? {
        guard storageUsable, let activeBookID else { return "找不到当前账单。" }
        var document = storedDocument
        let matches = document.entries.indices.filter { document.entries[$0].id == entryID && document.entries[$0].bookID == activeBookID }
        guard matches.count == 1, let index = matches.first else { return "找不到唯一的当前账单。" }
        let entry = document.entries[index]
        guard entry.installmentPlanID == nil && entry.installmentTermID == nil && entry.installmentComponent == nil && !entry.isRecurringOwned else {
            return entry.isRecurringOwned ? "周期生成的账单暂不支持添加或更换图片。" : "分期本金和利息暂不支持添加或更换图片。"
        }
        let prepared: PreparedLedgerImages
        do { prepared = try prepareLedgerImages(selection, allowedExisting: entry.attachmentPaths) }
        catch { return error.localizedDescription }
        document.entries[index].attachmentPaths = prepared.paths
        document.entries[index].updatedAt = Date()
        do {
            try commitRecordDocument(document, bookID: activeBookID)
            return nil
        } catch {
            prepared.rollback()
            return "图片保存失败：" + error.localizedDescription
        }
    }

    public func makeDraft(kind: EntryKind, editing entryID: UUID? = nil, defaultAccountID: UUID? = nil) -> EntryDraft {
        let entry = entryID.flatMap { id in entries.first(where: { $0.id == id }) }
        let accountsForDraft: [LedgerAccount]
        if let entry {
            let linkedIDs = Set([
                entry.accountID, entry.fromAccountID, entry.toAccountID,
                entry.feeAccountID, entry.discountAccountID
            ].compactMap { $0 } + entry.splitLines.compactMap(\.accountID))
            accountsForDraft = storedDocument.accounts.filter { account in
                guard account.bookID == activeBookID || account.sharedAcrossBooks == true ||
                      entry.retainsPosting(to: account.id) else { return false }
                return !account.isArchived && (account.selectableForRecords != false || linkedIDs.contains(account.id)) && (showsHiddenAccountsAndBills || !account.isHidden || linkedIDs.contains(account.id))
            }.sorted { $0.sortOrder < $1.sortOrder }
        } else {
            accountsForDraft = selectableAccounts()
        }
        let retained = activeBookID.flatMap { lastOrdinaryAccountByBook[$0] }
        let preferred = defaultAccountID ?? ([EntryKind.expense, .income].contains(kind) ? retained : nil)
        let draft = EntryDraft(kind: kind, accounts: accountsForDraft, editing: entry, defaultAccountID: preferred,
                               requestedEditingID: entryID)
        if let entry, let category = categories.first(where: {
            $0.id == entry.categoryID && $0.bookID == entry.bookID && $0.kind == entry.kind && $0.isOrdinaryEntryCategory
        }) {
            draft.selectCategory(category)
        }
        if entry == nil, [.expense, .income].contains(kind),
           let account = accountsForDraft.first(where: { $0.id == draft.accountID }), account.currencyCode != "CNY" {
            selectRecordAccount(account.id, draft: draft)
        }
        return draft
    }

    var canReceiveExternalEntry: Bool {
        guard storageUsable, let activeBookID else { return false }
        return storedDocument.books.contains { $0.id == activeBookID && !$0.isArchived && $0.currencyCode == "CNY" }
    }

    /// Global within this ledger document, including entries in another book.
    /// Looking up a request never changes the selected book or preferences.
    public func externalEntry(for requestID: UUID) -> LedgerEntry? {
        guard storageUsable else { return nil }
        return documentByReplacingActiveBook().entries.first { $0.externalRequestID == requestID }
    }

    public func makeExternalEntryDraft(_ request: LedgerExternalEntryRequest, now: Date) throws -> EntryDraft {
        guard canReceiveExternalEntry, let bookID = activeBookID,
              request.bookID == nil || request.bookID == bookID,
              request.currencyCode == "CNY" else {
            throw externalEntryError("请在当前有效的人民币账本中打开记账请求，链接不能自动切换账本。")
        }
        let date = request.date ?? now
        guard date.timeIntervalSinceReferenceDate.isFinite,
              (1900...2100).contains(Calendar.current.component(.year, from: date)),
              request.amountMinor.map({ $0 > 0 }) ?? true, request.note.count <= 1_000 else {
            throw externalEntryError("记账请求的日期、金额或备注无效。")
        }
        if request.requestID == nil {
            guard request.kind == .expense, request.bookID == nil, request.amountMinor == nil,
                  request.date == nil, request.accountID == nil, request.fromAccountID == nil,
                  request.toAccountID == nil, request.categoryID == nil, request.note.isEmpty else {
                throw externalEntryError("预填记账请求必须包含有效的请求标识。")
            }
        }
        let kind: EntryKind
        switch request.kind {
        case .expense: kind = .expense
        case .income: kind = .income
        case .transfer: kind = .transfer
        }
        let document = documentByReplacingActiveBook()
        for id in [request.accountID, request.fromAccountID, request.toAccountID].compactMap({ $0 }) {
            guard externalAccountIsUsable(id, bookID: bookID, in: document) else {
                throw externalEntryError("请求指定的账户不存在、已隐藏或停用，或不属于当前可用的人民币账户范围。")
            }
        }
        if kind == .transfer {
            guard request.accountID == nil, request.categoryID == nil,
                  request.fromAccountID != nil || request.toAccountID != nil,
                  request.fromAccountID == nil || request.toAccountID == nil || request.fromAccountID != request.toAccountID else {
                throw externalEntryError("转账请求须指定至少一个有效端点，且转出转入不能相同。")
            }
        } else if request.fromAccountID != nil || request.toAccountID != nil {
            throw externalEntryError("普通支出和收入请求不能包含转账端点。")
        }
        let draft = makeDraft(kind: kind, defaultAccountID: request.accountID)
        draft.externalRequestID = request.requestID
        draft.externalURLBookID = bookID
        draft.targetBookID = bookID
        draft.amountText = request.amountMinor.map(Money.inputString) ?? ""
        draft.date = date
        draft.note = request.note
        draft.currencyCode = "CNY"
        draft.exchangeRate = nil
        draft.fromAccountID = nil
        draft.toAccountID = nil
        if kind == .transfer {
            draft.accountID = nil
            draft.fromAccountID = request.fromAccountID
            draft.toAccountID = request.toAccountID
            draft.feeAccountID = request.fromAccountID ?? request.toAccountID
            draft.discountAccountID = request.fromAccountID ?? request.toAccountID
        } else {
            if let id = request.accountID {
                draft.accountID = id
            } else if draft.accountID.map({ externalAccountIsUsable($0, bookID: bookID, in: document) }) != true {
                draft.accountID = document.accounts.filter { externalAccountIsUsable($0.id, bookID: bookID, in: document) }
                    .sorted { $0.sortOrder < $1.sortOrder }.first?.id
            }
            draft.feeAccountID = draft.accountID
            draft.discountAccountID = draft.accountID
            if let categoryID = request.categoryID {
                guard let category = document.categories.first(where: { $0.id == categoryID }),
                      externalCategoryIsUsable(category, kind: kind, bookID: bookID, in: document),
                      externalCategories(named: category.name, kind: kind, bookID: bookID, in: document).count == 1 else {
                    throw externalEntryError("请求分类不存在、类型或账本不符、已归档，或分类重名暂不能唯一定位。")
                }
                draft.selectCategory(category)
            } else {
                let candidates = document.categories.filter {
                    externalCategoryIsUsable($0, kind: kind, bookID: bookID, in: document) &&
                        externalCategories(named: $0.name, kind: kind, bookID: bookID, in: document).count == 1
                }.sorted { $0.sortOrder < $1.sortOrder }
                if let category = candidates.first(where: { $0.name == draft.category }) ?? candidates.first {
                    draft.selectCategory(category)
                } else {
                    draft.category = ""
                }
            }
        }
        return draft
    }

    private func externalAccountIsUsable(_ id: UUID, bookID: UUID, in document: LedgerDocument) -> Bool {
        let matches = document.accounts.filter { $0.id == id }
        guard matches.count == 1, let account = matches.first, let owner = account.bookID else { return false }
        return document.books.contains { $0.id == owner }
            && (owner == bookID || account.sharedAcrossBooks == true)
            && !account.isArchived && !account.isHidden && account.selectableForRecords != false
            && account.currencyCode == "CNY"
    }

    private func externalCategories(named name: String, kind: EntryKind, bookID: UUID, in document: LedgerDocument) -> [LedgerCategory] {
        document.categories.filter {
            $0.bookID == bookID && $0.kind == kind && $0.isOrdinaryEntryCategory &&
                $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame
        }
    }

    private func externalCategoryIsUsable(_ category: LedgerCategory, kind: EntryKind, bookID: UUID, in document: LedgerDocument) -> Bool {
        var current = category
        var visited = Set<UUID>()
        while true {
            guard visited.insert(current.id).inserted, current.bookID == bookID, current.kind == kind,
                  !current.isArchived, current.isOrdinaryEntryCategory else { return false }
            guard let parent = current.parentID else { return true }
            let matches = document.categories.filter { $0.id == parent }
            guard matches.count == 1, let value = matches.first else { return false }
            current = value
        }
    }

    private func validateExternalDraftScope(_ draft: EntryDraft) throws {
        guard let bound = draft.externalURLBookID else { return }
        guard canReceiveExternalEntry, activeBookID == bound,
              draft.targetBookID == nil || draft.targetBookID == bound, draft.editingEntryID == nil,
              [.expense, .income, .transfer].contains(draft.kind),
              draft.currencyCode == "CNY", draft.exchangeRate == nil, draft.sourceExpenseID == nil else {
            throw externalEntryError("此链接草稿已绑定打开时的人民币账本，请回原账本重新打开，不能随切本漂移保存。")
        }
        let document = documentByReplacingActiveBook()
        var ids = draft.kind == .transfer ? [draft.fromAccountID, draft.toAccountID] : [draft.accountID]
        if (Money.parseMinorUnits(draft.feeText) ?? 0) > 0 { ids.append(draft.feeAccountID) }
        if (Money.parseMinorUnits(draft.discountText) ?? 0) > 0 { ids.append(draft.discountAccountID) }
        if draft.isSplitPayment { ids += draft.splitLines.map(\.accountID) }
        guard ids.compactMap({ $0 }).allSatisfy({ externalAccountIsUsable($0, bookID: bound, in: document) }) else {
            throw externalEntryError("草稿引用的账户已隐藏、归档、停用或不再属于可用范围，请重新选择。")
        }
        if draft.kind == .transfer {
            guard draft.fromAccountID != nil || draft.toAccountID != nil else { throw externalEntryError("请保留至少一个转账端点。") }
        } else {
            let matches = externalCategories(named: draft.category, kind: draft.kind, bookID: bound, in: document)
            guard matches.count == 1, let category = matches.first,
                  externalCategoryIsUsable(category, kind: draft.kind, bookID: bound, in: document) else {
                throw externalEntryError("请选择当前账本中有效且可唯一定位的普通分类。")
            }
        }
    }

    private func externalEntryError(_ message: String) -> NSError {
        NSError(domain: "ApolloCost.ExternalEntry", code: 18,
                userInfo: [NSLocalizedDescriptionKey: message])
    }

    public func selectRecordAccount(_ id: UUID?, draft: EntryDraft) {
        let old = accounts.first { $0.id == draft.accountID }
        draft.accountID = id
        guard [.expense, .income].contains(draft.kind), !draft.isSplitPayment,
              let account = accounts.first(where: { $0.id == id }) else { return }
        if account.currencyCode != "CNY" || old?.currencyCode != "CNY" && old != nil {
            draft.currencyCode = account.currencyCode
            draft.exchangeRate = account.currencyCode == "CNY" ? nil : cachedCurrencyRate(account.currencyCode)
        }
    }

    public func selectTransferSourceAccount(_ id: UUID?, draft: EntryDraft) {
        let old = accounts.first { $0.id == draft.fromAccountID }
        draft.fromAccountID = id
        guard draft.kind == .transfer, let account = accounts.first(where: { $0.id == id }) else { return }
        if account.currencyCode != "CNY" || old?.currencyCode != "CNY" && old != nil {
            draft.currencyCode = account.currencyCode
            draft.exchangeRate = account.currencyCode == "CNY" ? nil : cachedCurrencyRate(account.currencyCode)
        }
    }

    /// Replace the confirmed local app dataset in one locked publication. Existing
    /// companion settings and files are preserved. Archive templates and filters
    /// are checked before replacing any of their referenced financial records.
    public func replaceLocalLedger(with document: LedgerDocument) -> String? {
        guard allowsLocalReplacement, storageUsable, filterStorageUsable, templateStorageUsable,
              assetGroupOrderStorageUsable else { return "当前本地账本无法安全重置。" }
        guard let first = document.books.filter({ !$0.isArchived }).min(by: { $0.sortOrder < $1.sortOrder })
        else { return "新账本至少需要一个可打开的账本。" }
        do {
            let candidate = LedgerBackupDocument(format: "ApolloCostBackup", schemaVersion: 2, createdAt: Date(),
                ledger: document, filters: savedFilters, templates: savedRecordTemplates)
            let review = try LedgerBackupInspector.preview(candidate)
            if let warning = review.warnings.first { return warning }
            guard review.filtersWithMissingReferences == 0, accountDocumentFitsAssetTotals(document) else {
                return "新账本的余额或已保存的筛选引用无效。"
            }
            try persistence.save(document, replacingEntireLedger: true) {
                try filterPersistence.verifySnapshot(savedFilters)
                try verifyRecordTemplateSnapshot()
                _ = try verifiedAssetGroupOrder()
            }
            storedDocument = document
            lastOrdinaryAccountByBook.removeAll()
            pendingDeleteID = nil
            books = document.books.sorted { $0.sortOrder < $1.sortOrder }
            publishActiveBook(first.id)
            rememberBookAfterRecordCommit(first.id)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    public func customRate(for code: String) -> String? {
        recordPreferencesSnapshot.customCurrencyRates?[code]
    }

    public func setCustomRate(_ rate: String?, for code: String) -> String? {
        guard storageUsable, LedgerRecordCurrencyOptions.foreignCodes.contains(code),
              rate.map({ LedgerCurrency.isValidCustomRate($0, for: code) }) ?? true else {
            return "请选择外币并输入有效的正汇率。"
        }
        return updateRecordPreferences { values in
            var rates = values.customCurrencyRates ?? [:]
            rates[code] = rate
            values.customCurrencyRates = rates.isEmpty ? nil : rates
        }
    }

    public var showsRefundReceipts: Bool { recordPreferencesSnapshot.showsRefundReceipts ?? true }
    public var showsReimbursementReceipts: Bool { recordPreferencesSnapshot.showsReimbursementReceipts ?? true }
    public var pendingReimbursementAllDates: Bool { recordPreferencesSnapshot.pendingReimbursementAllDates ?? false }

    public func setShowsRefundReceipts(_ value: Bool) -> String? {
        updateRecordPreferences { $0.showsRefundReceipts = value }
    }

    public func setShowsReimbursementReceipts(_ value: Bool) -> String? {
        updateRecordPreferences { $0.showsReimbursementReceipts = value }
    }

    public func setPendingReimbursementAllDates(_ value: Bool) -> String? {
        updateRecordPreferences { $0.pendingReimbursementAllDates = value }
    }

    public func setBudgetPeriodRules(firstWeekday: Int, monthStartDay: Int) -> String? {
        guard (1...2).contains(firstWeekday), (1...28).contains(monthStartDay) else { return "预算周期起始日无效。" }
        return updateRecordPreferences {
            $0.periodFirstWeekday = firstWeekday
            $0.periodMonthStartDay = monthStartDay
        }
    }

    public func updateRecordPreferences(_ edit: (inout LedgerLocalPreferenceSnapshot.RecordValues) -> Void) -> String? {
        guard storageUsable else { return "本地数据未能读取。" }
        let key = LedgerLocalPreferenceSnapshot.recordPreferencesKey
        do {
            var values = try preferences.data(forKey: key).map {
                try JSONDecoder().decode(LedgerLocalPreferenceSnapshot.RecordValues.self, from: $0)
            } ?? .init()
            edit(&values)
            let bytes = try JSONEncoder().encode(values)
            guard preferences.set(bytes, forKey: key) else {
                return preferences.lastErrorMessage ?? "本地设置保存失败。"
            }
            objectWillChange.send()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    public func cachedCurrencyRate(_ code: String, in targetBookID: UUID? = nil) -> String {
        if let targetBookID, !books.contains(where: { $0.id == targetBookID && !$0.isArchived }) { return "" }
        if code == "CNY" { return "1.00000000" }
        if let data = preferences.data(forKey: LedgerLocalPreferenceSnapshot.recordPreferencesKey),
           let settings = try? JSONDecoder().decode(LedgerLocalPreferenceSnapshot.RecordValues.self, from: data),
           let rate = settings.customCurrencyRates?[code], LedgerCurrency.isValidCustomRate(rate, for: code) {
            return rate
        }
        if let bookID = targetBookID ?? activeBookID {
            let isActive = bookID == activeBookID
            if let rate = LedgerCurrency.offlineReferenceRate(code, bookID: bookID,
                entries: isActive ? entries : storedDocument.entries,
                accounts: isActive ? accounts : storedDocument.accounts, now: Date()) {
                return rate
            }
        }
        // Frozen reference values for isolated previews; never presented as live quotes.
        if Bundle.main.bundleIdentifier == "local.apollo.apollocost.stage2" {
            return ["USD": "6.68507154", "HKD": "0.85215242", "GBP": "8.85283637"][code] ?? ""
        }
        if ["local.apollo.apollocost.stage1", "local.apollo.apollocost.stage2"].contains(Bundle.main.bundleIdentifier ?? "") {
            return ["USD": "6.68391185", "HKD": "0.85193385", "GBP": "8.90744917"][code] ?? ""
        }
        return ""
    }

    public func categories(in bookID: UUID) -> [LedgerCategory] {
        if bookID == activeBookID { return categories }
        return storedDocument.categories.filter { $0.bookID == bookID }
    }

    public func tags(in bookID: UUID) -> [LedgerTag] {
        documentByReplacingActiveBook().tags.filter { $0.isAvailable(in: bookID) }
    }

    public func recurringSelectableAccounts(in bookID: UUID, currencyCode: String? = nil) -> [LedgerAccount] {
        guard storageUsable, books.contains(where: { $0.id == bookID && !$0.isArchived && $0.currencyCode == "CNY" }) else {
            return []
        }
        return documentByReplacingActiveBook().accounts.filter { account in
            let ordinary = account.kind == .cash || account.kind == .bank ||
                (account.kind != .credit && account.kind != .loan && account.displayType.title == "其他资产")
            return account.bookID == bookID && account.sharedAcrossBooks != true &&
                LedgerRecurringDomain.accountAccepts(account.currencyCode, currencyCode: currencyCode) &&
                ordinary && !account.isArchived &&
                !account.isHidden && account.selectableForRecords != false
        }.sorted { $0.sortOrder < $1.sortOrder }
    }

    public func recurringAccountBalance(for accountID: UUID, in bookID: UUID, currencyCode: String? = nil) -> Int64? {
        guard let account = recurringSelectableAccounts(in: bookID, currencyCode: currencyCode).first(where: { $0.id == accountID }) else { return nil }
        return assetDisplayActualBalance(account, in: documentByReplacingActiveBook(), asOf: nil)
    }

    private func crossBookEntryIdentityError(_ entryIDs: Set<UUID>, in document: LedgerDocument) -> String? {
        var seen = Set<UUID>()
        guard document.entries.contains(where: { entryIDs.contains($0.id) && !seen.insert($0.id).inserted }) else { return nil }
        return "待迁移的账单或关联流水存在重复编号，无法跨账本移动。"
    }

    public func batchMoveRecords(entryIDs: Set<UUID>, to targetBookID: UUID) -> String? {
        guard storageUsable, let sourceBookID = activeBookID else { return "本地数据未能读取，当前不能移动账单。" }
        // Move only the selected records and their verified relationships in the persisted ledger.
        var document = storedDocument
        guard !entryIDs.isEmpty else { return "请先选择流水。" }
        let selected = document.entries.filter { entryIDs.contains($0.id) && $0.bookID == sourceBookID }
        guard selected.count == entryIDs.count,
              let source = document.books.first(where: { $0.id == sourceBookID }),
              let target = document.books.first(where: { $0.id == targetBookID && !$0.isArchived }) else { return "找不到所选账单或目标账本。" }
        guard selected.allSatisfy({ $0.installmentPlanID == nil && $0.installmentTermID == nil && $0.installmentComponent == nil && !$0.isRecurringOwned }) else {
            return selected.contains(where: \.isRecurringOwned)
                ? "周期生成的账单暂不支持跨账本移动。"
                : "分期本金和利息暂不支持跨账本移动。"
        }
        if targetBookID == sourceBookID { return nil }
        guard selected.allSatisfy({ $0.foreignTransfer == nil }) else { return "跨币种转账暂不支持批量迁移账本。" }
        guard source.currencyCode == "CNY", target.currencyCode == "CNY" else { return "不同本位币账本的批量迁移暂未开放。" }
        // BA/BF/BH runtime: a selected settled expense carries its single receipt
        // and the one matching statistical expense or income difference.
        // BL/BP move an intact two-source aggregate when BOTH parents are selected.
        // BS/BU also observed either ONE parent carrying an intact under/full/overpaid aggregate.
        var completedClaimReceipts: [UUID: LedgerEntry] = [:]
        var completedClaimDifferences: [UUID: LedgerEntry] = [:]
        var groupedClaimSources: Set<UUID> = []
        var groupedClaimRelated: [UUID: LedgerEntry] = [:]
        for receipt in document.entries where receipt.bookID == sourceBookID && receipt.isGroupedReimbursementReceipt && entryIDs.isSubset(of: receipt.claimSourceIDs) {
            guard let closure = validatedGroupedClaim(receipt, in: document, forBookMove: true) else { continue }
            guard receipt.claimSourceIDs == entryIDs || entryIDs.count == 1 else { continue }
            groupedClaimSources.formUnion(receipt.claimSourceIDs)
            for source in closure.sources where !entryIDs.contains(source.id) { groupedClaimRelated[source.id] = source }
            groupedClaimRelated[receipt.id] = receipt
            if let difference = closure.difference { groupedClaimRelated[difference.id] = difference }
        }
        for expense in selected where expense.kind == .expense && expense.isReimbursable && expense.reimbursementStatus == .completed {
            let linked = document.entries.filter { $0.sourceExpenseID == expense.id || $0.isClaimIncome(for: expense.id) }
            guard expense.amountMinor > 0, expense.reimbursementAmountMinor == expense.amountMinor,
                  expense.currencyCode == "CNY", expense.originalAmountMinor == nil,
                  expense.accountID != nil, expense.fromAccountID == nil, expense.toAccountID == nil,
                  expense.feeMinor == 0, expense.discountMinor == 0, expense.tagIDs.isEmpty,
                  expense.reimbursementBatchID == nil, expense.reimbursementAllocations == nil,
                  expense.reimbursementSettled != false, linked.count == 1, let receipt = linked.first,
                  receipt.kind == .income, receipt.sourceExpenseID == expense.id, receipt.bookID == sourceBookID,
                  receipt.amountMinor > 0, receipt.currencyCode == "CNY", receipt.originalAmountMinor == nil,
                  receipt.accountID != nil, receipt.fromAccountID == nil, receipt.toAccountID == nil,
                  receipt.feeMinor == 0, receipt.feeAccountID == nil, receipt.discountMinor == 0, receipt.discountAccountID == nil,
                  receipt.relatedLoanAccountID == nil, receipt.splitLines.isEmpty, receipt.tagIDs.isEmpty,
                  !receipt.isReimbursable, receipt.reimbursementStatus == .none, receipt.reimbursementAmountMinor == 0,
                  receipt.reimbursementBatchID == nil, receipt.reimbursementAllocations == nil, !receipt.isReimbursementAdjustment,
                  !document.entries.contains(where: { $0.sourceExpenseID == receipt.id }) else { continue }
            let differences = document.entries.filter { $0.reimbursementAdjustmentReceiptID == receipt.id }
            if receipt.amountMinor == expense.amountMinor {
                guard differences.isEmpty else { continue }
            } else {
                let underpaid = receipt.amountMinor < expense.amountMinor
                guard expense.reimbursementSettled == true, differences.count == 1, let difference = differences.first,
                      difference.bookID == sourceBookID, difference.kind == (underpaid ? .expense : .income),
                      difference.amountMinor == (underpaid ? expense.amountMinor - receipt.amountMinor : receipt.amountMinor - expense.amountMinor),
                      difference.accountID == (underpaid ? expense.accountID : receipt.accountID),
                      difference.categoryID == (underpaid ? expense.categoryID : receipt.categoryID),
                      difference.category == (underpaid ? expense.category : "报销收入"),
                      difference.currencyCode == "CNY", difference.originalAmountMinor == nil,
                      difference.sourceExpenseID == nil, difference.relatedLoanAccountID == nil,
                      difference.fromAccountID == nil, difference.toAccountID == nil,
                      difference.feeMinor == 0, difference.feeAccountID == nil, difference.discountMinor == 0, difference.discountAccountID == nil,
                      difference.splitLines.isEmpty, difference.tagIDs.isEmpty,
                      !difference.isReimbursable, difference.reimbursementStatus == .none, difference.reimbursementAmountMinor == 0,
                      difference.reimbursementBatchID == nil, difference.reimbursementAllocations == nil,
                      !document.entries.contains(where: { $0.sourceExpenseID == difference.id || $0.isClaimIncome(for: difference.id) }) else { continue }
                completedClaimDifferences[expense.id] = difference
            }
            completedClaimReceipts[expense.id] = receipt
        }
        guard selected.allSatisfy({ entry in
            let plainCurrency = entry.currencyCode == "CNY" && entry.originalAmountMinor == nil
            // AU/AW runtime: preserve the saved base/original/rate triple without repricing.
            let foreignOrdinary = [.expense, .income].contains(entry.kind) && entry.amountMinor > 0 && !entry.isReimbursable &&
                LedgerCurrency.codes.contains(entry.currencyCode) && entry.currencyCode != "CNY" &&
                entry.originalAmountMinor.map { $0 > 0 && LedgerCurrency.convert($0, rate: entry.exchangeRate ?? "") == entry.amountMinor } == true &&
                entry.accountID != nil && entry.fromAccountID == nil && entry.toAccountID == nil &&
                entry.feeMinor == 0 && entry.feeAccountID == nil && entry.discountMinor == 0 && entry.discountAccountID == nil &&
                !document.entries.contains { $0.sourceExpenseID == entry.id }
            let completedClaim = completedClaimReceipts[entry.id] != nil || groupedClaimSources.contains(entry.id)
            let unsettled = (entry.isReimbursable ? entry.kind == .expense && entry.reimbursementStatus == .pending && entry.reimbursementBatchID == nil && entry.reimbursementAllocations?.isEmpty != false && !document.entries.contains { $0.sourceExpenseID == entry.id } : entry.reimbursementStatus == .none) && entry.reimbursementAmountMinor == 0 && !document.entries.contains { ($0.sourceExpenseID == entry.id && $0.kind != .refund) || $0.isClaimIncome(for: entry.id) }
            return [.expense, .income, .transfer].contains(entry.kind) && entry.amountMinor >= 0 && entry.discountMinor >= 0 && entry.discountMinor <= entry.amountMinor && entry.feeMinor >= 0 && entry.sourceExpenseID == nil && entry.relatedLoanAccountID == nil && !entry.isReimbursementAdjustment && entry.splitLines.isEmpty && (completedClaim || unsettled) && (plainCurrency || foreignOrdinary)
        }) else { return "当前关联报销、借贷、组合付款或货币组合暂不支持批量迁移。" }
        // AO/AQ runtime: selecting an expense carries its receipts and computed excess income.
        let expenseIDs = Set(selected.filter { $0.kind == .expense }.map(\.id))
        let refunds = document.entries.filter { $0.kind == .refund && $0.sourceExpenseID.map(expenseIDs.contains) == true }
        guard refunds.allSatisfy({ refund in
            refund.bookID == sourceBookID && refund.amountMinor > 0 && refund.currencyCode == "CNY" && refund.originalAmountMinor == nil &&
            refund.relatedLoanAccountID == nil && refund.splitLines.isEmpty && refund.tagIDs.isEmpty &&
            refund.fromAccountID == nil && refund.toAccountID == nil && refund.feeMinor == 0 && refund.discountMinor == 0 &&
            !refund.isReimbursable && refund.reimbursementStatus == .none && refund.reimbursementAmountMinor == 0
        }) else { return "关联退款包含跨账本、外币或其他复杂字段，暂不能随原支出迁移。" }
        for expense in selected where expenseIDs.contains(expense.id) {
            var refunded: Int64 = 0
            for refund in refunds where refund.sourceExpenseID == expense.id {
                let next = refunded.addingReportingOverflow(refund.amountMinor)
                guard !next.overflow else { return "关联退款合计超出支持范围。" };refunded = next.partialValue
            }
        }
        let moving = selected + refunds + selected.compactMap { completedClaimReceipts[$0.id] } + selected.compactMap { completedClaimDifferences[$0.id] } + groupedClaimRelated.values.sorted { $0.id.uuidString < $1.id.uuidString }
        let movingIDs = Set(moving.map(\.id))
        if let error = crossBookEntryIdentityError(movingIDs, in: document) { return error }
        let selectedTagIDs = Set(selected.flatMap(\.tagIDs))
        guard selectedTagIDs.allSatisfy({ id in document.tags.contains { $0.id == id && $0.isAvailable(in: sourceBookID) && $0.isArchived != true } }) else { return "账单的标签不存在、已归档或不属于可用范围。" }
        let selectedTags = document.tags.filter { selectedTagIDs.contains($0.id) }
        guard selectedTags.allSatisfy({ tag in !document.tags.contains { $0.id != tag.id && $0.name.localizedCaseInsensitiveCompare(tag.name) == .orderedSame } }) else { return "其他账本有同名但不同身份的标签，请先整理标签后再迁移。" }
        let accountIDs = Set(moving.flatMap { entry in [entry.accountID,entry.fromAccountID,entry.toAccountID,entry.feeMinor > 0 ? entry.feeAccountID : nil,entry.discountMinor > 0 ? entry.discountAccountID : nil].compactMap { $0 } })
        guard !accountIDs.contains(where: { planUsesAccount($0, in: document) }) else {
            return "所选账单使用了分期或周期计划关联的账户，跨账本迁移无法更改这些账户的共享范围。"
        }
        guard accountIDs.allSatisfy({ id in
            guard let account = document.accounts.first(where: { $0.id == id && !$0.isArchived }) else { return false }
            if account.currencyCode == "CNY" { return true }
            // AY runtime: moving native ordinary entries changes book ownership only.
            guard LedgerCurrency.codes.contains(account.currencyCode), account.kind != .credit, account.kind != .loan else { return false }
            let touching = moving.filter { [$0.accountID, $0.fromAccountID, $0.toAccountID, $0.feeAccountID, $0.discountAccountID].contains(id) }
            return !touching.isEmpty && touching.allSatisfy { LedgerAccountValuation.nativeOrdinaryAmount($0, account: account) != nil }
        }) else { return "账单账户不存在、已归档或包含尚未支持的外币账户交易。" }
        var mapped: [UUID: LedgerCategory] = [:]
        for entry in moving where entry.kind != .transfer {
            let sourceCategory = document.categories.first { $0.id == entry.categoryID && $0.bookID == sourceBookID && $0.kind == entry.kind }
                ?? document.categories.first { $0.bookID == sourceBookID && $0.kind == entry.kind && $0.name == entry.category }
            guard let sourceCategory else { return "所选账单的分类无法确认，请先补全分类。" }
            if let parentID = sourceCategory.parentID {
                guard !sourceCategory.isArchived, document.categories.contains(where: { $0.id == parentID && $0.bookID == sourceBookID && $0.kind == sourceCategory.kind && $0.parentID == nil && !$0.isArchived }) else { return "原二级分类的层级不完整或已归档，请先整理分类。" }
            }
            if mapped[sourceCategory.id] != nil { continue }
            let candidates = document.categories.filter { $0.bookID == targetBookID && $0.kind == entry.kind && $0.name == sourceCategory.name && $0.isOrdinaryEntryCategory == sourceCategory.isOrdinaryEntryCategory }
            guard candidates.count <= 1 else { return "目标账本的同名分类存在歧义，请先整理分类。" }
            if let match = candidates.first {
                guard !match.isArchived, match.parentID == nil || document.categories.contains(where: { $0.id == match.parentID && !$0.isArchived }) else { return "目标账本的对应分类已归档，请先恢复分类。" }
                mapped[sourceCategory.id] = match
            } else {
                // Source runtime AM: copy only the selected missing child as a root.
                // Returning to a book with that existing child reuses its identity above.
                let maximum = document.categories.filter { $0.bookID == targetBookID && $0.kind == entry.kind && $0.parentID == nil }.map(\.sortOrder).max() ?? -1
                guard maximum < Int.max else { return "目标分类顺序超出支持范围。" }
                var copiedOrder = maximum + 1
                // AY/CL/DC/DE: income copies use the source root context, not
                // flattened child rows. DE also retains the archived middle root
                // in this context. Its cache-refresh behavior remains unobserved.
                // Equal target slots keep existing categories and earlier copies
                // first; mapping follows the stored selected-record sequence.
                let sourceCategories = document.categories.filter { $0.bookID == sourceBookID && $0.kind == entry.kind }
                let sourceRoots = sourceCategories.filter { $0.parentID == nil }.sorted { $0.sortOrder < $1.sortOrder }
                let denseRoots = sourceRoots.enumerated().allSatisfy { $0.offset == $0.element.sortOrder }
                let sourceChildren = sourceCategories.filter { $0.parentID != nil }
                let rootIDs = Set(sourceRoots.map(\.id))
                let denseChildren = sourceChildren.allSatisfy { $0.parentID.map(rootIDs.contains) == true } &&
                    Dictionary(grouping: sourceChildren, by: { $0.parentID! }).values.allSatisfy { siblings in
                        siblings.sorted { $0.sortOrder < $1.sortOrder }.enumerated().allSatisfy { $0.offset == $0.element.sortOrder }
                    }
                if entry.kind == .income, !sourceCategory.isArchived,
                   denseRoots, denseChildren {
                    copiedOrder = sourceRoots.count
                }
                let category = LedgerCategory(bookID: targetBookID, name: sourceCategory.name, kind: entry.kind, symbolName: sourceCategory.symbolName, colorHex: sourceCategory.colorHex, sortOrder: copiedOrder, isReimbursementSystemCategory: sourceCategory.isReimbursementSystemCategory)
                document.categories.append(category);mapped[sourceCategory.id] = category
            }
        }
        let privateAccounts = Set(document.accounts.filter {
            $0.bookID != targetBookID && $0.sharedAcrossBooks != true
        }.map(\.id))
        let now = Date()
        for index in document.entries.indices where movingIDs.contains(document.entries[index].id) {
            let entry = document.entries[index]
            if entry.kind != .transfer {
                guard let sourceCategory = document.categories.first(where: { $0.id == entry.categoryID && $0.bookID == sourceBookID && $0.kind == entry.kind }) ?? document.categories.first(where: { $0.bookID == sourceBookID && $0.kind == entry.kind && $0.name == entry.category }), let targetCategory = mapped[sourceCategory.id] else { return "所选账单的目标分类无法确认。" }
                document.entries[index].categoryID = targetCategory.id;document.entries[index].category = targetCategory.name
            }
            document.entries[index].bookID = targetBookID;document.entries[index].updatedAt = now
            document.entries[index].retainAccountPostings(privateAccounts)
        }
        for index in document.tags.indices where selectedTagIDs.contains(document.tags[index].id) { document.tags[index].sharedAcrossBooks = true }
        let upgraded = prepareBookMoveSchema(&document, retainingPostings: moving.contains {
            !$0.referencedAccountIDs.isDisjoint(with: privateAccounts)
        })
        guard accountDocumentFitsAssetTotals(document) else { return "迁移后的账户金额或资产合计超出支持范围。" }
        do {
            let backupLabel = upgraded ? "before-batch-book-move" : nil
            try persistence.save(document, backupLabel: backupLabel)
            storedDocument = document
            publishActiveBook(targetBookID)
            rememberBookAfterRecordCommit(targetBookID)
            return nil
        } catch { return "批量迁移失败：" + error.localizedDescription }
    }

    private func prepareBookMoveSchema(_ document: inout LedgerDocument, retainingPostings: Bool) -> Bool {
        let oldVersion = document.schemaVersion
        let requiredVersion = retainingPostings ? LedgerDocument.retainedAccountPostingSchemaVersion : 11
        document.schemaVersion = max(oldVersion, requiredVersion)
        if oldVersion < LedgerScreenshotImportReceipt.schemaVersion,
           document.schemaVersion > LedgerScreenshotImportReceipt.schemaVersion {
            document.screenshotImportReceipts = []
        }
        return oldVersion < requiredVersion
    }

    private func supportsDirectSplitBookMove(_ entry: LedgerEntry, document: LedgerDocument) -> Bool {
        guard entry.kind == .expense, entry.amountMinor > 0, entry.splitLines.count == 2,
              Set(entry.splitLines.map(\.id)).count == 2,
              Set(entry.splitLines.compactMap(\.accountID)).count == 2,
              entry.accountID == entry.splitLines.first?.accountID,
              entry.splitLines.allSatisfy({ line in
                  line.amountMinor > 0 && line.categoryID == entry.categoryID && line.category == entry.category &&
                  document.accounts.contains { $0.id == line.accountID && $0.kind == .cash && $0.currencyCode == "CNY" && !$0.isArchived && !$0.isHidden && $0.selectableForRecords != false && ($0.bookID == entry.bookID || $0.sharedAcrossBooks == true || entry.retainsPosting(to: $0.id)) }
              }),
              entry.splitLines.reduce(Decimal(0), { $0 + Decimal($1.amountMinor) }) == Decimal(entry.amountMinor),
              document.categories.contains(where: { $0.id == entry.categoryID && $0.bookID == entry.bookID && $0.kind == .expense && $0.parentID == nil && !$0.isArchived }),
              document.books.contains(where: { $0.id == entry.bookID && $0.currencyCode == "CNY" }),
              entry.fromAccountID == nil, entry.toAccountID == nil,
              entry.currencyCode == "CNY", entry.originalAmountMinor == nil, entry.exchangeRate == nil,
              entry.feeMinor == 0, entry.feeAccountID == nil, entry.originalFeeMinor == nil,
              entry.discountMinor == 0, entry.discountAccountID == nil, entry.originalDiscountMinor == nil,
              entry.tagIDs.isEmpty, entry.attachmentPaths.isEmpty, entry.location == nil,
              entry.relatedLoanAccountID == nil, !entry.isReimbursable, entry.reimbursementStatus == .none,
              entry.reimbursementBatchID == nil, entry.reimbursementAllocations == nil, entry.reimbursementSettled == nil,
              !entry.isReimbursementAdjustment, !entry.excludeFromIncomeExpense, !entry.excludeFromBudget else { return false }
        return true
    }

    func moveEntry(_ entryID: UUID, to targetBookID: UUID, categoryID: UUID) -> String? {
        guard storageUsable else { return "本地数据未能读取，当前不能移动账单。" }
        var updated = storedDocument
        guard let index = updated.entries.firstIndex(where: { $0.id == entryID && $0.bookID == activeBookID }),
              let target = updated.books.first(where: { $0.id == targetBookID && !$0.isArchived }) else { return "找不到原账单或目标账本。" }
        let original = updated.entries[index]
        guard original.installmentPlanID == nil && original.installmentTermID == nil && original.installmentComponent == nil && !original.isRecurringOwned else {
            return original.isRecurringOwned ? "周期生成的账单由计划管理，暂不支持跨账本移动。" : "分期本金和利息由计划统一管理，暂不支持跨账本移动。"
        }
        guard original.bookID != targetBookID else { return nil }
        if let error = crossBookEntryIdentityError([entryID], in: updated) { return error }
        let splitCashExpense = supportsDirectSplitBookMove(original, document: updated)
        // DI: detail book editing keeps one existing globally shared tag on a
        // plain CNY cash expense and requires an explicit destination category.
        let taggedCashExpense = original.kind == .expense && original.amountMinor > 0 && original.tagIDs.count == 1 &&
            updated.tags.contains(where: { $0.id == original.tagIDs.first && $0.sharedAcrossBooks == true && $0.isArchived != true && $0.isAvailable(in: original.bookID) && $0.isAvailable(in: targetBookID) }) &&
            updated.accounts.contains(where: { $0.id == original.accountID && $0.kind == .cash && $0.currencyCode == "CNY" && !$0.isArchived && !$0.isHidden && $0.selectableForRecords != false && ($0.bookID == original.bookID || $0.sharedAcrossBooks == true || original.retainsPosting(to: $0.id)) }) &&
            original.fromAccountID == nil && original.toAccountID == nil && original.feeMinor == 0 && original.feeAccountID == nil &&
            original.discountMinor == 0 && original.discountAccountID == nil && original.originalDiscountMinor == nil && original.originalFeeMinor == nil &&
            original.attachmentPaths.isEmpty && original.location == nil && original.relatedLoanAccountID == nil &&
            !original.isReimbursable && original.reimbursementStatus == .none && original.reimbursementBatchID == nil &&
            original.reimbursementAllocations == nil && original.reimbursementSettled == nil && !original.isReimbursementAdjustment &&
            !original.excludeFromIncomeExpense && !original.excludeFromBudget
        guard [.expense, .income, .transfer].contains(original.kind), original.sourceExpenseID == nil,
              !updated.entries.contains(where: { ($0.sourceExpenseID == entryID || $0.isClaimIncome(for: entryID)) }), (original.splitLines.isEmpty || splitCashExpense),
              (original.tagIDs.isEmpty || taggedCashExpense), original.reimbursementAmountMinor == 0,
              original.currencyCode == "CNY", original.originalAmountMinor == nil, target.currencyCode == "CNY" else {
            return "当前账单的关联字段或货币暂不支持跨账本移动。"
        }
        guard let category = updated.categories.first(where: { $0.id == categoryID && $0.bookID == targetBookID && $0.kind == original.kind && !$0.isArchived }) else { return "请选择目标账本的有效分类。" }
        guard !splitCashExpense || category.parentID == nil else { return "组合付款暂不支持迁移到二级分类。" }
        var accountIDs = Set([original.accountID, original.fromAccountID, original.toAccountID,
                              original.feeMinor > 0 ? original.feeAccountID : nil,
                              original.discountMinor > 0 ? original.discountAccountID : nil].compactMap { $0 })
        if splitCashExpense { accountIDs.formUnion(original.splitLines.compactMap(\.accountID)) }
        guard !accountIDs.contains(where: { planUsesAccount($0, in: updated) }) else {
            return "此账单使用了分期或周期计划关联的账户，跨账本迁移无法更改这些账户的共享范围。"
        }
        guard accountIDs.allSatisfy({ id in updated.accounts.contains { $0.id == id && !$0.isArchived } }) else { return "账单账户不存在或已归档。" }
        updated.entries[index].bookID = targetBookID
        let retained = Set(updated.accounts.filter {
            accountIDs.contains($0.id) && $0.bookID != targetBookID && $0.sharedAcrossBooks != true
        }.map(\.id))
        updated.entries[index].retainAccountPostings(retained)
        updated.entries[index].categoryID = category.id
        updated.entries[index].category = category.name
        if splitCashExpense {
            for line in updated.entries[index].splitLines.indices {
                updated.entries[index].splitLines[line].categoryID = category.id
                updated.entries[index].splitLines[line].category = category.name
            }
        }
        updated.entries[index].updatedAt = Date()
        let upgraded = prepareBookMoveSchema(&updated, retainingPostings: !retained.isEmpty)
        do {
            let backupLabel = upgraded ? "before-detail-book-move" : nil
            try persistence.save(updated, backupLabel: backupLabel)
            storedDocument = updated
            publishActiveBook(targetBookID)
            rememberBookAfterRecordCommit(targetBookID)
            return nil
        } catch { return "移动账单失败：\(error.localizedDescription)" }
    }

    public func saveAndPrepareNext(_ draft: EntryDraft, defaultAccountID: UUID? = nil, allowsHiddenAccounts: Bool? = nil) -> String? {
        let editingID = draft.editingEntryID
        if let message = save(draft) { return message }
        let choices = selectableAccounts(includesHidden: allowsHiddenAccounts)
        let retained = [.expense, .income].contains(draft.kind) && choices.contains { $0.id == draft.accountID } ? draft.accountID : nil
        let preferred = defaultAccountID.flatMap { id in choices.contains(where: { $0.id == id }) ? id : nil } ?? retained
        draft.resetForNextRecord(accounts: choices, defaultAccountID: preferred)
        if let id = draft.accountID, accounts.first(where: { $0.id == id })?.currencyCode != "CNY" { selectRecordAccount(id, draft: draft) }
        guard let activeBookID else { return nil }
        if let editingID, let categoryID = entries.first(where: { $0.id == editingID })?.categoryID {
            if let category = availableCategory(categoryID, kind: draft.kind, bookID: activeBookID, in: categories) {
                draft.selectCategory(category)
                return nil
            }
            draft.category = draft.kind.defaultCategory
        }
        let candidates = categories.filter { $0.kind == draft.kind && $0.bookID == activeBookID && $0.isOrdinaryEntryCategory && !$0.isArchived }
        if let match = candidates.first(where: {
            $0.name == draft.category && availableCategory($0.id, kind: draft.kind, bookID: activeBookID, in: categories) != nil
        }) ?? candidates.filter({ $0.parentID == nil }).min(by: { $0.sortOrder < $1.sortOrder }) {
            draft.selectCategory(match)
        }
        return nil
    }

    private func saveDraft(_ draft: EntryDraft, in targetBookID: UUID) -> String? {
        guard storageUsable else { return "本地数据未能读取，当前不能保存跨账本草稿。" }
        guard let sourceBookID = activeBookID else { return "请先选择账本。" }
        let document = storedDocument
        guard let target = document.books.first(where: { $0.id == targetBookID && !$0.isArchived }), target.currencyCode == "CNY",
              [.expense, .income, .transfer].contains(draft.kind), draft.tagIDs.isEmpty, !draft.isSplitPayment,
              draft.sourceExpenseID == nil, draft.currencyCode == nil || draft.currencyCode == "CNY" else { return "此账单的关联字段或货币暂不支持跨账本保存。" }
        let original = draft.editingEntryID.flatMap { id in document.entries.first { $0.id == id && $0.bookID == sourceBookID } }
        if draft.editingEntryID != nil && original == nil { return "找不到要编辑的原账单。" }
        if let original {
            if let error = crossBookEntryIdentityError([original.id], in: document) { return error }
            guard original.installmentPlanID == nil && original.installmentTermID == nil && original.installmentComponent == nil && !original.isRecurringOwned else {
                return original.isRecurringOwned ? "周期生成的账单由计划管理，暂不支持跨账本保存。" : "分期本金和利息由计划统一管理，暂不支持跨账本保存。"
            }
            guard original.foreignTransfer == nil, original.sourceExpenseID == nil, !document.entries.contains(where: { ($0.sourceExpenseID == original.id || $0.isClaimIncome(for: original.id)) }),
                  original.tagIDs.isEmpty, original.splitLines.isEmpty, original.reimbursementAmountMinor == 0,
                  original.currencyCode == "CNY", original.originalAmountMinor == nil else { return "关联退款、已报销、标签、组合付款或外币账单暂不能跨账本保存。" }
        }
        let category: LedgerCategory?
        if let id = draft.selectedCategoryID {
            category = availableCategory(id, kind: draft.kind, bookID: targetBookID, in: document.categories)
        } else {
            category = document.categories.first {
                $0.bookID == targetBookID && $0.kind == draft.kind && !$0.isArchived && $0.name == draft.category
            }
        }
        guard let category else { return "请选择目标账本中的分类。" }
        var ids = draft.kind == .transfer ? [draft.fromAccountID, draft.toAccountID] : [draft.accountID]
        if draft.kind == .transfer && (Money.parseMinorUnits(draft.feeText) ?? 0) > 0 { ids.append(draft.feeAccountID) }
        if [.expense, .transfer].contains(draft.kind) && (Money.parseMinorUnits(draft.discountText) ?? 0) > 0 { ids.append(draft.discountAccountID) }
        let accountIDs = Set(ids.compactMap { $0 })
        let originalAccountIDs = original?.kind == draft.kind ? original?.referencedAccountIDs ?? [] : []
        guard !accountIDs.contains(where: { planUsesAccount($0, in: document) }) else {
            return "所选账户关联了分期或周期计划。跨账本保存时，请另选账户。"
        }
        guard accountIDs.allSatisfy({ id in document.accounts.first(where: { $0.id == id })?.currencyCode == "CNY" }) else { return "跨币种账户暂不支持跨账本保存。" }
        let permittedAccounts = document.accounts.filter { account in
            !account.isArchived && (account.bookID == targetBookID || account.sharedAcrossBooks == true ||
                                   originalAccountIDs.contains(account.id))
        }
        guard accountIDs.isSubset(of: Set(permittedAccounts.map(\.id))) else { return "请选择目标账本或已共享的账户。" }
        let retained = Set(permittedAccounts.filter {
            accountIDs.contains($0.id) && $0.bookID != targetBookID && $0.sharedAcrossBooks != true
        }.map(\.id))
        var prepared = document
        if let original, let i = prepared.entries.firstIndex(where: { $0.id == original.id }) {
            prepared.entries[i].bookID = targetBookID
            prepared.entries[i].categoryID = category.id
            prepared.entries[i].category = category.name
            prepared.entries[i].retainAccountPostings(retained)
        }
        let upgraded = prepareBookMoveSchema(&prepared, retainingPostings: !retained.isEmpty)
        let backupLabel = upgraded ? "before-record-book-move" : nil
        return saveRecord(draft, in: prepared, book: target, backupLabel: backupLabel)
    }

    func previewCSVImport(data: Data, fileName: String) async -> LedgerCSVImportPreview {
        await previewFileImport(data: data, fileName: fileName, isWechat: false)
    }

    func previewWechatImportForCommit(data: Data, fileName: String, handleTransfers: Bool = true, refundSources: [Int: UUID] = [:]) async -> LedgerCSVImportPreview {
        await previewFileImport(data: data, fileName: fileName, isWechat: true, handleTransfers: handleTransfers, prepareOrdinary: true, refundSources: refundSources)
    }

    func previewWechatImport(data: Data, fileName: String, handleTransfers: Bool = true) async -> LedgerCSVImportPreview {
        await previewFileImport(data: data, fileName: fileName, isWechat: true, handleTransfers: handleTransfers)
    }

    public func reviewImport(data: Data, fileName: String, isWechat: Bool,
                             options: LedgerImportReviewOptions = .init()) async -> LedgerCSVImportPreview {
        await previewFileImport(data: data, fileName: fileName, isWechat: isWechat, prepareOrdinary: isWechat,
                                refundSources: options.refundSources, review: options)
    }

    public func submitImport(_ preview: LedgerCSVImportPreview) -> String? {
        guard preview.canSubmitReview else { return "请完成核对后再提交新账单。" }
        return commitCSVImport(preview.reviewedSelection)
    }

    private func previewFileImport(data: Data, fileName: String, isWechat: Bool, handleTransfers: Bool = true, prepareOrdinary: Bool = false, refundSources: [Int: UUID] = [:], review: LedgerImportReviewOptions? = nil) async -> LedgerCSVImportPreview {
        guard storageUsable, let bookID = activeBookID, let book = activeBook else {
            return .failure(fileName: fileName, message: "请先打开可用账本。")
        }
        // Existing rows may carry derived values in the UI. Import appends to
        // the persisted snapshot so preview and commit share an exact baseline.
        let ratePreferencesVerified: Bool
        if let scoped = preferences as? LedgerFilePreferences, scoped.sharesDirectory(with: fileURL) {
            do { _ = try scoped.checkedRevisionToken(); ratePreferencesVerified = true }
            catch { ratePreferencesVerified = false }
        } else { ratePreferencesVerified = false }
        let snapshot = LedgerCSVImportSnapshot(
            document: storedDocument,
            bookID: bookID,
            bookName: book.name,
            availableAccountIDs: Set(selectableAccounts().map(\.id)),
            showsHiddenAccounts: showsHiddenAccountsAndBills,
            timeZoneID: TimeZone.current.identifier,
            currencyRates: Dictionary(uniqueKeysWithValues: LedgerCurrency.codes.filter { $0 != "CNY" }.map { ($0, cachedCurrencyRate($0, in: bookID)) }),
            ratePreferencesVerified: ratePreferencesVerified
        )
        return await Task.detached(priority: .userInitiated) {
            isWechat ? LedgerCSVImport.makeWechatPreview(data: data, fileName: fileName, snapshot: snapshot, handleTransfers: handleTransfers, prepareOrdinary: prepareOrdinary, refundSources: refundSources, review: review)
                     : LedgerCSVImport.makePreview(data: data, fileName: fileName, snapshot: snapshot, review: review)
        }.value
    }

    func commitCSVImport(_ preview: LedgerCSVImportPreview) -> String? {
        commitOrdinaryImport(preview)
    }

    func hasImportedScreenshot(sourceHash: String) -> Bool {
        guard let id = LedgerCSVImport.screenshotEntryID(sourceHash: sourceHash) else { return false }
        return storedDocument.entries.contains { $0.id == id }
    }

    public func screenshotRowStatus(_ identity: LedgerScreenshotRowIdentity, bookID: UUID?) -> LedgerScreenshotRowStatus {
        if hasImportedScreenshot(sourceHash: identity.imageHash) { return .confirmed }
        guard let receipt = storedDocument.screenshotImportReceipts?.first(where: { $0.imageHash == identity.imageHash }) else {
            return .available
        }
        if receipt.bookID != bookID { return .otherBook }
        guard receipt.recognitionHash == identity.recognitionHash, receipt.rowCount == identity.count else { return .layoutChanged }
        return receipt.confirmedRows.contains(identity.index) ? .confirmed : .available
    }

    public func prepareScreenshotRow(_ identity: LedgerScreenshotRowIdentity, bookID: UUID, accountID: UUID,
                              categoryID: UUID, kind: EntryKind, currency: String, amountText: String,
                              dateText: String, rateText: String) throws -> LedgerScreenshotRowPreview {
        guard LedgerScreenshotImportReceipt.validHash(identity.imageHash),
              LedgerScreenshotImportReceipt.validHash(identity.recognitionHash),
              (1...LedgerScreenshotImportReceipt.maximumRowsPerImage).contains(identity.count),
              (0..<identity.count).contains(identity.index) else {
            throw LedgerScreenshotRowError(message: "截图预览无效，请重新校验。")
        }
        try verifyScreenshotRowIsAvailable(identity, bookID: bookID)
        guard storageUsable, activeBookID == bookID, activeBook?.currencyCode == "CNY",
              let account = selectableAccounts(in: bookID).first(where: { $0.id == accountID }),
              screenshotAccountSupports(account, currency: currency) else {
            throw LedgerScreenshotRowError(message: "请选择当前人民币账本中与账单币种相同的可用账户。")
        }
        guard [.expense, .income].contains(kind),
              let category = ordinaryEntryCategories.first(where: {
                  $0.id == categoryID && $0.bookID == bookID && $0.kind == kind && !$0.isArchived && $0.parentID == nil
              }) else { throw LedgerScreenshotRowError(message: "请选择可用的一级分类。") }
        guard let original = Money.parseMinorUnits(amountText), original > 0 else {
            throw LedgerScreenshotRowError(message: "请输入大于零的有效金额。")
        }
        let formatter = LedgerCSVImport.ordinaryDateFormatter(timeZoneID: TimeZone.current.identifier)
        guard let date = formatter.date(from: dateText), formatter.string(from: date) == dateText,
              (1900...2100).contains(formatter.calendar.component(.year, from: date)) else {
            throw LedgerScreenshotRowError(message: "请输入有效的账单日期和时间。")
        }
        let rate = rateText.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseAmount: Int64
        if currency == "CNY" {
            guard rate.isEmpty else { throw LedgerScreenshotRowError(message: "人民币账单无需填写汇率。") }
            baseAmount = original
        } else {
            guard rate.count <= 32, let converted = LedgerCurrency.convert(original, rate: rate), converted > 0 else {
                throw LedgerScreenshotRowError(message: "请填写已核实的汇率。汇率未知时可稍后确认。")
            }
            baseAmount = converted
        }
        let entry = LedgerEntry(date: date, kind: kind, amountMinor: baseAmount, accountID: accountID,
                                category: category.name, note: "", bookID: bookID, categoryID: category.id,
                                currencyCode: currency, exchangeRate: currency == "CNY" ? nil : rate,
                                originalAmountMinor: currency == "CNY" ? nil : original)
        let document = storedDocument
        guard let token = LedgerCSVImport.snapshotToken(document: document, bookID: bookID) else {
            throw LedgerScreenshotRowError(message: "截图预览无效，请重新校验。")
        }
        return LedgerScreenshotRowPreview(entry: entry, needsSimilarBillConfirmation: hasSimilarScreenshotBill(entry, in: document),
            identity: identity, snapshotToken: token)
    }

    func commitScreenshotRow(_ preview: LedgerScreenshotRowPreview, confirmsSimilarBill: Bool = false) throws {
        try commitScreenshotRows([preview], confirmedSimilarRows: confirmsSimilarBill ? [0] : [])
    }

    /// Returns positions requiring explicit confirmation against the ledger or earlier rows in this batch.
    public func similarScreenshotRows(_ previews: [LedgerScreenshotRowPreview]) -> Set<Int> {
        var seen = Set<String>()
        var similar = Set<Int>()
        for (index, preview) in previews.enumerated() {
            if !seen.insert(LedgerCSVImport.entryFingerprint(preview.entry)).inserted || preview.needsSimilarBillConfirmation {
                similar.insert(index)
            }
        }
        return similar
    }

    public func commitScreenshotRows(_ previews: [LedgerScreenshotRowPreview], confirmedSimilarRows: Set<Int>) throws {
        guard storageUsable, let bookID = activeBookID, activeBook?.currencyCode == "CNY",
              !previews.isEmpty, Set(previews.map { $0.identity.imageHash }).count <= 12,
              let token = LedgerCSVImport.snapshotToken(document: storedDocument, bookID: bookID) else {
            throw LedgerScreenshotRowError(message: "请选择当前人民币账本中需要确认的截图。")
        }
        var document = storedDocument
        var receipts = document.screenshotImportReceipts ?? []
        let similar = similarScreenshotRows(previews)
        for (index, preview) in previews.enumerated() {
            let entry = preview.entry
            let identity = preview.identity
            guard preview.snapshotToken == token, entry.bookID == bookID else {
                throw LedgerScreenshotRowError(message: "账本已变化，请重新校验这笔账单。")
            }
            guard let account = selectableAccounts(in: bookID).first(where: { $0.id == entry.accountID }),
                  screenshotAccountSupports(account, currency: entry.currencyCode) else {
                throw LedgerScreenshotRowError(message: "请选择与账单币种相同的可用账户。")
            }
            try verifyScreenshotRowIsAvailable(identity, bookID: bookID)
            if similar.contains(index) && !confirmedSimilarRows.contains(index) {
                throw LedgerScreenshotRowError(message: "已有相同账单，请确认这是一笔独立交易。")
            }
            if let index = receipts.firstIndex(where: { $0.imageHash == identity.imageHash }) {
                guard receipts[index].recognitionHash == identity.recognitionHash,
                      receipts[index].rowCount == identity.count, !receipts[index].confirmedRows.contains(identity.index) else {
                    throw LedgerScreenshotRowError(message: "同批图片存在重复或识别版面不一致。")
                }
                receipts[index].confirmedRows.append(identity.index)
                receipts[index].confirmedRows.sort()
            } else {
                receipts.append(.init(imageHash: identity.imageHash, recognitionHash: identity.recognitionHash,
                                      bookID: bookID, rowCount: identity.count, confirmedRows: [identity.index]))
            }
            document.entries.append(entry)
        }
        document.screenshotImportReceipts = receipts
        document.schemaVersion = max(document.schemaVersion, LedgerScreenshotImportReceipt.schemaVersion)
        guard LedgerAccountValuation.validationError(in: document) == nil, accountDocumentFitsAssetTotals(document) else {
            throw LedgerScreenshotRowError(message: "入账后的账户金额或资产合计超出支持范围。")
        }
        try persistence.save(document)
        storedDocument = document
        publishActiveBook(bookID)
    }

    public func screenshotAccountSupports(_ account: LedgerAccount, currency: String) -> Bool {
        account.currencyCode == currency && LedgerCurrency.codes.contains(currency) &&
            (currency == "CNY" || (account.kind != .credit && account.kind != .loan &&
                LedgerCurrency.convert(0, rate: account.assetValuationRate ?? "") == 0))
    }

    private func verifyScreenshotRowIsAvailable(_ identity: LedgerScreenshotRowIdentity, bookID: UUID) throws {
        switch screenshotRowStatus(identity, bookID: bookID) {
        case .available: return
        case .confirmed: throw LedgerScreenshotRowError(message: "这笔截图账单已确认。")
        case .layoutChanged: throw LedgerScreenshotRowError(message: "识别结果与该图已有回执不一致，请手动核对剩余账单。")
        case .otherBook: throw LedgerScreenshotRowError(message: "请返回已确认这张截图的账本。")
        }
    }

    private func hasSimilarScreenshotBill(_ entry: LedgerEntry, in document: LedgerDocument) -> Bool {
        let fingerprint = LedgerCSVImport.entryFingerprint(entry)
        return document.entries.contains { existing in
            existing.originalAmountMinor == entry.originalAmountMinor &&
                LedgerCSVImport.entryFingerprint(existing) == fingerprint
        }
    }

    func commitScreenshotImport(_ preview: LedgerCSVImportPreview, sourceHash: String, accountID: UUID) -> String? {
        guard storedDocument.screenshotImportReceipts?.contains(where: { $0.imageHash == sourceHash }) != true else {
            return "这张截图已导入。"
        }
        guard let id = LedgerCSVImport.screenshotEntryID(sourceHash: sourceHash),
              preview.stagedAccounts.isEmpty, preview.stagedCategories.isEmpty, preview.stagedTags.isEmpty, preview.stagedEntries.count == 1,
              [.expense, .income].contains(preview.stagedEntries[0].kind),
              preview.stagedEntries[0].accountID == accountID else { return "截图预览无效，请重新校验。" }
        return commitOrdinaryImport(preview, screenshotEntryID: id)
    }

    private func commitOrdinaryImport(_ preview: LedgerCSVImportPreview, screenshotEntryID: UUID? = nil) -> String? {
        guard storageUsable else { return "本地账本无法安全读取，未导入任何行。" }
        guard preview.canCommit, preview.errors.isEmpty, preview.rows.count == preview.stagedEntries.count,
              let bookID = activeBookID, preview.bookID == bookID,
              let currentBook = books.first(where: { $0.id == bookID && !$0.isArchived }),
              currentBook.currencyCode == "CNY" else { return "预览无效、存在行错误或目标账本已变化，请重新解析文件。" }

        var updated = storedDocument
        if let screenshotEntryID, updated.entries.contains(where: { $0.id == screenshotEntryID }) {
            return "这张截图已导入。"
        }
        guard let currentToken = LedgerCSVImport.snapshotToken(document: updated, bookID: bookID),
              currentToken == preview.snapshotToken else { return "账本内容在预览后已有变化，请重新解析文件。" }

        var ratePreferences: LedgerFilePreferences?
        var ratePreferenceRevision: Data?
        if preview.stagedEntries.contains(where: { $0.currencyCode != "CNY" || $0.foreignTransfer != nil || $0.importedRefundFX != nil }) {
            guard let scoped = preferences as? LedgerFilePreferences, scoped.sharesDirectory(with: fileURL) else {
                return "无法锁定与账本同目录的汇率设置，未导入外币账单。"
            }
            do {
                ratePreferenceRevision = try scoped.checkedRevisionToken()
                ratePreferences = scoped
            } catch { return "本机汇率设置已变化或无法校验，请重新打开账本并解析文件。" }
        }

        let existingIDs = Set(updated.accounts.map(\.id))
        guard Set(preview.stagedAccounts.map(\.id)).count == preview.stagedAccounts.count,
              preview.stagedAccounts.allSatisfy({ account in
                  !existingIDs.contains(account.id) && account.bookID == bookID && account.currencyCode == "CNY" &&
                  account.openingBalanceMinor == 0 && account.typeIdentifier == "其他资产" && account.displayType.id == "其他资产" &&
                  account.isArchived == false && account.isHidden == false && account.selectableForRecords != false &&
                  !updated.accounts.contains(where: { $0.name.localizedCaseInsensitiveCompare(account.name) == .orderedSame })
              }) else { return "预览中的新账户与当前账本冲突，请重新解析。" }

        let availableAccounts = updated.accounts + preview.stagedAccounts
        let availableCategories = updated.categories + preview.stagedCategories
        let availableTags = updated.tags + preview.stagedTags
        let oldCategoryIDs = Set(updated.categories.map(\.id))
        let oldTagIDs = Set(updated.tags.map(\.id))
        guard Set(preview.stagedCategories.map(\.id)).count == preview.stagedCategories.count,
              preview.stagedCategories.allSatisfy({ category in
                  !oldCategoryIDs.contains(category.id) && category.bookID == bookID && !category.isArchived && category.isOrdinaryEntryCategory &&
                  !category.name.isEmpty && category.name.count <= LedgerCSVImport.maximumNameCharacters &&
                  availableCategories.filter { $0.bookID == bookID && $0.kind == category.kind && $0.parentID == category.parentID && $0.name == category.name }.count == 1 &&
                  (category.parentID == nil || availableCategories.contains { $0.id == category.parentID && $0.bookID == bookID && $0.kind == category.kind && $0.parentID == nil && !$0.isArchived && $0.isOrdinaryEntryCategory })
              }), Set(preview.stagedTags.map(\.id)).count == preview.stagedTags.count,
              preview.stagedTags.allSatisfy({ tag in
                  !oldTagIDs.contains(tag.id) && tag.bookID == bookID && tag.sharedAcrossBooks != true && tag.isArchived != true &&
                  !tag.name.isEmpty && tag.name.count <= LedgerCSVImport.maximumNameCharacters &&
                  availableTags.filter { $0.isAvailable(in: bookID) && $0.name == tag.name }.count == 1
              }) else { return "预览中的分类或标签与当前账本冲突，请重新解析。" }
        let currentlySelectableAccountIDs = Set(selectableAccounts().map(\.id)).union(preview.stagedAccounts.map(\.id))
        let importShowsHiddenAccounts = showsHiddenAccountsAndBills
        let importCurrentRates = Dictionary(uniqueKeysWithValues: LedgerCurrency.codes.filter { $0 != "CNY" }.map { ($0, cachedCurrencyRate($0, in: bookID)) })
        let existingEntryIDs = Set(updated.entries.map(\.id))
        guard Set(preview.stagedEntries.map(\.id)).count == preview.stagedEntries.count,
              preview.stagedEntries.allSatisfy({ entry in
                  guard !existingEntryIDs.contains(entry.id), entry.bookID == bookID,
                        [.expense, .income, .transfer, .refund].contains(entry.kind), entry.amountMinor > 0,
                        entry.feeMinor == 0, entry.feeAccountID == nil,
                        entry.discountMinor == 0, entry.discountAccountID == nil,
                        Set(entry.tagIDs).count == entry.tagIDs.count,
                        entry.tagIDs.allSatisfy({ id in availableTags.contains { $0.id == id && $0.isAvailable(in: bookID) && $0.isArchived != true } }),
                        entry.splitLines.isEmpty,
                        (entry.kind == .refund ? entry.sourceExpenseID != nil : entry.sourceExpenseID == nil),
                        !entry.isReimbursable, !entry.excludeFromBudget, !entry.excludeFromIncomeExpense else { return false }
                  if entry.kind == .refund {
                      guard screenshotEntryID == nil, let sourceID = entry.sourceExpenseID,
                            let source = preview.stagedEntries.first(where: { $0.id == sourceID }) ?? (preview.sourceTransactionIDs.isEmpty ? nil : updated.entries.first(where: { $0.id == sourceID })),
                            source.kind == .expense, source.bookID == bookID, source.currencyCode == entry.currencyCode,
                            entry.categoryID == source.categoryID, entry.category == source.category,
                            entry.tagIDs == source.tagIDs else { return false }
                      if let cross = entry.crossCurrencyRefund {
                          guard cross.isValid(supportedCurrencies: LedgerCurrency.codes),
                                cross.targetCurrency == entry.currencyCode,
                                cross.targetRateToCNY == importCurrentRates[cross.targetCurrency],
                                cross.sourceCurrency == "CNY" || cross.sourceRateToCNY == importCurrentRates[cross.sourceCurrency],
                                entry.amountMinor == cross.baseMinor, entry.originalAmountMinor == cross.roundedTargetMinor,
                                entry.exchangeRate == cross.targetRateToCNY,
                                let accountID = entry.accountID,
                                availableAccounts.contains(where: { account in
                                    guard account.id == accountID else { return false }
                                    if let posting = entry.thirdCurrencyRefundPosting {
                                        return account.currencyCode == posting.accountCurrency && account.kind != .credit && account.kind != .loan
                                    }
                                    return account.currencyCode == "CNY" || (account.currencyCode == cross.targetCurrency && account.kind != .credit && account.kind != .loan)
                                }),
                                entry.thirdCurrencyRefundPosting.map({ $0.isValid(refund: cross, supportedCurrencies: LedgerCurrency.codes) && $0.accountRateToCNY == importCurrentRates[$0.accountCurrency] }) ?? true else { return false }
                      }
                      if let snapshot = entry.importedRefundFX {
                          guard LedgerCurrency.codes.contains(snapshot.sourceCurrencyCode), snapshot.sourceCurrencyCode != "CNY",
                                snapshot.rateToCNY == importCurrentRates[snapshot.sourceCurrencyCode],
                                snapshot.sourceAmountMinor > 0,
                                LedgerCurrency.convert(snapshot.sourceAmountMinor, rate: snapshot.rateToCNY) == entry.amountMinor else { return false }
                          if let posting = entry.thirdCurrencyRefundPosting {
                              guard let conversion = snapshot.conversionToCNY,
                                    posting.isValid(refund: conversion, supportedCurrencies: LedgerCurrency.codes),
                                    posting.accountRateToCNY == importCurrentRates[posting.accountCurrency] else { return false }
                          }
                      }
                  } else if entry.importedRefundFX != nil || entry.crossCurrencyRefund != nil || entry.thirdCurrencyRefundPosting != nil { return false }
                  if entry.currencyCode == "CNY" {
                      guard entry.exchangeRate == nil, entry.originalAmountMinor == nil else { return false }
                  } else {
                      guard screenshotEntryID == nil, [.expense, .income, .transfer, .refund].contains(entry.kind),
                            LedgerCurrency.codes.contains(entry.currencyCode),
                            let rate = entry.exchangeRate, rate == importCurrentRates[entry.currencyCode],
                            let original = entry.originalAmountMinor, (original > 0 || (original == 0 && entry.crossCurrencyRefund != nil)),
                            (entry.crossCurrencyRefund != nil || LedgerCurrency.convert(original, rate: rate) == entry.amountMinor) else { return false }
                  }
                  func validAccount(_ id: UUID?, allowNative: Bool = false, allowTransferNative: Bool = false) -> Bool {
                      guard let id, let account = availableAccounts.first(where: { $0.id == id }) else { return false }
                      let validCurrency = account.currencyCode == "CNY" ||
                          (allowNative && ((entry.currencyCode != "CNY" && (account.currencyCode == entry.currencyCode || account.currencyCode == entry.thirdCurrencyRefundPosting?.accountCurrency)) || entry.importedRefundFX?.sourceCurrencyCode == account.currencyCode || (entry.importedRefundFX != nil && entry.thirdCurrencyRefundPosting?.accountCurrency == account.currencyCode)) &&
                           account.kind != .credit && account.kind != .loan &&
                           LedgerCurrency.convert(0, rate: account.assetValuationRate ?? "") == 0 &&
                           LedgerAccountValuation.nativeOrdinaryAmount(entry, account: account) != nil) ||
                          (allowTransferNative && account.currencyCode != "CNY" && account.kind == .cash &&
                           LedgerCurrency.convert(0, rate: account.assetValuationRate ?? "") == 0 &&
                           LedgerAccountValuation.nativeTransferAmount(entry, account: account) != nil)
                      return validCurrency && !account.isArchived && account.selectableForRecords != false &&
                          (!account.isHidden || importShowsHiddenAccounts) && currentlySelectableAccountIDs.contains(id) &&
                          (account.bookID == bookID || account.sharedAcrossBooks == true)
                  }
                  if entry.kind == .transfer {
                      if let leg = entry.foreignTransfer {
                          guard screenshotEntryID == nil, let fromID = entry.fromAccountID,
                                let toID = entry.toAccountID,
                                let from = availableAccounts.first(where: { $0.id == fromID }),
                                let to = availableAccounts.first(where: { $0.id == toID }),
                                let expected = LedgerCSVImport.crossTransfer(amount: entry.originalAmountMinor ?? entry.amountMinor,
                                    currency: entry.currencyCode, from: from, to: to, rates: importCurrentRates),
                                expected.base == entry.amountMinor, expected.sourceRate == entry.exchangeRate, expected.leg == leg else { return false }
                          return entry.accountID == nil && entry.categoryID == nil && entry.category == "账户互转" &&
                              validAccount(fromID, allowTransferNative: true) && validAccount(toID, allowTransferNative: true)
                      }
                      return entry.accountID == nil && entry.categoryID == nil && entry.category == "账户互转" &&
                          entry.currencyCode == "CNY" &&
                          (entry.fromAccountID != nil || entry.toAccountID != nil) &&
                          (entry.fromAccountID == nil || validAccount(entry.fromAccountID)) &&
                          (entry.toAccountID == nil || validAccount(entry.toAccountID))
                  }
                  guard entry.foreignTransfer == nil else { return false }
                  guard entry.fromAccountID == nil, entry.toAccountID == nil, validAccount(entry.accountID, allowNative: true) else { return false }
                  return availableCategories.contains(where: { category in category.id == entry.categoryID && category.bookID == bookID && category.kind == (entry.kind == .refund ? .expense : entry.kind) && !category.isArchived && category.isOrdinaryEntryCategory && category.name == entry.category && (category.parentID == nil || availableCategories.contains { parent in parent.id == category.parentID && parent.bookID == bookID && parent.kind == (entry.kind == .refund ? .expense : entry.kind) && parent.parentID == nil && !parent.isArchived && parent.isOrdinaryEntryCategory }) })
              }) else { return "预览中包含不支持的账单或失效引用，请重新解析文件。" }

        let usesSourceIdentity = !preview.sourceTransactionIDs.isEmpty
        if usesSourceIdentity {
            guard screenshotEntryID == nil, preview.sourceTransactionIDs.count == preview.stagedEntries.count,
                  zip(preview.sourceTransactionIDs, preview.stagedEntries).allSatisfy({ rawID, entry in
                      LedgerWechatFile.candidateEntryID(rawID) == entry.id && ([.expense, .income].contains(entry.kind) || (entry.kind == .refund && entry.currencyCode == "CNY" && entry.sourceExpenseID != nil) || (entry.kind == .transfer && entry.currencyCode == "CNY" && entry.fromAccountID != nil && entry.toAccountID != nil))
                  }) else { return "来源身份与预览账单不一致，请重新解析。" }
        }
        var seen = Set<String>()
        let existingFingerprints = Set(updated.entries.map(LedgerCSVImport.entryFingerprint))
        for entry in preview.stagedEntries {
            let fingerprint = LedgerCSVImport.entryFingerprint(entry)
            guard usesSourceIdentity || (seen.insert(fingerprint).inserted &&
                  !existingFingerprints.contains(fingerprint)) else {
                return "预览中存在重复账单，请重新解析文件并处理重复行。"
            }
        }
        updated.accounts.append(contentsOf: preview.stagedAccounts)
        updated.categories.append(contentsOf: preview.stagedCategories)
        updated.tags.append(contentsOf: preview.stagedTags)
        if let screenshotEntryID {
            var entry = preview.stagedEntries[0]
            entry.id = screenshotEntryID
            updated.entries.append(entry)
        } else {
            updated.entries.append(contentsOf: preview.stagedEntries)
        }
        if updated.entries.contains(where: { $0.importedRefundFX != nil && $0.thirdCurrencyRefundPosting != nil }) {
            if updated.schemaVersion < LedgerScreenshotImportReceipt.schemaVersion && updated.screenshotImportReceipts == nil { updated.screenshotImportReceipts = [] }
            updated.schemaVersion = max(updated.schemaVersion, LedgerDocument.cnyThirdCurrencyRefundSchemaVersion)
        }
        if updated.entries.contains(where: { LedgerImportedRefundSnapshots.usesNativeAccount($0, accounts: updated.accounts) }) {
            if updated.schemaVersion < LedgerScreenshotImportReceipt.schemaVersion && updated.screenshotImportReceipts == nil { updated.screenshotImportReceipts = [] }
            updated.schemaVersion = max(updated.schemaVersion, LedgerDocument.nativeImportedRefundSchemaVersion)
        }
        if updated.entries.contains(where: { $0.crossCurrencyRefund?.roundedTargetMinor == 0 }) {
            if updated.schemaVersion < LedgerScreenshotImportReceipt.schemaVersion && updated.screenshotImportReceipts == nil { updated.screenshotImportReceipts = [] }
            updated.schemaVersion = max(updated.schemaVersion, LedgerDocument.microRefundSchemaVersion)
        }
        if updated.entries.contains(where: { $0.thirdCurrencyRefundPosting != nil }) {
            if updated.schemaVersion < LedgerScreenshotImportReceipt.schemaVersion && updated.screenshotImportReceipts == nil { updated.screenshotImportReceipts = [] }
            updated.schemaVersion = max(updated.schemaVersion, LedgerDocument.thirdCurrencyRefundSchemaVersion)
        }
        if updated.entries.contains(where: { $0.crossCurrencyRefund != nil }) {
            if updated.schemaVersion < LedgerScreenshotImportReceipt.schemaVersion && updated.screenshotImportReceipts == nil {
                updated.screenshotImportReceipts = []
            }
            updated.schemaVersion = max(updated.schemaVersion, LedgerDocument.crossCurrencyRefundSchemaVersion)
        }
        if updated.entries.contains(where: { $0.importedRefundFX != nil || ($0.kind == .refund && $0.currencyCode != "CNY") }) {
            if updated.schemaVersion < LedgerScreenshotImportReceipt.schemaVersion && updated.screenshotImportReceipts == nil {
                updated.screenshotImportReceipts = []
            }
            updated.schemaVersion = max(updated.schemaVersion, LedgerDocument.importedRefundFXSchemaVersion)
        }
        if updated.entries.contains(where: { $0.foreignTransfer?.hasSourceSnapshot == true }) { updated.schemaVersion = max(updated.schemaVersion, 12) }
        else if updated.entries.contains(where: { $0.foreignTransfer != nil }) { updated.schemaVersion = max(updated.schemaVersion, 9) }
        var historyAction: LedgerImportHistoryAction = .preserve
        if screenshotEntryID == nil {
            if updated.screenshotImportReceipts == nil { updated.screenshotImportReceipts = [] }
            var history = updated.importHistory ?? []
            let historyID = UUID()
            history.append(LedgerImportHistory(id: historyID, bookID: bookID, fileName: preview.fileName,
                sourceType: preview.fileName.lowercased().hasSuffix(".xlsx") ? "xlsx" : "csv",
                createdAt: Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970)), entryIDs: preview.stagedEntries.map(\.id)))
            updated.importHistory = history
            updated.schemaVersion = max(updated.schemaVersion, LedgerDocument.importHistorySchemaVersion)
            historyAction = .append(historyID)
        }
        guard LedgerAccountValuation.validationError(in: updated) == nil,
              accountDocumentFitsAssetTotals(updated) else { return "导入后账户余额或人民币资产合计超出支持范围，未保存任何内容。" }

        do {
            try writeLedger(updated, historyAction: historyAction, validatingCompanion: {
                if let ratePreferences { try ratePreferences.verifyRevisionTokenUnderDirectoryLock(ratePreferenceRevision) }
            })
            storedDocument = updated
            books = updated.books.sorted { $0.sortOrder < $1.sortOrder }
            publishActiveBook(bookID)
            return nil
        } catch {
            let source = screenshotEntryID != nil ? "截图" : (preview.fileName.lowercased().hasSuffix(".xlsx") ? "XLSX" : "CSV")
            return "\(source)导入失败，账单和账户均未保存：\(error.localizedDescription)"
        }
    }

    public func save(_ draft: EntryDraft) -> String? {
        do { try validateExternalDraftScope(draft) }
        catch { return error.localizedDescription }
        let editingID = draft.editingEntryID
        if let editingID {
            guard let snapshot = draft.editedEntrySnapshot, snapshot.id == editingID else {
                return "找不到要编辑的原账单，请重新打开。"
            }
            guard let bookID = activeBookID, snapshot.bookID == bookID else {
                return "账单所在账本已变化，请重新打开该账单。"
            }
            guard entries.filter({ $0.id == editingID && $0.bookID == bookID }) == [snapshot] else {
                return "原账单已修改或删除，请重新打开账单后编辑。"
            }
        }
        if editingID != nil && draft.externalRequestID != draft.editedEntrySnapshot?.externalRequestID {
            return "编辑已有账单时不能新增、替换或移除外部请求标识。"
        }
        if draft.editingEntryID == nil, let requestID = draft.externalRequestID {
            guard draft.externalURLBookID != nil else { return "外部记账请求缺少绑定账本，请重新打开链接。" }
            guard externalEntry(for: requestID) == nil else { return "此请求已经保存，请查看原账单，不能重复新增。" }
        }
        let result: String?
        if let target = draft.targetBookID, target != activeBookID {
            result = saveDraft(draft, in: target)
        } else {
            guard storageUsable else { return "本地数据未能读取。请先备份并检查数据文件，再继续使用。" }
            guard let book = activeBook else { return "请先选择账本。" }
            result = saveRecord(draft, in: storedDocument, book: book)
        }
        if result == nil, let editingID,
           let saved = entries.first(where: { $0.id == editingID && $0.bookID == activeBookID }) {
            draft.acceptSavedEdit(saved)
        }
        return result
    }

    private func saveRecord(_ draft: EntryDraft, in document: LedgerDocument,
                            book: LedgerBook, backupLabel: String? = nil) -> String? {
        let activeBookID = book.id
        var entries = document.entries.filter { $0.bookID == activeBookID }
        var categories = document.categories.filter { $0.bookID == activeBookID }
        let storedCategoryCount = categories.count
        guard draft.pendingAmountOperation == nil else { return "请先完成或取消金额计算。" }
        let existing: LedgerEntry?
        if let id = draft.editingEntryID {
            let matches = entries.filter { $0.id == id }
            guard matches.count == 1, let match = matches.first else {
                return "找不到唯一的原账单，请重新打开待编辑账单。"
            }
            existing = match
        } else {
            existing = nil
        }
        var retainedAccountIDs = Set(existing?.kind == draft.kind ? existing?.retainedAccountPostingIDs ?? [] : [])
        if draft.kind == .refund, let sourceID = draft.sourceExpenseID, let accountID = draft.accountID {
            let sources = entries.filter { $0.id == sourceID && $0.kind == .expense }
            if sources.count == 1, let source = sources.first,
               source.accountID == accountID, source.retainsPosting(to: accountID) {
                retainedAccountIDs.insert(accountID)
            }
        }
        let accounts = document.accounts.filter {
            $0.bookID == activeBookID || $0.sharedAcrossBooks == true || retainedAccountIDs.contains($0.id)
        }
        if draft.kind != .balanceAdjustment {
            let endpoints = (draft.kind == .transfer ? [draft.fromAccountID, draft.toAccountID] : [draft.accountID]) +
                [Money.parseMinorUnits(draft.feeText).map { $0 > 0 } == true ? draft.feeAccountID : nil,
                 Money.parseMinorUnits(draft.discountText).map { $0 > 0 } == true ? draft.discountAccountID : nil] +
                (draft.isSplitPayment ? draft.splitLines.map(\.accountID) : [])
            guard endpoints.compactMap({ $0 }).allSatisfy({ id in accounts.contains { $0.id == id } }) else {
                return "该账户不属于当前账本的可用范围，请重新选择。"
            }
            let nativeAccount = accounts.first { $0.id == draft.accountID && $0.currencyCode != "CNY" }
            let supportsNative = nativeAccount.map { account in
                ([.expense, .income].contains(draft.kind) && draft.sourceExpenseID == nil ||
                 (draft.kind == .refund && existing?.kind == .refund && draft.sourceExpenseID != nil)) &&
                (draft.currencyCode == account.currencyCode ||
                 (existing?.thirdCurrencyRefundPosting?.accountCurrency == account.currencyCode &&
                  existing?.accountID == account.id && (draft.currencyCode == existing?.currencyCode ||
                  (existing?.importedRefundFX != nil && draft.currencyCode == nil))) ||
                 (draft.kind == .refund && existing?.importedRefundFX?.sourceCurrencyCode == account.currencyCode &&
                  existing?.accountID == account.id && (draft.currencyCode == nil || draft.currencyCode == "CNY"))) && !draft.isSplitPayment && !draft.isReimbursable &&
                Money.parseMinorUnits(draft.feeText) == 0 && Money.parseMinorUnits(draft.discountText) == 0 &&
                account.kind != .credit && account.kind != .loan
            } ?? false
            let supportsTransfer = draft.kind == .transfer && accounts.contains { from in
                from.id == draft.fromAccountID && accounts.contains { to in
                    to.id == draft.toAccountID && LedgerAccountValuation.supportsObservedTransferEndpoints(from: from, to: to)
                }
            }
            guard supportsNative || supportsTransfer || endpoints.compactMap({ $0 }).allSatisfy({ id in accounts.first { $0.id == id }?.currencyCode == "CNY" }) else { return "此外币账户交易尚不支持，请使用同币种的普通支出或收入。" }
        }
        if let existing,
           existing.installmentPlanID != nil || existing.installmentTermID != nil || existing.installmentComponent != nil {
            return saveInstallmentOwnerMetadata(draft, existing: existing)
        }
        if existing.map({ $0.installmentPlanID != nil || $0.installmentTermID != nil || $0.installmentComponent != nil || $0.isRecurringOwned }) == true {
            return existing?.isRecurringOwned == true ? "周期生成的账单由计划管理，暂不支持直接编辑。" : "分期本金和利息由计划统一管理，暂不支持直接编辑。"
        }
        if let existing, existing.retainedInstallmentContext != nil {
            guard existing.kind == .expense, draft.kind == .expense,
                  draft.currencyCode == nil || draft.currencyCode == "CNY" else {
                return "保留分期历史信息的账单暂仅支持人民币支出，不能切换类型或外币。"
            }
        }
        if let sourceID = draft.sourceExpenseID,
           planOwnedEntryIDs(in: document).contains(sourceID) {
            return "分期或周期生成的流水暂不支持关联退款或报销。"
        }
        if existing?.originalFeeMinor != nil { return "此外币手续费组合目前仅支持批量切回人民币后编辑。" }
        if existing?.originalDiscountMinor != nil { return "此外币优惠组合目前仅支持批量切回人民币后编辑。" }
        if let existing, existing.relatedLoanAccountID != nil, existing.kind != draft.kind { return "关联借贷的利息记录不能更改收支类型。" }
        let effectiveCurrency = draft.currencyCode ?? existing?.currencyCode ?? book.currencyCode
        let allowsMicroRefundZero = existing?.crossCurrencyRefund?.roundedTargetMinor == 0 && draft.kind == .refund
        let allowsRecordZero = ([.expense, .income, .transfer].contains(draft.kind) && !draft.isSplitPayment && effectiveCurrency == "CNY") || allowsMicroRefundZero
        guard let inputAmount = Money.parseMinorUnits(draft.amountText), inputAmount > 0 || (inputAmount == 0 && allowsRecordZero) else {
            return allowsRecordZero ? "请输入有效金额，最多输入两位小数。" : "金额必须大于 0，最多输入两位小数。"
        }
        var amount = inputAmount
        if let currency = draft.currencyCode {
            guard LedgerCurrency.codes.contains(currency), book.currencyCode == "CNY" else { return "当前账本暂不支持此货币换算。" }
            if currency != "CNY" {
                guard [draft.accountID].compactMap({ $0 }).allSatisfy({ id in
                    accounts.first(where: { $0.id == id }).map { account in
                        account.currencyCode == "CNY" || account.currencyCode == currency ||
                            (existing?.accountID == account.id && existing?.currencyCode == currency && existing?.thirdCurrencyRefundPosting?.accountCurrency == account.currencyCode)
                    } ?? false
                }) else { return "请选择人民币账户或与账单同币种的账户。" }
                let sourceCurrencyTransfer = draft.kind == .transfer && accounts.contains { source in
                    source.id == draft.fromAccountID && source.kind == .cash && source.currencyCode == currency &&
                        accounts.contains { destination in
                            destination.id == draft.toAccountID &&
                                LedgerAccountValuation.supportsObservedTransferEndpoints(from: source, to: destination)
                        }
                }
                let existingForeignRefund = draft.kind == .refund && existing?.kind == .refund && existing?.currencyCode == currency
                guard ([.expense, .income].contains(draft.kind) || sourceCurrencyTransfer || existingForeignRefund), !draft.isSplitPayment,
                      Money.parseMinorUnits(draft.discountText) == 0, Money.parseMinorUnits(draft.feeText) == 0 else {
                    return "外币换算目前支持无优惠、无组合付款的支出与收入。"
                }
                guard let rate = draft.exchangeRate, let converted = LedgerCurrency.convert(inputAmount, rate: rate), converted > 0 || (allowsMicroRefundZero && inputAmount == 0) else {
                    return "请输入有效汇率，换算金额须大于0。"
                }
                amount = allowsMicroRefundZero && inputAmount == 0 ? (existing?.amountMinor ?? converted) : converted
            }
        }

        if let existing, existing.kind != draft.kind {
            let simpleKinds: Set<EntryKind> = [.expense, .income, .transfer]
            guard existing.foreignTransfer == nil, simpleKinds.contains(existing.kind), simpleKinds.contains(draft.kind),
                  !existing.isReimbursementAdjustment, existing.sourceExpenseID == nil, !entries.contains(where: { ($0.sourceExpenseID == existing.id || $0.isClaimIncome(for: existing.id)) }),
                  existing.feeMinor == 0, existing.discountMinor == 0, existing.splitLines.isEmpty,
                  !existing.isReimbursable, existing.reimbursementAmountMinor == 0,
                  existing.currencyCode == "CNY", existing.originalAmountMinor == nil,
                  draft.currencyCode == nil || draft.currencyCode == "CNY",
                  !draft.isSplitPayment, Money.parseMinorUnits(draft.feeText) == 0,
                  Money.parseMinorUnits(draft.discountText) == 0 else {
                return "含退款、报销、费用、优惠、组合付款或外币的账单暂不能切换类型。"
            }
        }
        if let existing, existing.kind == .expense, existing.reimbursementAmountMinor > 0 {
            return "这笔支出已有报销入账。请先删除关联报销收入，再修改原支出。"
        }
        if let existing, existing.kind == .income, existing.sourceExpenseID != nil {
            return "报销收入请通过报销记录撤销或重新登记。"
        }
        if let existing, existing.kind == .expense, existing.reimbursementAmountMinor > 0,
           !draft.isReimbursable {
            return "这笔支出已有报销记录，暂不能取消待报销标记。"
        }
        guard let discount = Money.parseMinorUnits(draft.discountText) else { return "优惠金额无效。" }
        if draft.isSplitPayment {
            guard let allocation = EntrySplitDraft.discountAllocation(in: draft.splitLines) else { return "各账户优惠金额无效，或超过当前支持的单账户优惠范围。" }
            if allocation.amount > 0 {
                guard discount == allocation.amount, draft.discountAccountID == allocation.accountID else { return "组合账户的优惠合计或归属不一致，请重新选择账户。" }
            }
        }
        if draft.kind == .expense || draft.kind == .transfer {
            guard discount <= amount else { return "优惠金额不能超过交易金额。" }
            if discount > 0 {
                guard let discountAccountID = draft.discountAccountID,
                      accounts.contains(where: { $0.id == discountAccountID }) else {
                    return "请选择优惠入账账户。"
                }
            }
        } else if discount > 0 {
            return "优惠仅适用于支出或转账。"
        }
        if let existing, existing.kind == .expense,
           existing.reimbursementAmountMinor > max(0, amount - discount) {
            return "实付金额不能低于已登记的报销金额。"
        }
        let categoryName = draft.category.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedCategory = categoryName.isEmpty ? draft.kind.defaultCategory : categoryName
        let isRetainedInterest = existing?.retainedInstallmentContext?.component == .interest
        if isRetainedInterest, let existing,
           (normalizedCategory != existing.category || draft.isSplitPayment) {
            return "保留的分期利息账单暂不支持更改分类或组合付款。"
        }
        let retainedAdjustmentCategory = existing.flatMap { adjustment in
            adjustment.isReimbursementAdjustment ? categories.first(where: { $0.id == adjustment.categoryID }) : nil
        }
        let selectedCategory: LedgerCategory
        if isRetainedInterest, let existing {
            selectedCategory = existing.categoryID.flatMap { id in categories.first(where: { $0.id == id }) }
                ?? LedgerCategory(id: existing.categoryID ?? UUID(), bookID: activeBookID,
                                  name: existing.category, kind: .expense)
        } else if let retainedAdjustmentCategory {
            selectedCategory = retainedAdjustmentCategory
        } else if let id = draft.selectedCategoryID {
            let preservedCategory = existing?.categoryID == id && existing?.kind == draft.kind
                ? categories.first { $0.id == id && $0.bookID == activeBookID && $0.kind == draft.kind && $0.isOrdinaryEntryCategory }
                : nil
            guard let category = preservedCategory ?? availableCategory(id, kind: draft.kind, bookID: activeBookID, in: categories) else {
                return "所选分类已不可用，请重新选择分类。"
            }
            selectedCategory = category
        } else {
            selectedCategory = categories.first(where: {
                $0.isOrdinaryEntryCategory && $0.kind == draft.kind && $0.name.localizedCaseInsensitiveCompare(normalizedCategory) == .orderedSame
            }) ?? LedgerCategory(
                bookID: activeBookID,
                name: normalizedCategory,
                kind: draft.kind,
                sortOrder: categories.filter { $0.kind == draft.kind }.count
            )
        }
        if !isRetainedInterest && (draft.kind == .expense || draft.kind == .income) {
            let parentArchived = selectedCategory.parentID.map { parentID in
                categories.first(where: { $0.id == parentID })?.isArchived ?? true
            } ?? false
            let preservesExistingCategory = existing?.categoryID == selectedCategory.id
            guard preservesExistingCategory || (!selectedCategory.isArchived && !parentArchived) else {
                return "该分类或其上级已归档，请选择其他分类。"
            }
        }
        let shouldAddCategory = !isRetainedInterest && !categories.contains(where: { $0.id == selectedCategory.id })
        let savedCategoryName = draft.selectedCategoryID == nil ? normalizedCategory : selectedCategory.name
        var entry = LedgerEntry(
            id: existing?.id ?? UUID(),
            date: draft.date,
            kind: draft.kind,
            amountMinor: amount,
            category: isRetainedInterest ? (existing?.category ?? normalizedCategory) : savedCategoryName,
            note: draft.note.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        entry.externalRequestID = existing?.externalRequestID ?? draft.externalRequestID
        entry.accountID = existing?.accountID
        entry.fromAccountID = existing?.fromAccountID
        entry.toAccountID = existing?.toAccountID
        entry.feeMinor = existing?.feeMinor ?? 0
        entry.feeAccountID = existing?.feeAccountID
        entry.sourceExpenseID = existing?.sourceExpenseID
        entry.relatedLoanAccountID = existing?.relatedLoanAccountID
        entry.reimbursementBatchID = existing?.reimbursementBatchID
        entry.reimbursementAllocations = existing?.reimbursementAllocations
        entry.reimbursementSettled = existing?.reimbursementSettled
        entry.reimbursementAdjustmentReceiptID = existing?.reimbursementAdjustmentReceiptID
        entry.refundIncomeExcluded = existing?.refundIncomeExcluded
        entry.bookID = activeBookID
        entry.categoryID = isRetainedInterest ? existing?.categoryID : selectedCategory.id
        entry.retainedInstallmentContext = existing?.retainedInstallmentContext
        entry.tagIDs = draft.tagIDs.sorted { $0.uuidString < $1.uuidString }
        entry.currencyCode = existing?.currencyCode ?? book.currencyCode
        entry.exchangeRate = existing?.exchangeRate
        entry.originalAmountMinor = existing?.originalAmountMinor
        if let currency = draft.currencyCode {
            entry.currencyCode = currency
            entry.exchangeRate = currency == "CNY" ? nil : draft.exchangeRate
            entry.originalAmountMinor = currency == "CNY" ? nil : inputAmount
        }
        entry.discountMinor = (draft.kind == .expense || draft.kind == .transfer) ? discount : 0
        entry.discountAccountID = entry.discountMinor > 0 ? draft.discountAccountID : nil
        entry.excludeFromIncomeExpense = draft.excludeFromIncomeExpense
        entry.excludeFromBudget = draft.excludeFromBudget
        entry.isReimbursable = draft.kind == .expense && draft.isReimbursable
        if entry.isReimbursable {
            if existing?.isReimbursable == true {
                entry.reimbursementStatus = existing?.reimbursementStatus ?? .pending
                entry.reimbursementAmountMinor = existing?.reimbursementAmountMinor ?? 0
            } else {
                entry.reimbursementStatus = .pending
                entry.reimbursementAmountMinor = 0
            }
        } else {
            entry.reimbursementStatus = .none
            entry.reimbursementAmountMinor = 0
        }
        if entry.isReimbursementAdjustment && draft.isReimbursable { return "报销差额不能再次标记为待报销。" }
        entry.splitLines = []
        entry.attachmentPaths = existing?.attachmentPaths ?? []
        entry.location = existing?.location
        entry.createdAt = existing?.createdAt ?? Date()
        entry.updatedAt = Date()
        if let existing, existing.kind != draft.kind {
            entry.accountID = nil; entry.fromAccountID = nil; entry.toAccountID = nil
            entry.feeMinor = 0; entry.feeAccountID = nil; entry.sourceExpenseID = nil
        }

        switch draft.kind {
        case .expense:
            if draft.isSplitPayment {
                guard draft.splitLines.count >= 2 else { return "组合付款至少需要两个账户。" }
                var mappedLines: [LedgerSplitLine] = []
                var allocatedMinor: Int64 = 0
                for line in draft.splitLines {
                    guard let accountID = line.accountID,
                          accounts.contains(where: { $0.id == accountID }) else {
                        return "请为每笔分摊选择账户。"
                    }
                    guard let lineAmount = Money.parseMinorUnits(line.amountText), lineAmount > 0 else {
                        return "每笔分摊金额必须大于 0，最多输入两位小数。"
                    }
                    let (nextTotal, overflow) = allocatedMinor.addingReportingOverflow(lineAmount)
                    guard !overflow else { return "分摊金额合计超出可用范围。" }
                    allocatedMinor = nextTotal
                    mappedLines.append(LedgerSplitLine(
                        id: line.id,
                        accountID: accountID,
                        categoryID: selectedCategory.id,
                        category: savedCategoryName,
                        amountMinor: lineAmount
                    ))
                }
                guard Set(mappedLines.compactMap(\.accountID)).count >= 2 else {
                    return "组合付款至少需要两个不同账户。"
                }
                guard allocatedMinor == amount else {
                    return "各账户分摊合计必须等于支出总金额（\(Money.display(amount))）。"
                }
                entry.accountID = mappedLines.first?.accountID
                entry.splitLines = mappedLines
            } else if existing?.isReimbursementAdjustment == true && draft.accountID == nil {
                entry.accountID = nil
            } else {
                guard let accountID = draft.accountID, accounts.contains(where: { $0.id == accountID }) else {
                    return "请选择账户。"
                }
                entry.accountID = accountID
            }

        case .income:
            if existing?.isReimbursementAdjustment == true && draft.accountID == nil { entry.accountID = nil }
            else {
                guard let accountID = draft.accountID, accounts.contains(where: { $0.id == accountID }) else { return "请选择账户。" }
                entry.accountID = accountID
            }

        case .transfer:
            let fromID = draft.fromAccountID
            let toID = draft.toAccountID
            guard fromID != nil || toID != nil else {
                return "转出和转入不能同时为外部账户。"
            }
            if let fromID, !accounts.contains(where: { $0.id == fromID }) { return "转出账户不存在。" }
            if let toID, !accounts.contains(where: { $0.id == toID }) { return "转入账户不存在。" }
            guard let fee = Money.parseMinorUnits(draft.feeText) else { return "手续费金额无效。" }
            if fee > 0 {
                guard let feeAccountID = draft.feeAccountID,
                      accounts.contains(where: { $0.id == feeAccountID }) else {
                    return "请选择手续费扣款账户。"
                }
                entry.feeAccountID = feeAccountID
            } else {
                entry.feeAccountID = nil
            }
            entry.fromAccountID = fromID
            entry.toAccountID = toID
            entry.feeMinor = fee
            let foreignEndpoints = [fromID, toID].compactMap { $0 }.contains { id in accounts.first(where: { $0.id == id })?.currencyCode != "CNY" }
            if foreignEndpoints {
                guard let from = accounts.first(where: { $0.id == fromID }),
                      let to = accounts.first(where: { $0.id == toID }),
                      LedgerAccountValuation.supportsObservedTransferEndpoints(from: from, to: to) else {
                    return "这组跨币种账户尚未完成验证，请保留原账户。"
                }
                let creditRepayment = LedgerAccountValuation.supportsObservedCreditRepayment(from: from, to: to)
                let sourcePricedInCNY = creditRepayment && draft.currencyCode == "CNY"
                guard draft.tagIDs.allSatisfy({ id in
                    document.tags.contains { tag in tag.id == id && tag.isAvailable(in: activeBookID) &&
                        (tag.isArchived != true || existing?.tagIDs.contains(id) == true) }
                }) else { return "所选标签已失效或不属于当前账本。" }
                guard book.currencyCode == "CNY", inputAmount > 0,
                      from.currencyCode == "CNY" ? (draft.currencyCode == nil || draft.currencyCode == "CNY") && draft.exchangeRate == nil : draft.currencyCode == from.currencyCode || sourcePricedInCNY,
                      !sourcePricedInCNY || draft.exchangeRate == nil,
                      fee == 0, draft.feeAccountID == nil || Money.parseMinorUnits(draft.feeText) == 0,
                      Money.parseMinorUnits(draft.discountText) == 0, !draft.isSplitPayment,
                      entry.attachmentPaths.isEmpty, entry.location == nil,
                      draft.imageSelection?.isEmpty != false, !draft.isReimbursable,
                      !draft.excludeFromIncomeExpense, !draft.excludeFromBudget,
                      existing.map({ $0.foreignTransfer == nil || ($0.fromAccountID == fromID && $0.toAccountID == toID) }) ?? true else {
                    return "跨币种转账目前支持无附加费用的人民币与美元、港币或英镑现金互转，港币与英镑现金互转，人民币储蓄卡与美元或港币现金互转，以及港币现金还人民币信用卡，请保持原账户与其他字段不变。"
                }
                let reverse = from.currencyCode != "CNY"
                let crossForeign = LedgerCurrency.isObservedForeignCashPair(from.currencyCode, to.currencyCode)
                if crossForeign || creditRepayment, let existing {
                    guard draft.currencyCode == existing.currencyCode, draft.exchangeRate == existing.exchangeRate else {
                        return "此外币互转请保留原币种和原汇率。"
                    }
                }
                entry.accountID = nil;entry.feeAccountID = nil;entry.discountAccountID = nil
                if sourcePricedInCNY {
                    guard existing.map({ $0.foreignTransfer?.hasSourceSnapshot == true }) ?? true,
                          let sourceRate = existing?.foreignTransfer?.sourceRate ?? LedgerCurrency.reciprocalRate(cachedCurrencyRate(from.currencyCode)),
                          let nativeSource = LedgerCurrency.convert(inputAmount, rate: sourceRate), nativeSource > 0 else {
                        return "跨币种还款的原币扣款金额或汇率无效。"
                    }
                    entry.foreignTransfer = LedgerForeignTransfer(destinationCurrencyCode: "CNY", destinationAmountMinor: inputAmount, destinationRate: "1.00000000", showsBaseReference: existing?.foreignTransfer?.showsBaseReference, sourceCurrencyCode: from.currencyCode, sourceAmountMinor: nativeSource, sourceRate: sourceRate)
                } else {
                    guard existing?.foreignTransfer?.hasSourceSnapshot != true else { return "请保留这笔还款的原计价币种。" }
                    let proposedRate = crossForeign
                        ? existing?.foreignTransfer?.destinationRate ?? LedgerCurrency.crossRate(sourceBaseRate: draft.exchangeRate ?? "", destinationBaseRate: cachedCurrencyRate(to.currencyCode))
                        : reverse ? draft.exchangeRate : existing?.foreignTransfer?.destinationRate ?? LedgerCurrency.reciprocalRate(cachedCurrencyRate(to.currencyCode))
                    guard let rate = proposedRate, let native = LedgerCurrency.convert(inputAmount, rate: rate), native > 0 else { return "跨币种转入金额须大于零且汇率有效。" }
                    entry.foreignTransfer = LedgerForeignTransfer(destinationCurrencyCode: to.currencyCode, destinationAmountMinor: native, destinationRate: rate, showsBaseReference: existing?.foreignTransfer?.showsBaseReference)
                }
            } else {
                guard existing?.foreignTransfer == nil else { return "暂不支持更换跨币种转账的账户。" }
                entry.foreignTransfer = nil
            }

        case .balanceAdjustment:
            return "余额调整请从账户详情创建。"

        case .refund:
            guard let sourceID = draft.sourceExpenseID,
                  let sourceExpense = entries.first(where: { $0.id == sourceID && $0.kind == .expense }) else {
                return "请选择一笔原支出。"
            }
            guard !planOwnedEntryIDs(in: document).contains(sourceID) else {
                return "分期或周期生成的流水暂不支持关联退款。"
            }
            let calendar = Calendar.current
            guard calendar.startOfDay(for: draft.date) >= calendar.startOfDay(for: sourceExpense.date) else {
                return "退款日期不能早于原支出日期。"
            }
            guard let accountID = draft.accountID, accounts.contains(where: { $0.id == accountID }) else {
                return "请选择退款到账账户。"
            }
            entry.accountID = accountID
            entry.sourceExpenseID = sourceID
        }

        if let existing, let snapshot = existing.crossCurrencyRefund {
            guard entry.kind == .refund,
                  entry.originalAmountMinor == existing.originalAmountMinor, entry.currencyCode == existing.currencyCode,
                  entry.exchangeRate == existing.exchangeRate, entry.sourceExpenseID == existing.sourceExpenseID,
                  entry.accountID == existing.accountID else {
                return "此退款保留跨币种快照，请保持金额、币种、原账及到账账户不变。"
            }
            // The rounded target amount need not convert back to the original
            // CNY posting. A metadata edit must preserve the captured posting.
            entry.amountMinor = existing.amountMinor
            entry.crossCurrencyRefund = snapshot
            entry.thirdCurrencyRefundPosting = existing.thirdCurrencyRefundPosting
        }

        if let existing, let snapshot = existing.importedRefundFX {
            guard entry.kind == .refund, entry.amountMinor == existing.amountMinor,
                  entry.sourceExpenseID == existing.sourceExpenseID,
                  entry.accountID == existing.accountID else {
                return "此退款保留原币汇率快照，请保持金额、原账及到账账户不变。"
            }
            entry.importedRefundFX = snapshot
            entry.thirdCurrencyRefundPosting = existing.thirdCurrencyRefundPosting
        }

        let preservedAccounts = existing.map { relatedAccountIDs(for: $0) } ?? []
        for id in relatedAccountIDs(for: entry) where !preservedAccounts.contains(id) {
            guard accounts.first(where: { $0.id == id }).map({ !$0.isArchived && $0.selectableForRecords != false }) == true else { return "该账户当前不可用于新账单，请选择其他账户。" }
        }
        entry.retainAccountPostings(retainedAccountIDs)

        if let context = entry.retainedSearchPriceContext {
            if entry.searchPriceContext != nil, let input = draft.userEditedAmountText, input == draft.amountText {
                entry.priceSearchRepresentation = LedgerPriceSearchRepresentation.capture(input, context: context)
            } else if let metadata = existing?.priceSearchRepresentation, metadata.matches(context) {
                entry.priceSearchRepresentation = metadata
            }
        }

        let preparedImages: PreparedLedgerImages?
        do { preparedImages = try draft.imageSelection.map { try prepareLedgerImages($0, allowedExisting: existing?.attachmentPaths ?? []) } }
        catch { return error.localizedDescription }
        if let preparedImages { entry.attachmentPaths = preparedImages.paths }
        if shouldAddCategory { categories.append(selectedCategory) }
        if let index = entries.firstIndex(where: { $0.id == entry.id }) {
            entries[index] = entry
        } else {
            entries.append(entry)
        }

        var affectedExpenses = Set<UUID>()
        if entry.kind == .expense { affectedExpenses.insert(entry.id) }
        if entry.kind == .refund, let sourceID = entry.sourceExpenseID { affectedExpenses.insert(sourceID) }
        if existing?.kind == .refund, let previousSourceID = existing?.sourceExpenseID { affectedExpenses.insert(previousSourceID) }
        for sourceID in affectedExpenses { Self.refreshReimbursement(for: sourceID, in: &entries) }
        Self.refreshReplicaReimbursementAdjustments(for: affectedExpenses, entries: &entries, categories: &categories)

        var updated = document
        replaceRecordRows(entries, for: activeBookID, in: &updated)
        updated.categories.append(contentsOf: categories.dropFirst(storedCategoryCount))
        normalizeEntryStorage(&updated)
        guard LedgerAccountValuation.validationError(in: updated) == nil,
              accountDocumentFitsAssetTotals(updated) else {
            preparedImages?.rollback()
            return "交易后的原币余额或人民币资产合计超出范围，或账户币种与账单不匹配。"
        }
        do {
            try commitRecordDocument(updated, bookID: activeBookID, backupLabel: backupLabel)
            if [.expense, .income].contains(draft.kind), let id = draft.accountID { lastOrdinaryAccountByBook[activeBookID] = id }
            if let preparedImages { draft.imageSelection = preparedImages.paths.map(LedgerImageSelection.existing) }
            return nil
        } catch {
            preparedImages?.rollback()
            return "保存失败：\(error.localizedDescription)"
        }
    }

    private func replaceRecordRows(_ rows: [LedgerEntry], for bookID: UUID, in document: inout LedgerDocument) {
        // Rows keep their order within the book. Deletions skip old rows and new rows
        // append after the unchanged or replaced rows from every book.
        var remaining = rows[...]
        document.entries = document.entries.compactMap { stored in
            guard stored.bookID == bookID else { return stored }
            guard remaining.first?.id == stored.id else { return nil }
            return remaining.popFirst()
        }
        document.entries.append(contentsOf: remaining)
    }

    private func commitRecordDocument(_ document: LedgerDocument, bookID: UUID, backupLabel: String? = nil) throws {
        try writeLedger(document, backupLabel: backupLabel)
        storedDocument = document
        books = document.books.sorted { $0.sortOrder < $1.sortOrder }
        if activeBookID == bookID {
            publishActiveBookEntries()
            categories = document.categories.filter { $0.bookID == bookID }
        } else {
            publishActiveBook(bookID)
            rememberBookAfterRecordCommit(bookID)
        }
    }


    public var assetGroups: [LedgerAssetGroup] { (storedDocument.assetGroups ?? []).sorted { $0.sortOrder < $1.sortOrder } }

    public func assetGroupKey(for account: LedgerAccount) -> String {
        if let id = account.assetGroupID, assetGroups.contains(where: { $0.id == id }) { return id.uuidString }
        return account.defaultAssetGroupKey
    }
    public func assetGroupName(for key: String) -> String { assetGroups.first { $0.id.uuidString == key }?.name ?? key }
    public func orderedAssetGroupKeys(_ keys: [String]) -> [String] {
        let saved = activeBook?.managedAssetGroupOrder
            ?? activeBookID.flatMap { assetGroupOrders.byBook[$0.uuidString] } ?? []
        let present = Set(keys)
        var seen: Set<String> = []
        return (saved + keys).filter { present.contains($0) && seen.insert($0).inserted }
    }
    public var assetGroupKeys: [String] {
        var keys: [String] = []
        for account in accounts.filter({ !$0.isArchived }).sorted(by: { $0.sortOrder < $1.sortOrder }) {
            let key = assetGroupKey(for: account)
            if !keys.contains(key) { keys.append(key) }
        }
        for group in assetGroups where !keys.contains(group.id.uuidString) { keys.append(group.id.uuidString) }
        return orderedAssetGroupKeys(keys)
    }

    public func managedAssetGroupKeys(options: LedgerAssetOwnerOptions) -> [String] {
        let customKeys = assetGroups.map { $0.id.uuidString }
        var keys = LedgerAccountType.groups
        var seen = Set(keys + customKeys)
        for account in assetDisplayAccounts(options: options, showsHidden: true) {
            let key = assetGroupKey(for: account)
            if seen.insert(key).inserted { keys.append(key) }
        }
        return orderedAssetGroupKeys(keys + customKeys)
    }

    private var assetManagementReadOnlyMessage: String {
        "其他账本的资产仅可查看，请切换至归属账本后操作。"
    }

    private func assetManagementWriteError(in bookID: UUID?) -> String? {
        guard let bookID, bookID == activeBookID, activeBook?.isArchived == false else {
            return "当前账本已变化，请关闭后重新打开此页面。"
        }
        return storageUsable ? nil : "本地数据未能读取，当前不能管理账户。"
    }

    public func canManageAssetGroup(_ key: String, in bookID: UUID?) -> Bool {
        guard assetManagementWriteError(in: bookID) == nil else { return false }
        let scoped = Set(accounts.map(\.id))
        if let groupID = UUID(uuidString: key) {
            return !storedDocument.accounts.contains { $0.assetGroupID == groupID && !scoped.contains($0.id) }
        }
        return storedDocument.accounts.allSatisfy { account in
            assetGroupKey(for: account) != key || scoped.contains(account.id)
        }
    }

    public func saveManagedAssetGroup(id: UUID? = nil, name: String, in bookID: UUID?) -> String? {
        if let error = assetManagementWriteError(in: bookID) { return error }
        if let id, !canManageAssetGroup(id.uuidString, in: bookID) { return assetManagementReadOnlyMessage }
        return saveAssetGroup(id: id, name: name)
    }

    public func deleteManagedAssetGroup(_ id: UUID, in bookID: UUID?) -> String? {
        if let error = assetManagementWriteError(in: bookID) { return error }
        guard canManageAssetGroup(id.uuidString, in: bookID) else { return assetManagementReadOnlyMessage }
        return deleteAssetGroup(id)
    }

    public func assignManagedAssetGroup(accountID: UUID, groupID: UUID?, in bookID: UUID?) -> String? {
        if let error = assetManagementWriteError(in: bookID) { return error }
        guard accounts.contains(where: { $0.id == accountID && !$0.isArchived }),
              groupID.map({ canManageAssetGroup($0.uuidString, in: bookID) }) ?? true else {
            return assetManagementReadOnlyMessage
        }
        return assignAssetGroup(accountID: accountID, groupID: groupID)
    }

    public func assetGroupReorderingError(in bookID: UUID?) -> String? {
        if let error = assetManagementWriteError(in: bookID) { return error }
        guard assetGroupOrderStorageUsable else { return assetGroupOrderMessage ?? "当前无法保存分组顺序。" }
        let scoped = Set(accounts.map(\.id))
        return storedDocument.accounts.allSatisfy { scoped.contains($0.id) } ? nil : assetManagementReadOnlyMessage
    }

    public func reorderManagedAssetGroups(_ keys: [String], in bookID: UUID?) -> String? {
        if let error = assetGroupReorderingError(in: bookID) { return error }
        let current = managedAssetGroupKeys(options: .init(isMultiBookEnabled: true))
        return persistAssetGroupOrder(keys, replacing: current, allowsInlineOrder: true)
    }

    private func readAssetGroupOrder() throws -> AssetGroupOrderPreferences? {
        var metadata = stat()
        guard assetGroupOrderURL.path.withCString({ lstat($0, &metadata) }) == 0 else {
            if errno == ENOENT { return nil }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        guard (metadata.st_mode & S_IFMT) == S_IFREG,
              metadata.st_size <= 256 * 1024 else { throw CocoaError(.fileReadCorruptFile) }
        let bytes = try Data(contentsOf: assetGroupOrderURL)
        return try LedgerBackupGroupOrderCodec.decode(bytes,
            allowedDefaultGroupKeys: Set(LedgerAccountType.groups + ["投资账户", "借贷账户"]))
    }

    private func verifiedAssetGroupOrder() throws -> AssetGroupOrderPreferences? {
        let disk = try readAssetGroupOrder()
        guard (disk ?? AssetGroupOrderPreferences(byBook: [:])) == assetGroupOrders else {
            throw LedgerPersistence.PersistenceError.changedCompanionFile("资产分组顺序")
        }
        return disk
    }

    public func reorderAssetGroups(_ keys: [String]) -> String? {
        persistAssetGroupOrder(keys, replacing: assetGroupKeys)
    }

    private func persistAssetGroupOrder(_ keys: [String], replacing current: [String],
                                        allowsInlineOrder: Bool = false) -> String? {
        guard storageUsable, assetGroupOrderStorageUsable else { return assetGroupOrderMessage ?? "当前无法保存分组顺序。" }
        guard let book = activeBookID, books.contains(where: { $0.id == book }),
              Set(keys).count == keys.count, Set(keys) == Set(current) else { return "分组顺序无效，请重新打开页面。" }
        if activeBook?.managedAssetGroupOrder != nil {
            if !allowsInlineOrder {
                let fullOrder = managedAssetGroupKeys(options: .init(isMultiBookEnabled: true))
                let editedKeys = Set(keys)
                var changed = keys.makeIterator()
                let merged = fullOrder.map { editedKeys.contains($0) ? (changed.next() ?? $0) : $0 }
                return persistInlineAssetGroupOrder(merged, replacing: fullOrder, bookID: book)
            }
            return persistInlineAssetGroupOrder(keys, replacing: current, bookID: book)
        }
        guard allowsInlineOrder || keys.count <= 512 else { return "分组顺序无效，请重新打开页面。" }
        do {
            try persistence.withCurrentSnapshot(exclusive: true) {
                _ = try verifiedAssetGroupOrder()
                guard keys != current else { return }
                var updated = assetGroupOrders
                updated.byBook[book.uuidString] = keys
                let bytes = try LedgerBackupGroupOrderCodec.encode(updated,
                    allowedDefaultGroupKeys: Set(LedgerAccountType.groups + ["投资账户", "借贷账户"]))
                try bytes.write(to: assetGroupOrderURL, options: .atomic)
                assetGroupOrders = updated
            }
            return nil
        } catch let error as LedgerBackupGroupOrderError {
            switch error {
            case .tooManyBooks, .tooManyGroupKeys, .tooManyBytes:
                guard allowsInlineOrder else { return "保存分组顺序失败：" + error.localizedDescription }
                return persistInlineAssetGroupOrder(keys, replacing: current, bookID: book)
            default:
                return "保存分组顺序失败：" + error.localizedDescription
            }
        } catch {
            return "保存分组顺序失败：" + error.localizedDescription
        }
    }

    /// Keep large orders with their ledger book so one atomic save covers the entire change.
    /// The bounded companion order stays available to books that still use it.
    private func persistInlineAssetGroupOrder(_ keys: [String], replacing current: [String], bookID: UUID) -> String? {
        var document = storedDocument
        guard let index = document.books.firstIndex(where: { $0.id == bookID }) else { return "找不到当前账本。" }
        do {
            if keys == current {
                try persistence.withCurrentSnapshot(exclusive: false) { _ = try verifiedAssetGroupOrder() }
                return nil
            }
            document.books[index].managedAssetGroupOrder = keys
            try writeLedger(document, validatingCompanion: { _ = try verifiedAssetGroupOrder() })
            storedDocument = document
            books = document.books.sorted { $0.sortOrder < $1.sortOrder }
            return nil
        } catch {
            return "保存分组顺序失败：" + error.localizedDescription
        }
    }


    private func commitAccountDocument(_ document: LedgerDocument) -> String? {
        do {
            let backupLabel = document.schemaVersion > storedDocument.schemaVersion ? "before-foreign-account" : nil
            try persistence.save(document, backupLabel: backupLabel)
            storedDocument = document
            accounts = document.accounts.filter { $0.bookID == activeBookID || $0.sharedAcrossBooks == true }
            return nil
        } catch { return "保存账户失败：" + error.localizedDescription }
    }

    public func updateCreditOpeningRecord(_ id: UUID, debtText: String? = nil, date: Date? = nil, deleting: Bool = false) -> String? {
        guard accounts.contains(where: { $0.id == id && ($0.kind == .credit || $0.openingCurrencyCode != nil) }) else {
            return "找不到当前账户创建记录。"
        }
        return updateAccountOpeningRecord(id, amountText: debtText, date: date, deleting: deleting)
    }

    public func updateAccountOpeningRecord(_ id: UUID, amountText: String? = nil, date: Date? = nil,
                                           deleting: Bool = false) -> String? {
        guard storageUsable else { return "本地数据未能读取。" }
        var document = storedDocument
        guard !planUsesAccount(id, in: document) else { return "此信用卡有分期计划，暂不能修改账户创建记录或期初欠款。" }
        guard accounts.contains(where: { $0.id == id && ($0.kind != .loan || $0.openingCurrencyCode != nil) && !$0.isArchived }),
              let index = document.accounts.firstIndex(where: { $0.id == id }), document.accounts[index].openingRecordDeleted != true else { return "找不到当前账户创建记录。" }
        if deleting {
            document.accounts[index].openingBalanceMinor = 0
            document.accounts[index].openingRecordDeleted = true
        } else {
            if let amountText {
                guard let amount = Money.parseSignedMinorUnits(amountText), amount != Int64.min else { return "请输入有效金额，最多两位小数。" }
                document.accounts[index].openingBalanceMinor = document.accounts[index].kind == .credit ? -amount : amount
            }
            if let date {
                guard date.timeIntervalSinceReferenceDate.isFinite, (1900...2100).contains(Calendar.current.component(.year, from: date)) else { return "请选择有效日期。" }
                guard !document.entries.contains(where: { relatedAccountIDs(for: $0).contains(id) && $0.date < date }) else { return "创建时间不能晚于已有账户流水。" }
                document.accounts[index].openingBalanceDate = date
            }
        }
        guard accountDocumentFitsAssetTotals(document) else { return "修改后的资产合计超出支持范围。" }
        return commitAccountDocument(document)
    }

    public func saveAssetGroup(id: UUID? = nil, name rawName: String) -> String? {
        guard storageUsable else { return "本地数据未能读取。" }
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 60 else { return "请输入不超过60个字的分组名称。" }
        guard !(LedgerAccountType.groups + ["投资账户", "借贷账户"]).contains(name), !assetGroups.contains(where: { $0.id != id && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else { return "已有同名资产分组。" }
        var document = storedDocument
        var groups = document.assetGroups ?? []
        if let id {
            guard let index = groups.firstIndex(where: { $0.id == id }) else { return "找不到资产分组。" }
            groups[index].name = name
        } else { groups.append(LedgerAssetGroup(name: name, sortOrder: (groups.map(\.sortOrder).max() ?? -1) + 1)) }
        document.assetGroups = groups
        return commitAccountDocument(document)
    }

    public func deleteAssetGroup(_ id: UUID) -> String? {
        guard storageUsable else { return "本地数据未能读取。" }
        var document = storedDocument
        guard document.assetGroups?.contains(where: { $0.id == id }) == true else { return "找不到资产分组。" }
        document.assetGroups?.removeAll { $0.id == id }
        if document.assetGroups?.isEmpty == true { document.assetGroups = nil }
        for i in document.accounts.indices where document.accounts[i].assetGroupID == id { document.accounts[i].assetGroupID = nil }
        return commitAccountDocument(document)
    }

    public func assignAssetGroup(accountID: UUID, groupID: UUID?) -> String? {
        guard storageUsable else { return "本地数据未能读取。" }
        guard accounts.contains(where: { $0.id == accountID }) else { return "找不到当前账本中的账户。" }
        guard groupID == nil || assetGroups.contains(where: { $0.id == groupID }) else { return "找不到资产分组。" }
        var document = storedDocument
        guard let index = document.accounts.firstIndex(where: { $0.id == accountID }) else { return "找不到账户。" }
        document.accounts[index].assetGroupID = groupID
        return commitAccountDocument(document)
    }

    public func reorderAssetAccounts(_ ids: [UUID]) -> String? {
        guard storageUsable else { return "本地数据未能读取。" }
        let members = accounts.filter { !$0.isArchived }
        guard Set(ids).count == ids.count, ids.allSatisfy({ id in members.contains { $0.id == id } }) else { return "账户顺序无效。" }
        let slots = members.filter { ids.contains($0.id) }.map(\.sortOrder).sorted()
        var document = storedDocument
        for (offset, id) in ids.enumerated() {
            guard let index = document.accounts.firstIndex(where: { $0.id == id }) else { return "找不到账户。" }
            document.accounts[index].sortOrder = slots[offset]
        }
        return commitAccountDocument(document)
    }

    private func accountDocumentFitsAssetTotals(_ document: LedgerDocument) -> Bool {
        guard LedgerAccountValuation.validationError(in: document) == nil else { return false }
        var balances: [UUID: Decimal] = [:]
        let limit = Decimal(Int64.max)
        for account in document.accounts {
            let eligible = document.entries.filter {
                accountPostingDate($0, for: account) != nil &&
                    (account.sharedAcrossBooks == true || $0.bookID == account.bookID || $0.retainsPosting(to: account.id))
            }
            let events = accountOrderedEntries(eligible, for: account)
            var amount = Decimal(account.nativeOpeningBalanceMinor)
            func adjust(_ delta: Decimal) -> Bool { amount += delta;return amount >= -limit && amount <= limit }
            guard amount >= -limit, amount <= limit else { return false }
            for entry in events where !entry.isReimbursementAdjustment {
                let native = LedgerAccountValuation.nativePostingAmount(entry, account: account)
                if account.currencyCode != "CNY", entry.kind != .balanceAdjustment, relatedAccountIDs(for: entry).contains(account.id), native == nil { return false }
                let movement = native ?? entry.amountMinor
                switch entry.kind {
                case .expense:
                    if let paid = entry.foreignExpensePaidMinor {
                        if entry.accountID == account.id, !adjust(-Decimal(paid)) { return false }
                        continue
                    }
                    let debit = entry.splitLines.isEmpty ? Decimal(entry.accountID == account.id ? movement : 0) : entry.splitLines.filter { $0.accountID == account.id }.reduce(Decimal(0)) { $0 + Decimal($1.amountMinor) }
                    guard debit <= limit, adjust(-debit) else { return false }
                    if entry.discountAccountID == account.id, !adjust(Decimal(entry.discountMinor)) { return false }
                case .income, .refund:
                    if entry.accountID == account.id, !adjust(Decimal(movement)) { return false }
                case .transfer:
                    if entry.fromAccountID == account.id, !adjust(-Decimal(movement)) { return false }
                    if entry.toAccountID == account.id, !adjust(Decimal(movement)) { return false }
                    if entry.feeAccountID == account.id, !adjust(-Decimal(entry.feeMinor)) { return false }
                    if entry.discountAccountID == account.id, !adjust(Decimal(entry.discountMinor)) { return false }
                case .balanceAdjustment:
                    if entry.accountID == account.id && entry.currencyCode == account.currencyCode { amount = Decimal(entry.amountMinor);guard amount >= -limit, amount <= limit else { return false } }
                }
            }
            if account.currencyCode == "CNY" { balances[account.id] = amount }
            else {
                // An unused zero-balance foreign account needs no quote, matching
                // legacy document validation and the shared asset-value policy.
                guard LedgerCurrency.codes.contains(account.currencyCode),
                      let converted = LedgerAccountValuation.baseMinor(NSDecimalNumber(decimal: amount).int64Value, account: account) else { return false }
                balances[account.id] = Decimal(converted)
            }
        }
        let plans = document.installmentPlans ?? []
        if plans.contains(where: LedgerInstallmentDomain.hasNonDefaultDebtSettings) {
            let entrySnapshots = LedgerInstallmentLedger.entrySnapshots(in: document)
            for account in document.accounts where plans.contains(where: {
                $0.creditAccountID == account.id && LedgerInstallmentDomain.hasNonDefaultDebtSettings($0)
            }) {
                do {
                    let virtualDebt = try LedgerInstallmentDomain.virtualDebtMinor(
                        for: plans, accountID: account.id, entries: entrySnapshots, asOf: nil
                    )
                    let actualBase = balances[account.id] ?? Decimal(0)
                    let displayedBase = actualBase - Decimal(virtualDebt)
                    guard displayedBase >= -limit, displayedBase <= limit else { return false }
                    balances[account.id] = displayedBase
                } catch {
                    return false
                }
            }
        }
        for book in document.books {
            let members = document.accounts.filter { $0.includesInAssets != false && ($0.bookID == book.id || $0.visibleInAllBooks == true) }
            let values = members.compactMap { balances[$0.id] }
            let net = values.reduce(Decimal(0), +), assets = values.filter { $0 > 0 }.reduce(Decimal(0), +), debt = values.filter { $0 < 0 }.reduce(Decimal(0), +)
            if net > Decimal(Int64.max) || net < -Decimal(Int64.max) || assets > Decimal(Int64.max) || debt < -Decimal(Int64.max) { return false }
        }
        return true
    }

    private func loanOriginIndex(for account: LedgerAccount) -> Int? {
        guard account.kind == .loan, let id = account.loanOriginEntryID else { return nil }
        let rows = storedDocument.entries
        let matches = rows.indices.filter {
            let row = rows[$0]
            return row.id == id && row.kind == .transfer && relatedAccountIDs(for: row).contains(account.id)
        }
        guard matches.count == 1, let index = matches.first,
              rows.filter({ $0.id == id && $0.bookID == rows[index].bookID }).count == 1 else { return nil }
        return index
    }

    public func replicaLoanOrigin(for account: LedgerAccount) -> LedgerEntry? {
        loanOriginIndex(for: account).map { storedDocument.entries[$0] }
    }

    public func saveReplicaLoanAccount(id: UUID? = nil, name rawName: String, note: String, typeID: String, amountText: String, fundingAccountID: UUID?, date: Date, dueDate: Date?, currencyCode: String, ownerBookID: UUID?, includesInAssets: Bool, selectableForRecords: Bool, iconName: String? = nil, images: [LedgerImageSelection]? = nil, preservingOwnerScope: Bool = false) -> String? {
        guard storageUsable, let activeBookID else { return "请先选择可用账本。" }
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 60 else { return "请输入不超过60个字的名称。" }
        guard note.count <= 500 else { return "借款备注不能超过500个字。" }
        guard let type = LedgerAccountType.all.first(where: { $0.id == typeID && $0.kind == .loan }) else { return "请选择有效借贷类型。" }
        guard currencyCode == "CNY" else { return "当前借贷记录需使用人民币。" }
        let isContract = typeID == "借入" || typeID == "借出"
        guard let principal = Money.parseMinorUnits(amountText.isEmpty && !isContract ? "0" : amountText), principal > 0 || (!isContract && principal == 0) else { return "请输入有效金额，借款金额需大于0且最多两位小数。" }
        guard date.timeIntervalSinceReferenceDate.isFinite, (1900...2100).contains(Calendar.current.component(.year, from: date)), dueDate.map({ $0.timeIntervalSinceReferenceDate.isFinite && (1900...2100).contains(Calendar.current.component(.year, from: $0)) && Calendar.current.startOfDay(for: $0) >= Calendar.current.startOfDay(for: date) }) ?? true else { return "收还款时间不能早于借款时间。" }
        guard iconName.map({ !$0.isEmpty && $0.count <= 160 && !$0.contains("/") && !$0.contains("..") }) ?? true else { return "请选择有效图标。" }
        // The active-book view can display recalculated reimbursement fields.
        var document = storedDocument
        let previousAccount = id.flatMap { id in document.accounts.first { $0.id == id } }
        let existingScope = preservingOwnerScope ? previousAccount : nil
        let owner = existingScope?.bookID ?? ownerBookID ?? previousAccount?.bookID ?? activeBookID
        guard document.books.contains(where: { $0.id == owner && !$0.isArchived && $0.currencyCode == "CNY" }) else { return "请选择可用的人民币账本。" }
        var account: LedgerAccount
        var originIndex: Int?
        if let id {
            guard accounts.contains(where: { $0.id == id && !$0.isArchived }),
                  let original = previousAccount, original.displayType.id == typeID,
                  let index = loanOriginIndex(for: original) else { return "找不到唯一的借款起始记录。" }
            let originalEntry = document.entries[index]
            guard originalEntry.feeMinor == 0, originalEntry.discountMinor == 0 else {
                return "找不到可修改的借款起始记录。"
            }
            account = original
            originIndex = index
            if existingScope == nil, let ownerBookID, document.entries.contains(where: { relatedAccountIDs(for: $0).contains(id) && $0.bookID != ownerBookID }) { return "账户仍有其他账本的流水，不能缩小归属范围。" }
        } else {
            let order = (document.accounts.map(\.sortOrder).max() ?? -1).addingReportingOverflow(1)
            guard !order.overflow else { return "账户排序数据超出支持范围。" }
            account = LedgerAccount(name: name, openingBalanceMinor: 0, bookID: owner, kind: .loan, sortOrder: order.partialValue)
        }
        guard !document.accounts.contains(where: { $0.id != account.id && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else { return "已有同名账户。" }
        let origin = originIndex.map { document.entries[$0] }
        let transactionBook = origin?.bookID ?? owner
        let oldFunding = origin.flatMap { $0.fromAccountID == account.id ? $0.toAccountID : $0.fromAccountID }
        if let fundingAccountID {
            guard let funding = document.accounts.first(where: { $0.id == fundingAccountID && $0.id != account.id && $0.kind != .loan && $0.currencyCode == "CNY" && ($0.bookID == transactionBook || $0.sharedAcrossBooks == true) }), fundingAccountID == oldFunding || (!funding.isArchived && funding.selectableForRecords != false) else { return "请选择本账本可用的收付款账户。" }
        }
        let noteChanged = note != (account.note ?? "")
        account.name = name
        if noteChanged { account.note = note.isEmpty ? nil : note }
        account.typeIdentifier = typeID
        if existingScope == nil {
            account.bookID = owner
            account.sharedAcrossBooks = ownerBookID == nil ? true : nil
            account.visibleInAllBooks = ownerBookID == nil ? true : nil
        }
        account.includesInAssets = includesInAssets ? nil : false;account.selectableForRecords = selectableForRecords ? nil : false
        account.loanDueDate = dueDate;account.customIconName = iconName
        let category = document.categories.first { $0.bookID == transactionBook && $0.kind == .transfer && $0.name == "账户互转" && !$0.isArchived }
            ?? LedgerCategory(bookID: transactionBook, name: "账户互转", kind: .transfer)
        var entry = origin ?? LedgerEntry(date: date, kind: .transfer, amountMinor: principal, category: category.name, note: note, bookID: transactionBook, categoryID: category.id)
        entry.date = date
        entry.amountMinor = principal
        if noteChanged { entry.note = note }
        entry.category = category.name
        entry.categoryID = category.id
        entry.fromAccountID = type.usesDebtBalance ? account.id : fundingAccountID
        entry.toAccountID = type.usesDebtBalance ? fundingAccountID : account.id
        if let origin, entry != origin { entry.updatedAt = Date() }
        account.loanOriginEntryID = entry.id
        if let index = document.accounts.firstIndex(where: { $0.id == account.id }) { document.accounts[index] = account } else { document.accounts.append(account) }
        let entryIndex = originIndex ?? document.entries.endIndex
        if originIndex == nil {
            document.entries.append(entry)
        } else {
            document.entries[entryIndex] = entry
        }
        if !document.categories.contains(where: { $0.id == category.id }) { document.categories.append(category) }
        guard accountDocumentFitsAssetTotals(document) else { return "借款使账户或资产合计超出支持范围。" }
        let prepared: PreparedLedgerImages?
        do { prepared = try images.map { try prepareLedgerImages($0, allowedExisting: origin?.attachmentPaths ?? []) } }
        catch { return error.localizedDescription }
        if let prepared {
            if document.entries[entryIndex].attachmentPaths != prepared.paths { document.entries[entryIndex].updatedAt = Date() }
            document.entries[entryIndex].attachmentPaths = prepared.paths
        }
        do {
            try persistence.save(document)
            storedDocument = document;publishActiveBook(activeBookID)
            return nil
        } catch { prepared?.rollback();return "保存借款失败：" + error.localizedDescription }
    }

    public func saveReplicaLoanPayment(accountID: UUID, principalText: String, interestText: String, fundingAccountID: UUID?, date: Date, note: String, images: [LedgerImageSelection] = []) -> String? {
        guard storageUsable, let activeBookID, let account = accounts.first(where: { $0.id == accountID && $0.kind == .loan && !$0.isArchived }) else { return "请选择可用借贷账户。" }
        guard account.currencyCode == "CNY", activeBook?.currencyCode == "CNY" else { return "当前还款需使用人民币。" }
        guard let principal = Money.parseMinorUnits(principalText), principal > 0 else { return "请填写大于0的本金金额，最多两位小数。" }
        guard let interest = Money.parseMinorUnits(interestText.isEmpty ? "0" : interestText) else { return "利息金额无效。" }
        guard note.count <= 500 else { return "备注不能超过500个字。" }
        let calendar = Calendar.current
        guard date.timeIntervalSinceReferenceDate.isFinite, (1900...2100).contains(calendar.component(.year, from: date)) else { return "请选择有效时间。" }
        let postingDay = calendar.startOfDay(for: date)
        if account.loanOriginEntryID != nil {
            guard let origin = replicaLoanOrigin(for: account) else { return "找不到唯一的借款起始记录。" }
            guard postingDay >= calendar.startOfDay(for: origin.date) else {
                return "收还款时间不能早于借款时间。"
            }
        }
        let debt = account.displayType.usesDebtBalance
        if let fundingAccountID {
            guard let funding = accounts.first(where: { $0.id == fundingAccountID && $0.kind != .loan && !$0.isArchived && $0.selectableForRecords != false && $0.currencyCode == "CNY" }), funding.bookID == activeBookID || funding.sharedAcrossBooks == true else { return "请选择本账本可用的收付款账户。" }
        }
        var document = storedDocument
        let category = document.categories.first { $0.bookID == activeBookID && $0.kind == .transfer && !$0.isArchived } ?? LedgerCategory(bookID: activeBookID, name: "账户互转", kind: .transfer)
        let now = Date()
        var payment = LedgerEntry(date: date, kind: .transfer, amountMinor: principal, fromAccountID: debt ? fundingAccountID : accountID, toAccountID: debt ? accountID : fundingAccountID, category: debt ? "还款" : "收款", note: note, bookID: activeBookID, categoryID: category.id, createdAt: now, updatedAt: now)
        let paymentIndex = document.entries.endIndex
        document.entries.append(payment)
        if !document.categories.contains(where: { $0.id == category.id }) { document.categories.append(category) }
        if interest > 0 {
            let title = debt ? "利息支出" : "利息收入", kind: EntryKind = debt ? .expense : .income
            let interestCategory = document.categories.first { $0.bookID == activeBookID && $0.kind == kind && $0.name == title && !$0.isArchived } ?? LedgerCategory(bookID: activeBookID, name: title, kind: kind)
            let precedingSecond = date.addingTimeInterval(-1)
            let interestDate = max(postingDay, precedingSecond)
            // At midnight both postings can serialize to the same timestamp. Preserve their display order with the tie-break timestamp.
            let interestCreatedAt = precedingSecond < postingDay ? now.addingTimeInterval(-1) : now
            var entry = LedgerEntry(date: interestDate, kind: kind, amountMinor: interest,
                accountID: fundingAccountID, category: title, note: note, bookID: activeBookID,
                categoryID: interestCategory.id, createdAt: interestCreatedAt, updatedAt: now)
            entry.relatedLoanAccountID = accountID
            document.entries.append(entry)
            if !document.categories.contains(where: { $0.id == interestCategory.id }) { document.categories.append(interestCategory) }
        }
        guard accountDocumentFitsAssetTotals(document) else { return "还款使账户或资产合计超出范围。" }
        let prepared: PreparedLedgerImages
        do { prepared = try prepareLedgerImages(images, allowedExisting: []) } catch { return error.localizedDescription }
        payment.attachmentPaths = prepared.paths
        document.entries[paymentIndex] = payment
        do { try persistence.save(document);storedDocument = document;publishActiveBook(activeBookID);return nil }
        catch { prepared.rollback();return "保存还款失败：" + error.localizedDescription }
    }

    public func createReplicaAccount(name rawName: String, note: String, typeID: String, balanceText: String, currencyCode: String, ownerBookID: UUID?, includesInAssets: Bool, selectableForRecords: Bool, bankName: String? = nil, creditLimitText: String = "", billingDay: Int? = nil, dueDay: Int? = nil, dueAfterDays: Int? = nil, billingIncludesSameDay: Bool = false, repaymentReminderMinuteOfDay: Int? = nil, valuationRate: String? = nil, allowsCustomBank: Bool = false) -> String? {
        guard storageUsable else { return "本地数据未能读取。" }
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 60 else { return "请输入不超过60个字的账户名称。" }
        guard note.count <= 500 else { return "账户备注不能超过500个字。" }
        guard let type = LedgerAccountType.all.first(where: { $0.id == typeID }) else { return "请选择有效账户类型。" }
        guard LedgerCurrency.codes.contains(currencyCode) else { return "请选择有效账户币种。" }
        guard currencyCode == "CNY" || (type.kind != .credit && type.kind != .loan) else { return "外币信用及借贷账户尚未开放。" }
        guard let enteredBalance = Money.parseSignedMinorUnits(balanceText.isEmpty ? "0" : balanceText) else { return "请输入有效余额，最多两位小数。" }
        let balance = type.usesDebtBalance ? -enteredBalance : enteredBalance
        if let bankName, !LedgerBankCatalog.names.contains(bankName), !(allowsCustomBank && type.requiresBank && LedgerBankCatalog.acceptsName(bankName)) { return "请选择有效银行。" }
        let limit = creditLimitText.isEmpty ? nil : Money.parseMinorUnits(creditLimitText)
        guard creditLimitText.isEmpty || limit != nil else { return "请输入有效信用额度。" }
        guard billingDay.map({ (1...31).contains($0) }) ?? true, dueDay.map({ (1...31).contains($0) }) ?? true, dueAfterDays.map({ (1...31).contains($0) }) ?? true, dueDay == nil || dueAfterDays == nil else { return "请选择有效账单日与还款规则。" }
        guard repaymentReminderMinuteOfDay.map({ (0..<1440).contains($0) }) ?? true else { return "请选择有效提醒时间。" }
        var document = storedDocument
        guard !document.accounts.contains(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else { return "已有同名账户。" }
        guard let owner = ownerBookID ?? activeBookID, document.books.contains(where: { $0.id == owner && !$0.isArchived }) else { return "请选择有效账本。" }
        let order = (document.accounts.map(\.sortOrder).max() ?? -1).addingReportingOverflow(1)
        guard !order.overflow else { return "账户排序已达上限，请先重新排列账户。" }
        var account = LedgerAccount(name: name, openingBalanceMinor: balance, bookID: owner, kind: type.kind, currencyCode: currencyCode, openingBalanceDate: balance == 0 && currencyCode == "CNY" ? .distantPast : Date(), sortOrder: order.partialValue)
        account.bankName = bankName;account.creditLimitMinor = limit;account.billingDay = billingDay;account.dueDay = dueDay;account.dueAfterDays = dueAfterDays;account.billingIncludesSameDay = billingIncludesSameDay ? true : nil
        account.repaymentReminderMinuteOfDay = repaymentReminderMinuteOfDay == 480 ? nil : repaymentReminderMinuteOfDay
        account.typeIdentifier = type.id;account.note = note.isEmpty ? nil : note
        account.includesInAssets = includesInAssets ? nil : false;account.selectableForRecords = selectableForRecords ? nil : false
        if ownerBookID == nil { account.sharedAcrossBooks = true;account.visibleInAllBooks = true }
        if currencyCode != "CNY" {
            let rate = valuationRate ?? cachedCurrencyRate(currencyCode)
            guard LedgerCurrency.convert(0, rate: rate) == 0 else { return "缺少有效的人民币换算汇率，请先设置货币汇率。" }
            guard document.books.first(where: { $0.id == owner })?.currencyCode == "CNY" else { return "外币账户暂需归属人民币账本。" }
            account.openingCurrencyCode = currencyCode;account.assetValuationRate = rate
            document.schemaVersion = max(document.schemaVersion, 11)
        }
        document.accounts.append(account)
        guard accountDocumentFitsAssetTotals(document) else { return "新增余额使资产合计超出支持范围，请调整金额。" }
        return commitAccountDocument(document)
    }

    public func saveReplicaAccountProfile(_ id: UUID, name rawName: String, note: String, typeID: String, balanceText: String, currencyCode: String, ownerBookID: UUID?, includesInAssets: Bool, selectableForRecords: Bool, bankName: String? = nil, creditLimitText: String = "", billingDay: Int? = nil, dueDay: Int? = nil, dueAfterDays: Int? = nil, billingIncludesSameDay: Bool = false, repaymentReminderMinuteOfDay: Int? = nil, valuationRate: String? = nil, allowsCustomBank: Bool = false) -> String? {
        guard storageUsable else { return "本地数据未能读取。" }
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 60 else { return "请输入不超过60个字的账户名称。" }
        guard note.count <= 500 else { return "账户备注不能超过500个字。" }
        guard let type = LedgerAccountType.find(typeID) else { return "请选择有效账户类型。" }
        guard LedgerCurrency.codes.contains(currencyCode) else { return "请选择有效账户币种。" }
        guard currencyCode == "CNY" || (type.kind != .credit && type.kind != .loan) else { return "外币信用及借贷账户尚未开放。" }
        guard let enteredBalance = Money.parseSignedMinorUnits(balanceText.isEmpty ? "0" : balanceText) else { return "请输入有效余额，最多两位小数。" }
        let target = type.usesDebtBalance ? -enteredBalance : enteredBalance
        if let bankName, !LedgerBankCatalog.names.contains(bankName),
           !(type.requiresBank && LedgerBankCatalog.acceptsName(bankName) &&
             (allowsCustomBank || accounts.first(where: { $0.id == id })?.bankName == bankName)) { return "请选择有效银行。" }
        let limit = creditLimitText.isEmpty ? nil : Money.parseMinorUnits(creditLimitText)
        guard creditLimitText.isEmpty || limit != nil else { return "请输入有效信用额度。" }
        guard billingDay.map({ (1...31).contains($0) }) ?? true, dueDay.map({ (1...31).contains($0) }) ?? true, dueAfterDays.map({ (1...31).contains($0) }) ?? true, dueDay == nil || dueAfterDays == nil else { return "请选择有效账单日与还款规则。" }
        guard repaymentReminderMinuteOfDay.map({ (0..<1440).contains($0) }) ?? true else { return "请选择有效提醒时间。" }
        var document = storedDocument
        guard accounts.contains(where: { $0.id == id }), let index = document.accounts.firstIndex(where: { $0.id == id }) else { return "找不到当前账户。" }
        guard !document.accounts.contains(where: { $0.id != id && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else { return "已有同名账户。" }
        let original = document.accounts[index]
        if planUsesAccount(id, in: document) {
            guard original.kind == type.kind,
                  original.displayType.id == type.id,
                  original.currencyCode == currencyCode,
                  original.bookID == (ownerBookID ?? original.bookID),
                  original.sharedAcrossBooks == (ownerBookID == nil ? true : nil),
                  original.creditLimitMinor == limit,
                  selectableForRecords,
                  enteredBalance == (type.usesDebtBalance ? -balanceMinor(for: id) : balanceMinor(for: id)) else {
                return "此账户被分期或周期计划引用，暂不能更改账户归属、类型、币种、共享范围、额度、可用状态或期初余额。"
            }
        }
        let currencyChanged = original.currencyCode != currencyCode
        if currencyChanged {
            guard !document.entries.contains(where: { $0.kind != .balanceAdjustment && relatedAccountIDs(for: $0).contains(id) }),
                  !savedRecordTemplates.contains(where: { relatedAccountIDs(for: $0.entry).contains(id) }) else { return "有关联交易或模板的账户暂不能更改币种。" }
        }
        if currencyCode != "CNY" {
            let rate = valuationRate ?? (currencyChanged ? nil : original.assetValuationRate) ?? cachedCurrencyRate(currencyCode)
            guard LedgerCurrency.convert(0, rate: rate) == 0 else { return "缺少有效的人民币换算汇率，请先设置货币汇率。" }
            document.accounts[index].assetValuationRate = rate
            document.schemaVersion = max(document.schemaVersion, 11)
        } else { document.accounts[index].assetValuationRate = nil }
        if currencyChanged {
            document.accounts[index].openingCurrencyCode = original.openingCurrencyCode ?? original.currencyCode
            document.schemaVersion = max(document.schemaVersion, 11)
        }
        guard let owner = ownerBookID ?? original.bookID ?? activeBookID, document.books.contains(where: { $0.id == owner && !$0.isArchived }) else { return "请选择有效账本。" }
        let scopeChanged = (ownerBookID == nil) != (original.visibleInAllBooks == true) || (ownerBookID != nil && owner != original.bookID)
        if scopeChanged && ownerBookID != nil {
            guard !document.entries.contains(where: { relatedAccountIDs(for: $0).contains(id) && $0.bookID != owner }) else { return "此账户仍被其他账本的账单使用，暂不能限定到该账本。" }
            guard !savedRecordTemplates.contains(where: { relatedAccountIDs(for: $0.entry).contains(id) && $0.bookID != owner }) else { return "此账户仍被其他账本的模板使用。" }
        }
        document.accounts[index].name = name;document.accounts[index].note = note.isEmpty ? nil : note
        document.accounts[index].includesInAssets = includesInAssets ? nil : false;document.accounts[index].selectableForRecords = selectableForRecords ? nil : false
        if type.id != original.displayType.id { document.accounts[index].typeIdentifier = type.id;document.accounts[index].kind = type.kind }
        document.accounts[index].bankName = bankName
        document.accounts[index].creditLimitMinor = limit;document.accounts[index].billingDay = billingDay;document.accounts[index].dueDay = dueDay;document.accounts[index].dueAfterDays = dueAfterDays;document.accounts[index].billingIncludesSameDay = billingIncludesSameDay ? true : nil
        document.accounts[index].repaymentReminderMinuteOfDay = repaymentReminderMinuteOfDay == 480 ? nil : repaymentReminderMinuteOfDay
        document.accounts[index].currencyCode = currencyCode
        if scopeChanged {
            document.accounts[index].bookID = owner
            document.accounts[index].sharedAcrossBooks = ownerBookID == nil ? true : nil
            document.accounts[index].visibleInAllBooks = ownerBookID == nil ? true : nil
        }
        if currencyChanged || target != balanceMinor(for: id) {
            let now = Date()
            document.entries.append(LedgerEntry(date: now, kind: .balanceAdjustment, amountMinor: target, accountID: id, category: "余额调整", note: "", bookID: ownerBookID ?? activeBookID, currencyCode: currencyCode, createdAt: now, updatedAt: now))
        }
        guard accountDocumentFitsAssetTotals(document) else { return "余额使资产合计超出支持范围，请调整金额。" }
        if let error = commitAccountDocument(document) { return error }
        if let activeBookID { publishActiveBook(activeBookID) }
        return nil
    }

    public func deleteAccountSafely(_ id: UUID, in bookID: UUID, verificationCode: Int, input: String) -> String? {
        if let error = assetManagementWriteError(in: bookID) { return error }
        guard (1000...9999).contains(verificationCode), input == String(verificationCode) else {
            return "请输入本次显示的四位校验码。"
        }
        return deleteAccountSafely(id)
    }

    public func deleteAccountSafely(_ id: UUID) -> String? {
        guard storageUsable else { return "本地数据未能读取。" }
        var document = storedDocument
        guard accounts.contains(where: { $0.id == id }), document.accounts.contains(where: { $0.id == id }) else { return "找不到当前账户。" }
        guard !planUsesAccount(id, in: document) else { return "此账户仍被分期或周期计划引用，请先删除对应计划。" }
        func linked(_ entry: LedgerEntry) -> Bool {
            entry.referencedAccountIDs.contains(id) || entry.feeAccountID == id || entry.discountAccountID == id
        }
        guard !document.entries.contains(where: linked) else { return "此账户仍有关联账单，请使用归档保留历史记录。" }
        guard !savedRecordTemplates.contains(where: { linked($0.entry) }), !savedFilters.contains(where: { $0.accountID == id }) else { return "此账户仍被模板或筛选方案使用。" }
        document.accounts.removeAll { $0.id == id }
        return commitAccountDocument(document)
    }

    func addAccount() {
        guard storageUsable else { accountMessage = "本地数据未能读取，当前不能保存账户。"; return }
        let name = accountNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { accountMessage = "请输入账户名称。"; return }
        guard !accounts.contains(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else {
            accountMessage = "已有同名账户。"
            return
        }
        guard let openingBalance = Money.parseSignedMinorUnits(accountOpeningBalanceDraft) else {
            accountMessage = "期初余额无效，请输入最多两位小数的金额。"
            return
        }
        let order = (accounts.map(\.sortOrder).max() ?? -1).addingReportingOverflow(1)
        guard !order.overflow else { accountMessage = "账户排序已达上限，请先重新排列账户。"; return }
        let previousAccounts = accounts
        accounts.append(LedgerAccount(
            name: name,
            openingBalanceMinor: openingBalance,
            bookID: activeBookID,
            kind: accountKindDraft,
            openingBalanceDate: Date(),
            sortOrder: order.partialValue
        ))
        do {
            try persist()
            accountNameDraft = ""
            accountOpeningBalanceDraft = "0"
            accountKindDraft = .cash
            accountMessage = "账户已添加。"
        } catch {
            accounts = previousAccounts
            accountMessage = "保存失败：\(error.localizedDescription)"
        }
    }

    public func updateCreditBilling(for expected: LedgerAccount, limitText: String, billDay: Int,
                                    dueDay: Int?, dueAfterDays: Int?, includesSameDay: Bool,
                                    reminderMinutes: Int, in bookID: UUID) -> String? {
        guard storageUsable, activeBookID == bookID, activeBook?.isArchived == false,
              accounts.contains(expected), expected.kind == .credit, !expected.isArchived,
              let index = storedDocument.accounts.firstIndex(where: { $0.id == expected.id && $0 == expected })
        else { return "账户或账本已变化，请重新打开信用设置。" }
        let limit = limitText.isEmpty ? nil : Money.parseMinorUnits(limitText)
        guard limitText.isEmpty || limit != nil else { return "请输入有效信用额度。" }
        guard (1...31).contains(billDay), (dueDay == nil) != (dueAfterDays == nil),
              (dueDay ?? dueAfterDays).map({ (1...31).contains($0) }) == true,
              (0..<1440).contains(reminderMinutes) else { return "请选择有效的还款规则和提醒时间。" }
        var document = storedDocument
        if planUsesAccount(expected.id, in: document), limit != expected.creditLimitMinor {
            return "此信用卡有分期计划，暂不能调整额度。"
        }
        document.accounts[index].creditLimitMinor = limit
        document.accounts[index].billingDay = billDay
        document.accounts[index].dueDay = dueDay
        document.accounts[index].dueAfterDays = dueAfterDays
        document.accounts[index].billingIncludesSameDay = includesSameDay ? true : nil
        document.accounts[index].repaymentReminderMinuteOfDay = reminderMinutes == 480 ? nil : reminderMinutes
        return commitAccountDocument(document)
    }

    public func beginCreditSettings(_ accountID: UUID) {
        editingCreditAccountID = accountID
        let account = accounts.first(where: { $0.id == accountID })
        creditLimitDraft = account?.creditLimitMinor.map(Money.inputString) ?? ""
        billingDayDraft = account?.billingDay.map(String.init) ?? ""
        dueDayDraft = account?.dueDay.map(String.init) ?? ""
        creditSettingsMessage = nil
    }

    public func saveCreditSettings() -> String? {
        guard storageUsable else { return "本地数据未能安全读取，当前不能保存信用设置。" }
        guard let accountID = editingCreditAccountID,
              let index = accounts.firstIndex(where: { $0.id == accountID && $0.kind == .credit && !$0.isArchived && $0.bookID == activeBookID }) else {
            return "请选择当前账本中未归档的信用账户。"
        }
        let limitText = creditLimitDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let limit: Int64?
        if limitText.isEmpty {
            limit = nil
        } else {
            guard let parsed = Money.parseMinorUnits(limitText) else { return "信用额度须为非负金额，最多两位小数。" }
            limit = parsed
        }
        func parseDay(_ text: String) -> Int? {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.range(of: #"^\d{1,2}$"#, options: .regularExpression) != nil,
                  let day = Int(trimmed), (1...31).contains(day) else { return nil }
            return day
        }
        let billingText = billingDayDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let dueText = dueDayDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let billingDay = billingText.isEmpty ? nil : parseDay(billingText)
        let dueDay = dueText.isEmpty ? nil : parseDay(dueText)
        guard billingText.isEmpty || billingDay != nil else { return "账单日须为 1 至 31 的整数，或留空。" }
        guard dueText.isEmpty || dueDay != nil else { return "还款日须为 1 至 31 的整数，或留空。" }

        let previous = accounts[index]
        if planUsesAccount(accountID, in: documentByReplacingActiveBook()), previous.creditLimitMinor != limit {
            return "此信用卡有分期计划，暂不能调整额度。"
        }
        accounts[index].creditLimitMinor = limit
        accounts[index].billingDay = billingDay
        accounts[index].dueDay = dueDay
        do {
            try persist()
            return nil
        } catch {
            accounts[index] = previous
            return "保存信用设置失败：\(error.localizedDescription)"
        }
    }

    public func setAccountHidden(_ accountID: UUID, hidden: Bool) {
        updateAccount(accountID, failurePrefix: "更新账户显示状态失败") { $0.isHidden = hidden }
    }

    public func setAccountArchived(_ accountID: UUID, archived: Bool, excludeFromAssets: Bool = false) {
        updateAccount(accountID, failurePrefix: "更新账户归档状态失败") {
            $0.isArchived = archived
            if archived && excludeFromAssets { $0.includesInAssets = false }
        }
    }

    public func updateManagedAccountArchive(_ accountID: UUID, in bookID: UUID?, archived: Bool,
                                            includesInAssets: Bool? = nil) -> String? {
        if let error = assetManagementWriteError(in: bookID) { return error }
        guard accounts.contains(where: { $0.id == accountID }) else { return assetManagementReadOnlyMessage }
        updateAccount(accountID, failurePrefix: "更新账户归档状态失败", validateAssetTotals: includesInAssets == true) {
            $0.isArchived = archived
            if let includesInAssets { $0.includesInAssets = includesInAssets ? nil : false }
        }
        return accountMessage
    }

    public func moveAccount(_ accountID: UUID, by offset: Int) {
        guard storageUsable else { accountMessage = "本地数据未能读取，当前不能调整账户顺序。"; return }
        let previous = accounts
        guard let targetAccount = accounts.first(where: { $0.id == accountID }) else { return }
        var active = accounts
            .filter { !$0.isArchived && $0.kind == targetAccount.kind }
            .sorted { $0.sortOrder < $1.sortOrder }
        guard let index = active.firstIndex(where: { $0.id == accountID }) else { return }
        let destination = index + offset
        guard active.indices.contains(destination) else { return }
        active.swapAt(index, destination)
        for (order, account) in active.enumerated() {
            guard let storedIndex = accounts.firstIndex(where: { $0.id == account.id }) else { continue }
            accounts[storedIndex].sortOrder = order
        }
        do {
            try persist()
            accountMessage = "账户顺序已更新。"
        } catch {
            accounts = previous
            accountMessage = "调整顺序失败：\(error.localizedDescription)"
        }
    }

    private func updateAccount(
        _ accountID: UUID,
        failurePrefix: String,
        validateAssetTotals: Bool = false,
        change: (inout LedgerAccount) -> Void
    ) {
        guard storageUsable else { accountMessage = "本地数据未能读取，当前不能修改账户。"; return }
        guard let index = accounts.firstIndex(where: { $0.id == accountID }) else { return }
        let previous = accounts[index]
        change(&accounts[index])
        let candidate = accounts[index]
        if planUsesAccount(accountID, in: documentByReplacingActiveBook()),
           (candidate.bookID != previous.bookID || candidate.kind != previous.kind ||
            candidate.typeIdentifier != previous.typeIdentifier || candidate.currencyCode != previous.currencyCode ||
            candidate.sharedAcrossBooks != previous.sharedAcrossBooks || candidate.creditLimitMinor != previous.creditLimitMinor ||
            candidate.isArchived != previous.isArchived || candidate.isHidden != previous.isHidden ||
            candidate.selectableForRecords != previous.selectableForRecords) {
            accounts[index] = previous
            accountMessage = "此账户被分期或周期计划引用，暂不能归档、隐藏、停用或更改账户类型、币种、共享范围及额度。"
            return
        }
        if validateAssetTotals && !accountDocumentFitsAssetTotals(documentByReplacingActiveBook()) {
            accounts[index] = previous
            accountMessage = "修改后的资产合计超出支持范围。"
            return
        }
        do {
            try persist()
            accountMessage = nil
        } catch {
            accounts[index] = previous
            accountMessage = "\(failurePrefix)：\(error.localizedDescription)"
        }
    }

    public func deletePendingEntry() {
        guard storageUsable else { storageMessage = "本地数据未能读取，当前不能删除流水。"; return }
        guard let id = pendingDeleteID, let activeBookID else { return }
        defer { pendingDeleteID = nil }
        var document = storedDocument
        var rows = document.entries.filter { $0.bookID == activeBookID }
        let targets = rows.filter { $0.id == id }
        guard targets.count == 1, let entry = targets.first else {
            storageMessage = "找不到唯一的当前流水。"
            return
        }
        if entry.isRecurringOwned {
            storageMessage = "周期生成的账单由计划管理，请在周期计划中删除。"
            return
        }
        if entry.installmentPlanID != nil || entry.installmentTermID != nil || entry.installmentComponent != nil {
            storageMessage = "分期本金和利息由计划统一管理，请在分期计划中删除。"
            return
        }
        if let receiptID = entry.reimbursementAdjustmentReceiptID,
           let receipt = rows.first(where: { $0.id == receiptID }), !receipt.claimSourceIDs.isEmpty {
            storageMessage = cancelReplicaReimbursement(expenseIDs: receipt.claimSourceIDs)
            return
        }
        if entry.kind == .expense,
           rows.contains(where: { $0.isClaimIncome(for: id) }) {
            storageMessage = "这笔支出有关联报销收入。请先撤销关联报销，再删除原支出。"
            return
        }
        let affectedClaimIDs = entry.claimSourceIDs.union(entry.sourceExpenseID.map { [$0] } ?? [])
        guard affectedClaimIDs.allSatisfy({ sourceID in
            rows.lazy.filter { $0.id == sourceID && $0.kind == .expense }.prefix(2).count < 2
        }) else {
            storageMessage = "关联原支出不唯一，无法删除此流水。"
            return
        }
        rows.removeAll { $0.id == id || $0.reimbursementAdjustmentReceiptID == id || (entry.kind == .expense && $0.kind == .refund && $0.sourceExpenseID == id) }
        for expenseID in affectedClaimIDs {
            if entry.kind == .income, let index = rows.firstIndex(where: { $0.id == expenseID }) {
                rows[index].reimbursementBatchID = nil
                rows[index].reimbursementSettled = nil
            }
            Self.refreshReimbursement(for: expenseID, in: &rows, preserveClosed: entry.kind == .refund)
        }
        var bookCategories = document.categories.filter { $0.bookID == activeBookID }
        let storedCategoryCount = bookCategories.count
        Self.refreshReplicaReimbursementAdjustments(for: affectedClaimIDs, entries: &rows, categories: &bookCategories)
        replaceRecordRows(rows, for: activeBookID, in: &document)
        document.categories.append(contentsOf: bookCategories.dropFirst(storedCategoryCount))
        do {
            try commitRecordDocument(document, bookID: activeBookID)
            storageMessage = nil
        } catch {
            storageMessage = "删除失败：\(error.localizedDescription)"
        }
    }

    func clearMessages() {
        storageMessage = nil
        bookMessage = nil
        accountMessage = nil
        taxonomyMessage = nil
    }

    func addCategory() {
        saveCategory(id: nil, name: categoryNameDraft, kind: categoryKindDraft)
    }

    private func writableCategoryBook(_ requestedBookID: UUID?) -> UUID? {
        guard storageUsable, let bookID = requestedBookID ?? activeBookID,
              books.contains(where: { $0.id == bookID && !$0.isArchived }) else { return nil }
        return bookID
    }

    private func commitCategoryDocument(_ document: LedgerDocument) throws {
        try writeLedger(document)
        storedDocument = document
        let activeCategories = document.categories.filter { $0.bookID == activeBookID }
        let activeEntries = document.entries.filter { $0.bookID == activeBookID }
        if categories != activeCategories { categories = activeCategories }
        if entries != activeEntries { entries = activeEntries }
        // Target-book category changes still need to refresh scoped pickers.
        books = document.books.sorted { $0.sortOrder < $1.sortOrder }
    }

    func importLocalCategories(_ text: String, expectedBookID: UUID, categoryBookID: UUID? = nil) -> String? {
        guard expectedBookID == writableCategoryBook(categoryBookID) else {
            return "目标账本已切换或不可写，请关闭预览后重试。"
        }
        do {
            var document = documentByReplacingActiveBook()
            let staged = try LedgerLocalCategoryImport.stage(text, bookID: expectedBookID, existing: document.categories)
            document.categories.append(contentsOf: staged)
            try commitCategoryDocument(document)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    public func saveCategory(
        id categoryID: UUID?,
        name rawName: String,
        kind: EntryKind,
        parentID: UUID? = nil,
        symbolName: String = "tag.fill",
        colorHex: String = "#808080",
        bookID requestedBookID: UUID? = nil
    ) {
        guard storageUsable else { taxonomyMessage = "本地数据未能读取，当前不能保存分类。"; return }
        guard let bookID = writableCategoryBook(requestedBookID) else { taxonomyMessage = "请先选择账本。"; return }
        var document = documentByReplacingActiveBook()
        let scopedCategories = document.categories.filter { $0.bookID == bookID }
        if let categoryID, !scopedCategories.contains(where: { $0.id == categoryID && $0.isOrdinaryEntryCategory }) { taxonomyMessage = "找不到当前账本中的分类。"; return }
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { taxonomyMessage = "请输入分类名称。"; return }
        guard !scopedCategories.contains(where: {
            $0.isOrdinaryEntryCategory && $0.id != categoryID && $0.kind == kind && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame
        }) else { taxonomyMessage = "该类型下已有同名分类，请保持分类名称唯一。"; return }

        if let categoryID,
           let existing = scopedCategories.first(where: { $0.id == categoryID }),
           existing.kind != kind {
            taxonomyMessage = "分类建立后不能更改收支类型。"
            return
        }

        if let parentID {
            guard let parent = scopedCategories.first(where: { $0.id == parentID }),
                  parent.isOrdinaryEntryCategory,
                  parent.kind == kind,
                  parent.parentID == nil,
                  !parent.isArchived,
                  parent.id != categoryID else {
                taxonomyMessage = "子分类只能归属当前账本中未归档的一级分类。"
                return
            }
            if let categoryID, scopedCategories.contains(where: { $0.parentID == categoryID }) { taxonomyMessage = "已有二级分类的一级分类不能调整为二级分类。"; return }
        }

        if let categoryID, let index = document.categories.firstIndex(where: { $0.id == categoryID && $0.bookID == bookID }) {
            if document.categories[index].parentID != parentID {
                let maximum = scopedCategories.filter { $0.id != categoryID && $0.kind == kind && $0.parentID == parentID }.map(\.sortOrder).max() ?? -1
                guard maximum < Int.max else { taxonomyMessage = "分类顺序超出支持范围。";return }
                document.categories[index].sortOrder = maximum + 1
            }
            document.categories[index].name = name
            document.categories[index].parentID = parentID
            document.categories[index].symbolName = symbolName
            document.categories[index].colorHex = colorHex
            for index in document.entries.indices where document.entries[index].bookID == bookID {
                if document.entries[index].categoryID == categoryID { document.entries[index].category = name }
                for line in document.entries[index].splitLines.indices where document.entries[index].splitLines[line].categoryID == categoryID {
                    document.entries[index].splitLines[line].category = name
                }
            }
        } else {
            let maximum = scopedCategories.filter { $0.kind == kind && $0.parentID == parentID }.map(\.sortOrder).max() ?? -1
            guard maximum < Int.max else { taxonomyMessage = "分类顺序超出支持范围。";return }
            document.categories.append(LedgerCategory(
                bookID: bookID,
                name: name,
                kind: kind,
                parentID: parentID,
                symbolName: symbolName,
                colorHex: colorHex,
                sortOrder: maximum + 1
            ))
        }

        do {
            try commitCategoryDocument(document)
            categoryNameDraft = ""
            taxonomyMessage = categoryID == nil ? "分类已添加。" : "分类已更新。"
        } catch {
            taxonomyMessage = "保存分类失败：\(error.localizedDescription)"
        }
    }

    func recolorCategories(_ ids: Set<UUID>, colorHex: String, bookID requestedBookID: UUID? = nil) -> String? {
        guard let bookID = writableCategoryBook(requestedBookID) else { return "请先选择可用账本。" }
        var document = documentByReplacingActiveBook()
        let selected = document.categories.indices.filter { document.categories[$0].bookID == bookID && ids.contains(document.categories[$0].id) }
        guard !ids.isEmpty, selected.count == ids.count else { return "请选择当前账本中的分类。" }
        guard colorHex.range(of: "^#[0-9A-Fa-f]{6}$", options: .regularExpression) != nil else { return "颜色格式无效。" }
        let value = colorHex.uppercased()
        guard selected.contains(where: { document.categories[$0].colorHex != value }) else { return nil }
        for index in selected { document.categories[index].colorHex = value }
        do { try commitCategoryDocument(document);return nil }
        catch { return "保存分类颜色失败：" + error.localizedDescription }
    }

    func archiveCategories(_ ids: Set<UUID>, archived: Bool = true, bookID requestedBookID: UUID? = nil) -> String? {
        guard let bookID = writableCategoryBook(requestedBookID) else { return "请先选择可用账本。" }
        var document = documentByReplacingActiveBook()
        let scoped = document.categories.filter { $0.bookID == bookID }
        guard !ids.isEmpty, ids.isSubset(of: Set(scoped.map(\.id))) else { return "请选择当前账本中的分类。" }
        let affected = ids.union(scoped.filter { $0.parentID.map(ids.contains) == true }.map(\.id))
        if archived && affected.contains(where: { planUsesCategory($0, in: document) }) {
            return "分期或周期计划仍在使用所选分类，请先删除对应计划。"
        }
        if !archived, scoped.contains(where: { affected.contains($0.id) && $0.parentID.map { parent in !affected.contains(parent) && scoped.contains { $0.id == parent && $0.isArchived } } == true }) { return "请先恢复上级分类，再恢复这个子分类。" }
        guard scoped.contains(where: { affected.contains($0.id) && $0.isArchived != archived }) else { return nil }
        for index in document.categories.indices where document.categories[index].bookID == bookID && affected.contains(document.categories[index].id) {
            document.categories[index].isArchived = archived
        }
        do { try commitCategoryDocument(document);return nil }
        catch { return "更新分类状态失败：" + error.localizedDescription }
    }

    // Bulk deletion is one document transaction. Unknown reference states never imply permission to remove data.
    func categoryDeletionError(_ ids: Set<UUID>, bookID requestedBookID: UUID? = nil) -> String? {
        guard filterStorageUsable, templateStorageUsable, let bookID = writableCategoryBook(requestedBookID) else { return "分类引用未能完整读取，当前不能删除分类。" }
        let document = documentByReplacingActiveBook()
        let scoped = document.categories.filter { $0.bookID == bookID }
        let selected = scoped.filter { ids.contains($0.id) }
        guard !ids.isEmpty, selected.count == ids.count else { return "请选择当前账本中的分类。" }
        guard !ids.contains(where: { planUsesCategory($0, in: document) }) else { return "分期或周期计划仍在使用该分类，请先删除对应计划。" }
        for kind in Set(selected.map(\.kind)) {
            let roots = scoped.filter { $0.kind == kind && $0.parentID == nil && !$0.isArchived }
            let selectedRoots = roots.filter { ids.contains($0.id) }
            if !selectedRoots.isEmpty && selectedRoots.count == roots.count { return "请至少保留一个类型" }
        }
        if scoped.contains(where: { $0.isArchived && $0.parentID.map(ids.contains) == true }) { return "该分类下存在已归档的二级分类，无法删除，是否执行归档操作？" }
        guard !scoped.contains(where: { $0.parentID.map(ids.contains) == true && !ids.contains($0.id) }) else { return "请先选中一级分类下的全部二级分类" }
        guard !document.entries.contains(where: { entry in
            entry.categoryID.map(ids.contains) == true || entry.splitLines.contains { $0.categoryID.map(ids.contains) == true } ||
            (entry.bookID == bookID && selected.contains { category in category.kind == entry.kind && ((entry.categoryID == nil && category.name == entry.category) || entry.splitLines.contains { $0.categoryID == nil && $0.category == category.name }) })
        }) else { return "选择的分类中有账单，请先迁移账单后删除" }
        guard !savedFilters.contains(where: { $0.categoryID.map(ids.contains) == true }) else { return "筛选方案正在使用该分类，请先修改对应方案。" }
        guard !savedRecordTemplates.contains(where: { $0.entry.categoryID.map(ids.contains) == true || $0.entry.splitLines.contains { $0.categoryID.map(ids.contains) == true } }) else { return "记账模板正在使用该分类，请先修改对应模板。" }
        return nil
    }

    func deleteUnusedCategories(_ ids: Set<UUID>, bookID requestedBookID: UUID? = nil) -> String? {
        if let error = categoryDeletionError(ids, bookID: requestedBookID) { return error }
        guard let bookID = writableCategoryBook(requestedBookID) else { return "请先选择可用账本。" }
        var document = documentByReplacingActiveBook()
        removeCategories(ids, from: bookID, in: &document)
        do { try commitCategoryDocument(document); return nil }
        catch { return "删除分类失败：" + error.localizedDescription }
    }

    func migrateCategoryRecords(_ ids: Set<UUID>, to targetID: UUID, bookID requestedBookID: UUID? = nil) -> String? {
        guard let bookID = writableCategoryBook(requestedBookID) else { return "请先选择可用账本。" }
        var document = documentByReplacingActiveBook()
        let scoped = document.categories.filter { $0.bookID == bookID }
        guard let target = scoped.first(where: { $0.id == targetID && !$0.isArchived && ($0.kind == .expense || $0.kind == .income) }),
              !ids.isEmpty, ids.isSubset(of: Set(scoped.filter { $0.kind == target.kind }.map(\.id))) else { return "请选择当前账本中相同收支类型的分类。" }
        guard target.parentID == nil || scoped.contains(where: { $0.id == target.parentID && !$0.isArchived }) else { return "目标分类的上级已归档。" }
        guard !document.entries.contains(where: { $0.bookID == bookID && $0.categoryID.map(ids.contains) == true && ($0.installmentPlanID != nil || $0.installmentTermID != nil || $0.installmentComponent != nil || $0.isRecurringOwned) }) else {
            return "分期或周期生成的账单由计划管理，暂不支持迁移分类。"
        }
        let sourceNames = Set(scoped.filter { ids.contains($0.id) }.map(\.name))
        let previous = document.entries
        for index in document.entries.indices where document.entries[index].bookID == bookID && document.entries[index].kind == target.kind {
            var entry = document.entries[index]
            if entry.categoryID.map(ids.contains) == true || (entry.categoryID == nil && sourceNames.contains(entry.category)) {
                entry.categoryID = target.id
                entry.category = target.name
            }
            for lineIndex in entry.splitLines.indices {
                let line = entry.splitLines[lineIndex]
                if line.categoryID.map(ids.contains) == true || (line.categoryID == nil && sourceNames.contains(line.category)) {
                    entry.splitLines[lineIndex].categoryID = target.id
                    entry.splitLines[lineIndex].category = target.name
                }
            }
            document.entries[index] = entry
        }
        if document.entries == previous { return nil }
        do { try commitCategoryDocument(document);return nil }
        catch { return "迁移分类数据失败：" + error.localizedDescription }
    }

    func deleteUnusedCategory(_ categoryID: UUID, bookID requestedBookID: UUID? = nil) -> String? {
        guard filterStorageUsable && templateStorageUsable else { return "筛选或模板未能完整读取，不能确认分类引用，请先恢复读取。" }
        guard let bookID = writableCategoryBook(requestedBookID) else { return "本地数据未能读取，当前不能删除分类。" }
        var document = documentByReplacingActiveBook()
        guard let category = document.categories.first(where: { $0.id == categoryID && $0.bookID == bookID }) else { return "找不到当前账本中的分类。" }
        guard !document.categories.contains(where: { $0.bookID == bookID && $0.parentID == category.id }) else { return "已包含二级分类，无法删除" }
        guard !planUsesCategory(categoryID, in: document) else { return "分期或周期计划仍在使用该分类，请先删除对应计划。" }
        let ids: Set<UUID> = [category.id]
        guard !document.entries.contains(where: { entry in
            entry.categoryID.map(ids.contains) == true || entry.splitLines.contains(where: { $0.categoryID.map(ids.contains) == true }) ||
            (entry.bookID == bookID && entry.kind == category.kind && ((entry.categoryID == nil && category.name == entry.category) || entry.splitLines.contains { $0.categoryID == nil && $0.category == category.name }))
        }) else { return "分类已有账单，请先迁移账单或归档分类。" }
        guard !savedFilters.contains(where: { $0.categoryID.map(ids.contains) == true }) else { return "筛选方案正在使用该分类，请先修改对应方案。" }
        guard !savedRecordTemplates.contains(where: { template in template.entry.categoryID.map(ids.contains) == true || template.entry.splitLines.contains(where: { $0.categoryID.map(ids.contains) == true }) }) else { return "记账模板正在使用该分类，请先修改对应模板。" }
        removeCategories(ids, from: bookID, in: &document)
        do { try commitCategoryDocument(document); return nil }
        catch { return "删除分类失败：" + error.localizedDescription }
    }

    private func removeCategories(_ ids: Set<UUID>, from bookID: UUID, in document: inout LedgerDocument) {
        document.categories.removeAll { $0.bookID == bookID && ids.contains($0.id) }
        guard let bookIndex = document.books.firstIndex(where: { $0.id == bookID }) else { return }
        document.books[bookIndex].categoryBudgets?.removeAll { ids.contains($0.categoryID) }
        if var periods = document.books[bookIndex].periodBudgets {
            for index in periods.indices {
                periods[index].categories.removeAll { ids.contains($0.categoryID) }
                periods[index].excludedCategoryIDs?.removeAll { ids.contains($0) }
            }
            document.books[bookIndex].periodBudgets = periods
        }
    }

    func setCategoryArchived(_ categoryID: UUID, archived: Bool, bookID requestedBookID: UUID? = nil) {
        taxonomyMessage = archiveCategories([categoryID], archived: archived, bookID: requestedBookID) ??
            (archived ? "分类已归档；子分类一并归档，历史流水保留。" : "分类及子分类已恢复。")
    }

    func saveCategoryOrder(_ ids: [UUID], kind: EntryKind, parentID: UUID?, bookID requestedBookID: UUID? = nil) -> String? {
        guard let bookID = writableCategoryBook(requestedBookID) else { return "请先选择可用账本。" }
        var document = documentByReplacingActiveBook()
        let siblings = document.categories.filter { $0.bookID == bookID && $0.kind == kind && $0.parentID == parentID && !$0.isArchived }.sorted { $0.sortOrder < $1.sortOrder }
        guard ids.count == siblings.count, Set(ids).count == ids.count, Set(ids) == Set(siblings.map(\.id)) else { return "分类已变化，请重新排序。" }
        if ids == siblings.map(\.id) { return nil }
        let existingSlots = siblings.map(\.sortOrder).sorted()
        let slots = Set(existingSlots).count == siblings.count ? existingSlots : Array(0..<siblings.count)
        for (position, id) in ids.enumerated() {
            guard let index = document.categories.firstIndex(where: { $0.id == id && $0.bookID == bookID }) else { return "找不到当前账本中的分类。" }
            document.categories[index].sortOrder = slots[position]
        }
        do { try commitCategoryDocument(document); return nil }
        catch { return "调整分类顺序失败：" + error.localizedDescription }
    }

    func moveCategory(_ categoryID: UUID, by offset: Int) {
        guard storageUsable else { taxonomyMessage = "本地数据未能读取，当前不能调整分类顺序。"; return }
        let previous = categories
        guard let category = categories.first(where: { $0.id == categoryID }) else { return }
        var siblings = categories
            .filter { $0.kind == category.kind && $0.parentID == category.parentID && !$0.isArchived }
            .sorted { $0.sortOrder < $1.sortOrder }
        guard let index = siblings.firstIndex(where: { $0.id == categoryID }) else { return }
        let destination = index + offset
        guard siblings.indices.contains(destination) else { return }
        siblings.swapAt(index, destination)
        for (order, sibling) in siblings.enumerated() {
            guard let storedIndex = categories.firstIndex(where: { $0.id == sibling.id }) else { continue }
            categories[storedIndex].sortOrder = order
        }
        do {
            try persist()
            taxonomyMessage = "分类顺序已更新。"
        } catch {
            categories = previous
            taxonomyMessage = "调整分类顺序失败：\(error.localizedDescription)"
        }
    }

    public func categoryDisplayName(for category: LedgerCategory) -> String {
        guard let parentID = category.parentID,
              let parent = categories.first(where: { $0.id == parentID }) else { return category.name }
        return "\(parent.name) · \(category.name)"
    }

    func addTag(groupName: String? = nil) {
        guard storageUsable else { taxonomyMessage = "本地数据未能读取，当前不能保存标签。"; return }
        guard let activeBookID else { taxonomyMessage = "请先选择账本。"; return }
        let name = tagNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { taxonomyMessage = "请输入标签名称。"; return }
        guard !tags.contains(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else {
            taxonomyMessage = "已有同名标签。"
            return
        }

        let previous = tags
        let group = groupName?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (group?.count ?? 0) <= 60 else { taxonomyMessage = "标签分组名称不能超过60个字。"; return }
        tags.append(LedgerTag(bookID: activeBookID, name: name, sortOrder: tags.count, groupName: group?.isEmpty == false ? group : nil))
        do {
            try persist()
            tagNameDraft = ""
            taxonomyMessage = "标签已添加。"
        } catch {
            tags = previous
            taxonomyMessage = "保存标签失败：\(error.localizedDescription)"
        }
    }

    var currentTagGroups: [String] {
        var names = activeBook?.tagGroups ?? []
        for tag in tags.sorted(by: { $0.sortOrder < $1.sortOrder }) {
            if let group = tag.groupName, !names.contains(group) { names.append(group) }
        }
        return names
    }

    // Publish taxonomy only after the complete document has been saved successfully.
    private func commitTagDocument(_ document: LedgerDocument) -> String? {
        do {
            try persistence.save(document)
            storedDocument = document
            books = document.books.sorted { $0.sortOrder < $1.sortOrder }
            tags = document.tags.filter { $0.isAvailable(in: activeBookID) }.sorted { $0.sortOrder < $1.sortOrder }
            return nil
        } catch { return "保存标签失败：" + error.localizedDescription }
    }

    public func saveTag(id: UUID? = nil, name rawName: String, groupName: String? = nil, colorHex: String = "#808080") -> String? {
        guard storageUsable, let activeBookID else { return "本地数据未能读取，当前不能保存标签。" }
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        let group = groupName?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return "请输入标签名称。" }
        guard name.count <= 60, (group?.count ?? 0) <= 60 else { return "名称不能超过60个字。" }
        guard colorHex.range(of: "^#[0-9A-Fa-f]{6}$", options: .regularExpression) != nil else { return "请选择有效的标签颜色。" }
        guard !tags.contains(where: { $0.id != id && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else { return "已有同名标签。" }
        var document = documentByReplacingActiveBook()
        if let id {
            guard let index = document.tags.firstIndex(where: { $0.id == id && $0.isAvailable(in: activeBookID) }) else { return "找不到当前账本中的标签。" }
            document.tags[index].name = name; document.tags[index].groupName = group?.isEmpty == false ? group : nil; document.tags[index].colorHex = colorHex
        } else {
            document.tags.append(LedgerTag(bookID: activeBookID, name: name, colorHex: colorHex, sortOrder: (tags.map(\.sortOrder).max() ?? -1) + 1, groupName: group?.isEmpty == false ? group : nil))
        }
        return commitTagDocument(document)
    }

    func saveTagGroup(original: String? = nil, name rawName: String) -> String? {
        guard storageUsable, let activeBookID, let index = books.firstIndex(where: { $0.id == activeBookID }) else { return "请先选择可用账本。" }
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 60 else { return "请输入不超过60个字的分组名称。" }
        let groups = currentTagGroups
        if let original, !groups.contains(original) { return "找不到标签分组。" }
        if let original, tags.contains(where: { $0.sharedAcrossBooks == true && $0.groupName == original }), original != name { return "含跨账本标签的分组暂不能改名，请先逐个调整标签分组。" }
        guard !groups.contains(where: { $0 != original && $0.localizedCaseInsensitiveCompare(name) == .orderedSame }) else { return "已有同名标签分组。" }
        var document = documentByReplacingActiveBook()
        // The document and published books may use different array orders.
        guard let documentIndex = document.books.firstIndex(where: { $0.id == books[index].id }) else { return "找不到账本。" }
        document.books[documentIndex].tagGroups = original.map { old in groups.map { $0 == old ? name : $0 } } ?? (groups + [name])
        if let original { for i in document.tags.indices where document.tags[i].isAvailable(in: activeBookID) && document.tags[i].groupName == original { document.tags[i].groupName = name } }
        return commitTagDocument(document)
    }

    func setTagsEnabled(_ enabled: Bool) -> String? {
        guard storageUsable, let activeBookID else { return "请先选择可用账本。" }
        var document = documentByReplacingActiveBook()
        guard let index = document.books.firstIndex(where: { $0.id == activeBookID }) else { return "找不到账本。" }
        document.books[index].tagsEnabled = enabled
        return commitTagDocument(document)
    }

    func deleteTagGroup(_ name: String) -> String? {
        guard storageUsable, let activeBookID else { return "请先选择可用账本。" }
        guard !name.isEmpty, currentTagGroups.contains(name) else { return "找不到标签分组。" }
        guard !tags.contains(where: { $0.sharedAcrossBooks == true && $0.groupName == name }) else { return "含跨账本标签的分组暂不能删除，请先逐个调整标签分组。" }
        var document = documentByReplacingActiveBook()
        guard let index = document.books.firstIndex(where: { $0.id == activeBookID }) else { return "找不到账本。" }
        let remaining = currentTagGroups.filter { $0 != name }
        for i in document.tags.indices where document.tags[i].isAvailable(in: activeBookID) && document.tags[i].groupName == name { document.tags[i].groupName = nil }
        document.books[index].tagGroups = canonicalTagGroups(remaining, tags: document.tags.filter { $0.isAvailable(in: activeBookID) })
        return commitTagDocument(document)
    }

    func saveTagGroupOrder(_ names: [String]) -> String? {
        guard storageUsable, let activeBookID else { return "请先选择可用账本。" }
        guard names.count == currentTagGroups.count, Set(names).count == names.count, Set(names) == Set(currentTagGroups) else { return "标签分组已变化，请重新排序。" }
        if names == currentTagGroups { return nil }
        var document = documentByReplacingActiveBook()
        guard let index = document.books.firstIndex(where: { $0.id == activeBookID }) else { return "找不到账本。" }
        document.books[index].tagGroups = canonicalTagGroups(names, tags: document.tags.filter { $0.isAvailable(in: activeBookID) })
        return commitTagDocument(document)
    }

    func saveTagOrder(_ ids: [UUID], groupName: String?) -> String? {
        guard storageUsable, let activeBookID else { return "请先选择可用账本。" }
        let siblings = tags.filter { $0.groupName == groupName && $0.isArchived != true }.sorted { $0.sortOrder < $1.sortOrder }
        guard ids.count == siblings.count, Set(ids).count == ids.count, Set(ids) == Set(siblings.map(\.id)) else { return "标签已变化，请重新排序。" }
        if ids == siblings.map(\.id) { return nil }
        let originalSlots = siblings.map(\.sortOrder).sorted()
        let slots = Set(originalSlots).count == siblings.count ? originalSlots : Array(0..<siblings.count)
        var document = documentByReplacingActiveBook()
        let groupOrder = currentTagGroups
        for (position, id) in ids.enumerated() {
            guard let index = document.tags.firstIndex(where: { $0.id == id && $0.isAvailable(in: activeBookID) }) else { return "找不到当前账本中的标签。" }
            document.tags[index].sortOrder = slots[position]
        }
        if let book = document.books.firstIndex(where: { $0.id == activeBookID }) {
            document.books[book].tagGroups = canonicalTagGroups(groupOrder, tags: document.tags.filter { $0.isAvailable(in: activeBookID) })
        }
        return commitTagDocument(document)
    }

    private func canonicalTagGroups(_ names: [String], tags: [LedgerTag]) -> [String]? {
        var inferred: [String] = []
        for tag in tags.sorted(by: { $0.sortOrder < $1.sortOrder }) {
            if let group = tag.groupName, !inferred.contains(group) { inferred.append(group) }
        }
        return names == inferred ? nil : names
    }

    public func setTagArchived(_ id: UUID, archived: Bool) -> String? {
        guard storageUsable, let activeBookID else { return "请先选择可用账本。" }
        var document = documentByReplacingActiveBook()
        guard let index = document.tags.firstIndex(where: { $0.id == id && $0.isAvailable(in: activeBookID) }) else { return "找不到当前账本中的标签。" }
        document.tags[index].isArchived = archived ? true : nil
        return commitTagDocument(document)
    }

    public func deleteUnusedTag(_ id: UUID) -> String? {
        guard filterStorageUsable && templateStorageUsable else { return "筛选或模板未能完整读取，不能确认标签引用，请先恢复读取。" }
        guard storageUsable, let activeBookID else { return "请先选择可用账本。" }
        var document = documentByReplacingActiveBook()
        guard document.tags.contains(where: { $0.id == id && $0.isAvailable(in: activeBookID) }) else { return "找不到当前账本中的标签。" }
        guard !(document.installmentPlans ?? []).contains(where: { ($0.tagIDs ?? []).contains(id) }),
              !(document.recurringPlans ?? []).contains(where: { ($0.tagIDs ?? []).contains(id) }),
              !document.entries.contains(where: { $0.tagIDs.contains(id) }),
              !savedRecordTemplates.contains(where: { $0.entry.tagIDs.contains(id) }),
              !savedFilters.contains(where: { $0.tagID == id }) else {
            return "此标签已关联分期或周期计划、账单、模板或筛选，请使用归档保留历史。"
        }
        let oldGroup = document.tags.first { $0.id == id }?.groupName
        document.tags.removeAll { $0.id == id }
        if let oldGroup, !document.tags.contains(where: { $0.isAvailable(in: activeBookID) && $0.groupName == oldGroup }),
           let book = document.books.firstIndex(where: { $0.id == activeBookID }) {
            document.books[book].tagGroups = currentTagGroups
        }
        return commitTagDocument(document)
    }

    func moveTag(_ id: UUID, by offset: Int) -> String? {
        guard storageUsable, let tag = tags.first(where: { $0.id == id }) else { return "找不到当前账本中的标签。" }
        var siblings = tags.filter { $0.groupName == tag.groupName && $0.isArchived != true }.sorted { $0.sortOrder < $1.sortOrder }
        guard let index = siblings.firstIndex(where: { $0.id == id }), siblings.indices.contains(index + offset) else { return nil }
        siblings.swapAt(index, index + offset)
        let slots = siblings.map(\.sortOrder).sorted()
        var document = documentByReplacingActiveBook()
        for (order, value) in siblings.enumerated() { if let target = document.tags.firstIndex(where: { $0.id == value.id }) { document.tags[target].sortOrder = slots[order] } }
        return commitTagDocument(document)
    }

    private func loadOrSeed(allowSeeding: Bool, seed: () throws -> LedgerDocument) {
        do {
            let loaded = try persistence.loadOrSeed(allowSeeding: allowSeeding, seed: seed)
            guard accountDocumentFitsAssetTotals(loaded) else {
                throw NSError(domain: "ApolloCost.Installment", code: 22,
                              userInfo: [NSLocalizedDescriptionKey: "账户的实际余额与提前计入的分期欠款超出支持范围。"])
            }
            storedDocument = loaded
            books = storedDocument.books.sorted { $0.sortOrder < $1.sortOrder }
            let availableBooks = books.filter { !$0.isArchived }
            let rememberedID = preferences.string(forKey: "ApolloCost.activeBookID").flatMap(UUID.init(uuidString:))
            let selectedID = rememberedID.flatMap { id in availableBooks.first(where: { $0.id == id })?.id }
                ?? availableBooks.first?.id
            guard let selectedID else { throw CocoaError(.fileReadCorruptFile) }
            publishActiveBook(selectedID)
            if preferences.string(forKey: "ApolloCost.activeBookID") != selectedID.uuidString {
                preferences.set(selectedID.uuidString, forKey: "ApolloCost.activeBookID")
            }
        } catch {
            storedDocument = LedgerDocument(books: [], accounts: [], categories: [], tags: [], entries: [])
            books = []
            activeBookID = nil
            categories = []
            tags = []
            accounts = []
            entries = []
            storageUsable = false
            let detail = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
            let separator = detail.last.map { "。.!！?？".contains($0) } == true ? "" : "。"
            storageMessage = "本地数据读取或初始化失败：\(detail)\(separator)请先保留数据文件，避免覆盖。"
        }
    }

    private func persist() throws {
        guard storageUsable else { throw CocoaError(.fileReadCorruptFile) }
        let document = documentByReplacingActiveBook()
        try writeLedger(document)
        storedDocument = document
        books = document.books.sorted { $0.sortOrder < $1.sortOrder }
    }

    private func writeLedger(_ document: LedgerDocument, backupLabel: String? = nil,
                             historyAction: LedgerImportHistoryAction = .preserve,
                             validatingCompanion: () throws -> Void = {}) throws {
        let upgradeBackup: String?
        if let backupLabel {
            upgradeBackup = backupLabel
        } else if document.schemaVersion >= LedgerDocument.reimbursablePriceSchemaVersion && storedDocument.schemaVersion < LedgerDocument.reimbursablePriceSchemaVersion {
            upgradeBackup = "before-reimbursement-price"
        } else if document.entries.contains(where: { $0.importedRefundFX != nil && $0.thirdCurrencyRefundPosting != nil }), storedDocument.schemaVersion < LedgerDocument.cnyThirdCurrencyRefundSchemaVersion {
            upgradeBackup = "before-cny-third-refund"
        } else if document.entries.contains(where: { LedgerImportedRefundSnapshots.usesNativeAccount($0, accounts: document.accounts) }), storedDocument.schemaVersion < LedgerDocument.nativeImportedRefundSchemaVersion {
            upgradeBackup = "before-native-imported-refund"
        } else if document.entries.contains(where: { $0.crossCurrencyRefund?.roundedTargetMinor == 0 }), storedDocument.schemaVersion < LedgerDocument.microRefundSchemaVersion {
            upgradeBackup = "before-micro-currency-refund"
        } else if document.entries.contains(where: { $0.thirdCurrencyRefundPosting != nil }), storedDocument.schemaVersion < LedgerDocument.thirdCurrencyRefundSchemaVersion {
            upgradeBackup = "before-third-currency-refund"
        } else if document.entries.contains(where: { $0.crossCurrencyRefund != nil }), storedDocument.schemaVersion < LedgerDocument.crossCurrencyRefundSchemaVersion {
            upgradeBackup = "before-cross-currency-refund"
        } else if document.entries.contains(where: { $0.importedRefundFX != nil || ($0.kind == .refund && $0.currencyCode != "CNY") }), storedDocument.schemaVersion < LedgerDocument.importedRefundFXSchemaVersion {
            upgradeBackup = "before-imported-refund-fx"
        } else if document.entries.contains(where: { $0.externalRequestID != nil }), storedDocument.schemaVersion < 18 {
            upgradeBackup = "before-external-entry-url"
        } else if document.entries.contains(where: { $0.foreignTransfer?.hasSourceSnapshot == true }), storedDocument.schemaVersion < 12 {
            upgradeBackup = "before-native-source-transfer"
        } else if document.entries.contains(where: { $0.foreignTransfer != nil }), storedDocument.schemaVersion < 9 {
            upgradeBackup = "before-foreign-transfer"
        } else if document.schemaVersion >= LedgerDocument.importHistorySchemaVersion && storedDocument.schemaVersion < LedgerDocument.importHistorySchemaVersion {
            upgradeBackup = "before-import-history"
        } else {
            upgradeBackup = nil
        }
        try persistence.save(document, historyAction: historyAction, backupLabel: upgradeBackup, validatingCompanion: validatingCompanion)
    }
}

/// ApolloCost's local category exchange format. No URL or account is used.
enum LedgerLocalCategoryImport {
    struct Package: Decodable {
        let version: Int
        let categories: [Group]
    }

    struct Group: Decodable {
        let name: String
        let kind: EntryKind
        let children: [String]?
    }

    enum ValidationError: LocalizedError {
        case format, unsupportedVersion, count, name, kind, duplicate(String), order

        var errorDescription: String? {
            switch self {
            case .format: return "无法读取本机分类 JSON，请检查格式。"
            case .unsupportedVersion: return "此分类文件版本不受支持。"
            case .count: return "每次可导入 1 至 64 个分类。"
            case .name: return "分类名称须为 1 至 60 字，且不能包含换行或控制字符。"
            case .kind: return "本机导入只支持支出或收入分类。"
            case .duplicate(let name): return "分类「\(name)」已存在或在导入内容中重复。"
            case .order: return "分类排序已达到上限，未导入。"
            }
        }
    }

    static func stage(_ text: String, bookID: UUID, existing: [LedgerCategory]) throws -> [LedgerCategory] {
        let data = Data(text.utf8)
        guard data.count <= 32 * 1024,
              let package = try? JSONDecoder().decode(Package.self, from: data) else { throw ValidationError.format }
        guard package.version == 1 else { throw ValidationError.unsupportedVersion }
        let count = package.categories.count + package.categories.reduce(0) { $0 + ($1.children?.count ?? 0) }
        guard (1...64).contains(count) else { throw ValidationError.count }
        let local = existing.filter { $0.bookID == bookID }
        var staged: [LedgerCategory] = []

        func append(_ suppliedName: String, kind: EntryKind, parentID: UUID?) throws -> UUID {
            let name = suppliedName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard (1...60).contains(name.count),
                  name.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else {
                throw ValidationError.name
            }
            let occupied = local + staged
            guard !occupied.contains(where: {
                $0.isOrdinaryEntryCategory && $0.kind == kind &&
                    $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame
            }) else { throw ValidationError.duplicate(name) }
            let maximum = occupied.filter { $0.kind == kind && $0.parentID == parentID }.map(\.sortOrder).max() ?? -1
            guard maximum < Int.max else { throw ValidationError.order }
            let item = LedgerCategory(bookID: bookID, name: name, kind: kind, parentID: parentID,
                                      colorHex: kind == .expense ? "#FF8D27" : "#299BEF", sortOrder: maximum + 1)
            staged.append(item)
            return item.id
        }
        for group in package.categories {
            guard group.kind == .expense || group.kind == .income else { throw ValidationError.kind }
            let parentID = try append(group.name, kind: group.kind, parentID: nil)
            for child in group.children ?? [] { _ = try append(child, kind: group.kind, parentID: parentID) }
        }
        return staged
    }
}
