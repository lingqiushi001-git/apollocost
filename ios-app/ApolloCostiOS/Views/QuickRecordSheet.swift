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

    init(draft: EntryDraft, assetSession: LedgerAssetEntrySession = .init(assetsEnabledAtOpening: nil, isOrdinaryNew: false),
         templateSourceBookID: UUID? = nil, templateEditorName: String? = nil,
         onStandardSave: (() -> Void)? = nil) {
        self.draft = draft
        self.assetSession = assetSession
        self.templateSourceBookID = templateSourceBookID
        self.templateEditorName = templateEditorName
        self.onStandardSave = onStandardSave
    }
}

struct QuickRecordSheet: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @StateObject private var draft: EntryDraft
    @State private var expandedParent: UUID?
    @State private var categoryRequest: CategoryRequest?
    @State private var showOptions = false
    @State private var showAccountOrder = false
    @State private var openingBookID: UUID?
    @State private var notice: String?
    @State private var didCompleteSave = false
    @State private var templateName: String
    @FocusState private var typingNote: Bool
    @FocusState private var typingTemplateName: Bool

    private let assetSession: LedgerAssetEntrySession
    private let templateSourceBookID: UUID?
    private let isTemplateEditor: Bool
    private let onStandardSave: (() -> Void)?

    init(presentation: LedgerRecordPresentation) {
        _draft = StateObject(wrappedValue: presentation.draft)
        _templateName = State(initialValue: presentation.templateEditorName ?? "")
        _openingBookID = State(initialValue: presentation.templateSourceBookID ?? presentation.draft.templateDraftOrigin?.bookID)
        assetSession = presentation.assetSession
        templateSourceBookID = presentation.templateSourceBookID
        isTemplateEditor = presentation.templateEditorName != nil
        onStandardSave = presentation.onStandardSave
    }

    private struct CategoryRequest: Identifiable {
        let id = UUID()
        let parent: UUID?
    }

    private var code: String { draft.currencyCode ?? "CNY" }
    private var store: LedgerStore { controller.store }
    private var recordBookID: UUID? { isTemplateFlow ? openingBookID : store.activeBookID }
    private var isTemplateFlow: Bool { isTemplateEditor || templateSourceBookID != nil }
    private var categories: [LedgerCategory] {
        let available = isTemplateFlow ? recordBookID.map { store.categories(in: $0) } ?? [] : store.ordinaryEntryCategories
        return available.filter { $0.isOrdinaryEntryCategory && $0.kind == draft.kind && !$0.isArchived }
            .sorted { $0.sortOrder < $1.sortOrder }
    }
    private var roots: [LedgerCategory] { categories.filter { $0.parentID == nil } }
    private var isCategorized: Bool { draft.kind == .expense || draft.kind == .income }
    private var attachments: [LedgerImageSelection] {
        draft.imageSelection ?? draft.editedEntrySnapshot?.attachmentPaths.map(LedgerImageSelection.existing) ?? []
    }
    @StateObject private var files = DraftImageFiles()
    @ScaledMetric(relativeTo: .body) private var keyHeight = 43

    var body: some View {
        VStack(spacing: 0) {
            topBar.padding(.horizontal, 14).padding(.vertical, 6)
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
                    else { Text(draft.category).font(.headline).padding() }
                }.padding(.horizontal, 14).padding(.vertical, 6)
            }
            .scrollDismissesKeyboard(.interactively)
            if isCategorized { subcategoryStrip.padding(.horizontal, 14) }
            amountPanel.padding(.horizontal, 14).padding(.top, 5)
            VStack(spacing: 6) {
                if store.selectableAccounts(in: recordBookID).isEmpty {
                    Text("可在「资产」页为当前账本添加账户。").font(.footnote).foregroundStyle(theme.muted)
                }
                if isTemplateFlow && !controller.canWrite(bookID: recordBookID) {
                    Text("账本已切换或只读，请切回模板所属账本。")
                        .font(.footnote).foregroundStyle(theme.expense)
                } else if let message = draft.validationMessage ?? notice {
                    Text(message).font(.footnote).foregroundStyle(draft.validationMessage == nil ? theme.accentText : theme.expense)
                        .frame(maxWidth: .infinity, alignment: .leading).accessibilityIdentifier("record.feedback")
                }
                metadataRow
                if !typingNote && !typingTemplateName { keypad }
            }.padding(.horizontal, 12).padding(.top, 7).padding(.bottom, 4).background(theme.background)
        }
        .foregroundStyle(theme.text).background(theme.background)
        .tint(theme.accentText)
        .onAppear {
            if openingBookID == nil { openingBookID = store.activeBookID }
            if isCategorized, let existing = categories.first(where: { $0.id == draft.selectedCategoryID }) {
                expandedParent = existing.parentID ?? existing.id
            } else if isCategorized, draft.editingEntryID == nil { selectFirstCategory() }
        }
        .sheet(item: $categoryRequest) { request in
            CategoryManagerSheet(kind: draft.kind, parentID: request.parent) { category in
                if category.kind != draft.kind { changeKind(category.kind) }
                draft.selectCategory(category)
                expandedParent = category.parentID ?? category.id
            }
        }
        .sheet(isPresented: $showOptions) {
            RecordOptions(draft: draft, files: files, original: attachments, bookID: recordBookID,
                          isTemplateEditor: isTemplateEditor, showsTemplateFields: isTemplateFlow)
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
            }.disabled(draft.isSplitPayment || isTemplateEditor).accessibilityLabel("记账币种 " + code)
        }
    }

    private var categoryGrid: some View {
        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 5), spacing: 6) {
                ForEach(roots) { category in
                    let selected = expandedParent == category.id || draft.selectedCategoryID == category.id
                    let hasChildren = categories.contains { $0.parentID == category.id }
                    Button {
                        expandedParent = category.id
                        draft.selectCategory(category)
                        draft.validationMessage = nil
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
        if let expandedParent {
            ScrollView(.horizontal) {
                HStack {
                    ForEach(categories.filter { $0.parentID == expandedParent }) { category in
                        let selected = draft.selectedCategoryID == category.id
                        Button(category.name) { draft.selectCategory(category) }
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

    private var amountPanel: some View {
        let amount = QuickRecordCommit.previewMinor(draft)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(LedgerCurrency.symbol(code)).font(.headline).foregroundStyle(theme.muted)
                Text(draft.replicaAmountDisplay.isEmpty ? "0.00" : draft.replicaAmountDisplay)
                    .font(.ledgerHero(34)).lineLimit(1).minimumScaleFactor(0.5).accessibilityIdentifier("record.amount")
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
        }.ledgerCard()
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
        return (Decimal(converted) / 100).formatted(.number.precision(.fractionLength(2)))
    }

    private var transferFields: some View {
        VStack(spacing: 12) {
            HStack { Text("转出账户"); Spacer(); accountMenu(selection: draft.fromAccountID, external: true, set: selectSource) }
            Divider()
            HStack { Text("转入账户"); Spacer(); accountMenu(selection: draft.toAccountID, external: true) { draft.toAccountID = $0 } }
            Divider()
            Button { showOptions = true } label: {
                HStack { Text("手续费与优惠"); Spacer(); Image(systemName: "chevron.right").font(.caption) }
            }.buttonStyle(.plain).foregroundStyle(theme.accentText)
        }.font(.subheadline).ledgerCard()
    }

    private func accountMenu(selection: UUID?, external: Bool, set: @escaping (UUID?) -> Void) -> some View {
        Menu {
            if external { Button("外部账户") { if selection != nil { set(nil) } } }
            ForEach(store.recordAccounts(in: recordBookID, selectedID: selection).filter { !isTemplateEditor || $0.currencyCode == "CNY" }) { account in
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
            if draft.isSplitPayment {
                Button("组合付款 · \(draft.splitLines.count) 户") { showOptions = true }
                    .font(.caption.bold()).padding(.horizontal, 8).frame(minHeight: 40).background(theme.soft, in: Capsule())
            } else if draft.kind != .transfer {
                accountMenu(selection: draft.accountID, external: false) { id in
                    store.selectRecordAccount(id, draft: draft)
                    fillMissingRate()
                }.padding(.horizontal, 9).frame(minHeight: 40).background(theme.card, in: Capsule())
            }
            TextField("添加备注", text: $draft.note).font(.subheadline).focused($typingNote)
                .submitLabel(.done).onSubmit { typingNote = false }
                .padding(.horizontal, 10).frame(height: 40).background(theme.card, in: Capsule())
            if typingNote {
                Button("收起") { typingNote = false }.font(.caption.bold())
            } else {
                Button { showOptions = true } label: {
                    Image(systemName: "slider.horizontal.3").frame(width: 40, height: 40).background(theme.soft, in: Circle())
                }.accessibilityLabel("付款方式、费用、日期与附件")
            }
        }
    }

    private var keypad: some View {
        let complete = isTemplateFlow ? "保存" : "完成"
        let again = templateSourceBookID != nil ? "保存再记" : "再记"
        let keys = ["7","8","9","⌫", "4","5","6","+", "1","2","3","−", ".","0",again,complete]
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 5) {
            ForEach(keys, id: \.self) { key in
                Button { press(key) } label: {
                    Group {
                        if key == "⌫" { Image(systemName: "delete.left") }
                        else { Text(key) }
                    }
                    .font(key == again && templateSourceBookID != nil ? .subheadline.bold() :
                          key == complete || key == again ? .headline : .ledgerHero(22))
                    .lineLimit(1).minimumScaleFactor(0.75)
                    .frame(maxWidth: .infinity, minHeight: keyHeight)
                    .foregroundStyle(key == complete ? theme.accentForeground : theme.text)
                    .background(key == complete ? theme.accent : theme.card, in: RoundedRectangle(cornerRadius: 11))
                }.buttonStyle(.plain).accessibilityLabel(key == "⌫" ? "退格" : key)
                    .disabled(key == again && draft.editingEntryID != nil)
                    .opacity(key == again && isTemplateEditor ? 0 : 1)
                    .disabled((key == again && isTemplateEditor) ||
                              (isTemplateFlow && (key == again || key == complete) && !controller.canWrite(bookID: recordBookID)))
                    .accessibilityHidden(key == again && isTemplateEditor)
            }
        }
    }
    private func press(_ key: String) {
        notice = nil
        switch key {
        case "完成", "保存": save(again: false)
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
    private func selectFirstCategory() {
        if let category = roots.first(where: { $0.name == draft.category }) ?? roots.first {
            draft.selectCategory(category)
            expandedParent = category.id
        }
    }
    private func changeKind(_ kind: EntryKind) {
        guard assetSession.permitsKindChange(currentIsTransfer: draft.kind == .transfer, requestsTransfer: kind == .transfer) else { return }
        draft.changeRecordKind(to: kind)
        expandedParent = nil
        if isCategorized { selectFirstCategory() }
        else if kind == .transfer {
            draft.category = kind.defaultCategory
            selectSource(draft.fromAccountID)
        }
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
    private func save(again: Bool) {
        guard !didCompleteSave else { return }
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
        let error = QuickRecordCommit.save(draft, in: store, again: again)
        draft.validationMessage = error
        guard error == nil else { return }
        files.clear()
        if again {
            if let templateSourceBookID { draft.targetBookID = templateSourceBookID }
            expandedParent = nil
            if isCategorized { selectFirstCategory() }
            notice = "已保存，可继续记账。"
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

private struct RecordOptions: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var draft: EntryDraft
    let files: DraftImageFiles
    let original: [LedgerImageSelection]
    let bookID: UUID?
    let isTemplateEditor: Bool
    let showsTemplateFields: Bool
    @State private var loading = false
    private var attachments: [LedgerImageSelection] { draft.imageSelection ?? original }
    private var accounts: [LedgerAccount] {
        controller.store.recordAccounts(in: bookID).filter { !isTemplateEditor || $0.currencyCode == "CNY" }
    }

    var body: some View {
        NavigationStack {
            LedgerForm {
                if !isTemplateEditor { DatePicker("账单日期", selection: $draft.date) }
                if draft.kind == .transfer {
                    TransferAdjustmentFields(draft: draft, accounts: accounts)
                } else if draft.kind == .expense {
                    Section {
                        if (draft.currencyCode ?? "CNY") == "CNY" {
                            NavigationLink {
                                SplitPaymentEditor(draft: draft)
                            } label: {
                                LabeledContent("付款方式", value: draft.isSplitPayment ? "组合付款" : "单账户")
                            }
                        }
                        let account = controller.store.accounts.first { $0.id == draft.accountID }
                        if (account?.currencyCode ?? "CNY") == "CNY" || draft.isReimbursable {
                            Toggle("待报销", isOn: $draft.isReimbursable)
                        }
                        if showsTemplateFields && !draft.isSplitPayment && (draft.currencyCode ?? "CNY") == "CNY" {
                            TextField("优惠金额", text: $draft.discountText).keyboardType(.decimalPad)
                            if (Money.parseMinorUnits(draft.discountText) ?? 0) > 0 {
                                AccountChoice(title: "优惠入账账户", accounts: accounts, selection: $draft.discountAccountID)
                            }
                        }
                    }
                }
                if let code = draft.currencyCode, code != "CNY" {
                    Section("入账汇率") {
                        HStack {
                            Text("1 " + code + " =")
                            TextField("汇率", text: Binding(get: { draft.exchangeRate ?? "" }, set: { draft.exchangeRate = $0 }))
                                .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                            Text("CNY")
                        }
                    }
                }
                if showsTemplateFields { templateFields }
                if !isTemplateEditor {
                    LedgerImageFields(attachments: Binding(get: { attachments }, set: { draft.imageSelection = $0 }),
                                      loading: $loading, files: files)
                }
            }.navigationTitle(isTemplateEditor ? "模板选项" : "账单选项").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() }.disabled(loading) } }
        }
        .interactiveDismissDisabled(loading)
    }

    private var templateFields: some View {
        let tags = controller.store.tags.filter {
            $0.isAvailable(in: bookID) && ($0.isArchived != true || draft.tagIDs.contains($0.id))
        }
        return Section("记账属性") {
            Toggle("不计入收支", isOn: $draft.excludeFromIncomeExpense)
            if draft.kind != .income { Toggle("不计入预算", isOn: $draft.excludeFromBudget) }
            NavigationLink {
                LedgerForm {
                    if tags.isEmpty { Text("当前账本暂无可选标签") }
                    ForEach(tags) { tag in
                        Toggle(tag.name, isOn: Binding(
                            get: { draft.tagIDs.contains(tag.id) },
                            set: { if $0 { draft.tagIDs.insert(tag.id) } else { draft.tagIDs.remove(tag.id) } }
                        ))
                    }
                }.navigationTitle("标签")
            } label: {
                LabeledContent("标签", value: tags.filter { draft.tagIDs.contains($0.id) }.map(\.name).joined(separator: "、"))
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
            else if attachments.count < LedgerImageStorage.maximumAttachmentCount {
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
