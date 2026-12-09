import SwiftUI
import UIKit
import ParcelAppCore

/// Osobne okno z ekranem blokady. Leży nad wszystkim, co aplikacja pokazuje — także nad arkuszami i alertami,
/// których zwykła nakładka w widoku głównym by nie zasłoniła.
@MainActor
final class LockWindow {
    private var window: UIWindow?

    func show(session: AppSession, theme: ThemeMode) {
        if let window {
            window.overrideUserInterfaceStyle = LockWindow.style(for: theme)
            return
        }
        let scenes: [UIWindowScene] = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.session.role == UISceneSession.Role.windowApplication }) else { return }
        // Klawiatura ma własne okno ponad naszym — chowamy ją, żeby nie została nad zasłoną.
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        let host = UIHostingController(rootView: LockScreen().environment(session))
        host.view.accessibilityViewIsModal = true
        let created = UIWindow(windowScene: scene)
        created.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.alert.rawValue + 1)
        created.overrideUserInterfaceStyle = LockWindow.style(for: theme)
        created.rootViewController = host
        created.isHidden = false
        window = created
    }

    func hide() {
        guard let window else { return }
        window.isHidden = true
        window.rootViewController = nil
        self.window = nil
    }

    private static func style(for theme: ThemeMode) -> UIUserInterfaceStyle {
        switch theme {
        case .system: return .unspecified
        case .light: return .light
        case .dark: return .dark
        }
    }
}
