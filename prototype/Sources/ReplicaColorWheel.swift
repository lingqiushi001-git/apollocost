import SwiftUI
import AppKit

@MainActor private final class ReplicaColorSelectionSession: NSObject, ObservableObject {
    private static weak var active: ReplicaColorSelectionSession?
    private var selection: Binding<Color>?

    func show(_ selection: Binding<Color>) {
        Self.active?.selection = nil
        Self.active = self
        self.selection = selection
        let panel = NSColorPanel.shared
        panel.showsAlpha = false
        panel.isContinuous = true
        panel.worksWhenModal = true
        panel.color = NSColor(selection.wrappedValue)
        panel.setTarget(self)
        panel.setAction(#selector(applyColor(_:)))
        panel.makeKeyAndOrderFront(nil)
    }
    @objc private func applyColor(_ sender: NSColorPanel) {
        guard Self.active === self else { return }
        selection?.wrappedValue = Color(nsColor: sender.color)
    }
    func dismiss() {
        guard Self.active === self else { selection = nil; return }
        NSColorPanel.shared.setTarget(nil)
        NSColorPanel.shared.setAction(nil)
        NSColorPanel.shared.close()
        Self.active = nil
        selection = nil
    }
}

struct ReplicaColorWheel: View {
    @Binding var selection: Color
    let label: String
    @StateObject private var session = ReplicaColorSelectionSession()
    var body: some View {
        Button { session.show($selection) } label: {
            Circle().fill(AngularGradient(colors: [.red, .purple, .blue, .cyan, .green, .yellow, .red], center: .center)).frame(width: 31, height: 31)
        }.buttonStyle(.plain).accessibilityLabel(label).accessibilityValue(hexValue)
            .onDisappear { session.dismiss() }
    }
    private var hexValue: String {
        let rgb = NSColor(selection).usingColorSpace(.sRGB) ?? .gray
        func channel(_ v: CGFloat) -> Int { Int((min(1, max(0, v)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", channel(rgb.redComponent), channel(rgb.greenComponent), channel(rgb.blueComponent))
    }
}
