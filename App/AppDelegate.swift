import CarPlay
import UIKit
import UserNotifications

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        BackgroundRefresh.register()
        AppEnvironment.shared.poster.registerCategories()
        AppEnvironment.shared.start()
        return true
    }

    /// Scena CarPlay dostaje własnego delegata; okno telefonu zostaje przy konfiguracji SwiftUI.
    /// Konfiguracja jest tworzona tutaj, a nie w Info.plist, żeby aplikacja bez uprawnienia CarPlay
    /// niczego o CarPlay nie deklarowała.
    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if connectingSceneSession.role == .carTemplateApplication {
            let configuration = UISceneConfiguration(name: "CarPlay", sessionRole: connectingSceneSession.role)
            configuration.delegateClass = CarPlaySceneDelegate.self
            return configuration
        }
        return UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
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
