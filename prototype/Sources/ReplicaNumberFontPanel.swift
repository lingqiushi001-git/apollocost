import CoreText
import SwiftUI

/// One popup's pending selection. Only finish invokes the host's commit callback.
/// Cancellation and stale callbacks after dismissal cannot commit a preference.
@MainActor final class ReplicaNumberFontPanelState: ObservableObject {
    @Published private(set) var pendingID: String
    private var isActive = true

    init(initialID: String?) {
        pendingID = LedgerNumberFontOptions(selectedID: initialID).selectedID
    }

    func select(_ id: String) {
        guard isActive, LedgerNumberFontSpec.all.contains(where: { $0.id == id }) else { return }
        pendingID = id
    }

    func cancel(close: () -> Void) {
        guard isActive else { return }
        isActive = false
        close()
    }

    func finish(confirm: (String) -> Void, close: () -> Void) {
        guard isActive else { return }
        isActive = false
        confirm(pendingID)
        close()
    }
}

/// Source runtime pairing confirms a pending choice and an explicit Done action.
/// This view never reads/writes preferences or accounting data by itself.
struct ReplicaNumberFontPanel: View {
    let close: () -> Void
    let confirm: (String) -> Void
    @StateObject private var state: ReplicaNumberFontPanelState
    @Environment(\.colorScheme) private var scheme

    init(initialID: String?, close: @escaping () -> Void, confirm: @escaping (String) -> Void) {
        self.close = close
        self.confirm = confirm
        _state = StateObject(wrappedValue: ReplicaNumberFontPanelState(initialID: initialID))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { state.cancel(close: close) } label: {
                    ReplicaIcon(name: "filter_record_close", size: 16).foregroundStyle(.secondary)
                }.frame(width: 28, alignment: .leading).accessibilityLabel("取消选择字体")
                Spacer(minLength: 0)
                Button("完成") { state.finish(confirm: confirm, close: close) }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.blue).frame(width: 32, alignment: .trailing)
                    .accessibilityLabel("确认选择字体")
            }
            .overlay {
                Text("选择字体").font(.system(size: 13.5, weight: .semibold))
                    .allowsHitTesting(false)
            }
            .padding(.horizontal, 16).frame(height: 39).offset(y: 3)

            ForEach(LedgerNumberFontSpec.all) { spec in
                // Preserve fractional sizing for the system font previews on macOS.
                let previewFont: Font = spec.id == "ICDIN-Bold"
                    ? .custom(spec.id, size: 15.4)
                    : Font(CTFontCreateWithName(spec.id as CFString, 11.5, nil))
                Button { state.select(spec.id) } label: {
                    HStack(spacing: 8) {
                        Text(spec.name).font(previewFont).foregroundStyle(.primary)
                            .offset(x: 0.5, y: -1.5)
                        Spacer(minLength: 0)
                        if state.pendingID == spec.id {
                            ReplicaIcon(name: "currency_checkmark", size: 22).foregroundStyle(.blue)
                                .offset(x: 2, y: -2)
                        }
                    }
                    .padding(.horizontal, 15).frame(height: 42.5).contentShape(Rectangle())
                }
                .accessibilityLabel("选择字体" + spec.name)
                .accessibilityValue(state.pendingID == spec.id ? "已选择" : "未选择")
                .accessibilityAddTraits(state.pendingID == spec.id ? .isSelected : [])
            }
        }
        .buttonStyle(.plain).padding(.bottom, 1.5).frame(width: 346.5)
        .background(scheme == .dark ? Color(white: 28.0 / 255) : Color(nsColor: .textBackgroundColor),
                    in: RoundedRectangle(cornerRadius: 20))
        .background { ReplicaModalEscapeGuard(active: true, cancel: { state.cancel(close: close) }) }
        .onExitCommand { state.cancel(close: close) }
    }
}
