import SwiftUI
import Combine

struct ReplicaCurrencyPanel: View {
    @Environment(\.colorScheme) private var colorScheme
    let selectedCode: String
    var showsSelection = false
    var codes: [String] = LedgerCurrency.codes
    var showsDone = false
    let rate: (String) -> String
    let close: () -> Void
    let select: (String) -> Void
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: close) { ReplicaIcon(name: "filter_record_close", size: 16).foregroundStyle(.secondary) }.frame(width: 28, alignment: .leading).accessibilityLabel("取消选择货币")
                Spacer()
                Text("选择货币").font(.system(size: 13, weight: .semibold))
                Spacer()
                if showsDone {
                    Button("完成", action: close).font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color(red: 0.31, green: 0.68, blue: 0.98))
                        .frame(width: 28, alignment: .trailing)
                } else {
                    Color.clear.frame(width: 28)
                }
            }.buttonStyle(.plain).padding(.horizontal, 16).frame(height: 39).offset(y: 3)
            Text("汇率根据本位币显示").font(.system(size: 10)).foregroundStyle(Color.primary.opacity(0.5)).frame(maxWidth: .infinity).frame(height: 16).background(Color.primary.opacity(0.015))
            ForEach(codes, id: \.self) { code in
                Button { select(code) } label: {
                    VStack(spacing: 0) {
                        HStack(spacing: 8) {
                            ReplicaIcon(name: "Currency_" + code, size: 23, template: false).clipShape(Circle())
                            VStack(alignment: .leading, spacing: 1) {
                                Text(LedgerCurrency.name(code)).font(.system(size: 13, weight: .semibold)).foregroundStyle(.primary)
                                Text(code + "(" + LedgerCurrency.symbol(code) + ")").font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if showsSelection && selectedCode == code { ReplicaIcon(name: "currency_checkmark", size: 13).foregroundStyle(.blue) }
                            Text(rate(code)).font(.system(size: 13)).foregroundStyle(Color.primary.opacity(0.5))
                        }.padding(.horizontal, 14).frame(height: 49.5).contentShape(Rectangle())
                        if code != codes.last { Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.5).padding(.leading, 15) }
                    }
                }.buttonStyle(.plain).accessibilityLabel("选择" + LedgerCurrency.name(code))
            }
        }.padding(.bottom, 7).frame(width: 385).background(colorScheme == .dark ? Color(white: 0.12) : Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 20)).background { ReplicaModalEscapeGuard(active: true, cancel: close) }.onExitCommand(perform: close)
    }
}

@MainActor private final class ReplicaExchangeState: ObservableObject {
    @Published var amount: String
    @Published var rate: String
    @Published var converted: String
    @Published var error: String?
    @Published var precision = 8
    @Published var showsPrecision = false
    init(amount: String, rate: String) {
        self.amount = amount; self.rate = rate
        self.converted = Money.parseMinorUnits(amount).flatMap { LedgerCurrency.convert($0, rate: rate) }.map(Money.inputString) ?? ""
    }
    func calculate() { converted = Money.parseMinorUnits(amount).flatMap { LedgerCurrency.convert($0, rate: rate) }.map(Money.inputString) ?? ""; error = nil }
}

struct ReplicaExchangePanel: View {
    @Environment(\.ledgerInterfaceText) private var interface
    @Environment(\.colorScheme) private var colorScheme
    let code: String
    let initialRate: String
    let close: () -> Void
    let confirm: (String, String) -> String?
    @StateObject private var state: ReplicaExchangeState
    @FocusState private var focus: Int?
    init(code: String, amount: String, rate: String, close: @escaping () -> Void, confirm: @escaping (String, String) -> String?) {
        self.code = code; self.initialRate = rate; self.close = close; self.confirm = confirm
        _state = StateObject(wrappedValue: ReplicaExchangeState(amount: amount, rate: rate))
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 5) {
                Button(action: close) { ReplicaIcon(name: "filter_record_close", size: 20) }.frame(width: 60, alignment: .leading).accessibilityLabel("取消设置汇率")
                Text("设置汇率").font(.system(size: 14, weight: .semibold))
                Button { focus = nil; state.showsPrecision.toggle() } label: {
                    Text("精度调整（\(state.precision)位）").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.blue).padding(.horizontal, 5).padding(.vertical, 2).overlay(Capsule().strokeBorder(Color.primary.opacity(0.05), lineWidth: 0.5))
                }.accessibilityLabel("调整汇率精度")
                Spacer(minLength: 0)
                Button("完成") {
                    guard let amount = Money.parseMinorUnits(state.amount), let converted = LedgerCurrency.convert(amount, rate: state.rate), converted > 0 else { state.error = "请输入有效金额和汇率。"; return }
                    guard Money.parseMinorUnits(state.converted) == converted else { state.error = "换算金额与当前汇率不一致，请检查输入。"; return }
                    state.error = confirm(state.amount, state.rate)
                }.foregroundStyle(.blue).font(.system(size: 14, weight: .semibold))
            }.buttonStyle(.plain).padding(.horizontal, 16).frame(height: 42).offset(y: 3)
            VStack(spacing: 0) {
                HStack(spacing: 3) {
                    Text("账单金额(\(code))").font(.system(size: 14))
                    Image(systemName: "arrow.left.arrow.right").font(.system(size: 10)).foregroundStyle(.secondary)
                    TextField("点击填写账单金额", text: $state.amount).focused($focus, equals: 0).accessibilityLabel("原币金额").onChange(of: state.amount) { _ in state.calculate() }
                }.frame(height: 35)
                Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.5)
                HStack(spacing: 3) {
                    Text("汇率").font(.system(size: 14))
                    Button("重置汇率") { focus = 1; state.rate = LedgerCurrency.roundedRate(initialRate, precision: state.precision) ?? initialRate; state.calculate() }.disabled(initialRate.isEmpty).buttonStyle(.plain).font(.system(size: 8, weight: .semibold)).foregroundStyle(.blue).padding(.horizontal, 2).overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color.primary.opacity(0.04), lineWidth: 0.5))
                    TextField(interface["点击填写汇率"], text: $state.rate).focused($focus, equals: 1).foregroundStyle(.blue).accessibilityLabel(interface["汇率"]).onChange(of: state.rate) { _ in if focus != 2 { state.calculate() } }
                }.frame(height: 34)
                Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.5)
                HStack(spacing: 3) {
                    Text("换算金额(CNY)").font(.system(size: 14))
                    Image(systemName: "arrow.left.arrow.right").font(.system(size: 10)).foregroundStyle(.secondary)
                    TextField("请输入换算金额", text: $state.converted).focused($focus, equals: 2).accessibilityLabel("换算金额").onChange(of: state.converted) { value in
                        if focus == 2, let original = Money.parseMinorUnits(state.amount), let base = Money.parseMinorUnits(value) {
                            if let rate = LedgerCurrency.rate(original: original, converted: base, precision: state.precision) { state.rate = rate; state.error = nil }
                            else { state.error = "当前汇率精度无法表示这组金额。" }
                        }
                    }
                }.frame(height: 34)
            }.disabled(state.showsPrecision).textFieldStyle(.plain).font(.system(size: 14)).multilineTextAlignment(.trailing).padding(.horizontal, 12).background(Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.025), in: RoundedRectangle(cornerRadius: 13)).padding(.horizontal, 8)
            Text("\(state.amount.isEmpty ? "0" : state.amount) × \(state.rate.isEmpty ? "—" : state.rate) ≈ \(state.converted.isEmpty ? "0.00" : state.converted)").font(.system(size: 11)).foregroundStyle(Color.primary.opacity(0.35)).frame(height: 32)
            if initialRate.isEmpty {
                Text(interface["没有可用的本机参考汇率，请填写已核实的汇率。"])
                    .font(.system(size: 10)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).padding(.horizontal, 12).padding(.bottom, 8)
            }
            if let error = state.error { Text(interface[error]).font(.system(size: 10)).foregroundStyle(.red).padding(.horizontal, 12).padding(.bottom, 8) }
        }.frame(width: 308).background(colorScheme == .dark ? Color(white: 0.11) : Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 20))
            .overlay(alignment: .topLeading) {
                if state.showsPrecision {
                    VStack(spacing: 0) {
                        ForEach(6...10, id: \.self) { digits in
                            Button {
                                if let rounded = LedgerCurrency.roundedRate(state.rate, precision: digits) {
                                    state.precision = digits; state.rate = rounded; state.calculate()
                                } else { state.error = "该精度无法表示当前汇率，请调整汇率。" }
                                state.showsPrecision = false
                            } label: { Text("小数点后 \(digits) 位").font(.system(size: 14)).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).frame(height: 37.5).contentShape(Rectangle()) }
                                .buttonStyle(.plain)
                            if digits != 10 { Rectangle().fill(Color.primary.opacity(0.16)).frame(height: 0.5) }
                        }
                    }.frame(width: 188).background(colorScheme == .dark ? Color(white: 0.12) : Color.white, in: RoundedRectangle(cornerRadius: 12)).shadow(color: .black.opacity(0.15), radius: 12, y: 5).offset(x: 60, y: 48).zIndex(1)
                }
            }
            .background { ReplicaModalEscapeGuard(active: true) { if state.showsPrecision { state.showsPrecision = false; focus = 1 } else { close() } } }
            .onAppear { DispatchQueue.main.async { focus = 0 } }
            .onExitCommand { if state.showsPrecision { state.showsPrecision = false } else { close() } }
    }
}
