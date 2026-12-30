import Foundation
import Observation
import ParcelKit

/// Ocena, czy telefon jest dość blisko automatu, żeby wysłać polecenie otwarcia skrytki.
public enum ProximityVerdict: Sendable, Equatable {
    /// Blisko — wolno otwierać. `distance` w metrach.
    case near(distance: Double)
    /// Nie ma jeszcze odczytu pozycji.
    case noFix
    /// Odczyt jest za stary, żeby mu ufać.
    case stale
    /// Odczyt jest zbyt niedokładny (promień niepewności w metrach).
    case inaccurate(accuracy: Double)
    case tooFar(distance: Double)

    public var allowsOpening: Bool {
        if case .near = self { return true }
        return false
    }

    /// Po zakończeniu pomiaru nie sugerujemy, że aplikacja nadal szuka sygnału.
    public var finalMessage: String {
        switch self {
        case .noFix, .stale:
            return L("Nie udało się ustalić pozycji. Spróbuj ponownie albo użyj kodu odbioru.")
        default: return message
        }
    }

    /// Komunikat dla użytkownika: co widzi aplikacja i czego potrzebuje, żeby odblokować przycisk.
    public var message: String {
        switch self {
        case .near(let distance):
            return L("Jesteś przy automacie (\(Phrases.distance(distance))).")
        case .noFix:
            return L("Ustalam Twoją pozycję…")
        case .stale:
            return L("Czekam na świeży odczyt pozycji…")
        case .inaccurate(let accuracy):
            return L("Pozycja jest zbyt niedokładna (±\(Phrases.distance(accuracy))). Wyjdź spod dachu albo odczekaj chwilę.")
        case .tooFar(let distance):
            let limit = Phrases.distance(RemoteOpenPolicy.maxDistance)
            return L("Jesteś \(Phrases.distance(distance)) od automatu. Zdalne otwieranie działa do \(limit).")
        }
    }
}

/// Zasady zdalnego otwierania: kiedy przycisk w ogóle się pojawia i jak blisko trzeba stać.
///
/// Serwer InPost nie sprawdza pozycji rygorystycznie, a otwarta skrytka bez nikogo obok to paczka do zabrania
/// przez przechodnia — dlatego aplikacja sama pilnuje odległości, niezależnie od tego, co zrobi przewoźnik.
public enum RemoteOpenPolicy {
    /// Największa odległość od automatu, w metrach.
    public static let maxDistance: Double = 100
    /// Największy dopuszczalny promień niepewności odczytu, w metrach.
    public static let maxAccuracy: Double = 50
    /// Najstarszy odczyt, któremu jeszcze ufamy, w sekundach.
    public static let maxFixAge: TimeInterval = 15

    /// Przewoźnicy, których automaty da się otworzyć poleceniem z konta. DPD Pickup i Allegro One Box
    /// otwierają skrytki przez Bluetooth z własnych aplikacji, a ORLEN Paczka nie ma publicznie opisanego wywołania.
    public static func supports(_ carrier: Carrier) -> Bool {
        carrier == .inpost || carrier == .dhl
    }

    public static func proximity(fix: DeviceFix?, target: GeoPoint, now: Date) -> ProximityVerdict {
        guard let fix, fix.location.isValid, fix.accuracy >= 0 else { return .noFix }
        guard now.timeIntervalSince(fix.date) <= maxFixAge else { return .stale }
        guard fix.accuracy <= maxAccuracy else { return .inaccurate(accuracy: fix.accuracy) }
        let distance = fix.location.distance(to: target)
        return distance <= maxDistance ? .near(distance: distance) : .tooFar(distance: distance)
    }

    /// Położenie automatu, jeśli paczkę wolno otwierać zdalnie: własna paczka z konta przewoźnika, czekająca
    /// na odbiór, z automatem o znanych współrzędnych i zgodą przewoźnika na odbiór zdalny.
    public static func target(of tracked: TrackedParcel) -> GeoPoint? {
        let parcel = tracked.parcel
        guard supports(parcel.carrier), !tracked.accountIDs.isEmpty, tracked.isWaitingForPickup, parcel.canOpenRemotely == true,
              let location = parcel.pickupPoint?.location, location.isValid else { return nil }
        return location
    }
}

extension Phrases {
    /// Odległość: „35 m”, „1,2 km”.
    public static func distance(_ meters: Double) -> String {
        guard meters.isFinite, meters >= 0 else { return "—" }
        if meters < 950 {
            let rounded = meters < 100 ? meters.rounded() : (meters / 10).rounded() * 10
            return L("\(Int(rounded)) m")
        }
        let tenths = Int((meters / 100).rounded())
        return tenths % 10 == 0 ? L("\(tenths / 10) km") : Lf("distance.km.decimal", String(tenths / 10), String(tenths % 10))
    }
}

/// Konto, przez które można wysłać polecenie otwarcia.
public struct RemoteOpenEndpoint: Sendable {
    public var accountID: String
    public var provider: any RemoteOpenProvider
    public var context: ProviderContext

    public init(accountID: String, provider: any RemoteOpenProvider, context: ProviderContext) {
        self.accountID = accountID
        self.provider = provider
        self.context = context
    }
}

/// Przebieg zdalnego otwarcia jednej skrytki: od potwierdzenia przez użytkownika do zamkniętych drzwiczek.
///
/// Stan jest jawny, bo każda faza oznacza co innego przy automacie: w `sending` i `waitingForDoor` drzwiczki
/// mogą się zaraz otworzyć, w `open` paczka leży w otwartej skrytce, a `notClosed` wymaga reakcji użytkownika.
@ParcelStoreActor
@Observable
public final class RemoteOpenFlow {
    public enum Phase: Sendable, Equatable {
        /// Czeka na decyzję użytkownika; nic nie zostało wysłane.
        case ready
        /// Polecenie idzie do przewoźnika.
        case sending
        /// Przewoźnik przyjął polecenie, automat jeszcze nie otworzył skrytki.
        case waitingForDoor
        /// Skrytka jest otwarta — wyjmij paczkę i zamknij drzwiczki.
        case open
        /// Sprawdzanie, czy automat widzi zamknięte drzwiczki.
        case checkingClosed
        /// Automat nadal widzi otwartą skrytkę (albo nie udało się tego sprawdzić).
        case notClosed
        case finished
        case failed(String)
    }

    public private(set) var phase: Phase = .ready
    public private(set) var compartment: Compartment?
    public private(set) var canReopen: Bool = false
    /// Uwaga do bieżącej fazy, np. dlaczego nie udało się sprawdzić drzwiczek albo otworzyć skrytki ponownie.
    public private(set) var note: String?

    public let parcelID: String
    public let carrier: Carrier
    public let shipmentNumber: String
    /// Położenie automatu.
    public let target: GeoPoint
    public let pointName: String?

    /// Podpowiedź z listy przed otwarciem. Nie daje dostępu do sesji innej paczki.
    public let expectedCompartmentCount: Int?

    /// Dopiero po przyjęciu polecenia InPost potwierdza, które paczki dzielą skrytkę.
    private var coveredParcelIDs: Set<String>
    public var shipmentCount: Int { coveredParcelIDs.count }
    private var hasCompartmentList = false
    /// Pojedyncza paczka z API może pomijać Multiskrytkę. Wtedy zachowujemy
    /// liczbę z listy tylko w komunikacie, bez rozszerzania zakresu sesji.
    public var displayShipmentCount: Int {
        guard carrier == .inpost, !hasCompartmentList, shipmentCount == 1 else { return shipmentCount }
        return expectedCompartmentCount ?? shipmentCount
    }

    public func covers(_ id: String) -> Bool {
        coveredParcelIDs.contains(id)
    }

    @ObservationIgnored private let endpoints: [RemoteOpenEndpoint]
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private let sleep: @Sendable (TimeInterval) async -> Void
    @ObservationIgnored private let canStartOpening: @ParcelStoreActor @Sendable (String) -> Bool
    @ObservationIgnored private let onFinished: @ParcelStoreActor @Sendable () async -> Void
    @ObservationIgnored private var endpoint: RemoteOpenEndpoint?
    @ObservationIgnored private var opening: RemoteOpening?
    @ObservationIgnored private var watcher: Task<Void, Never>?

    /// Okno na otwarcie drzwiczek, gdy przewoźnik go nie podał.
    static let fallbackOpenWait: TimeInterval = 40

    public init(parcelID: String, carrier: Carrier, shipmentNumber: String, target: GeoPoint, pointName: String?,
                expectedCompartmentCount: Int? = nil,
                endpoints: [RemoteOpenEndpoint], now: @escaping @Sendable () -> Date = { Date() },
                sleep: @escaping @Sendable (TimeInterval) async -> Void = RemoteOpenFlow.realSleep,
                canStartOpening: @escaping @ParcelStoreActor @Sendable (String) -> Bool = { _ in true },
                onFinished: @escaping @ParcelStoreActor @Sendable () async -> Void = {}) {
        self.parcelID = parcelID
        self.coveredParcelIDs = [parcelID]
        self.carrier = carrier
        self.shipmentNumber = shipmentNumber
        self.target = target
        self.pointName = pointName
        self.expectedCompartmentCount = expectedCompartmentCount
        self.endpoints = endpoints
        self.now = now
        self.sleep = sleep
        self.canStartOpening = canStartOpening
        self.onFinished = onFinished
    }

    public nonisolated static let realSleep: @Sendable (TimeInterval) async -> Void = { seconds in
        try? await Task.sleep(for: .milliseconds(Int(max(0, seconds) * 1000)))
    }

    /// Trwa rozmowa z przewoźnikiem — przyciski powinny czekać.
    public var isBusy: Bool {
        phase == .sending || phase == .waitingForDoor || phase == .checkingClosed
    }

    /// Faza, w której zamknięcie ekranu zostawiłoby użytkownika bez informacji o otwartej skrytce.
    public var blocksDismissal: Bool {
        isBusy || phase == .open
    }

    /// Dopiero po potwierdzonym zamknięciu można przejść do formularza poza aplikacją.
    /// Stałe adresy nie zawierają numeru paczki ani danych sesji odbioru.
    public var claimFormURL: URL? {
        guard phase == .finished else { return nil }
        switch carrier {
        case .inpost: return URL(string: "https://inpost.pl/reklamacje/przesylka-nadana-do-paczkomatu")
        case .dhl: return URL(string: "https://dhl24.com.pl/DHL2/reklamacje/nowa.html")
        default: return nil
        }
    }

    public func proximity(of fix: DeviceFix?) -> ProximityVerdict {
        RemoteOpenPolicy.proximity(fix: fix, target: target, now: now())
    }

    // MARK: Akcje użytkownika

    /// Wysyła polecenie otwarcia. Wywoływać dopiero po wyraźnym potwierdzeniu użytkownika.
    public func open(fix: DeviceFix?) async {
        guard phase == .ready else { return }
        note = nil
        var failure: Error = RemoteOpenError.notAvailable("")
        for (index, candidate) in endpoints.enumerated() {
            // Podczas ustalania pozycji lub próby z innego konta użytkownik mógł już oznaczyć odbiór.
            guard canStartOpening(candidate.accountID) else { continue }
            // Odpowiedź poprzedniego konta mogła przyjść już po utracie ważności odczytu.
            let verdict = proximity(of: fix)
            guard verdict.allowsOpening, let fix else {
                phase = .failed(verdict.finalMessage)
                return
            }
            do {
                try Task.checkCancellation()
                phase = .sending
                let result = try await candidate.provider.openCompartment(number: shipmentNumber, fix: fix, candidate.context)
                await adopt(result, from: candidate)
                return
            } catch {
                failure = error
                // Paczkę widzianą przez kilka kont może dać się odebrać tylko z jednego z nich.
                if case RemoteOpenError.notAvailable = error, index < endpoints.count - 1 {
                    continue
                }
                break
            }
        }
        phase = .failed(Self.message(for: failure))
    }

    /// Użytkownik mówi, że wyjął paczkę i zamknął skrytkę — pytamy przewoźnika, czy automat też to widzi.
    public func confirmClosed() async {
        guard phase == .open || phase == .notClosed else { return }
        watcher?.cancel()
        watcher = nil
        await resolveClose(deadlinePassed: false)
    }

    /// Otwiera tę samą skrytkę jeszcze raz (drzwiczki zatrzasnęły się albo nie odskoczyły).
    public func reopen(fix: DeviceFix?) async {
        guard !Task.isCancelled, canReopen, phase == .open || phase == .notClosed, let endpoint, let opening else { return }
        let verdict = proximity(of: fix)
        guard verdict.allowsOpening, let fix else {
            note = verdict.finalMessage
            return
        }
        watcher?.cancel()
        watcher = nil
        let previous = phase
        phase = .sending
        do {
            let result = try await endpoint.provider.reopenCompartment(opening, fix: fix, endpoint.context)
            note = nil
            await adopt(result, from: endpoint)
        } catch {
            if case RemoteOpenError.limitReached = error {
                canReopen = false
            }
            note = Self.message(for: error)
            phase = previous
            if previous == .open {
                startWatcher()
            }
        }
    }

    /// Po nieudanej próbie wraca do stanu wyjściowego.
    public func reset() {
        guard case .failed = phase else { return }
        note = nil
        coveredParcelIDs = [parcelID]
        hasCompartmentList = false
        phase = .ready
    }

    /// Ekran został zamknięty. Jeśli automat ostatnio widział otwarte drzwiczki, sprawdzamy to jeszcze raz w tle,
    /// żeby sesja u przewoźnika została zwolniona, gdy użytkownik domknął skrytkę już po wyjściu z ekranu.
    public func leave() {
        guard phase == .notClosed, let endpoint, let opening else { return }
        let finished = onFinished
        Task {
            _ = try? await endpoint.provider.confirmClosed(opening, endpoint.context)
            await finished()
        }
    }

    // MARK: Przebieg

    private func adopt(_ result: RemoteOpening, from candidate: RemoteOpenEndpoint) async {
        endpoint = candidate
        opening = result
        if carrier == .inpost, result.carrier == carrier {
            hasCompartmentList = result.hasCompartmentList
            for number in result.shipmentNumbers where !Parcel.normalizeNumber(number).isEmpty {
                coveredParcelIDs.insert(Parcel.makeID(carrier: carrier, number: number))
            }
        }
        if let place = result.compartment {
            compartment = place
        }
        canReopen = result.canReopen
        switch result.door {
        case .open, .closed:
            enterOpen()
        default:
            phase = .waitingForDoor
            // Po przyjęciu polecenia anulowanie zadania ekranu nie może przerwać obserwacji drzwiczek.
            let polling = Task { await self.waitForDoor() }
            if await polling.value { enterOpen() }
        }
    }

    /// Czeka, aż automat otworzy skrytkę. Chwilowy brak sieci nie przerywa czekania — drzwiczki i tak mogą się otworzyć.
    private func waitForDoor() async -> Bool {
        guard let endpoint, let opening else { return false }
        let deadline = opening.openDeadline ?? now().addingTimeInterval(Self.fallbackOpenWait)
        while phase == .waitingForDoor {
            do {
                let reading = try await endpoint.provider.doorState(of: opening, awaiting: .open, endpoint.context)
                if let place = reading.compartment {
                    compartment = place
                }
                switch reading.state {
                case .open, .closed:
                    // `closed` tak wcześnie oznacza tylko bardzo szybki odbiór.
                    return true
                case .failed:
                    await giveUp(L("Automat nie otworzył skrytki. Spróbuj ponownie albo użyj kodu odbioru na ekranie automatu."))
                    return false
                case .timedOut:
                    await giveUp(L("Automat nie zareagował na polecenie. Spróbuj ponownie albo użyj kodu odbioru na ekranie automatu."))
                    return false
                case .pending, .unknown:
                    break
                }
            } catch let error as HTTPError where error.statusCode == nil {
                // Błąd połączenia: próbujemy dalej, do końca okna.
            } catch {
                await giveUp(Self.message(for: error))
                return false
            }
            if now() >= deadline {
                // swiftlint:disable:next line_length
                await giveUp(L("Automat nie potwierdził otwarcia skrytki. Jeśli drzwiczki się otworzyły, wyjmij paczkę i je zamknij; jeśli nie — spróbuj ponownie albo użyj kodu odbioru."))
                return false
            }
            await sleep(opening.pollInterval)
        }
        return false
    }

    private func enterOpen() {
        phase = .open
        startWatcher()
    }

    /// W tle pyta przewoźnika o drzwiczki, żeby odbiór zakończył się sam, gdy użytkownik zamknie skrytkę.
    private func startWatcher() {
        watcher?.cancel()
        guard let endpoint, let opening else { return }
        let pause = sleep
        watcher = Task {
            while !Task.isCancelled {
                await pause(opening.pollInterval)
                if Task.isCancelled || self.phase != .open { return }
                if let deadline = opening.closeDeadline, self.now() >= deadline {
                    self.watcher = nil
                    await self.resolveClose(deadlinePassed: true)
                    return
                }
                let reading = try? await endpoint.provider.doorState(of: opening, awaiting: .closed, endpoint.context)
                if Task.isCancelled || self.phase != .open { return }
                switch reading?.state {
                case .closed, .failed, .timedOut:
                    self.watcher = nil
                    await self.resolveClose(deadlinePassed: false)
                    return
                default:
                    continue
                }
            }
        }
    }

    private func resolveClose(deadlinePassed: Bool) async {
        guard let endpoint, let opening else { return }
        phase = .checkingClosed
        do {
            if try await endpoint.provider.confirmClosed(opening, endpoint.context) {
                note = nil
                phase = .finished
                self.endpoint = nil
                self.opening = nil
                await onFinished()
            } else {
                note = deadlinePassed ? L("Minął czas na odbiór, a automat nadal widzi otwartą skrytkę.") : nil
                phase = .notClosed
            }
        } catch {
            note = L("Nie udało się sprawdzić drzwiczek: \(Self.message(for: error))")
            phase = .notClosed
        }
    }

    /// Nieudane otwarcie: zwalnia sesję u przewoźnika i pokazuje powód.
    private func giveUp(_ message: String) async {
        if let endpoint, let opening {
            await endpoint.provider.abandon(opening, endpoint.context)
        }
        endpoint = nil
        opening = nil
        phase = .failed(message)
    }

    /// Czeka, aż obserwacja drzwiczek w tle dobiegnie końca (testy).
    func watcherFinished() async {
        let task = watcher
        await task?.value
    }

    static func message(for error: Error) -> String {
        if let http = error as? HTTPError, http.statusCode == nil {
            return L("Brak połączenia z przewoźnikiem. Sprawdź internet i spróbuj ponownie.")
        }
        return error.userMessage
    }
}

/// Każdy przebieg to osobny obiekt — tożsamość obiektu wystarcza, żeby pokazać go jako arkusz.
extension RemoteOpenFlow: Identifiable {}

extension AppStore {
    /// Czy przy tej paczce pokazać przycisk zdalnego otwierania skrytki.
    public func canOpenRemotely(_ id: String) -> Bool {
        guard !isDemo, let record = tracked(id), RemoteOpenPolicy.target(of: record) != nil else { return false }
        return !remoteOpenAccounts(for: record).isEmpty
    }

    /// Przebieg zdalnego otwarcia dla paczki albo `nil`, gdy nie da się go teraz zacząć.
    public func makeRemoteOpenFlow(for id: String) -> RemoteOpenFlow? {
        guard !isDemo, let record = tracked(id), let target = RemoteOpenPolicy.target(of: record),
              let provider = deps.engine.providerFor(record.parcel.carrier) as? any RemoteOpenProvider else { return nil }
        let engine = deps.engine
        let endpoints = remoteOpenAccounts(for: record).compactMap { account -> RemoteOpenEndpoint? in
            guard let stored = deps.secrets.secrets(for: account.id), !stored.isEmpty else { return nil }
            let context = engine.makeContext(accountID: account.id, carrier: account.carrier, login: account.login)
            return RemoteOpenEndpoint(accountID: account.id, provider: provider, context: context)
        }
        guard !endpoints.isEmpty else { return nil }
        return RemoteOpenFlow(
            parcelID: record.id,
            carrier: record.parcel.carrier,
            shipmentNumber: record.parcel.trackingNumber,
            target: target,
            pointName: record.parcel.pickupPoint?.name?.nilIfBlank,
            expectedCompartmentCount: snapshot.withCompartment(record).activeMultiCompartment?.count,
            endpoints: endpoints,
            now: deps.now,
            canStartOpening: { [weak self, number = record.parcel.trackingNumber] accountID in
                guard let self, let current = self.tracked(id), current.parcel.trackingNumber == number,
                      RemoteOpenPolicy.target(of: current) == target else { return false }
                return self.remoteOpenAccounts(for: current).contains { $0.id == accountID }
            },
            onFinished: { [weak self] in
                // Po odbiorze paczka powinna od razu zmienić status na liście.
                _ = await self?.refresh(reason: .manual)
            }
        )
    }

    /// Zalogowane konta przewoźnika paczki, które ją zwracają.
    private func remoteOpenAccounts(for record: TrackedParcel) -> [CarrierAccount] {
        record.accountIDs.compactMap { account($0) }.filter { account in
            canUseAccount(account) && account.carrier == record.parcel.carrier && account.isEnabled && account.state == .active
        }
    }
}
