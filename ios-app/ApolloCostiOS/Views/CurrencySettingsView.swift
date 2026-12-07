import ApolloCostCore
import SwiftUI

struct CurrencySettingsView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerTheme) private var theme
    @State private var editor: RateEditor?

    private struct RateEditor: Identifiable {
        let id: String
        let value: String
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(LedgerCurrency.codes, id: \.self) { code in
                        let rate = controller.rate(code)
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("\(LedgerCurrency.name(code)) · \(code)").font(.subheadline.bold())
                                Text(code == "CNY" ? "记账本位币" : controller.store.customRate(for: code) == nil ? "本账本离线参考" : "本地自定义汇率")
                                    .font(.caption).foregroundStyle(theme.muted)
                            }
                            Spacer()
                            Text(rate.isEmpty ? "待设置" : rate).monospacedDigit()
                            if code != "CNY" { Image(systemName: "chevron.right").font(.caption2) }
                        }.contentShape(Rectangle()).accessibilityAddTraits(code == "CNY" ? [] : .isButton)
                            .onTapGesture { if code != "CNY" { editor = RateEditor(id: code, value: rate) } }
                    }.listRowBackground(theme.card)
                } header: {
                    Text("1 单位原币折合人民币")
                } footer: {
                    Text("自定义汇率优先用于新账单。已保存的账单保留成交汇率，外币账户按开户时的估值汇率折算。")
                }
            }.scrollContentBackground(.hidden).background(theme.background)
                .navigationTitle("汇率管理").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
        }.sheet(item: $editor) { item in EditRateView(code: item.id, initialValue: item.value) }
    }
}

private struct EditRateView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.dismiss) private var dismiss
    let code: String
    @State private var value: String
    @State private var error: String?

    init(code: String, initialValue: String) {
        self.code = code
        _value = State(initialValue: initialValue)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("1 \(code) 折合 CNY") {
                    TextField("人民币汇率", text: $value).keyboardType(.decimalPad).monospacedDigit()
                }
                if controller.store.customRate(for: code) != nil {
                    Button("恢复本账本离线参考") { save(nil) }
                }
                if let error { Text(error).foregroundStyle(.red) }
            }.navigationTitle("编辑\(LedgerCurrency.name(code))汇率").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") { save(value.trimmingCharacters(in: .whitespacesAndNewlines)) }
                    }
                }
        }.presentationDetents([.medium, .large])
    }

    private func save(_ rate: String?) {
        error = controller.store.setCustomRate(rate, for: code)
        if error == nil { dismiss() }
    }
}
