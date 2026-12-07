import SwiftUI

@MainActor private final class AssetsNavigation: ObservableObject {
    @Published var collapsed: Set<String> = []
    @Published var showsOptions = false
    @Published var panel: String?
    @Published var borrowDirection: ReplicaBorrowDirection?
}

struct ReplicaAssetsView<AccountContent: View>: View {
    @Environment(\.ledgerInterfaceText) private var interface
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @Environment(\.ledgerNumberFonts) private var numberFonts
    @ObservedObject var store: LedgerStore
    @Binding var selectedID: UUID?
    @Binding var hideAmounts: Bool
    let manage: () -> Void
    let chooseBook: () -> Void
    var showsBorrowShortcuts = true
    var showBorrowedInAssets: Binding<Bool> = .constant(true)
    var showLentInAssets: Binding<Bool> = .constant(true)
    var assetOwnerOptions = LedgerAssetOwnerOptions(isMultiBookEnabled: true)
    var assetDisplayCutoff: Date?
    @ViewBuilder let accountContent: (LedgerAccount) -> AccountContent
    @Environment(\.colorScheme) private var scheme
    @StateObject private var state = AssetsNavigation()
    private var card: Color { scheme == .dark ? Color(white: 0.11) : .white }
    private var background: Color { Color(white: scheme == .dark ? 0.067 : 0.957) }
    private var secondary: Color { Color.primary.opacity(0.47) }
    private var accounts: [LedgerAccount] {
        store.assetDisplayAccounts(options: assetOwnerOptions).filter {
            if ReplicaBorrowDisplay.matches($0, direction: .borrowed) { return showBorrowedInAssets.wrappedValue }
            if ReplicaBorrowDisplay.matches($0, direction: .lent) { return showLentInAssets.wrappedValue }
            return true
        }.sorted { $0.sortOrder < $1.sortOrder }
    }
    private var groups: [String] {
        var result: [String] = []
        for account in accounts { let key = group(account); if !result.contains(key) { result.append(key) } }
        for custom in store.assetGroups where !result.contains(custom.id.uuidString) { result.append(custom.id.uuidString) }
        return store.orderedAssetGroupKeys(result)
    }
    var body: some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: 12) {
                        summary
                        if showsBorrowShortcuts { borrowShortcuts }
                        ForEach(groups, id: \.self) { key in section(key) }
                        if accounts.isEmpty { Text(interface["暂无数据"]).font(.system(size: 14, weight: .bold)).foregroundStyle(secondary).padding(.top, 70) }
                    }.padding(.horizontal, 14).padding(.top, 8).padding(.bottom, 20)
                }.scrollIndicators(.hidden).frame(width: geometry.size.width / 2)
                Rectangle().fill(Color.primary.opacity(0.06)).frame(width: 0.5)
                Group {
                    if let account = accounts.first(where: { $0.id == selectedID }) { accountContent(account) }
                    else { Text(interface["请选择资产账户"]).font(.system(size: 16, weight: .bold)).foregroundStyle(Color.primary.opacity(0.23)).frame(maxWidth: .infinity, maxHeight: .infinity) }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.background(background).buttonStyle(.plain)
        .sheet(isPresented: Binding(get: { state.panel != nil }, set: { if !$0 { state.panel = nil } })) {
            ReplicaAccountGroups(store: store, archived: state.panel == "archived", close: { state.panel = nil }, assetDisplayOptions: assetOwnerOptions)
        }
        .sheet(item: $state.borrowDirection) { direction in
            ReplicaBorrowManager(store: store, initialDirection: direction, close: { state.borrowDirection = nil },
                showBorrowedInAssets: showBorrowedInAssets, showLentInAssets: showLentInAssets,
                assetOwnerOptions: assetOwnerOptions)
        }
    }
    private var borrowShortcuts: some View {
        HStack(spacing: 8) {
            ForEach(ReplicaBorrowDirection.allCases) { direction in
                let total = ReplicaBorrowDisplay.total(direction, store: store, options: assetOwnerOptions, asOf: assetDisplayCutoff)
                Button { state.borrowDirection = direction } label: {
                    HStack(spacing: 8) {
                        Image(systemName: direction == .borrowed ? "arrow.down" : "arrow.up").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                            .frame(width: 19, height: 19).background(direction == .borrowed ? Color(white: 0.32) : Color(red: 0.29, green: 0.75, blue: 0.62), in: RoundedRectangle(cornerRadius: 6))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(direction.totalTitle).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(secondary)
                            Text(hideAmounts ? "••••" : total.amountMinor.map { moneyDisplay.amount($0) } ?? "—").font(.system(size: 12.5, weight: .semibold))
                        }
                        Spacer(minLength: 0)
                    }.padding(.horizontal, 11).frame(maxWidth: .infinity, alignment: .leading).frame(height: 44)
                        .background(Color.primary.opacity(scheme == .dark ? 0.075 : 0.035), in: RoundedRectangle(cornerRadius: 15))
                }.accessibilityLabel("查看" + direction.totalTitle)
                    .accessibilityValue(hideAmounts ? "金额已隐藏" : total.amountMinor.map { moneyDisplay.amount($0) } ?? "汇总暂不可用")
                    .accessibilityHint(total.unavailableReason ?? "打开" + direction.rawValue + "管理")
                    .help(total.unavailableReason ?? "打开" + direction.rawValue + "管理")
            }
        }
    }
    private var summary: some View {
        let totals = store.assetDisplayTotals(options: assetOwnerOptions, asOf: assetDisplayCutoff)
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 7) {
                Text(interface["净资产"]).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(secondary).offset(x: 1.5, y: -2)
                Button { hideAmounts.toggle() } label: { ReplicaIcon(name: hideAmounts ? "money_eye_close" : "money_eye_open", size: 16).foregroundStyle(secondary) }.accessibilityLabel("显示或隐藏资产金额")
                Spacer()
                let books = store.books.filter { !$0.isArchived }.sorted { $0.sortOrder < $1.sortOrder }
                Text((store.activeBook?.name ?? "账本") + "⇄").font(.system(size: 11, weight: .semibold)).foregroundStyle(secondary).padding(.horizontal, 5).frame(height: 20).background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 7))
                    .overlay { ReplicaNativePopup(label: "切换资产账本", choices: books.map { book in (book.name, { store.selectBook(book.id) }) }, selectedIndex: books.firstIndex { $0.id == store.activeBookID }) }
                Menu {
                    Button("资产分组") { state.panel = "groups" }
                    Button("已归档账户") { state.panel = "archived" }
                } label: { Text(interface["更多"]).font(.system(size: 11, weight: .semibold)).foregroundStyle(secondary).padding(.horizontal, 5).frame(height: 20).background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 7)) }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel(interface["更多资产操作"])
            }
            Text(amount(totals?.net)).font(numberFonts.titleFont(dinSize: 28)).offset(y: numberFonts.titleOffset(dinSize: 28)).frame(height: 33, alignment: .leading)
            HStack(spacing: 17) {
                Text(interface["总资产"] + " " + amount(totals?.assets))
                Text(interface["总负债"] + " " + amount(totals?.liabilities))
            }.font(.system(size: 12, weight: .medium)).foregroundStyle(secondary).padding(.top, 3)
        }.padding(.horizontal, 14).frame(maxWidth: .infinity, alignment: .leading).frame(height: 96).background(card, in: RoundedRectangle(cornerRadius: 19))
    }
    private func section(_ key: String) -> some View {
        let members = accounts.filter { group($0) == key }
        return VStack(spacing: 8) {
            Button {
                if state.collapsed.contains(key) { state.collapsed.remove(key) } else { state.collapsed.insert(key) }
            } label: {
                HStack(spacing: 4) {
                    Text(store.assetGroupName(for: key)).font(.system(size: 13, weight: .semibold)); Text("(\(members.count))").font(.system(size: 11, weight: .medium)).foregroundStyle(secondary)
                    Spacer()
                    if key != "信用账户", members.contains(where: { $0.currencyCode != "CNY" }) {
                        Text(interface["余额"] + ": " + displayedAssetGroupTotal(members.filter { $0.includesInAssets != false })).font(.system(size: 11, weight: .semibold)).foregroundStyle(secondary)
                    }
                    if key == "信用账户" {
                        if let debt = displayedCreditDebt(members) { Text(interface["欠款"] + ": " + debt).font(.system(size: 11, weight: .semibold)).foregroundStyle(secondary) }
                    }
                    Image(systemName: state.collapsed.contains(key) ? "chevron.right" : "chevron.down").font(.system(size: 10)).foregroundStyle(secondary)
                }.padding(.horizontal, 4).frame(height: 20).contentShape(Rectangle())
            }.accessibilityLabel("展开或折叠" + store.assetGroupName(for: key))
            if !state.collapsed.contains(key) {
                VStack(spacing: 0) {
                    ForEach(members) { account in
                        Button { selectedID = account.id } label: {
                            HStack(spacing: 9) {
                                accountIcon(account)
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 4) {
                                        Text(account.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                                        if account.includesInAssets == false { Text(interface["不计入"]).font(.system(size: 9)).foregroundStyle(secondary).padding(.horizontal, 4).frame(height: 14).background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 4)) }
                                    }
                                    if let note = account.note, !note.isEmpty { Text(note).font(.system(size: 10)).foregroundStyle(secondary).lineLimit(1) }
                                    Text(account.kind == .credit ? "[" + account.displayType.title + "] " + (CreditBillingCalendar().dueDescription(account: account, asOf: ReplicaPreviewClock.referenceDate ?? Date()) ?? "") : account.displayType.title).font(.system(size: 11)).foregroundStyle(secondary)
                                }
                                Spacer(minLength: 5)
                                VStack(alignment: .trailing, spacing: 4) {
                                    Text(displayedAmount(account)).font(.system(size: 14)).lineLimit(1).offset(x: 2.5)
                                    if let available = store.estimatedCreditAvailableMinor(for: account.id) { Text(interface["可用额度"] + ": " + amount(available, currency: account.currencyCode)).font(.system(size: 10)).foregroundStyle(secondary).lineLimit(1) }
                                }
                            }.padding(.horizontal, 14).frame(height: account.kind == .credit ? 62 : 50).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                                .background(selectedID == account.id && account.kind != .credit ? Color.primary.opacity(0.035) : .clear)
                        }.accessibilityLabel("查看资产账户" + account.name).accessibilityValue(account.displayType.title + "，余额 " + displayedAmount(account))
                        if account.id != members.last?.id { Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 0.5).padding(.leading, 14) }
                    }
                }.background(card, in: RoundedRectangle(cornerRadius: 20))
            }
        }.padding(.top, 1.5)
    }
    @ViewBuilder private func accountIcon(_ account: LedgerAccount) -> some View {
        ReplicaAccountGlyph(account: account)

    }
    private func displayedAssetGroupTotal(_ members: [LedgerAccount]) -> String {
        var total: Int64 = 0
        for account in members {
            guard let balance = store.assetDisplayBaseBalanceMinor(for: account.id, options: assetOwnerOptions, asOf: assetDisplayCutoff) else { return hideAmounts ? "••••" : "—" }
            let (sum, overflow) = total.addingReportingOverflow(balance)
            guard !overflow else { return hideAmounts ? "••••" : "—" }
            total = sum
        }
        return amount(total)
    }
    private func displayedAmount(_ account: LedgerAccount) -> String {
        guard let value = store.assetDisplayBalanceMinor(for: account.id, options: assetOwnerOptions, asOf: assetDisplayCutoff) else { return hideAmounts ? "••••" : "—" }
        return amount(value, currency: account.currencyCode)
    }
    private func displayedCreditDebt(_ members: [LedgerAccount]) -> String? {
        var debt = Decimal(0)
        for account in members {
            guard let value = store.assetDisplayBaseBalanceMinor(for: account.id, options: assetOwnerOptions, asOf: assetDisplayCutoff) else { return hideAmounts ? "••••" : "—" }
            debt += max(0, -Decimal(value))
        }
        guard debt > 0 else { return nil }
        guard debt <= Decimal(Int64.max) else { return hideAmounts ? "••••" : "—" }
        return amount(NSDecimalNumber(decimal: debt).int64Value)
    }
    private func amount(_ value: Int64?, currency: String = "CNY") -> String {
        guard let value else { return hideAmounts ? "••••" : "—" }
        return amount(value, currency: currency)
    }
    private func amount(_ value: Int64, currency: String = "CNY") -> String { hideAmounts ? "••••" : moneyDisplay.currency(value, code: currency) }
    private func group(_ account: LedgerAccount) -> String { store.assetGroupKey(for: account) }
}
