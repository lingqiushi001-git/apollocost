import SwiftUI

private struct LedgerPeriodRulesKey: EnvironmentKey {
    static let defaultValue = LedgerPeriodRules()
}

extension EnvironmentValues {
    var ledgerPeriodRules: LedgerPeriodRules {
        get { self[LedgerPeriodRulesKey.self] }
        set { self[LedgerPeriodRulesKey.self] = newValue }
    }
}

@MainActor private final class ReplicaMonthStartSelection: ObservableObject {
    @Published var day: Int
    @Published var error: String?
    init(_ day: Int) { self.day = day }
}

struct ReplicaMonthStartDayPanel: View {
    @Environment(\.ledgerInterfaceText) private var interface
    @StateObject private var selection: ReplicaMonthStartSelection
    let close: () -> Void
    let save: (Int) -> String?

    init(day: Int, close: @escaping () -> Void, save: @escaping (Int) -> String?) {
        _selection = StateObject(wrappedValue: ReplicaMonthStartSelection(day))
        self.close = close
        self.save = save
    }

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Button(interface["取消"], action: close)
                Spacer()
                Text(interface["月开始日"]).font(.headline)
                Spacer()
                Button(interface["完成"]) {
                    selection.error = save(selection.day)
                    if selection.error == nil { close() }
                }
                .foregroundStyle(.blue)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 7), spacing: 8) {
                ForEach(1...28, id: \.self) { day in
                    Button {
                        selection.day = day
                    } label: {
                        Text("\(day)").frame(maxWidth: .infinity).frame(height: 32)
                            .background(selection.day == day ? Color.accentColor.opacity(0.25) : Color.primary.opacity(0.06),
                                        in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(interface.format("每月%@日", String(day)))
                    .accessibilityAddTraits(selection.day == day ? .isSelected : [])
                }
            }
            if let error = selection.error {
                Text(error).font(.footnote).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
        .padding(18).frame(width: 350)
        .background { ReplicaModalEscapeGuard(active: true, cancel: close) }
        .onExitCommand(perform: close)
    }
}

@MainActor private final class ReplicaFeedbackDraftState: ObservableObject {
    @Published var subject = ""
    @Published var description = ""
    @Published var preview: String?
}

struct ReplicaFeedbackDraftPanel: View {
    @StateObject private var state = ReplicaFeedbackDraftState()
    let close: () -> Void
    private var subject: String { state.subject.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var description: String { state.description.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("反馈草稿").font(.headline)
                Spacer()
                Button("关闭", action: close)
            }
            if let preview = state.preview {
                ScrollView {
                    Text(preview).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityLabel("可复制的反馈草稿")
                        .accessibilityValue(preview)
                }.frame(height: 205)
                Button("返回编辑") { state.preview = nil }
            } else {
                TextField("反馈标题", text: $state.subject).accessibilityLabel("反馈标题")
                Text("问题描述").font(.subheadline)
                TextEditor(text: $state.description).font(.body).scrollContentBackground(.hidden)
                    .padding(5).frame(height: 136)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
                    .accessibilityLabel("问题描述")
                HStack {
                    Text("填写现象和复现步骤，可预览并复制。").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("预览草稿") {
                        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
                        state.preview = ["ApolloCost \(version)".trimmingCharacters(in: .whitespaces),
                                         subject, description].filter { !$0.isEmpty }.joined(separator: "\n\n")
                    }.buttonStyle(.borderedProminent).disabled(description.isEmpty)
                }
            }
        }
        .padding(18).frame(width: 454)
        .background { ReplicaModalEscapeGuard(active: true, cancel: close) }
        .onExitCommand(perform: close)
    }
}

struct ReplicaSettingsOption: Identifiable {
    let id: String
    let title: String
    var subtitle: String? = nil
    var value: String? = nil
    var isOn: Binding<Bool>? = nil
    var isEnabled: Bool = true
    var action: (() -> Void)? = nil
    var help: String? = nil
    var choices: [(String, () -> Void)]? = nil
}

struct ReplicaSettingsOptionsPane: View {
    let groups: [[ReplicaSettingsOption]]
    var footer: String? = nil
    var groupSpacing: CGFloat = 20
    var topInset: CGFloat = 9
    var rowHeight: CGFloat = 40
    @Environment(\.colorScheme) private var colorScheme

    private var card: Color { colorScheme == .dark ? Color(white: 28.0 / 255) : .white }
    private var page: Color { Color(white: colorScheme == .dark ? 0.067 : 0.957) }
    private var visibleGroups: [[ReplicaSettingsOption]] { groups.filter { !$0.isEmpty } }

    var body: some View {
        ScrollView {
            VStack(spacing: groupSpacing) {
                ForEach(visibleGroups.indices, id: \.self) { index in
                    let group = visibleGroups[index]
                    VStack(spacing: 0) {
                        ForEach(Array(group.enumerated()), id: \.element.id) { rowIndex, option in
                            if rowIndex > 0 {
                                Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 0.5).padding(.leading, 15)
                            }
                            row(option)
                                .opacity(option.isEnabled ? 1 : 0.45)
                                .help(option.help ?? (option.isEnabled ? "" : "此项暂不可修改"))
                        }
                    }
                    .background(card, in: RoundedRectangle(cornerRadius: 20))
                }
                if let footer, !footer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(footer).font(.system(size: 10)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 15)
                }
            }
            .padding(.leading, 15).padding(.trailing, 16).padding(.top, topInset).padding(.bottom, 20)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .scrollIndicators(.hidden)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(page)
    }

    @ViewBuilder private func row(_ option: ReplicaSettingsOption) -> some View {
        if let binding = option.isOn {
            content(option) {
                Toggle(option.title, isOn: Binding(
                    get: { binding.wrappedValue },
                    set: { if option.isEnabled { binding.wrappedValue = $0 } }
                ))
                .labelsHidden()
                .toggleStyle(RecordSettingsSwitch(onColor: Color(red: 0.29, green: 0.71, blue: 0.98), thumbWidth: 30))
                .disabled(!option.isEnabled)
                .accessibilityLabel(option.title)
                .accessibilityHint(option.help ?? (option.isEnabled ? "" : "此项暂不可修改"))
            }
        } else if let choices = option.choices {
            RecordSettingsMenu { close in
                ForEach(choices.indices, id: \.self) { index in
                    Button(choices[index].0) { close(); choices[index].1() }
                }
            } label: {
                content(option) { Image(systemName: "chevron.right").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary) }
            }
            .disabled(!option.isEnabled)
            .accessibilityLabel(option.title)
        } else if let action = option.action {
            Button {
                if option.isEnabled { action() }
            } label: {
                content(option) {
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            .disabled(!option.isEnabled)
            .accessibilityHint(option.help ?? (option.isEnabled ? "" : "此项暂不可修改"))
        } else {
            content(option) { EmptyView() }
                .accessibilityElement(children: .combine)
                .accessibilityHint(option.help ?? "")
        }
    }

    private func content<Trailing: View>(_ option: ReplicaSettingsOption, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(option.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.primary).lineLimit(1)
                if let subtitle = option.subtitle, !subtitle.isEmpty {
                    Text(subtitle).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 10)
            if let value = option.value {
                Text(value).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            }
            trailing()
        }
        .padding(.horizontal, 15)
        .frame(height: option.subtitle?.isEmpty == false ? 49.75 : rowHeight)
        .contentShape(Rectangle())
    }
}

@MainActor private final class ReplicaDailyReminderDraft: ObservableObject {
    @Published var isEnabled: Bool
    @Published var selectedTime: Date
    @Published var error: String?

    init(initialMinute: Int?) {
        let minute = initialMinute ?? 20 * 60
        isEnabled = initialMinute != nil
        let now = Date()
        selectedTime = Calendar.current.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: now) ?? now
    }
}

struct ReplicaDailyReminderPanel: View {
    @Environment(\.ledgerInterfaceText) private var interface
    @StateObject private var draft: ReplicaDailyReminderDraft
    let close: () -> Void
    let save: (Int?) -> String?

    init(initialMinute: Int?, close: @escaping () -> Void, save: @escaping (Int?) -> String?) {
        self.close = close
        self.save = save
        _draft = StateObject(wrappedValue: ReplicaDailyReminderDraft(initialMinute: initialMinute))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(interface["每日提醒"]).font(.headline)
            Toggle(interface["开启每日提醒"], isOn: $draft.isEnabled)
            DatePicker(interface["提醒时间"], selection: $draft.selectedTime, displayedComponents: .hourAndMinute)
                .disabled(!draft.isEnabled)
            if let error = draft.error { Text(interface[error]).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button(interface["取消"], action: close).keyboardShortcut(.cancelAction)
                Button(interface["完成"]) {
                    let calendar = Calendar.current
                    let minute = calendar.component(.hour, from: draft.selectedTime) * 60 +
                        calendar.component(.minute, from: draft.selectedTime)
                    draft.error = save(draft.isEnabled ? minute : nil)
                    if draft.error == nil { close() }
                }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 370)
        .background { ReplicaModalEscapeGuard(active: true, cancel: close) }
    }
}
