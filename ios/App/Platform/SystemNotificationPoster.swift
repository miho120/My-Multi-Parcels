import CoreLocation
import Foundation
import UserNotifications
import ParcelKit
import ParcelAppCore

/// Lokalne powiadomienia przez `UNUserNotificationCenter`.
///
/// Żeby powiadomienie pokazało się także na ekranie samochodu, iOS wymaga trzech rzeczy naraz: uprawnienia CarPlay
/// w aplikacji, opcji `.carPlay` przy prośbie o zgodę i kategorii z `allowInCarPlay` na samym powiadomieniu.
/// Kategorię dostają tylko powiadomienia o odbiorze (`LocalNotification.showsInCar`).
final class SystemNotificationPoster: NotificationPoster, @unchecked Sendable {
    /// Kategoria powiadomień dopuszczonych na ekran samochodu.
    static let carCategory = "pickup.car"
    private static let courierCategory = "delivery.courier"
    static let courierAction = "delivery.courier.call"
    private static let authorizationOptions: UNAuthorizationOptions = [.alert, .sound, .badge, .carPlay]

    private let lock = NSLock()
    private let usedKey = "notifications.usedIDs"
    private let usedLimit = 600
    private var regionsAllowedStorage: Bool = false

    /// Czy aplikacja ma zgodę na dokładną lokalizację. Bez niej system nie pokaże przypomnienia o miejscu,
    /// więc takich przypomnień w ogóle nie zakładamy. Ustawia to `LocationService`.
    var regionsAllowed: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return regionsAllowedStorage
        }
        set {
            lock.lock()
            regionsAllowedStorage = newValue
            lock.unlock()
        }
    }

    func authorizationStatus() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    func requestAuthorization() async -> Bool {
        let granted = try? await UNUserNotificationCenter.current().requestAuthorization(options: Self.authorizationOptions)
        return granted ?? false
    }

    /// Tytuł akcji system zapamiętuje przy rejestracji, więc aktualizujemy go też po zmianie języka.
    func registerCategories() {
        let car = UNNotificationCategory(identifier: Self.carCategory, actions: [], intentIdentifiers: [],
                                         options: [.allowInCarPlay])
        let call = UNNotificationAction(identifier: Self.courierAction, title: L("Zadzwoń do kuriera"),
                                        options: [.foreground, .authenticationRequired],
                                        icon: UNNotificationActionIcon(systemImageName: "phone.fill"))
        let courier = UNNotificationCategory(identifier: Self.courierCategory, actions: [call],
                                             intentIdentifiers: [], options: [])
        UNUserNotificationCenter.current().setNotificationCategories([car, courier])
    }

    /// Stan przełącznika CarPlay w ustawieniach powiadomień aplikacji (`.notSupported`, gdy system go nie oferuje).
    func carPlaySetting() async -> UNNotificationSetting {
        await UNUserNotificationCenter.current().notificationSettings().carPlaySetting
    }

    /// Zgoda udzielona starszej wersji nie obejmowała CarPlay. Ponowna prośba niczego nie wyświetla (system pyta
    /// tylko za pierwszym razem), a dopisuje brakującą opcję. Kto jeszcze nie decydował, nie jest tu pytany.
    func enableCarPlayIfAuthorized() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        guard settings.authorizationStatus == .authorized, settings.carPlaySetting == .notSupported else { return }
        _ = await requestAuthorization()
    }

    /// Pyta o zgodę tylko wtedy, gdy użytkownik jeszcze nie decydował.
    func requestAuthorizationIfNeeded() async {
        if await authorizationStatus() == .notDetermined {
            _ = await requestAuthorization()
        }
    }

    func deliver(_ notifications: [LocalNotification]) async {
        let center = UNUserNotificationCenter.current()
        for notification in notifications {
            guard markUsed(notification.id) else { continue }
            let request = UNNotificationRequest(identifier: notification.id, content: content(for: notification), trigger: nil)
            try? await center.add(request)
        }
    }

    func replacePending(withPrefix prefix: String, by notifications: [LocalNotification]) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        let existing: Set<String> = Set(pending.map { $0.identifier }.filter { $0.hasPrefix(prefix) })
        var categories: [String: String] = [:]
        for request in pending {
            categories[request.identifier] = request.content.categoryIdentifier
        }
        let now = Date()
        let allowsRegions: Bool = regionsAllowed
        let wanted: [LocalNotification] = notifications.filter { notification in
            if notification.region != nil {
                return allowsRegions
            }
            guard let fireDate = notification.fireDate else { return false }
            return fireDate > now
        }
        // Przypomnienie o miejscu ma identyfikator zależny od treści. Niezmienione zostaje w systemie nietknięte:
        // założone od nowa mogłoby zadzwonić drugi raz, gdy telefon stoi już w tej okolicy. Wyjątek: przypomnienie
        // założone przez starszą wersję nie ma kategorii CarPlay, więc trzeba je założyć jeszcze raz.
        let kept: Set<String> = Set(wanted.filter { notification in
            notification.region != nil && existing.contains(notification.id)
                && categories[notification.id] == Self.category(for: notification)
        }.map { $0.id })
        let stale: [String] = existing.subtracting(kept).sorted()
        if !stale.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: stale)
        }
        for notification in wanted where !kept.contains(notification.id) {
            let trigger: UNNotificationTrigger
            if let region = notification.region {
                let center2D = CLLocationCoordinate2D(latitude: region.center.latitude, longitude: region.center.longitude)
                let circle = CLCircularRegion(center: center2D, radius: max(100, region.radius), identifier: notification.id)
                circle.notifyOnEntry = true
                circle.notifyOnExit = false
                // Powtarzane: przypomina przy każdym wejściu w okolicę, dopóki paczka czeka. Gdy paczka zniknie
                // z listy czekających, kolejne planowanie usunie to przypomnienie.
                trigger = UNLocationNotificationTrigger(region: circle, repeats: true)
            } else if let fireDate = notification.fireDate {
                let interval = max(1, fireDate.timeIntervalSince(now))
                trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
            } else {
                continue
            }
            let request = UNNotificationRequest(identifier: notification.id, content: content(for: notification), trigger: trigger)
            try? await center.add(request)
        }
    }

    func setBadge(_ count: Int) async {
        try? await UNUserNotificationCenter.current().setBadgeCount(count)
    }

    /// Wysyła powiadomienie próbne (bez pamiętania identyfikatora — można powtarzać).
    func sendTest() async {
        let content = UNMutableNotificationContent()
        content.title = "Multi Parcels"
        content.body = L("Tak będą wyglądały powiadomienia o zmianie statusu paczki.")
        content.sound = .default
        // Próbne powiadomienie pokazuje się też w samochodzie — tak najłatwiej sprawdzić, czy CarPlay je przepuszcza.
        content.categoryIdentifier = Self.carCategory
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 2, repeats: false)
        let request = UNNotificationRequest(identifier: "test.\(UUID().uuidString)", content: content, trigger: trigger)
        try? await UNUserNotificationCenter.current().add(request)
    }

    private func content(for notification: LocalNotification) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = notification.title
        if let subtitle = notification.subtitle {
            content.subtitle = subtitle
        }
        content.body = notification.body
        content.sound = .default
        content.threadIdentifier = notification.parcelID ?? "general"
        if let parcelID = notification.parcelID {
            content.userInfo = ["parcelID": parcelID]
        }
        content.interruptionLevel = notification.isTimeSensitive ? .timeSensitive : .active
        content.categoryIdentifier = Self.category(for: notification)
        return content
    }

    /// Akcja telefonu jest dostępna tylko na urządzeniu. Powiadomienie zawiera wyłącznie identyfikator paczki.
    private static func category(for notification: LocalNotification) -> String {
        if notification.offersCourierCall, notification.parcelID != nil { return courierCategory }
        return notification.showsInCar ? carCategory : ""
    }

    /// `true`, jeśli identyfikator nie był jeszcze użyty (i właśnie został zapamiętany).
    private func markUsed(_ id: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let defaults = UserDefaults.standard
        var used = defaults.stringArray(forKey: usedKey) ?? []
        if used.contains(id) {
            return false
        }
        used.append(id)
        if used.count > usedLimit {
            used.removeFirst(used.count - usedLimit)
        }
        defaults.set(used, forKey: usedKey)
        return true
    }
}
