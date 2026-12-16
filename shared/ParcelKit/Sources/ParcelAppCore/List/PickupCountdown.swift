import Foundation
import ParcelKit

/// Czas na odbiór paczki czekającej w punkcie: od chwili, gdy zaczęła czekać, do terminu odbioru.
/// Na liście i w szczegółach rysuje się z tego cienki pasek — ile czasu zostało (długość) i jak blisko
/// jest termin (kolor od zielonego do czerwonego).
public struct PickupCountdown: Hashable, Sendable {
    /// Od kiedy paczka czeka.
    public var start: Date
    /// Koniec skali paska. Dla szacunków dziennych to początek kolejnego dnia.
    public var deadline: Date
    /// Szacunek służy wyłącznie do prezentacji. Wiążący termin pochodzi z Parcel.pickupDeadline.
    public let isEstimated: Bool

    /// Ostatnia doba: termin robi się czerwony, a pasek jest w połowie skali, na bursztynowym.
    /// Ta sama granica oznacza na liście pilną paczkę.
    public static let endingWindow: TimeInterval = 24 * 3600
    /// Długość okna przyjmowana, gdy nie wiadomo, od kiedy paczka czeka (typowy czas w automacie paczkowym).
    public static let defaultWindow: TimeInterval = 48 * 3600
    /// Krótsze okno to błąd w danych, a nie prawdziwy czas na odbiór.
    static let shortestWindow: TimeInterval = 3600

    public enum Phase: String, Sendable, Hashable {
        /// Zostało więcej niż doba.
        case plenty
        /// Ostatnia doba.
        case ending
        /// Termin minął.
        case expired
    }

    public init(start: Date, deadline: Date, isEstimated: Bool = false) {
        self.start = start
        self.deadline = deadline
        self.isEstimated = isEstimated
    }

    /// Odliczanie dla paczki, którą użytkownik ma odebrać z punktu przed znanym terminem.
    /// `nil` dla każdej innej: w drodze, bez terminu albo nadanej przez użytkownika (na nią czeka odbiorca).
    public init?(parcel: Parcel) {
        guard parcel.status == .readyForPickup, !parcel.isOutgoing, let deadline = parcel.pickupDeadline else { return nil }
        self.init(start: PickupCountdown.start(of: parcel, deadline: deadline), deadline: deadline)
    }

    /// Początek okna: chwila wstawienia do punktu, a gdy przewoźnik jej nie podaje — najstarsze zdarzenie
    /// „gotowa do odbioru” albo ostatnia zmiana statusu. Bez wiarygodnej daty zostaje typowa długość okna.
    static func start(of parcel: Parcel, deadline: Date) -> Date {
        let firstReady = parcel.events.last(where: { $0.status == .readyForPickup })?.date
        let candidates: [Date?] = [parcel.storedAt, firstReady, parcel.statusChangedAt]
        for candidate in candidates {
            if let date = candidate, deadline.timeIntervalSince(date) >= shortestWindow {
                return date
            }
        }
        return deadline.addingTimeInterval(-defaultWindow)
    }

    /// Ile czasu zostało; po terminie zero.
    public func remaining(at now: Date) -> TimeInterval {
        max(0, deadline.timeIntervalSince(now))
    }

    /// Jaka część okna jeszcze została: 1 tuż po wstawieniu, 0 po terminie.
    public func fraction(at now: Date) -> Double {
        let window = deadline.timeIntervalSince(start)
        guard window > 0 else { return 0 }
        return min(1, max(0, deadline.timeIntervalSince(now) / window))
    }

    /// Miejsce na skali kolorów paska: 0 to zielony (paczka dopiero trafiła do punktu), 0,5 bursztynowy
    /// (została doba), 1 czerwony (termin). Skala trzyma się zegara, nie samej długości paska: czerwień
    /// oznacza „zostały godziny” tak samo przy oknie dwudniowym i tygodniowym.
    public func heat(at now: Date) -> Double {
        let left = deadline.timeIntervalSince(now)
        let ending = PickupCountdown.endingWindow
        if left <= 0 { return 1 }
        if left <= ending { return 1 - 0.5 * left / ending }
        let calm = deadline.timeIntervalSince(start) - ending
        guard calm > 0 else { return 0.5 }
        return min(0.5, max(0, 0.5 * (1 - (left - ending) / calm)))
    }

    public func phase(at now: Date) -> Phase {
        let left = deadline.timeIntervalSince(now)
        if left <= 0 { return .expired }
        return left <= PickupCountdown.endingWindow ? .ending : .plenty
    }
}
