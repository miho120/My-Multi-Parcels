import Foundation

extension ProviderContext {
    /// Pełna lista nadal rozstrzyga o obecności każdej paczki. Pomijamy tylko osobny odczyt
    /// szczegółów, gdy to samo konto zwróciło identyczny wpis z tym samym stanem końcowym.
    /// Zmiana dowolnego pola (np. wewnętrznego ID przesyłki przy ponownym użyciu numeru)
    /// zmienia skrót. Pełna synchronizacja przekazuje puste `previousParcels`.
    func fetchingDetails(_ items: [JSONValue], limit: Int,
                         parse: @escaping @Sendable (JSONValue) -> Parcel?,
                         details: @escaping @Sendable (JSONValue) async throws -> JSONValue?) async throws -> [Parcel] {
        let results = await Concurrency.map(items, limit: limit) { item -> Result<Parcel?, CarrierError> in
            let listed = parse(item)
            let digest = listed?.status.isTerminal == true ? Hex.encode(SHA256.hash(item.serialized())) : nil
            if let listed, let digest, let old = previousParcels[listed.id],
               old.terminalListDigest == digest, listed.matchesTerminal(old) {
                return .success(old)
            }
            do {
                guard let merged = try await details(item), var parcel = parse(merged) else {
                    return .success(listed)
                }
                if let listed, listed.matchesTerminal(parcel) {
                    parcel.terminalListDigest = digest
                }
                return .success(parcel)
            } catch let error as CarrierError where error.requiresLogin {
                return .failure(error)
            } catch {
                // Nieudany szczegół nie psuje całej listy i nie blokuje ponownej próby.
                return .success(listed)
            }
        }
        try Task.checkCancellation()
        return try results.compactMap { try $0.get() }
    }
}

private extension Parcel {
    func matchesTerminal(_ other: Parcel) -> Bool {
        status.isTerminal && status == other.status && id == other.id && direction == other.direction &&
            !archivedByCarrier && !other.archivedByCarrier
    }
}
