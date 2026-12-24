import ApolloCostCore
import SwiftUI

struct CurrencySettingsView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerTheme) private var theme
    @State private var editor: RateEditor?
    @State private var error: String?

    private struct RateEditor: Identifiable {
        let id: String
        let value: String
    }

    private var enabledForeignCodes: Set<String> {
        Set(LedgerIOSQuickRecordPolicy.enabledForeignCurrencies(in: controller.store.recordPreferencesSnapshot))
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(LedgerCurrency.codes, id: \.self) { code in
                        let rate = controller.rate(code)
                        HStack(spacing: 12) {
                            Group {
                                if code == "CNY" {
                                    currencyInfoRow(code: code, rate: rate)
                                } else {
                                    Button {
                                        editor = RateEditor(id: code, value: rate)
                                    } label: {
                                        currencyInfoRow(code: code, rate: rate)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            if code != "CNY" {
                                Toggle("启用\(LedgerCurrency.name(code))记账", isOn: foreignBinding(for: code))
                                    .labelsHidden()
                            }
                        }
                    }.listRowBackground(theme.card)
                } header: {
                    Text("1 单位原币折合人民币")
                } footer: {
                    Text("启用任意外币后，记账页顶栏将显示币种切换胶囊。点击汇率可自定义当前账本汇率，已保存账单保留成交汇率。")
                }
            }.scrollContentBackground(.hidden).background(theme.background)
                .environment(\.defaultMinListRowHeight, 48)
                .listSectionSpacing(16)
                .tint(theme.accentText)
                .navigationTitle("汇率管理").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
                .ledgerSettingsError($error)
        }.sheet(item: $editor) { item in EditRateView(code: item.id, initialValue: item.value) }
    }

    private func currencyInfoRow(code: String, rate: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(LedgerCurrency.name(code)) · \(code)").font(.subheadline.bold())
                Text(code == "CNY" ? "记账本位币" : controller.store.customRate(for: code) == nil ? "本账本离线参考" : "本地自定义汇率")
                    .font(.caption).foregroundStyle(theme.muted)
            }
            Spacer()
            Text(rate.isEmpty ? "待设置" : rate).monospacedDigit().foregroundStyle(theme.text)
            if code != "CNY" {
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(theme.muted)
            }
        }
        .contentShape(Rectangle())
    }

    private func foreignBinding(for code: String) -> Binding<Bool> {
        Binding(
            get: { enabledForeignCodes.contains(code) },
            set: { enabled in
                var updated = enabledForeignCodes
                if enabled {
                    updated.insert(code)
                } else {
                    updated.remove(code)
                }
                let orderedForeign = LedgerRecordCurrencyOptions.foreignCodes.filter { updated.contains($0) }
                let message = controller.store.updateRecordPreferences {
                    $0.enabledCurrencyCodes = ["CNY"] + orderedForeign
                }
                if let message { error = message }
            }
        )
    }
}

private struct EditRateView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerTheme) private var theme
    let code: String
    @State private var value: String
    @State private var error: String?

    init(code: String, initialValue: String) {
        self.code = code
        _value = State(initialValue: initialValue)
    }

    var body: some View {
        NavigationStack {
            LedgerForm {
                Section("1 \(code) 折合 CNY") {
                    TextField("人民币汇率", text: $value).keyboardType(.decimalPad).monospacedDigit()
                }
                if controller.store.customRate(for: code) != nil {
                    Button("恢复本账本离线参考") { save(nil) }
                }
                if let error { Text(error).foregroundStyle(theme.expense) }
            }.navigationTitle("编辑\(LedgerCurrency.name(code))汇率").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") { save(value.trimmingCharacters(in: .whitespacesAndNewlines)) }
                    }
                }
        }
        .tint(theme.accentText)
        .presentationDetents([.medium, .large])
    }

    private func save(_ rate: String?) {
        error = controller.store.setCustomRate(rate, for: code)
        if error == nil { dismiss() }
    }
}
