import Foundation
import ParcelKit

/// Kolejność ekranów samouczka. Czysta logika: ekran pyta, co pokazać, i zgłasza „dalej” / „wstecz”.
public struct OnboardingFlow: Equatable, Sendable {
    public enum Step: String, CaseIterable, Sendable, Identifiable {
        /// Powitanie i wybór języka.
        case welcome
        /// Przykładowa paczka, którą można przeprowadzić przez kolejne etapy.
        case tryIt
        /// Pierwszy numer telefonu.
        case number
        /// Logowanie do przewoźników dla dodanego numeru.
        case carriers
        case notifications
        /// Przypomnienia w pobliżu punktu odbioru i po powrocie do domu.
        case places
        case done

        public var id: String { rawValue }
    }

    /// Co wiadomo o urządzeniu i danych w chwili pytania.
    public struct Context: Equatable, Sendable {
        /// Użytkownik ma już numer telefonu (dodał go w samouczku albo wcześniej).
        public var hasNumber: Bool
        /// Aplikacja może prosić o lokalizację — inaczej (np. przy ograniczeniach urządzenia) ekran przypomnień
        /// o miejscu nie ma sensu.
        public var placesAvailable: Bool

        public init(hasNumber: Bool, placesAvailable: Bool) {
            self.hasNumber = hasNumber
            self.placesAvailable = placesAvailable
        }
    }

    public private(set) var step: Step = .welcome

    public init() {}

    /// Ekrany do przejścia: logowanie do przewoźników wymaga numeru, przypomnienia o miejscu — dostępu do lokalizacji.
    public static func steps(_ context: Context) -> [Step] {
        Step.allCases.filter { step in
            switch step {
            case .carriers: return context.hasNumber
            case .places: return context.placesAvailable
            default: return true
            }
        }
    }

    public func index(_ context: Context) -> Int {
        Self.steps(context).firstIndex(of: step) ?? 0
    }

    public func count(_ context: Context) -> Int {
        Self.steps(context).count
    }

    /// Postęp 0…1 do paska na górze.
    public func progress(_ context: Context) -> Double {
        let total = count(context)
        guard total > 1 else { return 1 }
        return Double(index(context)) / Double(total - 1)
    }

    public var isFirst: Bool { step == .welcome }
    public var isLast: Bool { step == .done }

    /// Następny ekran. Zwraca `false` na ostatnim — samouczek się kończy.
    @discardableResult
    public mutating func advance(_ context: Context) -> Bool {
        let steps = Self.steps(context)
        guard let next = steps.first(where: { Self.order($0) > Self.order(step) }) else { return false }
        step = next
        return true
    }

    public mutating func back(_ context: Context) {
        let steps = Self.steps(context)
        guard let previous = steps.last(where: { Self.order($0) < Self.order(step) }) else { return }
        step = previous
    }

    private static func order(_ step: Step) -> Int {
        Step.allCases.firstIndex(of: step) ?? 0
    }

    /// Samouczek pokazuje się tylko przy pierwszym uruchomieniu: nie u kogoś, kto ma już numery albo paczki
    /// (np. po aktualizacji albo z danymi z iCloud), i nie w trybie demonstracyjnym.
    public static func shouldShow(device: DeviceSettings, hasData: Bool, isDemo: Bool) -> Bool {
        !isDemo && !device.onboardingCompleted && !hasData
    }
}

/// Etap przykładowej paczki z samouczka.
public struct OnboardingDemoStage: Equatable, Sendable, Identifiable {
    public var id: Int
    public var row: ParcelRowModel
    /// Co aplikacja robi na tym etapie.
    public var caption: String
}

/// Przykładowa paczka, którą użytkownik dotknięciem prowadzi od nadania do odbioru.
public enum OnboardingDemo {
    public static let parcelNumber = "620000000000000000482913"

    public static func stages(now: Date, calendar: Calendar = .current) -> [OnboardingDemoStage] {
        let formatter = DayFormatter(calendar: calendar)
        let profile = PhoneProfile(id: "onboarding-profile", phone: "600100200", alias: L("Prywatny"), colorHex: PhoneProfile.palette[0],
                                   sortIndex: 0)
        let input = ListInput(parcels: [], now: now, calendar: calendar)
        let override = ParcelOverride(id: Parcel.makeID(carrier: .inpost, number: parcelNumber), customName: L("Buty zimowe"))
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now.addingTimeInterval(86_400)
        let point = PickupPoint(name: "WAW123M", street: "Polna 5", postalCode: "00-001", city: "Warszawa")

        func row(_ status: ParcelStatus, raw: String, _ change: (inout Parcel) -> Void) -> ParcelRowModel {
            var parcel = Parcel(carrier: .inpost, trackingNumber: parcelNumber, status: status)
            parcel.rawStatus = raw
            parcel.sender = L("Sklep sportowy")
            parcel.statusChangedAt = now
            parcel.deliveryMethod = .locker
            change(&parcel)
            let tracked = TrackedParcel(parcel: parcel, accountIDs: ["onboarding"], firstSeenAt: now)
            return ListOrganizer.makeItem(tracked, override: override, profiles: [profile], hidden: false, input: input,
                                          formatter: formatter).row
        }

        return [
            OnboardingDemoStage(id: 0, row: row(.inTransit, raw: "SENT_FROM_SOURCE_BRANCH") { parcel in
                parcel.etaFrom = tomorrow
            }, caption: L("Paczka jest w drodze. Aplikacja sama sprawdza status i pokazuje, kiedy się jej spodziewać.")),
            OnboardingDemoStage(id: 1, row: row(.outForDelivery, raw: "OUT_FOR_DELIVERY") { parcel in
                parcel.etaFrom = now
            }, caption: L("Kurier wyjechał. O takich zmianach dostajesz powiadomienie.")),
            OnboardingDemoStage(id: 2, row: row(.readyForPickup, raw: "READY_TO_PICKUP") { parcel in
                parcel.pickupCode = "482913"
                parcel.pickupDeadline = calendar.date(byAdding: .day, value: 2, to: now)
                parcel.pickupPoint = point
            }, caption: L("Czeka w automacie. Kod odbioru masz od razu na liście, a termin odbioru pod ręką.")),
            OnboardingDemoStage(id: 3, row: row(.delivered, raw: "DELIVERED") { parcel in
                parcel.deliveredAt = now
            }, caption: L("Odebrana. Paczka przechodzi do historii i nie zaśmieca listy.")),
        ]
    }

    /// Przypomnienie o przykładowej paczce w pobliżu punktu odbioru — dokładnie takie, jakie założyłaby aplikacja,
    /// bo składa je ten sam kod co prawdziwe. Samouczek pokazuje je jako podgląd.
    public static func placeReminder(now: Date, calendar: Calendar = .current) -> LocalNotification? {
        var parcel = Parcel(carrier: .inpost, trackingNumber: parcelNumber, status: .readyForPickup)
        parcel.rawStatus = "READY_TO_PICKUP"
        parcel.statusChangedAt = now
        parcel.deliveryMethod = .locker
        let day = calendar.date(byAdding: .day, value: 2, to: now) ?? now.addingTimeInterval(2 * 86_400)
        parcel.pickupDeadline = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: day) ?? day
        parcel.pickupPoint = PickupPoint(name: "WAW123M", street: "Polna 5", postalCode: "00-001", city: "Warszawa",
                                         location: GeoPoint(latitude: 52.2180, longitude: 21.0150))
        let tracked = TrackedParcel(parcel: parcel, accountIDs: ["onboarding"], firstSeenAt: now)
        var settings = AppSettings()
        settings.notificationsEnabled = true
        settings.nearPickupReminderEnabled = true
        settings.homeReminderEnabled = false
        let override = ParcelOverride(id: tracked.id, customName: L("Buty zimowe"))
        return NotificationPlanner.placeReminders(parcels: [tracked], overrides: [tracked.id: override],
                                                  resolver: ProfileResolver(profiles: [], accounts: [], manual: []),
                                                  settings: settings, home: nil, now: now, calendar: calendar).first
    }
}
