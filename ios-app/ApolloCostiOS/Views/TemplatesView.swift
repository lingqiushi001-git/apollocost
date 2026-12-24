import ApolloCostCore
import SwiftUI

struct TemplatesView: View {
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicType
    @State private var editor: LedgerRecordPresentation?
    @State private var deletion: LedgerRecordTemplate?
    @State private var collapsed: Set<EntryKind> = []
    @State private var completedForHome = false
    @State private var error: String?

    private let onApply: ((LedgerRecordPresentation) -> Void)?
    private let onReturnHome: (() -> Void)?
    private let management: Bool

    init(onApply: ((LedgerRecordPresentation) -> Void)? = nil) {
        self.init(management: false, onApply: onApply, onReturnHome: nil)
    }

    init(management: Bool, onApply: ((LedgerRecordPresentation) -> Void)? = nil, onReturnHome: (() -> Void)?) {
        self.management = management
        self.onApply = onApply
        self.onReturnHome = onReturnHome
    }

    private let kinds: [EntryKind] = [.expense, .income, .transfer]
    private var store: LedgerStore { controller.store }
    private var canWrite: Bool { controller.canWrite(bookID: store.activeBookID) }
    private var allowsApplication: Bool { management || (store.recordPreferencesSnapshot.templateShortcutsEnabled ?? true) }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if let book = store.activeBook {
                        Label(book.name, systemImage: "book.closed").font(.subheadline.weight(.semibold))
                    }
                    if !allowsApplication {
                        Text("模板快捷入口已关闭，可在「我的」重新启用。")
                            .font(.footnote).foregroundStyle(theme.muted)
                    }
                    if let message = error ?? store.templateMessage {
                        Text(message).font(.footnote).foregroundStyle(theme.expense)
                    }
                    if !canWrite {
                        Text("当前账本未选择、已归档或只读，模板暂不可使用。")
                            .font(.footnote).foregroundStyle(theme.muted)
                    }
                    let templates = store.currentBookTemplates
                    if templates.isEmpty {
                        ContentUnavailableView("暂无记账模板", systemImage: "rectangle.on.rectangle",
                                               description: Text("可用右上角的添加按钮新建模板。"))
                    }
                    ForEach(kinds) { kind in
                        let group = templates.filter { $0.entry.kind == kind }
                        if !group.isEmpty { templateGroup(kind, templates: group) }
                    }
                }.padding(16)
            }
            .background(theme.background).foregroundStyle(theme.text).tint(theme.accentText)
            .navigationTitle("记账模板").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button("添加模板", systemImage: "plus") { openEditor() }.disabled(!canWrite)
                }
            }
        }
        .fullScreenCover(item: $editor, onDismiss: {
            guard completedForHome else { return }
            completedForHome = false
            returnHome()
        }) { presentation in
            QuickRecordSheet(presentation: presentation)
        }
        .confirmationDialog("删除此模板？", isPresented: Binding(
            get: { deletion != nil }, set: { if !$0 { deletion = nil } }
        ), titleVisibility: .visible, presenting: deletion) { template in
            Button("删除模板", role: .destructive) {
                guard controller.canWrite(bookID: template.bookID) else {
                    error = "账本已切换或只读，请重新选择模板。"
                    return
                }
                error = store.deleteRecordTemplate(template.id, expected: template)
            }
        } message: { template in
            Text("「\(template.name)」删除后无法恢复。")
        }
    }

    private func templateGroup(_ kind: EntryKind, templates: [LedgerRecordTemplate]) -> some View {
        DisclosureGroup(isExpanded: Binding(get: { !collapsed.contains(kind) }, set: { expanded in
            if expanded { collapsed.remove(kind) } else { collapsed.insert(kind) }
        })) {
            ForEach(templates) { template in
                Rectangle().fill(theme.hairline).frame(height: 0.5).padding(.leading, 46)
                templateRow(template)
            }
        } label: {
            Text(kind.title + "模板").font(.headline)
        }.ledgerCard()
    }

    private func templateRow(_ template: LedgerRecordTemplate) -> some View {
        let entry = template.entry
        let category = store.categories.first { $0.id == entry.categoryID }
        let categoryStyle = LedgerCategoryDisplayStyle.resolve(from: store.recordPreferencesSnapshot.categoryDisplayStyle)
        let tint = category.map { ledgerCategoryTint($0.colorHex, dark: theme.dark) } ?? theme.color(for: entry.kind)
        let detailsLayout = dynamicType.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 8))
        return HStack(alignment: .top, spacing: 8) {
            Button { apply(template) } label: {
                HStack(alignment: .top, spacing: 10) {
                    LedgerCategoryGlyph(category: category, fallback: entry.kind == .transfer ? "arrow.left.arrow.right" : "tag.fill")
                        .foregroundStyle(tint).frame(width: 36, height: 36)
                        .background(tint.opacity(theme.dark ? 0.22 : 0.12), in: RoundedRectangle(cornerRadius: 10))
                        .accessibilityHidden(true)
                    detailsLayout {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(template.name).font(.subheadline.bold()).foregroundStyle(theme.text)
                            Text(store.formattedCategoryName(for: category, fallbackName: entry.category, style: categoryStyle))
                            Text(accountLabel(template))
                            if !entry.note.isEmpty { Text(entry.note).lineLimit(2) }
                        }.font(.caption).foregroundStyle(theme.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(moneyDisplay.entryAmount(entry))
                            .font(.subheadline.weight(.semibold)).monospacedDigit()
                            .foregroundStyle(theme.color(for: entry.kind)).minimumScaleFactor(0.75)
                    }
                }.frame(minHeight: 54).padding(.vertical, 5).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(!canWrite || !allowsApplication)
                .accessibilityHint("使用此模板记账")
            Menu {
                Button("编辑模板", systemImage: "pencil") { openEditor(template) }
                Button("删除模板", systemImage: "trash", role: .destructive) { deletion = template }
            } label: {
                Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
            }.accessibilityLabel("管理模板 " + template.name).disabled(!canWrite)
        }
    }

    private func accountLabel(_ template: LedgerRecordTemplate) -> String {
        let entry = template.entry
        if entry.kind == .transfer {
            return [entry.fromAccountID, entry.toAccountID].map { $0.map { store.accountName($0) } ?? "外部账户" }
                .joined(separator: " → ")
        }
        if !template.splitLines.isEmpty { return "组合付款 · \(template.splitLines.count) 户" }
        return entry.accountID.map { store.accountName($0) } ?? "未指定账户"
    }

    private func returnHome() {
        onReturnHome?()
        dismiss()
    }

    private func openEditor(_ template: LedgerRecordTemplate? = nil) {
        guard canWrite, template == nil || template?.bookID == store.activeBookID else { return }
        let draft: EntryDraft?
        if let template {
            guard store.currentBookTemplates.contains(template) else {
                error = "模板已更改，请重新选择。"
                return
            }
            draft = store.makeDraftForTemplateEditing(template.id)
        } else {
            draft = store.makeDraftForNewRecordTemplate()
        }
        guard let draft else {
            error = "模板暂不可编辑，请检查其分类和账户。"
            return
        }
        if template == nil, (draft.currencyCode ?? "CNY") != "CNY" {
            let account = store.selectableAccounts().first { $0.currencyCode == "CNY" }
            store.selectRecordAccount(account?.id, draft: draft)
            draft.currencyCode = nil
            draft.exchangeRate = nil
        }
        error = nil
        editor = LedgerRecordPresentation(draft: draft, templateEditorName: template?.name ?? "")
    }

    private func apply(_ template: LedgerRecordTemplate) {
        guard allowsApplication, controller.canWrite(bookID: template.bookID),
              store.currentBookTemplates.contains(template),
              let draft = store.makeDraftFromTemplate(template.id) else {
            error = "此模板暂不可用，请检查所属账本和关联账户。"
            return
        }
        // The child owns this one captured draft even if the source template changes.
        draft.targetBookID = template.bookID
        error = nil
        completedForHome = false
        let presentation = LedgerRecordPresentation(draft: draft, templateSourceBookID: template.bookID, onStandardSave: {
            guard store.recordPreferencesSnapshot.returnsHomeAfterTemplateEntry ?? true else { return }
            if onApply == nil {
                completedForHome = true
            } else {
                // The callback owner can consume the return request after its recording sheet dismisses.
                if let onReturnHome { onReturnHome() } else { dismiss() }
            }
        })
        if let onApply { onApply(presentation) } else { editor = presentation }
    }
}

public struct SaveAsTemplateSheet: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var error: String?
    private let entry: LedgerEntry

    public init(entry: LedgerEntry) {
        self.entry = entry
    }

    private var store: LedgerStore { controller.store }
    private var unavailableReason: String? {
        guard store.recordPreferencesSnapshot.templateShortcutsEnabled ?? true else {
            return "模板快捷入口已关闭，可在「我的」重新启用。"
        }
        guard controller.canWrite(bookID: entry.bookID) else {
            return "账本已切换或只读，请重新打开原账单。"
        }
        guard store.entries.contains(entry) else { return "原账单已更改或删除，请重新打开。" }
        return nil
    }

    public var body: some View {
        NavigationStack {
            LedgerForm {
                TextField("模板名称（最多 60 字）", text: $name)
                if let message = unavailableReason ?? error {
                    Text(message).font(.footnote).foregroundStyle(theme.expense)
                }
            }
            .environment(\.defaultMinListRowHeight, 48)
            .listSectionSpacing(16)
            .navigationTitle("存为模板").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: save).disabled(unavailableReason != nil)
                }
            }
        }
    }

    private func save() {
        guard unavailableReason == nil else { return }
        error = store.confirmCurrentLedgerRevision() ?? store.saveRecordTemplate(entryID: entry.id, name: name)
        if error == nil { dismiss() }
    }
}
