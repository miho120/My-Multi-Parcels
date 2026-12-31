import Foundation
import ParcelKit

/// Skąd pochodzi paczka dodana z udostępnienia. Numer nadawcy widać na liście paczek,
/// ale nie trafia on do zakładki „Konta” — to nie jest numer użytkownika.
public struct SharedOrigin: Codable, Hashable, Sendable {
    /// 9-cyfrowy numer osoby, która udostępniła paczkę (o ile go dołączyła).
    public var phone: String?
    public var sharedAt: Date

    public init(phone: String?, sharedAt: Date) {
        self.phone = phone?.nilIfBlank
        self.sharedAt = sharedAt
    }

    /// Etykieta na liście paczek: numer telefonu albo — gdy go nie ma — „Udostępniona”.
    public var label: String {
        phone.map(PhoneNumber.formatted) ?? L("Udostępniona")
    }
}

/// Paczka przekazywana między telefonami: stan z chwili udostępnienia. Odbiorca śledzi ją dalej po numerze,
/// jeśli przewoźnik na to pozwala; kod odbioru zna tylko z tego zapisu.
public struct SharedParcel: Equatable, Sendable {
    public var carrier: Carrier
    public var number: String
    public var name: String?
    public var status: ParcelStatus
    public var statusText: String?
    public var sender: String?
    public var pickupCode: String?
    public var qrCode: String?
    public var pickupDeadline: Date?
    public var pickupDeadlineIsDay: Bool?
    public var pickupPoint: PickupPoint?
    /// Numer telefonu osoby udostępniającej.
    public var phone: String?
    public var sharedAt: Date

    public init(carrier: Carrier, number: String, name: String? = nil, status: ParcelStatus = .unknown,
                statusText: String? = nil, sender: String? = nil, pickupCode: String? = nil, qrCode: String? = nil,
                pickupDeadline: Date? = nil, pickupDeadlineIsDay: Bool? = nil, pickupPoint: PickupPoint? = nil,
                phone: String? = nil, sharedAt: Date) {
        self.carrier = carrier
        self.number = number
        self.name = name
        self.status = status
        self.statusText = statusText
        self.sender = sender
        self.pickupCode = pickupCode
        self.qrCode = qrCode
        self.pickupDeadline = pickupDeadline
        self.pickupDeadlineIsDay = pickupDeadlineIsDay
        self.pickupPoint = pickupPoint
        self.phone = phone
        self.sharedAt = sharedAt
    }

    public var id: String { Parcel.makeID(carrier: carrier, number: number) }

    /// Zapis paczki dla listy odbiorcy.
    public func makeParcel() -> Parcel {
        var parcel = Parcel(carrier: carrier, trackingNumber: number, status: status)
        parcel.statusText = statusText
        parcel.sender = sender
        parcel.pickupCode = pickupCode
        parcel.qrCode = qrCode
        parcel.pickupDeadline = pickupDeadline
        parcel.pickupDeadlineIsDay = pickupDeadlineIsDay
        parcel.pickupPoint = pickupPoint
        parcel.statusChangedAt = sharedAt
        if carrier == .ups { UPSNumberTracker.normalizeStoredParcel(&parcel) }
        return parcel
    }
}

/// Co dołączyć do udostępnianej paczki.
public struct ParcelShareOptions: Equatable, Sendable {
    /// Kod odbioru i kod QR — każdy, kto je ma, może odebrać paczkę.
    public var includesPickupCode: Bool
    /// Numer telefonu, do którego paczka jest przypisana u nadawcy.
    public var includesPhone: Bool

    public init(includesPickupCode: Bool = true, includesPhone: Bool = true) {
        self.includesPickupCode = includesPickupCode
        self.includesPhone = includesPhone
    }
}

public enum ParcelShareError: Error, Equatable, Sendable {
    case notAShare
    case tooLarge
    case damaged
    case newerVersion

    public var message: String {
        switch self {
        case .notAShare: return L("To nie jest paczka udostępniona z Multi Parcels.")
        case .tooLarge: return L("Udostępniona paczka jest za duża, żeby ją wczytać.")
        case .damaged: return L("Nie udało się odczytać udostępnionej paczki — poproś o ponowne wysłanie.")
        case .newerVersion: return L("Tę paczkę udostępniono z nowszej wersji aplikacji. Zaktualizuj Multi Parcels i spróbuj ponownie.")
        }
    }
}

/// Zapis i odczyt udostępnianej paczki: plik `.mmparcel`, odnośnik `mymultiparcels://share?d=…` i zwykły tekst.
///
/// Dane przychodzą od innej osoby, więc odczyt niczemu nie ufa: limit rozmiaru, znane pola, przycięte teksty,
/// sprawdzone zakresy. Nic z tego nie jest wykonywane ani używane do logowania — to tylko opis paczki.
public enum ParcelShareCodec {
    public static let scheme = "mymultiparcels"
    public static let host = "share"
    public static let fileExtension = "mmparcel"
    /// Identyfikator typu pliku zadeklarowany w Info.plist aplikacji.
    public static let contentType = "app.mymultiparcels.shared-parcel"
    public static let version = 1
    /// Limit rozmiaru zapisu (plik i zdekodowany odnośnik).
    public static let maxBytes = 8 * 1024

    struct Envelope: Codable {
        var app: String
        var v: Int
        var c: String
        var n: String
        var t: String?
        var s: String?
        var st: String?
        var fr: String?
        var pc: String?
        var qr: String?
        var pd: Double?
        var day: Bool?
        var pp: Point?
        var ph: String?
        var at: Double

        struct Point: Codable {
            var n: String?
            var s: String?
            var z: String?
            var c: String?
            var h: String?
            var la: Double?
            var lo: Double?
        }
    }

    static let appMarker = "mmp"

    // MARK: Zapis

    public static func encode(_ shared: SharedParcel) throws -> Data {
        var point: Envelope.Point?
        if let source = shared.pickupPoint, !source.isEmpty {
            let location = source.location.flatMap { $0.isValid ? $0 : nil }
            point = Envelope.Point(n: source.name?.nilIfBlank, s: source.street?.nilIfBlank, z: source.postalCode?.nilIfBlank,
                                   c: source.city?.nilIfBlank, h: source.hint?.nilIfBlank,
                                   la: location.map { rounded($0.latitude) }, lo: location.map { rounded($0.longitude) })
        }
        let envelope = Envelope(
            app: appMarker, v: version, c: shared.carrier.rawValue, n: shared.number, t: shared.name?.nilIfBlank,
            s: shared.status.rawValue, st: shared.statusText?.nilIfBlank, fr: shared.sender?.nilIfBlank,
            pc: shared.pickupCode?.nilIfBlank, qr: shared.qrCode?.nilIfBlank,
            pd: shared.pickupDeadline.map { $0.timeIntervalSince1970.rounded() }, day: shared.pickupDeadlineIsDay, pp: point,
            ph: shared.phone?.nilIfBlank, at: shared.sharedAt.timeIntervalSince1970.rounded())
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(envelope)
    }

    /// Odnośnik otwierający paczkę w aplikacji na drugim telefonie (także jako treść kodu QR).
    public static func link(for shared: SharedParcel) -> URL? {
        guard let data = try? encode(shared) else { return nil }
        return URL(string: "\(scheme)://\(host)?d=\(base64URL(data))")
    }

    /// Nazwa pliku do wysłania, np. `Paczka-InPost-482913.mmparcel`.
    public static func fileName(for shared: SharedParcel) -> String {
        let tail = String(shared.number.suffix(6))
        let carrier = shared.carrier.displayName.filter { $0.isLetter || $0.isNumber }
        return "\(L("Paczka"))-\(carrier)-\(tail).\(fileExtension)"
    }

    /// Wiadomość czytelna bez aplikacji: co to za paczka, gdzie czeka i jak ją odebrać. Odnośnik na końcu
    /// otwiera ją w Multi Parcels, jeśli odbiorca ma aplikację.
    public static func text(for shared: SharedParcel, now: Date, calendar: Calendar = .current) -> String {
        let formatter = DayFormatter(calendar: calendar)
        var lines: [String] = []
        let status = LT(shared.statusText?.nilIfBlank ?? StatusNormalizer.sourceLabel(for: shared.status))
        if let name = shared.name?.nilIfBlank {
            lines.append("\(shared.carrier.displayName) · \(name): \(status)")
        } else {
            lines.append("\(shared.carrier.displayName): \(status)")
        }
        if let point = shared.pickupPoint, !point.isEmpty {
            let place = [point.name?.nilIfBlank, point.addressLine].compactMap { $0 }.joined(separator: ", ")
            lines.append(L("Punkt odbioru: \(place)"))
        }
        if let code = shared.pickupCode?.nilIfBlank {
            lines.append(L("Kod odbioru: \(code)"))
        }
        if let day = shared.makeParcel().pickupDayLabel(now: now) {
            lines.append(day)
        } else if let deadline = shared.pickupDeadline {
            lines.append(L("Odbierz do: \(Lf("date.day.time", formatter.shortDate(deadline, now: now), formatter.time(deadline)))"))
        }
        lines.append(L("Numer przesyłki: \(shared.number)"))
        if let link = link(for: shared) {
            lines.append(L("Otwórz w Multi Parcels: \(link.absoluteString)"))
        }
        return lines.joined(separator: "\n")
    }

    // MARK: Odczyt

    /// Czy adres wygląda na udostępnioną paczkę (odnośnik aplikacji albo plik `.mmparcel`).
    public static func canOpen(_ url: URL) -> Bool {
        if url.isFileURL { return url.pathExtension.lowercased() == fileExtension }
        return url.scheme?.lowercased() == scheme && url.host?.lowercased() == host
    }

    /// Odnośnik do udostępnionej paczki znaleziony w dowolnym tekście (np. w wklejonej wiadomości).
    public static func link(in text: String) -> URL? {
        let prefix = "\(scheme)://\(host)?d="
        guard text.utf8.count <= maxBytes * 4, let range = text.range(of: prefix, options: .caseInsensitive) else { return nil }
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
        let payload = text[range.upperBound...].prefix { allowed.contains($0) }
        guard !payload.isEmpty else { return nil }
        return URL(string: prefix + payload)
    }

    /// Odczyt z odnośnika `mymultiparcels://share?d=…`.
    public static func decode(link url: URL, now: Date) throws -> SharedParcel {
        guard !url.isFileURL, url.scheme?.lowercased() == scheme, url.host?.lowercased() == host,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let payload = components.queryItems?.first(where: { $0.name == "d" })?.value else {
            throw ParcelShareError.notAShare
        }
        guard payload.utf8.count <= maxBytes * 2 else { throw ParcelShareError.tooLarge }
        guard let data = data(base64URL: payload) else { throw ParcelShareError.damaged }
        return try decode(data, now: now)
    }

    /// Odczyt z zawartości pliku `.mmparcel`.
    public static func decode(_ data: Data, now: Date) throws -> SharedParcel {
        guard data.count <= maxBytes else { throw ParcelShareError.tooLarge }
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: data) else {
            throw ParcelShareError.damaged
        }
        guard envelope.app == appMarker else { throw ParcelShareError.notAShare }
        guard envelope.v >= 1 else { throw ParcelShareError.damaged }
        guard envelope.v <= version else { throw ParcelShareError.newerVersion }
        guard let carrier = Carrier(rawValue: envelope.c) else { throw ParcelShareError.damaged }
        let number = String(CarrierDetector.clean(envelope.n).filter { $0.isASCII && ($0.isLetter || $0.isNumber) })
        guard (6...40).contains(number.count) else { throw ParcelShareError.damaged }

        var point: PickupPoint?
        if let source = envelope.pp {
            var location: GeoPoint?
            if let latitude = source.la, let longitude = source.lo, latitude.isFinite, longitude.isFinite {
                let candidate = GeoPoint(latitude: latitude, longitude: longitude)
                location = candidate.isValid ? candidate : nil
            }
            let candidate = PickupPoint(name: plain(source.n, limit: 80), street: plain(source.s, limit: 120),
                                        postalCode: plain(source.z, limit: 16), city: plain(source.c, limit: 80),
                                        hint: plain(source.h, limit: 200), location: location)
            point = candidate.isEmpty ? nil : candidate
        }
        var phone: String?
        if let raw = envelope.ph {
            let digits = PhoneNumber.normalize(raw)
            phone = digits.count == 9 ? digits : nil
        }
        // Daty spoza rozsądnego zakresu traktujemy jak brak — zegar drugiego telefonu nie jest nasz.
        let sharedAt = date(envelope.at, now: now).map { min($0, now) } ?? now
        return SharedParcel(
            carrier: carrier, number: number, name: plain(envelope.t, limit: 80),
            status: envelope.s.flatMap(ParcelStatus.init(rawValue:)) ?? .unknown,
            statusText: plain(envelope.st, limit: 120), sender: plain(envelope.fr, limit: 80),
            pickupCode: token(envelope.pc, limit: 32), qrCode: token(envelope.qr, limit: 512),
            pickupDeadline: envelope.pd.flatMap { date($0, now: now) },
            pickupDeadlineIsDay: carrier == .pocztex && envelope.day == true ? true : nil,
            pickupPoint: point, phone: phone, sharedAt: sharedAt)
    }

    // MARK: Pomocnicze

    /// Tekst do pokazania: jedna linia, bez znaków sterujących, przycięty.
    static func plain(_ value: String?, limit: Int) -> String? {
        guard let value else { return nil }
        let cleaned = String(value.unicodeScalars.filter { scalar in
            !(scalar.properties.generalCategory == .control || scalar.properties.generalCategory == .format
              || scalar.properties.generalCategory == .lineSeparator || scalar.properties.generalCategory == .paragraphSeparator)
        }.map(Character.init))
        return String(cleaned.trimmingCharacters(in: .whitespaces).prefix(limit)).nilIfBlank
    }

    /// Kod (odbioru, QR): znaki drukowalne ASCII, przycięty.
    static func token(_ value: String?, limit: Int) -> String? {
        guard let value else { return nil }
        let cleaned = String(value.unicodeScalars.filter { $0.value >= 32 && $0.value < 127 }.map(Character.init))
        return String(cleaned.trimmingCharacters(in: .whitespaces).prefix(limit)).nilIfBlank
    }

    /// Data z sekund od 1970 r., o ile mieści się w pięciu latach wokół bieżącej chwili.
    static func date(_ seconds: Double, now: Date) -> Date? {
        guard seconds.isFinite else { return nil }
        let date = Date(timeIntervalSince1970: seconds)
        let span: TimeInterval = 5 * 365 * 86_400
        guard abs(date.timeIntervalSince(now)) <= span else { return nil }
        return date
    }

    static func rounded(_ coordinate: Double) -> Double {
        (coordinate * 100_000).rounded() / 100_000
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func data(base64URL text: String) -> Data? {
        var value = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while value.count % 4 != 0 {
            value.append("=")
        }
        return Data(base64Encoded: value)
    }
}
