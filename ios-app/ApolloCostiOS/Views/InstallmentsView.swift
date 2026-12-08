import ApolloCostCore
import SwiftUI

struct InstallmentsView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerTheme) private var theme
    let initialAccountID: UUID?
    @State private var creation: InstallmentEditRequest?

    init(initialAccountID: UUID? = nil) { self.initialAccountID = initialAccountID }

    private var store: LedgerStore { controller.store }
    private var plans: [LedgerInstallmentPlan] {
        store.currentInstallmentPlans.filter { initialAccountID == nil || $0.creditAccountID == initialAccountID }
            .sorted { lhs, rhs in
                let left = lhs.terms.first { !$0.isPosted }?.plannedAt ?? .distantFuture
                let right = rhs.terms.first { !$0.isPosted }?.plannedAt ?? .distantFuture
                return left == right ? lhs.createdAt > rhs.createdAt : left < right
            }
    }

    var body: some View {
        NavigationStack {
            LedgerForm {
                Section {
                    Button {
                        guard let book = store.activeBookID else { return }
                        creation = .init(track: .create, bookID: book, initialAccountID: initialAccountID)
                    } label: { Label("新建消费分期", systemImage: "plus.circle.fill") }
                    .disabled(!controller.canWrite(bookID: store.activeBookID))
                    NavigationLink { InstallmentArchiveView(accountID: initialAccountID) } label: {
                        Label("分期归档", systemImage: "archivebox")
                    }
                }
                Section(initialAccountID.flatMap { id in store.accounts.first { $0.id == id }?.name } ?? "当前计划") {
                    if plans.isEmpty {
                        ContentUnavailableView("暂无消费分期", systemImage: "calendar.badge.clock")
                    }
                    ForEach(plans) { plan in InstallmentPlanLink(plan: plan) }
                }
            }
            .navigationTitle("消费分期")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
            .sheet(item: $creation) { InstallmentEditor(request: $0) }
        }
        .tint(theme.accentText)
    }
}

private struct InstallmentArchiveView: View {
    @EnvironmentObject private var controller: AppLedgerController
    let accountID: UUID?
    @State private var bills = false

    var body: some View {
        let plans = controller.store.archivedInstallmentPlans.filter { accountID == nil || $0.creditAccountID == accountID }
        LedgerForm {
            Picker("分期类型", selection: $bills) {
                Text("消费分期").tag(false)
                Text("账单分期").tag(true)
            }.pickerStyle(.segmented)
            if bills || plans.isEmpty {
                ContentUnavailableView(bills ? "暂无已归档的账单分期" : "暂无已归档的消费分期", systemImage: "archivebox")
            } else {
                ForEach(plans) { plan in InstallmentPlanLink(plan: plan) }
            }
        }
        .navigationTitle("分期归档")
    }
}

private struct InstallmentPlanLink: View {
    @Environment(\.ledgerTheme) private var theme
    let plan: LedgerInstallmentPlan

    var body: some View {
        NavigationLink {
            InstallmentDetailView(bookID: plan.bookID, planID: plan.id)
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                ViewThatFits(in: .horizontal) {
                    HStack { Text(plan.name).font(.headline); Spacer(); amount }
                    VStack(alignment: .leading) { Text(plan.name).font(.headline); amount }
                }
                if let next = plan.terms.first(where: { !$0.isPosted }) {
                    let style = Date.FormatStyle(date: .abbreviated, time: .omitted, timeZone: TimeZone(identifier: plan.timeZoneIdentifier) ?? .current)
                    Text("第 \(next.sequence)/\(plan.terms.count) 期 · \(next.plannedAt.formatted(style))")
                        .font(.subheadline).foregroundStyle(theme.muted)
                } else {
                    Text("已完成 · 共 \(plan.terms.count) 期").font(.subheadline).foregroundStyle(theme.muted)
                }
            }.padding(.vertical, 3)
        }
    }

    private var amount: some View {
        Text(Money.display(plan.principalMinor)).font(.ledgerHero(21)).monospacedDigit().foregroundStyle(theme.text)
    }
}

enum InstallmentEditTrack: String {
    case create = "新建消费分期", core = "核心信息", settings = "计算设置", metadata = "账单属性与备注"
}

struct InstallmentEditRequest: Identifiable {
    let id = UUID()
    let track: InstallmentEditTrack
    let bookID: UUID
    var plan: LedgerInstallmentPlan?
    var initialAccountID: UUID?
}

enum InstallmentAmount {
    static func text(_ amount: LedgerInstallmentDisplayAmount) -> String {
        switch amount {
        case .minor(let minor): return Money.display(minor)
        case .milles(let milles):
            let exact = LedgerInstallmentDomain.formatMilles(milles)
            guard let value = Decimal(string: exact, locale: Locale(identifier: "en_US_POSIX")) else { return "不可用" }
            return value.formatted(.currency(code: "CNY").precision(.fractionLength(2...3)).locale(Locale(identifier: "zh_CN")))
        }
    }

    static func term(_ term: LedgerInstallmentTerm, interest: Bool) -> String {
        if let exactValue = interest ? term.interestMilles : term.principalMilles { return text(.milles(exactValue)) }
        return Money.display(interest ? term.interestMinor : term.principalMinor)
    }
}
