import ApolloCostCore
import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct LedgerRecordPresentation: Identifiable {
    let id = UUID()
    let draft: EntryDraft
    let assetSession: LedgerAssetEntrySession

    init(draft: EntryDraft, assetSession: LedgerAssetEntrySession = .init(assetsEnabledAtOpening: nil, isOrdinaryNew: false)) {
        self.draft = draft
        self.assetSession = assetSession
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
    @FocusState private var typingNote: Bool

    private let assetSession: LedgerAssetEntrySession

    init(presentation: LedgerRecordPresentation) {
        _draft = StateObject(wrappedValue: presentation.draft)
        assetSession = presentation.assetSession
    }

    private struct CategoryRequest: Identifiable {
        let id = UUID()
        let parent: UUID?
    }

    private var code: String { draft.currencyCode ?? "CNY" }
    private var store: LedgerStore { controller.store }
    private var categories: [LedgerCategory] {
        store.ordinaryEntryCategories.filter { $0.kind == draft.kind && !$0.isArchived }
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
                if store.selectableAccounts(in: store.activeBookID).isEmpty {
                    Text("可在「资产」页为当前账本添加账户。").font(.footnote).foregroundStyle(theme.muted)
                }
                if let message = draft.validationMessage ?? notice {
                    Text(message).font(.footnote).foregroundStyle(draft.validationMessage == nil ? theme.accentText : theme.expense)
                        .frame(maxWidth: .infinity, alignment: .leading).accessibilityIdentifier("record.feedback")
                }
                metadataRow
                if !typingNote { keypad }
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
            RecordOptions(draft: draft, files: files, original: attachments)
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
            }.disabled(draft.isSplitPayment).accessibilityLabel("记账币种 " + code)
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
            ForEach(store.recordAccounts(in: store.activeBookID, selectedID: selection)) { account in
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
        let keys = ["7","8","9","⌫", "4","5","6","+", "1","2","3","−", ".","0","再记","完成"]
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 5) {
            ForEach(keys, id: \.self) { key in
                Button { press(key) } label: {
                    Group {
                        if key == "⌫" { Image(systemName: "delete.left") }
                        else { Text(key) }
                    }
                    .font(key == "完成" || key == "再记" ? .headline : .ledgerHero(22))
                    .frame(maxWidth: .infinity, minHeight: keyHeight)
                    .foregroundStyle(key == "完成" ? theme.accentForeground : theme.text)
                    .background(key == "完成" ? theme.accent : theme.card, in: RoundedRectangle(cornerRadius: 11))
                }.buttonStyle(.plain).accessibilityLabel(key == "⌫" ? "退格" : key)
                    .disabled(key == "再记" && draft.editingEntryID != nil)
            }
        }
    }
    private func press(_ key: String) {
        notice = nil
        switch key {
        case "完成", "再记": save(again: key == "再记")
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
        guard controller.canWrite(bookID: openingBookID) else { draft.validationMessage = "账本已切换或只读，请重新打开记账。"; return }
        let error = QuickRecordCommit.save(draft, in: store, again: again)
        draft.validationMessage = error
        guard error == nil else { return }
        files.clear()
        if again {
            expandedParent = nil
            if isCategorized { selectFirstCategory() }
            notice = "已保存，可继续记账。"
        } else { dismiss() }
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
    @State private var loading = false
    private var attachments: [LedgerImageSelection] { draft.imageSelection ?? original }

    var body: some View {
        NavigationStack {
            LedgerForm {
                DatePicker("账单日期", selection: $draft.date)
                if draft.kind == .transfer {
                    TransferAdjustmentFields(draft: draft, accounts: controller.store.recordAccounts(in: controller.store.activeBookID))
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
                LedgerImageFields(attachments: Binding(get: { attachments }, set: { draft.imageSelection = $0 }),
                                  loading: $loading, files: files)
            }.navigationTitle("账单选项").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() }.disabled(loading) } }
        }
        .interactiveDismissDisabled(loading)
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
