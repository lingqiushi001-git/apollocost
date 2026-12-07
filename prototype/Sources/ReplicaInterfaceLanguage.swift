import SwiftUI

struct LedgerInterfaceText {
    let mode: LedgerInterfaceLanguage

    private static let englishBundle = Bundle.main.url(forResource: "en", withExtension: "lproj")
        .flatMap(Bundle.init(url:))

    var usesEnglish: Bool { mode.resolved(preferredLanguages: Locale.preferredLanguages) == .english }

    func format(_ pattern: String, _ values: String...) -> String {
        String(format: self[pattern], arguments: values)
    }

    func monthTitle(_ month: Int) -> String {
        guard usesEnglish, (1...12).contains(month) else { return "\(month)月" }
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US")
        return calendar.shortMonthSymbols[month - 1]
    }

    func yearTitle(_ year: Int) -> String {
        usesEnglish ? String(year) : "\(year)年"
    }

    subscript(_ original: String) -> String {
        guard usesEnglish else { return original }
        return Self.englishBundle?.localizedString(forKey: original, value: original, table: "ApolloInterface") ?? original
    }
}

private struct LedgerInterfaceTextKey: EnvironmentKey {
    static let defaultValue = LedgerInterfaceText(mode: .system)
}

extension EnvironmentValues {
    var ledgerInterfaceText: LedgerInterfaceText {
        get { self[LedgerInterfaceTextKey.self] }
        set { self[LedgerInterfaceTextKey.self] = newValue }
    }
}

@MainActor private final class ReplicaLanguageSelection: ObservableObject {
    @Published var choice: LedgerInterfaceLanguage
    @Published var error: String?
    init(_ choice: LedgerInterfaceLanguage) { self.choice = choice }
}

@MainActor struct ReplicaLanguagePanel: View {
    @Environment(\.ledgerInterfaceText) private var interface
    @StateObject private var selection: ReplicaLanguageSelection
    let close: () -> Void
    let save: (LedgerInterfaceLanguage) -> String?

    init(initial: LedgerInterfaceLanguage, close: @escaping () -> Void,
         save: @escaping (LedgerInterfaceLanguage) -> String?) {
        _selection = StateObject(wrappedValue: ReplicaLanguageSelection(initial))
        self.close = close
        self.save = save
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(interface["语言设置"]).font(.headline)
            ForEach(LedgerInterfaceLanguage.allCases, id: \.self) { language in
                Button {
                    selection.choice = language
                } label: {
                    HStack {
                        Text(interface[language.title])
                        Spacer()
                        if selection.choice == language { Image(systemName: "checkmark").foregroundStyle(.blue) }
                    }.contentShape(Rectangle()).frame(minHeight: 28)
                }.buttonStyle(.plain)
                    .accessibilityAddTraits(selection.choice == language ? .isSelected : [])
            }
            if let error = selection.error { Text(error).font(.footnote).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button(interface["取消"], action: close).keyboardShortcut(.cancelAction)
                Button(interface["完成"]) {
                    selection.error = save(selection.choice)
                    if selection.error == nil { close() }
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 340)
            .background { ReplicaModalEscapeGuard(active: true, cancel: close) }
            .onExitCommand(perform: close)
    }
}
