import Foundation

extension Parcel {
    /// Only an attempt at the recipient's address, never an unsuccessful pickup or a generic delay.
    public var isMissedDeliveryAttempt: Bool {
        guard status == .exception, isHomeDelivery else { return false }
        return [rawStatus, statusText].compactMap { $0 }.contains(where: StatusNormalizer.missedDelivery)
    }

    public var isHomeDelivery: Bool {
        guard !isOutgoing, !archivedByCarrier, pickupPoint == nil,
              deliveryMethod == .door || deliveryMethod == nil else { return false }
        switch rawStatus?.uppercased() {
        case "HANDED_OVER_FOR_DELIVERY_PUDO", "HANDED_OVER_FOR_DELIVERY_SP", "TT_DWP_PUNKT",
             "TT_LK", "DELIVERYTOPOINT", "DELIVERYTOLOCKER": return false
        default: return true
        }
    }
}

extension StatusNormalizer {
    static func missedDelivery(_ raw: String) -> Bool {
        let text = fold(raw)
        switch text {
        case "unsuccessful delivery", "delivery attempt failed", "unsuccessfulattemptatdelivery",
             "secondunsuccessfulattemptatdelivery", "notdelivered", "recipient absent",
             "recipient not at home", "recipient unavailable", "addressee absent": return true
        default:
            return ["nie zastano", "nie zastal", "niezastano", "nieobecnosc odbiorcy",
                    "nieobecnosc adresata", "adresat nieobecny", "odbiorca nieobecny",
                    "nieudana proba doreczenia", "nieudana proba dostarczenia",
                    "delivery attempt failed", "unsuccessful delivery attempt",
                    "recipient was absent", "recipient not at home"].contains { text.contains($0) }
        }
    }
}
