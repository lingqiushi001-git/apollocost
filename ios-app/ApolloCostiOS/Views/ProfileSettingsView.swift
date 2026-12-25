import ApolloCostCore
import PhotosUI
import SwiftUI
import UIKit

struct ProfileAvatarView: View {
    @Environment(\.ledgerTheme) private var theme
    let imageData: Data?
    let symbol: String?
    var size: CGFloat = 56

    private var resolvedSymbol: String {
        if let symbol, LedgerLocalPreferenceSnapshot.profileAvatarSymbols.contains(symbol) {
            return symbol
        }
        return "person.crop.circle.fill"
    }

    var body: some View {
        Group {
            if let imageData, let image = UIImage(data: imageData) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(Circle())
            } else {
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [theme.soft, theme.accent.opacity(theme.dark ? 0.28 : 0.16)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    Image(systemName: resolvedSymbol)
                        .font(.system(size: size * 0.44, weight: .medium))
                        .foregroundStyle(theme.accentText)
                }
                .frame(width: size, height: size)
            }
        }
        .overlay {
            Circle().strokeBorder(theme.hairline, lineWidth: 0.7)
        }
        .accessibilityHidden(true)
    }
}

struct ProfileSettingsView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.locale) private var locale

    @State private var nameDraft = ""
    @State private var pickedPhoto: PhotosPickerItem?
    @State private var loadingPhoto = false
    @State private var selectedProvider: ExternalProvider?
    @State private var notice: String?
    @State private var error: String?

    private enum ExternalProvider: String, Identifiable {
        case apple
        case google
        case wechat

        var id: Self { self }

        var title: (chinese: String, english: String, icon: String) {
            switch self {
            case .apple: ("Apple 登录", "Sign in with Apple", "apple.logo")
            case .google: ("Google 登录", "Google Sign-In", "g.circle.fill")
            case .wechat: ("微信登录", "WeChat Sign-In", "message.fill")
            }
        }

        var explanation: (chinese: String, english: String) {
            switch self {
            case .apple:
                ("Apple 登录需付费 Apple Developer 账号（$99/年）开启 Sign in with Apple Capability，并配合云端身份体系使用。当前版本为纯本地离线架构，暂未开启真实登录。",
                 "Sign in with Apple requires a paid Apple Developer account and cloud identity setup. This build operates purely offline on-device.")
            case .google:
                ("Google 登录需配置 Google Cloud OAuth Client ID 与回调协议，并接入云端账号系统。当前版本为纯本地离线架构，暂未开启真实登录。",
                 "Google Sign-In requires a Google Cloud OAuth Client ID and cloud account backend. This build operates purely offline on-device.")
            case .wechat:
                ("微信登录需微信开放平台企业主体认证 AppID 与 Universal Links 配置，并接入云端账号系统。当前版本为纯本地离线架构，暂未开启真实登录。",
                 "WeChat Sign-In requires an enterprise WeChat Open Platform AppID and Universal Links. This build operates purely offline on-device.")
            }
        }
    }

    private var store: LedgerStore { controller.store }
    private var preferences: LedgerLocalPreferenceSnapshot.RecordValues { store.recordPreferencesSnapshot }
    private var currentName: String {
        let trimmed = (preferences.profileDisplayName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? ledgerLocalized(locale, "本地用户", "Local user") : trimmed
    }

    var body: some View {
        LedgerForm {
            Section {
                VStack(spacing: 12) {
                    ProfileAvatarView(
                        imageData: preferences.profileAvatarImageData,
                        symbol: preferences.profileAvatarSymbol,
                        size: 84
                    )
                    Text(currentName)
                        .font(.headline)
                        .foregroundStyle(theme.text)
                    HStack(spacing: 10) {
                        PhotosPicker(selection: $pickedPhoto, matching: .images, preferredItemEncoding: .compatible) {
                            Label(
                                loadingPhoto
                                    ? ledgerLocalized(locale, "处理中…", "Loading…")
                                    : ledgerLocalized(locale, "从相册选图", "Choose photo"),
                                systemImage: "photo"
                            )
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, 14)
                            .frame(minHeight: 36)
                            .foregroundStyle(theme.accentText)
                            .background(theme.soft, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(loadingPhoto)
                        .accessibilityIdentifier("profile.pickPhoto")

                        if preferences.profileAvatarImageData != nil {
                            Button(ledgerLocalized(locale, "恢复预设头像", "Use preset")) {
                                savePreferences { $0.profileAvatarImageData = nil }
                            }
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(theme.muted)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 36)
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }

            Section(ledgerLocalized(locale, "预设图标", "Preset icons")) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 12) {
                    ForEach(LedgerLocalPreferenceSnapshot.profileAvatarSymbols, id: \.self) { symbol in
                        let isSelected = preferences.profileAvatarImageData == nil
                            && (preferences.profileAvatarSymbol ?? "person.crop.circle.fill") == symbol
                        Button {
                            savePreferences {
                                $0.profileAvatarSymbol = symbol
                                $0.profileAvatarImageData = nil
                            }
                        } label: {
                            Image(systemName: symbol)
                                .font(.system(size: 22, weight: .medium))
                                .foregroundStyle(isSelected ? theme.accentText : theme.muted)
                                .frame(width: 52, height: 52)
                                .background(isSelected ? theme.soft : theme.background.opacity(theme.dark ? 0.8 : 0.7),
                                            in: Circle())
                                .overlay {
                                    Circle().strokeBorder(isSelected ? theme.accent : theme.hairline, lineWidth: isSelected ? 1.5 : 0.7)
                                }
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
                .padding(.vertical, 4)
            }

            Section {
                TextField(ledgerLocalized(locale, "输入昵称（留空恢复默认）", "Display name (optional)"), text: $nameDraft)
                    .submitLabel(.done)
                    .onSubmit(saveDisplayName)
                    .accessibilityIdentifier("profile.displayNameField")
                Button(ledgerLocalized(locale, "保存昵称", "Save name"), action: saveDisplayName)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(theme.accentText)
                    .accessibilityIdentifier("profile.saveName")
            } header: {
                Text(ledgerLocalized(locale, "用户昵称", "Display name"))
            } footer: {
                Text(ledgerLocalized(locale, "最多 32 个字符，不含换行。", "Up to 32 characters, single line."))
            }

            Section {
                ForEach([ExternalProvider.apple, .google, .wechat]) { provider in
                    Button {
                        selectedProvider = provider
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: provider.title.icon)
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(theme.accentText)
                                .frame(width: 28, height: 28)
                                .background(theme.soft, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            Text(ledgerLocalized(locale, provider.title.chinese, provider.title.english))
                                .foregroundStyle(theme.text)
                            Spacer()
                            Text(ledgerLocalized(locale, "待接入", "Planned"))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(theme.muted)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(theme.soft, in: Capsule())
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(theme.muted.opacity(0.75))
                        }
                        .frame(minHeight: 40)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("profile.provider." + provider.rawValue)
                }
            } header: {
                Text(ledgerLocalized(locale, "关联账号", "Linked accounts"))
            } footer: {
                Text(ledgerLocalized(locale,
                    "当前全部账本与资料均离线保存在本机，未向任何第三方上传。",
                    "All ledgers and profile data stay offline on this device with no third-party upload."))
            }

            if let notice {
                Section {
                    Label(notice, systemImage: "checkmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(theme.accentText)
                }
            }
        }
        .navigationTitle(ledgerLocalized(locale, "个人资料", "Profile"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            nameDraft = preferences.profileDisplayName ?? ""
        }
        .onChange(of: pickedPhoto) { _, item in
            guard let item else { return }
            Task { await importPhoto(item) }
        }
        .alert(item: $selectedProvider) { provider in
            Alert(
                title: Text(ledgerLocalized(locale, provider.title.chinese, provider.title.english)),
                message: Text(ledgerLocalized(locale, provider.explanation.chinese, provider.explanation.english)),
                dismissButton: .default(Text(ledgerLocalized(locale, "知道了", "Got it")))
            )
        }
        .ledgerSettingsError($error)
    }

    private func saveDisplayName() {
        let trimmed = nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count <= LedgerLocalPreferenceSnapshot.maximumProfileDisplayNameLength else {
            error = ledgerLocalized(locale, "昵称长度不能超过 32 个字符。", "Display name cannot exceed 32 characters.")
            return
        }
        guard !trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0) }) else {
            error = ledgerLocalized(locale, "昵称不能包含换行或控制字符。", "Display name cannot contain line breaks or control characters.")
            return
        }
        if savePreferences({ $0.profileDisplayName = trimmed.isEmpty ? nil : trimmed }) {
            nameDraft = trimmed
            notice = trimmed.isEmpty
                ? ledgerLocalized(locale, "已恢复默认昵称", "Reset to default name")
                : ledgerLocalized(locale, "昵称已保存", "Display name saved")
        }
    }

    @discardableResult
    private func savePreferences(_ mutate: (inout LedgerLocalPreferenceSnapshot.RecordValues) -> Void) -> Bool {
        if let message = store.updateRecordPreferences(mutate) {
            error = message
            return false
        }
        return true
    }

    @MainActor
    private func importPhoto(_ item: PhotosPickerItem) async {
        loadingPhoto = true
        defer {
            loadingPhoto = false
            pickedPhoto = nil
        }
        do {
            guard let raw = try await item.loadTransferable(type: Data.self),
                  let image = UIImage(data: raw),
                  let png = Self.encodeAvatarPNG(from: image) else {
                error = ledgerLocalized(locale, "无法处理所选图片，请换一张重试。", "Could not process the selected photo.")
                return
            }
            if savePreferences({ $0.profileAvatarImageData = png }) {
                notice = ledgerLocalized(locale, "头像已更新", "Avatar updated")
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private static func encodeAvatarPNG(from image: UIImage) -> Data? {
        for side in [CGFloat(256), 192, 160, 128, 96] {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            let size = CGSize(width: side, height: side)
            let renderer = UIGraphicsImageRenderer(size: size, format: format)
            let rendered = renderer.image { context in
                UIColor.white.setFill()
                context.fill(CGRect(origin: .zero, size: size))
                let sourceSize = image.size
                guard sourceSize.width > 0, sourceSize.height > 0 else { return }
                let scale = max(side / sourceSize.width, side / sourceSize.height)
                let drawSize = CGSize(width: sourceSize.width * scale, height: sourceSize.height * scale)
                let origin = CGPoint(x: (side - drawSize.width) / 2, y: (side - drawSize.height) / 2)
                image.draw(in: CGRect(origin: origin, size: drawSize))
            }
            if let data = rendered.pngData(),
               !data.isEmpty,
               data.count <= LedgerLocalPreferenceSnapshot.maximumProfileAvatarBytes {
                return data
            }
        }
        return nil
    }
}
