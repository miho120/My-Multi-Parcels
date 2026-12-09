import CarPlay
import Observation
import UIKit
import ParcelKit
import ParcelAppCore

/// Ekran samochodu: lista paczek, karta paczki, „Prowadź do punktu” i zdalne otwarcie skrytki.
///
/// Treść układa `CarPlayModel` z pakietu (ma testy); tutaj powstają z niej tylko szablony CarPlay.
/// Otwieranie skrytki idzie tą samą drogą co w telefonie (`RemoteOpenFlow`): wymaga odblokowanej aplikacji,
/// wyraźnego potwierdzenia i prawdziwej pozycji telefonu najwyżej 100 m od automatu.
@MainActor
final class CarPlayCoordinator: NSObject, CPInterfaceControllerDelegate {
    private let interface: CPInterfaceController
    private weak var scene: CPTemplateApplicationScene?
    private let store: AppStore
    private let session: AppSession
    private let location: LocationService

    private var isActive: Bool = false
    private var isRefreshing: Bool = false
    private var observation: Int = 0
    private var listTemplate: CPListTemplate?
    private var detailTemplate: CPInformationTemplate?
    private var detailID: String?
    /// Trwające otwieranie skrytki na karcie paczki.
    private var flow: RemoteOpenFlow?
    /// Otwieranie, od którego kierowca odszedł w trakcie — trzymane, żeby dokończyło sprawdzanie zamknięcia.
    private var detachedFlow: RemoteOpenFlow?
    /// Komunikat zamiast karty paczki (np. „nie da się teraz otworzyć”).
    private var message: String?

    init(interface: CPInterfaceController, scene: CPTemplateApplicationScene, store: AppStore, session: AppSession,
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
        interface.delegate = self
        let template = CPListTemplate(title: L("Paczki"), sections: [])
        listTemplate = template
        interface.setRootTemplate(template, animated: false, completion: nil)
        observe()
        refresh(reason: .appOpened)
    }

    func stop() {
        isActive = false
        leaveDetail()
        listTemplate = nil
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
        guard !isRefreshing, !store.isDemo else { return }
        isRefreshing = true
        renderList()
        Task { @MainActor in
            _ = await store.refresh(reason: reason)
            isRefreshing = false
            renderList()
        }
    }

    // MARK: Lista

    private func renderList() {
        guard let template = listTemplate else { return }
        // Jedno miejsce zostaje na wiersz „Odśwież”.
        let content: CarPlayContent = store.carPlayContent(
            maxSections: max(1, CPListTemplate.maximumSectionCount - 1),
            maxRows: max(1, CPListTemplate.maximumItemCount - 1))
        template.emptyViewTitleVariants = [content.emptyTitle]
        template.emptyViewSubtitleVariants = [content.emptySubtitle]
        guard content.rowCount > 0 else {
            template.updateSections([])
            return
        }
        var sections: [CPListSection] = content.sections.map { section in
            let items: [any CPListTemplateItem] = section.rows.map { row in
                listItem(row)
            }
            return CPListSection(items: items, header: section.title, sectionIndexTitle: nil)
        }
        let refreshItem = CPListItem(text: CarPlayModel.refreshTitle,
                                     detailText: isRefreshing ? L("Sprawdzam paczki…") : nil,
                                     image: UIImage(systemName: "arrow.clockwise"))
        refreshItem.handler = { [weak self] _, completion in
            self?.refresh(reason: .manual)
            completion()
        }
        let tail: [any CPListTemplateItem] = [refreshItem]
        sections.append(CPListSection(items: tail, header: nil, sectionIndexTitle: nil))
        template.updateSections(sections)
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
        default: return UIImage(systemName: "shippingbox")
        }
    }

    // MARK: Karta paczki

    private func showDetail(_ id: String) {
        guard let detail = store.carPlayDetail(for: id, isLocked: session.lock.isLocked) else { return }
        leaveDetail()
        let template = CPInformationTemplate(title: detail.title, layout: .leading, items: items(for: detail),
                                             actions: actions(for: detail))
        detailTemplate = template
        detailID = id
        interface.pushTemplate(template, animated: true, completion: nil)
        // Karta czyta dane dopiero teraz — trzeba zapisać się także na ich zmiany.
        observe()
    }

    private func renderDetail() {
        guard let template = detailTemplate, let id = detailID else { return }
        if let message {
            template.items = [CPInformationItem(title: nil, detail: message)]
            template.actions = [backButton(L("Wróć"))]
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
        if let destination = detail.destination {
            buttons.append(CPTextButton(title: CarPlayModel.navigateTitle, textStyle: .confirm) { [weak self] _ in
                self?.navigate(to: destination)
            })
        }
        if detail.canOpenRemotely {
            buttons.append(CPTextButton(title: CarPlayModel.openTitle, textStyle: .normal) { [weak self] _ in
                self?.confirmOpening(detail)
            })
        }
        return buttons
    }

    private func backButton(_ title: String) -> CPTextButton {
        CPTextButton(title: title, textStyle: .normal) { [weak self] _ in
            self?.message = nil
            self?.flow = nil
            self?.renderDetail()
        }
    }

    /// Karta zniknęła ze stosu (kierowca wrócił do listy) albo samochód się rozłączył.
    private func leaveDetail() {
        if let flow {
            flow.leave()
            // Skrytka może być jeszcze otwarta: obiekt zostaje, żeby dokończyć sprawdzanie zamknięcia.
            detachedFlow = flow.blocksDismissal || flow.phase == .notClosed ? flow : nil
        }
        flow = nil
        message = nil
        detailTemplate = nil
        detailID = nil
    }

    func templateDidDisappear(_ aTemplate: CPTemplate, animated: Bool) {
        guard let template = detailTemplate, aTemplate === template else { return }
        // Okno potwierdzenia też zasłania kartę — wtedy karta nadal jest na stosie.
        let stillShown: Bool = interface.templates.contains { $0 === template }
        if !stillShown {
            leaveDetail()
        }
    }

    // MARK: Nawigacja

    /// Otwiera Mapy Apple z trasą do punktu odbioru — na ekranie samochodu.
    private func navigate(to point: GeoPoint) {
        guard point.isValid,
              let url = URL(string: "maps://?daddr=\(point.latitude),\(point.longitude)&dirflg=d") else { return }
        scene?.open(url, options: nil, completionHandler: nil)
    }

    // MARK: Zdalne otwieranie

    private func confirmOpening(_ detail: CarPlayDetail) {
        let id: String = detail.id
        let open = CPAlertAction(title: CarPlayModel.openTitle, style: .default) { [weak self] _ in
            self?.interface.dismissTemplate(animated: true, completion: nil)
            self?.startOpening(id)
        }
        let cancel = CPAlertAction(title: L("Anuluj"), style: .cancel) { [weak self] _ in
            self?.interface.dismissTemplate(animated: true, completion: nil)
        }
        let alert = CPAlertTemplate(titleVariants: [detail.openConfirmation], actions: [open, cancel])
        interface.presentTemplate(alert, animated: true, completion: nil)
    }

    private func startOpening(_ id: String) {
        guard detailID == id, flow == nil else { return }
        // Te same warunki co w telefonie: odblokowana aplikacja i paczka, którą przewoźnik pozwala tak odebrać.
        guard !session.lock.isLocked, store.canOpenRemotely(id), let created = store.makeRemoteOpenFlow(for: id) else {
            message = L("Tej skrytki nie da się teraz otworzyć z aplikacji. Użyj kodu odbioru na ekranie automatu.")
            renderDetail()
            return
        }
        flow = created
        observe()
        Task { @MainActor in
            // Prawdziwa, świeża pozycja telefonu; `RemoteOpenFlow.open` sam odmówi, gdy do automatu jest za daleko.
            let fix: DeviceFix? = await location.currentFix(accuracy: RemoteOpenPolicy.maxAccuracy, timeout: 12)
            guard flow === created else { return }
            await created.open(fix: fix)
        }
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
            add(nil, L("Wyjmij paczkę i zamknij drzwiczki."))
        case .checkingClosed:
            add(place, L("Sprawdzam, czy skrytka jest zamknięta…"))
        case .notClosed:
            add(L("Skrytka"), flow.compartment?.name)
            add(nil, L("Automat nadal widzi otwartą skrytkę. Dociśnij drzwiczki, aż się zatrzasną."))
        case .finished:
            add(place, L("Gotowe — paczka odebrana, skrytka zamknięta."))
        case .failed(let reason):
            add(place, reason)
        }
        if let note = flow.note {
            add(nil, note)
        }
        return items
    }

    private func actions(for flow: RemoteOpenFlow) -> [CPTextButton] {
        switch flow.phase {
        case .ready, .sending, .waitingForDoor, .checkingClosed:
            return []
        case .open:
            var buttons: [CPTextButton] = [closedButton(L("Skrytka zamknięta"))]
            if flow.canReopen {
                buttons.append(reopenButton())
            }
            return buttons
        case .notClosed:
            var buttons: [CPTextButton] = [closedButton(L("Sprawdź ponownie"))]
            if flow.canReopen {
                buttons.append(reopenButton())
            }
            return buttons
        case .finished:
            return [CPTextButton(title: L("Wróć do listy"), textStyle: .confirm) { [weak self] _ in
                self?.interface.popToRootTemplate(animated: true, completion: nil)
            }]
        case .failed:
            return [backButton(L("Wróć"))]
        }
    }

    private func closedButton(_ title: String) -> CPTextButton {
        CPTextButton(title: title, textStyle: .confirm) { [weak self] _ in
            guard let current = self?.flow else { return }
            Task { @MainActor in
                await current.confirmClosed()
            }
        }
    }

    private func reopenButton() -> CPTextButton {
        CPTextButton(title: L("Otwórz ponownie"), textStyle: .normal) { [weak self] _ in
            guard let coordinator = self, let current = coordinator.flow else { return }
            Task { @MainActor in
                let fix: DeviceFix? = await coordinator.location.currentFix(accuracy: RemoteOpenPolicy.maxAccuracy, timeout: 12)
                guard coordinator.flow === current else { return }
                await current.reopen(fix: fix)
            }
        }
    }
}
