import Foundation
import Combine

public struct ExternalEntryURLDelivery: Identifiable, Equatable {
    public let id: UUID
    public let url: URL
    public let expectedScheme: String
}

@MainActor public final class ExternalEntryURLCoordinator: ObservableObject {
    public enum PendingRequestDisposition: Equatable {
        case available
        case identical
        case sameIDDifferentPayload
        case anotherRequest
    }

    @Published public private(set) var delivery: ExternalEntryURLDelivery?
    @Published private(set) var pendingRequest: LedgerExternalEntryRequest?
    @Published private(set) var localSheetOwners: Set<UUID> = []
    private var deliveryOwnerID: UUID?
    private var queuedDeliveries: [ExternalEntryURLDelivery] = []
    private var pendingOwnerID: UUID?
    private var lastReceivedURL: String?
    private var lastReceivedAt = Date.distantPast
    var queuedDeliveryCount: Int { queuedDeliveries.count }

    public init() {}

    public func receive(_ url: URL, expectedScheme: String) {
        let raw = url.absoluteString
        let now = Date()
        // SwiftUI may deliver one open event to more than one WindowGroup window.
        // Coalesce only the same URL arriving back-to-back; later user launches
        // remain distinct and are checked against the pending/saved request ID.
        if lastReceivedURL == raw, now.timeIntervalSince(lastReceivedAt) < 0.6 { return }
        lastReceivedURL = raw
        lastReceivedAt = now
        let next = ExternalEntryURLDelivery(id: UUID(), url: url, expectedScheme: expectedScheme)
        if delivery == nil {
            delivery = next
            deliveryOwnerID = nil
        } else {
            queuedDeliveries.append(next)
        }
    }

    public func claim(_ deliveryID: UUID, ownerID: UUID) -> ExternalEntryURLDelivery? {
        guard let delivery, delivery.id == deliveryID else { return nil }
        if let deliveryOwnerID, deliveryOwnerID != ownerID { return nil }
        deliveryOwnerID = ownerID
        return delivery
    }

    public func finishDelivery(_ deliveryID: UUID, ownerID: UUID) {
        guard delivery?.id == deliveryID, deliveryOwnerID == ownerID else { return }
        deliveryOwnerID = nil
        delivery = queuedDeliveries.isEmpty ? nil : queuedDeliveries.removeFirst()
    }

    @discardableResult
    public func beginPending(_ request: LedgerExternalEntryRequest, ownerID: UUID) -> Bool {
        guard pendingRequest == nil else { return false }
        pendingRequest = request
        pendingOwnerID = ownerID
        return true
    }

    public func pendingDisposition(for request: LedgerExternalEntryRequest) -> PendingRequestDisposition {
        guard let pendingRequest else { return .available }
        if pendingRequest == request { return .identical }
        if let requestID = request.requestID, requestID == pendingRequest.requestID {
            return .sameIDDifferentPayload
        }
        return .anotherRequest
    }

    public func finishPending(ownerID: UUID) {
        guard pendingOwnerID == ownerID else { return }
        pendingRequest = nil
        pendingOwnerID = nil
    }

    func setLocalSheetOpen(_ isOpen: Bool, ownerID: UUID) {
        if isOpen { localSheetOwners.insert(ownerID) }
        else { localSheetOwners.remove(ownerID) }
    }

    func hasLocalSheetOpen(inOtherWindow ownerID: UUID) -> Bool {
        localSheetOwners.contains { $0 != ownerID }
    }
}
