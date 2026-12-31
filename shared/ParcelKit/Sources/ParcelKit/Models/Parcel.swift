import Foundation

/// Znormalizowany status paczki — wspólny dla wszystkich przewoźników.
public enum ParcelStatus: String, Codable, CaseIterable, Sendable, Hashable {
    case created
    case inTransit
    case outForDelivery
    case readyForPickup
    case delivered
    case returned
    case cancelled
    case exception
    case unknown

    /// Stan końcowy: paczka nie będzie już zmieniać statusu.
    public var isTerminal: Bool {
        switch self {
        case .delivered, .returned, .cancelled: return true
        default: return false
        }
    }

    /// Paczka wymaga uwagi (problem z doręczeniem, zwrot, anulowanie).
    public var isProblem: Bool {
        switch self {
        case .exception, .returned, .cancelled: return true
        default: return false
        }
    }

    /// Etap na 4-stopniowym pasku postępu (0 = utworzona … 3 = doręczona).
    public var stage: Int {
        switch self {
        case .created, .unknown: return 0
        case .inTransit, .exception, .returned, .cancelled: return 1
        case .outForDelivery, .readyForPickup: return 2
        case .delivered: return 3
        }
    }

    /// Jak daleko zaszła paczka — do wyboru „dalszego” z dwóch statusów.
    public var progressRank: Int {
        switch self {
        case .unknown: return -1
        case .created: return 0
        case .inTransit: return 1
        case .outForDelivery: return 2
        case .readyForPickup: return 3
        case .delivered: return 4
        case .exception, .returned, .cancelled: return 5
        }
    }
}

/// Kierunek paczki z punktu widzenia użytkownika: jedzie do niego albo została przez niego nadana.
public enum ParcelDirection: String, Codable, CaseIterable, Sendable, Hashable {
    case incoming
    case outgoing

    public var title: String {
        switch self {
        case .incoming: return L("Odbierane")
        case .outgoing: return L("Wysłane")
        }
    }

    public var symbol: String {
        switch self {
        case .incoming: return "arrow.down.left"
        case .outgoing: return "arrow.up.right"
        }
    }
}

public struct GeoPoint: Codable, Hashable, Sendable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    /// Współrzędne mają sens (nie 0,0 i w zakresie).
    public var isValid: Bool {
        abs(latitude) <= 90 && abs(longitude) <= 180 && !(latitude == 0 && longitude == 0)
    }
}

public enum DeliveryMethod: String, Codable, Sendable, Hashable {
    case locker
    case pickupPoint
    case door
}

/// Punkt odbioru: paczkomat, automat albo punkt partnerski.
public struct PickupPoint: Codable, Hashable, Sendable {
    public var name: String?
    public var street: String?
    public var postalCode: String?
    public var city: String?
    public var hint: String?
    public var location: GeoPoint?

    public init(name: String? = nil, street: String? = nil, postalCode: String? = nil, city: String? = nil,
                hint: String? = nil, location: GeoPoint? = nil) {
        self.name = name
        self.street = street
        self.postalCode = postalCode
        self.city = city
        self.hint = hint
        self.location = location
    }

    /// Adres w jednej linii, np. „Polna 5, 00-001 Warszawa”.
    public var addressLine: String? {
        let cityPart = [postalCode, city].compactMap { $0?.nilIfBlank }.joined(separator: " ")
        let parts = [street?.nilIfBlank, cityPart.nilIfBlank].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    public var isEmpty: Bool {
        name?.nilIfBlank == nil && addressLine == nil && location == nil
    }
}

/// Pojedyncze zdarzenie z historii przesyłki.
public struct TrackingEvent: Codable, Hashable, Sendable {
    public var date: Date?
    /// Surowy kod zdarzenia u przewoźnika.
    public var code: String?
    public var title: String
    public var detail: String?
    public var place: String?
    public var status: ParcelStatus?

    public init(date: Date? = nil, code: String? = nil, title: String, detail: String? = nil,
                place: String? = nil, status: ParcelStatus? = nil) {
        self.date = date
        self.code = code
        self.title = title
        self.detail = detail
        self.place = place
        self.status = status
    }
}

/// Z listy InPost zachowujemy tylko liczebność i skrót zbioru. Każda paczka
/// ma własny numer, więc usunięcie jednej nie pozostawia jej numeru na innych.
public struct MultiCompartment: Codable, Hashable, Sendable {
    private let digest: String
    public let count: Int

    public init?(shipmentNumber: String, shipmentNumbers: [String]) {
        let current = Parcel.normalizeNumber(shipmentNumber)
        guard !current.isEmpty, !shipmentNumbers.isEmpty else { return nil }
        var members = Set(shipmentNumbers.map(Parcel.normalizeNumber).filter { !$0.isEmpty })
        members.insert(current)
        guard members.count > 1 else { return nil }
        count = members.count
        digest = Hex.encode(SHA256.hash(members.sorted().joined(separator: "|").utf8))
    }
}

/// Paczka w postaci wspólnej dla wszystkich przewoźników.
public struct Parcel: Codable, Hashable, Sendable, Identifiable {
    /// Klucz: `przewoźnik:znormalizowany_numer`.
    public var id: String
    public var carrier: Carrier
    /// Numer w postaci do wyświetlenia.
    public var trackingNumber: String
    public var status: ParcelStatus
    public var rawStatus: String?
    /// Opis statusu od przewoźnika (jeśli jest) — po polsku.
    public var statusText: String?
    public var sender: String?
    /// Odbiorca podany w przesyłce, jeśli przewoźnik lub sklep udostępnia jego nazwę.
    public var recipient: String?
    public var recipientPhone: String?
    /// `true` dla paczki nadanej przez użytkownika. Brak pola oznacza paczkę do użytkownika,
    /// więc zapisy sprzed tej wersji czytają się bez zmian.
    public var outgoing: Bool?
    /// Tytuł nadany u przewoźnika (np. DHL `customTitle`).
    public var carrierTitle: String?
    public var deliveryMethod: DeliveryMethod?
    public var pickupPoint: PickupPoint?
    public var pickupCode: String?
    /// Wartość Code 128 przekazana przez przewoźnika, oddzielna od PIN-u i QR.
    public var pickupBarcode: String?
    public var qrCode: String?
    /// Przewoźnik pozwala otworzyć skrytkę z tą paczką poleceniem z konta (bez kodu na ekranie automatu).
    /// Brak pola oznacza „nie wiadomo”, więc zapisy sprzed tej wersji czytają się bez zmian.
    public var canOpenRemotely: Bool?
    public var multiCompartment: MultiCompartment?
    public var courierName: String?
    public var courierPhone: String?
    public var sizeLabel: String?
    public var codAmount: String?
    public var shippedAt: Date?
    /// Odbiór od nadawcy potwierdzony poza historią skanów, np. FedEx ACTUAL_PICKUP.
    public var collectedFromSenderAt: Date?
    public var statusChangedAt: Date?
    public var etaFrom: Date?
    public var etaTo: Date?
    /// Brak informacji o krajach nadania i doręczenia nie oznacza przesyłki krajowej.
    public var isInternational: Bool?
    public var storedAt: Date?
    public var pickupDeadline: Date?
    /// Dla terminu bez godziny pickupDeadline to początek kolejnego dnia w Polsce.
    public var pickupDeadlineIsDay: Bool?
    public var deliveredAt: Date?
    /// Miejsce nadania i przeznaczenia (nazwy miejscowości), jeśli znane.
    public var originPlace: String?
    public var destinationPlace: String?
    /// Kod pocztowy punktu nadania do ustalenia godziny odbioru przez kuriera.
    public var originPostalCode: String?
    /// Historia, najnowsze zdarzenie pierwsze.
    public var events: [TrackingEvent]
    public var archivedByCarrier: Bool
    public var manageURL: URL?
    /// Lokalny skrót wpisu z listy przewoźnika po pobraniu szczegółów zakończonej paczki.
    public var terminalListDigest: String?

    public init(carrier: Carrier, trackingNumber: String, status: ParcelStatus = .unknown) {
        self.id = Parcel.makeID(carrier: carrier, number: trackingNumber)
        self.carrier = carrier
        self.trackingNumber = trackingNumber
        self.status = status
        self.events = []
        self.archivedByCarrier = false
    }

    public static func makeID(carrier: Carrier, number: String) -> String {
        "\(carrier.rawValue):\(normalizeNumber(number))"
    }

    /// Wielkie litery, tylko znaki alfanumeryczne — do porównywania numerów.
    public static func normalizeNumber(_ number: String) -> String {
        String(number.uppercased().unicodeScalars.filter { scalar in
            (scalar.value >= 48 && scalar.value <= 57) || (scalar.value >= 65 && scalar.value <= 90)
        }.map(Character.init))
    }

    public var isOutgoing: Bool { outgoing == true }

    public var direction: ParcelDirection {
        get { isOutgoing ? .outgoing : .incoming }
        set { outgoing = newValue == .outgoing ? true : nil }
    }

    /// Druga strona przesyłki: odbiorca paczki nadanej, nadawca paczki odbieranej.
    public var counterparty: String? {
        isOutgoing ? recipient?.nilIfBlank : sender?.nilIfBlank
    }

    /// Przedrostek identyfikatora zamówienia, które nie ma jeszcze numeru przesyłki.
    public static let orderPrefix = "allegro:order-"

    /// Zamówienie z serwisu zakupowego przed nadaniem: „numerem” jest identyfikator zamówienia.
    public var isOrderPlaceholder: Bool {
        id.hasPrefix(Parcel.orderPrefix)
    }

    /// Data najnowszego zdarzenia (albo `statusChangedAt`).
    public var lastEventDate: Date? {
        events.compactMap(\.date).max() ?? statusChangedAt
    }

    /// Najwcześniejsza znana data ruchu przesyłki.
    public var firstEventDate: Date? {
        shippedAt ?? events.compactMap(\.date).min()
    }

    /// Porządkuje historię (najnowsze pierwsze) i uzupełnia daty pochodne.
    public mutating func finalize() {
        events.sort { lhs, rhs in
            switch (lhs.date, rhs.date) {
            case let (l?, r?): return l > r
            case (_?, nil): return true
            default: return false
            }
        }
        if statusChangedAt == nil {
            statusChangedAt = events.compactMap(\.date).max()
        }
        if shippedAt == nil {
            // Pierwsze zdarzenie, które nie jest tylko „utworzona”.
            shippedAt = events.last(where: { $0.date != nil && ($0.status ?? .inTransit) != .created })?.date
        }
        if status == .delivered, deliveredAt == nil {
            deliveredAt = events.first(where: { $0.status == .delivered })?.date ?? statusChangedAt
        }
        if let point = pickupPoint, point.isEmpty {
            pickupPoint = nil
        }
        pickupCode = pickupCode?.nilIfBlank
        qrCode = qrCode?.nilIfBlank
        sender = sender?.nilIfBlank
        recipient = recipient?.nilIfBlank
    }
}

extension String {
    /// `nil`, gdy napis jest pusty albo składa się z samych białych znaków.
    public var nilIfBlank: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
