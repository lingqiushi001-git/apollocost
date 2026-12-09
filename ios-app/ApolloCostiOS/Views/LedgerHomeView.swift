import ApolloCostCore
import SwiftUI

struct LedgerHomeView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicType
    @State private var sheet: HomeSheet?
    let onRecord: () -> Void
    @State private var detail: TransactionRow?
    @State private var batchSelection: Set<LedgerSearchEntryIdentity>?
    @State private var preferenceError: String?
    @State private var currency = "CNY"

    private enum HomeSheet: String, Identifiable {
        case books, search, csv, ocr, budget, installments, recurring, savings, templates, receipt
        var id: Self { self }
    }

    private var store: LedgerStore { controller.store }
    private var period: DateInterval {
        store.periodRules.monthInterval(containing: controller.month) ?? DateInterval(start: controller.month, duration: 0)
    }
    private func groups(_ rows: [TransactionRow]) -> [(date: Date, rows: [TransactionRow])] {
        Dictionary(grouping: rows) { Calendar.current.startOfDay(for: $0.entry.date) }
            .map { (date: $0.key, rows: $0.value) }.sorted { $0.date > $1.date }
    }

    var body: some View {
        let rows = TransactionRow.overview(in: period, store: store)
        let selectable = BatchEditSupport.selectableIdentities(in: rows, activeBookID: store.activeBookID)
        let days = groups(rows)
        VStack(spacing: 0) {
            header(canBatchEdit: !selectable.isEmpty)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    LedgerDailyReminderBanner()
                    summary
                    PlanDueBanners { sheet = $0 == .installments ? .installments : .recurring }
                    ReimbursementPendingMetric()
                    actions
                    if days.isEmpty {
                        ContentUnavailableView("本月暂无流水", systemImage: "list.bullet.rectangle", description: Text("点「记一笔」录入第一笔收支。"))
                            .padding(.vertical, 24)
                    } else {
                        ForEach(days, id: \.date) { day in
                            VStack(alignment: .leading, spacing: 8) {
                                Text(day.date, format: .dateTime.month().day().weekday(.wide))
                                    .font(.subheadline.weight(.semibold)).foregroundStyle(theme.muted)
                                VStack(spacing: 0) {
                                    ForEach(day.rows) { row in
                                        BatchSelectableRow(selection: $batchSelection, row: row, selectable: selectable) {
                                            detail = row
                                        }
                                        if row.id != day.rows.last?.id { Divider().padding(.leading, 48) }
                                    }
                                }
                                .padding(.horizontal, 12)
                                .background(theme.card, in: RoundedRectangle(cornerRadius: 16))
                                .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(theme.hairline, lineWidth: 0.7) }
                            }
                        }
                    }
                }.padding(.horizontal, 16).padding(.vertical, 12)
            }
        }
        .background(theme.background).foregroundStyle(theme.text)
        .modifier(BatchEditSupport(selection: $batchSelection, selectable: selectable))
        .sheet(item: $sheet) { item in
            switch item {
            case .books: LedgerBookPicker()
            case .search: LedgerSearchView()
            case .csv: ImportCenterView()
            case .ocr: ScreenshotOCRView()
            case .installments: InstallmentsView()
            case .recurring: RecurringView()
            case .budget: BudgetCenterView(date: controller.month)
            case .savings: SavingsView()
            case .templates: TemplatesView(management: false, onReturnHome: { sheet = nil })
            case .receipt: ReceiptShareView(initialDate: controller.month)
            }
        }
        .sheet(item: $detail) { TransactionDestination(row: $0) }
        .alert("显示设置未保存", isPresented: Binding(get: { preferenceError != nil }, set: { if !$0 { preferenceError = nil } })) {
            Button("好") { preferenceError = nil }
        } message: { Text(preferenceError ?? "") }
    }

    private func header(canBatchEdit: Bool) -> some View {
        ViewThatFits(in: .horizontal) {
            if !dynamicType.isAccessibilitySize {
                HStack(spacing: 4) {
                    bookButton
                    Spacer(minLength: 0)
                    monthNavigation
                    Spacer(minLength: 0)
                    headerActions(canBatchEdit: canBatchEdit)
                }
            }
            VStack(spacing: 2) {
                HStack { bookButton; Spacer(); headerActions(canBatchEdit: canBatchEdit) }
                monthNavigation
            }
        }.buttonStyle(.plain).padding(.horizontal, 12)
    }

    private var bookButton: some View {
        Button { sheet = .books } label: {
            HStack(spacing: 5) {
                Circle().fill(theme.accent).frame(width: 7, height: 7)
                Text(store.activeBook?.name ?? "选择账本")
                    .font(.subheadline.weight(.semibold)).lineLimit(1).truncationMode(.tail)
                Image(systemName: "chevron.down").font(.caption2)
            }
            .padding(.horizontal, 9).frame(minHeight: 32)
            .background(theme.card, in: Capsule())
            .overlay { Capsule().strokeBorder(theme.hairline, lineWidth: 0.7) }
            .frame(minHeight: 44)
        }.accessibilityIdentifier("ledger.books")
    }

    private var monthNavigation: some View {
        HStack(spacing: 0) {
            Button { shiftMonth(-1) } label: { Image(systemName: "chevron.left").frame(width: 30, height: 44) }
                .accessibilityLabel("上个月")
            Button { controller.month = Date() } label: {
                Text(period.start, format: .dateTime.year().month())
                    .font(.subheadline.bold()).monospacedDigit().fixedSize().frame(minHeight: 44)
            }.accessibilityHint("回到本月")
            Button { shiftMonth(1) } label: { Image(systemName: "chevron.right").frame(width: 30, height: 44) }
                .accessibilityLabel("下个月")
        }
    }

    private func headerActions(canBatchEdit: Bool) -> some View {
        HStack(spacing: 0) {
            Button { sheet = .search } label: { headerIcon("magnifyingglass") }
                .accessibilityLabel("搜索账单")
            Menu {
                Button {
                    batchSelection = batchSelection == nil ? [] : nil
                } label: {
                    Label(batchSelection == nil ? "批量编辑" : "退出批量编辑", systemImage: "checklist")
                }.disabled(batchSelection == nil && !canBatchEdit)
                Section("显示设置") {
                    Toggle("显示退款入账", isOn: preference(store.showsRefundReceipts, store.setShowsRefundReceipts))
                    Toggle("显示报销入账", isOn: preference(store.showsReimbursementReceipts, store.setShowsReimbursementReceipts))
                    Toggle("待报销统计全部日期", isOn: preference(store.pendingReimbursementAllDates, store.setPendingReimbursementAllDates))
                }
                Button { sheet = .csv } label: { Label("账单导入", systemImage: "square.and.arrow.down") }
                Button { sheet = .ocr } label: { Label("截图 OCR", systemImage: "text.viewfinder") }
                Section {
                    Button { sheet = .savings } label: { Label("存钱计划", systemImage: "target") }
                    Button { sheet = .templates } label: { Label("记账模板", systemImage: "rectangle.on.rectangle") }
                    Button { sheet = .receipt } label: { Label("记账小票", systemImage: "receipt") }
                }
            } label: { headerIcon("ellipsis") }.accessibilityLabel("账本操作与显示设置")
        }
    }

    private func preference(_ value: Bool, _ write: @escaping (Bool) -> String?) -> Binding<Bool> {
        Binding(get: { value }, set: { updated in preferenceError = write(updated) })
    }

    private func headerIcon(_ name: String) -> some View {
        Image(systemName: name).font(.subheadline.weight(.semibold))
            .frame(width: 32, height: 32).background(theme.card, in: Circle())
            .overlay { Circle().strokeBorder(theme.hairline, lineWidth: 0.7) }
            .frame(width: 42, height: 44)
    }

    private var summary: some View {
        let totals = store.incomeExpenseStatistics(from: period.start, to: period.end)
        let balance = store.budgetBalance(cycle: .month, for: controller.month)
        let ratio = balance.usageFraction(includingCarry: true)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("本月支出").font(.subheadline.weight(.semibold)).foregroundStyle(theme.muted)
                Spacer()
                Button { sheet = .budget } label: {
                    Text(balance.budget == nil ? "设置预算" : ratio.map { "已用 " + $0.formatted(.percent.precision(.fractionLength(2))) } ?? "月预算")
                        .font(.caption.bold()).padding(.horizontal, 10).padding(.vertical, 6)
                        .foregroundStyle(theme.accentText).background(theme.soft, in: Capsule())
                }.buttonStyle(.plain)
            }
            Text(display(totals.expense)).font(.ledgerHero(38)).minimumScaleFactor(0.6).lineLimit(1)
                .foregroundStyle(theme.expense)
            Button { sheet = .budget } label: {
                ProgressView(value: min(max(NSDecimalNumber(decimal: ratio ?? 0).doubleValue, 0), 1))
                    .tint(theme.accent).frame(minHeight: 32).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("查看月预算进度")
            HStack {
                Text("收入 ") + Text(display(totals.income)).foregroundColor(theme.income).bold()
                Spacer()
                Text("余预算 ") + Text(balance.budget == nil ? "未设置" : balance.remaining.map(display) ?? "—").bold()
            }.font(.caption).monospacedDigit()
        }.ledgerCard()
    }

    private var actions: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 7) {
                if store.recordPreferencesSnapshot.recordEntryInNavigation != true {
                    Button(action: onRecord) {
                        Label("记一笔", systemImage: "plus").font(.subheadline.bold())
                            .padding(.horizontal, 12).frame(minHeight: 44)
                            .foregroundStyle(theme.accentForeground).background(theme.accent, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .accessibilityIdentifier("ledger.add")
                    .contextMenu {
                        if store.recordPreferencesSnapshot.templateShortcutsEnabled ?? true {
                            Button("记账模板", systemImage: "rectangle.on.rectangle") { sheet = .templates }
                        }
                    }
                }
                Button("截图 OCR") { sheet = .ocr }.modifier(LedgerChip())
                Button("账单导入") { sheet = .csv }.modifier(LedgerChip())
                Menu {
                    ForEach(LedgerCurrency.codes, id: \.self) { code in
                        Button { currency = code } label: {
                            if code == currency { Label(code, systemImage: "checkmark") } else { Text(code) }
                        }
                    }
                } label: { Text(currency) }.modifier(LedgerChip()).accessibilityLabel("摘要显示币种")
            }.buttonStyle(.plain)
        }.scrollIndicators(.hidden)
    }

    private func shiftMonth(_ step: Int) {
        if let date = Calendar.current.date(byAdding: .month, value: step, to: period.start) { controller.month = date }
    }
    private func display(_ minor: Int64) -> String {
        if currency == "CNY" { return Money.display(minor) }
        guard let rate = LedgerCurrency.reciprocalRate(controller.rate(currency)),
              let foreign = LedgerCurrency.convertSigned(minor, rate: rate) else { return "—" }
        return LedgerCurrency.display(foreign, code: currency)
    }
}

private struct LedgerChip: ViewModifier {
    @Environment(\.ledgerTheme) private var theme
    func body(content: Content) -> some View {
        content.font(.caption.weight(.semibold)).padding(.horizontal, 12).frame(minHeight: 42)
            .foregroundStyle(theme.text).background(theme.card, in: Capsule())
            .overlay { Capsule().strokeBorder(theme.hairline, lineWidth: 0.7) }
    }
}

struct LedgerBookPicker: View {
    var managesBooks = false
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerTheme) private var theme
    @State private var creating = false
    @State private var name = ""
    @State private var preset = 0
    @State private var message: String?
    @State private var renaming: LedgerBook?
    @State private var editedName = ""

    var body: some View {
        NavigationStack {
            List {
                Section("我的账本") {
                    ForEach(controller.store.books.filter { !$0.isArchived }) { book in
                        Button {
                            controller.store.selectBook(book.id)
                            if controller.store.activeBookID == book.id { dismiss() }
                            else { message = controller.store.storageMessage ?? "未能切换账本。" }
                        } label: {
                            HStack {
                                Label(book.name, systemImage: "book.closed.fill").foregroundStyle(theme.text)
                                Spacer()
                                if book.id == controller.store.activeBookID { Image(systemName: "checkmark").foregroundStyle(theme.accentText) }
                            }
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            if managesBooks {
                                Button("重命名", systemImage: "pencil") {
                                    renaming = book
                                    editedName = book.name
                                }.tint(theme.accent)
                            }
                        }
                    }
                }
                Section {
                    if creating {
                        Picker("预设分类", selection: $preset) {
                            ForEach(ReferenceBookPresets.titles.indices, id: \.self) { Text(ReferenceBookPresets.titles[$0]).tag($0) }
                        }
                        TextField("账本名称", text: $name)
                        Button("创建账本", action: create)
                    } else { Button { creating = true } label: { Label("新建账本", systemImage: "plus") } }
                }
                if let message { Text(message).foregroundStyle(theme.expense) }
            }
            .navigationTitle(managesBooks ? "多账本管理" : "账本").navigationBarTitleDisplayMode(.inline)
            .alert("重命名账本", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }),
                   presenting: renaming) { book in
                TextField("账本名称", text: $editedName)
                Button("保存") {
                    message = controller.store.updateBook(book.id, name: editedName, symbolName: book.symbolName, colorHex: book.colorHex)
                }
                Button("取消", role: .cancel) {}
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
        }.tint(theme.accentText)
    }
    private func create() {
        guard ReferenceBookPresets.available(preset) else { message = "分类模板未能读取。"; return }
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let index = preset
        message = controller.store.addBook(name: title.isEmpty ? ReferenceBookPresets.titles[index] : title,
                                           symbolName: ReferenceBookPresets.symbols[index], colorHex: ReferenceBookPresets.colors[index],
                                           categoryPreset: { ReferenceBookPresets.categories(index: index, bookID: $0) ?? [] })
        if message == nil { dismiss() }
    }
}
