import CarPlay
import UIKit

/// Scena CarPlay. System tworzy ją, gdy kierowca otwiera aplikację na ekranie samochodu; wymaga uprawnienia
/// CarPlay przyznanego przez Apple (`com.apple.developer.carplay-driving-task`).
///
/// Scena jest zadeklarowana w manifeście scen (`ios/Config/Info.plist`, rola
/// `CPTemplateApplicationSceneSessionRoleApplication`) — stamtąd CarPlay bierze klasę sceny i tego delegata.
/// Bez tego wpisu system nie ma komu przekazać ekranu samochodu i zamyka aplikację zaraz po otwarciu.
/// `AppDelegate` zwraca tę samą konfigurację z klasami ustawionymi wprost; pilnuje tego
/// `tools/check_scene_manifest.py` i próba ekranu w symulatorze (`CarPlaySelfCheck`).
@MainActor
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    /// Nazwa wpisu w manifeście scen (`UISceneConfigurationName`).
    static let configurationName: String = "CarPlay"

    private var coordinator: CarPlayCoordinator?

    func sceneDidEnterBackground(_ scene: UIScene) {
        coordinator?.cancelPendingOpening()
    }

    /// Konfiguracja sceny samochodu: wpis z Info.plist, z klasą sceny i delegata ustawionymi także tutaj.
    static func sceneConfiguration(role: UISceneSession.Role) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: configurationName, sessionRole: role)
        configuration.sceneClass = CPTemplateApplicationScene.self
        configuration.delegateClass = CarPlaySceneDelegate.self
        return configuration
    }

    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene,
                                  didConnect interfaceController: CPInterfaceController) {
        CrashRecorder.markCarPlay("scena połączona")
        let environment: AppEnvironment = AppEnvironment.shared
        let coordinator = CarPlayCoordinator(interface: interfaceController, scene: templateApplicationScene,
                                             store: environment.store, session: environment.session,
                                             location: environment.location)
        self.coordinator = coordinator
        coordinator.start()
        CrashRecorder.markCarPlay("ekran startowy ustawiony")
    }

    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene,
                                  didDisconnectInterfaceController interfaceController: CPInterfaceController) {
        coordinator?.stop()
        coordinator = nil
        CrashRecorder.markCarPlay("scena rozłączona")
    }
}
