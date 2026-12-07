import SwiftUI

enum ReplicaTransferDerivedKind {
    case discount, fee
    var title: String { self == .discount ? "转账优惠" : "转账手续费" }
}

@MainActor private final class TransferDerivedDetailNavigation: ObservableObject {
    @Published var confirmsDelete = false
    var pendingDeletion: LedgerEntry?
    @Published var error: String?
    @Published var showsAccount = false
}

struct ReplicaTransferDerivedDetail: View {
    @ObservedObject var store: LedgerStore
    let entryID: UUID
    var kind: ReplicaTransferDerivedKind = .discount
    var returnsToCategory = false
    var canCommit: (() -> Bool)? = nil
    let close: () -> Void
    @StateObject private var state = TransferDerivedDetailNavigation()
    @Environment(\.colorScheme) private var scheme
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    private var entry: LedgerEntry? {
        guard canCommit?() != false else { return nil }
        return store.entries.first { $0.id == entryID && $0.kind == .transfer }
    }
    private var card: Color { Color(white: scheme == .dark ? 0.11 : 1) }
    private var background: Color { Color(white: scheme == .dark ? 0.067 : 0.957) }
    private var secondary: Color { Color.primary.opacity(0.5) }
    private func accountID(_ entry: LedgerEntry) -> UUID? { kind == .discount ? entry.discountAccountID : entry.feeAccountID ?? entry.fromAccountID }
    private func amount(_ entry: LedgerEntry) -> Int64 { kind == .discount ? entry.discountMinor : entry.feeMinor }
    private func date(_ entry: LedgerEntry) -> String { let f = DateFormatter();f.locale = Locale(identifier: "zh_CN");f.dateFormat = "yyyy年M月d日";return f.string(from: entry.date) }
    private func accountTitle(_ entry: LedgerEntry) -> String {
        guard let id = accountID(entry), let account = store.accounts.first(where: { $0.id == id }) else { return "无" }
        return account.name + " (" + account.displayType.title + ")"
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: close) { Image(systemName: returnsToCategory ? "chevron.left" : "xmark").font(.system(size: 18)).frame(width: 34, height: 34).background(card, in: Circle()).overlay(Circle().stroke(Color.primary.opacity(0.08), lineWidth: 0.5)) }.accessibilityLabel("关闭派生账单详情")
                Spacer();Color.clear.frame(width: 34, height: 34)
            }.padding(.horizontal, 8).frame(height: 50).overlay { Text("账单详情").font(.system(size: 13, weight: .bold)).allowsHitTesting(false) }
            if let entry {
                ScrollView {
                    VStack(spacing: 12) {
                        HStack(spacing: 8) {
                            action("编辑", icon: "record_edit", color: .primary, inactive: true) {}.disabled(true)
                            action("删除", icon: "record_delete",
                                   color: entry.isRecurringOwned ? .secondary : .red,
                                   inactive: entry.isRecurringOwned) {
                                state.pendingDeletion = entry
                                state.confirmsDelete = true
                            }
                            .disabled(entry.isRecurringOwned)
                            .help(entry.isRecurringOwned ? "请先在周期管理删除计划；已入账账单会保留并解除关联。" : "")
                            Spacer()
                        }
                        .padding(.horizontal, scheme == .dark ? 1 : 0)
                        VStack(spacing: 0) {
                            row("类型", kind.title)
                            row("账本", store.searchDocument.books.first { $0.id == entry.bookID }?.name ?? store.activeBook?.name ?? "", last: true)
                        }.background(card, in: RoundedRectangle(cornerRadius: 20))
                        VStack(spacing: 0) {
                            row("时间", date(entry))
                            row("金额", kind == .fee ? moneyDisplay.entryFee(entry) : moneyDisplay.entryDiscount(entry))
                            row("货币", LedgerCurrency.name(entry.currencyCode) + " (" + entry.currencyCode + ")")
                            row("账户", accountTitle(entry), last: true, action: accountID(entry) == nil ? nil : { state.showsAccount = true })
                        }.background(card, in: RoundedRectangle(cornerRadius: 20))
                        VStack(alignment: .leading, spacing: 8) {
                            Text("原始账单")
                                .font(.system(size: scheme == .dark ? 12 : 11.5, weight: .bold))
                                .padding(.leading, scheme == .dark ? 7 : 5)
                            VStack(spacing: 0) {
                                row("类型", "转账")
                                row("金额", moneyDisplay.entryAmount(entry))
                                row("时间", date(entry))
                                row("备注", entry.note.isEmpty ? "无" : entry.note)
                                row("图片", entry.attachmentPaths.isEmpty ? "无" : "\(entry.attachmentPaths.count)张", last: true)
                            }.background(card, in: RoundedRectangle(cornerRadius: 20))
                        }.padding(.top, 4)
                    }.padding(.horizontal, scheme == .dark ? 13 : 14).padding(.top, 12).padding(.bottom, 14)
                }.scrollIndicators(.hidden)
            } else { Spacer();Text("该账单已不存在").foregroundStyle(secondary);Spacer() }
        }.frame(width: 616, height: 616).background(background).buttonStyle(.plain)
            .background { ReplicaModalEscapeGuard(active: !state.confirmsDelete && !state.showsAccount && state.error == nil, cancel: close) }
            .alert("是否确定删除该条数据", isPresented: $state.confirmsDelete) {
                Button("取消", role: .cancel) { state.pendingDeletion = nil }
                Button("确定删除", role: .destructive) { removeDerivedAmount() }
            } message: { Text("删除这条记录，原始账单的" + (kind == .discount ? "优惠" : "手续费") + "会被移除。") }
            .alert("提示", isPresented: Binding(get: { state.error != nil }, set: { if !$0 { state.error = nil } })) { Button("好") { state.error = nil } } message: { Text(state.error ?? "") }
            .sheet(isPresented: $state.showsAccount) {
                if let entry, let account = accountID(entry) {
                    VStack(spacing: 0) { HStack { Button("返回") { state.showsAccount = false };Spacer() }.padding(12);ReplicaAccountDetail(store: store, accountID: account) }.frame(width: 616, height: 616)
                }
            }
    }
    private func removeDerivedAmount() {
        let confirmed = state.pendingDeletion
        state.pendingDeletion = nil
        guard canCommit?() != false else { state.error = "账单所在账本已变化，请重新打开该账单。"; return }
        guard let confirmed else {
            state.error = "原转账已变化，请重新打开该账单。"
            return
        }
        let error = kind == .fee ? store.removeTransferFee(confirming: confirmed) : store.removeTransferDiscount(confirming: confirmed)
        if let error { state.error = error; return }
        close()
    }
    private func action(_ title: String, icon: String, color: Color, inactive: Bool = false, perform: @escaping () -> Void) -> some View {
        Button(action: perform) { VStack(spacing: 5) { ReplicaIcon(name: icon, size: 16);Text(title).font(.system(size: 11.5, weight: .semibold)).offset(y: 4) }.foregroundStyle(color).frame(width: 65, height: 60).background(inactive && scheme == .dark ? Color(white: 0.14) : card, in: RoundedRectangle(cornerRadius: 16)) }.accessibilityLabel(title + "派生账单")
    }
    private func row(_ title: String, _ value: String, last: Bool = false, action: (() -> Void)? = nil) -> some View {
        let inset: CGFloat = scheme == .dark ? 15 : 14
        let dividerWhite: Double = scheme == .dark ? 0.155 : 0.88
        return VStack(spacing: 0) {
            Button { action?() } label: {
                HStack(spacing: 4) { Text(title).fontWeight(.semibold);Spacer(minLength: 8);Text(value).foregroundStyle(secondary).multilineTextAlignment(.trailing);if action != nil { Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(secondary) } }
                    .font(.system(size: 13)).padding(.horizontal, inset).frame(minHeight: last ? 42 : 41.5)
            }.accessibilityLabel(title).accessibilityValue(value)
            if !last {
                Rectangle().fill(Color(.sRGB, white: dividerWhite, opacity: 1)).frame(height: 1).padding(.leading, inset)
            }
        }
    }
}
