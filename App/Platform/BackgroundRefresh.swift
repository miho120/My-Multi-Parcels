import Foundation
import BackgroundTasks
import ParcelAppCore

/// Odświeżanie w tle. System sam decyduje, kiedy (i czy) uruchomi zadanie — ustawiony odstęp to tylko prośba.
enum BackgroundRefresh {
    private static var bundleID: String {
        Bundle.main.bundleIdentifier ?? "com.miho120.MyMultiParcels"
    }

    static var refreshID: String { bundleID + ".refresh" }
    static var processingID: String { bundleID + ".processing" }

    /// Musi być wywołane przed końcem `didFinishLaunching`.
    static func register() {
        let scheduler = BGTaskScheduler.shared
        _ = scheduler.register(forTaskWithIdentifier: refreshID, using: nil) { task in
            handle(task)
        }
        _ = scheduler.register(forTaskWithIdentifier: processingID, using: nil) { task in
            handle(task)
        }
    }

    /// Planuje kolejne uruchomienie; `minutes == 0` wyłącza odświeżanie w tle.
    static func schedule(minutes: Int) {
        let scheduler = BGTaskScheduler.shared
        scheduler.cancel(taskRequestWithIdentifier: refreshID)
        scheduler.cancel(taskRequestWithIdentifier: processingID)
        guard minutes > 0 else { return }

        let refresh = BGAppRefreshTaskRequest(identifier: refreshID)
        refresh.earliestBeginDate = Date(timeIntervalSinceNow: TimeInterval(minutes * 60))
        try? scheduler.submit(refresh)

        let processing = BGProcessingTaskRequest(identifier: processingID)
        processing.requiresNetworkConnectivity = true
        processing.requiresExternalPower = false
        processing.earliestBeginDate = Date(timeIntervalSinceNow: TimeInterval(max(minutes, 60) * 60))
        try? scheduler.submit(processing)
    }

    private static func handle(_ task: BGTask) {
        let work = Task { @MainActor in
            let store = AppEnvironment.shared.store
            schedule(minutes: store.settings.backgroundRefreshMinutes)
            await AppEnvironment.shared.pro.refreshAccess()
            let summary = await store.refresh(reason: .background)
            task.setTaskCompleted(success: summary.failures == 0)
        }
        task.expirationHandler = {
            work.cancel()
        }
    }
}
