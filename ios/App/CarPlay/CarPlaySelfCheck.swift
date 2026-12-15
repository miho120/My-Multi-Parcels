import CarPlay
import UIKit
import ParcelAppCore

/// Atrapa ekranu samochodu do próby w symulatorze. Trzyma stos szablonów tak jak `CPInterfaceController`
/// i zapisuje każde złamanie zasad kategorii „driving task” — na prawdziwym ekranie kończy się ono wyjątkiem.
@MainActor
final class CarPlayRehearsal: CarPlayInterface {
    weak var eventDelegate: (any CPInterfaceControllerDelegate)?
    private(set) var stack: [CPTemplate] = []
    private(set) var modal: CPTemplate?
    private(set) var problems: [String] = []
    /// Lista i jedna karta — tyle mieści się w kategorii w iOS 26.3 i starszych.
    private let maxDepth: Int = 2

    func showRoot(_ template: CPTemplate, completion: @escaping @MainActor (Bool, String?) -> Void) {
        if !isAllowedOnStack(template) {
            problems.append("ekran startowy: szablon \(type(of: template)) nie jest dozwolony w kategorii")
        }
        stack = [template]
        completion(true, nil)
    }

    func push(_ template: CPTemplate, completion: @escaping @MainActor (Bool) -> Void) {
        if !isAllowedOnStack(template) {
            problems.append("stos: szablon \(type(of: template)) nie jest dozwolony w kategorii")
        }
        if stack.count >= maxDepth {
            problems.append("stos: poziom \(stack.count + 1), a kategoria pozwala na \(maxDepth)")
        }
        if modal != nil {
            problems.append("stos: karta wsuwana przy otwartym oknie potwierdzenia")
        }
        stack.append(template)
        completion(true)
    }

    func present(_ template: CPTemplate, completion: @escaping @MainActor () -> Void) {
        if !(template is CPAlertTemplate || template is CPActionSheetTemplate) {
            problems.append("okno: szablon \(type(of: template)) nie może być pokazany modalnie")
        }
        if modal != nil {
            problems.append("okno: drugie okno przy już otwartym")
        }
        if let alert = template as? CPAlertTemplate, alert.actions.count > CPAlertTemplate.maximumActionCount {
            problems.append("okno: \(alert.actions.count) przyciski, a system pozwala na \(CPAlertTemplate.maximumActionCount)")
        }
        modal = template
        completion()
    }

    func dismissModal() {
        guard let template = modal else { return }
        modal = nil
        eventDelegate?.templateDidDisappear?(template, animated: false)
    }

    func popToRoot() {
        while stack.count > 1 {
            pop()
        }
    }

    /// Kierowca wraca do listy: karta znika, lista pojawia się z powrotem.
    func pop() {
        guard stack.count > 1, let template = stack.popLast() else { return }
        eventDelegate?.templateDidDisappear?(template, animated: false)
        if let below = stack.last {
            eventDelegate?.templateWillAppear?(below, animated: false)
        }
    }

    private func isAllowedOnStack(_ template: CPTemplate) -> Bool {
        template is CPListTemplate || template is CPInformationTemplate || template is CPGridTemplate
            || template is CPTabBarTemplate || template is CPPointOfInterestTemplate
    }
}

/// Próba ekranu samochodu bez samochodu (tryb demo, symulator w CI).
///
/// Sprawdza to, co da się sprawdzić poza CarPlay: czy system znajdzie scenę i delegata po nazwach z manifestu
/// scen oraz czy ekran — lista, karta każdej paczki demo i okno potwierdzenia — składa się z prawdziwych
/// szablonów CarPlay bez wyjątku i w zgodzie z zasadami kategorii. Wynik trafia do pliku
/// `Library/Caches/carplay-check.txt`; skrypt CI uznaje próbę za udaną, gdy plik kończy się linią `KONIEC`
/// i nie ma w nim linii `FAIL`.
@MainActor
enum CarPlaySelfCheck {
    static let fileName: String = "carplay-check.txt"
    private static var lines: [String] = []

    static func run(environment: AppEnvironment) {
        lines = ["START"]
        save()
        checkManifest()
        checkConfiguration()
        checkLocationPolicy()
        checkScreen(environment)
        lines.append("KONIEC")
        save()
    }

    private static func note(_ ok: Bool, _ text: String) {
        lines.append("\(ok ? "OK" : "FAIL") \(text)")
        // Zapis po każdym kroku: gdy następny wywróci aplikację, w pliku widać, na którym stanęło.
        save()
    }

    private static func save() {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }
        try? Data(lines.joined(separator: "\n").utf8)
            .write(to: caches.appendingPathComponent(fileName), options: [.atomic])
    }

    /// Wpis sceny samochodu w Info.plist zbudowanej aplikacji.
    private static func checkManifest() {
        let manifest: [String: Any]? = Bundle.main.object(forInfoDictionaryKey: "UIApplicationSceneManifest") as? [String: Any]
        note(manifest?["UIApplicationSupportsMultipleScenes"] as? Bool == true, "manifest: aplikacja obsługuje wiele scen")
        let configurations: [String: Any]? = manifest?["UISceneConfigurations"] as? [String: Any]
        let entries: [[String: Any]] = configurations?["CPTemplateApplicationSceneSessionRoleApplication"] as? [[String: Any]] ?? []
        note(entries.count == 1, "manifest: jeden wpis sceny samochodu (jest: \(entries.count))")
        let sceneName: String = entries.first?["UISceneClassName"] as? String ?? ""
        let delegateName: String = entries.first?["UISceneDelegateClassName"] as? String ?? ""
        let sceneClass: AnyClass? = NSClassFromString(sceneName)
        let delegateClass: AnyClass? = NSClassFromString(delegateName)
        note(sceneClass == CPTemplateApplicationScene.self, "manifest: klasa sceny „\(sceneName)” istnieje")
        note(delegateClass == CarPlaySceneDelegate.self, "manifest: klasa delegata „\(delegateName)” istnieje")
    }

    /// To, co zobaczy system, gdy poprosi o konfigurację sceny samochodu.
    private static func checkConfiguration() {
        let role: UISceneSession.Role = .carTemplateApplication
        let declared = UISceneConfiguration(name: CarPlaySceneDelegate.configurationName, sessionRole: role)
        note(declared.sceneClass == CPTemplateApplicationScene.self, "system czyta z manifestu klasę sceny")
        note(declared.delegateClass == CarPlaySceneDelegate.self, "system czyta z manifestu klasę delegata")
        let returned: UISceneConfiguration = CarPlaySceneDelegate.sceneConfiguration(role: role)
        note(returned.sceneClass == CPTemplateApplicationScene.self && returned.delegateClass == CarPlaySceneDelegate.self,
             "AppDelegate zwraca scenę i delegata CarPlay")
        note(CarPlaySceneDelegate.conforms(to: CPTemplateApplicationSceneDelegate.self),
             "delegat spełnia protokół sceny samochodu")
        let connect: Selector = NSSelectorFromString("templateApplicationScene:didConnectInterfaceController:")
        let disconnect: Selector = NSSelectorFromString("templateApplicationScene:didDisconnectInterfaceController:")
        note(CarPlaySceneDelegate.instancesRespond(to: connect), "delegat przyjmuje połączenie ekranu samochodu")
        note(CarPlaySceneDelegate.instancesRespond(to: disconnect), "delegat przyjmuje rozłączenie ekranu samochodu")
    }

    /// Same decyzje ekranu, bez GPS, pytania o zgodę i wywołań przewoźnika.
    private static func checkLocationPolicy() {
        let blocked: [LocationService.Access] = [.undetermined, .denied, .restricted]
        note(blocked.allSatisfy { CarPlayCoordinator.locationBlock(access: $0, precise: true, locked: false) != nil },
             "lokalizacja: brak zgody kończy próbę bez czekania na telefon")
        let denied = CarPlayCoordinator.locationBlock(access: .denied, precise: false, locked: false)
        note(denied != CarPlayCoordinator.locationBlock(access: .allowed, precise: false, locked: false) &&
             denied != CarPlayCoordinator.locationBlock(access: .undetermined, precise: false, locked: false),
             "lokalizacja: odmowa dostępu ma osobną wskazówkę")
        note(CarPlayCoordinator.locationBlock(access: .allowed, precise: false, locked: false) != nil &&
             CarPlayCoordinator.locationBlock(access: .allowed, precise: true, locked: true) != nil &&
             CarPlayCoordinator.locationBlock(access: .allowed, precise: true, locked: false) == nil,
             "lokalizacja: wymagana dokładna lokalizacja i odblokowana aplikacja")
        let unavailable = CarPlayCoordinator.locationFailure(for: .noFix)
        note(unavailable != nil && unavailable != ProximityVerdict.noFix.message &&
             unavailable == CarPlayCoordinator.locationFailure(for: .stale) && unavailable != ProximityVerdict.stale.message,
             "lokalizacja: koniec oczekiwania na brakujący lub nieaktualny odczyt")
        note(CarPlayCoordinator.locationFailure(for: .tooFar(distance: 200)) != nil &&
             CarPlayCoordinator.locationFailure(for: .inaccurate(accuracy: 150)) != nil &&
             CarPlayCoordinator.locationFailure(for: .near(distance: 10)) == nil,
             "lokalizacja: wymagana wystarczająca dokładność i bliskość automatu")
    }

    /// Cały ekran na atrapie: start, lista, karta każdej paczki i okno potwierdzenia otwarcia skrytki.
    private static func checkScreen(_ environment: AppEnvironment) {
        let rehearsal = CarPlayRehearsal()
        let coordinator = CarPlayCoordinator(interface: rehearsal, scene: nil, store: environment.store,
                                             session: environment.session, location: environment.location)
        coordinator.start()
        guard let list = rehearsal.stack.first as? CPListTemplate, rehearsal.stack.count == 1 else {
            note(false, "ekran startowy: na stosie nie ma samej listy")
            coordinator.stop()
            return
        }
        let items: [CPListItem] = list.sections.flatMap { section in
            section.items.compactMap { $0 as? CPListItem }
        }
        note(!items.isEmpty, "lista: sekcje \(list.sections.count), wiersze \(items.count)")
        let headers: [String] = list.sections.map { $0.header ?? "(bez nagłówka)" }
        note(true, "sekcje: \(headers.joined(separator: ", ")); limity systemu: sekcje "
            + "\(CPListTemplate.maximumSectionCount), wiersze \(CPListTemplate.maximumItemCount)")
        // Przy kilku numerach wiersz zaczyna się od nazwy numeru, do którego należy paczka.
        let samples: [String] = items.prefix(3).map { "\($0.text ?? "?") | \($0.detailText ?? "")" }
        note(true, "pierwsze wiersze: \(samples.joined(separator: " ;; "))")
        // Lista w aucie ma pokazywać także paczki w drodze i w doręczeniu, nie tylko te do odbioru.
        let expected: Int = min(environment.store.carPlayContent(maxRows: .max, maxSections: .max).rowCount,
                                max(1, CPListTemplate.maximumItemCount))
        note(items.count == expected, "na liście są wszystkie aktywne paczki, które się mieszczą: \(items.count) z \(expected)")
        var cards: Int = 0
        var confirmations: Int = 0
        for item in items {
            item.handler?(item, {})
            guard rehearsal.stack.count == 2, let card = rehearsal.stack.last as? CPInformationTemplate else {
                note(false, "karta paczki „\(item.text ?? "?")” nie weszła na stos")
                continue
            }
            if card.items.isEmpty {
                note(false, "karta paczki „\(item.text ?? "?")” jest pusta")
            }
            cards += 1
            if coordinator.rehearseConfirmation() {
                if rehearsal.modal is CPAlertTemplate {
                    confirmations += 1
                } else {
                    note(false, "okno potwierdzenia dla „\(item.text ?? "?")” nie zostało pokazane")
                }
                rehearsal.dismissModal()
            }
            rehearsal.pop()
            if rehearsal.stack.count != 1 {
                note(false, "po powrocie z karty na stosie nie została sama lista")
            }
        }
        note(cards == items.count, "karty paczek: \(cards) z \(items.count), okna potwierdzenia: \(confirmations)")
        note(rehearsal.problems.isEmpty, "zasady kategorii: "
             + (rehearsal.problems.isEmpty ? "bez naruszeń" : rehearsal.problems.joined(separator: "; ")))
        coordinator.stop()
    }
}
