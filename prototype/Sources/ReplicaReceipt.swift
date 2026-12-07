import SwiftUI
import AppKit

@MainActor private final class ReplicaReceiptState: ObservableObject {
    @Published var date = Date()
    @Published var display = ReceiptDisplay.all
    @Published var categoryID: UUID?
    @Published var subtitle = "不止记账，更是生活方式"
    @Published var showsDate = false
    @Published var showsSubtitle = false
    @Published var pendingDate = Date()
    @Published var bookSwitchError: String?
}

struct ReplicaReceiptView: View {
    @ObservedObject var store: LedgerStore
    let close: () -> Void
    @StateObject private var state = ReplicaReceiptState()
    @StateObject private var clockPreferences = LedgerClockPreferences()
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    private var summary: LedgerReceiptSummary { store.receiptSummary(for: state.date, display: state.display, categoryID: state.categoryID) }
    private var number: String { let f = DateFormatter(); f.dateFormat = "yyyyMMddHHmmss"; return f.string(from: state.date) }
    private var categoryName: String { store.categories.first { $0.id == state.categoryID }?.name ?? "全部分类" }
    private var eligibleCategories: [LedgerCategory] {
        store.categories.filter { !$0.isArchived && [.expense, .income].contains($0.kind) && (state.display == .all || $0.kind == (state.display == .expense ? .expense : .income)) }.sorted { $0.sortOrder < $1.sortOrder }
    }
    var body: some View {
        GeometryReader { geometry in
        ZStack {
            Color.black.opacity(0.50).contentShape(Rectangle()).onTapGesture(perform: close)
            ScrollView(.vertical) {
            VStack(spacing: 16) {
                paper
                ReplicaReceiptShareButton {
                    let renderer = ImageRenderer(content: paper.environment(\.colorScheme, .light).environment(\.ledgerMoneyDisplay, moneyDisplay))
                    renderer.scale = 2
                    return renderer.nsImage
                }.frame(width: 116, height: 37)
            }.padding(.vertical, 16).frame(maxWidth: .infinity, minHeight: geometry.size.height - 32)
                .background(Color.clear.contentShape(Rectangle()).onTapGesture(perform: close))
                .padding(.top, 32)
            }.scrollIndicators(.hidden)
                .disabled(state.showsDate || state.showsSubtitle)
                .accessibilityHidden(state.showsDate || state.showsSubtitle)
            if state.showsDate || state.showsSubtitle {
                Color.black.opacity(0.22).contentShape(Rectangle()).onTapGesture { state.showsDate = false; state.showsSubtitle = false }
                if state.showsDate {
                    ReplicaDatePanel(date: $state.pendingDate, close: { state.showsDate = false }, confirm: { state.date = state.pendingDate; state.showsDate = false })
                } else {
                    ReplicaRemarkPanel(title: "编辑副标题", text: state.subtitle, close: { state.showsSubtitle = false }, confirm: { state.subtitle = $0; state.showsSubtitle = false; return nil })
                }
            }
        }
        }.environment(\.colorScheme, .light).onExitCommand { if state.showsDate || state.showsSubtitle { state.showsDate = false; state.showsSubtitle = false } else { close() } }
    }
    private var paper: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                bookMenu
                RecordSettingsMenu { closeMenu in
                    ForEach(ReceiptDisplay.allCases) { display in Button(display.menuTitle) { closeMenu(); state.display = display; state.categoryID = nil } }
                } label: { chip(state.display.buttonTitle) }
                RecordSettingsMenu { closeMenu in
                    ScrollView { VStack(alignment: .leading, spacing: 0) { Button("全部分类") { closeMenu(); state.categoryID = nil }; ForEach(eligibleCategories) { category in Button(category.name) { closeMenu(); state.categoryID = category.id } } } }.frame(maxHeight: 360)
                } label: { chip(categoryName) }
                Spacer(minLength: 0)
            }.frame(height: 19).padding(.top, 14).padding(.horizontal, -7)
            HStack(spacing: 2) { Text("iCost").font(.custom("Quicksand-Bold", size: 18)); Text("记账").font(.system(size: 18, weight: .bold)) }.frame(height: 24).padding(.top, 16).offset(y: -2)
            Button { state.showsSubtitle = true } label: { HStack(spacing: 2) { Text(state.subtitle).font(.system(size: 12)); Image(systemName: "pencil.line").font(.system(size: 11)).foregroundStyle(.secondary) } }.buttonStyle(.plain).frame(height: 15).padding(.top, 5).offset(y: -3).accessibilityLabel("编辑副标题")
            rule.padding(.top, 10).padding(.bottom, 10)
            HStack {
                Text("小票日期：")
                Spacer(minLength: 0)
                Button {
                    state.pendingDate = state.date
                    state.showsDate = true
                } label: {
                    HStack(spacing: 3) {
                        Text(dateText)
                            .font(.system(size: 12, design: .rounded))
                            .monospacedDigit()
                            .tracking(0.25)
                        Image(systemName: "pencil.line").font(.system(size: 10))
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("小票日期，" + dateText)
            }.frame(height: 20).offset(y: -2)
            HStack { Text("小票单号："); Spacer(minLength: 0); Text("No." + number).font(.system(size: 12, design: .rounded)) }.frame(height: 20)
            rule.padding(.top, 8).padding(.bottom, 10)
            tableRow("分类", count: "笔数", amount: "金额").fontWeight(.bold)
            ForEach(summary.lines) { line in
                tableRow(line.name, count: String(line.count), amount: moneyDisplay.direction(line.kind == .expense ? "-" : "+", amount: moneyDisplay.aggregateAmount(line.amountMinor)))
            }
            rule.padding(.top, 10).padding(.bottom, 10)
            summaryRow("记账笔数：", String(summary.recordCount))
            summaryRow("支出合计：", money(summary.expenseMinor))
            summaryRow("收入合计：", money(summary.incomeMinor))
            summaryRow("结余：", money(summary.balanceMinor)).fontWeight(.bold).padding(.top, 8)
            ReplicaReceiptStripes().frame(width: 164.5, height: 19.5).padding(.top, 16)
            Text("*" + number + "*").font(.system(size: 10, weight: .medium, design: .monospaced)).tracking(1).frame(height: 11).padding(.top, 4).padding(.bottom, 17)
        }.font(.system(size: 12)).foregroundStyle(.black).padding(.horizontal, 19).frame(width: 292)
            .background(.white, in: RoundedRectangle(cornerRadius: 22)).contentShape(RoundedRectangle(cornerRadius: 22)).onTapGesture { }
    }
    private var bookMenu: some View {
        RecordSettingsMenu { closeMenu in
            VStack(alignment: .leading, spacing: 0) {
                ForEach(store.books.filter { !$0.isArchived }) { book in
                    Button(book.name) {
                        store.selectBook(book.id)
                        guard store.activeBookID == book.id else {
                            state.bookSwitchError = store.storageMessage ?? "本次账本未能切换，请稍后重试。"
                            return
                        }
                        state.categoryID = nil
                        closeMenu()
                    }
                }
                if let error = state.bookSwitchError {
                    Text(error)
                        .font(.system(size: 11))
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 250, alignment: .leading)
                        .padding(10)
                }
            }
            .onDisappear { state.bookSwitchError = nil }
        } label: {
            chip(store.activeBook?.name ?? "账本")
        }
    }
    private var dateText: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: state.date) + " " + LedgerClockDisplay.clock(state.date, uses24Hours: clockPreferences.uses24Hours)
    }
    private var rule: some View { Path { p in p.move(to: .zero); p.addLine(to: CGPoint(x: 254, y: 0)) }.stroke(Color.black.opacity(0.6), style: StrokeStyle(lineWidth: 0.5, dash: [3, 3])).frame(height: 0.5) }
    private func chip(_ text: String) -> some View { HStack(spacing: 3) { Text(text).lineLimit(1); Image(systemName: "chevron.down").font(.system(size: 7, weight: .medium)) }.font(.system(size: 9.5, weight: .medium)).foregroundStyle(Color(white: 0.34)).padding(.horizontal, 5.5).frame(height: 19).background(Color(white: 0.95), in: Capsule()) }
    private func tableRow(_ title: String, count: String, amount: String) -> some View {
        HStack(spacing: 0) {
            Text(title).frame(maxWidth: .infinity, alignment: .leading)
            Text(count).frame(width: 45)
            Text(amount).lineLimit(1).minimumScaleFactor(0.4).frame(width: 84, alignment: .trailing)
        }.frame(height: 20)
    }
    private func summaryRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).fixedSize()
            Spacer()
            Text(value).lineLimit(1).minimumScaleFactor(0.4)
        }.frame(height: 20)
    }
    private func money(_ amount: Decimal) -> String { moneyDisplay.aggregateAmount(amount) }
}

private struct ReplicaReceiptStripes: View {
    // Reference SimpleBarcodeView uses the same decorative bars for different IDs.
    private let stripes: [(CGFloat, CGFloat)] = [(29,5),(41,3),(51,6),(63,4),(73,4),(84,5),(96,4),(106,6),(118,6),(131,3),(141,3),(151,6),(163,6),(176,3),(186,3),(196,5),(208,3),(218,6),(231,5),(243,3),(253,5),(265,4),(275,4),(286,5),(298,3),(308,6),(320,4),(331,5),(343,5),(355,3)]
    var body: some View { Canvas { context, size in for (x, width) in stripes { context.fill(Path(CGRect(x: (x - 29) / 2, y: 0, width: width / 2, height: size.height)), with: .color(.black)) } }.accessibilityHidden(true) }
}

private struct ReplicaReceiptShareButton: NSViewRepresentable {
    var image: @MainActor () -> NSImage?
    func makeCoordinator() -> Coordinator { Coordinator(image: image) }
    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(title: "分享", target: context.coordinator, action: #selector(Coordinator.share(_:)))
        button.isBordered = false; button.wantsLayer = true; button.layer?.backgroundColor = NSColor.white.cgColor; button.layer?.cornerRadius = 18.5
        button.font = .systemFont(ofSize: 12, weight: .medium); button.contentTintColor = .black
        button.setAccessibilityLabel("分享小票"); return button
    }
    func updateNSView(_ button: NSButton, context: Context) { context.coordinator.image = image }
    @MainActor final class Coordinator: NSObject {
        var image: @MainActor () -> NSImage?
        private var picker: NSSharingServicePicker?
        init(image: @escaping @MainActor () -> NSImage?) { self.image = image }
        @objc func share(_ button: NSButton) {
            guard let image = image() else { return }
            let picker = NSSharingServicePicker(items: [image]); self.picker = picker
            picker.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
    }
}
