import XCTest

/// Każdy ekran ma osobny wynik. Uruchomienie od nowa chroni następny test przed
/// pozostawionym arkuszem albo zmianą wielkości pisma w poprzednim audycie.
final class AccessibilityAuditTests: XCTestCase {
    @MainActor func testList() throws { try audit("list", "Dodaj paczkę") }
    @MainActor func testDetail() throws { try audit("detail", "Kopiuj kod") }
    @MainActor func testAccounts() throws { try audit("numbers", "Dodaj numer") }
    @MainActor func testSettings() throws { try audit("settings", "Przypomnienia o miejscu") }
    @MainActor func testPlaces() throws { try audit("settings-places", "W pobliżu punktu odbioru") }
    @MainActor func testOnboarding() throws { try audit("onboarding-places", "Odbierz paczkę po drodze") }
    @MainActor func testPaywall() throws { try audit("paywall", "Kilka numerów, jedna lista") }

    @MainActor
    private func audit(_ screen: String, _ label: String) throws {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "1", "-lang", "pl", "-screen", screen]
        app.launch()
        defer { app.terminate() }

        // DemoDirector zmienia ekran asynchronicznie. Audyt listy zamiast arkusza
        // nie może zaliczyć testu, nawet jeżeli sama lista przeszła audyt.
        let anchor = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS[c] %@", label)).firstMatch
        let ready = anchor.waitForExistence(timeout: 20)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = screen
        attachment.lifetime = .keepAlways
        add(attachment)
        guard ready else {
            XCTFail("Na ekranie \(screen) nie znaleziono elementu „\(label)”")
            return
        }

        // XCTest ma własny limit czasu na jedno wywołanie. Rozdzielamy kosztowne kontrole,
        // zachowując także wszystkie pozostałe, w tym dodane przez przyszłe wersje Xcode.
        let passes: [(String, XCUIAccessibilityAuditType)] = [
            ("contrast", .contrast),
            ("other", .all.subtracting([.dynamicType, .contrast])),
            // Ta kontrola zmienia układ ekranu. Nie mierz kontrastu w trakcie jego przywracania.
            ("Dynamic Type", .dynamicType)
        ]
        for (name, types) in passes {
            runAudit(app, types: types, context: "\(screen) · \(name)")
        }
    }

    @MainActor
    private func runAudit(_ app: XCUIApplication, types: XCUIAccessibilityAuditType, context: String) {
        for attempt in 1...2 {
            do {
                try app.performAccessibilityAudit(for: types) { issue in
                    let element = issue.element?.debugDescription.prefix(320) ?? "—"
                    print("AUDIT [\(context)] \(issue.compactDescription) | \(issue.detailedDescription) | \(element)")
                    return false // Nie ignorujemy żadnego zgłoszenia.
                }
                return
            } catch {
                let reason = error as NSError
                if attempt == 1, reason.domain == "com.apple.xcode.xctest.accessibilityAudit", reason.code == -56 {
                    print("AUDIT [\(context)] XCTest -56, ponawiam raz")
                    continue
                }
                XCTFail("AUDIT [\(context)] \(error)")
                return
            }
        }
    }
}
