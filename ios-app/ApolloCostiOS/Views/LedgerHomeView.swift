import ApolloCostCore
import SwiftUI

struct LedgerHomeView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicType
    @State private var sheet: HomeSheet?
    @State private var recorder: LedgerRecordPresentation?
    @State private var detail: LedgerEntry?
    @State private var currency = "CNY"

    private enum HomeSheet: String, Identifiable {
        case books, search, csv, ocr, budget
        var id: Self { self }
    }

    private var store: LedgerStore { controller.store }
    private var period: DateInterval {
        store.periodRules.monthInterval(containing: controller.month) ?? DateInterval(start: controller.month, duration: 0)
    }
    private var groups: [(date: Date, rows: [LedgerEntry])] {
        let interval = period
        let entries = store.overviewEntries.filter { $0.date >= interval.start && $0.date < interval.end }
        return Dictionary(grouping: entries) { Calendar.current.startOfDay(for: $0.date) }
            .map { (date: $0.key, rows: $0.value) }.sorted { $0.date > $1.date }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    summary
                    actions
                    if groups.isEmpty {
                        ContentUnavailableView("本月暂无流水", systemImage: "list.bullet.rectangle", description: Text("点「记一笔」录入第一笔收支。"))
                            .padding(.vertical, 24)
                    } else {
                        ForEach(groups, id: \.date) { day in
                            VStack(alignment: .leading, spacing: 8) {
                                Text(day.date, format: .dateTime.month().day().weekday(.wide))
                                    .font(.subheadline.weight(.semibold)).foregroundStyle(theme.muted)
                                VStack(spacing: 0) {
                                    ForEach(day.rows) { entry in
                                        Button { detail = entry } label: { LedgerBillRow(entry: entry) }
                                            .buttonStyle(.plain)
                                        if entry.id != day.rows.last?.id { Divider().padding(.leading, 48) }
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
        .sheet(item: $sheet) { item in
            switch item {
            case .books: LedgerBookPicker()
            case .search: LedgerSearchView()
            case .csv: ImportCenterView()
            case .ocr: ScreenshotOCRView()
            case .budget: MonthBudgetSheet(month: controller.month)
            }
        }
        .fullScreenCover(item: $recorder) { QuickRecordSheet(draft: $0.draft) }
        .sheet(item: $detail) { LedgerBillDetail(entryID: $0.id) }
    }

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            if !dynamicType.isAccessibilitySize {
                HStack(spacing: 4) {
                    bookButton
                    Spacer(minLength: 0)
                    monthNavigation
                    Spacer(minLength: 0)
                    headerActions
                }
            }
            VStack(spacing: 2) {
                HStack { bookButton; Spacer(); headerActions }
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

    private var headerActions: some View {
        HStack(spacing: 0) {
            Button { sheet = .search } label: { headerIcon("magnifyingglass") }
                .accessibilityLabel("搜索账单")
            Menu {
                Button { sheet = .csv } label: { Label("账单导入", systemImage: "square.and.arrow.down") }
                Button { sheet = .ocr } label: { Label("截图 OCR", systemImage: "text.viewfinder") }
            } label: { headerIcon("ellipsis") }.accessibilityLabel("导入与截图识别")
        }
    }

    private func headerIcon(_ name: String) -> some View {
        Image(systemName: name).font(.subheadline.weight(.semibold))
            .frame(width: 32, height: 32).background(theme.card, in: Circle())
            .overlay { Circle().strokeBorder(theme.hairline, lineWidth: 0.7) }
            .frame(width: 42, height: 44)
    }

    private var summary: some View {
        let totals = store.incomeExpenseStatistics(from: period.start, to: period.end)
        let budget = store.budgetAmount(cycle: .month, for: controller.month)
        let spent = store.budgetSpentMinor(for: controller.month)
        let remaining = store.availableBudgetMinor(cycle: .month, for: controller.month)
        let gross = remaining.map { Decimal($0) + Decimal(spent) } ?? 0
        let ratio = gross > 0 ? Double(spent) / NSDecimalNumber(decimal: gross).doubleValue : 0
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("本月支出").font(.subheadline.weight(.semibold)).foregroundStyle(theme.muted)
                Spacer()
                Button { sheet = .budget } label: {
                    Text(budget == nil ? "设置预算" : gross > 0 ? "已用 \(ratio.formatted(.percent.precision(.fractionLength(0))))" : "月预算")
                        .font(.caption.bold()).padding(.horizontal, 10).padding(.vertical, 6)
                        .foregroundStyle(theme.accentText).background(theme.soft, in: Capsule())
                }.buttonStyle(.plain)
            }
            Text(display(totals.expense)).font(.ledgerHero(38)).minimumScaleFactor(0.6).lineLimit(1)
                .foregroundStyle(theme.expense)
            ProgressView(value: min(max(ratio, 0), 1)).tint(theme.accent)
            HStack {
                Text("收入 ") + Text(display(totals.income)).foregroundColor(theme.income).bold()
                Spacer()
                Text("余预算 ") + Text(budget == nil ? "未设置" : remaining.map(display) ?? "—").bold()
            }.font(.caption).monospacedDigit()
        }.ledgerCard()
    }

    private var actions: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 7) {
                Button {
                    recorder = LedgerRecordPresentation(draft: store.makeDraft(kind: .expense))
                } label: { Label("记一笔", systemImage: "plus").font(.subheadline.bold()) }
                    .accessibilityIdentifier("ledger.add")
                    .padding(.horizontal, 12).frame(minHeight: 42)
                    .foregroundStyle(theme.accentForeground).background(theme.accent, in: Capsule())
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

private struct LedgerBookPicker: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerTheme) private var theme
    @State private var creating = false
    @State private var name = ""
    @State private var preset = 0
    @State private var message: String?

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
            .navigationTitle("账本").navigationBarTitleDisplayMode(.inline)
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

private struct MonthBudgetSheet: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.dismiss) private var dismiss
    let month: Date
    @State private var amount = ""
    @State private var message: String?
    var body: some View {
        NavigationStack {
            Form {
                Section("本月预算 · CNY") {
                    TextField("预算金额", text: $amount).keyboardType(.decimalPad)
                    if let message { Text(message).foregroundStyle(.red) }
                }
            }.navigationTitle("月预算").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") {
                            message = controller.store.setBudget(amountText: amount, cycle: .month, for: month)
                            if message == nil { dismiss() }
                        }
                    }
                }
        }.onAppear { amount = controller.store.budgetAmount(cycle: .month, for: month).map(Money.inputString) ?? "" }
    }
}
