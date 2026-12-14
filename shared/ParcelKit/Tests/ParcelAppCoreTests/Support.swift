import Foundation
@testable import ParcelAppCore
import ParcelKit

/// Zegar testowy: czas stoi w miejscu, dopóki test go nie przesunie.
final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ date: Date) {
        current = date
    }

    var now: Date {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    func advance(_ seconds: TimeInterval) {
        lock.lock()
        current = current.addingTimeInterval(seconds)
        lock.unlock()
    }
}

/// Wtorek 8 grudnia 2026, 10:00 czasu polskiego.
let testNow: Date = warsaw(2026, 12, 8, 10)

func warsaw(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
    var parts = DateComponents()
    parts.year = year
    parts.month = month
    parts.day = day
    parts.hour = hour
    parts.minute = minute
    return TolerantDate.warsawCalendar.date(from: parts)!
}

let testCalendar = TolerantDate.warsawCalendar

class FakeProvider: CarrierProvider, @unchecked Sendable {
    let carrier: Carrier
    private let lock = NSLock()
    private var storedResult: Result<[Parcel], Error>
    private var callCount = 0

    init(_ carrier: Carrier, parcels: [Parcel] = []) {
        self.carrier = carrier
        storedResult = .success(parcels)
    }

    var calls: Int {
        lock.lock()
        defer { lock.unlock() }
        return callCount
    }

    func set(_ parcels: [Parcel]) {
        lock.lock()
        storedResult = .success(parcels)
        lock.unlock()
    }

    func fail(_ error: Error) {
        lock.lock()
        storedResult = .failure(error)
        lock.unlock()
    }

    func fetchParcels(_ context: ProviderContext) async throws -> [Parcel] {
        try nextResult().get()
    }

    private func nextResult() -> Result<[Parcel], Error> {
        lock.lock()
        defer { lock.unlock() }
        callCount += 1
        return storedResult
    }
}

/// Dostawca z osobną listą paczek nadanych (jak InPost, DHL, DPD).
final class FakeSentProvider: FakeProvider, SentParcelsProvider, @unchecked Sendable {
    private let sentLock = NSLock()
    private var sentResult: Result<[Parcel], Error> = .success([])
    private var sentCallCount = 0

    var sentCalls: Int {
        sentLock.lock()
        defer { sentLock.unlock() }
        return sentCallCount
    }

    func setSent(_ parcels: [Parcel]) {
        sentLock.lock()
        sentResult = .success(parcels)
        sentLock.unlock()
    }

    func failSent(_ error: Error) {
        sentLock.lock()
        sentResult = .failure(error)
        sentLock.unlock()
    }

    func fetchSentParcels(_ context: ProviderContext) async throws -> [Parcel] {
        try nextSentResult().get()
    }

    private func nextSentResult() -> Result<[Parcel], Error> {
        sentLock.lock()
        defer { sentLock.unlock() }
        sentCallCount += 1
        return sentResult
    }
}

final class FakeTracker: NumberTracker, @unchecked Sendable {
    let carrier: Carrier
    /// Udaje klienta, który otwiera stronę przewoźnika w przeglądarce aplikacji.
    let usesBrowser: Bool
    private let gate: Gate?
    private let lock = NSLock()
    private var parcel: Parcel?
    private var error: (any Error)?
    private var count = 0

    init(_ carrier: Carrier, parcel: Parcel? = nil, usesBrowser: Bool = false, gate: Gate? = nil) {
        self.carrier = carrier
        self.parcel = parcel
        self.usesBrowser = usesBrowser
        self.gate = gate
    }

    func set(_ parcel: Parcel?) {
        lock.lock()
        self.parcel = parcel
        lock.unlock()
    }

    /// Następne zapytania kończą się tym błędem (`nil` przywraca zwykłe odpowiedzi).
    func fail(_ error: (any Error)?) {
        lock.lock()
        self.error = error
        lock.unlock()
    }

    var calls: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    func track(number: String, keys: APIKeys, http: HTTPSession) async throws -> Parcel? {
        await gate?.wait()
        return try current().get()
    }

    private func current() -> Result<Parcel?, any Error> {
        lock.lock()
        defer { lock.unlock() }
        count += 1
        if let error { return .failure(error) }
        return .success(parcel)
    }
}

/// Zatrzymuje atrapę do chwili zwolnienia — do sprawdzania, co dzieje się w trakcie długiego zapytania.
actor Gate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        for waiter in waiters {
            waiter.resume()
        }
        waiters = []
    }
}

struct NoTransport: HTTPTransport {
    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        throw HTTPError.transport("brak sieci w testach")
    }
}

/// Komplet atrap dla `AppStore`.
struct Harness {
    let clock = TestClock(testNow)
    let files = MemoryFileStore()
    let secrets = MemorySecretStore()
    let cloud = MemoryKeyValueSync()
    let poster = RecordingNotificationPoster()
    let providers: [Carrier: FakeProvider]
    let trackers: [Carrier: FakeTracker]

    init(providers: [FakeProvider] = [], trackers: [FakeTracker] = []) {
        var providerMap: [Carrier: FakeProvider] = [:]
        for provider in providers { providerMap[provider.carrier] = provider }
        self.providers = providerMap
        var trackerMap: [Carrier: FakeTracker] = [:]
        for tracker in trackers { trackerMap[tracker.carrier] = tracker }
        self.trackers = trackerMap
    }

    var deps: AppDependencies {
        let clock = clock
        let providers = providers
        let trackers = trackers
        let engine = RefreshEngine(transport: NoTransport(), secretStore: secrets,
                                   providerFor: { providers[$0] }, trackerFor: { carrier, _, _ in trackers[carrier] },
                                   now: { clock.now })
        return AppDependencies(files: files, secrets: secrets, cloud: cloud, notifications: poster, engine: engine,
                               now: { clock.now }, calendar: testCalendar)
    }

    @MainActor func makeStore() -> AppStore {
        AppStore(deps: deps, hasPro: true)
    }

    /// Dodaje numer i zalogowane konto przewoźnika.
    @MainActor @discardableResult
    func addAccount(_ store: AppStore, carrier: Carrier, phone: String = "600100200", alias: String = "Prywatny") throws -> CarrierAccount {
        let profile = try store.profiles.first { $0.phone == phone } ?? store.addProfile(phone: phone, alias: alias)
        let pending = try store.deps.engine.beginLogin(carrier: carrier, profileID: profile.id, login: phone,
                                                      confirmedNoticeVersion: CarrierConnectionNotice.version)
        secrets.save(AccountSecrets(accessToken: "token", deviceID: "device"), for: pending.accountID)
        return try store.completeLogin(pending)
    }
}

func makeParcel(_ carrier: Carrier = .inpost, _ number: String, _ status: ParcelStatus, raw: String? = nil,
                sender: String? = nil, changed: Date? = nil) -> Parcel {
    var parcel = Parcel(carrier: carrier, trackingNumber: number, status: status)
    parcel.rawStatus = raw
    parcel.sender = sender
    parcel.statusChangedAt = changed
    return parcel
}

/// Paczka nadana przez użytkownika.
func makeSent(_ carrier: Carrier = .inpost, _ number: String, _ status: ParcelStatus, raw: String? = nil,
              recipient: String? = nil, changed: Date? = nil) -> Parcel {
    var parcel = makeParcel(carrier, number, status, raw: raw, changed: changed)
    parcel.direction = .outgoing
    parcel.recipient = recipient
    return parcel
}

func track(_ parcel: Parcel, accounts: [String] = [], manual: Bool = false, firstSeen: Date = testNow) -> TrackedParcel {
    TrackedParcel(parcel: parcel, accountIDs: accounts, isManual: manual, firstSeenAt: firstSeen)
}
