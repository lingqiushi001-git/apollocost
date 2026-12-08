import Foundation
import Combine

/// HI: source-backed navigation/ordinary-new transfer choices only.
/// Accounts, account selectors, saved records and active editor objects are not inputs.
public enum LedgerAssetsUIPolicy {
    public static func showsAssetsNavigation(assetsEnabled: Bool?) -> Bool {
        assetsEnabled ?? true
    }

    public static func currentDisplayCutoff(onlyThroughToday: Bool?, now: Date, calendar: Calendar = .current) -> Date? {
        guard onlyThroughToday == true else { return nil }
        return calendar.dateInterval(of: .day, for: now)?.end
    }

    public static func trendCutoff(for period: DateInterval, displayCutoff: Date?) -> Date? {
        guard let displayCutoff else { return period.end }
        guard period.start < displayCutoff else { return nil }
        return min(period.end, displayCutoff)
    }
}

/// Capture permission once per editor so turning the feature off never rewrites
/// an already-open draft. Contextual editors retain their existing choices.
public struct LedgerAssetEntrySession: Equatable, Sendable {
    public let allowsTransferAtOpening: Bool

    public init(assetsEnabledAtOpening: Bool?, isOrdinaryNew: Bool) {
        allowsTransferAtOpening = (assetsEnabledAtOpening ?? true) || !isOrdinaryNew
    }

    public func showsTransferChoice(currentIsTransfer: Bool) -> Bool {
        allowsTransferAtOpening || currentIsTransfer
    }

    public func permitsKindChange(currentIsTransfer: Bool, requestsTransfer: Bool) -> Bool {
        !requestsTransfer || showsTransferChoice(currentIsTransfer: currentIsTransfer)
    }

    /// A remembered transfer becomes the ordinary default only for this opening;
    /// the stored memory itself is left unchanged.
    public func keepsInitialKind(isTransfer: Bool) -> Bool {
        !isTransfer || allowsTransferAtOpening
    }
}

/// StateObject preserves this captured value for the mounted editor identity.
/// This avoids the unavailable SwiftUIMacros.State plugin in the local SDK.
@MainActor final class LedgerAssetEntrySessionState: ObservableObject {
    let session: LedgerAssetEntrySession
    init(session: LedgerAssetEntrySession) { self.session = session }
}
