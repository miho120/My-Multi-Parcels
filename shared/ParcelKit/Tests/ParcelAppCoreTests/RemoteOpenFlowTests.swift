import Foundation
import Testing
@testable import ParcelAppCore
import ParcelKit

private let locker = GeoPoint(latitude: 52.2297, longitude: 21.0122)

/// Punkt `meters` na północ od automatu.
private func north(_ meters: Double) -> GeoPoint {
    GeoPoint(latitude: locker.latitude + meters / 111_195, longitude: locker.longitude)
}

/// Anulujemy zadanie ekranu, nie zadanie wykonujące test.
private let cancelFlowTask: @Sendable () -> Void = {
    withUnsafeCurrentTask { task -> Void in task?.cancel() }
}

/// Dostawca z zaprogramowanym przebiegiem otwierania; zapamiętuje kolejność wywołań.
private final class FakeOpener: FakeProvider, RemoteOpenProvider, @unchecked Sendable {
    private let scriptLock = NSLock()
    private var onOpen: (@Sendable () -> Void)?
    private var openResults: [Result<RemoteOpening, Error>] = []
    private var reopenResults: [Result<RemoteOpening, Error>] = []
    private var doorResults: [Result<DoorReading, Error>] = []
    private var closedResults: [Result<Bool, Error>] = []
    private var log: [String] = []
    private var fixes: [DeviceFix] = []

    var steps: [String] {
        scriptLock.lock()
        defer { scriptLock.unlock() }
        return log
    }

    var sentFixes: [DeviceFix] {
        scriptLock.lock()
        defer { scriptLock.unlock() }
        return fixes
    }

    func script(open: [Result<RemoteOpening, Error>] = [], reopen: [Result<RemoteOpening, Error>] = [],
                door: [Result<DoorReading, Error>] = [], closed: [Result<Bool, Error>] = [],
                onOpen: (@Sendable () -> Void)? = nil) {
        scriptLock.lock()
        self.onOpen = onOpen
        openResults += open
        reopenResults += reopen
        doorResults += door
        closedResults += closed
        scriptLock.unlock()
    }

    /// Kolejna zaprogramowana odpowiedź; ostatnia powtarza się w nieskończoność.
    private func next<T>(_ name: String, _ keyPath: ReferenceWritableKeyPath<FakeOpener, [Result<T, Error>]>,
                         fix: DeviceFix? = nil) throws -> T {
        scriptLock.lock()
        defer { scriptLock.unlock() }
        log.append(name)
        if let fix {
            fixes.append(fix)
        }
        guard let first = self[keyPath: keyPath].first else {
            throw RemoteOpenError.failed("brak zaprogramowanej odpowiedzi: \(name)")
        }
        if self[keyPath: keyPath].count > 1 {
            self[keyPath: keyPath].removeFirst()
        }
        return try first.get()
    }

    func openCompartment(number: String, fix: DeviceFix, _ context: ProviderContext) async throws -> RemoteOpening {
        let action = scriptLock.withLock { onOpen }
        action?()
        return try next("open", \.openResults, fix: fix)
    }

    func doorState(of opening: RemoteOpening, awaiting wanted: DoorState, _ context: ProviderContext) async throws -> DoorReading {
        try Task.checkCancellation()
        return try next("door:\(wanted.rawValue)", \.doorResults)
    }

    func confirmClosed(_ opening: RemoteOpening, _ context: ProviderContext) async throws -> Bool {
        try next("closed", \.closedResults)
    }

    func reopenCompartment(_ opening: RemoteOpening, fix: DeviceFix, _ context: ProviderContext) async throws -> RemoteOpening {
        try next("reopen", \.reopenResults, fix: fix)
    }

    func abandon(_ opening: RemoteOpening, _ context: ProviderContext) async {
        note("abandon")
    }

    private func note(_ step: String) {
        scriptLock.lock()
        log.append(step)
        scriptLock.unlock()
    }
}

/// Licznik wywołań zakończenia przebiegu.
@MainActor
private final class FinishCounter {
    var count = 0
}

@MainActor
private struct FlowHarness {
    let clock = TestClock(testNow)
    let opener = FakeOpener(.inpost)
    let second = FakeOpener(.inpost)
    let finished = FinishCounter()

    func context() -> ProviderContext {
        ProviderContext(http: HTTPSession(transport: NoTransport()), secrets: SecretsBox(), login: "600100200")
    }

    func flow(twoAccounts: Bool = false, expectedCount: Int? = nil) -> RemoteOpenFlow {
        let clock = clock
        let finished = finished
        var endpoints = [RemoteOpenEndpoint(accountID: "a1", provider: opener, context: context())]
        if twoAccounts {
            endpoints.append(RemoteOpenEndpoint(accountID: "a2", provider: second, context: context()))
        }
        return RemoteOpenFlow(
            parcelID: "inpost:P1", carrier: .inpost, shipmentNumber: "P1", target: locker, pointName: "WAW123M",
            expectedCompartmentCount: expectedCount,
            endpoints: endpoints,
            now: { clock.now },
            sleep: { seconds in
                clock.advance(seconds)
                await Task.yield()
            },
            onFinished: { finished.count += 1 }
        )
    }

    /// Świeży, dokładny odczyt `meters` od automatu.
    func fix(_ meters: Double = 10, accuracy: Double = 8, age: TimeInterval = 1) -> DeviceFix {
        DeviceFix(location: north(meters), accuracy: accuracy, date: clock.now.addingTimeInterval(-age))
    }

    func opening(door: DoorState = .pending, canReopen: Bool = true, openWait: TimeInterval = 20,
                 closeWait: TimeInterval = 90, poll: TimeInterval = 2) -> RemoteOpening {
        RemoteOpening(carrier: .inpost, shipmentNumber: "P1", sessionID: "sess-1",
                      compartment: Compartment(name: "12B", column: "3", row: "2"), door: door,
                      openDeadline: clock.now.addingTimeInterval(openWait),
                      closeDeadline: clock.now.addingTimeInterval(closeWait), canReopen: canReopen, pollInterval: poll)
    }
}

@Suite struct RemoteOpenPolicyTests {
    private let now = testNow

    private func verdict(_ meters: Double, accuracy: Double = 10, age: TimeInterval = 2) -> ProximityVerdict {
        let fix = DeviceFix(location: north(meters), accuracy: accuracy, date: now.addingTimeInterval(-age))
        return RemoteOpenPolicy.proximity(fix: fix, target: locker, now: now)
    }

    @Test func onlyAFreshAccurateNearbyFixAllowsOpening() {
        guard case .near(let distance) = verdict(40) else {
            Issue.record("40 m od automatu to „blisko”")
            return
        }
        #expect(abs(distance - 40) < 1)
        #expect(verdict(99).allowsOpening)
        #expect(verdict(101).allowsOpening == false)
        guard case .tooFar = verdict(250) else {
            Issue.record("250 m to „za daleko”")
            return
        }
        #expect(verdict(5, accuracy: 51) == .inaccurate(accuracy: 51))
        #expect(verdict(5, accuracy: 50).allowsOpening)
        #expect(verdict(5, age: 16) == .stale)
        #expect(verdict(5, age: 15).allowsOpening)
        #expect(verdict(5, accuracy: -1) == .noFix)
        #expect(RemoteOpenPolicy.proximity(fix: nil, target: locker, now: now) == .noFix)
        let nowhere = DeviceFix(location: GeoPoint(latitude: 0, longitude: 0), accuracy: 5, date: now)
        #expect(RemoteOpenPolicy.proximity(fix: nowhere, target: locker, now: now) == .noFix)
    }

    @Test func verdictsExplainWhatIsMissing() {
        #expect(verdict(40).message == "Jesteś przy automacie (40 m).")
        #expect(verdict(250).message == "Jesteś 250 m od automatu. Zdalne otwieranie działa do 100 m.")
        #expect(verdict(5, accuracy: 120).message.contains("±120 m"))
        #expect(ProximityVerdict.noFix.message == "Ustalam Twoją pozycję…")
    }

    @Test func distancesAreShortAndReadable() {
        #expect(Phrases.distance(0) == "0 m")
        #expect(Phrases.distance(34.6) == "35 m")
        #expect(Phrases.distance(254) == "250 m")
        #expect(Phrases.distance(949) == "950 m")
        #expect(Phrases.distance(1000) == "1 km")
        #expect(Phrases.distance(1249) == "1,2 km")
        #expect(Phrases.distance(12_960) == "13 km")
        #expect(Phrases.distance(-.infinity) == "—")
    }

    @Test func onlyOwnWaitingLockerParcelsWithConsentAreEligible() {
        func parcel(_ carrier: Carrier = .inpost, status: ParcelStatus = .readyForPickup, consent: Bool? = true,
                    located: Bool = true) -> Parcel {
            var parcel = makeParcel(carrier, "P1", status)
            parcel.canOpenRemotely = consent
            parcel.pickupPoint = PickupPoint(name: "WAW123M", location: located ? locker : nil)
            return parcel
        }
        #expect(RemoteOpenPolicy.target(of: track(parcel(), accounts: ["a1"])) == locker)
        #expect(RemoteOpenPolicy.target(of: track(parcel(.dhl), accounts: ["a1"])) == locker)
        // Paczka dodana ręcznie nie ma konta, z którego dałoby się wysłać polecenie.
        #expect(RemoteOpenPolicy.target(of: track(parcel(), manual: true)) == nil)
        #expect(RemoteOpenPolicy.target(of: track(parcel(.dpd), accounts: ["a1"])) == nil)
        #expect(RemoteOpenPolicy.target(of: track(parcel(.orlen), accounts: ["a1"])) == nil)
        #expect(RemoteOpenPolicy.target(of: track(parcel(.allegro), accounts: ["a1"])) == nil)
        #expect(RemoteOpenPolicy.target(of: track(parcel(status: .outForDelivery), accounts: ["a1"])) == nil)
        #expect(RemoteOpenPolicy.target(of: track(parcel(status: .delivered), accounts: ["a1"])) == nil)
        #expect(RemoteOpenPolicy.target(of: track(parcel(consent: nil), accounts: ["a1"])) == nil)
        #expect(RemoteOpenPolicy.target(of: track(parcel(consent: false), accounts: ["a1"])) == nil)
        #expect(RemoteOpenPolicy.target(of: track(parcel(located: false), accounts: ["a1"])) == nil)
        var sent = parcel()
        sent.direction = .outgoing
        #expect(RemoteOpenPolicy.target(of: track(sent, accounts: ["a1"])) == nil)
    }
}

@MainActor
@Suite struct RemoteOpenFlowTests {
    @Test func claimFormsAreStaticAndAvailableOnlyAfterConfirmedClosure() async {
        let forms: [(Carrier, String)] = [
            (.inpost, "https://inpost.pl/reklamacje/przesylka-nadana-do-paczkomatu"),
            (.dhl, "https://dhl24.com.pl/DHL2/reklamacje/nowa.html"),
        ]
        for (carrier, url) in forms {
            let opener = FakeOpener(carrier)
            let opening = RemoteOpening(carrier: carrier, shipmentNumber: "P1", sessionID: "private", door: .open)
            opener.script(open: [.success(opening)], closed: [.success(false), .success(true)])
            let endpoint = RemoteOpenEndpoint(accountID: "a1", provider: opener, context: FlowHarness().context())
            let flow = RemoteOpenFlow(parcelID: "parcel", carrier: carrier, shipmentNumber: "P1", target: locker,
                                      pointName: nil, endpoints: [endpoint])
            #expect(flow.claimFormURL == nil)
            await flow.open(fix: DeviceFix(location: locker, accuracy: 3, date: Date()))
            #expect(flow.phase == .open)
            #expect(flow.claimFormURL == nil)
            await flow.confirmClosed()
            #expect(flow.phase == .notClosed)
            #expect(flow.claimFormURL == nil)
            await flow.confirmClosed()
            #expect(flow.phase == .finished)
            #expect(flow.claimFormURL?.absoluteString == url)
            #expect(opener.steps == ["open", "closed", "closed"])
        }
    }

    @Test func opensWaitsForTheDoorAndFinishesWhenTheUserConfirms() async {
        let harness = FlowHarness()
        harness.opener.script(open: [.success(harness.opening())],
                              door: [.success(DoorReading(state: .pending)), .success(DoorReading(state: .open))],
                              closed: [.success(true)])
        let flow = harness.flow()
        let fix = harness.fix()
        #expect(flow.phase == .ready)
        #expect(flow.blocksDismissal == false)

        await flow.open(fix: fix)

        #expect(flow.phase == .open)
        #expect(flow.blocksDismissal)
        #expect(flow.compartment?.name == "12B")
        #expect(flow.shipmentCount == 1)
        #expect(flow.canReopen)
        #expect(harness.opener.sentFixes == [fix])
        #expect(Array(harness.opener.steps.prefix(3)) == ["open", "door:open", "door:open"])

        await flow.confirmClosed()

        #expect(flow.phase == .finished)
        #expect(flow.blocksDismissal == false)
        #expect(harness.finished.count == 1)
        #expect(harness.opener.steps.last == "closed")
        #expect(harness.opener.steps.contains("abandon") == false)
    }

    @Test func finishesByItselfWhenTheLockerReportsAClosedDoor() async {
        let harness = FlowHarness()
        harness.opener.script(open: [.success(harness.opening())],
                              door: [.success(DoorReading(state: .open)), .success(DoorReading(state: .open)),
                                     .success(DoorReading(state: .closed))],
                              closed: [.success(true)])
        let flow = harness.flow()

        await flow.open(fix: harness.fix())
        await flow.watcherFinished()

        #expect(flow.phase == .finished)
        #expect(flow.claimFormURL?.host == "inpost.pl")
        #expect(harness.finished.count == 1)
        #expect(harness.opener.steps == ["open", "door:open", "door:closed", "door:closed", "closed"])
    }

    @Test func nothingIsSentWithoutANearbyFix() async {
        let harness = FlowHarness()
        for fix in [harness.fix(300), harness.fix(accuracy: 80), harness.fix(age: 60), nil] {
            let flow = harness.flow()
            await flow.open(fix: fix)
            guard case .failed = flow.phase else {
                Issue.record("otwarcie bez pewnej pozycji powinno zostać zatrzymane")
                continue
            }
        }
        #expect(harness.opener.steps.isEmpty)
    }

    @Test func refusalFromTheCarrierIsShownAndCanBeRetried() async {
        let harness = FlowHarness()
        harness.opener.script(open: [.failure(RemoteOpenError.tooFar), .success(harness.opening(door: .open))])
        let flow = harness.flow()

        await flow.open(fix: harness.fix())
        #expect(flow.phase == .failed(RemoteOpenError.tooFar.description))

        // Bez powrotu do stanu wyjściowego kolejne polecenie nie wychodzi.
        await flow.open(fix: harness.fix())
        #expect(harness.opener.steps == ["open"])

        flow.reset()
        #expect(flow.phase == .ready)
        await flow.open(fix: harness.fix())
        #expect(flow.phase == .open)
    }

    @Test func secondAccountIsTriedOnlyWhenTheFirstCannotCollect() async {
        let harness = FlowHarness()
        harness.opener.script(open: [.failure(RemoteOpenError.notAvailable("nie z tego konta"))])
        harness.second.script(open: [.success(harness.opening(door: .open))], closed: [.success(true)])
        let flow = harness.flow(twoAccounts: true)

        await flow.open(fix: harness.fix())
        #expect(flow.phase == .open)
        await flow.confirmClosed()
        #expect(flow.phase == .finished)
        #expect(harness.opener.steps == ["open"])
        #expect(harness.second.steps.first == "open")
        #expect(harness.second.steps.last == "closed")

        let other = FlowHarness()
        other.opener.script(open: [.failure(RemoteOpenError.tooFar)])
        let refused = other.flow(twoAccounts: true)
        await refused.open(fix: other.fix())
        #expect(other.second.steps.isEmpty)
        #expect(refused.phase == .failed(RemoteOpenError.tooFar.description))
    }

    @Test func secondAccountRequiresAFreshFixAfterFirstRefusal() async {
        let harness = FlowHarness()
        let clock = harness.clock
        harness.opener.script(open: [.failure(RemoteOpenError.notAvailable(""))],
                              onOpen: { clock.advance(RemoteOpenPolicy.maxFixAge + 1) })
        let flow = harness.flow(twoAccounts: true)

        await flow.open(fix: harness.fix())

        #expect(flow.phase == .failed(ProximityVerdict.stale.finalMessage))
        #expect(ProximityVerdict.stale.finalMessage != ProximityVerdict.stale.message)
        #expect(harness.opener.steps == ["open"])
        #expect(harness.second.steps.isEmpty)
    }

    @Test func cancellationBlocksTheFirstAndAnyFurtherCommands() async {
        for cancelBeforeFirst in [true, false] {
            let harness = FlowHarness()
            harness.opener.script(open: [.failure(RemoteOpenError.notAvailable(""))], onOpen: cancelFlowTask)
            let flow = harness.flow(twoAccounts: true)
            let task = Task {
                if cancelBeforeFirst { cancelFlowTask() }
                await flow.open(fix: harness.fix())
            }
            await task.value

            #expect(flow.phase == .failed(CancellationError().userMessage))
            #expect(harness.opener.steps == (cancelBeforeFirst ? [] : ["open"]))
            #expect(harness.second.steps.isEmpty)
        }
    }

    @Test(arguments: [false, true])
    func countHintDoesNotAuthorizeAccessAndFreshMembershipWins(hasList: Bool) async {
        let harness = FlowHarness()
        var opening = harness.opening(door: .open)
        opening.hasCompartmentList = hasList
        harness.opener.script(open: [.success(opening)],
                              door: [.success(DoorReading(state: .closed))], closed: [.success(true)])
        let flow = harness.flow(expectedCount: 2)
        await flow.open(fix: harness.fix())
        await flow.watcherFinished()
        #expect(flow.phase == .finished)
        #expect(flow.displayShipmentCount == (hasList ? 1 : 2))
        #expect(flow.shipmentCount == 1 && !flow.covers("inpost:P2"))
    }

    @Test func acceptedMulticompartmentKeepsOneSessionAfterCallerCancellation() async {
        let harness = FlowHarness()
        var opening = harness.opening()
        // Brakuje numeru wybranej paczki, a druga występuje w dwóch zapisach.
        opening.shipmentNumbers = ["p-2", " P2 ", " ", "---"]
        harness.opener.script(open: [.success(opening)],
                              door: [.success(DoorReading(state: .open)), .success(DoorReading(state: .closed))],
                              closed: [.success(true)], onOpen: cancelFlowTask)
        let flow = harness.flow()
        #expect(flow.shipmentCount == 1)
        #expect(!flow.covers("inpost:P2"))

        let task = Task {
            await flow.open(fix: harness.fix())
            await flow.watcherFinished()
        }
        await task.value

        #expect(flow.phase == .finished)
        #expect(flow.shipmentCount == 2)
        #expect(flow.covers("inpost:P1"))
        #expect(flow.covers("inpost:P2"))
        #expect(!flow.covers("dhl:P2"))
        #expect(!flow.covers("inpost:P3"))
        #expect(harness.opener.steps == ["open", "door:open", "door:closed", "closed"])
        #expect(harness.finished.count == 1)
    }

    @Test func cancelledReopenLeavesTheCurrentSessionIntact() async {
        let harness = FlowHarness()
        harness.opener.script(open: [.success(harness.opening(door: .open))], closed: [.success(false), .success(true)])
        let flow = harness.flow()
        await flow.open(fix: harness.fix())
        await flow.confirmClosed()

        let task = Task {
            cancelFlowTask()
            await flow.reopen(fix: harness.fix())
        }
        await task.value
        #expect(flow.phase == .notClosed)
        #expect(flow.canReopen)
        await flow.confirmClosed()
        #expect(flow.phase == .finished)
        #expect(harness.opener.steps == ["open", "closed", "closed"])
    }

    @Test func doorThatFailsToOpenReleasesTheSession() async {
        for state in [DoorState.failed, .timedOut] {
            let harness = FlowHarness()
            var opening = harness.opening()
            opening.shipmentNumbers = ["P1", "P2"]
            harness.opener.script(open: [.success(opening)], door: [.success(DoorReading(state: state))])
            let flow = harness.flow()

            await flow.open(fix: harness.fix())

            guard case .failed = flow.phase else {
                Issue.record("automat nie otworzył skrytki, a przebieg nie zgłosił błędu")
                continue
            }
            #expect(harness.opener.steps == ["open", "door:open", "abandon"])
            #expect(harness.finished.count == 0)
            flow.reset()
            #expect(flow.shipmentCount == 1)
            #expect(!flow.covers("inpost:P2"))
        }
    }

    @Test func waitingStopsWhenTheOpenWindowPasses() async {
        let harness = FlowHarness()
        harness.opener.script(open: [.success(harness.opening(openWait: 6, poll: 2))],
                              door: [.success(DoorReading(state: .pending))])
        let flow = harness.flow()

        await flow.open(fix: harness.fix())

        guard case .failed = flow.phase else {
            Issue.record("po upływie okna powinien być błąd")
            return
        }
        // Pytania w 0, 2, 4 i 6 sekundzie; po ostatnim okno jest zamknięte.
        #expect(harness.opener.steps == ["open", "door:open", "door:open", "door:open", "door:open", "abandon"])
    }

    @Test func connectionHiccupDoesNotInterruptTheWait() async {
        let harness = FlowHarness()
        harness.opener.script(open: [.success(harness.opening())],
                              door: [.failure(HTTPError.transport("timeout")), .success(DoorReading(state: .open))],
                              closed: [.success(true)])
        let flow = harness.flow()

        await flow.open(fix: harness.fix())

        #expect(flow.phase == .open)
        #expect(harness.opener.steps.contains("abandon") == false)
    }

    @Test func carrierErrorWhileWaitingEndsTheAttempt() async {
        let harness = FlowHarness()
        harness.opener.script(open: [.success(harness.opening())], door: [.failure(RemoteOpenError.sessionExpired)])
        let flow = harness.flow()

        await flow.open(fix: harness.fix())

        #expect(flow.phase == .failed(RemoteOpenError.sessionExpired.description))
        #expect(harness.opener.steps.last == "abandon")
    }

    @Test func openDoorKeepsTheFlowWaitingForTheUser() async {
        let harness = FlowHarness()
        harness.opener.script(open: [.success(harness.opening(door: .open))],
                              door: [.success(DoorReading(state: .open))],
                              closed: [.success(false), .success(false), .success(true)])
        let flow = harness.flow()
        await flow.open(fix: harness.fix())

        await flow.confirmClosed()
        #expect(flow.phase == .notClosed)
        #expect(flow.note == nil)
        #expect(flow.blocksDismissal == false)
        #expect(harness.finished.count == 0)

        await flow.confirmClosed()
        #expect(flow.phase == .notClosed)
        await flow.confirmClosed()
        #expect(flow.phase == .finished)
        #expect(harness.finished.count == 1)
    }

    @Test func failedDoorCheckIsExplainedAndRepeatable() async {
        let harness = FlowHarness()
        harness.opener.script(open: [.success(harness.opening(door: .open))],
                              closed: [.failure(HTTPError.transport("offline")), .success(true)])
        let flow = harness.flow()
        await flow.open(fix: harness.fix())

        await flow.confirmClosed()
        #expect(flow.phase == .notClosed)
        #expect(flow.note == "Nie udało się sprawdzić drzwiczek: Brak połączenia z przewoźnikiem. Sprawdź internet i spróbuj ponownie.")

        await flow.confirmClosed()
        #expect(flow.phase == .finished)
        #expect(flow.note == nil)
    }

    @Test func closeWindowEndsWithAFinalDoorCheck() async {
        let harness = FlowHarness()
        harness.opener.script(open: [.success(harness.opening(door: .open, closeWait: 5, poll: 2))],
                              door: [.success(DoorReading(state: .open))], closed: [.success(false)])
        let flow = harness.flow()

        await flow.open(fix: harness.fix())
        await flow.watcherFinished()

        #expect(flow.phase == .notClosed)
        #expect(flow.note == "Minął czas na odbiór, a automat nadal widzi otwartą skrytkę.")
        #expect(harness.opener.steps == ["open", "door:closed", "door:closed", "closed"])
    }

    @Test func reopeningNeedsANearbyFixAndRespectsTheLimit() async {
        let harness = FlowHarness()
        harness.opener.script(open: [.success(harness.opening(door: .open))],
                              reopen: [.success(harness.opening(door: .open, canReopen: true)),
                                       .failure(RemoteOpenError.limitReached)],
                              door: [.success(DoorReading(state: .open))])
        let flow = harness.flow()
        await flow.open(fix: harness.fix())

        await flow.reopen(fix: harness.fix(400))
        #expect(flow.phase == .open)
        #expect(flow.note?.contains("od automatu") == true)
        #expect(harness.opener.steps.contains("reopen") == false)

        await flow.reopen(fix: harness.fix())
        #expect(flow.phase == .open)
        #expect(flow.note == nil)
        #expect(harness.opener.steps.filter { $0 == "reopen" }.count == 1)

        await flow.reopen(fix: harness.fix())
        #expect(flow.phase == .open)
        #expect(flow.canReopen == false)
        #expect(flow.note == RemoteOpenError.limitReached.description)

        await flow.reopen(fix: harness.fix())
        #expect(harness.opener.steps.filter { $0 == "reopen" }.count == 2)
    }

    @Test func leavingWithAnOpenDoorChecksOnceMoreInTheBackground() async {
        let harness = FlowHarness()
        harness.opener.script(open: [.success(harness.opening(door: .open))], closed: [.success(false), .success(true)])
        let flow = harness.flow()
        await flow.open(fix: harness.fix())
        await flow.confirmClosed()
        #expect(flow.phase == .notClosed)

        flow.leave()
        for _ in 0..<50 where harness.finished.count == 0 {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
        }

        #expect(harness.opener.steps.filter { $0 == "closed" }.count == 2)
        #expect(harness.finished.count == 1)
    }
}

@MainActor
@Suite struct RemoteOpenStoreTests {
    private func readyParcel(consent: Bool? = true) -> Parcel {
        var parcel = makeParcel(.inpost, "P1", .readyForPickup, sender: "Sklep")
        parcel.pickupCode = "482913"
        parcel.canOpenRemotely = consent
        parcel.pickupPoint = PickupPoint(name: "WAW123M", location: locker)
        return parcel
    }

    @Test func buttonAppearsOnlyForParcelsThatCanBeOpened() async throws {
        let opener = FakeOpener(.inpost, parcels: [readyParcel()])
        let harness = Harness(providers: [opener])
        let store = harness.makeStore()
        let account = try harness.addAccount(store, carrier: .inpost)
        _ = await store.refresh(reason: .manual)

        #expect(store.canOpenRemotely("inpost:P1"))
        #expect(store.detail(for: "inpost:P1")?.canOpenRemotely == true)
        let flow = try #require(store.makeRemoteOpenFlow(for: "inpost:P1"))
        #expect(flow.shipmentNumber == "P1")
        #expect(flow.target == locker)
        #expect(flow.pointName == "WAW123M")
        #expect(flow.carrier == .inpost)

        // Bez zapisanej sesji nie ma z czego wysłać polecenia.
        harness.secrets.removeSecrets(for: account.id)
        #expect(store.makeRemoteOpenFlow(for: "inpost:P1") == nil)
        #expect(store.makeRemoteOpenFlow(for: "inpost:unknown") == nil)
    }

    @Test func markingWhileWaitingForLocationBlocksAnAlreadyPresentedFlow() async throws {
        let parcel = readyParcel()
        let opener = FakeOpener(.inpost, parcels: [parcel])
        let harness = Harness(providers: [opener])
        let store = harness.makeStore()
        try harness.addAccount(store, carrier: .inpost)
        await store.refresh(reason: .manual)
        let flow = try #require(store.makeRemoteOpenFlow(for: parcel.id))
        store.setPickedUp(parcel.id, pickedUp: true)
        await flow.open(fix: DeviceFix(location: locker, accuracy: 3, date: testNow))
        #expect(flow.phase == .failed(RemoteOpenError.notAvailable("").description))
        #expect(opener.steps.isEmpty)
        #expect(store.makeRemoteOpenFlow(for: parcel.id) == nil)
    }

    @Test func parcelWithoutConsentHasNoButton() async throws {
        let opener = FakeOpener(.inpost, parcels: [readyParcel(consent: nil)])
        let harness = Harness(providers: [opener])
        let store = harness.makeStore()
        try harness.addAccount(store, carrier: .inpost)
        _ = await store.refresh(reason: .manual)

        #expect(store.canOpenRemotely("inpost:P1") == false)
        #expect(store.detail(for: "inpost:P1")?.canOpenRemotely == false)
        #expect(store.makeRemoteOpenFlow(for: "inpost:P1") == nil)
    }

    @Test func carrierWithoutRemoteOpeningHasNoButton() async throws {
        var parcel = makeParcel(.dpd, "D1", .readyForPickup)
        parcel.canOpenRemotely = true
        parcel.pickupPoint = PickupPoint(name: "DPD Pickup", location: locker)
        let harness = Harness(providers: [FakeProvider(.dpd, parcels: [parcel])])
        let store = harness.makeStore()
        try harness.addAccount(store, carrier: .dpd)
        _ = await store.refresh(reason: .manual)

        #expect(store.canOpenRemotely("dpd:D1") == false)
        #expect(store.makeRemoteOpenFlow(for: "dpd:D1") == nil)
    }

    @Test func demoStoreNeverOffersRemoteOpening() {
        let store = AppStore.demo(now: { testNow }, calendar: testCalendar)
        for tracked in store.parcels {
            #expect(store.canOpenRemotely(tracked.id) == false)
            #expect(store.makeRemoteOpenFlow(for: tracked.id) == nil)
        }
    }

    @Test func consentSurvivesMergingTwoAccounts() {
        var first = makeParcel(.inpost, "P1", .readyForPickup)
        first.canOpenRemotely = nil
        var second = makeParcel(.inpost, "P1", .readyForPickup)
        second.canOpenRemotely = true
        #expect(ParcelMerger.richer(first, second).canOpenRemotely == true)
        #expect(ParcelMerger.richer(second, first).canOpenRemotely == true)
        second.canOpenRemotely = false
        #expect(ParcelMerger.richer(first, second).canOpenRemotely != true)
    }

    @Test func staleConsentIsNotCarriedForward() {
        var old = makeParcel(.inpost, "P1", .readyForPickup)
        old.canOpenRemotely = true
        let fresh = makeParcel(.inpost, "P1", .delivered)
        #expect(ParcelMerger.carryingForward(fresh, from: old).canOpenRemotely == nil)
    }

    @Test func consentRoundTripsThroughStorage() throws {
        var parcel = makeParcel(.inpost, "P1", .readyForPickup)
        parcel.canOpenRemotely = true
        let decoded = try AppJSON.decode(Parcel.self, from: try AppJSON.encode(parcel))
        #expect(decoded.canOpenRemotely == true)
        // Zapis sprzed tej wersji nie ma pola.
        let legacy = try AppJSON.decode(Parcel.self, from: try AppJSON.encode(makeParcel(.inpost, "P2", .inTransit)))
        #expect(legacy.canOpenRemotely == nil)
    }
}
