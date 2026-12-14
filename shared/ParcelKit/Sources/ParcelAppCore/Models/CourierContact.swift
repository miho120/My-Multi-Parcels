import Foundation
import ParcelKit

extension TrackedParcel {
    /// A contact belongs to today's delivery round. Never infer a number from tracking text or an address.
    public func courierDialNumber(at now: Date) -> String? {
        guard !isFinished, !isPickupPending, parcel.isHomeDelivery,
              parcel.status == .outForDelivery || parcel.isMissedDeliveryAttempt,
              let raw = parcel.courierPhone?.nilIfBlank else { return nil }
        var local = Calendar(identifier: .gregorian)
        if let warsaw = TimeZone(identifier: "Europe/Warsaw") { local.timeZone = warsaw }
        guard local.isDate(lastSeenAt, inSameDayAs: now) else { return nil }
        if let changed = parcel.statusChangedAt, !local.isDate(changed, inSameDayAs: now) { return nil }
        // PhoneNumber.normalize alone would accept dial strings containing USSD, pauses or extensions.
        let compact = raw.filter { !" ()-.\u{00a0}\u{202f}".contains($0) }
        let digits = PhoneNumber.normalize(compact)
        guard digits.count == 9, let first = digits.first, ("2"..."9").contains(first),
              !digits.hasPrefix("70"), Set(digits).count > 1,
              [digits, "48" + digits, "+48" + digits, "0048" + digits].contains(compact),
              digits != parcel.recipientPhone.map(PhoneNumber.normalize)
        else { return nil }
        return "+48" + digits
    }
}
