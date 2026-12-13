import SwiftUI

@MainActor private final class RefundIncomeRowState: ObservableObject {
    @Published var selectedDetail: LedgerSearchEntryIdentity?
}

@MainActor private final class RefundIncomeDetailState: ObservableObject {
    @Published var confirmsDelete = false
    @Published var error: String?
    @Published var editsNote = false
}

struct ReplicaRefundIncomeRow: View {
    @ObservedObject var store: LedgerStore
    let source: LedgerRefundIncomePortion
    var grouped = false
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @Environment(\.ledgerAppearance) private var appearance
    @StateObject private var state = RefundIncomeRowState()
    private var blue: Color { appearance.incomeColor }
    var body: some View {
        Button { state.selectedDetail = store.activeDetailIdentity(for: source.refund) } label: {
            HStack(spacing: 8) {
                ReplicaIcon(name: "退款", size: 19).foregroundStyle(.white).frame(width: 28, height: 28).background(blue, in: Circle()).replicaSystemIcon("退款收入")
                VStack(alignment: .leading, spacing: 3) {
                    Text("退款收入").font(.system(size: 12, weight: .semibold))
                    Text(source.expense.category + " · " + (source.refund.note.isEmpty ? source.expense.note : source.refund.note)).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 3) {
                    Text(moneyDisplay.amount(source.amount, directionRequested: "+")).font(.system(size: 12, weight: .medium)).foregroundStyle(appearance.billAmountColor(blue))
                    Text(store.accountName(source.refund.accountID)).font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }.padding(10).background(grouped ? Color.clear : Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 12)).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel("退款收入" + source.refund.note).accessibilityValue(moneyDisplay.amount(source.amount, directionRequested: "+"))
            .sheet(item: $state.selectedDetail) { identity in
                ReplicaRefundIncomeDetail(store: store, refundID: identity.entryID,
                    canCommit: { store.entryInActiveBook(for: identity) != nil },
                    close: { state.selectedDetail = nil })
            }
            .onChange(of: store.activeBookID) { bookID in
                if state.selectedDetail?.bookID != bookID { state.selectedDetail = nil }
            }
    }
}

struct ReplicaRefundIncomeDetail: View {
    @ObservedObject var store: LedgerStore
    let refundID: UUID
    var returnsToCategory = false
    var presentsReceipt = false
    var canCommit: (() -> Bool)? = nil
    let close: () -> Void
    @StateObject private var state = RefundIncomeDetailState()
    @Environment(\.colorScheme) private var scheme
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    private var card: Color { Color(white: scheme == .dark ? 0.11 : 1) }
    private var background: Color { Color(white: scheme == .dark ? 0.067 : 0.957) }
    private var secondary: Color { Color.primary.opacity(0.5) }
    private var scopeError: String? {
        canCommit?() == false ? "账单所在账本已变化，请重新打开该账单。" : nil
    }
    private var source: LedgerRefundIncomePortion? {
        guard scopeError == nil, let refund = store.entries.first(where: { $0.id == refundID }),
              let expense = LedgerRefundIncome.sourceExpense(for: refund, in: store.entries) else { return nil }
        if presentsReceipt { return LedgerRefundIncomePortion(expense: expense, refund: refund, amount: refund.amountMinor) }
        return LedgerRefundIncome.portion(forRefund: refund, in: store.entries, includesExcluded: true)
    }
    private func date(_ value: Date) -> String {
        let f = DateFormatter();f.locale = Locale(identifier: "zh_CN");f.dateFormat = "yyyy年M月d日";return f.string(from: value)
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: close) { Image(systemName: returnsToCategory ? "chevron.left" : "xmark").font(.system(size: 18)).frame(width: 34, height: 34).background(card, in: Circle()) }.accessibilityLabel(presentsReceipt ? "关闭退款入账详情" : "关闭退款收入详情")
                Spacer();Color.clear.frame(width: 34, height: 34)
            }.padding(.horizontal, 8).frame(height: 50).overlay { Text("账单详情").font(.system(size: 13, weight: .bold)).allowsHitTesting(false) }
            if let source {
                ScrollView {
                    VStack(spacing: 12) {
                        HStack(spacing: 8) {
                            action("编辑", icon: "record_edit", color: .primary) {}.disabled(true)
                            action("删除", icon: "record_delete", color: .red) { state.confirmsDelete = true }
                            Spacer()
                        }
                        VStack(spacing: 0) {
                            row("类型", presentsReceipt ? "退款入账" : "退款收入")
                            row("账本", store.searchDocument.books.first { $0.id == source.expense.bookID }?.name ?? "", last: true)
                        }.background(card, in: RoundedRectangle(cornerRadius: 20))
                        VStack(spacing: 0) {
                            row("时间", date(source.refund.date))
                            row("金额", moneyDisplay.amount(source.amount, directionRequested: "+"))
                            row("货币", LedgerCurrency.name(source.refund.currencyCode) + " (" + source.refund.currencyCode + ")")
                            row("账户", store.accountForHistoricalDisplay(source.refund.accountID).map { $0.name + " (" + $0.displayType.title + ")" } ?? "无", last: true)
                        }.background(card, in: RoundedRectangle(cornerRadius: 20))
                        row("备注", source.refund.note.isEmpty ? "无" : source.refund.note, last: true, action: { state.editsNote = true }).background(card, in: RoundedRectangle(cornerRadius: 20))
                        if !presentsReceipt { incomeExclusionRow }
                        VStack(alignment: .leading, spacing: 8) {
                            Text("原始账单").font(.system(size: 12, weight: .bold)).padding(.leading, 6)
                            VStack(spacing: 0) {
                                row("类型", source.expense.category)
                                row("金额", moneyDisplay.amount(source.expense.amountMinor), last: !presentsReceipt)
                                if presentsReceipt { row("账户", store.accountName(source.expense.accountID) + (store.accountForHistoricalDisplay(source.expense.accountID).map { " (" + $0.displayType.title + ")" } ?? ""), last: true) }
                            }.background(card, in: RoundedRectangle(cornerRadius: 20))
                        }.padding(.top, 4)
                    }.padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 14)
                }.scrollIndicators(.hidden)
            } else { Spacer();Text("该账单已不存在").foregroundStyle(secondary);Spacer() }
        }.frame(width: 616, height: 616).background(background).buttonStyle(.plain)
            .allowsHitTesting(!state.editsNote).accessibilityHidden(state.editsNote)
            .overlay {
                if state.editsNote, let source {
                    ZStack {
                        Color.black.opacity(0.3).contentShape(Rectangle()).onTapGesture { state.editsNote = false }
                        ReplicaRemarkPanel(text: source.refund.note, close: { state.editsNote = false }) { note in
                            if let scopeError { return scopeError }
                            let draft = store.makeDraft(kind: .refund, editing: refundID);draft.note = note
                            if let error = store.save(draft) { return error }
                            state.editsNote = false;return nil
                        }
                    }
                }
            }
            .background { ReplicaModalEscapeGuard(active: !state.confirmsDelete && !state.editsNote && state.error == nil, cancel: close) }
            .alert("是否确定删除该条数据", isPresented: $state.confirmsDelete) {
                Button("取消", role: .cancel) {}
                Button("确定删除", role: .destructive) {
                    if let scopeError { state.error = scopeError; return }
                    store.pendingDeleteID = refundID;store.deletePendingEntry()
                    if store.entries.contains(where: { $0.id == refundID }) { state.error = store.storageMessage ?? "删除失败。" } else { close() }
                }
            }
            .alert("提示", isPresented: Binding(get: { state.error != nil }, set: { if !$0 { state.error = nil } })) { Button("好") { state.error = nil } } message: { Text(state.error ?? "") }
    }
    private var incomeExclusionRow: some View {
        let toggle = Toggle("不计收支", isOn: Binding(
            get: { source?.refund.refundIncomeExcluded == true },
            set: { state.error = scopeError ?? store.setRefundIncomeExcluded(refundID: refundID, excluded: $0) }
        )).labelsHidden()
        return HStack {
            Text("不计收支").font(.system(size: 13, weight: .semibold))
            Spacer()
            if scheme == .dark {
                toggle.toggleStyle(RecordSettingsSwitch(onColor: .accentColor, thumbWidth: 29))
            } else {
                toggle.toggleStyle(.switch).scaleEffect(0.92, anchor: .trailing).frame(width: 48)
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, scheme == .dark ? 7 : 14)
        .frame(maxWidth: .infinity)
        .frame(height: 42)
        .background(card, in: RoundedRectangle(cornerRadius: 20))
    }
    private func action(_ title: String, icon: String, color: Color, perform: @escaping () -> Void) -> some View {
        Button(action: perform) { VStack(spacing: 5) { ReplicaIcon(name: icon, size: 16);Text(title).font(.system(size: 11.5, weight: .semibold)).offset(y: 4) }.foregroundStyle(color).frame(width: 65, height: 60).background(card, in: RoundedRectangle(cornerRadius: 16)) }.accessibilityLabel(title + (presentsReceipt ? "退款入账" : "退款收入"))
    }
    private func row(_ title: String, _ value: String, last: Bool = false, action: (() -> Void)? = nil) -> some View {
        VStack(spacing: 0) {
            Button { action?() } label: {
            HStack { Text(title).fontWeight(.semibold);Spacer(minLength: 8);Text(value).foregroundStyle(secondary).multilineTextAlignment(.trailing);if action != nil { Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(secondary) } }
                .font(.system(size: 13)).padding(.horizontal, 14).frame(minHeight: last ? 42 : 41.5)
            }
                .accessibilityElement(children: .ignore).accessibilityLabel(title).accessibilityValue(value)
            if !last {
                let white: Double = scheme == .dark ? (presentsReceipt ? 0.22 : 0.16) : 0.88
                Rectangle().fill(Color(.sRGB, white: white, opacity: 1)).frame(height: 1).padding(.leading, 14)
            }
        }
    }
}
