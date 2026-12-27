import ApolloCostCore
import SwiftUI

/// 变动记录时间轴（收口于账本设置二级页，使用 LazyVStack 防止长列表掉帧）。
struct SharedLedgerAuditTimelineView: View {
    @EnvironmentObject private var sharedLedger: SharedLedgerCoordinator
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.dismiss) private var dismiss

    @State private var selectedFilter: AuditFilter = .all

    private enum AuditFilter: String, CaseIterable, Hashable {
        case all = "全部"
        case entries = "流水"
        case members = "成员与账本"
        case finance = "预算与清账"
    }

    private var filteredEvents: [SharedLedgerAuditEvent] {
        let sorted = (sharedLedger.activeState?.auditLog ?? [])
            .sorted {
                if $0.timestamp != $1.timestamp { return $0.timestamp > $1.timestamp }
                return $0.id.uuidString > $1.id.uuidString
            }
        switch selectedFilter {
        case .all:
            return sorted
        case .entries:
            return sorted.filter { [.entryCreated, .entryEdited, .entryDeleted, .conflictResolved].contains($0.action) }
        case .members:
            return sorted.filter { [.bookCreated, .accountCreated, .permissionChanged, .memberLifecycle, .memberClaimed, .disclosureChanged, .bookArchived, .bookUnarchived, .bookDissolved, .accountArchived, .accountUnarchived].contains($0.action) }
        case .finance:
            return sorted.filter { [.budgetUpdated, .settlementRecorded, .poolTransfer, .poolRefund].contains($0.action) }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    StatisticsChoicePicker(
                        title: "筛选变动类型",
                        selection: $selectedFilter,
                        choices: AuditFilter.allCases,
                        label: { $0.rawValue }
                    )

                    Text("按时间倒序展示本账本的关键变动记录。")
                        .font(.caption)
                        .foregroundStyle(theme.muted)
                        .padding(.horizontal, 4)

                    if filteredEvents.isEmpty {
                        ContentUnavailableView("暂无变动记录", systemImage: "clock.arrow.circlepath")
                            .padding(.vertical, 32)
                    } else {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(filteredEvents.enumerated()), id: \.element.id) { index, event in
                                timelineRow(event, isLast: index == filteredEvents.count - 1)
                            }
                        }
                        .padding(14)
                        .background(theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .shadow(color: .black.opacity(theme.dark ? 0.14 : 0.045), radius: 6, y: 2)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(theme.background)
            .navigationTitle("变动记录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .tint(theme.accentText)
    }

    private func timelineRow(_ event: SharedLedgerAuditEvent, isLast: Bool) -> some View {
        let color = badgeColor(for: event.action)
        return HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 0) {
                Circle()
                    .fill(color)
                    .frame(width: 10, height: 10)
                    .padding(.top, 5)
                if !isLast {
                    Rectangle()
                        .fill(theme.hairline)
                        .frame(width: 1.5)
                        .frame(maxHeight: .infinity)
                        .padding(.vertical, 4)
                }
            }
            .frame(width: 12)

            VStack(alignment: .leading, spacing: 4) {
                Group {
                    if dynamicType.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 2) {
                            badgeAndName(event, color: color)
                            Text(event.timestamp, format: .dateTime.month().day().hour().minute())
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(theme.muted)
                        }
                    } else {
                        HStack(spacing: 6) {
                            badgeAndName(event, color: color)
                            Spacer(minLength: 4)
                            Text(event.timestamp, format: .dateTime.month().day().hour().minute())
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(theme.muted)
                        }
                    }
                }
                Text(event.summary)
                    .font(.subheadline)
                    .foregroundStyle(theme.text)
                if let detail = event.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(theme.muted)
                }
            }
            .padding(.bottom, isLast ? 2 : 16)
        }
    }

    private func badgeAndName(_ event: SharedLedgerAuditEvent, color: Color) -> some View {
        HStack(spacing: 6) {
            Text(event.action.chineseTitle)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(color)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(color.opacity(theme.dark ? 0.22 : 0.12), in: Capsule())
            Text(event.actorNameSnapshot)
                .font(.caption.weight(.semibold))
                .foregroundStyle(theme.text)
        }
    }

    private func badgeColor(for action: SharedAuditActionType) -> Color {
        switch action {
        case .entryDeleted, .bookArchived, .bookDissolved, .accountArchived:
            return theme.destructive
        case .permissionChanged, .disclosureChanged, .budgetUpdated:
            return theme.dark ? Color(ledgerRGB: 0xFF9C47) : Color(ledgerRGB: 0xD96818)
        case .settlementRecorded, .poolTransfer, .poolRefund, .bookUnarchived, .accountUnarchived, .memberClaimed:
            return theme.income
        case .bookCreated, .accountCreated, .entryCreated, .entryEdited, .memberLifecycle, .conflictResolved:
            return theme.accentText
        }
    }
}
