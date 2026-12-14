import Foundation
import Observation
import ParcelAppCore

/// Wersja dotyczy tej instalacji. Dla każdej sceny korzystamy z tej samej rezerwacji arkusza.
@MainActor
@Observable
final class AppUpdates {
    private static let key = "lastSeenMarketingVersion"
    private let defaults: UserDefaults
    private let currentVersion: String
    private let wasOnboarded: Bool
    private var pendingVersion: String?
    private(set) var presentingScene: UUID?

    init(currentVersion: String, wasOnboarded: Bool, isDemo: Bool, defaults: UserDefaults = .standard) {
        self.currentVersion = currentVersion
        self.wasOnboarded = wasOnboarded
        self.defaults = defaults
        guard !isDemo else { return }
        let plan = history
        pendingVersion = plan.versionToRemember
        // Także gdy użytkownik przerwie pierwsze uruchomienie w połowie samouczka.
        if plan.updates.isEmpty { markRead() }
    }

    /// Odczyt przy prezentacji uwzględnia zmianę języka w trakcie sesji.
    var history: ReleasePlan {
        ReleaseHistory.plan(currentVersion: currentVersion, lastSeenVersion: defaults.string(forKey: Self.key),
                            wasOnboarded: wasOnboarded, platform: .ios)
    }

    var canPresent: Bool { pendingVersion != nil && presentingScene == nil }

    func reserve(for scene: UUID) -> [AppRelease]? {
        guard canPresent else { return nil }
        let releases = history.updates
        guard !releases.isEmpty else { return nil }
        presentingScene = scene
        return releases
    }

    func markRead() {
        guard let pendingVersion else { return }
        defaults.set(pendingVersion, forKey: Self.key)
        self.pendingVersion = nil
    }

    func finish(in scene: UUID) {
        if presentingScene == scene { presentingScene = nil }
    }
}
