import Foundation
import ParcelKit

/// Format the stored event at snapshot time, including parcels fetched in another language.
/// Keep carrier-specific instructions available verbatim without sending them to a translator.
struct HistoryText {
    let title: String
    let detail: String?
    let summary: String?
    let original: String?

    private static let inPostTitles = [
        "DELIVERED": "DELIVERED",
        "STORED PARCEL TEMPORARY PARCEL LOCKER": "STACK_IN_BOX_MACHINE",
        "STORED PARCEL TEMPORARY PACZKOMAT": "STACK_IN_BOX_MACHINE",
        "HANDED OVER FOR DELIVERY": "OUT_FOR_DELIVERY",
        "READY FOR PICKUP": "READY_TO_PICKUP",
        "READY FOR COLLECTION": "READY_FOR_COLLECTION",
        "PARCEL CREATED": "CREATED",
        "SHIPMENT CREATED": "CREATED",
        "PREPARED BY THE SENDER": "CONFIRMED",
        "COLLECTED FROM SENDER": "COLLECTED_FROM_SENDER",
        "PICKED UP FROM SENDER": "TAKEN_BY_COURIER",
        "ADMITTED TO THE SORTING CENTRE": "ADOPTED_AT_SORTING_CENTER",
        "ADMITTED TO THE SORTING CENTER": "ADOPTED_AT_SORTING_CENTER",
        "SENT FROM THE SORTING CENTRE": "SENT_FROM_SORTING_CENTER",
        "SENT FROM THE SORTING CENTER": "SENT_FROM_SORTING_CENTER",
        "ON THE WAY": "SENT_FROM_SOURCE_BRANCH",
        "RETURNED TO SENDER": "RETURNED_TO_SENDER"
    ]

    private static func label(_ text: String, code: String?, carrier: Carrier, status: ParcelStatus?) -> String? {
        // A label already in the app dictionary can be more specific than the normalized stage.
        if L10n.translation(of: text, in: .en) != nil { return LT(text) }
        if let source = StatusNormalizer.rawLabel(code, carrier: carrier) { return LT(source) }
        if carrier == .inpost {
            // InPost sometimes omits event codes, or sends a log whose timestamps don't match.
            let key = text.uppercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
            let aliased = inPostTitles[key] ?? key.replacingOccurrences(of: " ", with: "_")
            if let source = StatusNormalizer.rawLabel(aliased, carrier: carrier) { return LT(source) }
        }
        if let status, status != .unknown { return StatusNormalizer.label(for: status) }
        // Avoid substring matching, e.g. "not delivered" must not mean delivered.
        let stage: ParcelStatus
        switch text.lowercased() {
        case "shipment created", "label created", "created": stage = .created
        case "shipped", "in transit", "on the way", "departed", "arrival scan", "departure scan": stage = .inTransit
        case "out for delivery", "handed over for delivery": stage = .outForDelivery
        case "ready for pickup", "ready for collection", "available for pickup": stage = .readyForPickup
        case "delivered", "delivered to recipient": stage = .delivered
        case "cancelled", "canceled": stage = .cancelled
        case "returned to sender": stage = .returned
        case "delivery failed", "delivery exception", "not delivered": stage = .exception
        default: return nil
        }
        return StatusNormalizer.label(for: stage)
    }

    static func rowLabel(_ parcel: Parcel, fallback: String) -> String {
        guard let source = parcel.statusText, L10n.translation(of: source, in: .en) == nil,
              let label = label(source, code: parcel.rawStatus, carrier: parcel.carrier, status: parcel.status)
        else { return fallback }
        return label.count > 30 && parcel.status != .unknown ? StatusNormalizer.label(for: parcel.status) : label
    }

    init(_ event: TrackingEvent, carrier: Carrier) {
        let text = event.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let localized = Self.label(text, code: event.code, carrier: carrier, status: event.status)
        title = localized ?? L("Inny status")
        var source = [String]()
        if !text.isEmpty && text != title && (localized == nil || text != event.code) && L10n.translation(of: text, in: .en) == nil {
            source.append(text)
        }
        let info = event.detail?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !info.isEmpty && info != text && L10n.translation(of: info, in: .en) != nil {
            detail = LT(info)
        } else {
            detail = nil
            if !info.isEmpty && info != text && info != title { source.append(info) }
        }
        // Only summarize known templates. Never invent delivery instructions for a custom message.
        let prefix = info.prefix(96).lowercased()
        if carrier == .inpost && prefix.hasPrefix("the journey of the shipment from the sender to the recipient has ended") {
            summary = "received"
        } else if carrier == .inpost && prefix.hasPrefix("what does it mean that the parcel locker is temporary") {
            summary = "temporaryLocker"
        } else if carrier == .inpost && prefix.hasPrefix("almost there! the shipment will probably be delivered") {
            summary = "withCourier"
        } else {
            summary = nil
        }
        original = source.isEmpty ? nil : source.joined(separator: "\n")
    }
}
