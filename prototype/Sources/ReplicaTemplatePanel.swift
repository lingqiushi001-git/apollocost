import SwiftUI

@MainActor private final class ReplicaTemplatePanelState: ObservableObject {
    enum Route: Identifiable {
        case edit(EntryDraft, editingID: UUID?)
        case apply(LedgerTemplateApplicationSnapshot<EntryDraft>)
        var id: String {
            switch self {
            case .edit(_, let id): return "template-edit-\(id?.uuidString ?? "new")"
            case .apply(let application): return "template-apply-\(application.id.uuidString)"
            }
        }
    }

    @Published var route: Route?
    @Published var collapsedKinds: Set<String> = []
    @Published var deleteCandidate: LedgerRecordTemplate?
    @Published var error: String?
    @Published var applicationCompletion = LedgerTemplateModalCompletion()
    var resolvedInitialApplication = false
}

struct ReplicaTemplatePanel: View {
    @ObservedObject var store: LedgerStore
    var management = false
    var appliesSelectionInline = false
    var initialApplicationID: UUID? = nil
    var initialEntryDate: Date? = nil
    var initialSourceBookID: UUID? = nil
    let close: () -> Void
    var select: (UUID) -> Void = { _ in }
    var returnHome: () -> Void = {}

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @StateObject private var state = ReplicaTemplatePanelState()
    @StateObject private var recordPreferences = RecordPreferences()

    private let kinds: [EntryKind] = [.expense, .income, .transfer]
    private let metadataHeight: CGFloat = 12.5
    private let metadataSpacing: CGFloat = 3.67
    private var background: Color { colorScheme == .dark ? Color(white: 0.067) : Color(white: 0.957) }
    private var cardBackground: Color { colorScheme == .dark ? Color(white: 0.11) : Color(nsColor: .textBackgroundColor) }

    var body: some View {
        VStack(spacing: 0) {
            header
            if store.currentBookTemplates.isEmpty {
                GeometryReader { geometry in
                    ZStack(alignment: .top) {
                        Text("暂无数据")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.tertiary)
                            .position(x: geometry.size.width / 2, y: geometry.size.height / 2 - 47)
                        errorMessage
                    }
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        errorMessage
                        ForEach(kinds) { kind in
                            let templates = store.currentBookTemplates.filter { $0.entry.kind == kind }
                            if !templates.isEmpty {
                                section(kind, templates: templates)
                            }
                        }
                    }
                    .padding(.leading, 16)
                    .padding(.trailing, 15)
                    .padding(.top, 9)
                    .padding(.bottom, 14)
                }
            }
        }
        .frame(width: 616, height: 616)
        .background(background)
        .sheet(item: $state.route, onDismiss: {
            // The child has finished dismissing before its parent is allowed to close.
            if state.applicationCompletion.applicationDidDismiss() {
                close()
                returnHome()
            }
        }) { route in
            switch route {
            case .edit(let draft, let id):
                EntryEditorView(store: store, entryID: nil, defaultAccountID: nil, isTemplateEditor: true,
                    templateEditingID: id, initialDraft: draft)
                    .frame(width: 616, height: 616)
            case .apply(let application):
                EntryEditorView(store: store, entryID: nil, defaultAccountID: nil, templateID: application.templateID,
                    initialDraft: application.draft, templateSourceBookID: application.sourceBookID,
                    onTemplateRecordSaved: { destination in
                        guard case .apply(let currentApplication)? = state.route,
                              LedgerTemplateUIPolicy.acceptsApplicationCompletion(applicationID: application.id,
                                  currentApplicationID: currentApplication.id) else { return }
                        state.applicationCompletion.didCompleteSave(destination: destination)
                    })
                    .frame(width: 616, height: 616)
            }
        }
        .confirmationDialog("删除此模板？", isPresented: Binding(
            get: { state.deleteCandidate != nil },
            set: { if !$0 { state.deleteCandidate = nil } }
        ), titleVisibility: .visible) {
            Button("删除模板", role: .destructive) { deleteCandidate() }
            Button("取消", role: .cancel) { state.deleteCandidate = nil }
        } message: {
            Text("删除后无法恢复。")
        }
        .onExitCommand(perform: close)
        .onAppear {
            guard !state.resolvedInitialApplication else { return }
            state.resolvedInitialApplication = true
            if let id = initialApplicationID {
                guard LedgerTemplateUIPolicy.initialSourceIsCurrent(sourceBookID: initialSourceBookID,
                    activeBookID: store.activeBookID) else {
                    state.error = "模板来源账本已变化，请返回原账本后重新选择模板。"
                    return
                }
                applyTemplate(id)
            }
        }
    }

    private var header: some View {
        HStack {
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 18, weight: .regular))
                    .frame(width: 34, height: 34)
                    .background(Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.025), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭选择模板")
            Spacer()
            Text("选择模板")
                .font(.system(size: 13, weight: .semibold))
            Spacer()
            Button { openEditor() } label: {
                Image(systemName: "plus")
                    .font(.system(size: 16, weight: .medium))
                    .frame(width: 34, height: 34)
                    .background(Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.025), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("添加模板")
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 8)
        .frame(height: 50)
    }

    @ViewBuilder private var errorMessage: some View {
        if let error = state.error ?? store.templateMessage {
            Text(error).font(.system(size: 11)).foregroundStyle(.red)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.top, 5)
        }
    }

    private func section(_ kind: EntryKind, templates: [LedgerRecordTemplate]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { toggle(kind) } label: {
                HStack(spacing: 5) {
                    Text(kind.title + "模板")
                        .font(.system(size: 13, weight: .semibold))
                        .offset(y: -1)
                    Spacer()
                    Image(systemName: state.collapsedKinds.contains(kind.rawValue) ? "chevron.right" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(Color.primary.opacity(0.88))
                .frame(maxWidth: .infinity, minHeight: 23, maxHeight: 23, alignment: .leading)
                .contentShape(Rectangle())
                .offset(x: -1)
            }
            .buttonStyle(.plain)
            .accessibilityLabel((state.collapsedKinds.contains(kind.rawValue) ? "展开" : "折叠") + kind.title + "模板")

            if !state.collapsedKinds.contains(kind.rawValue) {
                ForEach(templates) { template in
                    templateCard(template)
                }
            }
        }
    }

    private func templateCard(_ template: LedgerRecordTemplate) -> some View {
        let compactMetadata = (template.entry.kind == .income || template.entry.kind == .transfer) && template.entry.note.isEmpty
        let showsFee = template.entry.kind == .transfer && template.entry.feeMinor > 0
        let showsDiscount = template.entry.kind == .transfer && template.entry.discountMinor > 0
        let extraRows = CGFloat((showsFee ? 1 : 0) + (showsDiscount ? 1 : 0))
        let cardHeight = (compactMetadata ? 86 : 102) + extraRows * (metadataHeight + metadataSpacing)
        let amount = LedgerMoneyDisplayOptions(minimumFractionDigits: 0, usesGroupingSeparator: moneyDisplay.usesGroupingSeparator)
            .amount(template.entry.amountMinor)
        let categoryName = store.categories.first { $0.id == template.entry.categoryID }?.name ?? template.entry.category
        return Button {
            if management || appliesSelectionInline { applyTemplate(template.id) }
            else {
                recordPreferences.reloadFromStorage()
                guard LedgerTemplateUIPolicy.allowsShortcut(templateShortcutsEnabled: recordPreferences.values.templateShortcutsEnabled) else { return }
                select(template.id)
            }
        } label: {
            HStack(spacing: 0) {
                HStack(alignment: .top, spacing: 9) {
                    categoryIcon(template)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(template.name)
                            .font(.system(size: 13, weight: .semibold))
                            .tracking(0.3)
                            .lineLimit(1)
                            .frame(height: 16, alignment: .topLeading)
                            .offset(y: -2.5)
                        VStack(alignment: .leading, spacing: metadataSpacing) {
                            if template.entry.kind == .income {
                                metadataPill("分类", value: categoryName)
                                metadataPill("账户", value: accountLabel(template.entry))
                                if !template.entry.note.isEmpty {
                                    metadataPill("备注", value: template.entry.note, tracking: -0.35)
                                }
                                metadataPill("账本", value: store.books.first(where: { $0.id == template.bookID })?.name ?? "未知账本")
                            } else if template.entry.kind == .transfer {
                                metadataPill("转出账户", value: store.accounts.first(where: { $0.id == template.entry.fromAccountID })?.name ?? "外部账户")
                                metadataPill("转入账户", value: store.accounts.first(where: { $0.id == template.entry.toAccountID })?.name ?? "外部账户")
                                if !template.entry.note.isEmpty {
                                    metadataPill("备注", value: template.entry.note, tracking: -0.35)
                                }
                                if showsFee { metadataPill("手续费", value: Money.inputString(template.entry.feeMinor)) }
                                if showsDiscount { metadataPill("优惠", value: Money.inputString(template.entry.discountMinor)) }
                                metadataPill("账本", value: store.books.first(where: { $0.id == template.bookID })?.name ?? "未知账本")
                            } else {
                                metadataPill("分类", value: categoryName)
                                metadataPill("账户", value: accountLabel(template.entry))
                                metadataPill("备注", value: template.entry.note.isEmpty ? "无" : template.entry.note)
                                metadataPill("账本", value: store.books.first(where: { $0.id == template.bookID })?.name ?? "未知账本")
                            }
                        }
                        .padding(.top, 1)
                    }
                }
                Spacer(minLength: 8)
                Text(amount)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.primary.opacity(colorScheme == .dark ? 0.35 : 0.18))
                    .padding(.leading, 10)
                    .offset(x: -2.5, y: -0.25)
            }
            .padding(.leading, 15)
            .padding(.trailing, 9)
            .frame(maxWidth: .infinity, minHeight: cardHeight, maxHeight: cardHeight, alignment: .leading)
            .background(cardBackground, in: RoundedRectangle(cornerRadius: 22))
            .contentShape(RoundedRectangle(cornerRadius: 22))
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("编辑模板") { openEditor(template.id) }
            Button("删除模板", role: .destructive) { state.deleteCandidate = template }
        }
        .accessibilityLabel("\(template.name)，\(amount)")
    }

    private func openEditor(_ templateID: UUID? = nil) {
        let draft: EntryDraft?
        if let templateID { draft = store.makeDraftForTemplateEditing(templateID) }
        else { draft = store.makeDraftForNewRecordTemplate() }
        guard let draft else {
            state.error = "此模板暂不可编辑，请检查账本和关联账户。"
            return
        }
        if let date = ReplicaPreviewClock.referenceDate { draft.date = date }
        if templateID == nil {
            let categories = store.ordinaryEntryCategories.filter { $0.kind == draft.kind && !$0.isArchived }
            if !categories.contains(where: { $0.name == draft.category }),
               let first = categories.filter({ $0.parentID == nil }).min(by: { $0.sortOrder < $1.sortOrder }) {
                draft.category = first.name
            }
            recordPreferences.reloadFromStorage()
            draft.accountID = recordPreferences.recommendedAccount(store, kind: draft.kind,
                category: draft.category, fallback: draft.accountID)
        }
        state.error = nil
        state.route = .edit(draft, editingID: templateID)
    }

    private func applyTemplate(_ id: UUID) {
        recordPreferences.reloadFromStorage()
        guard LedgerTemplateUIPolicy.allowsApplication(management: management,
            templateShortcutsEnabled: recordPreferences.values.templateShortcutsEnabled) else {
            state.error = "模板快捷记账已关闭。请到模板设置中开启。"
            return
        }
        let sourceBookID = store.activeBookID
        guard let application = LedgerTemplateUIPolicy.captureApplication(templateID: id,
            sourceBookID: sourceBookID, makeDraft: { store.makeDraftFromTemplate(id) }),
            store.activeBookID == application.sourceBookID else {
            state.error = "此模板暂不可用，请检查账本和账户。"
            return
        }
        application.draft.targetBookID = application.sourceBookID
        if let initialEntryDate { application.draft.date = initialEntryDate }
        state.error = nil
        state.applicationCompletion = LedgerTemplateModalCompletion()
        state.route = .apply(application)
    }

    private func categoryIcon(_ template: LedgerRecordTemplate) -> some View {
        let category = store.categories.first(where: { $0.id == template.entry.categoryID })
        let name = template.entry.kind == .transfer ? "转账" : category.map(ReplicaAssets.categoryIcon) ?? ReplicaAssets.categoryNames[template.entry.category] ?? "transfer_switch_v2"
        let isTemplate = category.map { !$0.symbolName.hasPrefix("emoji_") && !$0.symbolName.hasPrefix("color_") } ?? true
        return ReplicaIcon(name: name, size: 15.2, template: isTemplate)
            .foregroundStyle(.white)
            .frame(width: 27, height: 27)
            .background(categoryTint(category, kind: template.entry.kind), in: Circle())
    }

    private func categoryTint(_ category: LedgerCategory?, kind: EntryKind) -> Color {
        let fallback = kind == .expense ? "#FF8D27" : kind == .income ? "#299BEF" : "#FFBD20"
        let custom = category?.colorHex
        let value = custom == nil || custom == "#808080" ? fallback : (custom ?? fallback)
        let number = UInt64(value.trimmingCharacters(in: CharacterSet.alphanumerics.inverted), radix: 16) ?? 0xFF8D27
        return Color(red: Double((number >> 16) & 255) / 255, green: Double((number >> 8) & 255) / 255, blue: Double(number & 255) / 255)
    }

    private func metadataPill(_ title: String, value: String, tracking: CGFloat = 0) -> some View {
        let labelColor = colorScheme == .dark ? Color.primary.opacity(0.45) : Color.secondary
        let valueColor = colorScheme == .dark ? Color.primary.opacity(0.45) : Color.primary.opacity(0.8)
        return HStack(spacing: 3) {
            Text(title + ":").tracking(tracking).foregroundStyle(labelColor)
            Text(value).tracking(tracking).foregroundStyle(valueColor).lineLimit(1)
        }
        .font(.system(size: 9))
        .padding(.horizontal, 4)
        .frame(height: metadataHeight)
        .background(Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.045), in: RoundedRectangle(cornerRadius: 3))
    }

    private func accountLabel(_ entry: LedgerEntry) -> String {
        switch entry.kind {
        case .expense, .income:
            return store.accounts.first(where: { $0.id == entry.accountID })?.name ?? "外部账户"
        case .transfer:
            let from = store.accounts.first(where: { $0.id == entry.fromAccountID })?.name ?? "外部账户"
            let to = store.accounts.first(where: { $0.id == entry.toAccountID })?.name ?? "外部账户"
            return "\(from) → \(to)"
        case .refund, .balanceAdjustment:
            return "—"
        }
    }

    private func toggle(_ kind: EntryKind) {
        if state.collapsedKinds.contains(kind.rawValue) { state.collapsedKinds.remove(kind.rawValue) }
        else { state.collapsedKinds.insert(kind.rawValue) }
    }

    private func deleteCandidate() {
        guard let candidate = state.deleteCandidate else { return }
        state.error = store.deleteRecordTemplate(candidate.id, expected: candidate)
        state.deleteCandidate = nil
    }
}

@MainActor private final class ReplicaTemplateNameState: ObservableObject {
    @Published var text: String
    @Published var error: String?
    init(_ text: String) { self.text = text }
}

struct ReplicaTemplateNamePrompt: View {
    @Environment(\.colorScheme) private var colorScheme
    let initialName: String
    let isInTemplateBook: Bool
    let close: () -> Void
    let confirm: (String) -> String?
    @StateObject private var state: ReplicaTemplateNameState
    @FocusState private var focused: Bool

    init(initialName: String, isInTemplateBook: Bool, close: @escaping () -> Void, confirm: @escaping (String) -> String?) {
        self.initialName = initialName
        self.isInTemplateBook = isInTemplateBook
        self.close = close
        self.confirm = confirm
        _state = StateObject(wrappedValue: ReplicaTemplateNameState(initialName))
    }

    var body: some View {
        VStack(spacing: 3) {
            HStack {
                Button(action: close) { ReplicaIcon(name: "filter_record_close", size: 20) }
                    .frame(width: 32, alignment: .leading).accessibilityLabel("取消保存模板")
                Spacer()
                Text("添加模板名").font(.system(size: 14, weight: .semibold))
                Spacer()
                Button("完成") { submit() }
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(.blue)
                    .frame(width: 32, alignment: .trailing)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            .frame(height: 40)
            TextField("请输入模板名", text: $state.text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($focused)
                .onSubmit(submit)
                .accessibilityLabel("模板名称")
                .padding(.horizontal, 12)
                .frame(height: 35)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
                .padding(.horizontal, 11)
            HStack(spacing: 3) {
                Image(systemName: "exclamationmark.circle")
                Text("可长按首页的添加按钮选择模板")
                Spacer(minLength: 0)
            }
            .font(.system(size: 10)).foregroundStyle(.tertiary)
            .padding(.horizontal, 13).frame(height: 22)
            if let error = state.error {
                Text(error).font(.system(size: 11)).foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12)
            }
        }
        .padding(.bottom, 10)
        .frame(width: 308)
        .background(colorScheme == .dark ? Color(white: 0.11) : Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 20))
        .background { ReplicaModalEscapeGuard(active: true, cancel: close) }
        .onAppear { DispatchQueue.main.async { focused = true } }
        .onChange(of: isInTemplateBook) { inTemplateBook in
            if inTemplateBook, state.error == LedgerTemplateDraftOrigin.bookMismatchMessage {
                state.error = nil
            }
        }
    }

    private func submit() {
        state.error = confirm(state.text)
    }
}
