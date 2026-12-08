import ApolloCostCore
import SwiftUI

enum PlanDestination: Identifiable {
    case installments, recurring
    var id: Self { self }

    @ViewBuilder var destination: some View {
        switch self {
        case .installments: InstallmentsView()
        case .recurring: RecurringView()
        }
    }
}

struct PlanDueBanners: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    let open: (PlanDestination) -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { clock in
            let store = controller.store
            let due = store.currentInstallmentPlans.filter { $0.hasDueTerm(at: clock.date) }
            let recurring = store.currentRecurringPlans
            let missed = recurring.filter { LedgerRecurringDomain.isOverdueForManualExecution($0, now: clock.date) }
            let today = recurring.filter { LedgerRecurringDomain.isDueForAutomaticExecution($0, now: clock.date) }
            VStack(spacing: 8) {
                if !due.isEmpty {
                    banner("消费分期", "有 \(due.count) 个计划已到入账日", icon: "creditcard", route: .installments)
                }
                if !missed.isEmpty || !today.isEmpty || store.recurringExecutionMessage != nil {
                    let counts = [missed.isEmpty ? nil : "\(missed.count) 个漏期，待手动确认",
                                  today.isEmpty ? nil : "\(today.count) 个今日到期"].compactMap { $0 }
                    banner("周期记账", ([store.recurringExecutionMessage].compactMap { $0 } + counts).joined(separator: " · "),
                           icon: "calendar.badge.clock", route: .recurring)
                }
            }
        }
    }

    private func banner(_ title: String, _ detail: String, icon: String, route: PlanDestination) -> some View {
        Button { open(route) } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).foregroundStyle(theme.accentText)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.subheadline.weight(.semibold))
                    Text(detail).font(.footnote).foregroundStyle(theme.muted)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(theme.muted)
            }.frame(minHeight: 44).contentShape(Rectangle()).ledgerCard()
        }.buttonStyle(.plain)
    }
}
