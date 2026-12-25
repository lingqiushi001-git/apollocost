import ApolloCostCore
import Foundation
import UserNotifications

@MainActor
enum SubscriptionReminderScheduler {
    static let identifierPrefix = "apollocost.subscription.remind."

    static func syncReminders(
        plans: [LedgerRecurringPlan],
        metaMap: [String: LedgerLocalPreferenceSnapshot.RecurringSubscriptionMeta]?
    ) {
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { pending in
            let existing = pending
                .map(\.identifier)
                .filter { $0.hasPrefix(identifierPrefix) }
            if !existing.isEmpty {
                center.removePendingNotificationRequests(withIdentifiers: existing)
            }
            let eligible = plans.compactMap { plan -> (LedgerRecurringPlan, LedgerLocalPreferenceSnapshot.RecurringSubscriptionMeta, Date)? in
                guard !plan.isPaused, !plan.isFinished,
                      let due = plan.nextDueAt else { return nil }
                let meta = LedgerSubscriptionAnalytics.resolveMeta(for: plan, in: metaMap)
                guard let days = meta.remindDaysBefore,
                      LedgerLocalPreferenceSnapshot.subscriptionRemindDayOptions.contains(days) else { return nil }
                return (plan, meta, due)
            }
            guard !eligible.isEmpty else { return }
            center.getNotificationSettings { settings in
                guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
                    return
                }
                for (plan, meta, due) in eligible {
                    let cal = (try? LedgerRecurringDomain.calendar(timeZoneIdentifier: plan.timeZoneIdentifier)) ?? .current
                    let remindDays = meta.remindDaysBefore ?? 3
                    guard let triggerDate = cal.date(byAdding: .day, value: -remindDays, to: cal.startOfDay(for: due)) else { continue }
                    var comps = cal.dateComponents([.year, .month, .day], from: triggerDate)
                    comps.hour = 9
                    comps.minute = 0
                    comps.timeZone = cal.timeZone
                    guard let fireDate = cal.date(from: comps), fireDate > Date() else { continue }

                    let content = UNMutableNotificationContent()
                    let amountText = plan.foreignAmount.map {
                        LedgerCurrency.display($0.originalMinor, code: $0.currencyCode)
                    } ?? Money.display(plan.amountMinor)
                    switch plan.kind {
                    case .expense:
                        let actionWord = meta.autoRenew ? "自动续费" : "即将到期"
                        content.title = "\(plan.name) · \(remindDays) 天后\(actionWord)"
                        content.body = "预计支出 \(amountText)，请提前确认是否继续保留。"
                    case .income:
                        let actionWord = meta.autoRenew ? "固定入账" : "预计到账"
                        content.title = "\(plan.name) · \(remindDays) 天后\(actionWord)"
                        content.body = "预计入账 \(amountText)，届时请确认到账情况。"
                    case .transfer:
                        let actionWord = meta.autoRenew ? "自动划转" : "计划划转"
                        content.title = "\(plan.name) · \(remindDays) 天后\(actionWord)"
                        content.body = "预计划转 \(amountText)，请提前确认账户余额。"
                    }
                    content.sound = .default

                    let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
                    let request = UNNotificationRequest(
                        identifier: identifierPrefix + plan.id.uuidString,
                        content: content,
                        trigger: trigger
                    )
                    center.add(request)
                }
            }
        }
    }

    static func requestAuthorizationIfNeeded() async -> Bool {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        if settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional {
            return true
        }
        guard settings.authorizationStatus == .notDetermined else { return false }
        return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }
}
