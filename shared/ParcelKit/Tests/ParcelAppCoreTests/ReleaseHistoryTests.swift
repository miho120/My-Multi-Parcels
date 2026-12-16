import ParcelKit
import Testing
@testable import ParcelAppCore

@Suite struct ReleaseHistoryTests {
    private func plan(_ current: String, _ previous: String?, didOnboard: Bool = true,
                      platform: ReleasePlatform = .ios, language: AppLanguage = .pl) -> ReleasePlan {
        let data = ["2.0", "1.0", "1.10", "1.9.1", "1.9"].map { version in
            CatalogRelease(version: version, platforms: version == "1.9.1" ? [.ios] : [.ios, .android],
                           icons: [.improvement], notes: ["pl": ["PL"], "en": ["EN"]])
        }
        return ReleaseHistory.plan(currentVersion: current, lastSeenVersion: previous, wasOnboarded: didOnboard,
                                   platform: platform, language: language, catalog: data)
    }

    @Test func firstInstallIsSilentButMenuWorks() {
        let first = plan("1.10", nil, didOnboard: false)
        #expect(first.updates.isEmpty)
        #expect(first.versionToRemember == "1.10")
        #expect(first.all.map(\.version) == ["1.10", "1.9.1", "1.9", "1.0"])
        #expect(plan("1.10", first.versionToRemember).updates.isEmpty)
    }

    @Test func skippedReleasesUseNumericOrderAndOnlyTheCurrentPlatform() {
        let ios = plan("1.10", "1.9")
        #expect(ios.updates.map(\.version) == ["1.10", "1.9.1"])
        #expect(ios.versionToRemember == "1.10")
        #expect(plan("1.10", "1.9", platform: .android).updates.map(\.version) == ["1.10"])
        #expect(plan("1.10", "1.9", language: .uk).updates.first?.items == ["EN"])
        #expect(plan("1.10", "1.9", language: .uk).updates.first?.icons == [.improvement])
    }

    @Test func repeatedBuildAndDowngradeNeverShowOrResetHistory() {
        for previous in ["1.10", "1.10.0", "2.0"] {
            let history = plan("1.10", previous)
            #expect(history.updates.isEmpty)
            #expect(history.versionToRemember == nil)
        }
        #expect(plan("1.10", "not-a-version").updates.isEmpty)
        #expect(plan("1.10.1.45", "1.0").versionToRemember == nil)
        #expect(plan("1.10", "1.9", didOnboard: false).updates.isEmpty)
    }

    @Test func allSupportedLanguagesIncludeTheFirstPostLaunchUpdate() {
        for language in AppLanguage.allCases {
            for platform in [ReleasePlatform.ios, .android] {
                let history = ReleaseHistory.plan(currentVersion: "1.0.1", lastSeenVersion: nil, wasOnboarded: true,
                                                  platform: platform, language: language, catalog: ReleaseHistory.releases)
                #expect(history.all.map(\.version) == ["1.0.1", "1.0"])
                #expect(history.updates.map(\.version) == ["1.0.1"])
                #expect(history.updates.first?.items.count == 4)
                #expect(history.updates.first?.icons == [.parcel, .improvement, .scan, .courier])
                #expect(history.all.last?.icons == [.account, .reminder])
                #expect(history.all.allSatisfy { $0.items.count == $0.icons.count })
            }
        }
    }
}
