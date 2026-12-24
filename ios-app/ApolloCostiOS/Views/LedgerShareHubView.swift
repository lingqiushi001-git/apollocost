import ApolloCostCore
import CoreTransferable
import Photos
import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum LedgerSharePeriodCycle: String, CaseIterable, Identifiable {
    case day, week, month, year
    var id: Self { self }
    var title: String {
        switch self {
        case .day: "按日"
        case .week: "按周"
        case .month: "按月"
        case .year: "按年"
        }
    }
}

private enum ShareScope: String, CaseIterable, Identifiable {
    case period = "周期账本"
    case entry = "单条记录"
    var id: Self { self }
}

private enum ShareFormat: String, CaseIterable, Identifiable {
    case receipt = "记账小票"
    case markdown = "Markdown"
    case excel = "Excel"
    case image = "保存图片"
    var id: Self { self }
}

struct LedgerShareHubView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay

    @State private var scope: ShareScope
    @State private var format: ShareFormat = .receipt
    @State private var cycle: LedgerSharePeriodCycle
    @State private var periodDate: Date
    @State private var selectedEntryID: UUID?
    @State private var receiptDisplay: ReceiptDisplay = .all
    @State private var subtitle = "不止记账，更是生活方式"

    @State private var generatedExcelURL: URL?
    @State private var excelError: String?
    @State private var statusMessage: String?
    @State private var isSavingPhoto = false

    init(initialPeriodDate: Date = Date(), initialCycle: LedgerSharePeriodCycle = .month) {
        _scope = State(initialValue: .period)
        _cycle = State(initialValue: initialCycle)
        _periodDate = State(initialValue: initialPeriodDate)
        _selectedEntryID = State(initialValue: nil)
    }

    init(entry: LedgerEntry) {
        _scope = State(initialValue: .entry)
        _cycle = State(initialValue: .month)
        _periodDate = State(initialValue: entry.accountingDate)
        _selectedEntryID = State(initialValue: entry.id)
    }

    private var store: LedgerStore { controller.store }
    private var categoryStyle: LedgerCategoryDisplayStyle {
        .resolve(from: store.recordPreferencesSnapshot.categoryDisplayStyle)
    }
    private var calendar: Calendar { Calendar.current }
    private var periodInterval: DateInterval {
        let rules = store.periodRules
        switch cycle {
        case .day:
            return calendar.dateInterval(of: .day, for: periodDate) ?? DateInterval(start: periodDate, duration: 86_400)
        case .week:
            return LedgerBudgetCycle.week.interval(containing: periodDate, calendar: calendar, rules: rules)
                ?? DateInterval(start: periodDate, duration: 7 * 86_400)
        case .month:
            return LedgerBudgetCycle.month.interval(containing: periodDate, calendar: calendar, rules: rules)
                ?? DateInterval(start: periodDate, duration: 30 * 86_400)
        case .year:
            return LedgerBudgetCycle.year.interval(containing: periodDate, calendar: calendar, rules: rules)
                ?? DateInterval(start: periodDate, duration: 365 * 86_400)
        }
    }

    private var periodTitle: String {
        switch cycle {
        case .day:
            return periodDate.formatted(.dateTime.year().month().day())
        case .week:
            return BudgetPeriodLabel.text(periodInterval)
        case .month:
            return periodInterval.start.formatted(.dateTime.year().month())
        case .year:
            return periodInterval.start.formatted(.dateTime.year())
        }
    }

    private var bookEntriesInPeriod: [LedgerEntry] {
        store.overviewEntries
            .filter { $0.accountingDate >= periodInterval.start && $0.accountingDate < periodInterval.end }
            .sorted { $0.accountingDate > $1.accountingDate }
    }

    private var selectableEntries: [LedgerEntry] {
        store.overviewEntries.sorted {
            if $0.accountingDate != $1.accountingDate { return $0.accountingDate > $1.accountingDate }
            return $0.createdAt > $1.createdAt
        }
    }

    private var resolvedEntry: LedgerEntry? {
        if let selectedEntryID, let found = selectableEntries.first(where: { $0.id == selectedEntryID }) {
            return found
        }
        return selectableEntries.first
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    scopeControls
                    StatisticsChoicePicker(title: "导出形态", selection: $format, choices: ShareFormat.allCases) { $0.rawValue }
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)

                    formatContent
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(theme.background)
            .foregroundStyle(theme.text)
            .navigationTitle("分享与导出")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }
            .onAppear {
                if selectedEntryID == nil { selectedEntryID = selectableEntries.first?.id }
            }
            .onChange(of: scope) { resetExportArtifacts() }
            .onChange(of: cycle) { resetExportArtifacts() }
            .onChange(of: periodDate) { resetExportArtifacts() }
            .onChange(of: selectedEntryID) { resetExportArtifacts() }
            .onChange(of: store.activeBookID) {
                selectedEntryID = selectableEntries.first?.id
                resetExportArtifacts()
            }
        }
        .tint(theme.accentText)
    }

    private var scopeControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            StatisticsChoicePicker(title: "分享范围", selection: $scope, choices: ShareScope.allCases) { $0.rawValue }

            if scope == .period {
                StatisticsChoicePicker(title: "统计周期", selection: $cycle, choices: LedgerSharePeriodCycle.allCases) { $0.title }

                HStack {
                    Button { shiftPeriod(-1) } label: { Image(systemName: "chevron.left").frame(width: 40, height: 36) }
                        .accessibilityLabel("上一周期")
                    Spacer()
                    Text(periodTitle)
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                    Spacer()
                    Button { shiftPeriod(1) } label: { Image(systemName: "chevron.right").frame(width: 40, height: 36) }
                        .accessibilityLabel("下一周期")
                }
            } else {
                if selectableEntries.isEmpty {
                    Text("当前账本暂无可分享的记录。")
                        .font(.footnote)
                        .foregroundStyle(theme.muted)
                } else {
                    Picker("选择记录", selection: Binding(
                        get: { resolvedEntry?.id },
                        set: { selectedEntryID = $0 }
                    )) {
                        ForEach(selectableEntries.prefix(60)) { item in
                            Text(entryPickerTitle(item)).tag(Optional(item.id))
                        }
                    }
                    .pickerStyle(.menu)
                    if selectableEntries.count > 60 {
                        Text("当前列表仅显示最近 60 条记录，更多流水请前往搜索详情导出。")
                            .font(.caption2)
                            .foregroundStyle(theme.muted)
                    }
                }
            }
        }
        .ledgerCard()
    }

    @ViewBuilder
    private var formatContent: some View {
        switch format {
        case .receipt:
            receiptFormatSection
        case .markdown:
            markdownFormatSection
        case .excel:
            excelFormatSection
        case .image:
            imageSaveSection
        }
    }

    @ViewBuilder
    private var receiptFormatSection: some View {
        if scope == .period {
            let receipt = periodReceiptSnapshot()
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 10) {
                    StatisticsChoicePicker(title: "显示内容", selection: $receiptDisplay, choices: ReceiptDisplay.allCases) { option in
                        switch option {
                        case .all: "全部"
                        case .expense: "仅支出"
                        case .income: "仅收入"
                        }
                    }
                    TextField("小票副标题", text: $subtitle, axis: .vertical)
                        .font(.subheadline)
                        .textFieldStyle(.roundedBorder)
                    ShareLink(item: receipt, preview: SharePreview("小票 No." + receipt.number, image: Image(systemName: "receipt"))) {
                        Label("分享小票 PNG", systemImage: "square.and.arrow.up")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 40)
                    }
                    .buttonStyle(.borderedProminent)
                }
                .ledgerCard()

                ShareReceiptPaper(receipt: receipt)
                    .environment(\.colorScheme, .light)
                    .frame(maxWidth: .infinity)
            }
        } else if let entry = resolvedEntry {
            let card = singleEntrySnapshot(entry)
            VStack(alignment: .leading, spacing: 12) {
                ShareLink(item: card, preview: SharePreview(card.title, image: Image(systemName: "doc.text"))) {
                    Label("分享单条记录小票 PNG", systemImage: "square.and.arrow.up")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 40)
                }
                .buttonStyle(.borderedProminent)

                ShareSingleEntryCard(card: card)
                    .environment(\.colorScheme, .light)
                    .frame(maxWidth: .infinity)
            }
        } else {
            ContentUnavailableView("暂无可分享记录", systemImage: "doc.text")
        }
    }

    private var markdownFormatSection: some View {
        let markdown = currentMarkdownText()
        let mdFile = MarkdownShareFile(title: scope == .period ? "ApolloCost-\(periodTitle)" : "ApolloCost-Record", text: markdown)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Button {
                    UIPasteboard.general.string = markdown
                    statusMessage = "已复制 Markdown 内容"
                } label: {
                    Label("复制 Markdown", systemImage: "doc.on.doc")
                        .frame(maxWidth: .infinity, minHeight: 40)
                }
                .buttonStyle(.bordered)

                ShareLink(item: mdFile, preview: SharePreview(mdFile.title + ".md", image: Image(systemName: "doc.plaintext"))) {
                    Label("分享 .md 文件", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity, minHeight: 40)
                }
                .buttonStyle(.borderedProminent)
            }
            if let statusMessage {
                Text(statusMessage)
                    .font(.footnote)
                    .foregroundStyle(theme.accentText)
            }
            ScrollView(.horizontal) {
                Text(markdown)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .ledgerCard()
        }
    }

    private var excelFormatSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Text(scope == .period ? "导出范围：\(periodTitle)（当前账本）" : "导出范围：所选单条记录及关联凭证")
                    .font(.subheadline.weight(.semibold))
                Text("生成标准 3 表工作簿（流水 25 列 / 账户 8 列 / 账本 4 列）。完整恢复请使用「备份与恢复」中的 JSON 备份。")
                    .font(.footnote)
                    .foregroundStyle(theme.muted)
                Button {
                    generateExcel()
                } label: {
                    Label(generatedExcelURL == nil ? "生成 Excel 文件" : "重新生成 Excel 文件", systemImage: "tablecells")
                        .frame(maxWidth: .infinity, minHeight: 40)
                }
                .buttonStyle(.borderedProminent)

                if let generatedExcelURL {
                    ShareLink(item: generatedExcelURL) {
                        Label("分享或存储 Excel (.xlsx)", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity, minHeight: 40)
                    }
                    .buttonStyle(.bordered)
                }
                if let excelError {
                    Text(excelError)
                        .font(.footnote)
                        .foregroundStyle(theme.expense)
                }
            }
            .ledgerCard()
        }
    }

    private var imageSaveSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                Text("将当前\(scope == .period ? "周期小票" : "单条账单卡片")渲染为高清图片并保存至系统相册。")
                    .font(.footnote)
                    .foregroundStyle(theme.muted)
                Button {
                    saveRenderedImageToPhotos()
                } label: {
                    Label(isSavingPhoto ? "正在保存..." : "保存至本地图片", systemImage: "square.and.arrow.down")
                        .frame(maxWidth: .infinity, minHeight: 40)
                }
                .buttonStyle(.borderedProminent)
                .disabled(isSavingPhoto || (scope == .entry && resolvedEntry == nil))

                if scope == .period {
                    let receipt = periodReceiptSnapshot()
                    ShareLink(item: receipt, preview: SharePreview("小票图片", image: Image(systemName: "photo"))) {
                        Label("通过系统面板存储图片", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity, minHeight: 40)
                    }
                    .buttonStyle(.bordered)
                } else if let entry = resolvedEntry {
                    let card = singleEntrySnapshot(entry)
                    ShareLink(item: card, preview: SharePreview("账单图片", image: Image(systemName: "photo"))) {
                        Label("通过系统面板存储图片", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity, minHeight: 40)
                    }
                    .buttonStyle(.bordered)
                }

                if let statusMessage {
                    Text(statusMessage)
                        .font(.footnote)
                        .foregroundStyle(theme.accentText)
                }
            }
            .ledgerCard()

            if scope == .period {
                ShareReceiptPaper(receipt: periodReceiptSnapshot())
                    .environment(\.colorScheme, .light)
                    .frame(maxWidth: .infinity)
            } else if let entry = resolvedEntry {
                ShareSingleEntryCard(card: singleEntrySnapshot(entry))
                    .environment(\.colorScheme, .light)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private func shiftPeriod(_ step: Int) {
        let component: Calendar.Component = switch cycle {
        case .day: .day
        case .week: .weekOfYear
        case .month: .month
        case .year: .year
        }
        if let shifted = calendar.date(byAdding: component, value: step, to: periodDate) {
            periodDate = shifted
        }
    }

    private func resetExportArtifacts() {
        generatedExcelURL = nil
        excelError = nil
        statusMessage = nil
    }

    private func generateExcel() {
        excelError = nil
        do {
            if scope == .period {
                generatedExcelURL = try controller.exportExcelWorkbook(bookID: store.activeBookID, interval: periodInterval)
            } else if let entry = resolvedEntry {
                generatedExcelURL = try controller.exportExcelWorkbook(bookID: entry.bookID ?? store.activeBookID, entryID: entry.id)
            }
        } catch {
            excelError = error.localizedDescription
        }
    }

    private func saveRenderedImageToPhotos() {
        guard let image = renderCurrentCardImage() else {
            statusMessage = "图片渲染失败，请重试。"
            return
        }
        isSavingPhoto = true
        statusMessage = nil
        Task { @MainActor in
            let auth = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard auth == .authorized || auth == .limited else {
                isSavingPhoto = false
                statusMessage = "未获得相册写入权限，请在系统设置中允许访问照片或使用下方系统面板存储。"
                return
            }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.creationRequestForAsset(from: image)
                }
                isSavingPhoto = false
                statusMessage = "已保存至系统相册。"
            } catch {
                isSavingPhoto = false
                statusMessage = "保存相册失败：\(error.localizedDescription)"
            }
        }
    }

    @MainActor
    private func renderCurrentCardImage() -> UIImage? {
        if scope == .period {
            let receipt = periodReceiptSnapshot()
            let renderer = ImageRenderer(
                content: ShareReceiptPaper(receipt: receipt)
                    .frame(width: 360)
                    .environment(\.colorScheme, .light)
                    .environment(\.dynamicTypeSize, dynamicType)
            )
            renderer.scale = 2
            return renderer.uiImage
        } else if let entry = resolvedEntry {
            let card = singleEntrySnapshot(entry)
            let renderer = ImageRenderer(
                content: ShareSingleEntryCard(card: card)
                    .frame(width: 360)
                    .environment(\.colorScheme, .light)
                    .environment(\.dynamicTypeSize, dynamicType)
            )
            renderer.scale = 2
            return renderer.uiImage
        }
        return nil
    }

    private func categoryName(for entry: LedgerEntry) -> String {
        let category = entry.categoryID.flatMap { id in store.categories.first { $0.id == id } }
        return store.formattedCategoryName(
            for: category, fallbackName: entry.category.isEmpty ? entry.kind.title : entry.category, style: categoryStyle
        )
    }

    private func entryPickerTitle(_ entry: LedgerEntry) -> String {
        let title = entry.note.isEmpty ? categoryName(for: entry) : entry.note
        return "\(entry.accountingDate.formatted(.dateTime.month().day())) · \(title) · \(moneyDisplay.entryAmount(entry))"
    }

    private func currentMarkdownText() -> String {
        let bookName = store.activeBook?.name ?? "默认账本"
        let accountNames = Dictionary(uniqueKeysWithValues: store.accounts.map { ($0.id, $0.name) })
        let tagNames = Dictionary(uniqueKeysWithValues: store.tags.map { ($0.id, $0.name) })

        if scope == .period {
            let style = categoryStyle
            let categoryNames = Dictionary(uniqueKeysWithValues: store.categories.map {
                ($0.id, store.formattedCategoryName(for: $0, fallbackName: $0.name, style: style))
            })
            let totals = store.incomeExpenseStatistics(from: periodInterval.start, to: periodInterval.end, calendar: calendar)
            let balance = totals.income - totals.expense
            return LedgerShareFormatter.markdownForPeriod(
                bookName: bookName,
                periodTitle: periodTitle,
                currencyCode: store.activeBook?.currencyCode ?? "CNY",
                totals: (income: totals.income, expense: totals.expense, balance: balance),
                entries: bookEntriesInPeriod,
                accountNames: accountNames,
                categoryNames: categoryNames,
                tagNames: tagNames,
                moneyDisplay: moneyDisplay
            )
        } else if let entry = resolvedEntry {
            let accountSummary: String
            if entry.kind == .transfer {
                let from = entry.fromAccountID.map { store.accountName($0) } ?? "外部账户"
                let to = entry.toAccountID.map { store.accountName($0) } ?? "外部账户"
                accountSummary = "\(from) → \(to)"
            } else {
                accountSummary = store.accountName(entry.accountID)
            }
            let tags = entry.tagIDs.compactMap { tagNames[$0] }
            let refunded = entry.kind == .expense ? store.refundedMinor(for: entry.id) : 0
            return LedgerShareFormatter.markdownForEntry(
                entry,
                bookName: bookName,
                accountSummary: accountSummary,
                categoryName: categoryName(for: entry),
                tagNames: tags,
                refundedMinor: refunded,
                moneyDisplay: moneyDisplay
            )
        }
        return "# \(bookName)\n\n暂无可导出内容。"
    }

    private func periodReceiptSnapshot() -> ShareReceiptImage {
        let summary = store.receiptSummary(in: periodInterval, display: receiptDisplay, calendar: calendar)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyyMMddHHmmss"
        let number = formatter.string(from: periodInterval.start)
        return ShareReceiptImage(
            book: store.activeBook?.name ?? "",
            periodTitle: periodTitle,
            number: number,
            subtitle: subtitle,
            lines: summary.lines.map { line in
                ShareReceiptImage.Line(
                    id: line.id,
                    name: line.kind.title + " · " + line.name,
                    count: String(line.count),
                    amount: moneyDisplay.direction(line.kind == .expense ? "-" : "+", amount: moneyDisplay.aggregateAmount(line.amountMinor))
                )
            },
            count: String(summary.recordCount),
            expense: moneyDisplay.aggregateAmount(summary.expenseMinor),
            income: moneyDisplay.aggregateAmount(summary.incomeMinor),
            balance: moneyDisplay.aggregateAmount(summary.balanceMinor),
            dynamicType: dynamicType
        )
    }

    private func singleEntrySnapshot(_ entry: LedgerEntry) -> ShareSingleEntrySnapshot {
        let accountSummary: String
        if entry.kind == .transfer {
            let from = entry.fromAccountID.map { store.accountName($0) } ?? "外部账户"
            let to = entry.toAccountID.map { store.accountName($0) } ?? "外部账户"
            accountSummary = "\(from) → \(to)"
        } else {
            accountSummary = store.accountName(entry.accountID)
        }
        let refunded = entry.kind == .expense ? store.refundedMinor(for: entry.id) : 0
        return ShareSingleEntrySnapshot(
            id: entry.id.uuidString,
            title: categoryName(for: entry),
            kindTitle: entry.kind.title,
            amountText: moneyDisplay.entryAmount(entry),
            bookName: store.activeBook?.name ?? "默认账本",
            accountSummary: accountSummary,
            dateText: entry.accountingDate.formatted(date: .abbreviated, time: .shortened),
            note: entry.note,
            refundedText: refunded > 0 ? moneyDisplay.amount(refunded) : nil,
            palette: theme.palette,
            dynamicType: dynamicType
        )
    }
}

private struct MarkdownShareFile: Transferable {
    let title: String
    let text: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .plainText) { file in
            Data(file.text.utf8)
        }
        .suggestedFileName { $0.title.replacingOccurrences(of: "/", with: "-") + ".md" }
    }
}

private struct ShareReceiptImage: Transferable {
    struct Line: Identifiable, Sendable {
        let id, name, count, amount: String
    }

    let book, periodTitle, number, subtitle: String
    let lines: [Line]
    let count, expense, income, balance: String
    let dynamicType: DynamicTypeSize

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { receipt in
            try await MainActor.run {
                let renderer = ImageRenderer(
                    content: ShareReceiptPaper(receipt: receipt)
                        .frame(width: 360)
                        .environment(\.colorScheme, .light)
                        .environment(\.dynamicTypeSize, receipt.dynamicType)
                )
                renderer.scale = 2
                guard let data = renderer.uiImage?.pngData() else { throw CocoaError(.fileWriteUnknown) }
                return data
            }
        }
        .suggestedFileName { "ApolloCost-\($0.number).png" }
    }
}

private struct ShareSingleEntrySnapshot: Transferable {
    let id: String
    let title: String
    let kindTitle: String
    let amountText: String
    let bookName: String
    let accountSummary: String
    let dateText: String
    let note: String
    let refundedText: String?
    let palette: LedgerPalette
    let dynamicType: DynamicTypeSize

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { card in
            try await MainActor.run {
                let renderer = ImageRenderer(
                    content: ShareSingleEntryCard(card: card)
                        .frame(width: 360)
                        .environment(\.colorScheme, .light)
                        .environment(\.dynamicTypeSize, card.dynamicType)
                )
                renderer.scale = 2
                guard let data = renderer.uiImage?.pngData() else { throw CocoaError(.fileWriteUnknown) }
                return data
            }
        }
        .suggestedFileName { "ApolloCost-Record-\($0.id.prefix(8)).png" }
    }
}

private struct ShareReceiptPaper: View {
    let receipt: ShareReceiptImage

    var body: some View {
        VStack(spacing: 8) {
            Text("ApolloCost 记账").font(.title3.bold())
            if !receipt.subtitle.isEmpty {
                Text(receipt.subtitle).multilineTextAlignment(.center)
            }
            dashedRule
            row("账本", receipt.book)
            row("统计周期", receipt.periodTitle)
            row("小票单号", "No." + receipt.number)
            dashedRule
            if receipt.lines.isEmpty {
                Text("当前周期暂无符合条件的记录").foregroundStyle(.black.opacity(0.65))
            }
            ForEach(receipt.lines) { line in
                VStack(alignment: .leading, spacing: 4) {
                    row(line.name, line.amount)
                    Text(line.count + " 笔").monospacedDigit().foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            dashedRule
            row("记账笔数", receipt.count)
            row("支出合计", receipt.expense)
            row("收入合计", receipt.income)
            row("结余", receipt.balance, highlight: true)
        }
        .font(.subheadline)
        .foregroundStyle(.black)
        .padding(19)
        .frame(maxWidth: 420)
        .background(.white, in: RoundedRectangle(cornerRadius: 22))
    }

    private var dashedRule: some View {
        Canvas { context, size in
            var path = Path()
            path.move(to: CGPoint(x: 0, y: 0.5))
            path.addLine(to: CGPoint(x: size.width, y: 0.5))
            context.stroke(path, with: .color(.black.opacity(0.6)), style: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
        }
        .frame(height: 1)
        .accessibilityHidden(true)
    }

    private func row(_ label: String, _ value: String, highlight: Bool = false) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                Text(label).fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 8)
                if highlight {
                    Text(value).ledgerHero(26).monospacedDigit().fixedSize(horizontal: true, vertical: false)
                } else {
                    Text(value).monospacedDigit().fixedSize(horizontal: true, vertical: false)
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(label)
                if highlight {
                    Text(value).ledgerHero(26).monospacedDigit()
                } else {
                    Text(value).monospacedDigit()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct ShareSingleEntryCard: View {
    let card: ShareSingleEntrySnapshot
    // The preview and standalone PNG both use white paper.
    private var theme: LedgerTheme { LedgerTheme(palette: card.palette, dark: false, mode: .redExpense) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("ApolloCost 账单凭证").font(.caption.weight(.semibold)).foregroundStyle(theme.muted)
                Spacer()
                Text(card.kindTitle).font(.caption.bold())
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Color.black.opacity(0.06), in: Capsule())
            }
            Text(card.title).font(.headline)
            Text(card.amountText).ledgerHero(32).monospacedDigit()
            Divider()
            detailRow("所属账本", card.bookName)
            detailRow("账户", card.accountSummary)
            detailRow("记账时间", card.dateText)
            if let refundedText = card.refundedText {
                detailRow("已退金额", refundedText)
            }
            if !card.note.isEmpty {
                detailRow("备注", card.note)
            }
        }
        .foregroundStyle(.black)
        .padding(20)
        .frame(maxWidth: 420, alignment: .leading)
        .background(.white, in: RoundedRectangle(cornerRadius: 22))
    }

    private func detailRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(label).foregroundStyle(theme.muted)
            Spacer(minLength: 12)
            Text(value).multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
    }
}
