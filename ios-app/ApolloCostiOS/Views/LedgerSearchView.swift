import ApolloCostCore
import SwiftUI

struct LedgerSearchView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var kind: EntryKind?
    @State private var period = LedgerSearchTime.all
    @State private var selected: LedgerEntry?

    private var results: [LedgerEntry] {
        let store = controller.store
        guard let bookID = store.activeBookID else { return [] }
        var filter = LedgerSearchFilter()
        filter.bookIDs = [bookID]
        filter.query = query
        filter.time = period
        filter.kinds = kind.map { [$0] } ?? []
        return LedgerSearchEngine.filter(store.searchDocument, using: filter, asOf: Date(),
                                         showsHidden: store.showsHiddenAccountsAndBills, periodRules: store.periodRules)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                HStack {
                    Picker("类型", selection: $kind) {
                        Text("全部类型").tag(nil as EntryKind?)
                        ForEach(EntryKind.recordableCases) { Text($0.title).tag(Optional($0)) }
                    }
                    Picker("期间", selection: $period) {
                        ForEach([LedgerSearchTime.all, .month, .previousMonth, .year], id: \.self) {
                            Text($0 == .all ? "全部时间" : $0.rawValue).tag($0)
                        }
                    }
                    Spacer()
                }.padding(.horizontal, 12)
                let matches = results
                if matches.isEmpty {
                    ContentUnavailableView("没有匹配的账单", systemImage: "magnifyingglass", description: Text("试试其他关键词或调整筛选条件。"))
                } else {
                    List(matches) { entry in
                        Button { selected = entry } label: { LedgerBillRow(entry: entry, showDate: true) }
                            .buttonStyle(.plain)
                            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                    }.listStyle(.plain)
                }
            }.background(theme.background)
                .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索分类、备注、账户或金额")
                .navigationTitle("搜索账单").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
        }.tint(theme.accentText)
        .sheet(item: $selected) { LedgerBillDetail(entryID: $0.id) }
    }
}

struct LedgerBillRow: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicType
    let entry: LedgerEntry
    var showDate = false

    private var store: LedgerStore { controller.store }
    private var accountText: String {
        if entry.kind == .transfer {
            let source = entry.fromAccountID.map { store.accountName($0) } ?? "外部账户"
            let destination = entry.toAccountID.map { store.accountName($0) } ?? "外部账户"
            return source + " → " + destination
        }
        if !entry.splitLines.isEmpty {
            let names = entry.splitLines.compactMap(\.accountID).map { store.accountName($0) }
            if !names.isEmpty { return names.joined(separator: "、") }
        }
        return store.accountName(entry.accountID)
    }

    var body: some View {
        let category = store.categories.first { $0.id == entry.categoryID }
        let shade = category.map { ledgerSwatch($0.colorHex) } ?? theme.accentText
        HStack(spacing: 10) {
            LedgerCategoryGlyph(category: category, fallback: entry.kind == .transfer ? "arrow.left.arrow.right" : "tag.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(shade).frame(width: 38, height: 38)
                .background(shade.opacity(0.12), in: Circle())
            if dynamicType.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    labels
                    amounts(alignment: .leading)
                }
            } else {
                labels
                Spacer(minLength: 2)
                amounts(alignment: .trailing)
            }
        }
        .padding(.vertical, 4)
        .foregroundStyle(theme.text)
        .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
        .contentShape(Rectangle()).accessibilityElement(children: .combine)
    }

    private var labels: some View {
        let title = entry.note.isEmpty ? (entry.kind == .transfer ? store.transferDisplayTitle(entry) : store.entryTitle(entry)) : entry.note
        let accountAndCategory = entry.note.isEmpty || entry.kind == .transfer || entry.category.isEmpty
            ? accountText : accountText + " · " + entry.category
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(dynamicType.isAccessibilitySize ? nil : 1)
                if !entry.attachmentPaths.isEmpty { Image(systemName: "paperclip").font(.caption2).foregroundStyle(theme.muted) }
            }
            Text(accountAndCategory).font(.caption).foregroundStyle(theme.muted).lineLimit(dynamicType.isAccessibilitySize ? nil : 2)
            if showDate { Text(entry.date, format: .dateTime.year().month().day()).font(.caption2).foregroundStyle(theme.muted) }
        }
    }

    private func amounts(alignment: HorizontalAlignment) -> some View {
        let sign = entry.kind == .expense ? "−" : entry.kind == .income ? "+" : ""
        let code = entry.crossCurrencyRefund.flatMap { $0.roundedTargetMinor == 0 ? $0.sourceCurrency : nil } ?? entry.currencyCode
        return VStack(alignment: alignment, spacing: 2) {
            Text(sign + LedgerCurrency.displayEntryAmount(entry))
                .font(.subheadline.bold()).monospacedDigit().foregroundStyle(theme.color(for: entry.kind))
            HStack(spacing: 3) {
                Text(code)
                if let conversion = LedgerCurrency.displayConversion(entry, to: "CNY") {
                    Text("≈ " + Money.display(conversion.amountMinor))
                } else if let leg = entry.foreignTransfer, leg.destinationCurrencyCode != code {
                    Text("→ " + LedgerCurrency.display(leg.destinationAmountMinor, code: leg.destinationCurrencyCode))
                }
            }.font(.caption2).monospacedDigit().foregroundStyle(theme.muted)
        }
        .fixedSize(horizontal: !dynamicType.isAccessibilitySize, vertical: false)
    }
}

struct LedgerBillDetail: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    let entryID: UUID
    @State private var editor: LedgerRecordPresentation?
    @State private var confirmDelete = false
    @State private var error: String?
    @State private var preview: PreviewAttachment?

    private struct PreviewAttachment: Identifiable { let id: String }
    private var entry: LedgerEntry? { controller.store.entries.first { $0.id == entryID } }

    var body: some View {
        NavigationStack {
            Group {
                if let entry {
                    List {
                        Section {
                            VStack(alignment: .leading, spacing: 7) {
                                Text(controller.store.entryTitle(entry)).font(.headline)
                                Text(LedgerCurrency.displayEntryAmount(entry)).font(.ledgerHero(36)).foregroundStyle(theme.color(for: entry.kind))
                            }.padding(.vertical, 6)
                            row("收支类型", entry.kind.title)
                            row("日期", entry.date.formatted(date: .abbreviated, time: .shortened))
                            row("账本", controller.store.activeBook?.name ?? "—")
                            if entry.kind == .transfer {
                                row("转出账户", entry.fromAccountID.map { controller.store.accountName($0) } ?? "外部账户")
                                row("转入账户", entry.toAccountID.map { controller.store.accountName($0) } ?? "外部账户")
                                if let leg = entry.foreignTransfer { row("实际到账", LedgerCurrency.display(leg.destinationAmountMinor, code: leg.destinationCurrencyCode)) }
                            } else { row("账户", controller.store.accountName(entry.accountID)) }
                            if let category = controller.store.categories.first(where: { $0.id == entry.categoryID }) {
                                row("分类", controller.store.categoryDisplayName(for: category))
                            }
                            if entry.currencyCode != "CNY" {
                                row("折合人民币", Money.display(entry.amountMinor))
                                if let rate = entry.exchangeRate { row("入账汇率", rate) }
                            }
                            if entry.feeMinor != 0 { row("手续费", LedgerCurrency.displayEntryFee(entry)) }
                            if entry.discountMinor != 0 { row("优惠", LedgerCurrency.displayEntryDiscount(entry)) }
                            if !entry.note.isEmpty { row("备注", entry.note) }
                            if !entry.tagIDs.isEmpty {
                                row("标签", controller.store.tags.filter { entry.tagIDs.contains($0.id) }.map(\.name).joined(separator: "、"))
                            }
                        }
                        if !entry.attachmentPaths.isEmpty {
                            Section("图片附件") {
                                HStack {
                                    ForEach(entry.attachmentPaths, id: \.self) { path in
                                        Button { preview = .init(id: path) } label: {
                                            LedgerPhotoPreview(storage: controller.store.imageStorage, selection: .existing(path))
                                                .frame(width: 72, height: 72).clipShape(RoundedRectangle(cornerRadius: 10))
                                        }.buttonStyle(.plain).accessibilityLabel("预览图片")
                                    }
                                }
                            }
                        }
                        Section { Button("删除账单", role: .destructive) { confirmDelete = true } }
                        if let error { Text(error).foregroundStyle(theme.expense) }
                    }.scrollContentBackground(.hidden)
                } else { ContentUnavailableView("账单已移除", systemImage: "doc") }
            }.background(theme.background)
            .navigationTitle("账单详情").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    if let entry, entry.kind != .balanceAdjustment {
                        Button("编辑") {
                            editor = LedgerRecordPresentation(draft: controller.store.makeDraft(kind: entry.kind, editing: entryID))
                        }
                    }
                }
            }
        }.tint(theme.accentText)
        .confirmationDialog("删除这笔账单？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("删除账单", role: .destructive) {
                controller.store.pendingDeleteID = entryID
                controller.store.deletePendingEntry()
                if entry == nil { dismiss() } else { error = controller.store.storageMessage ?? "删除未完成。" }
            }
            Button("取消", role: .cancel) {}
        } message: {
            if let entry, entry.kind == .expense, controller.store.entries.contains(where: { $0.kind == .refund && $0.sourceExpenseID == entry.id }) {
                Text("关联的退款也将一并删除。")
            }
        }
        .fullScreenCover(item: $editor) { QuickRecordSheet(draft: $0.draft) }
        .sheet(item: $preview) { item in
            NavigationStack {
                LedgerPhotoPreview(storage: controller.store.imageStorage, selection: .existing(item.id))
                    .padding().navigationTitle("图片附件").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { preview = nil } } }
            }
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        LabeledContent(label) { Text(value).multilineTextAlignment(.trailing).textSelection(.enabled) }
    }
}

struct LedgerPhotoPreview: View {
    let storage: LedgerImageStorage
    let selection: LedgerImageSelection
    @State private var bitmap: CGImage?
    @State private var attempted = false

    var body: some View {
        Group {
            if let bitmap { Image(decorative: bitmap, scale: 1).resizable().scaledToFit() }
            else if attempted { Image(systemName: "photo.badge.exclamationmark").foregroundStyle(.secondary) }
            else { ProgressView() }
        }
        .task(id: selection.id) {
            let image = await Task.detached(priority: .utility) { [storage, selection] in storage.thumbnailCGImage(selection) }.value
            guard !Task.isCancelled else { return }
            bitmap = image
            attempted = true
        }
    }
}
