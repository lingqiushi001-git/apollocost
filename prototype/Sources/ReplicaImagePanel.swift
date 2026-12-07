import SwiftUI
import AppKit
import UniformTypeIdentifiers

@MainActor private final class ReplicaImagePanelState: ObservableObject {
    @Published var images: [LedgerImageSelection]
    @Published var error: String?
    @Published var draggedID: String?
    @Published var dragOffset = CGSize.zero
    init(images: [LedgerImageSelection]) { self.images = images }
}

struct ReplicaImagePanel: View {
    private let slotStride: CGFloat = 121.5
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var store: LedgerStore
    let close: () -> Void
    let confirm: ([LedgerImageSelection]) -> String?
    @StateObject private var state: ReplicaImagePanelState
    init(store: LedgerStore, images: [LedgerImageSelection], close: @escaping () -> Void, confirm: @escaping ([LedgerImageSelection]) -> String?) {
        self.store = store; self.close = close; self.confirm = confirm; _state = StateObject(wrappedValue: ReplicaImagePanelState(images: images))
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: close) { ReplicaIcon(name: "filter_record_close", size: 20) }.frame(width: 32, alignment: .leading).accessibilityLabel("取消选择图片")
                Spacer(); Text("选择图片").font(.system(size: 14, weight: .semibold)); Spacer()
                Button("完成") { state.error = confirm(state.images) }.font(.system(size: 14, weight: .semibold)).foregroundStyle(.blue).frame(width: 32, alignment: .trailing)
            }.buttonStyle(.plain).padding(.horizontal, 16).frame(height: 46)
            HStack(spacing: slotStride - 72) {
                ForEach(state.images) { selection in
                    ZStack(alignment: .topTrailing) {
                        Group {
                            if let image = store.imageStorage.thumbnail(selection) { Image(nsImage: image).resizable().scaledToFill() }
                            else { Image(systemName: "photo").font(.system(size: 25)).foregroundStyle(.tertiary) }
                        }.frame(width: 72, height: 72).background(Color.primary.opacity(0.025)).clipShape(RoundedRectangle(cornerRadius: 5))
                            .accessibilityLabel("图片 \((state.images.firstIndex(of: selection) ?? 0) + 1)")
                            .contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 6, coordinateSpace: .named("imageRow")).onChanged { value in
                                state.draggedID = selection.id; state.dragOffset = value.translation
                            }.onEnded { value in
                                if let from = state.images.firstIndex(of: selection), abs(value.translation.height) < 100 {
                                    let to = min(max(0, from + Int((value.translation.width / slotStride).rounded())), state.images.count - 1)
                                    if from != to { state.images.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to) }
                                }
                                state.draggedID = nil; state.dragOffset = .zero
                            })
                        Button { state.images.removeAll { $0.id == selection.id } } label: {
                            Image(systemName: "xmark").font(.system(size: 7, weight: .medium))
                                .foregroundStyle(Color.black.opacity(0.7)).frame(width: 12, height: 12)
                                .background(Color(white: 0.55), in: Circle())
                        }.buttonStyle(.plain).offset(x: 4.5, y: -4.5).accessibilityLabel("移除图片 \((state.images.firstIndex(of: selection) ?? 0) + 1)")
                    }.offset(state.draggedID == selection.id ? state.dragOffset : .zero).zIndex(state.draggedID == selection.id ? 1 : 0)
                }
                if state.images.count < 3 {
                    Button(action: chooseImages) { Image(systemName: "plus").font(.system(size: 18, weight: .light)).foregroundStyle(Color.primary.opacity(0.18)).frame(width: 72, height: 72).overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.primary.opacity(0.12), style: StrokeStyle(lineWidth: 0.5, dash: [3]))) }.buttonStyle(.plain).accessibilityLabel("添加图片")
                }
                ForEach(0..<max(0, 2 - state.images.count), id: \.self) { _ in Color.clear.frame(width: 72, height: 72) }
            }.coordinateSpace(name: "imageRow").padding(.horizontal, 14).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 2)
            HStack(spacing: 3) { Image(systemName: "info.circle"); Text("支持选择 3 张图片，可长按拖动排序"); Spacer(minLength: 0) }.font(.system(size: 11)).foregroundStyle(Color.primary.opacity(0.3)).padding(.horizontal, 14).frame(height: 13).padding(.top, 10).padding(.bottom, 11)
            if let error = state.error { Text(error).font(.system(size: 10)).foregroundStyle(.red).padding(.horizontal, 14).padding(.bottom, 10) }
        }.frame(width: 346).background(colorScheme == .dark ? Color(white: 0.11) : Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 20)).background { ReplicaModalEscapeGuard(active: true, cancel: close) }.onExitCommand(perform: close)
    }
    private func chooseImages() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true; panel.canChooseDirectories = false; panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.png, .jpeg, .heic, .tiff]
        do { try FileManager.default.createDirectory(at: store.imagePickerDirectory, withIntermediateDirectories: true) }
        catch { state.error = "无法打开图片目录。"; return }
        panel.directoryURL = store.imagePickerDirectory
        guard panel.runModal() == .OK else { return }
        let proposed = panel.urls.map(LedgerImageSelection.file).filter { !state.images.contains($0) }
        guard state.images.count + proposed.count <= 3 else { state.error = "最多选择3张图片。"; return }
        do { for url in panel.urls { _ = try store.imageStorage.decoded(url) }; state.images += proposed; state.error = nil }
        catch { state.error = error.localizedDescription }
    }
}
