import ApolloCostCore
import SwiftUI

struct TagManagerView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    @State private var editor: Editor?
    @State private var deletion: LedgerTag?
    @State private var error: String?

    private struct Editor: Identifiable {
        let id = UUID()
        let bookID: UUID
        let tag: LedgerTag?
    }

    private var store: LedgerStore { controller.store }

    var body: some View {
        LedgerForm {
            let live = store.tags.filter { $0.isArchived != true }
            let archived = store.tags.filter { $0.isArchived == true }
            Section("当前标签") {
                if live.isEmpty { Text("暂无标签").foregroundStyle(theme.muted) }
                ForEach(live) { row($0) }
            }
            if !archived.isEmpty {
                Section("已归档") { ForEach(archived) { row($0) } }
            }
        }
        .navigationTitle("标签管理").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("新增标签", systemImage: "plus") { openEditor(for: nil) }
                    .disabled(!controller.canWrite(bookID: store.activeBookID))
            }
        }
        .sheet(item: $editor) { item in
            SettingsPage { TagEditor(bookID: item.bookID, tag: item.tag) }
        }
        .confirmationDialog("删除标签？", isPresented: Binding(get: { deletion != nil },
                            set: { if !$0 { deletion = nil } }), presenting: deletion) { tag in
            Button("删除「\(tag.name)」", role: .destructive) {
                guard store.tags.contains(tag) else { error = "标签已变化，请重新选择。"; return }
                error = store.deleteUnusedTag(tag.id)
            }
            Button("取消", role: .cancel) {}
        } message: { _ in
            Text("已被账单或计划引用的标签可归档。")
        }
        .ledgerSettingsError($error)
    }

    private func row(_ tag: LedgerTag) -> some View {
        HStack {
            Label(tag.name, systemImage: "tag").foregroundStyle(theme.text)
            Spacer()
            Menu {
                Button("编辑", systemImage: "pencil") { openEditor(for: tag) }
                Button(tag.isArchived == true ? "恢复" : "归档", systemImage: "archivebox") {
                    error = store.setTagArchived(tag.id, archived: tag.isArchived != true)
                }
                Button("删除", systemImage: "trash", role: .destructive) { deletion = tag }
            } label: {
                Image(systemName: "ellipsis.circle").frame(minWidth: 44, minHeight: 44)
            }.accessibilityLabel("管理标签 \(tag.name)")
        }
    }

    private func openEditor(for tag: LedgerTag?) {
        guard let bookID = store.activeBookID, controller.canWrite(bookID: bookID) else { return }
        editor = Editor(bookID: bookID, tag: tag)
    }
}

private struct TagEditor: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var group: String
    @State private var error: String?
    let bookID: UUID
    let tag: LedgerTag?

    init(bookID: UUID, tag: LedgerTag?) {
        self.bookID = bookID
        self.tag = tag
        _name = State(initialValue: tag?.name ?? "")
        _group = State(initialValue: tag?.groupName ?? "")
    }

    var body: some View {
        LedgerForm {
            TextField("标签名称", text: $name)
            TextField("分组（可选）", text: $group)
            Button("保存") {
                guard controller.canWrite(bookID: bookID),
                      tag.map(controller.store.tags.contains) ?? true else {
                    error = "账本或标签已变化，请重新打开编辑。"
                    return
                }
                error = controller.store.saveTag(id: tag?.id, name: name, groupName: group, colorHex: tag?.colorHex ?? "#808080")
                if error == nil { dismiss() }
            }
        }
        .navigationTitle(tag == nil ? "新增标签" : "编辑标签").navigationBarTitleDisplayMode(.inline)
        .ledgerSettingsError($error)
    }
}
