import ApolloCostCore
import SwiftUI
import PhotosUI
import UIKit
import UniformTypeIdentifiers

struct LedgerRecordPresentation: Identifiable {
    let id = UUID()
    let draft: EntryDraft
    let assetSession: LedgerAssetEntrySession
    let templateSourceBookID: UUID?
    let templateEditorName: String?
    let onStandardSave: (() -> Void)?
    let usesOrdinaryPreferences: Bool
    let isExternalConfirmation: Bool

    init(draft: EntryDraft, assetSession: LedgerAssetEntrySession = .init(assetsEnabledAtOpening: nil, isOrdinaryNew: false),
         templateSourceBookID: UUID? = nil, templateEditorName: String? = nil,
         onStandardSave: (() -> Void)? = nil, usesOrdinaryPreferences: Bool = true,
         isExternalConfirmation: Bool = false) {
        self.draft = draft
        self.assetSession = assetSession
        self.templateSourceBookID = templateSourceBookID
        self.templateEditorName = templateEditorName
        self.onStandardSave = onStandardSave
        self.usesOrdinaryPreferences = usesOrdinaryPreferences
        self.isExternalConfirmation = isExternalConfirmation
    }
}

struct QuickRecordSheet: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    @StateObject private var draft: EntryDraft
    @State private var expandedParent: UUID?
    @State private var categoryRequest: CategoryRequest?
    @State private var optionsRequest: RecordOptionsRequest?
    @State private var showDate = false
    @State private var categoryChoice: CategoryRequest?
    @State private var queuedCategoryParent: UUID?
    @State private var openingPreferences: LedgerLocalPreferenceSnapshot.RecordValues?
    @State private var showAccountOrder = false
    @State private var showRateEditor = false
    @State private var showSplitPayment = false
    @State private var directPickedPhotos: [PhotosPickerItem] = []
    @State private var importingDirectPhotos = false
    @State private var openingBookID: UUID?
    @State private var manuallySelectedAccount = false
    @State private var showAccountReminder = false
    @State private var pendingSaveAgain = false
    @State private var editPreview: LedgerStore.ExpenseEditPreview?
    @State private var usesOrdinaryPreferences: Bool
    @State private var notice: String?
    @State private var didCompleteSave = false
    @State private var templateName: String
    @FocusState private var typingNote: Bool
    @FocusState private var typingTemplateName: Bool

    private let assetSession: LedgerAssetEntrySession
    private let templateSourceBookID: UUID?
    private let isTemplateEditor: Bool
    private let isExternalConfirmation: Bool
    private let onStandardSave: (() -> Void)?

    init(presentation: LedgerRecordPresentation) {
        _draft = StateObject(wrappedValue: presentation.draft)
        _templateName = State(initialValue: presentation.templateEditorName ?? "")
        _openingBookID = State(initialValue: presentation.templateSourceBookID ?? presentation.draft.templateDraftOrigin?.bookID)
        assetSession = presentation.assetSession
        templateSourceBookID = presentation.templateSourceBookID
        isTemplateEditor = presentation.templateEditorName != nil
        isExternalConfirmation = presentation.isExternalConfirmation
        onStandardSave = presentation.onStandardSave
        _usesOrdinaryPreferences = State(initialValue: presentation.usesOrdinaryPreferences && presentation.draft.amountText.isEmpty)
    }

    private struct CategoryRequest: Identifiable {
        let id = UUID()
        let parent: UUID?
    }

    private var code: String { draft.currencyCode ?? "CNY" }
    private var store: LedgerStore { controller.store }
    private var preferences: LedgerLocalPreferenceSnapshot.RecordValues { openingPreferences ?? store.recordPreferencesSnapshot }
    private var assetsEnabled: Bool { preferences.assetsEnabled ?? true }
    private var uses24Hours: Bool { preferences.uses24HourTime ?? true }
    private var english: Bool { locale.language.languageCode?.identifier == "en" }
    private var recordBookID: UUID? { isTemplateFlow ? openingBookID : store.activeBookID }
    private var isTemplateFlow: Bool { isTemplateEditor || templateSourceBookID != nil }
    private var categories: [LedgerCategory] {
        let available = isTemplateFlow ? recordBookID.map { store.categories(in: $0) } ?? [] : store.ordinaryEntryCategories
        return available.filter { $0.isOrdinaryEntryCategory && $0.kind == draft.kind && !$0.isArchived }
            .sorted { $0.sortOrder < $1.sortOrder }
    }
    private var roots: [LedgerCategory] { categories.filter { $0.parentID == nil } }
    private var isCategorized: Bool { draft.kind == .expense || draft.kind == .income }
    private var usesInlineCategories: Bool { LedgerIOSQuickRecordPolicy.usesInlineCategories(values: preferences) }
    private var isOrdinaryDraft: Bool {
        usesOrdinaryPreferences && !isTemplateFlow && draft.editingEntryID == nil && draft.sourceExpenseID == nil
    }
    private var accountChoices: [LedgerAccount] {
        ledgerRecordAccountChoices(store: store, bookID: recordBookID, includesHidden: preferences.allowsHiddenAccounts)
    }
    private var attachments: [LedgerImageSelection] {
        draft.imageSelection ?? draft.editingAttachmentPaths.map(LedgerImageSelection.existing)
    }
    @StateObject private var files = DraftImageFiles()
    @ScaledMetric(relativeTo: .body) private var keyHeight = 43

    var body: some View {
        VStack(spacing: 0) {
            topBar.padding(.horizontal, 14).padding(.vertical, 6)
            if isExternalConfirmation {
                Text("来自外部链接的预填草稿，请核对金额、账户与账本后再保存")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 4)
            }
            if isTemplateEditor {
                TextField("模板名称（最多 60 字）", text: $templateName)
                    .focused($typingTemplateName)
                    .submitLabel(.done)
                    .onSubmit { typingTemplateName = false }
                    .textFieldStyle(.roundedBorder).padding(.horizontal, 14)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if isCategorized { categoryGrid }
                    else if draft.kind == .transfer { transferFields }
                    else {
                        HStack {
                            LedgerSystemIconBadge(title: draft.kind == .refund ? "退款入账" : "余额调整")
                            Text(draft.category).font(.headline)
                        }.padding()
                    }
                }.padding(.horizontal, 14).padding(.vertical, 6)
                    .padding(.bottom, isCategorized ? 16 : 0)
            }
            .scrollDismissesKeyboard(.interactively)
            .overlay(alignment: .bottom) {
                if isCategorized {
                    LinearGradient(colors: [theme.background.opacity(0), theme.background], startPoint: .top, endPoint: .bottom)
                        .frame(height: 20)
                        .allowsHitTesting(false)
                }
            }
            if isCategorized && usesInlineCategories { subcategoryStrip.padding(.horizontal, 14) }
            amountPanel.padding(.horizontal, 14).padding(.top, 5)
            VStack(spacing: 6) {
                if accountChoices.isEmpty && assetsEnabled {
                    Text("可在「资产」页为当前账本添加账户。").font(.footnote).foregroundStyle(theme.muted)
                }
                if isTemplateFlow && !controller.canWrite(bookID: recordBookID) {
                    Text("账本已切换或只读，请切回模板所属账本。")
                        .font(.footnote).foregroundStyle(theme.expense)
                } else if let message = draft.validationMessage ?? notice {
                    Text(message).font(.footnote).foregroundStyle(draft.validationMessage == nil ? theme.accentText : theme.expense)
                        .frame(maxWidth: .infinity, alignment: .leading).accessibilityIdentifier("record.feedback")
                }
                if preferences.prefersRemarks == true { metadataRow }
                if !typingNote && !typingTemplateName { optionsBar }
                if preferences.prefersRemarks != true { metadataRow }
                if !typingNote && !typingTemplateName { keypad }
            }.padding(.horizontal, 12).padding(.top, 7).padding(.bottom, 4).background(theme.background)
        }
        .foregroundStyle(theme.text).background(theme.background)
        .tint(theme.accentText)
        .environment(\.ledgerSystemIcons, LedgerSystemIconAppearance(storage: store.preferences,
            style: store.recordPreferencesSnapshot.systemIconStyle))
        .onAppear(perform: prepareOpening)
        .sheet(item: $categoryRequest) { request in
            CategoryManagerSheet(kind: draft.kind, parentID: request.parent) { category in
                if category.kind != draft.kind { changeKind(category.kind) }
                expandedParent = category.parentID ?? category.id
                if preferences.hidesParentCategoryChoice != true || children(of: category.id).isEmpty {
                    selectCategory(category)
                }
            }
        }
        .sheet(item: $categoryChoice, onDismiss: {
            if let parent = queuedCategoryParent {
                queuedCategoryParent = nil
                categoryRequest = .init(parent: parent)
            }
        }) { request in
            NavigationStack {
                LedgerForm {
                    if let parent = request.parent, let category = roots.first(where: { $0.id == parent }) {
                        ForEach(categoryChoices(parent: category)) { choice in
                            Button {
                                selectCategory(choice)
                                expandedParent = category.id
                                categoryChoice = nil
                            } label: { categoryLabel(choice) }
                        }
                        Button {
                            queuedCategoryParent = parent
                            categoryChoice = nil
                        } label: { Label("加二级", systemImage: "plus") }
                            .disabled(isTemplateFlow && !controller.canWrite(bookID: recordBookID))
                    }
                }
                .environment(\.defaultMinListRowHeight, 48)
                .listSectionSpacing(16)
                .navigationTitle("选择分类")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { categoryChoice = nil }
                    }
                }
            }
        }
        .sheet(item: $optionsRequest) { request in
            RecordOptions(draft: draft, files: files, original: attachments, bookID: recordBookID,
                          isTemplateEditor: isTemplateEditor, preferences: preferences, option: request.option,
                          selectAccount: selectAccountManually)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showRateEditor) {
            if let rateConfig = currentRateEditorConfig {
                QuickRecordRateSheet(
                    draft: draft,
                    config: rateConfig,
                    cachedRate: { controller.rate($0) },
                    onUpdateCachedRate: { rate, targetCode in
                        controller.store.updateCachedCurrencyRate(rate, for: targetCode)
                    }
                )
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
        }
        .sheet(isPresented: $showSplitPayment) {
            NavigationStack {
                SplitPaymentEditor(
                    draft: draft,
                    bookID: recordBookID,
                    includesHiddenAccounts: preferences.allowsHiddenAccounts,
                    initialCombination: true,
                    showsCancelButton: true
                )
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .task(id: directPickedPhotos) {
            guard !directPickedPhotos.isEmpty else { return }
            importingDirectPhotos = true
            let result = await DraftPhotoImporter.importItems(
                directPickedPhotos,
                existing: attachments,
                storage: controller.store.imageStorage,
                files: files
            )
            draft.imageSelection = result.updated
            if let message = result.error {
                notice = message
            }
            importingDirectPhotos = false
            directPickedPhotos = []
        }
        .sheet(isPresented: $showDate) {
            RecordDatePanels(date: $draft.date, preferences: preferences)
        }
        .sheet(isPresented: $showAccountOrder) {
            NavigationStack {
                AccountGroupsAndSortView(initialTab: .recordOrder, showsTabs: false)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭") { showAccountOrder = false }
                        }
                    }
            }
        }
        .alert("核对改价影响", isPresented: Binding(get: { editPreview != nil }, set: { if !$0 { editPreview = nil } }),
               presenting: editPreview) { preview in
            Button("确认保存") { save(again: pendingSaveAgain, confirmedAccount: true, confirming: preview) }
            Button("取消", role: .cancel) {}
        } message: { Text($0.text) }
        .confirmationDialog("尚未选择账户", isPresented: $showAccountReminder, titleVisibility: .visible) {
            Button("继续保存") { save(again: pendingSaveAgain, confirmedAccount: true) }
            Button("返回选择", role: .cancel) {}
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Button { dismiss() } label: {
                Image(systemName: "xmark").frame(width: 40, height: 40)
                    .background(theme.card, in: Circle())
                    .shadow(color: .black.opacity(theme.dark ? 0.18 : 0.05), radius: 4, y: 1)
            }
            .buttonStyle(.plain).accessibilityLabel("关闭记账")
            if [.expense, .income, .transfer].contains(draft.kind) {
                let showsTransfer = assetSession.showsTransferChoice(currentIsTransfer: draft.kind == .transfer)
                StatisticsChoicePicker(
                    title: "收支类型",
                    selection: Binding(get: { draft.kind }, set: { changeKind($0, userInitiated: true) }),
                    choices: showsTransfer ? [.expense, .income, .transfer] : [.expense, .income]
                ) { $0.title }
            } else { Text(draft.kind.title).font(.headline).frame(maxWidth: .infinity) }
            if LedgerIOSQuickRecordPolicy.showsCurrencyCapsule(values: preferences, currentCode: code) {
                Menu {
                    ForEach(LedgerIOSQuickRecordPolicy.selectableCurrencyCodes(values: preferences, currentCode: code), id: \.self) { value in
                        Button { selectCurrency(value) } label: {
                            if value == code { Label(value, systemImage: "checkmark") } else { Text(value) }
                        }
                    }
                } label: {
                    HStack(spacing: 3) { Text(code).font(.caption.bold()); Image(systemName: "chevron.down").font(.caption2) }
                        .padding(.horizontal, 10).frame(minHeight: 40).background(theme.soft, in: Capsule())
                }.disabled(draft.isSplitPayment || isTemplateEditor || isExternalConfirmation).accessibilityLabel("记账币种 " + code)
            } else {
                Color.clear.frame(width: 40, height: 40).accessibilityHidden(true)
            }
        }
    }

    private var categoryGrid: some View {
        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 5), spacing: 6) {
                ForEach(roots) { category in
                    let selected = expandedParent == category.id || draft.selectedCategoryID == category.id
                    let hasChildren = !children(of: category.id).isEmpty
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        if !usesInlineCategories && hasChildren {
                            categoryChoice = .init(parent: category.id)
                        } else {
                            expandedParent = category.id
                            if !hasChildren || preferences.hidesParentCategoryChoice != true {
                                selectCategory(category)
                            }
                        }
                    } label: {
                        VStack(spacing: 4) {
                            ZStack(alignment: .topTrailing) {
                                LedgerCategoryGlyph(category: category).frame(width: 36, height: 34)
                                    .foregroundStyle(selected ? theme.accentText : ledgerCategoryTint(category.colorHex, dark: theme.dark))
                                    .background(selected ? theme.soft : ledgerSwatch(category.colorHex).opacity(theme.dark ? 0.22 : 0.12),
                                                in: RoundedRectangle(cornerRadius: 11))
                                if hasChildren {
                                    Text("•••").font(.system(size: 7).bold()).padding(.horizontal, 3)
                                        .foregroundStyle(theme.accentText).background(theme.card, in: Capsule()).offset(x: 3, y: -1)
                                }
                            }
                            Text(category.name).font(.caption).lineLimit(1)
                        }.frame(maxWidth: .infinity, minHeight: 58)
                            .background(selected ? theme.soft.opacity(0.6) : .clear, in: RoundedRectangle(cornerRadius: 12))
                    }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                }
                Button { categoryRequest = .init(parent: nil) } label: {
                    VStack(spacing: 5) {
                        Image(systemName: "plus.circle.dashed").font(.title3)
                        Text("自定义").font(.caption)
                    }.frame(maxWidth: .infinity, minHeight: 58)
                }.buttonStyle(.plain).foregroundStyle(theme.muted)
                    .disabled(isTemplateFlow && !controller.canWrite(bookID: recordBookID))
            }
        }
    }

    @ViewBuilder private var subcategoryStrip: some View {
        if let expandedParent,
           let parent = roots.first(where: { $0.id == expandedParent }),
           !children(of: parent.id).isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(categoryChoices(parent: parent)) { category in
                        let selected = draft.selectedCategoryID == category.id
                        Button(category.name) {
                            if !selected { UISelectionFeedbackGenerator().selectionChanged() }
                            selectCategory(category)
                        }
                            .padding(.horizontal, 10).frame(minHeight: 34)
                            .foregroundStyle(selected ? theme.accentForeground : theme.text)
                            .background(selected ? theme.accent : theme.card, in: Capsule())
                            .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                    Button { categoryRequest = .init(parent: expandedParent) } label: { Label("加二级", systemImage: "plus") }
                        .padding(.horizontal, 10).frame(minHeight: 34)
                        .background(theme.soft, in: Capsule()).foregroundStyle(theme.accentText)
                        .disabled(isTemplateFlow && !controller.canWrite(bookID: recordBookID))
                }.buttonStyle(.plain).font(.caption.weight(.semibold))
            }.scrollIndicators(.hidden)
        }
    }

    private func children(of parent: UUID) -> [LedgerCategory] { categories.filter { $0.parentID == parent } }

    private func categoryChoices(parent: LedgerCategory) -> [LedgerCategory] {
        let children = children(of: parent.id)
        guard !children.isEmpty else { return [] }
        return preferences.hidesParentCategoryChoice == true ? children : [parent] + children
    }

    private func categoryLabel(_ category: LedgerCategory) -> some View {
        HStack {
            LedgerCategoryGlyph(category: category).foregroundStyle(ledgerCategoryTint(category.colorHex, dark: theme.dark))
            Text(category.name)
            Spacer()
            if draft.selectedCategoryID == category.id {
                Image(systemName: "checkmark").foregroundStyle(theme.accentText)
            }
        }
        .foregroundStyle(theme.text)
        .accessibilityAddTraits(draft.selectedCategoryID == category.id ? .isSelected : [])
    }

    private var amountPanel: some View {
        let amount = QuickRecordCommit.previewMinor(draft)
        let numberFonts = LedgerNumberFontOptions(selectedID: store.recordPreferencesSnapshot.recordNumberFontID)
        let effectiveRate = (draft.exchangeRate?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? controller.rate(code).trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(LedgerCurrency.symbol(code)).ledgerHero(24, currency: true).foregroundStyle(theme.muted)
                Text(draft.replicaAmountDisplay.isEmpty ? "0.00" : draft.replicaAmountDisplay)
                    .ledgerHero(34).lineLimit(1).minimumScaleFactor(0.5).accessibilityIdentifier("record.amount")
                Spacer()
            }
            if draft.pendingAmountOperation != nil {
                if let amount {
                    Text("= " + preferences.moneyDisplay.currency(amount, code: code))
                        .font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(theme.accentText)
                        .accessibilityIdentifier("record.amount.preview")
                } else if !draft.amountText.isEmpty {
                    Text("= —").font(.caption).monospacedDigit().foregroundStyle(theme.muted)
                }
            }
            if code != "CNY" {
                Button { showRateEditor = true } label: {
                    HStack(spacing: 5) {
                        if !effectiveRate.isEmpty && LedgerCurrency.convert(0, rate: effectiveRate) == 0 {
                            let converted = amount.flatMap { LedgerCurrency.convert($0, rate: effectiveRate) }.map { preferences.moneyDisplay.amount($0) } ?? "—"
                            Text("≈ \(converted) · 1 \(code) = \(effectiveRate) CNY")
                        } else {
                            Text("未设置 \(code) 汇率 · 点此填写")
                        }
                        Image(systemName: "pencil").font(.caption2)
                    }
                    .font(.caption).monospacedDigit().foregroundStyle(theme.accentText)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("编辑\(code)入账汇率")
            }
        }.ledgerCard().environment(\.ledgerNumberFonts, numberFonts)
    }

    private var currentRateEditorConfig: QuickRecordRateSheet.Configuration? {
        if draft.kind == .transfer,
           let fromAccount = draft.fromAccountID.flatMap({ id in store.accounts.first(where: { $0.id == id }) }),
           let toAccount = draft.toAccountID.flatMap({ id in store.accounts.first(where: { $0.id == id }) }),
           fromAccount.currencyCode != toAccount.currencyCode {
            let fromCode = fromAccount.currencyCode
            let toCode = toAccount.currencyCode
            if fromCode != "CNY" && toCode == "CNY" {
                if (draft.currencyCode ?? "CNY") == "CNY" {
                    let existingSourceRate = draft.transferSourceRate?.trimmingCharacters(in: .whitespacesAndNewlines)
                    let base = controller.rate(fromCode).trimmingCharacters(in: .whitespacesAndNewlines)
                    let reference = (!base.isEmpty && LedgerCurrency.convert(0, rate: base) == 0)
                        ? (LedgerCurrency.reciprocalRate(base) ?? "") : ""
                    let initial = (existingSourceRate?.isEmpty == false ? existingSourceRate! : reference)
                    return .init(
                        mode: .transferSourcePricedInCNY(fromCurrency: fromCode, creditRateBase: base),
                        sourceCode: "CNY",
                        targetCode: fromCode,
                        sourceLabel: "转入金额",
                        targetLabel: "转出扣款",
                        initialRate: initial,
                        referenceRate: reference,
                        foreignUpdateCode: fromCode
                    )
                } else {
                    let reference = controller.rate(fromCode).trimmingCharacters(in: .whitespacesAndNewlines)
                    let current = draft.exchangeRate?.trimmingCharacters(in: .whitespacesAndNewlines)
                    return .init(
                        mode: .ordinary(code: fromCode),
                        sourceCode: fromCode,
                        targetCode: "CNY",
                        sourceLabel: "转出金额",
                        targetLabel: "转入人民币",
                        initialRate: current?.isEmpty == false ? current! : reference,
                        referenceRate: reference,
                        foreignUpdateCode: fromCode
                    )
                }
            }
            if fromCode == "CNY" && toCode != "CNY" {
                let existingDestRate = draft.transferDestinationRate?.trimmingCharacters(in: .whitespacesAndNewlines)
                let base = controller.rate(toCode).trimmingCharacters(in: .whitespacesAndNewlines)
                let reference = (!base.isEmpty && LedgerCurrency.convert(0, rate: base) == 0)
                    ? (LedgerCurrency.reciprocalRate(base) ?? "") : ""
                let initial = (existingDestRate?.isEmpty == false ? existingDestRate! : reference)
                return .init(
                    mode: .transferCNYToForeign(toCurrency: toCode),
                    sourceCode: "CNY",
                    targetCode: toCode,
                    sourceLabel: "转出人民币",
                    targetLabel: "转入金额",
                    initialRate: initial,
                    referenceRate: reference,
                    foreignUpdateCode: toCode
                )
            }
            let existingCross = draft.transferDestinationRate?.trimmingCharacters(in: .whitespacesAndNewlines)
            let sourceBase = (draft.exchangeRate?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
                ?? controller.rate(fromCode).trimmingCharacters(in: .whitespacesAndNewlines)
            let destBase = controller.rate(toCode).trimmingCharacters(in: .whitespacesAndNewlines)
            let reference = LedgerCurrency.crossRate(sourceBaseRate: sourceBase, destinationBaseRate: destBase) ?? ""
            let initial = (existingCross?.isEmpty == false ? existingCross! : reference)
            return .init(
                mode: .transferForeignPair(fromCurrency: fromCode, toCurrency: toCode, sourceBaseRate: sourceBase),
                sourceCode: fromCode,
                targetCode: toCode,
                sourceLabel: "转出金额",
                targetLabel: "转入金额",
                initialRate: initial,
                referenceRate: reference,
                foreignUpdateCode: toCode
            )
        }
        guard code != "CNY" else { return nil }
        let reference = controller.rate(code).trimmingCharacters(in: .whitespacesAndNewlines)
        let current = draft.exchangeRate?.trimmingCharacters(in: .whitespacesAndNewlines)
        return .init(
            mode: .ordinary(code: code),
            sourceCode: code,
            targetCode: "CNY",
            sourceLabel: "原币金额",
            targetLabel: "目标人民币",
            initialRate: current?.isEmpty == false ? current! : reference,
            referenceRate: reference,
            foreignUpdateCode: code
        )
    }

    private var transferFields: some View {
        let fromAccount = draft.fromAccountID.flatMap { id in store.accounts.first(where: { $0.id == id }) }
        let toAccount = draft.toAccountID.flatMap { id in store.accounts.first(where: { $0.id == id }) }
        let transferPreview: LedgerIOSTransferPreview? = {
            guard let fromAccount, let toAccount, fromAccount.currencyCode != toAccount.currencyCode else { return nil }
            return LedgerIOSQuickRecordPolicy.transferPreview(
                fromCurrency: fromAccount.currencyCode,
                toCurrency: toAccount.currencyCode,
                draftCurrencyCode: draft.currencyCode,
                draftExchangeRate: draft.exchangeRate,
                draftTransferDestinationRate: draft.transferDestinationRate,
                draftTransferSourceRate: draft.transferSourceRate,
                inputMinor: QuickRecordCommit.previewMinor(draft),
                cachedRate: controller.rate,
                moneyDisplay: preferences.moneyDisplay
            )
        }()
        let rateLocked: Bool = {
            guard let fromAccount, let toAccount,
                  draft.editedEntrySnapshot?.foreignTransfer != nil else { return false }
            return LedgerCurrency.isObservedForeignCashPair(fromAccount.currencyCode, toAccount.currencyCode)
                || LedgerAccountValuation.supportsObservedCreditRepayment(from: fromAccount, to: toAccount)
        }()

        return VStack(alignment: .leading, spacing: 10) {
            ZStack {
                VStack(spacing: 12) {
                    transferAccountCard(
                        role: "转出",
                        account: fromAccount,
                        selection: draft.fromAccountID,
                        excluding: draft.toAccountID,
                        set: selectSource
                    )
                    transferAccountCard(
                        role: "转入",
                        account: toAccount,
                        selection: draft.toAccountID,
                        excluding: draft.fromAccountID
                    ) {
                        draft.toAccountID = $0
                        draft.transferDestinationRate = nil
                        draft.transferSourceRate = nil
                    }
                }
                Button(action: swapTransferAccounts) {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.subheadline.bold())
                        .foregroundStyle(theme.accentText)
                        .frame(width: 38, height: 38)
                        .background(theme.card, in: Circle())
                        .overlay(Circle().strokeBorder(theme.hairline, lineWidth: 1))
                        .shadow(color: .black.opacity(theme.dark ? 0.25 : 0.08), radius: 4, y: 2)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(draft.fromAccountID == nil && draft.toAccountID == nil)
                .accessibilityLabel("互换转出与转入账户")
            }
            if let transferPreview {
                if rateLocked {
                    transferPreviewRow(transferPreview, editable: false)
                } else {
                    Button { showRateEditor = true } label: {
                        transferPreviewRow(transferPreview, editable: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("编辑跨币汇率")
                }
            }
            if draft.hasSameTransferAccount {
                Text("转出与转入账户须不同。").font(.footnote).foregroundStyle(theme.expense)
            }
        }
    }

    private func transferAccountCard(
        role: String,
        account: LedgerAccount?,
        selection: UUID?,
        excluding: UUID?,
        set: @escaping (UUID?) -> Void
    ) -> some View {
        Menu {
            accountMenuItems(selection: selection, external: true, excluding: excluding, showsSplitPayment: false, set: set)
        } label: {
            HStack(spacing: 10) {
                Text(role)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.muted)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(theme.soft, in: Capsule())
                Text(account?.name ?? "外部账户")
                    .font(.subheadline.bold())
                    .foregroundStyle(theme.text)
                    .lineLimit(1)
                Spacer()
                if let account {
                    Text(account.currencyCode)
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(theme.muted)
                }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2)
                    .foregroundStyle(theme.muted)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            .background(theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(theme.hairline, lineWidth: 0.7))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(role)账户 \(account?.name ?? "外部账户")")
    }

    private func transferPreviewRow(_ preview: LedgerIOSTransferPreview, editable: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.left.arrow.right.circle")
            Text(preview.summary)
            Spacer()
            if editable { Image(systemName: "pencil").font(.caption2) }
        }
        .font(.caption)
        .monospacedDigit()
        .foregroundStyle(preview.isMissingRate ? theme.expense : theme.accentText)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(theme.soft.opacity(0.65), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private func swapTransferAccounts() {
        let oldFrom = draft.fromAccountID
        let oldTo = draft.toAccountID
        guard oldFrom != oldTo else { return }
        draft.toAccountID = oldFrom
        selectSource(oldTo)
        draft.validationMessage = nil
    }

    private func accountMenu(
        selection: UUID?,
        external: Bool,
        excluding: UUID? = nil,
        showsSplitPayment: Bool = false,
        set: @escaping (UUID?) -> Void
    ) -> some View {
        Menu {
            accountMenuItems(selection: selection, external: external, excluding: excluding, showsSplitPayment: showsSplitPayment, set: set)
        } label: {
            Label(selection.map { store.accountName($0) } ?? (external ? "外部账户" : "选择账户"), systemImage: "wallet.bifold")
                .font(.caption.bold()).lineLimit(1)
        }
    }

    @ViewBuilder
    private func accountMenuItems(
        selection: UUID?,
        external: Bool,
        excluding: UUID?,
        showsSplitPayment: Bool,
        set: @escaping (UUID?) -> Void
    ) -> some View {
        Button(external ? "外部账户" : "不选账户") { if selection != nil { set(nil) } }
        ForEach(ledgerRecordAccountChoices(store: store, bookID: recordBookID, selectedID: selection,
                                          includesHidden: preferences.allowsHiddenAccounts)
            .filter { $0.id != excluding && (!isTemplateEditor || $0.currencyCode == "CNY") }) { account in
            Button(account.name + " · " + account.currencyCode) {
                if selection != account.id { set(account.id) }
            }
        }
        if showsSplitPayment {
            Divider()
            Button { openSplitPayment() } label: {
                Label("组合付款（多账户）…", systemImage: "rectangle.split.2x1")
            }
        }
        Divider()
        Button("调整记账账户顺序", systemImage: "arrow.up.arrow.down") { showAccountOrder = true }
            .disabled(!controller.canWrite(bookID: openingBookID))
    }
    private var metadataRow: some View {
        HStack(spacing: 8) {
            TextField("添加备注", text: $draft.note).font(.subheadline).focused($typingNote)
                .submitLabel(.done).onSubmit { typingNote = false }
                .padding(.horizontal, 10).frame(minHeight: 44).background(theme.card, in: Capsule())
            if typingNote {
                Button("收起") { typingNote = false }.font(.caption.bold())
            } else if !isTemplateEditor {
                Button { showDate = true } label: {
                    Label(LedgerClockDisplay.dated(draft.date, pattern: "MM/dd", uses24Hours: uses24Hours, english: english),
                          systemImage: "calendar")
                        .font(.caption.weight(.semibold)).monospacedDigit().lineLimit(1)
                        .padding(.horizontal, 9).frame(minHeight: 44).background(theme.soft, in: Capsule())
                }
                .accessibilityLabel(english ? "Change transaction date" : "更改账单日期")
                .accessibilityValue(LedgerClockDisplay.dated(draft.date, pattern: "yyyy/MM/dd", uses24Hours: uses24Hours, english: english))
                .accessibilityIdentifier("record.date")
            }
        }
    }

    private var optionsBar: some View {
        let compact = preferences.recordOptionsStyle == 0
        let ordered: [LedgerRecordOption] = compact
            ? (draft.kind == .transfer ? [.fee, .discount, .image, .tag, .marks] : [.account, .discount, .image, .tag, .marks, .reimbursement])
            : LedgerRecordOption.configured(preferences.visibleOptions) + [.marks]
        return HStack(spacing: 6) {
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(ordered.filter { available($0) }) { option in
                        let selected = optionSelected(option)
                        optionChip(option, compact: compact, selected: selected)
                            .overlay {
                                if !selected {
                                    Capsule().strokeBorder(theme.hairline, lineWidth: 0.5).allowsHitTesting(false)
                                }
                            }
                    }
                }.buttonStyle(.plain).font(.caption.weight(.semibold))
            }.scrollIndicators(.hidden)
            Button { optionsRequest = .init() } label: {
                Image(systemName: "slider.horizontal.3").frame(width: 44, height: 44).background(theme.soft, in: Circle())
            }.accessibilityLabel(english ? "More transaction options" : "更多账单选项")
        }
        .accessibilityIdentifier(compact ? "record.options.compact" : "record.options.standard")
    }

    @ViewBuilder
    private func optionChip(_ option: LedgerRecordOption, compact: Bool, selected: Bool) -> some View {
        switch option {
        case .account:
            if !draft.isSplitPayment {
                accountMenu(
                    selection: draft.accountID,
                    external: false,
                    showsSplitPayment: draft.kind == .expense && code == "CNY",
                    set: selectAccountManually
                )
                .padding(.horizontal, 9)
                .frame(minHeight: 44)
                .background(selected ? theme.soft : theme.card, in: Capsule())
            } else {
                Button { openSplitPayment() } label: {
                    Label {
                        Text("组合付款 · \(draft.splitLines.count) 户")
                    } icon: {
                        optionGlyph(.account)
                    }
                    .padding(.horizontal, 9).frame(minHeight: 44)
                    .foregroundStyle(theme.accentText)
                    .background(theme.soft, in: Capsule())
                }
                .accessibilityAddTraits(.isSelected)
            }

        case .reimbursement:
            Button { draft.isReimbursable.toggle() } label: {
                Label {
                    Text(option.title(locale: locale))
                } icon: {
                    optionGlyph(.reimbursement)
                }
                .padding(.horizontal, 9).frame(minHeight: 44)
                .foregroundStyle(draft.isReimbursable ? theme.accentText : theme.text)
                .background(draft.isReimbursable ? theme.soft : theme.card, in: Capsule())
            }
            .accessibilityValue(draft.isReimbursable ? "已开启" : "未开启")
            .accessibilityAddTraits(draft.isReimbursable ? .isSelected : [])

        case .marks:
            Menu {
                Toggle("不计入收支", isOn: $draft.excludeFromIncomeExpense)
                if draft.kind != .income {
                    Toggle("不计入预算", isOn: $draft.excludeFromBudget)
                }
            } label: {
                optionChipLabel(option, compact: compact, selected: selected, badge: nil)
            }
            .accessibilityLabel(option.title(locale: locale))
            .accessibilityAddTraits(selected ? .isSelected : [])

        case .image:
            if attachments.isEmpty && preferences.billImagesEnabled != false {
                PhotosPicker(
                    selection: $directPickedPhotos,
                    maxSelectionCount: LedgerImageStorage.maximumAttachmentCount,
                    selectionBehavior: .ordered,
                    matching: .images
                ) {
                    if importingDirectPhotos {
                        ProgressView()
                            .controlSize(.small)
                            .frame(minWidth: 44, minHeight: 44)
                            .background(theme.card, in: Circle())
                    } else {
                        optionChipLabel(option, compact: compact, selected: false, badge: nil)
                    }
                }
                .accessibilityLabel(option.title(locale: locale))
            } else {
                Button { optionsRequest = .init(option: .image) } label: {
                    optionChipLabel(option, compact: compact, selected: selected, badge: attachments.isEmpty ? nil : "\(attachments.count)")
                }
                .accessibilityLabel(option.title(locale: locale))
                .accessibilityValue(attachments.isEmpty ? "" : "\(attachments.count) 张")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }

        case .tag, .fee, .discount:
            Button { optionsRequest = .init(option: option) } label: {
                optionChipLabel(option, compact: compact, selected: selected, badge: nil)
            }
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
    }

    @ViewBuilder
    private func optionChipLabel(_ option: LedgerRecordOption, compact: Bool, selected: Bool, badge: String?) -> some View {
        let title = option.title(locale: locale)
        if compact && [.discount, .image, .tag, .marks].contains(option) {
            ZStack(alignment: .topTrailing) {
                optionGlyph(option)
                    .frame(minWidth: 44, minHeight: 44)
                    .foregroundStyle(selected ? theme.accentText : theme.text)
                    .background(selected ? theme.soft : theme.card, in: Circle())
                if let badge {
                    Text(badge)
                        .font(.system(size: 10, weight: .bold))
                        .monospacedDigit()
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .foregroundStyle(theme.accentForeground)
                        .background(theme.accent, in: Capsule())
                        .offset(x: 2, y: -2)
                }
            }
            .accessibilityLabel(title)
        } else {
            Label {
                Text(badge.map { "\(title) · \($0)" } ?? title)
            } icon: {
                optionGlyph(option)
            }
            .padding(.horizontal, 9).frame(minHeight: 44)
            .foregroundStyle(selected ? theme.accentText : theme.text)
            .background(selected ? theme.soft : theme.card, in: Capsule())
        }
    }

    private func openSplitPayment() {
        if draft.pendingAmountOperation != nil, let error = draft.finishAmountCalculation() {
            draft.validationMessage = error
            return
        }
        showSplitPayment = true
    }

    private func optionGlyph(_ option: LedgerRecordOption) -> some View {
        Image(systemName: option.symbol)
    }

    private func available(_ option: LedgerRecordOption) -> Bool {
        option.isAvailable(draft: draft, preferences: preferences, isTemplateEditor: isTemplateEditor, hasImages: !attachments.isEmpty)
    }

    private func optionSelected(_ option: LedgerRecordOption) -> Bool {
        switch option {
        case .account: draft.isSplitPayment || draft.accountID != nil
        case .tag: !draft.tagIDs.isEmpty
        case .fee: (Money.parseMinorUnits(draft.feeText) ?? 0) > 0
        case .discount: (Money.parseMinorUnits(draft.discountText) ?? 0) > 0
        case .reimbursement: draft.isReimbursable
        case .image: !attachments.isEmpty
        case .marks: draft.excludeFromIncomeExpense || draft.excludeFromBudget
        }
    }

    private var keypad: some View {
        let complete = isExternalConfirmation ? "确认保存" : isTemplateFlow ? "保存" : "完成"
        let primaryKey = draft.replicaShowsEquals ? "=" : complete
        let again = templateSourceBookID != nil ? "保存再记" : "再记"
        let keys = ["7","8","9","⌫", "4","5","6","+", "1","2","3","−", ".","0",again,primaryKey]
        let blocksSave = draft.hasSameTransferAccount || importingDirectPhotos || (isTemplateFlow && !controller.canWrite(bookID: recordBookID))
        return VStack(spacing: 5) {
            if preferences.showsMultiply {
                HStack(spacing: 6) {
                    ForEach([AmountOperation.multiply, .divide], id: \.rawValue) { op in
                        let active = draft.pendingAmountOperation == op
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            operation(op)
                        } label: {
                            Text(op.rawValue)
                                .font(.headline)
                                .frame(maxWidth: .infinity, minHeight: 32)
                                .foregroundStyle(active ? theme.accentText : theme.text)
                                .background(active ? theme.soft : theme.card, in: RoundedRectangle(cornerRadius: 9))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(op == .multiply ? "乘" : "除")
                        .accessibilityAddTraits(active ? .isSelected : [])
                    }
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 5) {
                ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                    let isPrimary = key == primaryKey
                    let isEquals = key == "="
                    let isActiveOp = (key == "+" && draft.pendingAmountOperation == .add)
                        || (key == "−" && draft.pendingAmountOperation == .subtract)
                    let hidesAgain = key == again && (isTemplateEditor || isExternalConfirmation)
                    let disabled = (key == again && (draft.editingEntryID != nil || hidesAgain || blocksSave))
                        || (isPrimary && !isEquals && blocksSave)
                    Button { press(key) } label: {
                        Group {
                            if key == "⌫" {
                                Image(systemName: "delete.left").font(.title3)
                            } else if isPrimary || key == again {
                                Text(key).font(key == again && templateSourceBookID != nil ? .subheadline.bold() : .headline)
                            } else {
                                Text(key).ledgerHero(22)
                            }
                        }
                        .lineLimit(1).minimumScaleFactor(0.75)
                        .frame(maxWidth: .infinity, minHeight: keyHeight)
                        .foregroundStyle(isPrimary ? theme.accentForeground : (isActiveOp ? theme.accentText : theme.text))
                        .background(isPrimary ? theme.accent : (isActiveOp ? theme.soft : theme.card), in: RoundedRectangle(cornerRadius: 11))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(keypadAccessibilityLabel(key))
                    .opacity(hidesAgain ? 0 : 1)
                    .disabled(disabled)
                    .accessibilityHidden(hidesAgain)
                }
            }
        }
        .environment(\.ledgerNumberFonts, LedgerNumberFontOptions(selectedID: store.recordPreferencesSnapshot.recordNumberFontID))
    }

    private func keypadAccessibilityLabel(_ key: String) -> String {
        switch key {
        case "⌫": "退格"
        case "+": "加"
        case "−": "减"
        case "=": "等于，计算结果"
        default: key
        }
    }

    private func press(_ key: String) {
        notice = nil
        switch key {
        case "=": draft.validationMessage = draft.finishAmountCalculation()
        case "完成", "保存", "确认保存": return save(again: false)
        case "再记", "保存再记": return save(again: true)
        case "⌫": draft.replicaDeleteAmountKey()
        case "+": operation(.add)
        case "−": operation(.subtract)
        default: draft.appendAmountKey(key)
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
    private func operation(_ operation: AmountOperation) {
        notice = nil
        draft.validationMessage = draft.replicaOperationKey(operation, alternate: operation)
    }
    private func prepareOpening() {
        guard openingPreferences == nil else { return }
        openingPreferences = store.recordPreferencesSnapshot
        if openingBookID == nil { openingBookID = store.activeBookID }
        let fresh = isOrdinaryDraft
        if fresh && draft.kind == .expense, preferences.remembersLastRecordKind == true,
           let raw = preferences.lastRecordKind, let remembered = EntryKind(rawValue: raw),
           [.income, .transfer].contains(remembered),
           assetSession.keepsInitialKind(isTransfer: remembered == .transfer) {
            changeKind(remembered)
        } else if isCategorized, let existing = categories.first(where: { $0.id == draft.selectedCategoryID }) {
            expandedParent = existing.parentID ?? existing.id
        } else if isExternalConfirmation, let existing = categories.first(where: { $0.name == draft.category }) {
            expandedParent = existing.parentID ?? existing.id
        } else if isCategorized, !isExternalConfirmation, draft.editingEntryID == nil {
            selectFirstCategory()
        }
        if fresh { recommendAccount(useFallback: true) }
    }

    private func selectFirstCategory() {
        if let category = categories.first(where: { $0.id == draft.selectedCategoryID })
            ?? roots.first(where: { $0.name == draft.category }) ?? roots.first {
            let selectable = preferences.hidesParentCategoryChoice == true ? children(of: category.id).first ?? category : category
            draft.selectCategory(selectable)
            expandedParent = selectable.parentID ?? selectable.id
        }
    }

    private func selectCategory(_ category: LedgerCategory) {
        draft.selectCategory(category)
        draft.validationMessage = nil
        recommendAccount()
    }

    private func changeKind(_ kind: EntryKind, userInitiated: Bool = false) {
        guard kind != draft.kind else { return }
        guard assetSession.permitsKindChange(currentIsTransfer: draft.kind == .transfer, requestsTransfer: kind == .transfer) else { return }
        // 普通胶囊已内置触感，仅给辅助字号的菜单补齐。
        if userInitiated && dynamicType.isAccessibilitySize { UISelectionFeedbackGenerator().selectionChanged() }
        draft.changeRecordKind(to: kind)
        expandedParent = nil
        manuallySelectedAccount = false
        if isCategorized {
            selectFirstCategory()
            recommendAccount(useFallback: true)
        }
        else if kind == .transfer {
            draft.category = kind.defaultCategory
            selectSource(draft.fromAccountID)
        }
    }

    private func selectAccountManually(_ id: UUID?) {
        manuallySelectedAccount = true
        store.selectRecordAccount(id, draft: draft)
        fillMissingRate()
    }

    private func recommendAccount(useFallback: Bool = false) {
        guard isOrdinaryDraft, isCategorized, !draft.isSplitPayment, !manuallySelectedAccount,
              let bookID = recordBookID, bookID == store.activeBookID else { return }
        let accounts = accountChoices
        let available = Set(accounts.map(\.id))
        let byBook = draft.kind == .income ? preferences.incomeAccounts : preferences.expenseAccounts
        let preferred = byBook[bookID.uuidString].flatMap(UUID.init(uuidString:)).flatMap { available.contains($0) ? $0 : nil }
        let history = (preferences.recommendsCategoryAccount || preferences.recommendsLastAccount) && preferred == nil
            ? store.sortedEntries.filter { $0.kind == draft.kind && $0.accountID.map(available.contains) == true } : []
        let category = preferences.recommendsCategoryAccount ? history.first {
            $0.categoryID.map { $0 == draft.selectedCategoryID } ?? ($0.category == draft.category)
        }?.accountID : nil
        let recent = preferences.recommendsLastAccount ? history.first?.accountID : nil
        let fallback = useFallback ? accounts.first?.id : nil
        guard useFallback || preferred != nil || category != nil || recent != nil else { return }
        let account = preferred ?? category ?? recent ?? fallback
        if account != draft.accountID { store.selectRecordAccount(account, draft: draft) }
        fillMissingRate()
    }
    private func selectSource(_ id: UUID?) {
        draft.transferDestinationRate = nil
        draft.transferSourceRate = nil
        if id == nil {
            draft.fromAccountID = nil
            if code != "CNY" {
                draft.currencyCode = "CNY"
                draft.exchangeRate = nil
            }
        } else {
            store.selectTransferSourceAccount(id, draft: draft)
            fillMissingRate()
        }
    }
    private func selectCurrency(_ value: String) {
        QuickRecordCommit.selectCurrency(value, for: draft, rate: controller.rate)
    }
    private func fillMissingRate() {
        if code != "CNY", draft.exchangeRate?.isEmpty != false { draft.exchangeRate = controller.rate(code) }
    }
    private func save(again: Bool, confirmedAccount: Bool = false, confirming preview: LedgerStore.ExpenseEditPreview? = nil) {
        func reportSaveResult(_ error: String?) {
            draft.validationMessage = error
            UINotificationFeedbackGenerator().notificationOccurred(error == nil ? .success : .warning)
        }

        guard !didCompleteSave, !isExternalConfirmation || !again else { return }
        guard controller.canWrite(bookID: openingBookID) else {
            reportSaveResult("账本已切换或只读，请重新打开记账。")
            return
        }
        if isTemplateEditor {
            if draft.pendingAmountOperation != nil, let error = draft.finishAmountCalculation() {
                reportSaveResult(error)
                return
            }
            if draft.amountText.isEmpty { draft.amountText = "0" }
            if draft.feeText.isEmpty { draft.feeText = "0" }
            if draft.discountText.isEmpty { draft.discountText = "0" }
            let error = store.saveRecordTemplate(draft: draft, name: templateName,
                editingID: draft.templateDraftOrigin?.originalTemplate?.id)
            reportSaveResult(error)
            if error == nil {
                didCompleteSave = true
                dismiss()
            }
            return
        }
        if let templateSourceBookID, draft.targetBookID != templateSourceBookID {
            reportSaveResult("模板草稿须保存在模板所属账本。")
            return
        }
        if !confirmedAccount && isOrdinaryDraft && isCategorized && !draft.isSplitPayment && draft.accountID == nil
            && preferences.remindsAccount && assetsEnabled && !accountChoices.isEmpty {
            pendingSaveAgain = again
            showAccountReminder = true
            return
        }
        if preview == nil, let impact = store.expenseEditPreview(draft) {
            pendingSaveAgain = again
            editPreview = impact
            return
        }
        let savedKind = draft.kind
        let remember = isOrdinaryDraft && [.expense, .income, .transfer].contains(savedKind)
            && store.recordPreferencesSnapshot.remembersLastRecordKind == true
        let error = QuickRecordCommit.save(draft, in: store, again: again, confirming: preview)
        reportSaveResult(error)
        guard error == nil else { return }
        let preferencesError = remember ? store.updateRecordPreferences { $0.lastRecordKind = savedKind.rawValue } : nil
        files.clear()
        if again {
            if let templateSourceBookID { draft.targetBookID = templateSourceBookID }
            expandedParent = nil
            if isCategorized {
                selectFirstCategory()
                recommendAccount(useFallback: true)
            }
            notice = preferencesError.map { "账单已保存。记账属性未能记住：\($0)" } ?? "已保存，可继续记账。"
        } else {
            didCompleteSave = true
            dismiss()
            onStandardSave?()
        }
    }
}

private struct QuickRecordRateSheet: View {
    struct Configuration {
        enum Mode {
            case ordinary(code: String)
            case transferCNYToForeign(toCurrency: String)
            case transferSourcePricedInCNY(fromCurrency: String, creditRateBase: String)
            case transferForeignPair(fromCurrency: String, toCurrency: String, sourceBaseRate: String)
        }
        let mode: Mode
        let sourceCode: String
        let targetCode: String
        let sourceLabel: String
        let targetLabel: String
        let initialRate: String
        let referenceRate: String
        let foreignUpdateCode: String
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerTheme) private var theme
    @ObservedObject var draft: EntryDraft
    let config: Configuration
    let cachedRate: (String) -> String
    let onUpdateCachedRate: (String, String) -> String?

    private let initialSourceText: String
    @State private var sourceText: String
    @State private var rateText: String
    @State private var targetText: String
    @State private var updatesReferenceRate = true
    @State private var error: String?
    @FocusState private var focus: Int?

    init(
        draft: EntryDraft,
        config: Configuration,
        cachedRate: @escaping (String) -> String,
        onUpdateCachedRate: @escaping (String, String) -> String?
    ) {
        self.draft = draft
        self.config = config
        self.cachedRate = cachedRate
        self.onUpdateCachedRate = onUpdateCachedRate
        let sourceString = QuickRecordCommit.previewMinor(draft).map(Money.inputString) ?? ""
        self.initialSourceText = sourceString
        _sourceText = State(initialValue: sourceString)
        _rateText = State(initialValue: config.initialRate)
        let converted = Money.parseMinorUnits(sourceString).flatMap {
            LedgerCurrency.convert($0, rate: config.initialRate)
        }.map(Money.inputString) ?? ""
        _targetText = State(initialValue: converted)
    }

    private var derivedBaseQuote: (currencyCode: String, rateToCNY: String)? {
        guard let sourceMinor = Money.parseMinorUnits(sourceText), sourceMinor > 0,
              let targetMinor = Money.parseMinorUnits(targetText), targetMinor > 0 else { return nil }
        let sourceBaseRate: String?
        switch config.mode {
        case .transferForeignPair(_, _, let base):
            sourceBaseRate = base
        default:
            sourceBaseRate = nil
        }
        return LedgerCurrency.baseRateToCNY(
            fromCurrency: config.sourceCode,
            toCurrency: config.targetCode,
            sourceMinor: sourceMinor,
            targetMinor: targetMinor,
            sourceBaseRate: sourceBaseRate
        )
    }

    private var previewLine: String {
        let trimmed = rateText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let sourceMinor = Money.parseMinorUnits(sourceText), sourceMinor > 0,
              let converted = LedgerCurrency.convert(sourceMinor, rate: trimmed) else {
            return "1 \(config.sourceCode) = \(trimmed.isEmpty ? "—" : trimmed) \(config.targetCode)"
        }
        return "\(LedgerCurrency.display(sourceMinor, code: config.sourceCode)) × \(trimmed) ≈ \(LedgerCurrency.display(converted, code: config.targetCode))"
    }

    var body: some View {
        NavigationStack {
            LedgerForm {
                Section("填写原币与目标币金额（自动反算汇率）") {
                    HStack {
                        Text("\(config.sourceLabel) (\(config.sourceCode))")
                        TextField("0.00", text: $sourceText)
                            .focused($focus, equals: 0)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .monospacedDigit()
                            .onChange(of: sourceText) {
                                if focus != 2 { recalculateTarget() }
                            }
                    }
                    HStack {
                        Text("\(config.targetLabel) (\(config.targetCode))")
                        TextField("0.00", text: $targetText)
                            .focused($focus, equals: 2)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .monospacedDigit()
                            .onChange(of: targetText) {
                                if focus == 2 { reverseCalculateRate() }
                            }
                    }
                }
                Section("汇率（1 \(config.sourceCode) 折合 \(config.targetCode)）") {
                    HStack {
                        Text("1 \(config.sourceCode) =")
                        TextField("输入汇率", text: $rateText)
                            .focused($focus, equals: 1)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .monospacedDigit()
                            .onChange(of: rateText) {
                                if focus != 2 { recalculateTarget() }
                            }
                        Text(config.targetCode)
                    }
                    Text(previewLine)
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(theme.muted)
                    if let quote = derivedBaseQuote {
                        Text("隐含参考汇率：1 \(quote.currencyCode) ≈ \(quote.rateToCNY) CNY")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(theme.muted)
                    }
                    if !config.referenceRate.isEmpty && rateText != config.referenceRate {
                        Button("恢复参考汇率 (\(config.referenceRate))") {
                            focus = 1
                            rateText = config.referenceRate
                            recalculateTarget()
                        }
                    }
                }
                Section {
                    Toggle("同步更新本账本 \(config.foreignUpdateCode) 参考汇率", isOn: $updatesReferenceRate)
                } footer: {
                    Text("应用后仅影响本次草稿及开启同步后的默认参考汇率，不改变历史已入账流水。")
                }
                if let error {
                    Text(error).font(.footnote).foregroundStyle(theme.expense)
                }
            }
            .environment(\.defaultMinListRowHeight, 48)
            .listSectionSpacing(16)
            .navigationTitle("编辑汇率与金额")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("应用") { apply() }
                }
            }
        }
    }

    private func recalculateTarget() {
        error = nil
        let trimmed = rateText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let sourceMinor = Money.parseMinorUnits(sourceText), sourceMinor > 0,
              let converted = LedgerCurrency.convert(sourceMinor, rate: trimmed) else {
            targetText = ""
            return
        }
        targetText = Money.inputString(converted)
    }

    private func reverseCalculateRate() {
        error = nil
        guard let original = Money.parseMinorUnits(sourceText), original > 0,
              let target = Money.parseMinorUnits(targetText), target > 0 else { return }
        if let exact = LedgerCurrency.exactRate(original: original, converted: target) {
            rateText = exact
        } else {
            error = "当前 10 位汇率精度无法精确换算这组金额。"
        }
    }

    private func apply() {
        let trimmedRate = rateText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let sourceMinor = Money.parseMinorUnits(sourceText), sourceMinor > 0,
              let converted = LedgerCurrency.convert(sourceMinor, rate: trimmedRate), converted > 0 else {
            error = "请输入大于 0 的原币金额与有效汇率。"
            return
        }
        if let targetMinor = Money.parseMinorUnits(targetText), targetMinor != converted {
            guard targetMinor > 0,
                  let exact = LedgerCurrency.exactRate(original: sourceMinor, converted: targetMinor) else {
                error = "目标金额与当前汇率不一致，请重新核对。"
                return
            }
            rateText = exact
            targetText = Money.inputString(targetMinor)
        }
        let finalRate = rateText.trimmingCharacters(in: .whitespacesAndNewlines)
        switch config.mode {
        case .ordinary(let code):
            guard LedgerCurrency.isValidCustomRate(finalRate, for: code) else {
                error = "请输入大于 0 的有效汇率（最多 10 位小数）。"
                return
            }
            draft.exchangeRate = finalRate
        case .transferCNYToForeign, .transferForeignPair:
            guard LedgerCurrency.convert(0, rate: finalRate) == 0 else {
                error = "请输入大于 0 的有效汇率。"
                return
            }
            draft.transferDestinationRate = finalRate
        case .transferSourcePricedInCNY:
            guard LedgerCurrency.convert(0, rate: finalRate) == 0 else {
                error = "请输入大于 0 的有效汇率。"
                return
            }
            draft.transferSourceRate = finalRate
        }
        if sourceText != initialSourceText || draft.pendingAmountOperation != nil {
            if draft.pendingAmountOperation != nil {
                _ = draft.finishAmountCalculation()
            }
            draft.amountText = Money.inputString(sourceMinor)
        }
        if updatesReferenceRate, let quote = derivedBaseQuote {
            if let rateError = onUpdateCachedRate(quote.rateToCNY, quote.currencyCode) {
                error = rateError
                return
            }
        }
        draft.validationMessage = nil
        dismiss()
    }
}

private enum DraftPhotoImporter {
    static func importItems(
        _ items: [PhotosPickerItem],
        existing: [LedgerImageSelection],
        storage: LedgerImageStorage,
        files: DraftImageFiles
    ) async -> (updated: [LedgerImageSelection], error: String?) {
        var selected = existing
        var imported: [URL] = []
        do {
            for item in items.prefix(LedgerImageStorage.maximumAttachmentCount - selected.count) {
                guard let photo = try await item.loadTransferable(type: SelectedPhotoFile.self) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                imported.append(photo.url)
                try Task.checkCancellation()
                _ = try await Task.detached(priority: .utility) { try storage.decoded(photo.url, quality: .low) }.value
                selected.append(.file(photo.url))
            }
            try Task.checkCancellation()
            for url in imported { files.retain(url) }
            return (selected, nil)
        } catch {
            for url in imported { try? FileManager.default.removeItem(at: url) }
            return (existing, "图片未添加：" + error.localizedDescription)
        }
    }
}

private struct LedgerFlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(maxWidth: proposal.width ?? .infinity, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let arrangement = arrange(maxWidth: bounds.width, subviews: subviews)
        for (index, subview) in subviews.enumerated() where index < arrangement.origins.count {
            let origin = arrangement.origins[index]
            let size = subview.sizeThatFits(.unspecified)
            let clampedWidth = bounds.width.isFinite ? min(size.width, bounds.width) : size.width
            subview.place(
                at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y),
                proposal: ProposedViewSize(width: clampedWidth, height: size.height)
            )
        }
    }

    private func arrange(maxWidth: CGFloat, subviews: Subviews) -> (size: CGSize, origins: [CGPoint]) {
        var origins: [CGPoint] = []
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var lineHeight: CGFloat = 0
        var widest: CGFloat = 0

        for subview in subviews {
            let rawSize = subview.sizeThatFits(.unspecified)
            let width = maxWidth.isFinite ? min(rawSize.width, maxWidth) : rawSize.width
            if currentX > 0 && currentX + width > maxWidth {
                currentX = 0
                currentY += lineHeight + lineSpacing
                lineHeight = 0
            }
            origins.append(CGPoint(x: currentX, y: currentY))
            currentX += width + spacing
            lineHeight = max(lineHeight, rawSize.height)
            widest = max(widest, currentX - spacing)
        }
        return (CGSize(width: maxWidth.isFinite ? maxWidth : widest, height: currentY + lineHeight), origins)
    }
}

// PhotoKit supplies a provider-owned temporary URL. Copy it while its access is valid,
// then let the store atomically install or roll back validated attachments with the bill.
private struct SelectedPhotoFile: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            let source = received.file
            let size = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max
            guard size <= 20 * 1024 * 1024 else {
                throw CocoaError(.fileReadTooLarge)
            }
            let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("draft-photo-" + UUID().uuidString)
            try FileManager.default.copyItem(at: source, to: temporary)
            return Self(url: temporary)
        }
    }
}

final class DraftImageFiles: ObservableObject {
    private var owned: Set<URL> = []
    func retain(_ url: URL) { owned.insert(url) }
    func discard(_ url: URL) {
        if owned.remove(url) != nil { try? FileManager.default.removeItem(at: url) }
    }
    func clear() { for url in Array(owned) { discard(url) } }
    deinit { for url in owned { try? FileManager.default.removeItem(at: url) } }
}

private struct RecordOptionsRequest: Identifiable {
    let id = UUID()
    var option: LedgerRecordOption?
}

private extension LedgerRecordOption {
    @MainActor
    func isAvailable(draft: EntryDraft, preferences: LedgerLocalPreferenceSnapshot.RecordValues,
                     isTemplateEditor: Bool, hasImages: Bool) -> Bool {
        let isExpense = draft.kind == .expense
        let isTransfer = draft.kind == .transfer
        let currency = draft.currencyCode ?? "CNY"
        switch self {
        case .account:
            return !isTransfer
        case .tag:
            return true
        case .fee:
            return isTransfer
        case .discount:
            return isTransfer || (isExpense && currency == "CNY" && !draft.isSplitPayment && preferences.expenseDiscountEnabled != false)
        case .reimbursement:
            return isExpense && preferences.reimbursementEnabled != false && (currency == "CNY" || draft.isReimbursable)
        case .image:
            return !isTemplateEditor && (preferences.billImagesEnabled != false || hasImages)
        case .marks:
            return preferences.billMarksEnabled != false && (draft.kind == .income || isExpense && !draft.isReimbursable)
        }
    }
}

private struct RecordOptions: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.ledgerTheme) private var theme
    @ObservedObject var draft: EntryDraft
    let files: DraftImageFiles
    let original: [LedgerImageSelection]
    let bookID: UUID?
    let isTemplateEditor: Bool
    let preferences: LedgerLocalPreferenceSnapshot.RecordValues
    let option: LedgerRecordOption?
    let selectAccount: (UUID?) -> Void
    @State private var loading = false
    @State private var showDate = false
    private var attachments: [LedgerImageSelection] { draft.imageSelection ?? original }
    private var currency: String { draft.currencyCode ?? "CNY" }

    var body: some View {
        NavigationStack {
            LedgerForm {
                if let option {
                    if available(option) { fields(for: option) }
                } else {
                    if !isTemplateEditor {
                        Button { showDate = true } label: {
                            LabeledContent("账单日期", value: LedgerClockDisplay.dated(draft.date, pattern: "yyyy/MM/dd",
                                uses24Hours: preferences.uses24HourTime ?? true,
                                english: locale.language.languageCode?.identifier == "en"))
                        }
                    }
                    ForEach(LedgerRecordOption.allCases.filter { available($0) && $0 != .image }) { item in
                        fields(for: item)
                    }
                    if currency != "CNY" { rateFields }
                    if available(.image) { fields(for: .image) }
                }
            }
            .environment(\.defaultMinListRowHeight, 48)
            .listSectionSpacing(16)
            .navigationTitle(option?.title(locale: locale) ?? (isTemplateEditor ? "模板选项" : "账单选项"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() }.disabled(loading) } }
            .sheet(isPresented: $showDate) { RecordDatePanels(date: $draft.date, preferences: preferences) }
        }
        .interactiveDismissDisabled(loading)
    }

    private func available(_ option: LedgerRecordOption) -> Bool {
        option.isAvailable(draft: draft, preferences: preferences, isTemplateEditor: isTemplateEditor, hasImages: !attachments.isEmpty)
    }

    private func accounts(selected: UUID?) -> [LedgerAccount] {
        ledgerRecordAccountChoices(store: controller.store, bookID: bookID, selectedID: selected,
                                   includesHidden: preferences.allowsHiddenAccounts)
            .filter { !isTemplateEditor || $0.currencyCode == "CNY" }
    }

    @ViewBuilder private func fields(for option: LedgerRecordOption) -> some View {
        switch option {
        case .account:
            Section {
                if !draft.isSplitPayment {
                    AccountChoice(title: "记账账户", accounts: accounts(selected: draft.accountID), selection: .init(
                        get: { draft.accountID }, set: selectAccount
                    ))
                }
                if draft.kind == .expense && currency == "CNY" {
                    NavigationLink {
                        SplitPaymentEditor(
                            draft: draft,
                            bookID: bookID,
                            includesHiddenAccounts: preferences.allowsHiddenAccounts
                        )
                    } label: {
                        LabeledContent("付款方式", value: draft.isSplitPayment ? "组合付款" : "单账户")
                    }
                }
            }
        case .tag:
            if self.option == .tag {
                tagFields
            } else {
                let selected = tags.filter { draft.tagIDs.contains($0.id) }.map(\.name)
                NavigationLink {
                    LedgerForm { tagFields }
                        .environment(\.defaultMinListRowHeight, 48)
                        .listSectionSpacing(16)
                        .navigationTitle("标签")
                } label: {
                    LabeledContent("标签", value: selected.isEmpty ? "未选择" : selected.joined(separator: "、"))
                }
            }
        case .fee:
            adjustmentFields("手续费", text: $draft.feeText, accountTitle: "扣费账户", selected: $draft.feeAccountID)
        case .discount:
            adjustmentFields("优惠金额", text: $draft.discountText, accountTitle: "优惠入账账户", selected: $draft.discountAccountID)
        case .reimbursement:
            Section { Toggle("待报销", isOn: $draft.isReimbursable) }
        case .image:
            LedgerImageFields(attachments: Binding(get: { attachments }, set: { draft.imageSelection = $0 }),
                              loading: $loading, files: files, allowsAdding: preferences.billImagesEnabled != false)
        case .marks:
            Section("账单标记") {
                Toggle("不计入收支", isOn: $draft.excludeFromIncomeExpense)
                if draft.kind != .income { Toggle("不计入预算", isOn: $draft.excludeFromBudget) }
            }
        }
    }

    private func adjustmentFields(_ title: String, text: Binding<String>, accountTitle: String,
                                  selected: Binding<UUID?>) -> some View {
        Section {
            LabeledContent(title) {
                TextField("0.00", text: text).keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing).monospacedDigit().accessibilityLabel(title)
            }
            if (Money.parseMinorUnits(text.wrappedValue) ?? 0) > 0 {
                AccountChoice(title: accountTitle, accounts: accounts(selected: selected.wrappedValue), selection: selected)
            }
        }
    }

    private var rateFields: some View {
        Section("入账汇率") {
            HStack {
                Text("1 " + currency + " =")
                TextField("汇率", text: Binding(get: { draft.exchangeRate ?? "" }, set: { draft.exchangeRate = $0 }))
                    .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                Text("CNY")
            }
        }
    }

    private var tags: [LedgerTag] {
        controller.store.tags.filter {
            $0.isAvailable(in: bookID) && ($0.isArchived != true || draft.tagIDs.contains($0.id))
        }
    }

    private var tagFields: some View {
        Section {
            if tags.isEmpty {
                Text("当前账本暂无可选标签").foregroundStyle(theme.muted)
            } else {
                LedgerFlowLayout(spacing: 8, lineSpacing: 8) {
                    ForEach(tags) { tag in
                        let selected = draft.tagIDs.contains(tag.id)
                        Button {
                            if selected {
                                draft.tagIDs.remove(tag.id)
                            } else {
                                draft.tagIDs.insert(tag.id)
                            }
                        } label: {
                            HStack(spacing: 5) {
                                if selected {
                                    Image(systemName: "checkmark").font(.caption2.bold())
                                }
                                Text(tag.name).lineLimit(1)
                            }
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .foregroundStyle(selected ? theme.accentForeground : theme.text)
                            .background(
                                selected ? theme.accent : theme.soft.opacity(0.65),
                                in: Capsule()
                            )
                            .overlay {
                                Capsule().strokeBorder(selected ? .clear : theme.hairline, lineWidth: 0.7)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }
}

struct LedgerImageFields: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    @Binding var attachments: [LedgerImageSelection]
    @Binding var loading: Bool
    let files: DraftImageFiles
    var allowsAdding = true
    @State private var picked: [PhotosPickerItem] = []
    @State private var error: String?

    var body: some View {
        Section("图片附件（\(attachments.count)/3）") {
            ForEach(attachments) { selection in
                HStack {
                    LedgerPhotoPreview(storage: controller.store.imageStorage, selection: selection).frame(width: 64, height: 64)
                    Spacer()
                    Button("移除", role: .destructive) {
                        attachments = attachments.filter { $0 != selection }
                        if case let .file(url) = selection { files.discard(url) }
                    }
                    .foregroundStyle(loading ? theme.muted : theme.destructive)
                    .disabled(loading)
                }
            }
            if loading { ProgressView("正在读取图片") }
            else if allowsAdding && attachments.count < LedgerImageStorage.maximumAttachmentCount {
                PhotosPicker(selection: $picked, maxSelectionCount: LedgerImageStorage.maximumAttachmentCount - attachments.count,
                             selectionBehavior: .ordered, matching: .images) {
                    Label("选择照片", systemImage: "photo.on.rectangle.angled")
                }
            }
            if let error { Text(error).foregroundStyle(theme.expense) }
        }
        .task(id: picked) {
            guard !picked.isEmpty else { return }
            loading = true
            let result = await DraftPhotoImporter.importItems(
                picked,
                existing: attachments,
                storage: controller.store.imageStorage,
                files: files
            )
            attachments = result.updated
            error = result.error
            loading = false
            picked = []
        }
    }
}
