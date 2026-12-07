import SwiftUI

@MainActor final class ReplicaMainNavigationSortState: ObservableObject {
    let scopeID: ObjectIdentifier
    let editableRoles: Set<LedgerMainNavigationRole>
    @Published var draggedRole: LedgerMainNavigationRole?
    @Published var dragOffset = CGSize.zero
    @Published var error: String?
    var dragStartOrder: [LedgerMainNavigationRole]?
    init(scopeID: ObjectIdentifier, editableRoles: [LedgerMainNavigationRole]) {
        self.scopeID = scopeID
        self.editableRoles = Set(editableRoles)
    }
}

/// Source-shaped 616×616 panel, with only currently implemented local roles.
/// Saves each completed move; closing does not revert already persisted moves.
@MainActor struct ReplicaMainNavigationSort: View {
    private let order: [String]?
    private let close: () -> Void
    private let save: ([LedgerMainNavigationRole], [LedgerMainNavigationRole], ObjectIdentifier, Set<LedgerMainNavigationRole>) -> LedgerMainNavigationOrder.CommitResult
    @StateObject private var state: ReplicaMainNavigationSortState
    @Environment(\.colorScheme) private var scheme

    init(order: [String]?, editableRoles: [LedgerMainNavigationRole], scopeID: ObjectIdentifier,
         close: @escaping () -> Void,
         save: @escaping ([LedgerMainNavigationRole], [LedgerMainNavigationRole], ObjectIdentifier, Set<LedgerMainNavigationRole>) -> LedgerMainNavigationOrder.CommitResult) {
        self.order = order; self.close = close; self.save = save
        _state = StateObject(wrappedValue: ReplicaMainNavigationSortState(scopeID: scopeID, editableRoles: editableRoles))
    }

    private var fullOrder: [LedgerMainNavigationRole] { LedgerMainNavigationOrder.normalized(order) }
    private var roles: [LedgerMainNavigationRole] { fullOrder.filter(state.editableRoles.contains) }
    private var background: Color { scheme == .dark ? Color(white: 0.067) : Color(white: 0.957) }
    private var rowFill: Color { scheme == .dark ? Color(white: 0.11) : .white }
    private let sourceBlue = Color(red: 0.33, green: 0.74, blue: 0.98)

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 18, weight: .regular))
                    .frame(width: 34, height: 34).background(rowFill, in: Circle())
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
                    .offset(y: -4) }
                    .accessibilityLabel("关闭首页底部按钮排序")
                Spacer()
            }.padding(.horizontal, 8).frame(height: 57)
                .overlay {
                    Text("首页底部按钮排序").font(.system(size: 13, weight: .bold))
                        .offset(y: -4).allowsHitTesting(false)
                }
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(roles.enumerated()), id: \.element) { index, role in
                        accessibleRow(role, index: index)
                        if role != roles.last { Rectangle().fill(Color.primary.opacity(0.06)).frame(height: 0.5).padding(.leading, 16) }
                    }
                }.background(rowFill)
            }.scrollIndicators(.hidden)
        }.frame(width: 616, height: 616).background(background).buttonStyle(.plain)
            .onExitCommand(perform: close)
            .background { ReplicaModalEscapeGuard(active: state.error == nil, cancel: close) }
            .alert("首页底部按钮排序", isPresented: Binding(get: { state.error != nil }, set: { if !$0 { state.error = nil } })) {
                Button("好") { state.error = nil }
            } message: { Text(state.error ?? "") }
    }

    private func row(_ role: LedgerMainNavigationRole) -> some View {
        HStack(spacing: 8) {
            if let icon = role.icon {
                ReplicaIcon(name: icon, size: 14).foregroundStyle(sourceBlue)
                    .frame(width: 27, height: 27).background(Color.primary.opacity(0.055), in: Circle())
            } else {
                Image(systemName: "yensign.circle").font(.system(size: 14)).foregroundStyle(sourceBlue)
                    .frame(width: 27, height: 27).background(Color.primary.opacity(0.055), in: Circle())
            }
            Text(role.title).font(.system(size: 15, weight: .medium))
            Spacer()
            Image(systemName: "line.3.horizontal").font(.system(size: 17, weight: .regular))
                .foregroundStyle(Color.primary.opacity(0.47)).frame(width: 26, height: 50)
        }.padding(.leading, 16).padding(.trailing, 13).frame(height: 50)
            .contentShape(Rectangle()).offset(y: state.draggedRole == role ? state.dragOffset.height : 0)
            .zIndex(state.draggedRole == role ? 1 : 0)
            .gesture(DragGesture(minimumDistance: 6).onChanged { value in
                if state.draggedRole == nil { state.draggedRole = role; state.dragStartOrder = fullOrder }
                guard state.draggedRole == role else { return }
                state.dragOffset = value.translation
            }.onEnded { value in
                let expected = state.dragStartOrder ?? fullOrder
                move(role, by: Int((value.translation.height / 50).rounded()), expected: expected)
                state.draggedRole = nil; state.dragOffset = .zero; state.dragStartOrder = nil
            })
            .accessibilityElement(children: .ignore).accessibilityLabel(role.title)
            .accessibilityValue("对" + role.title + "重新排序").accessibilityAddTraits(.isButton)
    }

    @ViewBuilder private func accessibleRow(_ role: LedgerMainNavigationRole, index: Int) -> some View {
        if index == 0 {
            row(role).accessibilityAction(named: Text("向下移动")) { move(role, by: 1) }
        } else if index == roles.count - 1 {
            row(role).accessibilityAction(named: Text("向上移动")) { move(role, by: -1) }
        } else {
            row(role).accessibilityAction(named: Text("向上移动")) { move(role, by: -1) }
                .accessibilityAction(named: Text("向下移动")) { move(role, by: 1) }
        }
    }

    private func move(_ role: LedgerMainNavigationRole, by offset: Int,
                      expected: [LedgerMainNavigationRole]? = nil) {
        let before = expected ?? fullOrder
        let proposed = LedgerMainNavigationOrder.moving(role, by: offset, in: before, editableRoles: state.editableRoles)
        guard proposed != before else { return }
        state.error = save(before, proposed, state.scopeID, state.editableRoles).errorMessage
    }
}
