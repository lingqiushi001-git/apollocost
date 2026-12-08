import ApolloCostCore
import SwiftUI

struct StatisticsSettingsSheet: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.dismiss) private var dismiss
    @Binding var colorsBalance: Bool
    @State private var error: String?

    private var store: LedgerStore { controller.store }
    private var order: [String] {
        LedgerStatisticsSection.normalized(store.recordPreferencesSnapshot.statisticsChartOrder ?? [])
    }

    var body: some View {
        NavigationStack {
            LedgerForm {
                Section("卡片顺序") {
                    ForEach(order, id: \.self) { id in
                        if let section = LedgerStatisticsSection(rawValue: id) {
                            Text(section == .flowTrend ? "收支趋势" : section.title)
                                .accessibilityAction(named: Text("上移")) { move(id, by: -1) }
                                .accessibilityAction(named: Text("下移")) { move(id, by: 1) }
                        }
                    }
                    .onMove { offsets, destination in
                        var updated = order
                        updated.move(fromOffsets: offsets, toOffset: destination)
                        saveOrder(updated)
                    }
                    Button("恢复默认顺序") { saveOrder(LedgerStatisticsSection.defaultOrder) }
                        .disabled(order == LedgerStatisticsSection.defaultOrder)
                }
                Section {
                    Toggle("允许全部与自定义范围", isOn: option(\.allowsCustomStatisticsRange, default: true))
                    Toggle("显示无消费期", isOn: option(\.showsNonConsumptionPeriods, default: false))
                    Toggle("结余染色", isOn: $colorsBalance)
                } header: {
                    Text("统计偏好")
                } footer: {
                    Text("无消费期设置用于账单汇总和分类的日均、月均或年均。")
                }
            }
            .navigationTitle("卡片排序与设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { EditButton() }
            }
        }
        .alert("统计偏好未保存", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好", role: .cancel) { error = nil }
        } message: {
            Text(error ?? "")
        }
    }

    private func option(_ key: WritableKeyPath<LedgerLocalPreferenceSnapshot.RecordValues, Bool?>,
                        default fallback: Bool) -> Binding<Bool> {
        Binding(get: { store.recordPreferencesSnapshot[keyPath: key] ?? fallback }, set: { value in
            error = store.updateRecordPreferences { $0[keyPath: key] = value }
        })
    }

    private func move(_ id: String, by offset: Int) {
        saveOrder(LedgerStatisticsSection.moving(order, id: id, by: offset))
    }

    private func saveOrder(_ updated: [String]) {
        guard updated != order else { return }
        error = store.updateRecordPreferences { $0.statisticsChartOrder = updated }
    }
}
