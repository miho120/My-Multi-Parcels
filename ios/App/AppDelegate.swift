import CarPlay
import UIKit
import UserNotifications

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        CrashRecorder.install()
        UNUserNotificationCenter.current().delegate = self
        BackgroundRefresh.register()
        AppEnvironment.shared.poster.registerCategories()
        AppEnvironment.shared.start()
        return true
    }

    /// Scena CarPlay dostaje własnego delegata; okno telefonu zostaje przy konfiguracji SwiftUI.
    /// Scena samochodu jest zadeklarowana w manifeście scen (Info.plist), a tutaj dostaje jeszcze klasę sceny
    /// i delegata wprost — żeby jedno i drugie nie zależało od tego, kto pyta o konfigurację.
    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if connectingSceneSession.role == .carTemplateApplication {
            CrashRecorder.beginCarPlayTrail()
            CrashRecorder.markCarPlay("system pyta o konfigurację sceny")
            return CarPlaySceneDelegate.sceneConfiguration(role: connectingSceneSession.role)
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
        let askToCall = response.actionIdentifier == SystemNotificationPoster.courierAction
        await MainActor.run {
            AppEnvironment.shared.router.open(parcelID: parcelID, askToCall: askToCall)
        }
    }
}
