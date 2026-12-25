import ApolloCostCore
import Charts
import SwiftUI

extension StatsView {
    @ViewBuilder func cards(_ data: StatisticsData, width: CGFloat) -> some View {
        let wide = horizontalSizeClass == .regular && verticalSizeClass != .compact && width >= 700
        let count = wide && !dynamicType.isAccessibilitySize ? 2 : 1
        let order = LedgerStatisticsSection.normalized(preferences.statisticsChartOrder ?? [])
        let hidden = Set(preferences.hiddenStatisticsSections ?? [])
        let visible = order.compactMap(LedgerStatisticsSection.init(rawValue:)).filter {
            !hidden.contains($0.rawValue) && (!cycle.isRange || ($0 != .flowTrend && $0 != .assetTrend))
        }
        if visible.isEmpty {
            VStack(spacing: 12) {
                Text(hidden.count == order.count ? "已隐藏全部统计模块" : "当前时间范围内没有可显示的模块")
                    .foregroundStyle(theme.muted)
                Button("配置统计模块") { panel = .settings }
                    .foregroundStyle(theme.accentText).frame(minHeight: 44)
            }
            .frame(maxWidth: .infinity)
            .ledgerCard()
        } else {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: count), spacing: 14) {
                ForEach(visible) { section in
                    card(section, data: data)
                }
            }
        }
    }

    @ViewBuilder private func card(_ section: LedgerStatisticsSection, data: StatisticsData) -> some View {
        let totals = data.totals
        switch section {
        case .incomeExpense:
            incomeExpenseCard(section.title, data: data)
        case .categories: categoryCard(data)
        case .billSummary: billSummary(data)
        case .flowTrend: flowTrend(data)
        case .assetTrend: assetTrend
        case .transfers:
            StatisticsMetrics(title: section.title, metrics: [
                ("还款", totals?.repayments, theme.text), ("收款", totals?.collections, theme.text),
                ("转账", totals?.transfer, theme.text), ("充值", totals?.recharge, theme.text),
                ("借入", totals?.borrowed, theme.text), ("借出", totals?.lent, theme.text)
            ]) { openMetric($0, data: data) }
        case .reimbursements:
            VStack(alignment: .leading, spacing: 12) {
                StatisticsMetrics(title: section.title, metrics: [
                    (store.pendingReimbursementAllDates ? "待报销（全部日期）" : "待报销", data.pendingReimbursement, theme.text),
                    ("已报销", totals?.reimbursed, theme.text),
                    ("报销入账", totals?.reimbursementIncome, theme.text)
                ], usesCard: false) { openMetric($0, data: data) }
                Divider()
                Button { pendingIdentities = nil; panel = .reimbursements } label: {
                    HStack {
                        Label("报销中心", systemImage: "doc.text")
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption)
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(theme.accentText)
            }
            .ledgerCard()
        }
    }

    private func incomeExpenseCard(_ title: String, data: StatisticsData) -> some View {
        let totals = data.totals
        let balance = totals.flatMap(FlowMetric.balance.amount)
        let balanceColor: Color = colorsBalance
            ? (balance.map { $0 >= 0 ? theme.income : theme.expense } ?? theme.muted)
            : theme.text
        let primaryMetrics: [(String, Int64?, Color)] = [
            ("支出", totals?.expense, theme.expense),
            ("收入", totals?.income, theme.income),
            ("结余", balance, balanceColor)
        ]
        let secondaryMetrics: [(String, Int64?, Color)] = [
            (cycle.averageUnit + "支出", data.average(.expense), theme.text),
            (cycle.averageUnit + "收入", data.average(.income), theme.text),
            ("退款", totals?.refund, theme.text),
            ("退款收入", totals?.refundIncome, theme.text),
            ("优惠", totals?.discount, theme.text),
            ("手续费", totals?.fee, theme.text)
        ]
        return VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .topLeading),
                                     count: dynamicType.isAccessibilitySize ? 1 : 3), spacing: 12) {
                ForEach(primaryMetrics.indices, id: \.self) { index in
                    let metric = primaryMetrics[index]
                    let shown = StatisticsLabels.money(metric.1, display: moneyDisplay)
                    Button { openMetric(metric.0, data: data) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(metric.0).font(.caption).foregroundStyle(theme.muted)
                            Text(shown).ledgerHero(24).monospacedDigit().foregroundStyle(metric.2)
                                .minimumScaleFactor(0.65).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(metric.0)
                        .accessibilityValue(shown)
                    }
                    .buttonStyle(.plain)
                    .disabled(metric.1 == nil)
                }
            }
            Divider()
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .topLeading),
                                     count: dynamicType.isAccessibilitySize ? 1 : 2), spacing: 10) {
                ForEach(secondaryMetrics.indices, id: \.self) { index in
                    let metric = secondaryMetrics[index]
                    let shown = StatisticsLabels.money(metric.1, display: moneyDisplay)
                    Button { openMetric(metric.0, data: data) } label: {
                        StatisticsMetricRow(label: metric.0, value: shown, color: metric.2)
                    }
                    .buttonStyle(.plain)
                    .disabled(metric.1 == nil)
                }
            }
        }
        .ledgerCard()
    }

    private func categoryCard(_ data: StatisticsData) -> some View {
        let parents = categories(in: data.totals)
        let leaves = categories(in: data.leaves)
        let grouped = groupsParents
        let categories = grouped ? parents : leaves
        let leafAmounts = Dictionary(uniqueKeysWithValues: self.categories(in: data.leafComparison).map { ($0.id, $0.amount) })
        let previous = grouped ? data.comparison : data.leafComparison
        let comparisonAmounts = Dictionary(uniqueKeysWithValues: self.categories(in: previous).map { ($0.id, $0.amount) })
        let total = categories.reduce(Decimal.zero) { $0 + Decimal($1.amount) }
        return VStack(alignment: .leading, spacing: 12) {
            Text("分类详情").font(.headline).accessibilityAddTraits(.isHeader)
            StatisticsChoicePicker(title: "分类收支", selection: $categoryMetric, choices: [.expense, .income])
            ViewThatFits(in: .horizontal) {
                HStack { groupingMenu; Spacer(); if !cycle.isRange { comparisonMenu } }
                VStack(alignment: .leading) { groupingMenu; if !cycle.isRange { comparisonMenu } }
            }
            if categories.isEmpty {
                StatisticsNotice(text: data.totals == nil ? "分类统计暂不可用" : "本期暂无该类收支")
            } else {
                categoryDonut(categories, total: total, title: categoryMetric.rawValue + "合计",
                              grouped: grouped, data: data)
                ForEach(Array(categories.enumerated()), id: \.element.id) { index, item in
                    let subcategories = grouped ? children(of: item, in: leaves) : []
                    let expanded = expandedCategories.contains(item.id)
                    VStack(spacing: 6) {
                        HStack(spacing: 4) {
                            categoryRow(item, index: index, total: NSDecimalNumber(decimal: total).doubleValue,
                                        previousAmount: previous.map { _ in comparisonAmounts[item.id] ?? 0 },
                                        grouped: grouped, data: data)
                            if !subcategories.isEmpty {
                                expansionButton(item, expanded: expanded)
                            }
                        }
                        if expanded && !subcategories.isEmpty {
                            VStack(spacing: 6) {
                                ForEach(subcategories) { child in
                                    categoryRow(child, index: index, total: Double(item.amount),
                                                previousAmount: data.leafComparison.map { _ in leafAmounts[child.id] ?? 0 },
                                                grouped: false, data: data)
                                }
                            }
                            .padding(.leading, 22)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                        }
                    }
                    .clipped()
                }
            }
        }
        .ledgerCard()
    }

    private func expansionButton(_ item: LedgerStatisticsCategory, expanded: Bool) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                if expanded { expandedCategories.remove(item.id) }
                else { expandedCategories.insert(item.id) }
            }
        } label: {
            Image(systemName: "chevron.down").font(.caption.bold())
                .rotationEffect(.degrees(expanded ? 180 : 0))
                .frame(width: 28, height: 28).background(theme.soft, in: Circle())
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(theme.accentText)
        .accessibilityLabel((expanded ? "收起" : "展开") + item.name + "下级分类")
        .accessibilityValue(expanded ? "已展开" : "已收起")
    }

    private var groupingMenu: some View {
        Menu {
            Picker("分类层级", selection: $groupsParents) {
                Text("一级分类").tag(true)
                Text("全部分类").tag(false)
            }
        } label: {
            Label(groupsParents ? "一级分类" : "全部分类", systemImage: "chevron.up.chevron.down")
                .font(.subheadline).frame(minHeight: 44)
        }
        .accessibilityLabel("分类层级")
        .accessibilityValue(groupsParents ? "一级分类" : "全部分类")
    }

    private var comparisonMenu: some View {
        Menu {
            Picker("分类增减", selection: $comparison) {
                ForEach(CategoryComparison.allCases, id: \.self) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
        } label: {
            Label(comparison == .off ? "同比／环比" : comparison.rawValue, systemImage: "arrow.up.arrow.down")
                .font(.subheadline).frame(minHeight: 44)
        }
        .accessibilityLabel("分类增减对照")
        .accessibilityValue(comparison.rawValue)
    }

    private func categories(in snapshot: LedgerStatisticsSnapshot?) -> [LedgerStatisticsCategory] {
        (categoryMetric == .income ? snapshot?.incomeCategories : snapshot?.expenseCategories) ?? []
    }

    private func children(of parent: LedgerStatisticsCategory, in leaves: [LedgerStatisticsCategory]) -> [LedgerStatisticsCategory] {
        guard parent.categoryID != nil else { return [] }
        let contributing = leaves.filter { !$0.entryIdentities.isDisjoint(with: parent.entryIdentities) }
        return contributing.contains { $0.categoryID != parent.categoryID } ? contributing : []
    }

    private func categoryDonut(_ categories: [LedgerStatisticsCategory], total: Decimal, title: String,
                               grouped: Bool, data: StatisticsData) -> some View {
        let selected = categories.first { $0.id == selectedCategory }
        let caption = selected?.name ?? title
        let value = selected.map { StatisticsLabels.money($0.amount, display: moneyDisplay) } ?? moneyDisplay.aggregateAmount(total)
        return VStack(spacing: 4) {
            Chart(Array(categories.enumerated()), id: \.element.id) { index, item in
                SectorMark(angle: .value("金额", Double(item.amount)), innerRadius: .ratio(0.70))
                    .foregroundStyle(categoryColor(index).opacity(selected == nil || selected?.id == item.id ? 1 : 0.35))
                    .accessibilityLabel(item.name)
                    .accessibilityValue(StatisticsLabels.money(item.amount, display: moneyDisplay))
            }
            .chartAngleSelection(value: Binding<Double?>(get: { nil }, set: { angle in
                guard let angle else { return }
                var upper = 0.0
                selectedCategory = categories.first { item in
                    upper += Double(item.amount)
                    return angle < upper
                }?.id ?? categories.last?.id
            }))
            .chartGesture { proxy in
                SpatialTapGesture().onEnded { point in
                    let size = proxy.plotSize
                    let radius = min(size.width, size.height) / 2
                    let distance = hypot(point.location.x - size.width / 2, point.location.y - size.height / 2)
                    if distance >= radius * 0.70 && distance <= radius {
                        proxy.selectAngleValue(at: proxy.angle(at: point.location))
                    }
                }
            }
            .overlay {
                if !dynamicType.isAccessibilitySize {
                    VStack(spacing: 2) {
                        Text(caption).font(.caption).foregroundStyle(theme.muted)
                        Text(value).ledgerHero(20).monospacedDigit().minimumScaleFactor(0.55)
                            .foregroundStyle(categoryMetric.color(theme))
                    }
                    .lineLimit(1)
                    .frame(maxWidth: 100)
                    .allowsHitTesting(false)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(caption)
                    .accessibilityValue(value)
                }
            }
            .frame(height: 168)
            if let selected {
                Button { openCategory(selected, grouped: grouped, data: data) } label: {
                    Label("查看" + selected.name + "明细", systemImage: "arrow.up.right")
                        .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                }
            } else if dynamicType.isAccessibilitySize {
                StatisticsMetric(label: caption, value: value, color: categoryMetric.color(theme))
            }
        }
    }

    private func categoryRow(_ item: LedgerStatisticsCategory, index: Int, total: Double, previousAmount: Int64?,
                             grouped: Bool, data: StatisticsData) -> some View {
        let percent = total > 0 ? Double(item.amount) / total : 0
        let change: String? = {
            guard comparison != .off, !cycle.isRange else { return nil }
            guard let previousAmount else { return comparison.rawValue + " —" }
            let delta = item.amount - previousAmount
            guard previousAmount > 0 else { return comparison.rawValue + " ▲ 新增" }
            let direction = delta < 0 ? "▼" : "▲"
            let change = abs(Double(delta) / Double(previousAmount))
            return comparison.rawValue + " " + direction + change.formatted(.percent.precision(.fractionLength(1)))
        }()
        return Button {
            openCategory(item, grouped: grouped, data: data)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        categoryLabel(item, index: index)
                        Spacer()
                        Text(StatisticsLabels.money(item.amount, display: moneyDisplay)).monospacedDigit()
                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(theme.muted)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        categoryLabel(item, index: index)
                        Text(StatisticsLabels.money(item.amount, display: moneyDisplay)).monospacedDigit()
                    }
                }
                Text([percent.formatted(.percent.precision(.fractionLength(1))), "\(item.entryIdentities.count) 笔", change]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(theme.muted)
                ProgressView(value: min(1, percent)).tint(categoryColor(index)).accessibilityHidden(true)
            }
            .padding(.vertical, 4)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func categoryLabel(_ item: LedgerStatisticsCategory, index: Int) -> some View {
        Label {
            Text(item.name).font(.subheadline.weight(.semibold))
        } icon: {
            Circle().fill(categoryColor(index)).frame(width: 9, height: 9)
        }
    }

    private func categoryColor(_ index: Int) -> Color {
        let colors = [categoryMetric.color(theme), theme.transfer, Color(ledgerRGB: 0xDC9753),
                      Color(ledgerRGB: 0xA087C2), theme.accent, Color(ledgerRGB: 0xC57E82)]
        return colors[index % colors.count]
    }

    private func openCategory(_ item: LedgerStatisticsCategory, grouped: Bool, data: StatisticsData) {
        categoryRoute = CategoryStatisticsRoute(key: item.id, name: item.name,
            income: categoryMetric == .income, groupsParents: grouped, scope: data.scope,
            cycle: cycle, date: date, period: data.period, display: display)
    }

    private func openMetric(_ title: String, data: StatisticsData) {
        let mapping: [String: (String, TransactionRow.Side)] = [
            "支出": ("expense", .fee), "收入": ("income", .discount), "退款": ("refund", .record),
            "退款收入": ("refundIncome", .excess), "优惠": ("discount", .discount), "手续费": ("fee", .fee),
            "还款": ("repayments", .record), "收款": ("collections", .record), "转账": ("transfer", .record),
            "充值": ("recharge", .record), "借入": ("borrowed", .record), "借出": ("lent", .record),
            "待报销": ("pending", .record), "待报销（全部日期）": ("pending", .record),
            "已报销": ("reimbursed", .record), "报销入账": ("reimbursementIncome", .record)
        ]
        let metricTitle = title.hasPrefix(cycle.averageUnit) ? String(title.dropFirst(cycle.averageUnit.count)) : title
        let metric = mapping[metricTitle]
        let allPending = title == "待报销（全部日期）"
        let interval = allPending ? allDates : data.period
        let snapshot = allPending ? LedgerStatisticsEngine.snapshot(document: store.searchDocument, scope: data.scope,
            period: interval, groupsParents: false, showsHidden: store.showsHiddenAccountsAndBills) : data.totals
        let identities = metric.map { snapshot?.sourceIdentities[$0.0] ?? [] }
        if metric?.0 == "pending" {
            pendingIdentities = identities
            panel = .reimbursements
            return
        }
        openBills(title: title + "账单", period: interval, scope: data.scope, identities: identities, side: metric?.1 ?? .record)
    }

    private func openBills(title: String, period: DateInterval, scope: LedgerSearchFilter,
                           identities: Set<LedgerSearchEntryIdentity>? = nil, side: TransactionRow.Side = .record) {
        billRoute = StatisticsBillRoute(title: title, period: period, scope: scope, identities: identities, side: side)
        panel = .bills
    }

    private func billSummary(_ data: StatisticsData) -> some View {
        let visible = data.buckets.filter { bucket in
            display.showsSummaryPeriod(begin: bucket.id, hasIncomeOrExpense: bucket.snapshot.map {
                !$0.sourceIdentities["income", default: []].isEmpty || !$0.sourceIdentities["expense", default: []].isEmpty
            }, now: data.now)
        }.reversed()
        return VStack(alignment: .leading, spacing: 10) {
            Text("账单汇总表").font(.headline).accessibilityAddTraits(.isHeader)
            let table = Grid(alignment: .trailing, horizontalSpacing: 6, verticalSpacing: 10) {
                GridRow {
                    Text(cycle == .year ? "月份" : cycle.isRange ? "年份" : "日期").gridColumnAlignment(.leading)
                    Text("支出").frame(maxWidth: .infinity, alignment: .trailing)
                    Text("收入").frame(maxWidth: .infinity, alignment: .trailing)
                    Text("结余").frame(maxWidth: .infinity, alignment: .trailing)
                }
                .fontWeight(.semibold)
                Divider()
                tableRow("总计", income: data.totals?.income, expense: data.totals?.expense,
                         balance: data.totals.flatMap(FlowMetric.balance.amount))
                tableRow(cycle.averageUnit, income: data.average(.income), expense: data.average(.expense),
                         balance: StatisticsLabels.balance(income: data.average(.income), expense: data.average(.expense)))
                ForEach(Array(visible)) { bucket in
                    tableRow(StatisticsLabels.bucket(bucket.id, cycle: cycle), income: bucket.snapshot?.income,
                             expense: bucket.snapshot?.expense, balance: bucket.snapshot.flatMap(FlowMetric.balance.amount)) {
                        openBills(title: StatisticsLabels.bucket(bucket.id, cycle: cycle, full: true) + "账单",
                                  period: bucket.period, scope: data.scope)
                    }
                }
            }
            .font(.caption.monospacedDigit())
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            if dynamicType.isAccessibilitySize {
                ScrollView(.horizontal) { table }
            } else {
                table.frame(maxWidth: .infinity)
            }
            if visible.isEmpty { StatisticsNotice(text: "所选期间暂无汇总明细") }
        }
        .ledgerCard()
    }

    private func tableRow(_ label: String, income: Int64?, expense: Int64?, balance: Int64?,
                          action: (() -> Void)? = nil) -> some View {
        GridRow {
            if let action {
                Button(action: action) {
                    Text(label).foregroundStyle(theme.accentText)
                        .frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("查看" + label + "账单")
            } else {
                Text(label)
            }
            Text(StatisticsLabels.money(expense, display: moneyDisplay))
            Text(StatisticsLabels.money(income, display: moneyDisplay))
            Text(StatisticsLabels.money(balance, display: moneyDisplay))
                .foregroundStyle(colorsBalance ? balance.map { $0 >= 0 ? theme.income : theme.expense } ?? theme.muted : theme.text)
        }
    }

    private var chartStylePicker: some View {
        HStack(spacing: 0) {
            ForEach([true, false], id: \.self) { option in
                Button { bars = option } label: {
                    HStack(spacing: 4) {
                        Image(systemName: option ? "chart.bar" : "chart.xyaxis.line")
                        Text(option ? "柱状" : "折线")
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(option == bars ? theme.accentText : theme.muted)
                    .padding(.horizontal, 9).frame(minHeight: 26)
                    .background(option == bars ? theme.card : Color.clear, in: Capsule())
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(option == bars ? .isSelected : [])
            }
        }
        .padding(2)
        .background(theme.soft.opacity(0.65), in: Capsule())
    }

    private func flowTrend(_ data: StatisticsData) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            let layout = dynamicType.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading))
                                                         : AnyLayout(HStackLayout())
            layout {
                Text("收支趋势图").font(.headline).accessibilityAddTraits(.isHeader)
                if !dynamicType.isAccessibilitySize { Spacer(minLength: 4) }
                chartStylePicker
            }
            StatisticsChoicePicker(title: "收支指标", selection: $flowMetric, choices: FlowMetric.allCases)
            StatisticsTrendChart(
                points: data.buckets.map { bucket in
                    StatisticsTrendPoint(axis: StatisticsLabels.bucket(bucket.id, cycle: cycle),
                                         title: StatisticsLabels.bucket(bucket.id, cycle: cycle, full: true),
                                         amount: bucket.snapshot.flatMap(flowMetric.amount))
                },
                color: flowMetric.color(theme), bars: bars, average: data.average(flowMetric),
                selection: $flowSelection
            )
            HStack {
                if let average = data.average(flowMetric) {
                    Text("均值 " + StatisticsLabels.money(average, display: moneyDisplay)).foregroundStyle(theme.muted)
                }
                Spacer()
                if let selection = flowSelection, data.buckets.indices.contains(Int(selection.rounded())) {
                    let bucket = data.buckets[Int(selection.rounded())]
                    Button("查看账单") {
                        openBills(title: StatisticsLabels.bucket(bucket.id, cycle: cycle, full: true) + "账单",
                                  period: bucket.period, scope: data.scope)
                    }
                }
            }.font(.caption.monospacedDigit())
        }
        .ledgerCard()
    }

    private var assetTrend: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Text(assetMetric.chartTitle).accessibilityLabel(assetMetric.chartTitle).font(.headline).accessibilityAddTraits(.isHeader)
                Text(asOfToday ? "截至今日" : "含未来流水")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(theme.muted)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(theme.soft, in: Capsule())
                Spacer()
            }
            StatisticsChoicePicker(title: "资产指标", selection: $assetMetric, choices: AssetMetric.allCases)
            if assets.isEmpty {
                StatisticsNotice(text: "此期间在今日之后。可在「我的 → 资产设置」关闭「金额仅统计至今日」查看未来流水。")
            } else {
                StatisticsTrendChart(points: assets.map {
                    StatisticsTrendPoint(axis: StatisticsLabels.bucket($0.id, cycle: .month),
                                         title: $0.id.formatted(.dateTime.year().month().day()),
                                         amount: $0.amount(assetMetric), projected: $0.projected)
                }, color: theme.accentText, bars: false, selection: $assetSelection)
                if assets.contains(where: { $0.totals == nil }) && assets.contains(where: { $0.totals != nil }) {
                    StatisticsNotice(text: "部分日期的资产估值暂不可用，缺失处留空。")
                }
                if assets.contains(where: { $0.projected && $0.totals != nil }) {
                    Text("虚线按已录入的未来流水计算。").font(.caption).foregroundStyle(theme.muted)
                }
            }
            Text("资产按当前账本和资产归属设置估值。").font(.caption).foregroundStyle(theme.muted)
        }
        .ledgerCard()
    }
}
