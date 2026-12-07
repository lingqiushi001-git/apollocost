import SwiftUI
import Combine

@MainActor final class ReplicaScreenshotPreviewState: ObservableObject {
    @Published var showsRecognizedText = false
    @Published var isManualEntry = false
    @Published var kind: EntryKind?
    @Published var currency: String?
    @Published var categoryID: UUID?
    @Published var accountID: UUID?
    @Published var rate = ""
    @Published var validated: LedgerScreenshotRowPreview?
    @Published var confirmsSimilarBill = false
    @Published var error: String?
    @Published var amount: String
    @Published var date: String

    init(candidate: LedgerScreenshotBillCandidate?, usesEnglish: Bool = false, accountID: UUID? = nil) {
        self.accountID = accountID
        kind = candidate.flatMap { record in EntryKind.recordableCases.first { $0.title == record.kind } }
        currency = candidate?.currencyCode
        amount = candidate?.amountText ?? ""
        date = candidate?.previewDate(usesEnglish: usesEnglish) ?? ""
    }
}

/// Presentation-only choices. The host owns selection, image access and parsing.
struct ReplicaScreenshotImportChoice: Identifiable, Hashable {
    let id: UUID
    let name: String
}

struct ReplicaScreenshotImportView: View {
    @Environment(\.ledgerInterfaceText) private var interface
    let books: [ReplicaScreenshotImportChoice]
    let selectedBookID: UUID?
    let accounts: [ReplicaScreenshotImportChoice]
    let selectedAccountID: UUID?
    let selectedImageCount: Int
    let isParsing: Bool
    var hasPreview = false
    var parsedImageCount = 0
    let error: String?
    let onChooseImages: () -> Void
    let onChooseBook: () -> Void
    let onChooseAccount: () -> Void
    let onParse: () -> Void
    let onClose: () -> Void
    var onShowTutorial: (() -> Void)? = nil
    /// Additional host validation; this component does not infer accounting requirements.
    var isParseEnabled = true
    var embedded = false

    @Environment(\.colorScheme) private var colorScheme

    private var palette: ReplicaScreenshotImportPalette {
        ReplicaScreenshotImportPalette(colorScheme: colorScheme)
    }

    private var selectedBook: ReplicaScreenshotImportChoice? {
        books.first { $0.id == selectedBookID }
    }

    private var selectedAccount: ReplicaScreenshotImportChoice? {
        accounts.first { $0.id == selectedAccountID }
    }

    private var canParse: Bool {
        isParseEnabled && selectedImageCount > 0 && selectedBook != nil && !isParsing
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    imageSelection
                    tutorial
                        .offset(y: -1)
                        .padding(.top, 12)
                        .padding(.bottom, 11.5)
                    bookSelection
                    accountSelection
                        .padding(.top, 15.5)
                    Text(interface["在本机识别截图，核对账单后可确认导入。"])
                        .font(.system(size: 11))
                        .foregroundStyle(palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                    if let error, !error.isEmpty {
                        Text(interface[error])
                            .font(.system(size: 12))
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 14)
                            .accessibilityLabel(interface.format("解析提示：%@", interface[error]))
                    }
                }
                .padding(.horizontal, 15)
                .padding(.top, 8)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(minWidth: embedded ? 0 : 980, minHeight: embedded ? 0 : 680)
        .frame(maxWidth: embedded ? .infinity : nil, maxHeight: embedded ? .infinity : nil)
        .background(palette.page)
        .overlay(alignment: .topLeading) {
            if isParsing {
                processingIndicator
                    .padding(.leading, 24)
                    .padding(.top, 32)
                    .allowsHitTesting(false)
            }
        }
        .onExitCommand(perform: onClose)
    }

    private var header: some View {
        HStack(spacing: 0) {
            if embedded { Color.clear.frame(width: 34, height: 34) } else {
            Button(action: onClose) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .medium))
                    .frame(width: 28, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(interface["返回"])
            .opacity(embedded ? 0 : 1).allowsHitTesting(!embedded).accessibilityHidden(embedded)
            }
            Text(embedded ? "" : interface["截图导入"])
                .font(.system(size: 14, weight: .semibold))
                .padding(.leading, 4)
            Spacer(minLength: 20)
            Button(action: onParse) {
                Text(hasPreview ? interface["查看预览"] : interface["解析"])
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(canParse ? Color.blue : palette.secondary)
                    .frame(minWidth: 44, minHeight: 34, alignment: .trailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canParse)
            .accessibilityLabel(hasPreview ? interface["查看解析预览"] : interface["解析所选截图"])
            .accessibilityHint(interface["解析只生成预览，确认导入后才写入账本"])
        }
        .foregroundStyle(palette.primary)
        .padding(.horizontal, 15)
        .frame(height: 46)
        .background(palette.card)
    }

    private var imageSelection: some View {
        Button(action: onChooseImages) {
            VStack(spacing: 0) {
                ZStack {
                    Circle()
                        .fill(selectedImageCount > 0 ? Color.blue : Color.clear)
                    Circle()
                        .strokeBorder(Color.blue, lineWidth: 1.5)
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(selectedImageCount > 0 ? Color.white : Color.blue)
                }
                .frame(width: 26, height: 26)
                .padding(.bottom, 9)

                Text(selectedImageCount > 0 ? selectedImagesTitle : interface["点击选择图片"])
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.primary)
                    .padding(.bottom, 5)
                Text(interface["支持本机 PNG 或 JPEG 图片"])
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.support)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 101)
            .background(palette.card, in: RoundedRectangle(cornerRadius: 20))
            .contentShape(RoundedRectangle(cornerRadius: 20))
        }
        .buttonStyle(.plain)
        .disabled(isParsing)
        .accessibilityLabel(selectedImageCount > 0 ? interface.format("%@，更换图片", selectedImagesTitle) : interface["点击选择图片"])
        .accessibilityHint(interface["仅选择待识别图片，解析后仍需核对"])
    }

    private var selectedImagesTitle: String {
        if selectedImageCount == 1 { return interface["已选择1张图片"] }
        return interface.format("已选择%@张图片", String(selectedImageCount))
    }

    private var tutorial: some View {
        Button { onShowTutorial?() } label: {
            (Text(interface["点击查看"]).foregroundColor(palette.tutorialPrefix)
             + Text(interface["支付宝/微信/云闪付截图教程 →"]).foregroundColor(.blue))
                .font(.system(size: 10.5, weight: .medium))
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
        .disabled(isParsing || onShowTutorial == nil)
        .accessibilityLabel(interface["查看支付宝、微信、云闪付截图教程"])
        .accessibilityHint(onShowTutorial == nil ? interface["截图教程尚未接入"] : interface["打开截图教程"])
        .help(onShowTutorial == nil ? interface["截图教程尚未接入"] : interface["查看截图教程"])
    }

    private var bookSelection: some View {
        Button(action: onChooseBook) {
            selectionRow(title: interface["入账账本"], value: selectedBook?.name ?? interface["点击选择"])
        }
        .buttonStyle(.plain)
        .disabled(isParsing || books.isEmpty)
        .accessibilityLabel([interface["入账账本"], selectedBook?.name ?? interface["点击选择"]].joined(separator: ", "))
    }

    private var accountSelection: some View {
        Button(action: onChooseAccount) {
            selectionRow(title: interface["关联账户"], value: selectedAccount?.name ?? interface["点击选择"])
        }
        .buttonStyle(.plain)
        .disabled(isParsing)
        .accessibilityLabel([interface["关联账户"], selectedAccount?.name ?? interface["点击选择"]].joined(separator: ", "))
    }

    private func selectionRow(title: String, value: String) -> some View {
        HStack(spacing: 3) {
            Text(title)
                .font(.system(size: 14))
                .foregroundStyle(palette.primary)
            Spacer(minLength: 20)
            Text(value)
                .font(.system(size: 13))
                .foregroundStyle(palette.secondary)
                .lineLimit(1)
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(palette.support)
        }
        .padding(.leading, 16)
        .padding(.trailing, 12)
        .frame(maxWidth: .infinity)
        .frame(height: 38.5)
        .background(palette.card, in: Capsule())
        .contentShape(Capsule())
    }

    private var processingIndicator: some View {
        HStack(spacing: 16) {
            ProgressView()
                .controlSize(.small)
            Text(selectedImageCount > 1 ? interface.format("解析中（%@/%@）", String(parsedImageCount), String(selectedImageCount)) : interface["解析中"])
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(palette.tutorialPrefix)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(palette.card.opacity(0.96), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(interface["正在解析截图，请稍候"])
    }
}

struct ReplicaScreenshotImportPreviewView: View {
    @Environment(\.ledgerInterfaceText) private var interface
    let recognizedTextLines: [String]
    let candidate: LedgerScreenshotBillCandidate?
    let bookName: String?
    let reviewIssue: String?
    let allowsManualEntry: Bool
    let accountsForCurrency: (String) -> [LedgerAccount]
    let categoriesForKind: (EntryKind) -> [LedgerCategory]
    let validate: (EntryKind, String, UUID, UUID, String, String, String) throws -> LedgerScreenshotRowPreview
    let commit: (LedgerScreenshotRowPreview, Bool) throws -> Void
    let onClose: () -> Void
    let statusTitle: String
    let statusMessage: String?
    let onRetry: (() -> Void)?
    @ObservedObject var state: ReplicaScreenshotPreviewState

    @Environment(\.colorScheme) private var colorScheme
    private var commitExplanation: String { interface["请核对识别结果并校验账单，再确认入账。"] }

    private var palette: ReplicaScreenshotImportPalette {
        ReplicaScreenshotImportPalette(colorScheme: colorScheme)
    }

    var body: some View {
        ZStack(alignment: .top) {
            palette.page
            if candidate != nil || state.isManualEntry {
                billReview.padding(.horizontal, 28).padding(.top, 72)
            } else {
                VStack(spacing: 10) {
                    Text(statusTitle).font(.system(size: 15, weight: .semibold))
                    if let message = reviewIssue ?? statusMessage {
                        Text(message).font(.system(size: 12)).foregroundStyle(palette.secondary)
                            .multilineTextAlignment(.center).frame(maxWidth: 360)
                    }
                    if allowsManualEntry && reviewIssue == nil {
                        Button(interface["手动补录一笔"]) { state.isManualEntry = true }
                    }
                    if let onRetry { Button(interface["重试此图"], action: onRetry) }
                }.foregroundStyle(palette.primary).position(x: 308, y: 286)
            }
            if !recognizedTextLines.isEmpty {
                VStack {
                    Spacer()
                    Button(interface["识别文字"]) { state.showsRecognizedText = true }
                        .buttonStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(.blue)
                        .accessibilityLabel(interface["检查识别文字，不是账单列表"])
                        .padding(.bottom, 20)
                }
            }
            previewHeader
        }
        .frame(width: 616, height: 616)
        .allowsHitTesting(!state.showsRecognizedText)
        .accessibilityHidden(state.showsRecognizedText)
        .overlay {
            if state.showsRecognizedText {
                ZStack {
                    Color.black.opacity(0.25).contentShape(Rectangle())
                        .onTapGesture { state.showsRecognizedText = false }
                    recognizedTextInspection
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(palette.border, lineWidth: 0.5))
                }
            }
        }
        .background(ReplicaModalEscapeGuard(active: true, cancel: handleEscape))
        .onExitCommand(perform: handleEscape)
        .onDisappear(perform: clearValidation)
    }

    private func handleEscape() {
        if state.showsRecognizedText { state.showsRecognizedText = false }
        else { onClose() }
    }

    private var billReview: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(interface[state.isManualEntry ? "手动补录一笔" : "待核对账单"]).font(.headline)
                Spacer()
                if let candidate {
                    Text(interface[candidate.kind] + " · " + candidate.currencyCode).font(.headline)
                }
            }
            if state.isManualEntry {
                Text(interface["请对照截图填写完整日期、账单类型、币种和金额。每张无法识别的截图可手动补录一笔。"])
                    .font(.footnote).foregroundStyle(palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 20) {
                    Picker(interface["账单类型"], selection: $state.kind) {
                        Text(interface["请选择"]).tag(EntryKind?.none)
                        Text(interface["支出"]).tag(Optional(EntryKind.expense))
                        Text(interface["收入"]).tag(Optional(EntryKind.income))
                    }
                    Picker(interface["账单币种"], selection: $state.currency) {
                        Text(interface["请选择"]).tag(String?.none)
                        ForEach(LedgerCurrency.codes, id: \.self) { code in Text(code).tag(Optional(code)) }
                    }
                }
            }
            HStack {
                Text(interface["原币金额"])
                TextField(interface["原币金额"], text: $state.amount).labelsHidden().frame(width: 106)
                if let currency = state.currency { Text(currency).foregroundStyle(.secondary) }
                Spacer()
            }
            HStack {
                Text(interface["账单日期"])
                TextField(interface["账单日期"], text: $state.date).labelsHidden().frame(width: 218)
                    .help(interface["日期格式为 yyyy年MM月dd日 HH:mm:ss"])
                Spacer()
            }
            if let bookName { Text(bookName).foregroundStyle(.secondary) }
            if let issue = destinationError {
                Text(issue).foregroundStyle(.secondary)
            } else if let kind = state.kind, let currency = state.currency {
                entryControls(currency: currency, accounts: accountsForCurrency(currency), categories: categoriesForKind(kind))
            }
            if let error = state.error { Text(interface[error]).foregroundStyle(.red) }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.card, in: RoundedRectangle(cornerRadius: 14))
        .onChange(of: state.accountID) { _ in clearValidation() }
        .onChange(of: state.categoryID) { _ in clearValidation() }
        .onChange(of: state.amount) { _ in clearValidation() }
        .onChange(of: state.date) { _ in clearValidation() }
        .onChange(of: state.rate) { _ in clearValidation() }
        .onChange(of: state.kind) { _ in
            state.categoryID = nil
            clearValidation()
        }
        .onChange(of: state.currency) { _ in
            state.accountID = nil
            state.rate = ""
            clearValidation()
        }
    }

    private var destinationError: String? {
        if let reviewIssue { return reviewIssue }
        guard let kind = state.kind, let currency = state.currency else { return nil }
        guard LedgerCurrency.codes.contains(currency) else { return interface["此币种只支持人工查看。"] }
        guard !accountsForCurrency(currency).isEmpty else { return interface["当前账本没有与账单币种相同的可用账户。"] }
        guard !categoriesForKind(kind).isEmpty else { return interface["当前账本没有可用的一级分类。"] }
        return nil
    }

    private func entryControls(currency: String, accounts: [LedgerAccount], categories: [LedgerCategory]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker(interface["截图记账账户"], selection: $state.accountID) {
                Text(interface["选择账户"]).tag(UUID?.none)
                ForEach(accounts) { account in
                    Text(account.name + " · " + account.currencyCode).tag(Optional(account.id))
                }
            }
            if currency != "CNY" {
                HStack {
                    Text(interface["每单位原币折合人民币"])
                    TextField(interface["每单位原币折合人民币"], text: $state.rate).labelsHidden().frame(width: 106)
                    Spacer()
                }
                Text(interface["汇率未知时可暂不确认。"]).font(.footnote).foregroundStyle(.secondary)
            }
            HStack {
                Picker(interface["一级分类"], selection: $state.categoryID) {
                    Text(interface["选择分类"]).tag(UUID?.none)
                    ForEach(categories) { category in
                        Text(category.name).tag(Optional(category.id))
                    }
                }
                Button(interface["校验账单"], action: validateBill)
                    .disabled(state.accountID == nil || state.categoryID == nil)
            }
            if let validated = state.validated {
                if validated.needsSimilarBillConfirmation {
                    Toggle(interface["我已核对，这是一笔独立交易"], isOn: $state.confirmsSimilarBill)
                    Text(interface["账本中已有相同账单。请核对交易后再导入。"])
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    Text(interface["已通过校验，可确认导入。"]).foregroundStyle(.secondary)
                }
                if currency != "CNY" {
                    Text(interface["人民币记账金额"] + " " + Money.display(validated.entry.amountMinor))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func clearValidation() {
        state.validated = nil
        state.confirmsSimilarBill = false
        state.error = nil
    }

    private func validateBill() {
        guard let kind = state.kind, let currency = state.currency,
              let accountID = state.accountID, let categoryID = state.categoryID else { return }
        clearValidation()
        do { state.validated = try validate(kind, currency, accountID, categoryID, state.amount, state.date, state.rate) }
        catch { state.error = error.localizedDescription }
    }

    private func commitBill() {
        guard let validated = state.validated, canCommitBill else { return }
        let confirmsSimilarBill = state.confirmsSimilarBill
        clearValidation()
        do { try commit(validated, confirmsSimilarBill) }
        catch { state.error = error.localizedDescription }
    }

    private var canCommitBill: Bool {
        guard let validated = state.validated, destinationError == nil else { return false }
        return !validated.needsSimilarBillConfirmation || state.confirmsSimilarBill
    }

    private var recognizedTextInspection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(interface["识别文字"])
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Button(interface["关闭"]) { state.showsRecognizedText = false }
                    .buttonStyle(.plain)
                    .foregroundStyle(.blue)
                        .accessibilityLabel(interface["关闭识别文字，返回解析预览"])
            }
            Text(interface.format("以下为原始识别文字。%@", commitExplanation))
                .font(.system(size: 11))
                .foregroundStyle(palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                Text(recognizedTextLines.joined(separator: "\n"))
                    .font(.system(size: 13))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .foregroundStyle(palette.primary)
        .padding(20)
        .frame(width: 480, height: 360)
        .background(palette.page)
    }

    private var previewHeader: some View {
        ZStack {
            Text(interface["解析预览"])
                .font(.system(size: 13, weight: .semibold))
            HStack {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 18, weight: .light))
                        .frame(width: 34, height: 34)
                        .background(palette.card, in: Circle())
                        .overlay(Circle().strokeBorder(palette.border, lineWidth: 0.5))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(interface["关闭解析预览"])
                Spacer()
                Button(action: commitBill) {
                    Text(interface["确定导入"])
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: interface.usesEnglish ? 116 : 76, height: 34.5)
                        .background(palette.card, in: Capsule())
                        .overlay(Capsule().strokeBorder(palette.border, lineWidth: 0.5))
                }
                .buttonStyle(.plain)
                .disabled(!canCommitBill)
                .accessibilityLabel(interface["确定导入"])
                .accessibilityHint(commitExplanation)
                .help(commitExplanation)
            }
        }
        .foregroundStyle(palette.primary)
        .padding(.horizontal, 8)
        .frame(height: 50)
        .background(palette.page)
    }
}

private struct ReplicaScreenshotImportPalette {
    let colorScheme: ColorScheme
    private var isDark: Bool { colorScheme == .dark }

    // Dark values match the bounded saved-image reference approximately. Light
    // follows the existing app palette; no source-light screenshot was measured.
    var page: Color { Color(white: isDark ? 17.0 / 255 : 0.957) }
    var card: Color { Color(white: isDark ? 28.0 / 255 : 1) }
    var primary: Color { isDark ? .white : .black }
    var secondary: Color { Color(white: isDark ? 128.0 / 255 : 0.45) }
    var support: Color { Color(white: isDark ? 100.0 / 255 : 0.42) }
    var tutorialPrefix: Color { Color(white: isDark ? 170.0 / 255 : 0.4) }
    var empty: Color { Color(white: isDark ? 100.0 / 255 : 0.48) }
    var border: Color { isDark ? .white.opacity(0.12) : .black.opacity(0.18) }
}
