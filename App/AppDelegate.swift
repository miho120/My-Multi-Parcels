import UIKit
import UserNotifications

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        BackgroundRefresh.register()
        AppEnvironment.shared.start()
        return true
    }

    /// Powiadomienia pokazujemy także wtedy, gdy aplikacja jest na ekranie.
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    /// Stuknięcie w powiadomienie otwiera szczegóły paczki.
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse) async {
        let parcelID = response.notification.request.content.userInfo["parcelID"] as? String
        guard let parcelID else { return }
        await MainActor.run {
            AppEnvironment.shared.router.open(parcelID: parcelID)
        }
    }
}
