import CarPlay
import UIKit

/// Scena CarPlay. System tworzy ją dopiero wtedy, gdy aplikacja ma uprawnienie CarPlay przyznane przez Apple
/// (`com.apple.developer.carplay-driving-task`); bez niego ten kod po prostu nigdy się nie uruchamia.
/// Konfigurację sceny zwraca `AppDelegate.application(_:configurationForConnecting:options:)`.
@MainActor
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    private var coordinator: CarPlayCoordinator?

    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene,
                                  didConnect interfaceController: CPInterfaceController) {
        let environment: AppEnvironment = AppEnvironment.shared
        let coordinator = CarPlayCoordinator(interface: interfaceController, scene: templateApplicationScene,
                                             store: environment.store, session: environment.session,
                                             location: environment.location)
        self.coordinator = coordinator
        coordinator.start()
    }

    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene,
                                  didDisconnectInterfaceController interfaceController: CPInterfaceController) {
        coordinator?.stop()
        coordinator = nil
    }
}
