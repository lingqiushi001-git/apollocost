import ApolloCostCore
import Charts
import SwiftUI

struct RecurringVisualDashboard: View {
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @Environment(\.dynamicTypeSize) private var dynamicType

    let summary: LedgerSubscriptionAnalytics.Summary
    @Binding var forecastDirection: LedgerSubscriptionAnalytics.ForecastDirection
    let onSelectItem: (LedgerSubscriptionAnalytics.SubscriptionItem) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            metricsGrid
            forecastCard
            annualCard
            rankingCard
        }
    }

    private var metricsGrid: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: dynamicType.isAccessibilitySize ? 1 : 2)
        return LazyVGrid(columns: columns, spacing: 12) {
            if summary.filter == .all {
                metricTile(
                    icon: "arrow.up.right.circle.fill",
                    tint: theme.expense,
                    title: "月均支出",
                    value: moneyDisplay.amount(summary.monthlyExpenseMinor),
                    footer: AnyView(dotScale(tint: theme.expense))
                )
                metricTile(
                    icon: "arrow.down.left.circle.fill",
                    tint: theme.income,
                    title: "月均收入",
                    value: moneyDisplay.amount(summary.monthlyIncomeMinor),
                    footer: AnyView(dotScale(tint: theme.income))
                )
                metricTile(
                    icon: "chart.line.uptrend.xyaxis",
                    tint: summary.monthlyNetCashflowMinor >= 0 ? theme.income : theme.expense,
                    title: "月均净现金流",
                    value: signedAmount(summary.monthlyNetCashflowMinor),
                    valueColor: summary.monthlyNetCashflowMinor >= 0 ? theme.income : theme.expense,
                    footer: AnyView(
                        Text("不含内部转账")
                            .font(.caption2)
                            .foregroundStyle(theme.muted)
                            .lineLimit(1)
                    )
                )
                metricTile(
                    icon: "sparkles.rectangle.stack",
                    tint: Color(ledgerRGB: 0xDC9753),
                    title: "启用中计划",
                    value: "\(summary.activeCount) 个",
                    footer: AnyView(
                        Text("支出 \(summary.activeExpenseCount) · 收入 \(summary.activeIncomeCount) · 转账 \(summary.activeTransferCount)")
                            .font(.caption2)
                            .foregroundStyle(theme.muted)
                            .lineLimit(1)
                            .minimumScaleFactor(0.72)
                    )
                )
            } else {
                let direction = summary.forecastDirection
                let tint = forecastTint(for: direction)
                metricTile(
                    icon: "chart.line.uptrend.xyaxis",
                    tint: tint,
                    title: "月均\(direction.title)",
                    value: moneyDisplay.amount(summary.monthlyTotalMinor),
                    footer: AnyView(dotScale(tint: tint))
                )
                metricTile(
                    icon: "calendar",
                    tint: theme.transfer,
                    title: currentMonthTitle(for: direction),
                    value: moneyDisplay.amount(summary.currentMonthRemainingMinor),
                    footer: AnyView(
                        ProgressView(value: summary.monthlyTotalMinor > 0 ? min(1, Double(summary.currentMonthRemainingMinor) / Double(summary.monthlyTotalMinor)) : 0)
                            .tint(tint)
                    )
                )
                metricTile(
                    icon: "sparkles.rectangle.stack",
                    tint: Color(ledgerRGB: 0xDC9753),
                    title: "启用中计划",
                    value: "\(summary.activeCount) 个",
                    footer: AnyView(
                        Text(
                            summary.cadenceBreakdown.isEmpty
                                ? "暂无启用项"
                                : summary.cadenceBreakdown.prefix(3)
                                    .map { "\($0.group.title) \($0.count)" }
                                    .joined(separator: " · ")
                        )
                        .font(.caption2)
                        .foregroundStyle(theme.muted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    )
                )
                metricTile(
                    icon: "crown",
                    tint: theme.accentText,
                    title: "最高单项",
                    value: summary.mostExpensive?.plan.name ?? "暂无",
                    footer: AnyView(
                        Group {
                            if let top = summary.mostExpensive {
                                Text("\(moneyDisplay.amount(top.monthlyEquivalentMinor))/月 · 占 \(Int((top.shareOfMonthlyTotal * 100).rounded()))%")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(theme.muted)
                                    .lineLimit(1)
                            } else {
                                Text("—").font(.caption2).foregroundStyle(theme.muted)
                            }
                        }
                    )
                )
            }
        }
    }

    private func dotScale(tint: Color) -> some View {
        HStack(spacing: 4) {
            ForEach(0..<5, id: \.self) { index in
                Circle()
                    .fill(tint.opacity(0.22 + Double(index) * 0.18))
                    .frame(width: 6, height: 6)
            }
        }
    }

    private func metricTile(
        icon: String,
        tint: Color,
        title: String,
        value: String,
        valueColor: Color? = nil,
        footer: AnyView
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 28, height: 28)
                    .background(tint.opacity(theme.dark ? 0.22 : 0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(theme.muted)
                    .lineLimit(1)
            }
            Text(value)
                .font(.title3.bold().monospacedDigit())
                .foregroundStyle(valueColor ?? theme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.68)
            footer
        }
        .frame(maxWidth: .infinity, minHeight: 106, alignment: .topLeading)
        .padding(14)
        .background(theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(theme.dark ? 0.14 : 0.045), radius: 6, y: 2)
    }

    private var forecastCard: some View {
        let direction = summary.forecastDirection
        let averageYuan = Double(summary.monthlyTotalMinor) / 100.0
        let barBase = forecastTint(for: direction)
        let peakTint = direction == .expense ? theme.accent : barBase

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(summary.filter == .all ? "未来 12 个月预测" : forecastTitle(for: direction))
                    .font(.headline)
                    .foregroundStyle(theme.text)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if summary.filter == .all {
                    forecastDirectionPicker
                } else if let peak = summary.peakMonth {
                    peakBadge(peak)
                }
            }
            if summary.filter == .all, let peak = summary.peakMonth {
                peakBadge(peak)
            }
            if summary.monthlyForecast.allSatisfy({ $0.amountMinor == 0 }) {
                Text("未来 12 个月暂无预计\(direction.title)")
                    .font(.subheadline)
                    .foregroundStyle(theme.muted)
            } else {
                Chart {
                    ForEach(summary.monthlyForecast) { point in
                        BarMark(
                            x: .value("月份", point.shortLabel),
                            y: .value("金额", Double(point.amountMinor) / 100.0)
                        )
                        .cornerRadius(4)
                        .foregroundStyle(
                            point.isPeak
                                ? peakTint
                                : point.isCurrentMonth
                                    ? barBase
                                    : barBase.opacity(theme.dark ? 0.50 : 0.34)
                        )
                    }
                    if averageYuan > 0 {
                        RuleMark(y: .value("月均", averageYuan))
                            .foregroundStyle(theme.income)
                            .lineStyle(StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .automatic) { value in
                        AxisValueLabel {
                            if let label = value.as(String.self) {
                                Text(label).font(.system(size: 10)).foregroundStyle(theme.muted)
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3])).foregroundStyle(theme.hairline)
                        AxisValueLabel {
                            if let amount = value.as(Double.self) {
                                Text(StatisticsLabels.axis(amount)).font(.caption2).monospacedDigit()
                            }
                        }
                    }
                }
                .frame(height: 170)
                HStack(spacing: 14) {
                    HStack(spacing: 5) {
                        Circle().fill(barBase).frame(width: 7, height: 7)
                        Text("本月预计 \(moneyDisplay.amount(summary.currentMonthRemainingMinor))")
                    }
                    HStack(spacing: 5) {
                        Rectangle().fill(theme.income).frame(width: 12, height: 2)
                        Text("月均 \(moneyDisplay.amount(summary.monthlyTotalMinor))")
                    }
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(theme.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .ledgerCard()
    }

    private var forecastDirectionPicker: some View {
        HStack(spacing: 0) {
            ForEach([LedgerSubscriptionAnalytics.ForecastDirection.expense, .income], id: \.self) { option in
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        forecastDirection = option
                    }
                } label: {
                    Text(option.title)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(option == forecastDirection ? theme.accentText : theme.muted)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 26)
                        .background(option == forecastDirection ? theme.card : Color.clear, in: Capsule())
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(option == forecastDirection ? .isSelected : [])
            }
        }
        .padding(2)
        .background(theme.soft.opacity(0.65), in: Capsule())
    }

    private func peakBadge(_ peak: LedgerSubscriptionAnalytics.MonthlyForecastPoint) -> some View {
        Text("最高 \(peak.shortLabel) \(moneyDisplay.amount(peak.amountMinor))")
            .font(.caption2.weight(.semibold).monospacedDigit())
            .foregroundStyle(theme.accentText)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(theme.soft, in: Capsule())
            .lineLimit(1)
    }

    private var annualCard: some View {
        let direction = summary.forecastDirection
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("全年\(direction.title)统计", systemImage: "calendar.badge.clock")
                    .font(.headline)
                    .foregroundStyle(theme.text)
                Spacer()
                Text(moneyDisplay.amount(summary.annualTotalMinor))
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(theme.accentText)
            }
            if summary.cadenceBreakdown.isEmpty {
                Text("暂无启用的\(direction.title)计划")
                    .font(.subheadline)
                    .foregroundStyle(theme.muted)
            } else {
                ForEach(summary.cadenceBreakdown) { item in
                    HStack {
                        Text("\(item.group.title) · \(item.count) 个")
                            .font(.subheadline)
                            .foregroundStyle(theme.muted)
                        Spacer()
                        Text("\(moneyDisplay.amount(item.annualizedMinor))/年")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(theme.text)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .ledgerCard()
    }

    private var rankingCard: some View {
        let direction = summary.forecastDirection
        return VStack(alignment: .leading, spacing: 12) {
            Text(rankingTitle(for: direction))
                .font(.headline)
                .foregroundStyle(theme.text)
            if summary.rankedByMonthlyCost.isEmpty {
                Text("暂无启用的\(direction.title)计划")
                    .font(.subheadline)
                    .foregroundStyle(theme.muted)
            } else {
                ForEach(summary.rankedByMonthlyCost) { item in
                    let accent = recurringCardColor(for: item, theme: theme)
                    Button {
                        onSelectItem(item)
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                Image(systemName: recurringSystemIcon(for: item))
                                    .foregroundStyle(accent)
                                    .font(.subheadline)
                                    .frame(width: 22)
                                Text(item.plan.name)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(theme.text)
                                    .lineLimit(1)
                                Spacer()
                                Text("\(Int((item.shareOfMonthlyTotal * 100).rounded()))%")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(theme.muted)
                                Text("\(moneyDisplay.amount(item.monthlyEquivalentMinor))/月")
                                    .font(.subheadline.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(theme.text)
                            }
                            GeometryReader { proxy in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(theme.soft)
                                    Capsule()
                                        .fill(accent)
                                        .frame(width: max(6, proxy.size.width * min(1, max(0, item.shareOfMonthlyTotal))))
                                }
                            }
                            .frame(height: 6)
                        }
                        .padding(.vertical, 3)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .ledgerCard()
    }

    private func signedAmount(_ minor: Int64) -> String {
        if minor > 0 { return "+\(moneyDisplay.amount(minor))" }
        if minor < 0 {
            let mag = minor == Int64.min ? Int64.max : -minor
            return "-\(moneyDisplay.amount(mag))"
        }
        return moneyDisplay.amount(0)
    }

    private func forecastTint(for direction: LedgerSubscriptionAnalytics.ForecastDirection) -> Color {
        switch direction {
        case .expense: theme.transfer
        case .income: theme.income
        case .transfer: theme.transfer
        }
    }

    private func currentMonthTitle(for direction: LedgerSubscriptionAnalytics.ForecastDirection) -> String {
        switch direction {
        case .expense: "本月预计扣款"
        case .income: "本月预计入账"
        case .transfer: "本月预计划转"
        }
    }

    private func forecastTitle(for direction: LedgerSubscriptionAnalytics.ForecastDirection) -> String {
        switch direction {
        case .expense: "每月扣款预测"
        case .income: "每月入账预测"
        case .transfer: "每月划转预测"
        }
    }

    private func rankingTitle(for direction: LedgerSubscriptionAnalytics.ForecastDirection) -> String {
        switch direction {
        case .expense: "谁最花钱"
        case .income: "主要周期收入"
        case .transfer: "主要周期划转"
        }
    }
}

func recurringCardColor(for item: LedgerSubscriptionAnalytics.SubscriptionItem, theme: LedgerTheme) -> Color {
    if let hex = item.meta.accentHex, hex.count == 7, hex.hasPrefix("#"),
       let rgb = UInt32(hex.dropFirst(), radix: 16) {
        return Color(ledgerRGB: rgb)
    }
    switch item.plan.kind {
    case .expense:
        return item.meta.autoRenew ? theme.accent : Color(ledgerRGB: 0x1F2424)
    case .income:
        return theme.income
    case .transfer:
        return theme.transfer
    }
}

func recurringSystemIcon(for item: LedgerSubscriptionAnalytics.SubscriptionItem) -> String {
    switch item.plan.kind {
    case .expense: item.meta.autoRenew ? "repeat" : "calendar.badge.exclamationmark"
    case .income: item.meta.autoRenew ? "arrow.down.circle.fill" : "calendar.badge.plus"
    case .transfer: item.meta.autoRenew ? "arrow.left.arrow.right" : "arrow.triangle.2.circlepath"
    }
}
