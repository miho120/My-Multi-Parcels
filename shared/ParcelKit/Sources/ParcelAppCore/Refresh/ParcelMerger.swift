import Foundation
import ParcelKit

/// Wynik odpytania jednego konta przewoźnika.
public struct AccountFetch: Sendable {
    public var accountID: String
    public var carrier: Carrier
    /// `nil`, gdy odpytanie się nie powiodło (wtedy paczki konta zostają bez zmian).
    public var parcels: [Parcel]?
    /// Pierwsza udana synchronizacja konta: paczki są „linią bazową” i nie generują powiadomień.
    public var isBaseline: Bool
    /// Czy `parcels` zawiera komplet paczek nadanych. `false`, gdy osobne zapytanie o nadane się nie powiodło —
    /// wtedy brak paczki nadanej w wyniku nie znaczy, że zniknęła u przewoźnika.
    public var includesSent: Bool
    /// Paczki nadane po raz pierwszy pobrane z tego konta: są linią bazową niezależnie od `isBaseline`.
    public var isSentBaseline: Bool
    /// Absence from a list of changes is not evidence that a parcel disappeared.
    public var incomingIsPartial: Bool
    public var sentIsPartial: Bool

    public init(accountID: String, carrier: Carrier, parcels: [Parcel]?, isBaseline: Bool = false,
                includesSent: Bool = true, isSentBaseline: Bool = false,
                incomingIsPartial: Bool = false, sentIsPartial: Bool = false) {
        self.accountID = accountID
        self.carrier = carrier
        self.parcels = parcels
        self.isBaseline = isBaseline
        self.includesSent = includesSent
        self.isSentBaseline = isSentBaseline
        self.incomingIsPartial = incomingIsPartial
        self.sentIsPartial = sentIsPartial
    }
}

/// Wynik śledzenia paczki dodanej ręcznie.
public struct ManualFetch: Sendable {
    public var manual: ManualParcel
    /// `nil`, gdy przewoźnik nie zna numeru albo śledzenie się nie powiodło.
    public var parcel: Parcel?
    public var isBaseline: Bool

    public init(manual: ManualParcel, parcel: Parcel?, isBaseline: Bool = false) {
        self.manual = manual
        self.parcel = parcel
        self.isBaseline = isBaseline
    }
}

/// Zmiana zauważona podczas synchronizacji — podstawa powiadomień.
public struct ParcelChange: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        /// Nowa paczka na koncie.
        case added
        /// Zmienił się status (znormalizowany albo surowy kod przewoźnika).
        case statusChanged(from: ParcelStatus, rawFrom: String?)
    }

    public var kind: Kind
    public var parcel: Parcel
    public var accountIDs: [String]

    public init(kind: Kind, parcel: Parcel, accountIDs: [String]) {
        self.kind = kind
        self.parcel = parcel
        self.accountIDs = accountIDs
    }

    public var parcelID: String { parcel.id }
}

public struct MergeResult: Sendable {
    public var parcels: [TrackedParcel]
    public var changes: [ParcelChange]
}

/// Scala świeże dane przewoźników z paczkami w pamięci i wykrywa zmiany.
public enum ParcelMerger {
    /// Po ilu kolejnych udanych odpytaniach bez paczki uznajemy, że zniknęła z konta.
    static let missesBeforeGone = 2

    public static func merge(existing: [TrackedParcel], accounts: [AccountFetch], manual: [ManualFetch] = [],
                             now: Date) -> MergeResult {
        var byID: [String: TrackedParcel] = [:]
        var order: [String] = []
        for tracked in existing {
            if byID[tracked.id] == nil { order.append(tracked.id) }
            byID[tracked.id] = tracked
        }
        var changes: [String: ParcelChange] = [:]
        var touched = Set<String>()

        func apply(_ fresh: Parcel, accountID: String?, isBaseline: Bool, isShared: Bool = false) {
            let id = fresh.id
            if var tracked = byID[id] {
                let old = tracked.parcel
                // Ta sama paczka z dwóch źródeł w jednym przebiegu: zostaje bogatszy / nowszy zapis.
                var merged = touched.contains(id) ? richer(old, fresh) : carryingForward(fresh, from: old)
                // Some carriers remove the phone as soon as they record a missed delivery.
                // Keep it for the same round only. A new dispatch must supply its own driver.
                if let accountID, tracked.accountIDs.contains(accountID), merged.isMissedDeliveryAttempt,
                   fresh.courierPhone?.nilIfBlank == nil, merged.courierPhone?.nilIfBlank == nil,
                   fresh.courierName?.nilIfBlank == nil || fresh.courierName == old.courierName,
                   tracked.courierDialNumber(at: now) != nil {
                    merged.courierPhone = old.courierPhone
                    merged.courierName = old.courierName
                }
                // Numer widoczny teraz na innym koncie nie dziedziczy adresata z poprzedniego odczytu.
                if let accountID, !tracked.accountIDs.contains(accountID), !touched.contains(id) {
                    merged.recipient = fresh.recipient
                    merged.recipientPhone = fresh.recipientPhone
                }
                // Paczka z udostępnienia bez własnego konta: publiczne śledzenie nie zna kodu odbioru
                // i bywa spóźnione względem tego, co przekazała druga osoba.
                if isShared, accountID == nil, tracked.accountIDs.isEmpty {
                    merged = keepingShared(merged, from: old)
                }
                tracked.parcel = merged
                tracked.lastSeenAt = now
                tracked.goneAt = nil
                if let accountID {
                    if !tracked.accountIDs.contains(accountID) {
                        tracked.accountIDs.append(accountID)
                        tracked.accountIDs.sort()
                    }
                    tracked.misses[accountID] = nil
                } else {
                    tracked.isManual = true
                }
                if isStatusChange(from: old, to: merged) {
                    tracked.changedAt = now
                    if !isBaseline, changes[id] == nil {
                        changes[id] = ParcelChange(kind: .statusChanged(from: old.status, rawFrom: old.rawStatus), parcel: merged,
                                                   accountIDs: tracked.accountIDs)
                    } else if var change = changes[id] {
                        change.parcel = merged
                        changes[id] = change
                    }
                }
                byID[id] = tracked
            } else {
                var tracked = TrackedParcel(parcel: fresh, accountIDs: accountID.map { [$0] } ?? [], isManual: accountID == nil,
                                            firstSeenAt: now)
                if !isBaseline {
                    tracked.changedAt = now
                    changes[id] = ParcelChange(kind: .added, parcel: fresh, accountIDs: tracked.accountIDs)
                }
                byID[id] = tracked
                order.append(id)
            }
            touched.insert(id)
        }

        for fetch in accounts where !fetch.carrier.isMarketplace {
            guard let parcels = fetch.parcels else { continue }
            var present = Set<String>()
            for var parcel in parcels {
                let wasSent = parcel.isOutgoing
                // A sender-side change alone must not replace the recipient's PIN on a
                // shipment sent to another number of the same user.
                if parcel.isOutgoing, let known = byID[parcel.id], !known.parcel.isOutgoing, !known.isFinished,
                   !touched.contains(parcel.id), accounts.contains(where: {
                       $0.incomingIsPartial && known.accountIDs.contains($0.accountID)
                   }) {
                    parcel = richer(known.parcel, parcel)
                    parcel.pickupCode = known.parcel.pickupCode
                    parcel.qrCode = known.parcel.qrCode
                }
                present.insert(parcel.id)
                apply(parcel, accountID: fetch.accountID,
                      isBaseline: fetch.isBaseline || (wasSent && fetch.isSentBaseline))
            }
            // Paczki, których konto już nie zwraca.
            for id in order {
                guard var tracked = byID[id], tracked.accountIDs.contains(fetch.accountID), !present.contains(id) else { continue }
                // Lista nadanych nie doszła — o paczkach nadanych nic nowego nie wiemy.
                if tracked.parcel.isOutgoing ? (!fetch.includesSent || fetch.sentIsPartial) : fetch.incomingIsPartial { continue }
                let count = (tracked.misses[fetch.accountID] ?? 0) + 1
                if count >= missesBeforeGone {
                    tracked.detachAccount(fetch.accountID)
                    if tracked.accountIDs.isEmpty, !tracked.isManual, tracked.goneAt == nil {
                        tracked.goneAt = now
                    }
                } else {
                    tracked.misses[fetch.accountID] = count
                }
                byID[id] = tracked
            }
        }

        for fetch in manual {
            if let parcel = fetch.parcel {
                apply(parcel, accountID: nil, isBaseline: fetch.isBaseline, isShared: fetch.manual.sharedFrom != nil)
            } else if byID[fetch.manual.id] == nil {
                // Numer jeszcze nieznany przewoźnikowi — paczka i tak jest na liście.
                let record = placeholder(for: fetch.manual, now: now)
                byID[record.id] = record
                order.append(record.id)
            }
        }

        // Serwisy zakupowe (Allegro) na końcu: ich zamówienia to paczki przewoźników, więc gdy tę samą przesyłkę
        // zwraca konto przewoźnika albo użytkownik dodał ją ręcznie, wpis z serwisu tylko uzupełnia tamten.
        let marketplaceIDs = Set(accounts.filter { $0.carrier.isMarketplace }.map(\.accountID))
        var removed = Set<String>()
        for fetch in accounts where fetch.carrier.isMarketplace {
            guard let parcels = fetch.parcels else { continue }
            var direct: [String: String] = [:]
            for id in order {
                guard let tracked = byID[id],
                      tracked.isManual || tracked.accountIDs.contains(where: { !marketplaceIDs.contains($0) }) else { continue }
                for number in numbers(of: tracked.parcel) {
                    direct[number] = id
                }
            }
            var present = Set<String>()
            var takenOver = Set<String>()
            for parcel in parcels {
                if let directID = numbers(of: parcel).lazy.compactMap({ direct[$0] }).first, var tracked = byID[directID] {
                    tracked.parcel.carrierTitle = tracked.parcel.carrierTitle?.nilIfBlank ?? parcel.carrierTitle
                    tracked.parcel.sender = tracked.parcel.sender?.nilIfBlank ?? parcel.sender
                    byID[directID] = tracked
                    if parcel.id != directID {
                        takenOver.insert(parcel.id)
                    }
                    continue
                }
                present.insert(parcel.id)
                apply(parcel, accountID: fetch.accountID, isBaseline: fetch.isBaseline)
            }
            // Jedna lista zamówień to komplet — wpis, którego już w niej nie ma, nie czeka na drugie potwierdzenie.
            for id in order {
                guard var tracked = byID[id], tracked.accountIDs.contains(fetch.accountID), !present.contains(id) else { continue }
                tracked.detachAccount(fetch.accountID)
                if tracked.accountIDs.isEmpty, !tracked.isManual {
                    if takenOver.contains(id) || !tracked.parcel.status.isTerminal {
                        // Zamówienie dostało numer przesyłki albo przejął je przewoźnik — stary wpis byłby duplikatem.
                        byID[id] = nil
                        removed.insert(id)
                        changes[id] = nil
                        continue
                    }
                    if tracked.goneAt == nil {
                        tracked.goneAt = now
                    }
                }
                byID[id] = tracked
            }
        }
        if !removed.isEmpty {
            order.removeAll { removed.contains($0) }
        }

        // Dopiero po połączeniu wszystkich źródeł znamy ostateczny stan tej przesyłki.
        for old in existing where old.markedPickedUpAt != nil || old.importedPickupQR != nil {
            byID[old.id]?.reconcileLocalPickup(previous: old.parcel)
        }
        let parcels = order.compactMap { byID[$0] }
        let ordered = order.compactMap { changes[$0] }
        return MergeResult(parcels: parcels, changes: ordered)
    }

    /// Numery, pod którymi paczka jest znana: wyświetlany oraz ten z identyfikatoru (DPD pokazuje numer Allegro,
    /// a identyfikuje paczkę własnym listem przewozowym). Zbyt krótkie numery nie służą do dopasowań.
    static func numbers(of parcel: Parcel) -> [String] {
        var result = [Parcel.normalizeNumber(parcel.trackingNumber)]
        if let separator = parcel.id.firstIndex(of: ":") {
            let fromID = Parcel.normalizeNumber(String(parcel.id[parcel.id.index(after: separator)...]))
            if !result.contains(fromID) {
                result.append(fromID)
            }
        }
        return result.filter { $0.count >= 6 }
    }

    /// Dodaje do listy paczkę ręczną przed pierwszym odpytaniem przewoźnika.
    public static func placeholder(for manual: ManualParcel, now: Date) -> TrackedParcel {
        var parcel = Parcel(carrier: manual.carrier, trackingNumber: manual.number, status: .unknown)
        parcel.direction = manual.direction
        return TrackedParcel(parcel: parcel, isManual: true, firstSeenAt: now)
    }

    /// Czy zmiana między dwoma odczytami jest zmianą statusu wartą odnotowania.
    static func isStatusChange(from old: Parcel, to new: Parcel) -> Bool {
        if old.status != new.status { return true }
        let oldRaw = old.rawStatus?.nilIfBlank?.uppercased()
        let newRaw = new.rawStatus?.nilIfBlank?.uppercased()
        if let oldRaw, let newRaw, oldRaw != newRaw { return true }
        return false
    }

    /// Świeży zapis uzupełniony o dane, które przewoźnik przestaje zwracać w późniejszych etapach.
    static func carryingForward(_ fresh: Parcel, from old: Parcel) -> Parcel {
        var result = fresh
        result.sender = fresh.sender?.nilIfBlank ?? old.sender
        result.recipient = fresh.recipient?.nilIfBlank ?? (fresh.direction == old.direction ? old.recipient : nil)
        result.carrierTitle = fresh.carrierTitle?.nilIfBlank ?? old.carrierTitle
        result.recipientPhone = fresh.recipientPhone?.nilIfBlank ?? (fresh.direction == old.direction ? old.recipientPhone : nil)
        result.shippedAt = fresh.shippedAt ?? old.shippedAt
        result.originPlace = fresh.originPlace?.nilIfBlank ?? old.originPlace
        result.destinationPlace = fresh.destinationPlace?.nilIfBlank ?? old.destinationPlace
        result.sizeLabel = fresh.sizeLabel?.nilIfBlank ?? old.sizeLabel
        result.deliveryMethod = fresh.deliveryMethod ?? old.deliveryMethod
        result.pickupPoint = fresh.pickupPoint ?? old.pickupPoint
        result.deliveredAt = fresh.deliveredAt ?? (fresh.status == .delivered ? old.deliveredAt : nil)
        if fresh.events.isEmpty {
            result.events = old.events
        }
        // Gdy status się zmienił, a przewoźnik nie podał daty zmiany, stara data wprowadzałaby w błąd.
        if fresh.statusChangedAt == nil, fresh.status == old.status {
            result.statusChangedAt = old.statusChangedAt
        }
        return result
    }

    /// Świeży zapis paczki z udostępnienia: zostają dane, które zna tylko osoba udostępniająca (kod, termin),
    /// a status nie cofa się do wcześniejszego etapu.
    static func keepingShared(_ merged: Parcel, from old: Parcel) -> Parcel {
        var result = merged
        if old.status.progressRank > merged.status.progressRank {
            result.status = old.status
            result.rawStatus = old.rawStatus
            result.statusText = old.statusText
            result.statusChangedAt = old.statusChangedAt
        }
        if !result.status.isTerminal {
            result.pickupCode = merged.pickupCode?.nilIfBlank ?? old.pickupCode
            result.qrCode = merged.qrCode?.nilIfBlank ?? old.qrCode
            result.pickupDeadline = merged.pickupDeadline ?? old.pickupDeadline
        }
        return result
    }

    /// Nakłada stan z udostępnienia na paczkę, która już jest na liście (np. dodaną wcześniej ręcznie).
    static func applyingShared(_ snapshot: Parcel, to old: Parcel) -> Parcel {
        var result = old
        if snapshot.status.progressRank >= old.status.progressRank {
            result.status = snapshot.status
            result.rawStatus = nil
            result.statusText = snapshot.statusText
            result.statusChangedAt = snapshot.statusChangedAt
        }
        result.sender = old.sender?.nilIfBlank ?? snapshot.sender
        result.pickupPoint = snapshot.pickupPoint ?? old.pickupPoint
        result.pickupCode = snapshot.pickupCode?.nilIfBlank ?? old.pickupCode
        result.qrCode = snapshot.qrCode?.nilIfBlank ?? old.qrCode
        result.pickupDeadline = snapshot.pickupDeadline ?? old.pickupDeadline
        return result
    }

    /// Z dwóch zapisów tej samej paczki wybiera dalej zaawansowany, uzupełniając braki drugim.
    static func richer(_ a: Parcel, _ b: Parcel) -> Parcel {
        let preferB: Bool
        if a.status.progressRank != b.status.progressRank {
            preferB = b.status.progressRank > a.status.progressRank
        } else {
            preferB = b.events.count > a.events.count
        }
        let primary = preferB ? b : a
        let secondary = preferB ? a : b
        var result = carryingForward(primary, from: secondary)
        // Paczka widoczna i jako odbierana, i jako nadana (wysłana na własny drugi numer) jest przede wszystkim do odebrania.
        result.direction = a.isOutgoing && b.isOutgoing ? .outgoing : .incoming
        if a.direction != b.direction {
            let incoming = a.isOutgoing ? b : a
            result.recipient = incoming.recipient
            result.recipientPhone = incoming.recipientPhone
        }
        result.pickupCode = primary.pickupCode?.nilIfBlank ?? secondary.pickupCode
        result.qrCode = primary.qrCode?.nilIfBlank ?? secondary.qrCode
        // Wystarczy, że jedno z kont może otworzyć skrytkę — przy otwieraniu aplikacja i tak pyta konta po kolei.
        if primary.canOpenRemotely == true || secondary.canOpenRemotely == true {
            result.canOpenRemotely = true
        }
        result.pickupDeadline = primary.pickupDeadline ?? secondary.pickupDeadline
        result.etaFrom = primary.etaFrom ?? secondary.etaFrom
        result.etaTo = primary.etaTo ?? secondary.etaTo
        if a.direction != b.direction {
            let incoming = a.isOutgoing ? b : a
            result.courierName = incoming.courierName
            result.courierPhone = incoming.courierPhone
        } else if primary.courierPhone?.nilIfBlank == nil, primary.status == secondary.status,
                  primary.courierName == nil || primary.courierName == secondary.courierName {
            result.courierName = secondary.courierName
            result.courierPhone = secondary.courierPhone
        }
        return result
    }

    /// Usuwa z pamięci paczki zakończone dawniej niż `historyDays` dni temu.
    public static func prune(_ parcels: [TrackedParcel], historyDays: Int, manualIDs: Set<String>, now: Date) -> [TrackedParcel] {
        guard historyDays > 0 else { return parcels }
        let limit = Double(historyDays) * 86_400
        return parcels.filter { tracked in
            guard tracked.isFinished, let finishedAt = tracked.finishedAt else { return true }
            if manualIDs.contains(tracked.id), !tracked.parcel.status.isTerminal { return true }
            return now.timeIntervalSince(finishedAt) < limit
        }
    }
}
