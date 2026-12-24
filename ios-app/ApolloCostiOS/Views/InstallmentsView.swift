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
                    NavigationLink { InstallmentArchiveView(accountID: initialAccountID) } label: {
                        Label("分期归档", systemImage: "archivebox")
                    }
                }
                Section(initialAccountID.flatMap { id in store.accounts.first { $0.id == id }?.name } ?? "当前计划") {
                    if plans.isEmpty {
                        ContentUnavailableView("暂无消费分期", systemImage: "calendar.badge.clock",
                                               description: Text("点右上角加号，记录一笔信用卡消费分期。"))
                    }
                    ForEach(plans) { plan in InstallmentPlanLink(plan: plan) }
                }
            }
            .environment(\.defaultMinListRowHeight, 48)
            .listSectionSpacing(16)
            .navigationTitle("消费分期")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button("新建消费分期", systemImage: "plus") {
                        guard let book = store.activeBookID else { return }
                        creation = .init(track: .create, bookID: book, initialAccountID: initialAccountID)
                    }
                    .disabled(!controller.canWrite(bookID: store.activeBookID))
                }
            }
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
            StatisticsChoicePicker(title: "分期类型", selection: $bills, choices: [false, true]) {
                $0 ? "账单分期" : "消费分期"
            }
            if bills || plans.isEmpty {
                ContentUnavailableView(bills ? "暂无已归档的账单分期" : "暂无已归档的消费分期", systemImage: "archivebox")
            } else {
                ForEach(plans) { plan in InstallmentPlanLink(plan: plan) }
            }
        }
        .environment(\.defaultMinListRowHeight, 48)
        .listSectionSpacing(16)
        .navigationTitle("分期归档").navigationBarTitleDisplayMode(.inline)
    }
}

private struct InstallmentPlanLink: View {
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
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
        Text(moneyDisplay.amount(plan.principalMinor)).ledgerHero(21).monospacedDigit().foregroundStyle(theme.text)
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
    static func text(_ amount: LedgerInstallmentDisplayAmount, moneyDisplay: LedgerMoneyDisplayOptions = .init()) -> String {
        switch amount {
        case .minor(let minor): return moneyDisplay.amount(minor)
        case .milles(let milles):
            let exact = LedgerInstallmentDomain.formatMilles(milles)
            guard let value = Decimal(string: exact, locale: Locale(identifier: "en_US_POSIX")) else { return "不可用" }
            return value.formatted(.currency(code: "CNY").precision(.fractionLength(2...3)).locale(Locale(identifier: "zh_CN")))
        }
    }

    static func term(_ term: LedgerInstallmentTerm, interest: Bool, moneyDisplay: LedgerMoneyDisplayOptions) -> String {
        if let exactValue = interest ? term.interestMilles : term.principalMilles { return text(.milles(exactValue), moneyDisplay: moneyDisplay) }
        return moneyDisplay.amount(interest ? term.interestMinor : term.principalMinor)
    }
}
