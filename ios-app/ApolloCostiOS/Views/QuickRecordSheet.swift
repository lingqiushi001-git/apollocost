import ApolloCostCore
import SwiftUI
import PhotosUI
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
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AssetPreferences.enabledKey) private var legacyAssetsEnabled = true
    @StateObject private var draft: EntryDraft
    @State private var expandedParent: UUID?
    @State private var categoryRequest: CategoryRequest?
    @State private var optionsRequest: RecordOptionsRequest?
    @State private var showDate = false
    @State private var categoryChoice: CategoryRequest?
    @State private var queuedCategoryParent: UUID?
    @State private var openingPreferences: LedgerLocalPreferenceSnapshot.RecordValues?
    @State private var showAccountOrder = false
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
    private var assetsEnabled: Bool { preferences.assetsEnabled ?? legacyAssetsEnabled }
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
                Text("外链记账草稿 · 请核对并确认保存")
                    .font(.footnote).foregroundStyle(theme.accentText)
                    .padding(.horizontal, 14)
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
            }
            .scrollDismissesKeyboard(.interactively)
            if isCategorized && preferences.inlineCategories { subcategoryStrip.padding(.horizontal, 14) }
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
            Button { dismiss() } label: { Image(systemName: "xmark").frame(width: 40, height: 40).background(theme.card, in: Circle()) }
                .buttonStyle(.plain).accessibilityLabel("关闭记账")
            if [.expense, .income, .transfer].contains(draft.kind) {
                Picker("收支类型", selection: Binding(get: { draft.kind }, set: changeKind)) {
                    Text(EntryKind.expense.title).tag(EntryKind.expense)
                    Text(EntryKind.income.title).tag(EntryKind.income)
                    if assetSession.showsTransferChoice(currentIsTransfer: draft.kind == .transfer) {
                        Text(EntryKind.transfer.title).tag(EntryKind.transfer)
                    }
                }.pickerStyle(.segmented)
            } else { Text(draft.kind.title).font(.headline).frame(maxWidth: .infinity) }
            Menu {
                ForEach(LedgerCurrency.codes, id: \.self) { value in
                    Button { selectCurrency(value) } label: {
                        if value == code { Label(value, systemImage: "checkmark") } else { Text(value) }
                    }
                }
            } label: {
                HStack(spacing: 3) { Text(code).font(.caption.bold()); Image(systemName: "chevron.down").font(.caption2) }
                    .padding(.horizontal, 10).frame(minHeight: 40).background(theme.soft, in: Capsule())
            }.disabled(draft.isSplitPayment || isTemplateEditor || isExternalConfirmation).accessibilityLabel("记账币种 " + code)
        }
    }

    private var categoryGrid: some View {
        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 5), spacing: 6) {
                ForEach(roots) { category in
                    let selected = expandedParent == category.id || draft.selectedCategoryID == category.id
                    let hasChildren = !children(of: category.id).isEmpty
                    Button {
                        if !preferences.inlineCategories && hasChildren {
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
                                    .foregroundStyle(selected ? theme.accentText : ledgerSwatch(category.colorHex))
                                    .background(selected ? theme.soft : ledgerSwatch(category.colorHex).opacity(0.11), in: RoundedRectangle(cornerRadius: 11))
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
        if let expandedParent, let parent = roots.first(where: { $0.id == expandedParent }) {
            ScrollView(.horizontal) {
                HStack {
                    ForEach(categoryChoices(parent: parent)) { category in
                        let selected = draft.selectedCategoryID == category.id
                        Button(category.name) { selectCategory(category) }
                            .padding(.horizontal, 10).frame(minHeight: 34)
                            .foregroundStyle(selected ? theme.accentForeground : theme.text)
                            .background(selected ? theme.accent : theme.card, in: Capsule())
                            .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                    Button { categoryRequest = .init(parent: expandedParent) } label: { Label("加二级", systemImage: "plus") }
                        .padding(.horizontal, 8).frame(minHeight: 34).foregroundStyle(theme.accentText)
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
            LedgerCategoryGlyph(category: category).foregroundStyle(ledgerSwatch(category.colorHex))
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
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(LedgerCurrency.symbol(code)).ledgerHero(24, currency: true).foregroundStyle(theme.muted)
                Text(draft.replicaAmountDisplay.isEmpty ? "0.00" : draft.replicaAmountDisplay)
                    .ledgerHero(34).lineLimit(1).minimumScaleFactor(0.5).accessibilityIdentifier("record.amount")
                Spacer()
                HStack(spacing: 4) {
                    ForEach([AmountOperation.multiply, .divide], id: \.rawValue) { op in
                        Button(op.rawValue) { operation(op) }.frame(width: 36, height: 36).background(theme.soft, in: Circle())
                    }
                    if draft.pendingAmountOperation != nil {
                        Button("=") { draft.validationMessage = draft.finishAmountCalculation() }.frame(width: 36, height: 36).background(theme.soft, in: Circle())
                    }
                }.font(.headline).buttonStyle(.plain).foregroundStyle(theme.accentText)
            }
            if LedgerCurrency.codes.contains(where: { $0 != "CNY" && controller.rate($0).isEmpty }) {
                Text("未设置的参考汇率可在「我的」中补充。").font(.caption2).foregroundStyle(theme.muted)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { conversions(amount: amount) }
                VStack(alignment: .leading, spacing: 3) { conversions(amount: amount) }
            }
        }.ledgerCard().environment(\.ledgerNumberFonts, numberFonts)
    }

    @ViewBuilder private func conversions(amount: Int64?) -> some View {
        ForEach(LedgerCurrency.codes.filter { $0 != code }, id: \.self) { target in
            Text(target + " " + conversion(target, amount: amount))
                .font(.caption2).monospacedDigit().foregroundStyle(theme.muted)
        }
    }
    private func conversion(_ target: String, amount: Int64?) -> String {
        let origin = code == "CNY" ? "1" : draft.exchangeRate ?? controller.rate(code)
        let rate = target == "CNY" ? origin : LedgerCurrency.crossRate(sourceBaseRate: origin, destinationBaseRate: controller.rate(target))
        guard let amount, let rate,
              let converted = LedgerCurrency.convert(amount, rate: rate) else { return "—" }
        return preferences.moneyDisplay.currency(converted, code: target)
    }

    private var transferFields: some View {
        VStack(spacing: 12) {
            HStack { Text("转出账户"); Spacer(); accountMenu(selection: draft.fromAccountID, external: true, excluding: draft.toAccountID, set: selectSource) }
            Divider()
            HStack { Text("转入账户"); Spacer(); accountMenu(selection: draft.toAccountID, external: true, excluding: draft.fromAccountID) { draft.toAccountID = $0 } }
            if draft.hasSameTransferAccount { Text("转出与转入账户须不同。").foregroundStyle(.red) }
        }.font(.subheadline).ledgerCard()
    }

    private func accountMenu(selection: UUID?, external: Bool, excluding: UUID? = nil, set: @escaping (UUID?) -> Void) -> some View {
        Menu {
            Button(external ? "外部账户" : "不选账户") { if selection != nil { set(nil) } }
            ForEach(ledgerRecordAccountChoices(store: store, bookID: recordBookID, selectedID: selection,
                                              includesHidden: preferences.allowsHiddenAccounts)
                .filter { $0.id != excluding && (!isTemplateEditor || $0.currencyCode == "CNY") }) { account in
                Button(account.name + " · " + account.currencyCode) {
                    if selection != account.id { set(account.id) }
                }
            }
            Divider()
            Button("调整记账账户顺序", systemImage: "arrow.up.arrow.down") { showAccountOrder = true }
                .disabled(!controller.canWrite(bookID: openingBookID))
        } label: {
            Label(selection.map { store.accountName($0) } ?? (external ? "外部账户" : "选择账户"), systemImage: "wallet.bifold")
                .font(.caption.bold()).lineLimit(1)
        }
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
                        if option == .account && !draft.isSplitPayment {
                            accountMenu(selection: draft.accountID, external: false, set: selectAccountManually)
                                .padding(.horizontal, 9)
                                .frame(minHeight: 44)
                                .background(theme.card, in: Capsule())
                        } else {
                            Button { optionsRequest = .init(option: option) } label: {
                                let title = option == .account ? "组合付款 · \(draft.splitLines.count) 户" : option.title(locale: locale)
                                if compact && [.discount, .image, .tag, .marks].contains(option) {
                                    optionGlyph(option)
                                        .frame(minWidth: 44, minHeight: 44)
                                        .background(optionSelected(option) ? theme.soft : theme.card, in: Circle())
                                        .accessibilityLabel(title)
                                } else {
                                    Label { Text(title) } icon: { optionGlyph(option) }
                                        .padding(.horizontal, 9).frame(minHeight: 44)
                                        .background(optionSelected(option) ? theme.soft : theme.card, in: Capsule())
                                }
                            }
                            .accessibilityAddTraits(optionSelected(option) ? .isSelected : [])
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

    @ViewBuilder private func optionGlyph(_ option: LedgerRecordOption) -> some View {
        if option == .fee || option == .discount {
            LedgerSystemIconBadge(title: option.rawValue, size: 19)
        } else {
            Image(systemName: option.symbol)
        }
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
        let again = templateSourceBookID != nil ? "保存再记" : "再记"
        let keys = ["7","8","9","⌫", "4","5","6","+", "1","2","3","−", ".","0",again,complete]
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 5) {
            ForEach(keys, id: \.self) { key in
                Button { press(key) } label: {
                    Group {
                        if key == "⌫" {
                            Image(systemName: "delete.left").font(.title3)
                        } else if key == complete || key == again {
                            Text(key).font(key == again && templateSourceBookID != nil ? .subheadline.bold() : .headline)
                        } else {
                            Text(key).ledgerHero(22)
                        }
                    }
                    .lineLimit(1).minimumScaleFactor(0.75)
                    .frame(maxWidth: .infinity, minHeight: keyHeight)
                    .foregroundStyle(key == complete ? theme.accentForeground : theme.text)
                    .background(key == complete ? theme.accent : theme.card, in: RoundedRectangle(cornerRadius: 11))
                }.buttonStyle(.plain).accessibilityLabel(key == "⌫" ? "退格" : key)
                    .disabled(key == again && draft.editingEntryID != nil)
                    .opacity(key == again && (isTemplateEditor || isExternalConfirmation) ? 0 : 1)
                    .disabled((draft.hasSameTransferAccount && (key == again || key == complete)) ||
                              (key == again && (isTemplateEditor || isExternalConfirmation)) ||
                              (isTemplateFlow && (key == again || key == complete) && !controller.canWrite(bookID: recordBookID)))
                    .accessibilityHidden(key == again && (isTemplateEditor || isExternalConfirmation))
            }
        }.environment(\.ledgerNumberFonts, LedgerNumberFontOptions(selectedID: store.recordPreferencesSnapshot.recordNumberFontID))
    }
    private func press(_ key: String) {
        notice = nil
        switch key {
        case "完成", "保存", "确认保存": save(again: false)
        case "再记", "保存再记": save(again: true)
        case "⌫": draft.replicaDeleteAmountKey()
        case "+": operation(.add)
        case "−": operation(.subtract)
        default: draft.appendAmountKey(key)
        }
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

    private func changeKind(_ kind: EntryKind) {
        guard kind != draft.kind else { return }
        guard assetSession.permitsKindChange(currentIsTransfer: draft.kind == .transfer, requestsTransfer: kind == .transfer) else { return }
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
        store.selectTransferSourceAccount(id, draft: draft)
        fillMissingRate()
    }
    private func selectCurrency(_ value: String) {
        QuickRecordCommit.selectCurrency(value, for: draft, rate: controller.rate)
    }
    private func fillMissingRate() {
        if code != "CNY", draft.exchangeRate?.isEmpty != false { draft.exchangeRate = controller.rate(code) }
    }
    private func save(again: Bool, confirmedAccount: Bool = false, confirming preview: LedgerStore.ExpenseEditPreview? = nil) {
        guard !didCompleteSave, !isExternalConfirmation || !again else { return }
        guard controller.canWrite(bookID: openingBookID) else { draft.validationMessage = "账本已切换或只读，请重新打开记账。"; return }
        if isTemplateEditor {
            if draft.pendingAmountOperation != nil, let error = draft.finishAmountCalculation() {
                draft.validationMessage = error
                return
            }
            if draft.amountText.isEmpty { draft.amountText = "0" }
            if draft.feeText.isEmpty { draft.feeText = "0" }
            if draft.discountText.isEmpty { draft.discountText = "0" }
            draft.validationMessage = store.saveRecordTemplate(draft: draft, name: templateName,
                editingID: draft.templateDraftOrigin?.originalTemplate?.id)
            if draft.validationMessage == nil {
                didCompleteSave = true
                dismiss()
            }
            return
        }
        if let templateSourceBookID, draft.targetBookID != templateSourceBookID {
            draft.validationMessage = "模板草稿须保存在模板所属账本。"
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
        draft.validationMessage = error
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
                        SplitPaymentEditor(draft: draft)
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
                    LedgerForm { tagFields }.navigationTitle("标签")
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
            if tags.isEmpty { Text("当前账本暂无可选标签") }
            ForEach(tags) { tag in
                Toggle(tag.name, isOn: Binding(
                    get: { draft.tagIDs.contains(tag.id) },
                    set: { if $0 { draft.tagIDs.insert(tag.id) } else { draft.tagIDs.remove(tag.id) } }
                ))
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
                    }.disabled(loading)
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
            error = nil
            var selected = attachments
            var imported: [URL] = []
            do {
                for item in picked.prefix(LedgerImageStorage.maximumAttachmentCount - selected.count) {
                    guard let photo = try await item.loadTransferable(type: SelectedPhotoFile.self) else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                    imported.append(photo.url)
                    try Task.checkCancellation()
                    let storage = controller.store.imageStorage
                    _ = try await Task.detached(priority: .utility) { try storage.decoded(photo.url, quality: .low) }.value
                    selected.append(.file(photo.url))
                }
                try Task.checkCancellation()
                for url in imported { files.retain(url) }
                attachments = selected
            } catch {
                for url in imported { try? FileManager.default.removeItem(at: url) }
                self.error = "图片未添加：" + error.localizedDescription
            }
            loading = false
            picked = []
        }
    }
}
