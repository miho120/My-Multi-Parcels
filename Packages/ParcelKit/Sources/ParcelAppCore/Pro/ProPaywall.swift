import Foundation
import ParcelKit

/// Stan subskrypcji do pokazania użytkownikowi.
public enum ProStatus: Equatable, Sendable {
    /// Sklep nie sprzedaje (jeszcze) Pro — nic nie jest blokowane.
    case notOffered
    case free
    case trial(until: Date?)
    case active(until: Date?, willRenew: Bool?)

    public var isSubscribed: Bool {
        switch self {
        case .trial, .active: return true
        case .notOffered, .free: return false
        }
    }
}

/// Wiersz planu na ekranie Pro.
public struct ProPlanRow: Identifiable, Equatable, Sendable {
    public var id: String
    /// „Rocznie”.
    public var title: String
    /// „29,99 zł za rok”.
    public var price: String
    /// „2,50 zł miesięcznie”.
    public var detail: String?
    /// „-58%” — o ile plan roczny jest tańszy od dwunastu miesięcznych.
    public var badge: String?
}

/// Teksty i wyliczenia ekranu Pro. Czysta logika — ekran tylko je układa.
public enum ProPaywall {
    public static let name = "Multi Parcels Pro"
    /// Standardowa umowa licencyjna Apple — obowiązuje aplikacje bez własnego regulaminu.
    public static let termsAddress = "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/"

    public static var subtitle: String { L("Wszystkie numery, przypomnienia w okolicy i CarPlay.") }
    public static var subscribedTitle: String { L("Masz Multi Parcels Pro") }
    public static var subscribeTitle: String { L("Subskrybuj") }
    public static var restoreTitle: String { L("Przywróć zakupy") }
    public static var manageTitle: String { L("Zarządzaj subskrypcją") }
    public static var termsTitle: String { L("Warunki korzystania") }
    public static var privacyTitle: String { L("Polityka prywatności") }
    public static var retryTitle: String { L("Spróbuj ponownie") }
    public static var renewalNote: String {
        L("Subskrypcja odnawia się automatycznie, dopóki jej nie anulujesz co najmniej 24 godziny przed końcem okresu. Zarządzasz nią w ustawieniach konta App Store.")
    }
    public static var notOfferedNote: String {
        L("Plany nie są teraz dostępne. Do tego czasu wszystkie funkcje działają bez ograniczeń.")
    }
    public static var loadFailedNote: String {
        L("Nie udało się wczytać planów. Sprawdź połączenie i spróbuj ponownie.")
    }
    public static var pendingNote: String { L("Zakup czeka na zatwierdzenie.") }
    public static var purchaseFailedNote: String { L("Nie udało się dokończyć zakupu.") }
    public static var nothingToRestoreNote: String { L("Nie znaleziono aktywnej subskrypcji.") }
    /// Przy przełączniku funkcji, która wymaga subskrypcji.
    public static var partOfProNote: String { L("Część Multi Parcels Pro") }

    public static func status(snapshot: ProSnapshot, now: Date) -> ProStatus {
        guard snapshot.storeOpen else { return .notOffered }
        guard ProGate(snapshot: snapshot, now: now).hasPro else { return .free }
        return snapshot.isTrial ? .trial(until: snapshot.expires)
            : .active(until: snapshot.expires, willRenew: snapshot.willRenew)
    }

    /// Krótka wartość w wierszu ustawień.
    public static func rowValue(_ status: ProStatus) -> String {
        switch status {
        case .notOffered: return ""
        case .free: return L("Plan darmowy")
        case .trial: return L("Okres próbny")
        case .active: return L("Aktywna")
        }
    }

    /// Zdanie pod nagłówkiem ekranu, gdy subskrypcja trwa.
    public static func statusLine(_ status: ProStatus, now: Date, calendar: Calendar = .current) -> String? {
        let formatter = DayFormatter(calendar: calendar)
        switch status {
        case .notOffered, .free:
            return nil
        case .trial(let until):
            return until.map { L("Okres próbny do \(formatter.shortDate($0, now: now))") } ?? L("Okres próbny")
        case .active(let until, let willRenew):
            guard let until else { return L("Aktywna") }
            let date = formatter.shortDate(until, now: now)
            switch willRenew {
            case .some(true): return L("Odnowi się \(date)")
            case .some(false): return L("Wygasa \(date)")
            case .none: return L("Opłacona do \(date)")
            }
        }
    }

    /// Plany w kolejności pokazywania: roczny pierwszy (i domyślnie zaznaczony).
    public static func rows(for plans: [ProPlan]) -> [ProPlanRow] {
        let monthly = plans.first { $0.period == .month }
        let ordered = plans.filter { $0.period == .year } + plans.filter { $0.period != .year }
        return ordered.map { plan in
            var row = ProPlanRow(id: plan.id, title: title(plan.period), price: price(plan))
            if plan.period == .year {
                row.detail = plan.monthlyText?.nilIfBlank.map { L("\($0) miesięcznie") }
                row.badge = savingsPercent(yearly: plan, monthly: monthly).map { "-\($0)%" }
            }
            return row
        }
    }

    public static func defaultPlanID(_ plans: [ProPlan]) -> String? {
        rows(for: plans).first?.id
    }

    static func title(_ period: ProPeriod) -> String {
        period == .year ? L("Rocznie") : L("Miesięcznie")
    }

    /// „29,99 zł za rok”.
    public static func price(_ plan: ProPlan) -> String {
        plan.period == .year ? L("\(plan.priceText) za rok") : L("\(plan.priceText) za miesiąc")
    }

    /// O ile procent plan roczny jest tańszy od dwunastu miesięcy planu miesięcznego (w dół, bez zawyżania).
    static func savingsPercent(yearly: ProPlan, monthly: ProPlan?) -> Int? {
        guard let monthly, monthly.price > 0 else { return nil }
        let full = monthly.price * 12
        guard yearly.price > 0, yearly.price < full else { return nil }
        let percent = NSDecimalNumber(decimal: (full - yearly.price) / full * 100).intValue
        return percent >= 5 ? percent : nil
    }

    /// Napis na głównym przycisku: z okresem próbnym, jeśli ta osoba może z niego skorzystać.
    public static func callToAction(for plan: ProPlan) -> String {
        if let days = plan.trialDays, days > 0 {
            return L("Wypróbuj \(Phrases.days(days)) za darmo")
        }
        return subscribeTitle
    }

    /// Warunki pod przyciskiem: co i kiedy zostanie pobrane.
    public static func terms(for plan: ProPlan) -> String {
        if let days = plan.trialDays, days > 0 {
            return L("\(Phrases.days(days)) za darmo, potem \(price(plan)). Anulujesz w każdej chwili.")
        }
        return L("\(price(plan)). Anulujesz w każdej chwili.")
    }
}
