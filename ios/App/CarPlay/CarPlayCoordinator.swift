import CarPlay
import Observation
import UIKit
import ParcelKit
import ParcelAppCore

/// Ekran samochodu: paczki do odbioru, karta paczki, „Prowadź do punktu” i zdalne otwarcie skrytki.
///
/// Treść układa `CarPlayModel` z pakietu (ma testy); tutaj powstają z niej tylko szablony CarPlay.
/// Otwieranie skrytki idzie tą samą drogą co w telefonie (`RemoteOpenFlow`): wymaga odblokowanej aplikacji,
/// wyraźnego potwierdzenia i prawdziwej pozycji telefonu najwyżej 100 m od automatu.
///
/// Zasady kategorii „driving task” (CarPlay Developer Guide), których pilnuje ten plik:
/// - tylko szablony dozwolone w kategorii: lista, karta informacji, okno potwierdzenia;
/// - najwyżej dwa poziomy na stosie (lista i karta) — trzeci kończy się wyjątkiem w iOS 26.3 i starszych;
/// - naraz jedno okno modalne;
/// - dane odświeżają się na żądanie albo przy powrocie do listy, nigdy częściej niż co 10 s (pilnuje tego magazyn).
@MainActor
final class CarPlayCoordinator: NSObject, CPInterfaceControllerDelegate {
    private let interface: any CarPlayInterface
    private weak var scene: CPTemplateApplicationScene?
    private let store: AppStore
    private let session: AppSession
    private let location: LocationService

    private var isActive: Bool = false
    private var isRefreshing: Bool = false
    private var observation: Int = 0
    private var listTemplate: CPListTemplate?
    private var refreshButton: CPBarButton?
    /// Karta jest właśnie wsuwana na stos — drugie wsunięcie w tym czasie przekroczyłoby limit poziomów.
    private var isPushing: Bool = false
    /// Okno potwierdzenia jest właśnie pokazywane.
    private var isPresenting: Bool = false
    private var detailTemplate: CPInformationTemplate?
    private var detailID: String?
    /// Trwające otwieranie skrytki na karcie paczki.
    private var flow: RemoteOpenFlow?
    /// Anulujemy tylko oczekiwanie na pozycję. Po wysłaniu polecenia nadal pilnujemy drzwiczek.
    private var locationTask: Task<Void, Never>?
    private var reopenNote: String?
    /// Otwieranie, od którego kierowca odszedł w trakcie — trzymane, żeby dokończyło sprawdzanie zamknięcia.
    private var detachedFlow: RemoteOpenFlow?
    /// Komunikat zamiast karty paczki (np. „nie da się teraz otworzyć”).
    private var message: String?
    /// Pierwsze narysowanie listy trafia do kroków ekranu samochodu w „Dzienniku”.
    private var didNoteList: Bool = false

    init(interface: any CarPlayInterface, scene: CPTemplateApplicationScene?, store: AppStore, session: AppSession,
         location: LocationService) {
        self.interface = interface
        self.scene = scene
        self.store = store
        self.session = session
        self.location = location
        super.init()
    }

    // MARK: Cykl życia

    func start() {
        isActive = true
        interface.eventDelegate = self
        let template = CPListTemplate(title: L("Paczki"), sections: [])
        let button: CPBarButton
        if let image = UIImage(systemName: "arrow.clockwise") {
            button = CPBarButton(image: image) { [weak self] _ in
                self?.refresh(reason: .manual)
            }
        } else {
            button = CPBarButton(title: CarPlayModel.refreshTitle) { [weak self] _ in
                self?.refresh(reason: .manual)
            }
        }
        template.trailingNavigationBarButtons = [button]
        refreshButton = button
        listTemplate = template
        interface.showRoot(template) { success, problem in
            CrashRecorder.markCarPlay(success ? "system przyjął ekran startowy"
                                              : "system odrzucił ekran startowy: \(problem ?? "bez opisu")")
        }
        observe()
        refresh(reason: .appOpened)
    }

    func stop() {
        isActive = false
        leaveDetail()
        listTemplate = nil
        refreshButton = nil
    }

    /// Rysuje ekran i zapisuje się na zmiany danych, z których skorzystał: paczki, blokada, język, etap otwierania.
    private func observe() {
        guard isActive else { return }
        // Każde wywołanie zaczyna nową obserwację i unieważnia poprzednią — inaczej rysowań przybywałoby z każdą kartą.
        observation += 1
        let token: Int = observation
        withObservationTracking {
            render()
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let coordinator = self, coordinator.observation == token else { return }
                coordinator.observe()
            }
        }
    }

    private func render() {
        renderList()
        renderDetail()
    }

    private func refresh(reason: RefreshReason) {
        guard isActive, !isRefreshing, !store.isDemo else { return }
        isRefreshing = true
        renderList()
        Task { @MainActor in
            // Magazyn sam pilnuje odstępów: 10 s po naciśnięciu „Odśwież”, minuta przy powrocie do listy.
            await AppEnvironment.shared.pro.refreshAccess()
            _ = await store.refresh(reason: reason)
            isRefreshing = false
            renderList()
        }
    }

    // MARK: Lista

    private func renderList() {
        guard let template = listTemplate else { return }
        refreshButton?.isEnabled = !isRefreshing
        // Ile wierszy i sekcji mieści ekran samochodu, mówi system; model sam układa pod to listę.
        let rowLimit: Int = max(1, CPListTemplate.maximumItemCount)
        let sectionLimit: Int = max(1, CPListTemplate.maximumSectionCount)
        // Gdzie przy wierszu stoi logo przewoźnika, tam w tekście jego nazwa ustępuje adresowi punktu odbioru.
        let iconCarriers: Set<Carrier> = Set(Carrier.allCases.filter { CarrierIcon.image(for: $0) != nil })
        let content: CarPlayContent = store.carPlayContent(iconCarriers: iconCarriers, maxRows: rowLimit,
                                                           maxSections: sectionLimit)
        template.emptyViewTitleVariants = [content.emptyTitle]
        template.emptyViewSubtitleVariants = [isRefreshing ? L("Sprawdzam paczki…") : content.emptySubtitle]
        let sections: [CPListSection] = content.sections.map { section in
            let items: [any CPListTemplateItem] = section.rows.map { row in
                listItem(row)
            }
            let header: String? = section.title.isEmpty ? nil : section.title
            return CPListSection(items: items, header: header, sectionIndexTitle: nil)
        }
        template.updateSections(sections)
        if !didNoteList {
            didNoteList = true
            CrashRecorder.markCarPlay("lista narysowana: sekcje \(sections.count), wiersze \(content.rowCount), "
                + "limity systemu: \(sectionLimit) i \(rowLimit)")
        }
    }

    private func listItem(_ row: CarPlayRow) -> CPListItem {
        let item = CPListItem(text: row.title, detailText: row.detail, image: image(for: row),
                              accessoryImage: nil, accessoryType: .disclosureIndicator)
        let id: String = row.id
        item.handler = { [weak self] _, completion in
            self?.showDetail(id)
            completion()
        }
        return item
    }

    /// Znak przewoźnika, a gdy użytkownik wyłączył logo — symbol etapu paczki.
    private func image(for row: CarPlayRow) -> UIImage? {
        if let icon = CarrierIcon.image(for: row.carrier) {
            return icon
        }
        switch row.status {
        case .readyForPickup: return UIImage(systemName: "shippingbox.fill")
        case .outForDelivery: return UIImage(systemName: "box.truck.fill")
        case .delivered: return UIImage(systemName: "checkmark.circle.fill")
        case .exception: return UIImage(systemName: "exclamationmark.triangle.fill")
        default: return UIImage(systemName: "shippingbox")
        }
    }

    // MARK: Karta paczki

    private func showDetail(_ id: String) {
        // Na stosie mieszczą się dwa poziomy: lista i jedna karta. Drugi wybór, zanim pierwsza karta się wsunie
        // (pokrętło, szybkie podwójne dotknięcie), nie może dołożyć trzeciego.
        guard !isPushing, interface.stack.count <= 1 else { return }
        guard let detail = store.carPlayDetail(for: id, isLocked: session.lock.isLocked) else { return }
        leaveDetail()
        let template = CPInformationTemplate(title: detail.title, layout: .leading, items: items(for: detail),
                                             actions: actions(for: detail))
        detailTemplate = template
        detailID = id
        isPushing = true
        interface.push(template) { [weak self] success in
            self?.pushFinished(id: id, success: success)
        }
        // Karta czyta dane dopiero teraz — trzeba zapisać się także na ich zmiany.
        observe()
    }

    private func pushFinished(id: String, success: Bool) {
        isPushing = false
        // System odmówił pokazania karty — stan wraca do samej listy.
        if !success, detailID == id {
            leaveDetail()
        }
    }

    private func renderDetail() {
        guard let template = detailTemplate, let id = detailID else { return }
        // Po przyjęciu polecenia przez InPost znamy również pozostałe paczki z tej samej skrytki.
        // Powrót przez dowolną z nich wznawia obsługę drzwiczek, bez drugiego polecenia.
        if flow == nil, !session.lock.isLocked, let active = detachedFlow, active.covers(id),
           active.blocksDismissal || active.phase == .notClosed {
            flow = active
            detachedFlow = nil
        }
        if locationTask != nil, let flow {
            if let reason = locationBlock {
                locationFailed(reason, for: flow)
            } else if flow.phase != .ready && flow.phase != .open && flow.phase != .notClosed {
                cancelLocationCheck()
            }
        }
        // Odbiór można oznaczyć na telefonie, gdy karta w samochodzie jest już otwarta.
        // Przerywamy oczekiwanie na GPS, ale nie obsługę drzwiczek po wysłaniu polecenia.
        if store.tracked(id)?.isPickupPending == true, flow == nil || flow?.phase == .ready {
            cancelLocationCheck()
            flow = nil
            message = nil
            if !isPresenting, interface.modal is CPAlertTemplate {
                interface.dismissModal()
            }
            template.items = [CPInformationItem(title: nil, detail: L("Odebrano · czeka na potwierdzenie"))]
            template.actions = []
        } else if let message {
            template.items = [CPInformationItem(title: nil, detail: message)]
            var buttons = [backButton(L("Wróć"))]
            if locationBlock == nil, let detail = store.carPlayDetail(for: id, isLocked: session.lock.isLocked),
               detail.canOpenRemotely {
                buttons.append(CPTextButton(title: L("Spróbuj ponownie"), textStyle: .confirm) { [weak self] _ in
                    self?.confirmOpening(detail)
                })
            }
            template.actions = buttons
        } else if let flow {
            template.items = items(for: flow)
            template.actions = actions(for: flow)
        } else if let detail = store.carPlayDetail(for: id, isLocked: session.lock.isLocked) {
            template.items = items(for: detail)
            template.actions = actions(for: detail)
        } else {
            template.items = [CPInformationItem(title: nil, detail: L("Ta paczka została usunięta z listy."))]
            template.actions = []
        }
    }

    private func items(for detail: CarPlayDetail) -> [CPInformationItem] {
        detail.facts.map { fact in
            CPInformationItem(title: fact.label, detail: fact.value)
        }
    }

    private func actions(for detail: CarPlayDetail) -> [CPTextButton] {
        var buttons: [CPTextButton] = []
        if let destination = detail.pickupDestination {
            buttons.append(CPTextButton(title: CarPlayModel.navigateTitle, textStyle: .confirm) { [weak self] _ in
                self?.navigate(to: destination)
            })
        }
        if detail.canOpenRemotely, detachedFlow?.blocksDismissal != true {
            buttons.append(CPTextButton(title: CarPlayModel.openTitle, textStyle: .normal) { [weak self] _ in
                self?.confirmOpening(detail)
            })
        }
        return buttons
    }

    private func backButton(_ title: String) -> CPTextButton {
        CPTextButton(title: title, textStyle: .normal) { [weak self, weak current = flow] _ in
            guard let self, self.flow === current, current?.blocksDismissal != true else { return }
            self.cancelLocationCheck()
            self.message = nil
            self.flow = nil
            self.observe()
        }
    }

    /// Karta zniknęła ze stosu (kierowca wrócił do listy) albo samochód się rozłączył.
    private func leaveDetail() {
        cancelLocationCheck()
        // Skrytka może być jeszcze otwarta: obiekt zostaje, żeby dokończyć sprawdzanie zamknięcia.
        if let flow, flow.blocksDismissal || flow.phase == .notClosed {
            detachedFlow = flow
            if flow.phase == .notClosed {
                Task { await flow.confirmClosed() }
            }
        }
        flow = nil
        message = nil
        detailTemplate = nil
        detailID = nil
    }

    func templateDidDisappear(_ aTemplate: CPTemplate, animated: Bool) {
        if aTemplate is CPAlertTemplate {
            isPresenting = false
        }
        guard let template = detailTemplate, aTemplate === template else { return }
        // Okno potwierdzenia też zasłania kartę — wtedy karta nadal jest na stosie.
        let stillShown: Bool = interface.stack.contains { $0 === template }
        if !stillShown {
            isPushing = false
            leaveDetail()
        }
    }

    func templateWillAppear(_ aTemplate: CPTemplate, animated: Bool) {
        guard let list = listTemplate, aTemplate === list else { return }
        // Lista wraca na ekran, więc żadna karta nie jest już w drodze na stos.
        isPushing = false
        // Powrót do listy to dobra chwila na sprawdzenie paczek.
        refresh(reason: .appOpened)
    }

    // MARK: Nawigacja

    /// Otwiera trasę do punktu odbioru na ekranie samochodu: w aplikacji wybranej w ustawieniach, jeśli działa
    /// w CarPlay, inaczej w Mapach Apple. Kierowcy nie pytamy o wybór.
    private func navigate(to destination: PickupDestination) {
        let url: URL? = NavigationChoice.carPlayURL(preferred: store.settings.navigationApp,
                                                    installed: InstalledNavigationApps.current(),
                                                    destination: destination)
        guard let url else { return }
        scene?.open(url, options: nil, completionHandler: nil)
    }

    // MARK: Zdalne otwieranie

    private func confirmOpening(_ detail: CarPlayDetail) {
        // Naraz może być pokazane jedno okno; drugie (szybkie podwójne naciśnięcie) skończyłoby się wyjątkiem.
        guard isActive, detailID == detail.id, flow == nil, detachedFlow?.blocksDismissal != true,
              !session.lock.isLocked, !isPresenting, interface.modal == nil,
              store.tracked(detail.id)?.isPickupPending != true else { return }
        let id: String = detail.id
        let open = CPAlertAction(title: CarPlayModel.openTitle, style: .default) { [weak self] _ in
            self?.closeConfirmation(thenOpen: id)
        }
        let cancel = CPAlertAction(title: L("Anuluj"), style: .cancel) { [weak self] _ in
            self?.closeConfirmation(thenOpen: nil)
        }
        let alert = CPAlertTemplate(titleVariants: [detail.openConfirmation, detail.openConfirmationShort],
                                    actions: [open, cancel])
        isPresenting = true
        interface.present(alert) { [weak self] in
            self?.isPresenting = false
        }
    }

    /// Próba ekranu w symulatorze: okno potwierdzenia dla paczki z otwartej karty. Niczego nie otwiera —
    /// polecenie do automatu wysyła dopiero przycisk w tym oknie.
    func rehearseConfirmation() -> Bool {
        guard let id = detailID,
              let detail = store.carPlayDetail(for: id, isLocked: session.lock.isLocked),
              detail.canOpenRemotely else { return false }
        confirmOpening(detail)
        return true
    }

    private func closeConfirmation(thenOpen id: String?) {
        interface.dismissModal()
        if let id {
            startOpening(id)
        }
    }

    private func startOpening(_ id: String) {
        guard isActive, scene?.activationState != .background, detailID == id, flow == nil,
              detachedFlow?.blocksDismissal != true,
              store.tracked(id)?.isPickupPending != true else { return }
        // Te same warunki co w telefonie: odblokowana aplikacja i paczka, którą przewoźnik pozwala tak odebrać.
        guard !session.lock.isLocked, store.canOpenRemotely(id), let created = store.makeRemoteOpenFlow(for: id) else {
            message = L("Tej skrytki nie da się teraz otworzyć z aplikacji. Użyj kodu odbioru na ekranie automatu.")
            observe()
            return
        }
        message = nil
        flow = created
        checkLocation(for: created)
    }

    static func locationBlock(access: LocationService.Access, precise: Bool, locked: Bool) -> String? {
        if locked { return L("Aplikacja jest zablokowana") }
        switch access {
        case .undetermined:
            return L("Otwórz Multi Parcels na iPhonie i zezwól na lokalizację.")
        case .denied:
            // iOS zwraca ten sam status po wyłączeniu usługi dla całego telefonu i dla samej aplikacji.
            return L("Na iPhonie włącz usługi lokalizacji i zezwól Multi Parcels na dostęp podczas używania.")
        case .restricted:
            return L("Lokalizacja jest zablokowana przez ograniczenia tego urządzenia. Użyj kodu odbioru na ekranie automatu.")
        case .allowed:
            return precise ? nil : L("Włącz dokładną lokalizację dla Multi Parcels w ustawieniach iPhone’a.")
        }
    }

    private var locationBlock: String? {
        Self.locationBlock(access: location.access, precise: location.isPrecise, locked: session.lock.isLocked)
    }

    /// W odróżnieniu od ekranu telefonu CarPlay wykonuje jeden pomiar. Po jego zakończeniu
    /// „ustalam pozycję” nie jest już prawdą i kierowca potrzebuje wskazówki, co może zrobić.
    static func locationFailure(for verdict: ProximityVerdict) -> String? {
        verdict.allowsOpening ? nil : verdict.finalMessage
    }

    private func checkLocation(for current: RemoteOpenFlow) {
        guard isActive, scene?.activationState != .background, flow === current, locationTask == nil,
              let id = detailID else { return }
        let phase = current.phase
        reopenNote = nil
        if let reason = locationBlock {
            locationFailed(reason, for: current)
            observe()
            return
        }
        locationTask = Task { @MainActor [weak self, location] in
            let fix = await location.currentFix(accuracy: RemoteOpenPolicy.maxAccuracy, timeout: 12, forCarPlay: true)
            guard !Task.isCancelled, let self, self.flow === current else { return }
            self.locationTask = nil
            guard self.isActive, self.scene?.activationState != .background, self.detailID == id,
                  self.interface.stack.last === self.detailTemplate,
                  current.phase == phase, self.store.tracked(id)?.isPickupPending != true,
                  self.store.tracked(current.parcelID)?.isPickupPending != true else {
                self.cancelPendingOpening()
                return
            }
            let verdict = current.proximity(of: fix)
            if let reason = self.locationBlock ?? Self.locationFailure(for: verdict) {
                self.locationFailed(reason, for: current, verdict: verdict)
                self.observe()
                return
            }
            // Obie akcje ponownie sprawdzają odległość, dokładność i wiek pomiaru tuż przed wysłaniem.
            if phase == .ready {
                await current.open(fix: fix)
            } else {
                await current.reopen(fix: fix)
            }
        }
        observe()
    }

    private func locationFailed(_ reason: String, for current: RemoteOpenFlow, verdict: ProximityVerdict? = nil) {
        // W dzienniku tylko przyczyna, bez współrzędnych, odległości, punktu lub numeru przesyłki.
        let cause: String
        if session.lock.isLocked { cause = "blokada aplikacji" }
        else if location.access == .denied { cause = "brak dostępu" }
        else if location.access == .undetermined { cause = "brak decyzji o dostępie" }
        else if location.access == .restricted { cause = "ograniczenia systemowe" }
        else if !location.isPrecise { cause = "wyłączona dokładna lokalizacja" }
        else {
            switch verdict {
            case .tooFar: cause = "poza zasięgiem"
            case .inaccurate: cause = "niedokładny pomiar"
            case .stale: cause = "nieaktualny pomiar"
            default: cause = "brak pomiaru"
            }
        }
        CrashRecorder.markCarPlay("lokalizacja: \(cause)")
        cancelLocationCheck()
        if current.phase == .ready {
            flow = nil
            message = reason
        } else {
            reopenNote = reason
        }
    }

    private func cancelLocationCheck() {
        locationTask?.cancel()
        locationTask = nil
        reopenNote = nil
    }

    func cancelPendingOpening() {
        cancelLocationCheck()
        if flow?.phase == .ready { flow = nil }
        observe()
    }

    private func items(for flow: RemoteOpenFlow) -> [CPInformationItem] {
        var items: [CPInformationItem] = []
        func add(_ title: String?, _ detail: String?) {
            items.append(CPInformationItem(title: title, detail: detail))
        }
        let place: String = flow.pointName ?? flow.carrier.displayName
        switch flow.phase {
        case .ready:
            add(place, L("Sprawdzam, czy stoisz przy automacie…"))
        case .sending:
            add(place, L("Wysyłam polecenie do \(flow.carrier.displayName)…"))
        case .waitingForDoor:
            add(place, L("Automat otwiera skrytkę…"))
        case .open:
            add(L("Skrytka otwarta"), flow.compartment?.name)
            if let position = flow.compartment?.positionText {
                add(L("Położenie"), position)
            }
            if flow.displayShipmentCount > 1 {
                add(Phrases.multiCompartment(flow.displayShipmentCount), L("Wyjmij wszystkie paczki i zamknij drzwiczki."))
            } else {
                add(nil, L("Wyjmij paczkę i zamknij drzwiczki."))
            }
        case .checkingClosed:
            add(place, L("Sprawdzam, czy skrytka jest zamknięta…"))
        case .notClosed:
            add(L("Skrytka"), flow.compartment?.name)
            add(nil, L("Automat nadal widzi otwartą skrytkę. Dociśnij drzwiczki, aż się zatrzasną."))
        case .finished:
            if flow.displayShipmentCount > 1 {
                add(Phrases.multiCompartment(flow.displayShipmentCount), L("Czy wszystkie paczki są już wyjęte?"))
            } else {
                add(place, flow.closedMessage)
            }
        case .failed(let reason):
            add(place, reason)
        }
        if locationTask != nil && flow.phase != .ready {
            add(nil, L("Sprawdzam, czy stoisz przy automacie…"))
        } else if let note = reopenNote, flow.phase == .open || flow.phase == .notClosed {
            add(nil, note)
        } else if let note = flow.note {
            add(nil, note)
        }
        return items
    }

    private func actions(for flow: RemoteOpenFlow) -> [CPTextButton] {
        let canReopen = flow.canReopen && locationTask == nil && !session.lock.isLocked
            && store.tracked(flow.parcelID)?.isPickupPending != true
            && detailID.flatMap { store.tracked($0) }?.isPickupPending != true
        switch flow.phase {
        case .ready:
            return [backButton(L("Anuluj"))]
        case .sending, .waitingForDoor, .checkingClosed:
            return []
        case .open:
            var buttons: [CPTextButton] = [closedButton(L("Skrytka zamknięta"))]
            if canReopen {
                buttons.append(reopenButton())
            }
            return buttons
        case .notClosed:
            var buttons: [CPTextButton] = [closedButton(L("Sprawdź ponownie"))]
            if canReopen {
                buttons.append(reopenButton())
            }
            return buttons
        case .finished:
            return [CPTextButton(title: L("Wróć do listy"), textStyle: .confirm) { [weak self] _ in
                self?.interface.popToRoot()
            }]
        case .failed:
            return [backButton(L("Wróć"))]
        }
    }

    private func closedButton(_ title: String) -> CPTextButton {
        CPTextButton(title: title, textStyle: .confirm) { [weak self, weak current = flow] _ in
            guard let self, let current, self.flow === current else { return }
            self.cancelLocationCheck()
            Task { @MainActor in
                await current.confirmClosed()
            }
        }
    }

    private func reopenButton() -> CPTextButton {
        CPTextButton(title: L("Otwórz ponownie"), textStyle: .normal) { [weak self, weak current = flow] _ in
            guard let self, let current, self.flow === current, current.canReopen,
                  current.phase == .open || current.phase == .notClosed else { return }
            self.checkLocation(for: current)
        }
    }
}
