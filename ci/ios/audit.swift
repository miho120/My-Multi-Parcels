import XCTest
import UIKit

final class AccountLogoutTests: XCTestCase {
    @MainActor func testLogoutAfterGLSError() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "1", "-lang", "pl", "-screen", "numbers-logout"]
        app.launch()
        defer { app.terminate() }

        let elements = app.descendants(matching: .any)
        func labeled(_ label: String) -> XCUIElement {
            elements.matching(NSPredicate(format: "label == %@", label)).firstMatch
        }
        XCTAssertTrue(labeled("Dodaj numer").waitForExistence(timeout: 20))
        let gls = labeled("GLS · Firma")
        for _ in 0..<3 {
            if gls.exists && gls.isHittable { break }
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(gls.isHittable)
        XCTAssertTrue((gls.value as? String)?.contains("403") == true)

        // Przesunięcie wiersza nie może samo usunąć konta.
        gls.swipeLeft()
        let swipeAction = labeled("Wyloguj")
        XCTAssertTrue(swipeAction.waitForExistence(timeout: 5))
        swipeAction.tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["Anuluj"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
        XCTAssertTrue(gls.isHittable)

        gls.tap()
        let logout = labeled("Wyloguj i usuń konto")
        XCTAssertTrue(logout.waitForExistence(timeout: 5))
        logout.tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.staticTexts["GLS · Firma"].exists)
        alert.buttons["Wyloguj"].tap()
        XCTAssertTrue(gls.waitForNonExistence(timeout: 5))
        // Zniknięcie procesu aplikacji też spełnia waitForNonExistence.
        XCTAssertEqual(app.state, .runningForeground)
        XCTAssertTrue(labeled("DHL · Firma").isHittable)
        // Sprawdź, że po animacji wylogowania lista nadal odpowiada.
        let add = labeled("Dodaj przewoźnika · Firma")
        if !add.isHittable { app.swipeUp(velocity: .slow) }
        add.tap()
        XCTAssertTrue(labeled("GLS").waitForExistence(timeout: 5))
        XCTAssertEqual(app.state, .runningForeground)
    }
}

/// Gesty listy paczek i przewijanie szczegółów otwartej przesyłki.
final class ParcelScrollTests: XCTestCase {
    @MainActor func testDetailStaysInPlaceHorizontallyDuringPullAndScroll() {
        // Na iPadzie panel listy może leżeć nad szczegółami i przejąć gest.
        checkDetailScroll(screen: UIDevice.current.userInterfaceIdiom == .pad ? "detail-wide" : "detail")
    }

    @MainActor func testLongProfileDoesNotWidenManualParcelDetails() {
        checkDetailScroll(screen: "detail-long-profile")
    }

    @MainActor private func checkDetailScroll(screen: String) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "1", "-lang", "pl", "-screen", screen, "-auditDetailScroll"]
        app.launch()
        defer { app.terminate() }
        let detail = app.scrollViews.matching(NSPredicate(format: "identifier BEGINSWITH 'detailScroll-'")).firstMatch
        XCTAssertTrue(detail.waitForExistence(timeout: 20))
        if screen != "detail-long-profile" {
            let copy = app.buttons.matching(NSPredicate(format: "label == %@", "Kopiuj kod")).firstMatch
            XCTAssertTrue(copy.waitForExistence(timeout: 10))
        }
        let origin = detail.coordinate(withNormalizedOffset: CGVector(dx: 0.34, dy: 0.24))
        let distance = min(detail.frame.width * 0.4, 160)
        let right = origin.withOffset(CGVector(dx: distance, dy: 0))
        right.press(forDuration: 0.05, thenDragTo: origin, withVelocity: .slow, thenHoldForDuration: 0.2)
        // Na iPhonie poziomy ruch w prawo cofa do listy także ze środka ekranu.
        // Przesunięcie w prawo sprawdzamy tam przy pociągnięciu w dół.
        if UIDevice.current.userInterfaceIdiom == .pad {
            origin.press(forDuration: 0.05, thenDragTo: right, withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        print("SCROLL \(screen) horizontal \(detail.identifier)")
        XCTAssertEqual(detail.identifier, "detailScroll-false-false-false")
        // Pociągnięcie po skosie, potem przewinięcie w górę z przeciwną składową poziomą.
        let end = origin.withOffset(CGVector(dx: distance, dy: 210))
        origin.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
        print("SCROLL \(screen) pull \(detail.identifier)")
        XCTAssertEqual(detail.identifier, "detailScroll-false-true-false")
        // Drugi gest również zaczynamy w nagłówku, poza interaktywną mapą trasy.
        let start = detail.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.25))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: -100, dy: -140)),
                    withVelocity: .slow, thenHoldForDuration: 0.2)
        print("SCROLL \(screen) drag \(detail.identifier)")
        XCTAssertEqual(detail.identifier, "detailScroll-false-true-true")
    }

    @MainActor func testPocztexBarcodeExpandsAlongsideThePIN() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "1", "-lang", "pl", "-screen", "detail-pocztex"]
        app.launch()
        defer { app.terminate() }
        let preview = app.buttons["pickupBarcode"]
        XCTAssertTrue(preview.waitForExistence(timeout: 20))
        XCTAssertTrue(preview.isHittable)
        let width = preview.frame.width
        let card = XCTAttachment(screenshot: app.screenshot())
        card.name = "Pocztex"
        card.lifetime = .keepAlways
        add(card)
        preview.tap()
        let full = app.descendants(matching: .any)["fullPickupBarcode"]
        XCTAssertTrue(full.waitForExistence(timeout: 10))
        XCTAssertGreaterThan(full.frame.width, width)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == %@", "001234")).firstMatch.exists)
        let enlarged = XCTAttachment(screenshot: app.screenshot())
        enlarged.name = "Pocztex-full"
        enlarged.lifetime = .keepAlways
        add(enlarged)
    }

    @MainActor func testSharedCompartmentKeepsBothParcelsAccessible() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "1", "-lang", "pl", "-screen", "list-multi"]
        app.launch()
        defer { app.terminate() }
        let rows = app.buttons.matching(NSPredicate(format: "value CONTAINS %@", "Multiskrytka · 2 paczki"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 20))
        XCTAssertEqual(rows.count, 2)
        let first = rows.element(boundBy: 0)
        let second = rows.element(boundBy: 1)
        XCTAssertTrue(first.isHittable && second.isHittable)
        XCTAssertNotEqual(first.label, second.label)
        XCTAssertLessThanOrEqual(first.frame.maxY, second.frame.minY + 1)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Multiskrytka"
        shot.lifetime = .keepAlways
        add(shot)
        second.tap()
        let badge = app.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS %@", "Multiskrytka · 2 paczki")).firstMatch
        XCTAssertTrue(badge.waitForExistence(timeout: 10))
    }

    @MainActor func testFiltersScrollWithParcelsAndSearchStaysStillOnSlowReturn() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "1", "-lang", "pl", "-screen", "list"]
        app.launch()
        defer { app.terminate() }

        let elements = app.descendants(matching: .any)
        let tab = elements.matching(NSPredicate(format: "label == %@", "Odbierane")).firstMatch
        let scope = elements.matching(NSPredicate(format: "label == %@", "Aktywne")).firstMatch
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        let row = elements.matching(NSPredicate(format: "label CONTAINS[c] %@", isPad ? "Zalando" : "Vinted")).firstMatch
        let search = app.searchFields.firstMatch
        // Powolny gest na wierszu paczki może otworzyć jego menu kontekstowe na iPadzie.
        let group = app.buttons.matching(NSPredicate(format: "label == %@", "Wymaga uwagi")).firstMatch
        for item in [tab, scope, row, search, group] {
            XCTAssertTrue(item.waitForExistence(timeout: 20))
            XCTAssertTrue(item.isHittable)
        }
        let tabFrame = tab.frame
        let scopeFrame = scope.frame
        let filterHeight = scopeFrame.maxY - tabFrame.minY
        let searchY = search.frame.midY
        let rowY = row.frame.midY
        let origin = app.coordinate(withNormalizedOffset: .zero)
        // Po pierwszym geście nagłówek grupy może już leżeć pod paskiem nawigacji.
        let start = origin.withOffset(CGVector(dx: group.frame.midX, dy: group.frame.midY))
        let distances = isPad ? [-1, 1] : [-160, 66, 60, 32, 48]
        for (index, distance) in distances.enumerated() {
            if isPad {
                // W pływającym pasku bocznym przytrzymanie przesuwa cały panel.
                // Zwykły gest przewijania kierujemy do wiersza w środku listy.
                for _ in 0..<2 {
                    if distance < 0 {
                        row.swipeUp(velocity: .slow)
                        if rowY - row.frame.midY >= filterHeight { break }
                    } else {
                        row.swipeDown(velocity: .slow)
                        if rowY - row.frame.midY <= 2 { break }
                    }
                }
            } else {
                let end = start.withOffset(CGVector(dx: 0, dy: CGFloat(distance)))
                start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
            }
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "scroll-\(index)"
            shot.lifetime = .keepAlways
            add(shot)
            let offset = rowY - row.frame.midY
            print("SCROLL \(index) · search \(search.frame.midY) · offset \(offset)")
            XCTAssertTrue(search.isHittable)
            XCTAssertEqual(search.frame.midY, searchY, accuracy: 1)
            if index == 0 {
                XCTAssertGreaterThanOrEqual(offset, filterHeight)
                // List może usunąć niewidoczny wiersz z drzewa dostępności.
                for control in [tab, scope] where control.exists {
                    XCTAssertLessThanOrEqual(control.frame.maxY, tabFrame.minY + 1)
                }
            } else if offset > 2 && offset < scopeFrame.minY - tabFrame.minY {
                // Gdy cały przycisk znów widać, ma wracać w tym samym tempie co paczki.
                XCTAssertTrue(scope.isHittable)
                XCTAssertEqual(scope.frame.midY, scopeFrame.midY - offset, accuracy: 2)
            }
        }
        XCTAssertTrue(tab.isHittable)
        XCTAssertTrue(scope.isHittable)
        XCTAssertEqual(tab.frame.midY, tabFrame.midY, accuracy: 2)
        XCTAssertEqual(scope.frame.midY, scopeFrame.midY, accuracy: 2)
        XCTAssertEqual(row.frame.midY, rowY, accuracy: 2)
    }
}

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

    @MainActor func testAPIKeyVisibilityPreservesEditingAndMasksOnSave() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "1", "-lang", "pl", "-screen", "api-keys"]
        app.launch()
        defer { app.terminate() }

        let masked = app.secureTextFields["DHL-API-Key"]
        let visible = app.textFields["DHL-API-Key"]
        let reveal = app.buttons["Pokaż DHL-API-Key"]
        XCTAssertTrue(masked.waitForExistence(timeout: 20))
        XCTAssertTrue(reveal.isHittable)
        masked.tap()
        masked.typeText("demo123")
        reveal.tap()
        XCTAssertTrue(visible.waitForExistence(timeout: 5))
        XCTAssertEqual(visible.value as? String, "demo123")
        app.buttons["Ukryj DHL-API-Key"].tap()
        XCTAssertTrue(masked.waitForExistence(timeout: 5))
        // Bez ponownego dotknięcia pola klawiatura i kursor powinny nadal być na miejscu.
        masked.typeText("4")
        reveal.tap()
        XCTAssertTrue(visible.waitForExistence(timeout: 5))
        XCTAssertEqual(visible.value as? String, "demo1234")
        visible.typeText("\n")

        let save = app.buttons["Zapisz klucze"]
        for _ in 0..<4 {
            if save.exists && save.isHittable { break }
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(save.isHittable)
        save.tap()
        for _ in 0..<4 {
            if masked.exists && masked.isHittable { break }
            app.swipeDown(velocity: .slow)
        }
        XCTAssertTrue(masked.isHittable)
        XCTAssertTrue(reveal.isHittable)
    }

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
