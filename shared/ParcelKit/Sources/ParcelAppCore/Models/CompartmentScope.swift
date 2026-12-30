import ParcelKit

/// Wspólny automat i te same konta odbiorcy wyznaczają tylko zbiór kandydatów.
/// O przynależności rozstrzyga wyłącznie zestaw numerów potwierdzony przez InPost.
struct CompartmentScope: Hashable {
    private let accounts: [String]
    private let point: String

    init?(_ tracked: TrackedParcel) {
        let parcel = tracked.parcel
        guard tracked.isWaitingForPickup, parcel.carrier == .inpost, parcel.deliveryMethod == .locker,
              let name = parcel.pickupPoint?.name?.nilIfBlank else { return nil }
        let ids = tracked.accountIDs.filter { tracked.role(for: $0)?.receives == true }
        guard !ids.isEmpty else { return nil }
        accounts = ids.sorted()
        point = name.uppercased()
    }

    /// Odczyt przyrostowy może zawierać tylko ostatnią paczkę dołożoną do skrytki.
    /// Uzupełnienia wyliczamy z bieżących danych przed filtrowaniem, nigdy ich nie
    /// zapisujemy. Wycofanie informacji przez InPost usuwa też powiązanie drugiej paczki.
    static func confirmedPeers(in records: some Sequence<TrackedParcel>) -> [String: MultiCompartment] {
        var scopes: [Self: [TrackedParcel]] = [:]
        for record in records {
            if let scope = Self(record) { scopes[scope, default: []].append(record) }
        }
        var matches: [String: Set<MultiCompartment>] = [:]
        for parcels in scopes.values where parcels.count > 1 {
            let unmarked = parcels.filter { $0.activeMultiCompartment == nil }
            guard !unmarked.isEmpty else { continue }
            var known: [MultiCompartment: [String]] = [:]
            for record in parcels {
                if let group = record.activeMultiCompartment {
                    known[group, default: []].append(record.parcel.trackingNumber)
                }
            }
            for (group, numbers) in known {
                let missing = group.count - numbers.count
                if missing == 1 {
                    for candidate in unmarked {
                        let number = candidate.parcel.trackingNumber
                        if MultiCompartment(shipmentNumber: number, shipmentNumbers: numbers) == group {
                            matches[candidate.id, default: []].insert(group)
                        }
                    }
                } else if missing > 1, missing == unmarked.count,
                          MultiCompartment(shipmentNumber: numbers[0],
                                           shipmentNumbers: numbers + unmarked.map(\.parcel.trackingNumber)) == group {
                    // Większa grupa z jedną deklaracją. Nie zgadujemy podzbiorów numerów.
                    for candidate in unmarked { matches[candidate.id, default: []].insert(group) }
                }
            }
        }
        // Sprzeczne deklaracje nie mogą przypisać paczki do dwóch skrytek.
        return matches.compactMapValues { $0.count == 1 ? $0.first : nil }
    }
}
