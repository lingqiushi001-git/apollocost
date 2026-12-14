import ApolloCostCore
import SwiftUI

struct HomeCalendarHeatmapView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.ledgerMoneyDisplay) private var moneyDisplay
    @Binding var selectedDay: Date?
    let currencyCode: String
    let formatMoney: (Int64) -> String

    @State private var isExpanded = true

    private var store: LedgerStore { controller.store }
    private var calendar: Calendar { Calendar.current }

    private struct CalendarCell: Identifiable {
        let id: Date
        let date: Date
        let inMonth: Bool
        let summary: DailyIncomeExpenseSummary?
    }

    var body: some View {
        let summaries = store.dailyIncomeExpenseSummaries(for: controller.month, calendar: calendar)
        let summaryMap = Dictionary(uniqueKeysWithValues: summaries.map { (calendar.startOfDay(for: $0.start), $0) })
        let cells = monthCells(summaryMap: summaryMap)
        let weekdays = weekdayHeaders()

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label("消费日历", systemImage: "calendar")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.muted)
                Spacer()
                if selectedDay != nil {
                    Button {
                        selectedDay = nil
                    } label: {
                        Text("显示整月")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .foregroundStyle(theme.accentText)
                            .background(theme.soft, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清除日期筛选，显示整月流水")
                }
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { isExpanded.toggle() }
                } label: {
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.muted)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isExpanded ? "收起日历" : "展开日历")
            }

            if isExpanded {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
                    ForEach(weekdays, id: \.self) { symbol in
                        Text(symbol)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(theme.muted)
                            .frame(maxWidth: .infinity)
                            .padding(.bottom, 2)
                    }
                    ForEach(cells) { cell in
                        dayCellView(cell)
                    }
                }
            }

            if let selectedDay {
                let key = calendar.startOfDay(for: selectedDay)
                let summary = summaryMap[key]
                HStack(spacing: 10) {
                    Text(selectedDay, format: .dateTime.month().day().weekday(.abbreviated))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.text)
                    Spacer()
                    Text("支出 " + formatMoney(summary?.expense ?? 0))
                        .foregroundStyle(theme.expense)
                    Text("收入 " + formatMoney(summary?.income ?? 0))
                        .foregroundStyle(theme.income)
                }
                .font(.caption.monospacedDigit())
                .padding(.top, 2)
            }
        }
        .ledgerCard()
    }

    private func dayCellView(_ cell: CalendarCell) -> some View {
        let expense = cell.summary?.expense ?? 0
        let income = cell.summary?.income ?? 0
        let isSelected = selectedDay.map { calendar.isDate($0, inSameDayAs: cell.date) } ?? false
        let isToday = calendar.isDateInToday(cell.date)
        let display = LedgerCalendarCellDisplay(
            expenseMinor: expense,
            incomeMinor: income,
            usesHeatmap: true,
            isSelected: isSelected,
            isOutsideMonth: !cell.inMonth
        )
        let fill: Color = switch display.backgroundRole {
        case .base: theme.background.opacity(cell.inMonth ? 0.55 : 0.25)
        case .theme: theme.accent.opacity(display.alpha)
        case .expense: theme.expense.opacity(display.alpha)
        case .income: theme.income.opacity(display.alpha)
        }

        return Button {
            guard cell.inMonth else { return }
            if isSelected {
                selectedDay = nil
            } else {
                selectedDay = cell.date
            }
        } label: {
            VStack(spacing: 2) {
                Text(String(calendar.component(.day, from: cell.date)))
                    .font(.caption2.weight(isToday || isSelected ? .bold : .semibold))
                    .monospacedDigit()
                    .foregroundStyle(
                        !cell.inMonth ? theme.muted.opacity(0.35)
                        : isSelected ? theme.accentText
                        : isToday ? theme.accent
                        : theme.text
                    )
                if cell.inMonth && (expense > 0 || income > 0) {
                    Text(compactAmount(expense > 0 ? expense : income, isExpense: expense > 0))
                        .font(.system(size: 9, weight: .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .foregroundStyle(expense > 0 ? theme.expense : theme.income)
                } else {
                    Text(" ")
                        .font(.system(size: 9))
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 40)
            .background(fill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(theme.accent, lineWidth: 1.5)
                } else if isToday && cell.inMonth {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(theme.accent.opacity(0.45), lineWidth: 0.8)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!cell.inMonth)
        .accessibilityLabel(cell.date.formatted(date: .complete, time: .omitted))
        .accessibilityValue(accessibilitySummary(expense: expense, income: income, inMonth: cell.inMonth))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func accessibilitySummary(expense: Int64, income: Int64, inMonth: Bool) -> String {
        guard inMonth else { return "非本月日期" }
        if expense == 0 && income == 0 { return "无收支记录" }
        return "支出 \(moneyDisplay.amount(expense))，收入 \(moneyDisplay.amount(income))"
    }

    private func compactAmount(_ minor: Int64, isExpense: Bool) -> String {
        let prefix = isExpense ? "-" : "+"
        let major = Double(minor) / 100.0
        if major >= 10_000 {
            return String(format: "%@%.1fw", prefix, major / 10_000.0)
        }
        if minor % 100 == 0 {
            return "\(prefix)\(minor / 100)"
        }
        return String(format: "%@%.0f", prefix, major)
    }

    private func weekdayHeaders() -> [String] {
        let first = store.periodRules.firstWeekday == 1 ? 1 : 2 // 1 = Sunday, 2 = Monday
        let base = ["日", "一", "二", "三", "四", "五", "六"]
        let shift = first - 1
        return Array(base[shift...]) + Array(base[..<shift])
    }

    private func monthCells(summaryMap: [Date: DailyIncomeExpenseSummary]) -> [CalendarCell] {
        guard let monthInterval = calendar.dateInterval(of: .month, for: controller.month) else { return [] }
        let monthStart = calendar.startOfDay(for: monthInterval.start)
        let firstWeekday = store.periodRules.firstWeekday == 1 ? 1 : 2
        let startWeekday = calendar.component(.weekday, from: monthStart)
        let leading = (startWeekday - firstWeekday + 7) % 7
        guard let gridStart = calendar.date(byAdding: .day, value: -leading, to: monthStart) else { return [] }

        let dayCount = calendar.dateComponents([.day], from: monthStart, to: monthInterval.end).day ?? 30
        let totalSlots = ((leading + dayCount + 6) / 7) * 7
        return (0..<totalSlots).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: gridStart) else { return nil }
            let dayStart = calendar.startOfDay(for: date)
            let inMonth = calendar.isDate(dayStart, equalTo: monthStart, toGranularity: .month)
            return CalendarCell(id: dayStart, date: dayStart, inMonth: inMonth, summary: summaryMap[dayStart])
        }
    }
}
