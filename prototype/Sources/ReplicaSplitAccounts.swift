import SwiftUI

@MainActor private final class ReplicaSplitAccountState: ObservableObject {
    @Published var lines: [EntrySplitDraft]
    @Published var combination = true
    @Published var query = ""
    @Published var editingAccountID: UUID?
    @Published var amount = ""
    @Published var discount = ""
    @Published var showsDiscount = false
    @Published var error: String?
    init(_ lines: [EntrySplitDraft], combination: Bool) { self.lines = lines; self.combination = combination }
}

struct ReplicaSplitAccountsPanel: View {
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @Environment(\.ledgerInterfaceText) private var interface
    @ObservedObject var store: LedgerStore
    let close: () -> Void
    let add: () -> Void
    let confirm: ([EntrySplitDraft], Int64) -> String?
    let selectSingle: (UUID?) -> String?
    let selectedID: UUID?
    let bookID: UUID?
    let includesHidden: Bool
    @StateObject private var state: ReplicaSplitAccountState
    @Environment(\.colorScheme) private var scheme
    @FocusState private var amountFocused: Bool
    @FocusState private var discountFocused: Bool
    init(store: LedgerStore, lines: [EntrySplitDraft], combination: Bool = true, selectedID: UUID? = nil, bookID: UUID? = nil, includesHidden: Bool = false, close: @escaping () -> Void, add: @escaping () -> Void, confirm: @escaping ([EntrySplitDraft], Int64) -> String?, selectSingle: @escaping (UUID?) -> String?) {
        self.store = store; self.close = close; self.add = add; self.confirm = confirm; self.selectSingle = selectSingle
        self.selectedID = selectedID; self.bookID = bookID; self.includesHidden = includesHidden
        _state = StateObject(wrappedValue: ReplicaSplitAccountState(lines, combination: combination))
    }
    private var surface: Color { scheme == .dark ? Color(white: 0.11) : Color(nsColor: .textBackgroundColor) }
    private var available: [LedgerAccount] {
        store.accounts.filter { !$0.isArchived && (includesHidden || !$0.isHidden) && $0.selectableForRecords != false && ($0.bookID == (bookID ?? store.activeBookID) || $0.sharedAcrossBooks == true) && (!state.combination || $0.currencyCode == "CNY") && (state.query.isEmpty || $0.name.localizedCaseInsensitiveContains(state.query)) }.sorted { $0.sortOrder < $1.sortOrder }
    }
    private var total: Int64? {
        var sum: Int64 = 0
        for line in state.lines {
            guard let amount = Money.parseMinorUnits(line.amountText), amount > 0 else { return nil }
            let (next, overflow) = sum.addingReportingOverflow(amount)
            guard !overflow else { return nil }; sum = next
        }
        return sum
    }
    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                HStack {
                    Button(action: close) { ReplicaIcon(name: "filter_record_close", size: 16).foregroundStyle(.secondary) }.frame(width: 65, alignment: .leading).accessibilityLabel("取消组合账户")
                    Spacer(minLength: 0)
                    Text("选择账户").font(.system(size: 14, weight: .semibold))
                    Button { state.combination.toggle(); state.error = nil } label: { HStack(spacing: 2) { Text(state.combination ? "组合" : "单选"); Image(systemName: "arrow.left.arrow.right").font(.system(size: 10)) }.font(.system(size: 13)).foregroundStyle(.blue) }.accessibilityLabel("切换账户选择模式")
                    Spacer(minLength: 0)
                    Button(state.combination ? "确定" : "添加账户") {
                        if !state.combination { add(); return }
                        guard let total, !state.lines.isEmpty else { state.error = "组合付款至少需要两个账户，且每笔金额须大于0。"; return }
                        state.error = confirm(state.lines, total)
                    }.font(.system(size: 13, weight: .semibold)).foregroundStyle(.blue).frame(width: 65, alignment: .trailing).accessibilityLabel(state.combination ? "确认组合账户" : "添加账户")
                }.padding(.horizontal, 16).frame(height: 39).padding(.top, 5)
                if state.combination {
                    Text(state.lines.isEmpty ? "点击选择账户" : "已选择 \(state.lines.count) 个账户，共计：" + (total.map { "¥" + Money.inputString($0) } ?? "—")).font(.system(size: 10)).foregroundStyle(.secondary).padding(.bottom, 4)
                    if !state.lines.isEmpty {
                        ScrollViewReader { proxy in
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(state.lines) { line in
                                    if let account = store.accounts.first(where: { $0.id == line.accountID }) {
                                        selectedChip(account, line: line)
                                    }
                                }
                            }.padding(.horizontal, 14).offset(y: -6).id("selected-account-strip")
                        }.frame(height: 36).padding(.bottom, 3)
                            .onAppear { DispatchQueue.main.async { proxy.scrollTo("selected-account-strip", anchor: .trailing) } }
                            .onChange(of: state.lines) { _ in DispatchQueue.main.async { proxy.scrollTo("selected-account-strip", anchor: .trailing) } }
                        }
                    }
                }
                HStack(spacing: 6) { Image(systemName: "magnifyingglass"); TextField("请输入账户名称", text: $state.query).textFieldStyle(.plain) }.font(.system(size: 13)).padding(.horizontal, 10).frame(height: 28).background(Color.primary.opacity(0.05), in: Capsule()).padding(.horizontal, 10).padding(.bottom, 7)
                if state.combination, let impact = store.splitPaymentImpact(state.lines) {
                    Text(impact).font(.caption).foregroundStyle(.orange).padding(.horizontal, 12).padding(.bottom, 5)
                }
                if let error = state.error { Text(interface[error]).font(.system(size: 11)).foregroundStyle(.red).padding(.horizontal, 12).padding(.bottom, 5) }
                ScrollView {
                    VStack(spacing: 0) {
                        if !state.combination && state.query.isEmpty { Button("不选择账户") { state.error = selectSingle(nil) }.frame(maxWidth: .infinity, minHeight: 46, alignment: .leading).padding(.leading, 16) }
                        ForEach(available) { account in
                            Button { if state.combination { edit(account) } else { state.error = selectSingle(account.id) } } label: {
                                HStack(spacing: 8) {
                                    if state.combination { Image(systemName: state.lines.contains { $0.accountID == account.id } ? "checkmark.circle.fill" : "circle").font(.system(size: 15)).foregroundStyle(state.lines.contains { $0.accountID == account.id } ? Color.blue : Color.secondary) }
                                    ReplicaAccountGlyph(account: account, size: 27)
                                    VStack(alignment: .leading, spacing: 2) { Text(account.name + (account.currencyCode == "CNY" ? "" : " (" + account.currencyCode + ")")).font(.system(size: 13, weight: .semibold)); Text(account.displayType.title).font(.system(size: 11)).foregroundStyle(.secondary) }
                                    Spacer(minLength: 4)
                                    Text(store.displayBalanceMinor(for: account.id).map { moneyDisplay.currency($0, code: account.currencyCode) } ?? "—").font(.system(size: 13))
                                }.padding(.horizontal, 10).frame(height: 50).contentShape(Rectangle())
                            }.accessibilityLabel("组合可选账户" + account.name)
                            Rectangle().fill(Color.primary.opacity(0.06)).frame(height: 0.5)
                        }
                    }
                }
            }.frame(width: 385, height: 443).background(surface, in: RoundedRectangle(cornerRadius: 20)).allowsHitTesting(state.editingAccountID == nil).accessibilityHidden(state.editingAccountID != nil)
            if let id = state.editingAccountID, let account = store.accounts.first(where: { $0.id == id }) {
                Color.black.opacity(0.35).frame(width: 616, height: 616).allowsHitTesting(false)
                amountEditor(account)
            }
        }.buttonStyle(.plain).background { ReplicaModalEscapeGuard(active: true) { if state.editingAccountID != nil { state.editingAccountID = nil; state.error = nil } else { close() } } }
    }
    private func edit(_ account: LedgerAccount) {
        let line = state.lines.first { $0.accountID == account.id }
        state.editingAccountID = account.id; state.amount = line?.amountText ?? ""
        state.discount = line?.discountText ?? ""; state.showsDiscount = (Money.parseMinorUnits(state.discount) ?? 0) > 0; state.error = nil
    }
    private func selectedChip(_ account: LedgerAccount, line: EntrySplitDraft) -> some View {
        let hasDiscount = (Money.parseMinorUnits(line.discountText) ?? 0) > 0
        return HStack(spacing: 3) {
            Button { edit(account) } label: {
                HStack(spacing: 3) {
                    ReplicaAccountGlyph(account: account, size: 15)
                    Text(account.name + " ¥" + line.amountText).font(.system(size: 12.5))
                    if hasDiscount { Text("优惠：¥" + line.discountText).font(.system(size: 9)).foregroundStyle(.secondary).padding(.horizontal, 2).background(Color.primary.opacity(0.05), in: Capsule()) }
                }
            }.accessibilityLabel("编辑组合分配" + account.name).accessibilityValue("¥" + line.amountText + (hasDiscount ? "，优惠¥" + line.discountText : ""))
            if let index = state.lines.firstIndex(where: { $0.id == line.id }), index > 0 {
                Button { state.lines.swapAt(index, index - 1) } label: { Image(systemName: "arrow.left") }.accessibilityLabel("向前移动账户")
            }
            Menu {
                ForEach(available.filter { candidate in !state.lines.contains { $0.accountID == candidate.id } }) { target in
                    Button(target.name) {
                        if let index = state.lines.firstIndex(where: { $0.id == line.id }) {
                            state.lines[index].accountID = target.id
                            state.error = nil
                        }
                    }
                }
            } label: { Image(systemName: "arrow.triangle.2.circlepath") }
                .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("更换付款账户")
            Button { state.lines.removeAll { $0.id == line.id }; state.error = nil } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 13)).foregroundStyle(.secondary) }.accessibilityLabel("移除组合账户" + account.name)
        }.padding(.horizontal, 6).padding(.vertical, 3).background(Color.primary.opacity(0.035), in: Capsule())
    }
    private func amountEditor(_ account: LedgerAccount) -> some View {
        VStack(spacing: 0) {
            HStack { Button { state.editingAccountID = nil; state.error = nil } label: { ReplicaIcon(name: "filter_record_close", size: 16).foregroundStyle(.secondary) }.frame(width: 45, alignment: .leading).accessibilityLabel("取消分配金额"); Spacer(); Text("添加账户").font(.system(size: 14, weight: .semibold)); Spacer(); Button("保存", action: saveAmount).font(.system(size: 14)).foregroundStyle(.blue).frame(width: 45, alignment: .trailing).accessibilityLabel("保存分配金额") }.padding(.horizontal, 16).frame(height: 39).padding(.top, 4)
            VStack(spacing: 0) {
                HStack { Text("账户"); Spacer(); Text(account.name).font(.system(size: 13)).lineLimit(1) }.frame(height: 34)
                Divider()
                HStack { Text("金额"); TextField("点击填写", text: $state.amount).multilineTextAlignment(.trailing).textFieldStyle(.plain).accessibilityLabel("组合分配金额").focused($amountFocused).onSubmit(saveAmount) }.frame(height: 34)
                if state.showsDiscount {
                    Divider()
                    HStack { Text("优惠"); TextField("点击填写（可不填）", text: $state.discount).multilineTextAlignment(.trailing).textFieldStyle(.plain).accessibilityLabel("组合分配优惠").focused($discountFocused).onSubmit(saveAmount) }.frame(height: 34)
                }
            }.font(.system(size: 14)).padding(.horizontal, 16).background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 15)).padding(.horizontal, 8)
            if !state.showsDiscount {
                Button { state.showsDiscount = true; state.discount = ""; amountFocused = false; discountFocused = true } label: { Text("添加优惠").font(.system(size: 12)).foregroundStyle(.secondary).padding(.horizontal, 8).frame(height: 20).background(Color.primary.opacity(0.05), in: Capsule()) }.padding(.top, 11).accessibilityLabel("添加分配优惠")
            }
            if let error = state.error { Text(interface[error]).font(.system(size: 11)).foregroundStyle(.red).padding(12) }
            Spacer(minLength: state.showsDiscount ? 12 : 16)
        }.frame(width: 346, height: state.error == nil ? 160 : 205).background(surface, in: RoundedRectangle(cornerRadius: 20)).onAppear { DispatchQueue.main.async { if state.showsDiscount { discountFocused = true } else { amountFocused = true } } }
    }
    private func saveAmount() {
        guard let id = state.editingAccountID, let amount = Money.parseMinorUnits(state.amount), amount > 0 else { state.error = "请输入大于0、最多两位小数的金额。"; return }
        let normalized = Money.inputString(amount)
        guard let discount = Money.parseMinorUnits(state.showsDiscount && !state.discount.isEmpty ? state.discount : "0"), discount >= 0, discount <= amount else { state.error = "优惠须为非负金额，且不能超过该账户金额。"; return }
        guard discount == 0 || !state.lines.contains(where: { $0.accountID != id && (Money.parseMinorUnits($0.discountText) ?? 0) > 0 }) else { state.error = "当前这笔组合付款只支持一个账户设置优惠。"; return }
        if let index = state.lines.firstIndex(where: { $0.accountID == id }) { state.lines[index].amountText = normalized; state.lines[index].discountText = Money.inputString(discount) }
        else { state.lines.append(EntrySplitDraft(accountID: id, amountText: normalized, discountText: Money.inputString(discount))) }
        state.editingAccountID = nil; state.error = nil
    }
}
