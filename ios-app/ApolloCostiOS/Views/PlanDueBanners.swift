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
            let authorized = store.activeBookID.map(store.automaticallyExecutingRecurringBooks.contains) == true
            let manual = !authorized && !controller.isViewingRestoredCopy && store.currentRecurringPlans.contains {
                LedgerRecurringDomain.isOverdueForManualExecution($0, now: clock.date) ||
                    LedgerRecurringDomain.isDueForAutomaticExecution($0, now: clock.date)
            }
            VStack(spacing: 8) {
                if !due.isEmpty {
                    banner("消费分期", "有 \(due.count) 个计划已到入账日", icon: "creditcard", route: .installments)
                }
                if let message = store.recurringExecutionMessage {
                    HStack {
                        banner("周期管理", message, icon: "calendar.badge.clock", route: .recurring)
                        if store.recurringLimitReached {
                            Button("继续补记") {
                                controller.scanRecurring(continuing: true) { UIApplication.shared.applicationState == .active }
                            }
                        }
                    }
                } else if manual {
                    banner("周期管理", "本账本有到期账单，可手动入账", icon: "calendar", route: .recurring)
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
