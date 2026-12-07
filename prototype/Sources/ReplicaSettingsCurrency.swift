import SwiftUI
import Combine

@MainActor private final class ReplicaSettingsCurrencyState: ObservableObject {
    struct RateEdit {
        let code: String
        let expected: LedgerRecordCurrencyValues
        var text: String
    }

    let scopeID: ObjectIdentifier
    @Published var query = ""
    @Published var defaultChoice: LedgerRecordCurrencyValues?
    @Published var rateEdit: RateEdit?
    @Published var rateActionsCode: String?
    var rateActionBaseline: LedgerRecordCurrencyValues?
    @Published var error: String?
    var dragStart: LedgerRecordCurrencyValues?
    init(scopeID: ObjectIdentifier) { self.scopeID = scopeID }
}

struct ReplicaSettingsCurrencyPane: View {
    private struct DragPreview {
        let code: String
        let offset: CGFloat
    }

    let values: LedgerRecordCurrencyValues
    let rate: (String) -> String
    let save: (LedgerRecordCurrencyValues, LedgerRecordCurrencyValues, ObjectIdentifier) -> String?
    @StateObject private var state: ReplicaSettingsCurrencyState
    @GestureState private var dragPreview: DragPreview?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.ledgerInterfaceText) private var interface
    private let rowHeight: CGFloat = 46

    init(values: LedgerRecordCurrencyValues, scopeID: ObjectIdentifier, rate: @escaping (String) -> String,
         save: @escaping (LedgerRecordCurrencyValues, LedgerRecordCurrencyValues, ObjectIdentifier) -> String?) {
        self.values = values; self.rate = rate; self.save = save
        _state = StateObject(wrappedValue: ReplicaSettingsCurrencyState(scopeID: scopeID))
    }

    private var options: LedgerRecordCurrencyOptions { .init(values: values) }
    private var card: Color { scheme == .dark ? Color(white: 28.0 / 255) : .white }
    private var policyTitle: String {
        options.mode == .fixed ? LedgerCurrency.name(options.defaultCode) : options.mode.title
    }

    private func commit(_ proposed: LedgerRecordCurrencyValues, expected: LedgerRecordCurrencyValues) -> Bool {
        state.error = save(expected, proposed, state.scopeID)
        return state.error == nil
    }

    private var overlayOpen: Bool { state.defaultChoice != nil || state.rateEdit != nil }

    private func openRate(_ code: String) {
        state.error = nil
        if values.customCurrencyRates?[code] == nil {
            editRate(code, expected: values)
        } else {
            state.rateActionBaseline = values
            state.rateActionsCode = code
        }
    }

    private func editRate(_ code: String, expected: LedgerRecordCurrencyValues) {
        state.rateEdit = .init(code: code, expected: expected, text: expected.customCurrencyRates?[code] ?? rate(code))
    }

    private func closeRate() {
        state.rateEdit = nil
        state.error = nil
    }

    private func saveRate(_ edit: ReplicaSettingsCurrencyState.RateEdit) {
        let text = edit.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard LedgerCurrency.isValidCustomRate(text, for: edit.code) else {
            state.error = interface["请输入大于零且最多十位小数的有效汇率。"]
            return
        }
        if commit(edit.expected.changingRate(for: edit.code, to: text), expected: edit.expected) { closeRate() }
    }

    private func choose(_ mode: LedgerRecordCurrencyMode) {
        if mode == .fixed {
            state.error = nil
            state.defaultChoice = values
            return
        }
        var proposed = values; proposed.mode = mode.rawValue
        _ = commit(proposed, expected: values)
    }

    private func toggle(_ code: String) {
        guard code != "CNY" else { return }
        var codes = options.enabledCodes
        if codes.contains(code) { codes.removeAll { $0 == code } }
        else { codes.append(code) }
        var proposed = values
        proposed.enabledCodes = LedgerRecordCurrencyOptions.supportedCodes.filter(codes.contains)
        _ = commit(proposed, expected: values)
    }

    private func move(_ code: String, by offset: Int, expected: LedgerRecordCurrencyValues) {
        guard state.query.isEmpty else { return }
        let proposed = expected.movingCurrency(code, by: offset)
        guard proposed != expected else { return }
        _ = commit(proposed, expected: expected)
    }

    private func reorderGesture(_ code: String) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named("currencyRows"))
            .updating($dragPreview) { movement, preview, _ in
                preview = DragPreview(code: code, offset: movement.translation.height)
            }
            .onChanged { _ in
                if state.dragStart == nil { state.dragStart = values }
            }
            .onEnded { movement in
                defer { state.dragStart = nil }
                guard let start = state.dragStart else { return }
                move(code, by: Int((movement.translation.height / (rowHeight + 0.5)).rounded()), expected: start)
            }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 13) {
                VStack(spacing: 8) {
                    HStack {
                        Text("本位币").font(.system(size: 14, weight: .semibold))
                        Spacer()
                        Text("人民币").font(.system(size: 12)).foregroundStyle(.secondary)
                    }.padding(.horizontal, 15).frame(height: 40)
                        .background(card, in: Capsule())
                    policyRow
                }

                VStack(spacing: 7) {
                    HStack {
                        Text(interface["货币列表（长按可排序）"]).font(.system(size: 10)).foregroundStyle(.secondary)
                        Spacer()
                        Button("选择全部") {
                            var proposed = values; proposed.enabledCodes = LedgerRecordCurrencyOptions.supportedCodes
                            _ = commit(proposed, expected: values)
                        }.font(.system(size: 10)).foregroundStyle(.blue).buttonStyle(.plain)
                    }
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").font(.system(size: 13)).foregroundStyle(.secondary)
                        TextField("搜索货币", text: $state.query).textFieldStyle(.plain).accessibilityLabel("搜索货币")
                    }.padding(.horizontal, 10).frame(height: 28).background(card, in: Capsule())
                    VStack(spacing: 0) {
                        ForEach(visibleCurrencyCodes, id: \.self) { code in
                            if code != visibleCurrencyCodes.first {
                                Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 0.5).padding(.leading, 15)
                            }
                            currencyRow(code)
                        }
                    }.background(card, in: RoundedRectangle(cornerRadius: 20))
                        .coordinateSpace(name: "currencyRows")
                }
                if !overlayOpen, let error = state.error {
                    Text(error).font(.system(size: 11)).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading)
                }
                Text(interface["自定义汇率优先于本账本的历史流水和账户估值参考。已保存的账单与账户估值不受影响。"])
                    .font(.system(size: 10)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }.padding(.horizontal, 14).padding(.top, 6).padding(.bottom, 20)
        }
        .background(Color(white: scheme == .dark ? 0.067 : 0.957))
        .onChange(of: dragPreview?.code) { if $0 == nil { state.dragStart = nil } }
        .allowsHitTesting(!overlayOpen).accessibilityHidden(overlayOpen)
        .overlay {
            if let expected = state.defaultChoice {
                ZStack {
                    Color.black.opacity(0.3)
                    VStack(spacing: 8) {
                    ReplicaCurrencyPanel(selectedCode: LedgerRecordCurrencyOptions(values: expected).defaultCode,
                        codes: LedgerRecordCurrencyOptions(values: expected).enabledCodes,
                        showsDone: true, rate: { code in
                            let value = rate(code)
                            return value.isEmpty ? "—" : value
                        }, close: { state.defaultChoice = nil; state.error = nil }, select: { code in
                            var proposed = expected; proposed.mode = LedgerRecordCurrencyMode.fixed.rawValue; proposed.defaultCode = code
                            if commit(proposed, expected: expected) { state.defaultChoice = nil }
                        })
                    if let error = state.error {
                        Text(error).font(.system(size: 11)).foregroundStyle(.red).padding(10)
                            .frame(maxWidth: 385).background(card, in: RoundedRectangle(cornerRadius: 10))
                    }
                    }
                }
            } else if let edit = state.rateEdit {
                ZStack {
                    Color.black.opacity(0.3).contentShape(Rectangle()).onTapGesture(perform: closeRate)
                    rateEditor(edit)
                }
            }
        }
    }

    private func rateEditor(_ edit: ReplicaSettingsCurrencyState.RateEdit) -> some View {
        VStack(spacing: 14) {
            HStack {
                Button(action: closeRate) { Image(systemName: "xmark") }
                    .accessibilityLabel(interface["取消修改汇率"])
                Spacer()
                Text(interface["修改汇率"]).font(.system(size: 13, weight: .semibold))
                Spacer()
                Button(interface["完成"]) { saveRate(edit) }.foregroundStyle(.blue)
            }.buttonStyle(.plain)
            HStack(spacing: 9) {
                Text("1 \(edit.code) =")
                TextField(interface["请输入汇率"], text: Binding(
                    get: { state.rateEdit?.text ?? "" }, set: { state.rateEdit?.text = $0; state.error = nil }
                ))
                .textFieldStyle(.plain)
                .monospacedDigit()
                .accessibilityLabel(interface["自定义汇率"])
                .onSubmit { if let current = state.rateEdit { saveRate(current) } }
                Text("CNY")
            }.padding(10).background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))
            if let error = state.error {
                Text(error).font(.system(size: 11)).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(16).frame(width: 365)
        .background(card, in: RoundedRectangle(cornerRadius: 18))
        .background { ReplicaModalEscapeGuard(active: true, cancel: closeRate) }
    }

    private var visibleCurrencyCodes: [String] {
        options.foreignOrder.filter {
            state.query.isEmpty || ($0 + LedgerCurrency.name($0)).localizedCaseInsensitiveContains(state.query)
        }
    }

    private var policyRow: some View {
        let modes = LedgerRecordCurrencyMode.allCases
        return ReplicaNativePopup(label: "记账时货币选择，" + policyTitle,
            choices: modes.map { mode in (mode.title, { choose(mode) }) },
            selectedIndex: modes.firstIndex(of: options.mode))
            .frame(maxWidth: .infinity)
            .frame(height: 40)
            .background(card, in: Capsule())
            .overlay {
                HStack {
                    Text("记账时货币选择").font(.system(size: 14, weight: .semibold))
                    Spacer()
                    Text(policyTitle).font(.system(size: 12)).foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.system(size: 10)).foregroundStyle(.secondary)
                }.padding(.horizontal, 15).allowsHitTesting(false).accessibilityHidden(true)
            }
    }

    private func currencyRow(_ code: String) -> some View {
        let isEnabled = options.enabledCodes.contains(code)
        let referenceRate = rate(code)
        let isDragging = dragPreview?.code == code
        return HStack(spacing: 9) {
            Button { toggle(code) } label: {
                Image(systemName: isEnabled ? "checkmark.square.fill" : "square")
                    .font(.system(size: 15)).foregroundStyle(isEnabled ? Color.blue : Color.secondary)
                    .frame(width: 18, height: 28)
            }.buttonStyle(.plain)
                .accessibilityLabel("启用" + LedgerCurrency.name(code))
                .accessibilityValue(isEnabled ? "开启" : "关闭")
            HStack(spacing: 9) {
                ReplicaIcon(name: "Currency_" + code, size: 23, template: false).clipShape(Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(LedgerCurrency.name(code)).font(.system(size: 14, weight: .semibold))
                    Text(code + "(" + LedgerCurrency.symbol(code) + ")").font(.system(size: 10)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .frame(maxHeight: .infinity).contentShape(Rectangle())
            .onTapGesture { openRate(code) }
            .gesture(reorderGesture(code), including: state.query.isEmpty ? .all : .none)
            .accessibilityElement(children: .combine)
            .accessibilityActions {
                if state.query.isEmpty, code != options.foreignOrder.first {
                    Button(interface["向上移动"]) { move(code, by: -1, expected: values) }
                }
                if state.query.isEmpty, code != options.foreignOrder.last {
                    Button(interface["向下移动"]) { move(code, by: 1, expected: values) }
                }
            }
            Button { openRate(code) } label: {
                HStack(spacing: 6) {
                    Text(referenceRate.isEmpty ? "—" : referenceRate).font(.system(size: 13))
                    Image(systemName: "chevron.right").font(.system(size: 10))
                }.foregroundStyle(.secondary).frame(height: rowHeight).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityLabel(interface.format("修改%@汇率", LedgerCurrency.name(code)))
                .accessibilityValue(referenceRate.isEmpty ? "—" : referenceRate)
                .confirmationDialog(interface["自定义汇率"], isPresented: Binding(
                    get: { state.rateActionsCode == code },
                    set: { if !$0, state.rateActionsCode == code { state.rateActionsCode = nil } }
                ), titleVisibility: .visible) {
                    Button(interface["修改汇率"]) {
                        if let expected = state.rateActionBaseline { editRate(code, expected: expected) }
                    }
                    Button(interface["恢复参考汇率"]) {
                        if let expected = state.rateActionBaseline {
                            _ = commit(expected.changingRate(for: code, to: nil), expected: expected)
                        }
                    }
                    Button(interface["取消"], role: .cancel) {}
                }
        }
        .padding(.horizontal, 15).frame(height: rowHeight)
        .background(isDragging ? card : .clear)
        .offset(y: isDragging ? dragPreview?.offset ?? 0 : 0)
        .zIndex(isDragging ? 1 : 0)
    }
}
