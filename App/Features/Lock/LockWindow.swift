import SwiftUI
import UIKit
import ParcelAppCore

/// Osobne okno z ekranem blokady. Leży nad wszystkim, co aplikacja pokazuje — także nad arkuszami i alertami,
/// których zwykła nakładka w widoku głównym by nie zasłoniła.
@MainActor
final class LockWindow {
    /// Jedno okno blokady na każdą scenę aplikacji — na iPadzie aplikacja może mieć kilka okien naraz.
    private var windows: [String: UIWindow] = [:]

    func show(session: AppSession, theme: ThemeMode) {
        let scenes: [UIWindowScene] = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.session.role == UISceneSession.Role.windowApplication }
        let connected: Set<String> = Set(scenes.map { $0.session.persistentIdentifier })
        // Okna zamkniętych scen nie mają już czego zasłaniać.
        for (identifier, window) in windows where !connected.contains(identifier) {
            LockWindow.discard(window)
            windows[identifier] = nil
        }
        var createdAny: Bool = false
        for scene in scenes {
            let identifier: String = scene.session.persistentIdentifier
            if let window = windows[identifier] {
                window.overrideUserInterfaceStyle = LockWindow.style(for: theme)
                continue
            }
            let host = UIHostingController(rootView: LockScreen()
                .environment(session)
                .environment(\.motionEnabled, false)
            )
            host.view.accessibilityViewIsModal = true
            let created = UIWindow(windowScene: scene)
            created.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.alert.rawValue + 1)
            created.overrideUserInterfaceStyle = LockWindow.style(for: theme)
            created.accessibilityViewIsModal = true
            created.rootViewController = host
            created.isHidden = false
            windows[identifier] = created
            createdAny = true
        }
        if createdAny {
            // Klawiatura ma własne okno ponad naszym — chowamy ją, żeby nie została nad zasłoną.
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            UIAccessibility.post(notification: .screenChanged, argument: nil)
        }
    }

    func hide() {
        guard !windows.isEmpty else { return }
        for window in windows.values {
            LockWindow.discard(window)
        }
        windows = [:]
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }

    private static func discard(_ window: UIWindow) {
        window.isHidden = true
        window.rootViewController = nil
    }

    private static func style(for theme: ThemeMode) -> UIUserInterfaceStyle {
        switch theme {
        case .system: return .unspecified
        case .light: return .light
        case .dark: return .dark
        }
    }
}
