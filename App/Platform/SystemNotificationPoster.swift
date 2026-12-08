import Foundation
import UserNotifications
import ParcelAppCore

/// Lokalne powiadomienia przez `UNUserNotificationCenter`.
final class SystemNotificationPoster: NotificationPoster, @unchecked Sendable {
    private let lock = NSLock()
    private let usedKey = "notifications.usedIDs"
    private let usedLimit = 600

    func authorizationStatus() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    func requestAuthorization() async -> Bool {
        let granted = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
        return granted ?? false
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
        let stale = pending.map { $0.identifier }.filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: stale)
        let now = Date()
        for notification in notifications {
            guard let fireDate = notification.fireDate, fireDate > now else { continue }
            let interval = max(1, fireDate.timeIntervalSince(now))
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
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
        content.body = "Tak będą wyglądały powiadomienia o zmianie statusu paczki."
        content.sound = .default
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
        return content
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
