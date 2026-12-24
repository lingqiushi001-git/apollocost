import ApolloCostCore
import CoreTransferable
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ReceiptShareView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @Environment(\.dynamicTypeSize) private var dynamicType
    @State private var date: Date
    @State private var display = ReceiptDisplay.all
    @State private var categoryID: UUID?
    @State private var subtitle = "不止记账，更是生活方式"
    @State private var bookError: String?

    init(initialDate: Date = Date()) {
        _date = State(initialValue: initialDate)
    }

    private var store: LedgerStore { controller.store }
    private var books: [LedgerBook] { store.books.filter { !$0.isArchived } }
    private var categories: [LedgerCategory] {
        store.categories.filter { category in
            guard !category.isArchived, category.bookID == store.activeBookID else { return false }
            switch category.kind {
            case .expense: return display != .income
            case .income: return display != .expense
            default: return false
            }
        }.sorted { $0.sortOrder < $1.sortOrder }
    }

    var body: some View {
        let receipt = snapshot()
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    controls
                    if store.activeBook != nil {
                        ReceiptPaper(receipt: receipt)
                            .environment(\.colorScheme, .light)
                            .accessibilityElement(children: .contain)
                    } else {
                        ContentUnavailableView("暂无账本", systemImage: "receipt")
                    }
                }.padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(theme.background)
            .foregroundStyle(theme.text)
            .tint(theme.accentText)
            .navigationTitle("记账小票").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    if store.activeBook != nil {
                        ShareLink(item: receipt, preview: SharePreview("小票 No." + receipt.number, image: Image(systemName: "receipt"))) {
                            Label("分享小票", systemImage: "square.and.arrow.up")
                        }
                    }
                }
            }
            .onChange(of: store.activeBookID) { categoryID = nil }
            .onChange(of: display) { categoryID = nil }
            .onChange(of: categories.map(\.id)) {
                if let id = categoryID, !categories.contains(where: { $0.id == id }) { categoryID = nil }
            }
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            if books.count > 1 || (books.count == 1 && store.activeBookID != books.first?.id) {
                Picker("账本", selection: Binding(get: { store.activeBookID }, set: selectBook)) {
                    if let active = store.activeBook, active.isArchived {
                        Text(active.name + "（已归档）").tag(Optional(active.id))
                    } else if store.activeBook == nil { Text("选择账本").tag(UUID?.none) }
                    ForEach(books) { Text($0.name).tag(Optional($0.id)) }
                }.pickerStyle(.menu).accessibilityLabel("选择小票账本")
            } else if let book = store.activeBook {
                Label(book.name, systemImage: "book.closed").font(.subheadline.weight(.semibold))
            }
            if let bookError { Text(bookError).font(.footnote).foregroundStyle(theme.expense) }
            HStack {
                Button { shiftDate(-1) } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }
                    .accessibilityLabel("前一天")
                DatePicker("小票日期", selection: $date, displayedComponents: .date)
                    .labelsHidden().frame(maxWidth: .infinity)
                Button { shiftDate(1) } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }
                    .accessibilityLabel("后一天")
            }
            Picker("显示内容", selection: $display) {
                Text("全部").tag(ReceiptDisplay.all)
                Text("仅支出").tag(ReceiptDisplay.expense)
                Text("仅收入").tag(ReceiptDisplay.income)
            }
            Menu {
                Button("全部分类") { categoryID = nil }
                ForEach([EntryKind.expense, .income]) { kind in
                    let roots = categories.filter { $0.kind == kind && $0.parentID == nil }
                    if !roots.isEmpty {
                        Section(kind.title) {
                            ForEach(roots) { parent in
                                let children = categories.filter { $0.parentID == parent.id }
                                if children.isEmpty { categoryOption(parent) }
                                else {
                                    Menu(parent.name) {
                                        categoryOption(parent, title: "全部「" + parent.name + "」")
                                        ForEach(children) { categoryOption($0) }
                                    }
                                }
                            }
                        }
                    }
                }
            } label: {
                Label(categories.first { $0.id == categoryID }?.name ?? "全部分类", systemImage: "line.3.horizontal.decrease")
                    .font(.subheadline)
            }.frame(minHeight: 34)
            Divider()
            TextField("小票副标题", text: $subtitle, axis: .vertical).font(.subheadline)
                .submitLabel(.done).accessibilityLabel("编辑副标题")
        }.frame(maxWidth: .infinity, alignment: .leading).ledgerCard()
    }

    private func categoryOption(_ category: LedgerCategory, title: String? = nil) -> some View {
        Button {
            categoryID = category.id
        } label: {
            if categoryID == category.id { Label(title ?? category.name, systemImage: "checkmark") }
            else { Text(title ?? category.name) }
        }
    }

    private func selectBook(_ id: UUID?) {
        guard let id else { return }
        store.selectBook(id)
        bookError = store.activeBookID == id ? nil : store.storageMessage ?? "本次账本未能切换，请稍后重试。"
    }

    private func shiftDate(_ days: Int) {
        if let shifted = Calendar.current.date(byAdding: .day, value: days, to: date) { date = shifted }
    }

    private func snapshot() -> ReceiptImage {
        let selected = categories.contains { $0.id == categoryID } ? categoryID : nil
        let summary = store.receiptSummary(for: date, display: display, categoryID: selected)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyyMMddHHmmss"
        let number = formatter.string(from: date)
        formatter.dateFormat = "yyyy-MM-dd"
        return ReceiptImage(
            book: store.activeBook?.name ?? "",
            date: formatter.string(from: date),
            number: number,
            subtitle: subtitle,
            lines: summary.lines.map { line in
                ReceiptImage.Line(
                    id: line.id, name: line.kind.title + " · " + line.name, count: String(line.count),
                    amount: moneyDisplay.direction(line.kind == .expense ? "-" : "+", amount: moneyDisplay.aggregateAmount(line.amountMinor))
                )
            },
            count: String(summary.recordCount), expense: moneyDisplay.aggregateAmount(summary.expenseMinor),
            income: moneyDisplay.aggregateAmount(summary.incomeMinor), balance: moneyDisplay.aggregateAmount(summary.balanceMinor),
            dynamicType: dynamicType
        )
    }
}

private struct ReceiptImage: Transferable {
    struct Line: Identifiable, Sendable {
        let id, name, count, amount: String
    }

    let book, date, number, subtitle: String
    let lines: [Line]
    let count, expense, income, balance: String
    let dynamicType: DynamicTypeSize

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { receipt in
            try await MainActor.run {
                let renderer = ImageRenderer(content: ReceiptPaper(receipt: receipt)
                    .frame(width: 360)
                    .environment(\.colorScheme, .light)
                    .environment(\.dynamicTypeSize, receipt.dynamicType))
                renderer.scale = 2
                guard let data = renderer.uiImage?.pngData() else { throw CocoaError(.fileWriteUnknown) }
                return data
            }
        }.suggestedFileName { "ApolloCost-" + $0.number + ".png" }
    }
}

private struct ReceiptPaper: View {
    let receipt: ReceiptImage

    var body: some View {
        VStack(spacing: 8) {
            Text("ApolloCost 记账").font(.title3.bold())
            if !receipt.subtitle.isEmpty {
                Text(receipt.subtitle).multilineTextAlignment(.center)
            }
            rule
            total("账本", receipt.book)
            total("小票日期", receipt.date)
            total("小票单号", "No." + receipt.number)
            rule
            if receipt.lines.isEmpty { Text("当天暂无符合条件的记录").foregroundStyle(.black.opacity(0.65)) }
            ForEach(receipt.lines) { line in
                VStack(alignment: .leading, spacing: 4) {
                    total(line.name, line.amount)
                    Text(line.count + " 笔").monospacedDigit().foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            rule
            total("记账笔数", receipt.count)
            total("支出合计", receipt.expense)
            total("收入合计", receipt.income)
            total("结余", receipt.balance, highlight: true)
            ReceiptBarcode().frame(width: 164.5, height: 19.5).padding(.top, 8)
            Text("*" + receipt.number + "*").font(.caption2.monospaced()).tracking(1)
        }
        .font(.subheadline).foregroundStyle(.black)
        .padding(19).frame(maxWidth: 420)
        .background(.white, in: RoundedRectangle(cornerRadius: 22))
    }

    private var rule: some View {
        Canvas { context, size in
            var path = Path()
            path.move(to: CGPoint(x: 0, y: 0.5))
            path.addLine(to: CGPoint(x: size.width, y: 0.5))
            context.stroke(path, with: .color(.black.opacity(0.6)), style: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
        }.frame(height: 1).accessibilityHidden(true)
    }

    private func total(_ label: String, _ value: String, highlight: Bool = false) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                Text(label).fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 8)
                totalAmount(value, highlight: highlight)
                    .fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(label)
                totalAmount(value, highlight: highlight)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func totalAmount(_ value: String, highlight: Bool) -> some View {
        if highlight {
            Text(value).ledgerHero(26).monospacedDigit()
        } else {
            Text(value).monospacedDigit()
        }
    }
}

private struct ReceiptBarcode: View {
    // Decorative bars use the same geometry as the Mac receipt.
    private let stripes: [(CGFloat, CGFloat)] = [
        (29,5), (41,3), (51,6), (63,4), (73,4), (84,5), (96,4), (106,6), (118,6), (131,3),
        (141,3), (151,6), (163,6), (176,3), (186,3), (196,5), (208,3), (218,6), (231,5), (243,3),
        (253,5), (265,4), (275,4), (286,5), (298,3), (308,6), (320,4), (331,5), (343,5), (355,3)
    ]

    var body: some View {
        Canvas { context, size in
            for (x, width) in stripes {
                let bar = CGRect(x: (x - 29) / 2, y: 0, width: width / 2, height: size.height)
                context.fill(Path(bar), with: .color(.black))
            }
        }.accessibilityHidden(true)
    }
}
