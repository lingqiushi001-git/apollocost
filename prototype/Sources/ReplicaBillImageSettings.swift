import SwiftUI

/// The host persists these bindings in the current local preference scope.
/// This page never opens an image picker, requests permissions or contacts a cloud service.
struct ReplicaBillImageSettingsPane: View {
    @Binding var enabled: Bool
    @Binding var quality: String
    @Binding var showsInList: Bool
    @Environment(\.colorScheme) private var scheme

    private var page: Color { Color(white: scheme == .dark ? 0.067 : 0.957) }
    private var card: Color { scheme == .dark ? Color(white: 28.0 / 255) : .white }
    private let sourceBlue = Color(red: 0.29, green: 0.71, blue: 0.98)

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                settingRow("账单图片", subtitle: "记录账单可添加图片") {
                    preferenceSwitch("账单图片", binding: $enabled)
                }
                settingRow("图片保存位置") {
                    Text("本机存储").font(.system(size: 12)).foregroundStyle(valueColor)
                }
                .accessibilityElement(children: .combine)
                .accessibilityHint("当前仅支持本机存储；未启用云端保存。")

                RecordSettingsMenu { close in
                    ForEach(LedgerImageQuality.allCases, id: \.rawValue) { choice in
                        Button(choice.rawValue) {
                            close()
                            quality = choice.rawValue
                        }
                        .accessibilityAddTraits(LedgerImageQuality.normalized(quality) == choice ? .isSelected : [])
                    }
                } label: {
                    settingRow("清晰度偏好", subtitle: "清晰度会影响文件大小以及显示效果") {
                        Text(LedgerImageQuality.normalized(quality).rawValue)
                            .font(.system(size: 12)).foregroundStyle(valueColor)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .medium)).foregroundStyle(valueColor)
                    }
                }
                .accessibilityLabel("清晰度偏好")
                .accessibilityValue(LedgerImageQuality.normalized(quality).rawValue)
                .help("仅影响新添加图片的清晰度和文件大小，已有图片保持原样。")

                settingRow("账单列表展示图片") {
                    preferenceSwitch("账单列表展示图片", binding: $showsInList)
                }

            }
            .padding(.leading, 15).padding(.trailing, 16)
            .padding(.top, 4).padding(.bottom, 20)
        }
        .scrollIndicators(.hidden)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(page)
    }

    private func preferenceSwitch(_ title: String, binding: Binding<Bool>) -> some View {
        Toggle(title, isOn: binding).labelsHidden()
            .toggleStyle(RecordSettingsSwitch(onColor: sourceBlue, thumbWidth: 30))
            .accessibilityLabel(title)
    }

    private var valueColor: Color { Color(white: scheme == .dark ? 0.52 : 0.45) }

    private func settingRow<Trailing: View>(_ title: String, subtitle: String? = nil,
                                            @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14, weight: .regular)).foregroundStyle(.primary)
                    .lineLimit(1)
                if let subtitle {
                    Text(subtitle).font(.system(size: 9.5))
                        .foregroundStyle(Color(white: scheme == .dark ? 0.52 : 0.45)).lineLimit(1)
                }
            }
            Spacer(minLength: 10)
            trailing()
        }
        .padding(.horizontal, 15)
        .frame(height: subtitle == nil ? 40 : 49.75)
        .contentShape(Rectangle())
        .background(card, in: RoundedRectangle(cornerRadius: 20))
    }
}
