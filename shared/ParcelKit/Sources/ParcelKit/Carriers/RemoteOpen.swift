import Foundation

/// Odczyt pozycji urządzenia: gdzie jest telefon, z jaką dokładnością i kiedy to zmierzono.
///
/// Zawsze prawdziwy odczyt z urządzenia. Aplikacja nigdy nie podstawia współrzędnych automatu w miejsce
/// własnej pozycji — zdalne otwarcie ma sens tylko wtedy, gdy ktoś naprawdę stoi przy skrytce.
public struct DeviceFix: Sendable, Equatable {
    public var location: GeoPoint
    /// Promień niepewności w metrach (im mniej, tym lepiej).
    public var accuracy: Double
    public var date: Date

    public init(location: GeoPoint, accuracy: Double, date: Date) {
        self.location = location
        self.accuracy = accuracy
        self.date = date
    }
}

/// Położenie skrytki w automacie — to, co przewoźnik zwraca po przyjęciu polecenia otwarcia.
public struct Compartment: Sendable, Equatable {
    /// Oznaczenie skrytki u przewoźnika (InPost).
    public var name: String?
    public var side: String?
    public var column: String?
    public var row: String?
    /// `true`, gdy `row` to numer skrytki liczony od góry kolumny (DHL), a nie oznaczenie rzędu.
    public var rowCountsFromTop: Bool

    public init(name: String? = nil, side: String? = nil, column: String? = nil, row: String? = nil,
                rowCountsFromTop: Bool = false) {
        self.name = name?.nilIfBlank
        self.side = side?.nilIfBlank
        self.column = column?.nilIfBlank
        self.row = row?.nilIfBlank
        self.rowCountsFromTop = rowCountsFromTop
    }

    public var isEmpty: Bool {
        name == nil && side == nil && column == nil && row == nil
    }

    /// Wskazówka, gdzie szukać skrytki, np. „kolumna 3 · 2. skrytka od góry”.
    public var positionText: String? {
        var parts: [String] = []
        if let side {
            parts.append(L("strona \(side)"))
        }
        if let column {
            parts.append(L("kolumna \(column)"))
        }
        if let row {
            parts.append(rowCountsFromTop ? L("\(row). skrytka od góry") : L("rząd \(row)"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// Stan drzwiczek skrytki według przewoźnika.
public enum DoorState: String, Sendable, Equatable {
    /// Polecenie przyjęte, automat jeszcze nie otworzył skrytki.
    case pending
    case open
    case closed
    /// Automat nie otworzył skrytki.
    case failed
    /// Automat nie zareagował w swoim oknie czasowym.
    case timedOut
    /// Przewoźnik nie potrafi teraz podać stanu.
    case unknown
}

/// Trwające zdalne otwarcie jednej skrytki.
public struct RemoteOpening: Sendable, Equatable {
    public var carrier: Carrier
    public var shipmentNumber: String
    /// Identyfikator sesji odbioru u przewoźnika (InPost). DHL sesji nie prowadzi.
    public var sessionID: String?
    public var compartment: Compartment?
    /// Stan drzwiczek znany z odpowiedzi na polecenie (DHL odpowiada dopiero po otwarciu).
    public var door: DoorState
    /// Do kiedy czekać, aż automat otworzy skrytkę.
    public var openDeadline: Date?
    /// Do kiedy trzeba wyjąć paczkę i zamknąć skrytkę.
    public var closeDeadline: Date?
    /// Paczki leżące w tej skrytce (InPost potrafi włożyć kilka do jednej). Tylko informacja — nigdzie nie są wysyłane.
    public var shipmentNumbers: [String]
    /// Odpowiedź o jednej paczce może w ogóle nie zawierać informacji o pozostałych.
    public var hasCompartmentList: Bool = false
    /// Czy przewoźnik pozwala otworzyć tę samą skrytkę jeszcze raz.
    public var canReopen: Bool
    /// Co ile sekund pytać przewoźnika o drzwiczki.
    public var pollInterval: TimeInterval

    public init(carrier: Carrier, shipmentNumber: String, sessionID: String? = nil, compartment: Compartment? = nil,
                door: DoorState = .pending, openDeadline: Date? = nil, closeDeadline: Date? = nil,
                shipmentNumbers: [String] = [], canReopen: Bool = false, pollInterval: TimeInterval = 2) {
        self.carrier = carrier
        self.shipmentNumber = shipmentNumber
        self.sessionID = sessionID
        self.compartment = compartment
        self.door = door
        self.openDeadline = openDeadline
        self.closeDeadline = closeDeadline
        self.shipmentNumbers = shipmentNumbers.isEmpty ? [shipmentNumber] : shipmentNumbers
        self.hasCompartmentList = !shipmentNumbers.isEmpty
        self.canReopen = canReopen
        self.pollInterval = pollInterval
    }
}

/// Odczyt stanu drzwiczek razem z położeniem skrytki, jeśli przewoźnik je powtarza.
public struct DoorReading: Sendable, Equatable {
    public var state: DoorState
    public var compartment: Compartment?

    public init(state: DoorState, compartment: Compartment? = nil) {
        self.state = state
        self.compartment = compartment
    }
}

/// Odmowy i awarie zdalnego otwierania — w postaci zrozumiałej dla użytkownika.
public enum RemoteOpenError: Error, Sendable, Equatable, CustomStringConvertible {
    /// Przewoźnik uznał, że telefon jest za daleko od automatu.
    case tooFar
    /// Tej paczki nie da się teraz otworzyć zdalnie (stan paczki, brak kodu, automat bez tej funkcji).
    case notAvailable(String)
    /// Automat nie ma łączności z przewoźnikiem.
    case lockerOffline
    /// Wyczerpany limit zdalnych otwarć tej skrytki.
    case limitReached
    /// Paczka wymaga opłaty przed odbiorem.
    case paymentRequired
    /// Sesja odbioru wygasła albo przewoźnik jej nie zna — trzeba zacząć od nowa.
    case sessionExpired
    case failed(String)

    public var description: String {
        switch self {
        case .tooFar:
            return L("Przewoźnik uznał, że jesteś za daleko od automatu. Podejdź bliżej i spróbuj ponownie.")
        case .notAvailable(let message):
            return message.nilIfBlank ?? L("Tej paczki nie da się teraz otworzyć zdalnie.")
        case .lockerOffline:
            return L("Automat nie ma teraz łączności. Użyj kodu odbioru albo kodu QR na ekranie automatu.")
        case .limitReached:
            return L("Limit zdalnych otwarć tej skrytki został wyczerpany. Użyj kodu odbioru na ekranie automatu.")
        case .paymentRequired:
            return L("Ta paczka wymaga opłaty. Opłać ją u przewoźnika, a potem otwórz skrytkę.")
        case .sessionExpired:
            return L("Sesja odbioru wygasła. Spróbuj ponownie.")
        case .failed(let message):
            return message.nilIfBlank ?? L("Nie udało się otworzyć skrytki.")
        }
    }
}

/// Dostawca, który potrafi otworzyć skrytkę automatu poleceniem z konta użytkownika.
///
/// To czynność fizyczna i nieodwracalna: drzwiczki otwierają się naprawdę. Wywołujący odpowiada za to, żeby
/// polecenie poszło tylko po wyraźnym potwierdzeniu użytkownika i tylko wtedy, gdy stoi on przy automacie.
public protocol RemoteOpenProvider: CarrierProvider {
    /// Zgłasza odbiór i wysyła polecenie otwarcia skrytki z paczką `number`.
    func openCompartment(number: String, fix: DeviceFix, _ context: ProviderContext) async throws -> RemoteOpening
    /// Pyta o stan drzwiczek; `wanted` to stan, na który wywołujący czeka (`.open` albo `.closed`).
    func doorState(of opening: RemoteOpening, awaiting wanted: DoorState, _ context: ProviderContext) async throws -> DoorReading
    /// Sprawdza u przewoźnika, czy automat widzi zamknięte drzwiczki, i po zamknięciu kończy sesję odbioru.
    /// `false`, gdy skrytka nadal jest otwarta. Nie wolno tu wysyłać niczego, co zmienia stan paczki.
    func confirmClosed(_ opening: RemoteOpening, _ context: ProviderContext) async throws -> Bool
    /// Otwiera tę samą skrytkę jeszcze raz (np. gdy drzwiczki zatrzasnęły się przed wyjęciem paczki).
    func reopenCompartment(_ opening: RemoteOpening, fix: DeviceFix, _ context: ProviderContext) async throws -> RemoteOpening
    /// Porzuca otwarcie, które się nie powiodło — zwalnia sesję u przewoźnika. Nie zgłasza błędów.
    func abandon(_ opening: RemoteOpening, _ context: ProviderContext) async
}

extension GeoPoint {
    /// Odległość po ortodromie w metrach.
    public func distance(to other: GeoPoint) -> Double {
        PlaceResolver.distanceKm(self, other) * 1000
    }
}
