import Foundation
import ParcelKit

/// Funkcje dostępne w subskrypcji Multi Parcels Pro. Jedna lista — tu zmienia się podział „za darmo / Pro”.
public enum ProFeature: String, CaseIterable, Sendable, Identifiable {
    /// Więcej niż jeden numer telefonu.
    case extraNumbers
    /// Przypomnienia w pobliżu punktu odbioru i po powrocie do domu.
    case placeReminders
    /// Aplikacja na ekranie samochodu.
    case carPlay

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .extraNumbers: return L("Wiele numerów")
        case .placeReminders: return L("Przypomnienia w okolicy")
        case .carPlay: return "CarPlay"
        }
    }

    public var summary: String {
        switch self {
        case .extraNumbers: return L("Paczki z numeru prywatnego, służbowego i numerów bliskich na jednej liście.")
        case .placeReminders: return L("Powiadomienie, gdy jesteś blisko punktu z czekającą paczką albo wracasz do domu.")
        case .carPlay: return L("Paczki, trasa do punktu i otwieranie skrytki na ekranie samochodu.")
        }
    }

    public var symbol: String {
        switch self {
        case .extraNumbers: return "person.2.fill"
        case .placeReminders: return "location.fill"
        case .carPlay: return "car.fill"
        }
    }

    /// Nagłówek ekranu Pro, gdy użytkownik trafił na niego z zablokowanej funkcji.
    public var lockedTitle: String {
        switch self {
        case .extraNumbers: return L("Kolejny numer wymaga Pro")
        case .placeReminders: return L("Przypomnienia w okolicy są częścią Pro")
        case .carPlay: return L("Aplikacja w CarPlay jest częścią Pro")
        }
    }
}

/// Stan subskrypcji zapamiętany na urządzeniu. Aplikacja odświeża go ze sklepu przy każdym uruchomieniu;
/// zapis jest potrzebny, bo o dostępie trzeba wiedzieć także w tle i bez sieci.
public struct ProSnapshot: Codable, Equatable, Sendable {
    /// Sklep pokazał już plany Pro. Dopóki tego nie zrobił (subskrypcja niewystawiona, kraj bez sprzedaży,
    /// pierwszy start bez sieci), nic nie jest blokowane — nie zamykamy funkcji, których nie da się kupić.
    public var storeOpen: Bool = false
    public var isSubscribed: Bool = false
    /// Koniec opłaconego okresu (albo okresu próbnego).
    public var expires: Date?
    public var isTrial: Bool = false
    /// Czy subskrypcja odnowi się sama; `nil`, gdy sklep tego nie podał.
    public var willRenew: Bool?
    public var productID: String?

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        storeOpen = c.value(.storeOpen, default: false)
        isSubscribed = c.value(.isSubscribed, default: false)
        expires = (try? c.decodeIfPresent(Date.self, forKey: .expires)) ?? nil
        isTrial = c.value(.isTrial, default: false)
        willRenew = (try? c.decodeIfPresent(Bool.self, forKey: .willRenew)) ?? nil
        productID = (try? c.decodeIfPresent(String.self, forKey: .productID)) ?? nil
    }
}

/// Odpowiada na pytanie „czy wolno”: jedno miejsce, z którego korzysta magazyn danych i ekrany.
public struct ProGate: Equatable, Sendable {
    /// Tyle numerów działa bez subskrypcji.
    public static let freeProfileLimit = 1
    /// Zapas po końcu zapamiętanego okresu: odnowienie mogło nastąpić, zanim aplikacja znów zapytała sklep.
    public static let offlineGrace: TimeInterval = 3 * 24 * 3600

    /// Pełny dostęp: aktywna subskrypcja albo sklep, w którym Pro nie jest (jeszcze) sprzedawane.
    public let hasPro: Bool
    /// Blokady obowiązują (sklep pokazał plany).
    public let isEnforced: Bool

    public init(snapshot: ProSnapshot, now: Date, isDemo: Bool = false) {
        isEnforced = snapshot.storeOpen && !isDemo
        if !isEnforced {
            hasPro = true
        } else if snapshot.isSubscribed {
            hasPro = snapshot.expires.map { now < $0.addingTimeInterval(Self.offlineGrace) } ?? true
        } else {
            hasPro = false
        }
    }

    public func allows(_ feature: ProFeature) -> Bool {
        hasPro
    }

    public func canAddProfile(existing: Int) -> Bool {
        hasPro || existing < Self.freeProfileLimit
    }

    /// Numery wstrzymane bez subskrypcji: wszystkie poza pierwszym na liście (kolejność ustala użytkownik).
    public func pausedProfileIDs(sorted profiles: [PhoneProfile]) -> Set<String> {
        hasPro ? [] : Set(profiles.dropFirst(Self.freeProfileLimit).map(\.id))
    }
}

public enum ProPeriod: String, Sendable, Equatable {
    case month
    case year
}

/// Plan subskrypcji tak, jak podał go sklep: z ceną już sformatowaną w walucie użytkownika.
public struct ProPlan: Identifiable, Equatable, Sendable {
    public var id: String
    public var period: ProPeriod
    public var price: Decimal
    /// „29,99 zł”.
    public var priceText: String
    /// Cena planu rocznego w przeliczeniu na miesiąc („2,50 zł”).
    public var monthlyText: String?
    /// Długość bezpłatnego okresu próbnego, jeśli ta osoba może z niego skorzystać.
    public var trialDays: Int?

    public init(id: String, period: ProPeriod, price: Decimal, priceText: String, monthlyText: String? = nil,
                trialDays: Int? = nil) {
        self.id = id
        self.period = period
        self.price = price
        self.priceText = priceText
        self.monthlyText = monthlyText
        self.trialDays = trialDays
    }
}

/// Identyfikatory produktów w App Store Connect. Raz utworzonego identyfikatora nie da się użyć ponownie.
public enum ProProducts {
    public static let monthly = "com.miho120.MyMultiParcels.pro.monthly"
    public static let yearly = "com.miho120.MyMultiParcels.pro.yearly"
    public static let all = [yearly, monthly]

    /// Plany do trybu demonstracyjnego i zrzutów ekranu (ceny przykładowe).
    public static var demoPlans: [ProPlan] {
        [ProPlan(id: yearly, period: .year, price: Decimal(string: "29.99") ?? 30, priceText: "29,99 zł",
                 monthlyText: "2,50 zł", trialDays: 14),
         ProPlan(id: monthly, period: .month, price: Decimal(string: "5.99") ?? 6, priceText: "5,99 zł", trialDays: 14)]
    }
}
