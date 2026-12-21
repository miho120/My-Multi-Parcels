import Foundation
import ParcelKit

public enum CourierChannel: String, Sendable {
    case phone = "tel"
    case sms = "sms"
}

extension TrackedParcel {
    /// Otwórz dialer lub pustą wiadomość tylko do numeru widocznego w chwili wyboru akcji.
    public func courierURL(via channel: CourierChannel, expectedNumber: String, at now: Date) -> URL? {
        guard let current = courierDialNumber(at: now), current == expectedNumber else { return nil }
        return URL(string: "\(channel.rawValue):\(current)")
    }

    public func courierDialNumber(at now: Date) -> String? {
        guard parcel.status == .outForDelivery || parcel.isMissedDeliveryAttempt else { return nil }
        return courierDetailNumber(at: now)
    }

    /// Jeden zestaw zabezpieczeń dla wiersza w szczegółach, przycisku i powiadomień.
    /// Kontakt z poprzedniego dnia może już należeć do innej trasy.
    public func courierDetailNumber(at now: Date) -> String? {
        guard !isFinished, !isPickupPending, parcel.allowsCourierDetails,
              let raw = parcel.courierPhone?.nilIfBlank else { return nil }
        let local = TolerantDate.warsawCalendar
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
