import SwiftUI

/// A draft-only numeric panel. Closing it never writes a ledger entry.
struct ReplicaAmountPanel: View {
    @Environment(\.ledgerInterfaceText) private var interface
    @Environment(\.colorScheme) private var colorScheme
    let title: String
    let heading: String?
    let placeholder: String?
    let emptyClearsAmount: Bool
    let requiresAccount: Bool
    let allowsSignedAmount: Bool
    let currencyCode: String
    let balanceAdjustmentCounts: Binding<Bool>?
    let accent: Color
    let usesTransferExtraKeypad: Bool
    let close: () -> Void
    let accounts: [LedgerAccount]
    let accountTitle: String
    let confirm: (String, UUID?) -> String?
    @StateObject private var calculation: EntryDraft
    @FocusState private var amountFocused: Bool

    init(title: String, initialText: String, initialAccountID: UUID?, accounts: [LedgerAccount], accountTitle: String, accent: Color, heading: String? = nil, placeholder: String? = nil, requiresAccount: Bool = true, emptyClearsAmount: Bool = false, allowsSignedAmount: Bool = false, balanceAdjustmentCounts: Binding<Bool>? = nil, currencyCode: String = "CNY", usesTransferExtraKeypad: Bool = false, close: @escaping () -> Void, confirm: @escaping (String, UUID?) -> String?) {
        self.title = title
        self.heading = heading
        self.placeholder = placeholder
        self.emptyClearsAmount = emptyClearsAmount
        self.requiresAccount = requiresAccount
        self.allowsSignedAmount = allowsSignedAmount
        self.currencyCode = currencyCode
        self.balanceAdjustmentCounts = balanceAdjustmentCounts
        self.accent = accent
        self.usesTransferExtraKeypad = usesTransferExtraKeypad
        self.close = close
        self.confirm = confirm
        self.accounts = accounts
        self.accountTitle = accountTitle
        let draft = EntryDraft(kind: .transfer, accounts: [])
        draft.allowsSignedAmount = allowsSignedAmount
        draft.amountText = !emptyClearsAmount && (Money.parseSignedMinorUnits(initialText) ?? 0) == 0 ? "" : initialText
        draft.accountID = initialAccountID ?? accounts.last?.id
        _calculation = StateObject(wrappedValue: draft)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: close) { ReplicaIcon(name: "filter_record_close", size: 20) }.accessibilityLabel(interface.format("取消%@", interface[title])).frame(width: 32, alignment: .leading)
                Spacer()
                Text(interface[heading ?? title]).font(.system(size: 14, weight: .semibold))
                Spacer()
                Button(calculation.pendingAmountOperation != nil ? "=" : interface["完成"], action: finish).foregroundStyle(.blue).font(.system(size: 14, weight: .semibold)).frame(width: interface.usesEnglish ? 52 : 32, alignment: .trailing)
            }.buttonStyle(.plain).padding(.horizontal, 16).frame(height: 46)
            HStack(spacing: 0) {
                if !calculation.replicaAmountPrefix.isEmpty { Text(calculation.replicaAmountPrefix).font(.system(size: 18)) }
                TextField(placeholder ?? interface.format("请输入%@", interface[title]), text: Binding(get: { calculation.amountText }, set: { calculation.setAmountText($0) }))
                    .textFieldStyle(.plain).font(.system(size: 13.5)).focused($amountFocused).onSubmit(finish)
                    .accessibilityLabel(amountAccessibilityLabel)
                Button {
                    calculation.cancelAmountCalculation()
                    calculation.setAmountText("")
                    calculation.validationMessage = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(heading == "设置预算" ? AnyShapeStyle(Color(.sRGB, white: colorScheme == .dark ? 0.447 : 0.58, opacity: 1)) : AnyShapeStyle(.tertiary))
                        .font(.system(size: 16))
                        .offset(x: heading == "设置预算" ? 7 : 0)
                }.buttonStyle(.plain).accessibilityLabel(interface.format("清空%@", interface[title]))
            }.padding(.horizontal, 12).frame(height: 35).background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 10)).padding(.horizontal, 12)
            if let counts = balanceAdjustmentCounts {
                HStack {
                    Button { counts.wrappedValue.toggle() } label: { HStack(spacing: 3) { Image(systemName: counts.wrappedValue ? "checkmark.circle.fill" : "circle").font(.system(size: 10));Text(interface["将增减金额记为收支"]).font(.system(size: 10)) }.foregroundStyle(Color.primary.opacity(0.4)) }.accessibilityLabel(interface["将余额增减记为收支"])
                    Spacer()
                }.padding(.horizontal, 12).frame(height: 24)
            }
            if requiresAccount && accounts.count > 1 {
                HStack(spacing: 6) {
                    Text(accountTitle).font(.system(size: 9)).foregroundStyle(Color.primary.opacity(0.45))
                    Spacer(minLength: 0)
                    HStack(spacing: 0) {
                        ForEach(accounts) { account in
                            Button { calculation.accountID = account.id } label: {
                                Text(account.name).font(.system(size: 10, weight: .semibold)).lineLimit(1)
                                    .frame(maxWidth: .infinity).frame(height: 18)
                                    .background(calculation.accountID == account.id ? Color.primary.opacity(colorScheme == .dark ? 0.30 : 0.14) : .clear, in: Capsule())
                            }.buttonStyle(.plain).accessibilityAddTraits(calculation.accountID == account.id ? .isSelected : [])
                        }
                    }.frame(width: 185).background(Color.primary.opacity(0.12), in: Capsule())
                }.padding(.horizontal, 14).frame(height: 28).offset(y: 3.5)
            }
            if let error = calculation.validationMessage { Text(error).font(.system(size: 10)).foregroundStyle(.red).frame(height: 20) }
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    HStack(spacing: 0) { number("1"); number("2"); number("3") }
                    HStack(spacing: 0) { number("4"); number("5"); number("6") }
                    HStack(spacing: 0) { number("7"); number("8"); number("9") }
                    HStack(spacing: 0) { number("."); number("0"); number("删除") }
                }
                VStack(spacing: 0) {
                    operation("+ ×", primary: .add, alternate: .multiply)
                    operation("− ÷", primary: .subtract, alternate: .divide)
                    Button(action: finish) {
                        Text(calculation.replicaShowsEquals ? "=" : interface["完成"]).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                            .frame(maxWidth: .infinity, maxHeight: .infinity).background(keypadAccent, in: RoundedRectangle(cornerRadius: 15))
                    }
                    .buttonStyle(ReplicaFlatButtonStyle())
                    .padding(.horizontal, 2)
                    .padding(.top, darkTransferExtraKeypad ? 4 : 3)
                    .padding(.bottom, 3)
                    .accessibilityLabel(calculation.replicaShowsEquals ? interface["等于"] : interface.format("确认%@", interface[title]))
                }.frame(width: operatorColumnWidth)
            }
            .frame(height: heading == "填写金额" ? 207 : 205)
            .padding(.leading, heading == "设置预算" ? 4.5 : 8)
            .padding(.trailing, keypadTrailingInset)
            .padding(.top, heading == "设置预算" ? 11 : heading == "填写金额" ? 10 : 8)
            .padding(.bottom, 8)
        }.frame(width: 346).background(colorScheme == .dark ? Color(white: 0.11) : Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 20))
            .background { ReplicaModalEscapeGuard(active: true, cancel: close) }
            .onAppear { DispatchQueue.main.async { amountFocused = true } }
            .onExitCommand(perform: close)
    }
    private var darkTransferExtraKeypad: Bool { usesTransferExtraKeypad && colorScheme == .dark }
    private var operatorColumnWidth: CGFloat {
        if darkTransferExtraKeypad { return 83.5 }
        return heading == "设置预算" ? 85 : 81
    }
    private var keypadTrailingInset: CGFloat {
        if darkTransferExtraKeypad { return 5 }
        return heading == "设置预算" ? 4.5 : 8
    }
    private var keypadAccent: Color {
        darkTransferExtraKeypad ? Color(red: 1, green: 0.75, blue: 0.13) : accent
    }
    private var amountAccessibilityLabel: String {
        if interface.usesEnglish { return interface[title] + ", " + currencyCode }
        let label = title.hasSuffix("金额") ? title : title + "金额"
        return label + "，" + (currencyCode == "CNY" ? "人民币元" : LedgerCurrency.name(currencyCode) + "（" + currencyCode + "）")
    }

    private func number(_ key: String) -> some View {
        Button {
            if key == "删除" { calculation.replicaDeleteAmountKey() }
            else { calculation.appendAmountKey(key) }
            calculation.validationMessage = nil
        } label: {
            Group {
                if key == "删除" { Image(systemName: "delete.left.fill").font(.system(size: 16)) }
                else { Text(key).font(.system(size: 22)) }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).background(keyBackground, in: RoundedRectangle(cornerRadius: 15)).contentShape(Rectangle()).padding(.horizontal, 2.5).padding(.vertical, 2.5)
        }.buttonStyle(.plain).foregroundStyle(keyForeground)
            .accessibilityLabel(key == "删除" ? interface.format("删除%@最后一位", interface[title]) : key)
    }
    private func operation(_ label: String, primary: AmountOperation, alternate: AmountOperation) -> some View {
        Button { calculation.validationMessage = calculation.replicaOperationKey(primary, alternate: alternate) } label: {
            Text(label).font(.system(size: 21)).frame(maxWidth: .infinity).frame(height: 46.25).background(keyBackground, in: RoundedRectangle(cornerRadius: 15)).contentShape(Rectangle()).padding(.horizontal, 2).padding(.vertical, 2.5)
        }.buttonStyle(.plain).foregroundStyle(keyForeground)
    }
    private var keyBackground: Color { colorScheme == .dark ? Color(white: 0.128) : Color.primary.opacity(0.025) }
    private var keyForeground: Color { colorScheme == .dark ? Color.white : Color(red: 0.25, green: 0.28, blue: 0.33) }
    private func finish() {
        if calculation.pendingAmountOperation != nil {
            calculation.validationMessage = calculation.finishAmountCalculation()
            return
        }
        if emptyClearsAmount && calculation.amountText.isEmpty {
            calculation.validationMessage = confirm("", calculation.accountID)
            return
        }
        let input = calculation.amountText.isEmpty ? "0" : calculation.amountText
        guard let amount = allowsSignedAmount ? Money.parseSignedMinorUnits(input) : Money.parseMinorUnits(input) else { calculation.validationMessage = "请输入有效金额，最多两位小数。"; return }
        calculation.validationMessage = confirm(Money.inputString(amount), calculation.accountID)
    }
}
