import Foundation
import ParcelKit

/// Krótkotrwały podgląd do potwierdzenia po OCR. Zdjęcie może zawierać wiele
/// wiadomości. Do zapisu wraca tylko jedna, ponownie sprawdzana przez AppStore.
public struct PocztexSMSPreview: Sendable {
    public let message: String
    public let code: String
    public let address: String

    public init?(recognizedText: String, for number: String, now: Date) {
        guard recognizedText.utf8.count <= 8192 else { return nil }
        let words = recognizedText.replacingOccurrences(of: ":", with: ": ")
            .split(whereSeparator: \.isWhitespace).map(String.init)
        let folded = words.map(StatusNormalizer.fold)
        let starts = words.indices.filter { folded[$0] == "przesylka" }
        let normalized = Parcel.normalizeNumber(number)
        let matches = starts.filter { $0 + 1 < words.count && words[$0 + 1].uppercased() == normalized }
        guard matches.count == 1, let start = matches.first else { return nil }
        let end = starts.first(where: { $0 > start }) ?? words.count
        let section = folded[start..<end]
        // Nie przeskakuj do kolejnego SMS-a po PIN, gdy pierwsza wiadomość jest ucięta.
        guard section.count(where: { $0 == "czeka" }) == 1,
              section.count(where: { $0 == "kod" }) == 1,
              let label = section.firstIndex(of: "kod"), label + 2 < end else { return nil }
        let text = words[start...(label + 2)].joined(separator: " ")
        guard let parsed = PocztexPickupMessage.parse(text, for: number, now: now) else { return nil }
        message = text
        code = parsed.code
        address = [parsed.point.name, parsed.point.addressLine].compactMap { $0 }.joined(separator: ", ")
    }
}

/// Dane z jednej wiadomości wklejonej przez odbiorcę. Nie zapisujemy treści SMS-a.
struct PocztexPickupMessage: Codable, Hashable, Sendable {
    let code: String
    let point: PickupPoint
    let expiresAt: Date

    static func parse(_ message: String, for number: String, now: Date) -> Self? {
        guard message.utf8.count <= 4096 else { return nil }
        let words = message.split(whereSeparator: \.isWhitespace).map(String.init)
        let folded = words.map(StatusNormalizer.fold)
        // „Przesylka PX… czeka w … do RRRR-MM-DD Kod Odbioru: 012345”.
        // Nie łącz numeru z pierwszej wiadomości z kodem z kolejnej.
        let end = words.count
        guard end >= 10, folded.first == "przesylka",
              !folded.dropFirst().contains("przesylka"),
              words[1].uppercased() == Parcel.normalizeNumber(number),
              folded[2] == "czeka", folded[3] == "w", folded[end - 5] == "do",
              folded[end - 3] == "kod", ["odbioru:", "odbioru"].contains(folded[end - 2]) else { return nil }
        let code = words[end - 1].trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard code.utf8.count == 6, code.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        let date = words[end - 4].trimmingCharacters(in: CharacterSet(charactersIn: ".,"))
        let parts = date.split(separator: "-", omittingEmptySubsequences: false)
        let calendar = TolerantDate.warsawCalendar
        guard parts.map(\.count) == [4, 2, 2], let year = Int(parts[0]), let month = Int(parts[1]),
              let day = Int(parts[2]) else { return nil }
        let components = DateComponents(year: year, month: month, day: day)
        guard components.isValidDate(in: calendar), let start = calendar.date(from: components),
              let expiry = calendar.date(byAdding: .day, value: 1, to: start), now < expiry else { return nil }

        let address = words[4..<(end - 5)]
        let line = address.joined(separator: " ")
        guard line.count <= 180, line.contains(where: \.isLetter),
              !line.contains(":"), !line.contains("@"), !folded[4..<(end - 5)].contains("kod") else { return nil }
        let point: PickupPoint
        if let street = address.firstIndex(where: { ["ul.", "ul", "al.", "al"].contains($0.lowercased()) }) {
            point = PickupPoint(name: address[..<street].joined(separator: " ").nilIfBlank,
                                street: address[street...].joined(separator: " "))
        } else {
            point = PickupPoint(street: line)
        }
        return Self(code: code, point: point, expiresAt: expiry)
    }
}

extension Parcel {
    /// Pocztex podaje ostatni dzień odbioru w Polsce bez godziny zamknięcia punktu.
    var pickupDay: Date? {
        guard pickupDeadlineIsDay == true, let deadline = pickupDeadline else { return nil }
        return TolerantDate.warsawCalendar.date(byAdding: .day, value: -1, to: deadline)
    }

    func pickupDayLabel(now: Date) -> String? {
        guard let day = pickupDay else { return nil }
        let date = DayFormatter(calendar: TolerantDate.warsawCalendar).shortDate(day, now: now)
        return L("Odbierz do \(date)")
    }
}

extension TrackedParcel {
    var canImportPocztexSMS: Bool {
        parcel.carrier == .pocztex && isWaitingForPickup && importedPocztexPickup == nil
            && (parcel.pickupCode?.nilIfBlank == nil || parcel.pickupPoint?.street?.nilIfBlank == nil)
    }

    var pocztexDisplayParcel: Parcel {
        var result = parcel
        // W starszych zapisach identyfikator punktu trafiał do nazwy i nawigacji.
        if let name = result.pickupPoint?.name?.nilIfBlank, name.allSatisfy(\.isNumber) {
            result.pickupPoint?.name = nil
            if result.pickupPoint?.isEmpty == true { result.pickupPoint = nil }
        }
        guard isWaitingForPickup else {
            result.pickupCode = nil
            result.pickupBarcode = nil
            return result
        }
        // Nigdy nie dokładaj do PIN-u z SMS-a kodu kreskowego z poprzedniego odczytu.
        if result.pickupBarcode != result.pickupCode.map({ "PP" + $0 }) { result.pickupBarcode = nil }
        guard let sms = importedPocztexPickup else { return result }
        result.pickupCode = result.pickupCode?.nilIfBlank ?? sms.code
        var point = result.pickupPoint ?? PickupPoint()
        point.name = point.name?.nilIfBlank ?? sms.point.name
        if point.street?.nilIfBlank == nil {
            point.street = sms.point.street
            // SMS zawiera już miejscowość w jednej linii z ulicą.
            point.city = nil
            point.postalCode = nil
        }
        result.pickupPoint = point
        return result
    }
}
