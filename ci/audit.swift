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
    @MainActor func testPaywall() throws { try audit("paywall", "Multi Parcels Pro") }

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

        // Domyślne kontrole Apple obejmują m.in. kontrast, obszary dotyku,
        // przycięty tekst i Dynamic Type. Każde zgłoszenie pozostaje błędem XCTest.
        try app.performAccessibilityAudit()
    }
}
