import SwiftUI
import ParcelAppCore

@main
struct MyMultiParcelsApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(AppEnvironment.shared.store)
                .environment(AppEnvironment.shared.pro)
                .environment(AppEnvironment.shared.router)
                .environment(AppEnvironment.shared.session)
                .environment(AppEnvironment.shared.location)
        }
    }
}
