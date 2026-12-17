import Foundation

extension JSONValue {
    /// Odczytujemy wyłącznie jawne pola kuriera. Numer z obcym prefiksem nie jest
    /// krajowym kontaktem nawet wtedy, gdy sama część lokalna ma dziewięć cyfr.
    func courierPhone(_ paths: String...) -> String? {
        for path in paths {
            let phone = at(path)
            if let value = phone["value"].text {
                if let prefix = phone["prefix"].text, !["48", "+48", "0048"].contains(prefix) { return nil }
                return value
            }
            if let text = phone.text { return text }
        }
        return nil
    }
}

extension Parcel {
    /// Przewoźnik może przypisać kuriera przed wydaniem przesyłki do doręczenia.
    /// Samo przypisanie kontaktu nie uprawnia do proponowania połączenia.
    public var allowsCourierDetails: Bool {
        isHomeDelivery && (status == .inTransit || status == .outForDelivery || isMissedDeliveryAttempt)
    }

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
             "TT_LK", "DELIVERYTOPOINT", "DELIVERYTOLOCKER", "REDIRECTEDTOPOINT", "REDIRECT_TO_BOX",
             "PERMANENTLY_REDIRECTED_TO_BOX_MACHINE", "PERMANENTLY_REDIRECTED_TO_CUSTOMER_SERVICE_POINT": return false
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
