import ApolloCostCore
import SwiftUI

struct AssetsView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    @AppStorage("ios.hideAssets") private var hidden = false
    @State private var add = false
    @State private var rates = false

    private func display(_ amount: Int64?, _ code: String = "CNY") -> String {
        hidden ? "••••" : amount.map { LedgerCurrency.display($0, code: code) } ?? "—"
    }

    var body: some View {
        let cutoff = Calendar.current.dateInterval(of: .day, for: .now)?.end ?? Date.now
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("资产与账户").font(.title2.bold())
                    Spacer()
                    Button("汇率") { rates = true }.buttonStyle(.bordered)
                }
                let totals = controller.store.displayAssetTotals(asOf: cutoff)
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("截至今天 · 净资产折合 CNY").font(.caption).foregroundStyle(theme.muted)
                        Spacer()
                        Button { hidden.toggle() } label: {
                            Image(systemName: hidden ? "eye.slash" : "eye")
                        }.accessibilityLabel(hidden ? "显示金额" : "隐藏金额")
                    }
                    Text(display(totals?.net)).font(.ledgerHero(34))
                    Divider()
                    HStack {
                        assetMetric("总资产", display(totals?.assets), theme.income)
                        Spacer()
                        assetMetric("总负债", display(totals?.liabilities), theme.expense)
                    }
                }.ledgerCard(radius: 22)
                HStack {
                    Text(controller.store.activeBook?.name ?? "账户").font(.headline)
                    Spacer()
                    Button { add = true } label: { Label("新建账户", systemImage: "plus") }.font(.subheadline)
                }
                LazyVStack(spacing: 9) {
                    ForEach(controller.store.visibleAccounts) { account in
                        HStack(spacing: 12) {
                            Image(systemName: account.kind == .credit ? "creditcard" : "wallet.bifold")
                                .foregroundStyle(theme.accentText).frame(width: 38, height: 38)
                                .background(theme.soft, in: Circle())
                            VStack(alignment: .leading, spacing: 4) {
                                Text(account.name).font(.subheadline.bold())
                                Text("\(account.kind.title) · \(account.currencyCode)").font(.caption).foregroundStyle(theme.muted)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 4) {
                                Text(display(controller.store.displayBalanceMinor(for: account.id, asOf: cutoff), account.currencyCode))
                                if account.currencyCode != "CNY" {
                                    Text("≈ " + display(controller.store.displayAssetBalanceMinor(for: account.id, asOf: cutoff)))
                                        .font(.caption).foregroundStyle(theme.muted)
                                }
                            }.monospacedDigit()
                        }.ledgerCard()
                    }
                }
            }.padding(.horizontal, 16).padding(.vertical, 12)
        }.sheet(isPresented: $add) { NewAccountSheet() }
            .sheet(isPresented: $rates) { CurrencySettingsView() }
    }

    private func assetMetric(_ title: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(theme.muted)
            Text(value).font(.subheadline.weight(.semibold)).foregroundStyle(color).monospacedDigit()
        }
    }
}

private struct NewAccountSheet: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var type = "现金钱包"
    @State private var code = "CNY"
    @State private var balance = ""
    @State private var quote = ""
    @State private var error: String?
    private let types = ["现金钱包", "储蓄卡", "微信钱包", "信用卡", "公交卡", "股票", "其他资产"]

    var body: some View {
        NavigationStack {
            Form {
                TextField("账户名称", text: $name)
                Picker("类型", selection: $type) { ForEach(types, id: \.self) { Text($0) } }
                    .onChange(of: type) { _, type in if type == "信用卡" { code = "CNY" } }
                Picker("原币", selection: $code) {
                    ForEach(type == "信用卡" ? ["CNY"] : LedgerCurrency.codes, id: \.self) { Text($0) }
                }.onChange(of: code) { _, value in quote = controller.rate(value) }
                TextField(type == "信用卡" ? "初始欠款" : "期初余额", text: $balance).keyboardType(.numbersAndPunctuation)
                if code != "CNY" {
                    LabeledContent("1 \(code) 折合 CNY") {
                        TextField("估值汇率", text: $quote).multilineTextAlignment(.trailing).keyboardType(.decimalPad)
                    }
                }
                if let error { Text(error).foregroundStyle(.red) }
            }.navigationTitle("新建账户").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("保存", action: save) }
                }
        }
    }

    private func save() {
        error = controller.store.createReplicaAccount(name: name, note: "", typeID: type, balanceText: balance,
            currencyCode: code, ownerBookID: controller.store.activeBookID, includesInAssets: true,
            selectableForRecords: true, valuationRate: code == "CNY" ? nil : quote)
        if error == nil { dismiss() }
    }
}
