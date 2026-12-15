import Foundation

extension AllegroProvider {
    enum OrderTotal: String { case zero, positive, unknown }

    static func orderTotal(_ payload: JSONValue) -> OrderTotal {
        guard let value = payload["total"].text.flatMap(Int.init), value >= 0 else { return .unknown }
        return value == 0 ? .zero : .positive
    }

    /// Odczyt „Moich przesyłek” tylko wtedy, gdy „Kupione” nie zawierają listy.
    /// Ten sam profil i stały adres Allegro. Nie podążamy za przekierowaniami z ciasteczkiem.
    func activePackages(_ context: ProviderContext, cookie: String, orders: JSONValue, counts: String) async throws -> [Parcel] {
        func unexpected(_ state: String) -> CarrierError {
            let shape = Self.orderShape(orders)
            return .unexpectedResponse(L("lista zamówień Allegro ma nieznany kształt") + counts + " [\(shape), packages=\(state)]")
        }

        guard orders.object != nil, orders["error"].isNull,
              orders["errors"].isNull || orders["errors"] == .array([]) else {
            throw unexpected("skipped")
        }
        try Task.checkCancellation()
        let url = URL(string: "https://edge.allegro.pl/packages")!
        let business = await context.secrets.value.isAllegroBusiness
        let headers = Self.headers(cookie: cookie, accept: "application/vnd.allegro.internal.v1+json", business: business)
        let response = try await context.http.send(.get(url, headers: headers, timeout: 10), redirects: .none)
        try Task.checkCancellation()
        if response.status == 429 || Self.isBotChallenge(response) { throw CarrierError.rateLimited }
        let payload = response.jsonOrNull
        let view = orders["viewMode"].text?.uppercased()
        if view != "REGISTERED", response.status == 401 || payload["viewMode"].text?.uppercased() == "ANONYMOUS" {
            throw CarrierError.needsLogin(L("Sesja Allegro wygasła — zaloguj się ponownie"))
        }
        guard response.isSuccess else { throw unexpected("HTTP\(response.status)") }
        guard payload["viewMode"].text?.uppercased() != "ANONYMOUS" else { throw unexpected("anonymous") }
        guard case .array(let rows) = payload["packages"] else { throw unexpected("missing") }
        var seen = Set<String>()
        let parcels = rows.compactMap { row -> Parcel? in
            guard var parcel = Self.activeParcel(row, previous: context.previousParcels),
                  seen.insert(parcel.id).inserted else { return nil }
            if business, parcel.carrier == .allegro {
                parcel.manageURL = Self.businessPage.appendingPathComponent("moje-allegro/zakupy/kupione")
            }
            return parcel
        }
        if parcels.isEmpty {
            // Puste „Moje przesyłki” nie wykluczają zamówień czekających na nadanie.
            let firstPage = orders["offset"].text == "0"
            guard rows.isEmpty, view == "REGISTERED" || (orders["viewMode"].isNull && firstPage),
                  Self.orderTotal(orders) == .zero, firstPage || orders["offset"].isNull,
                  orders["orderGroups"].isNull else {
                throw unexpected(rows.isEmpty ? "empty" : "unreadable")
            }
        }
        return parcels
    }

    private static func activeParcel(_ row: JSONValue, previous: [String: Parcel]) -> Parcel? {
        let delivery = row["delivery"]
        guard case .string = delivery["waybill"], let number = delivery["waybill"].text,
              !Parcel.normalizeNumber(number).isEmpty else { return nil }
        let carrier = carrier(for: Waybill(number: number, carrierID: delivery["carrierId"].text))
        let raw = delivery["status"].text?.uppercased()
        let status = StatusNormalizer.normalize(raw, carrier: .allegro)
        var parcel = Parcel(carrier: carrier, trackingNumber: number, status: status)
        let old = previous[parcel.id]
        if let old, status == .unknown || old.status.isTerminal && !status.isTerminal { return old }
        parcel.rawStatus = raw
        parcel.statusText = StatusNormalizer.sourceLabel(for: status)
        parcel.carrierTitle = row.at("content.description").text
        if carrier == .allegro { parcel.manageURL = URL(string: ordersPage) }
        if status == .readyForPickup {
            parcel.pickupDeadline = delivery.at("pickup.validTo").date
            if old?.status == .readyForPickup {
                parcel.pickupCode = old?.pickupCode
                parcel.qrCode = old?.qrCode
                parcel.pickupDeadline = parcel.pickupDeadline ?? old?.pickupDeadline
            }
        }
        parcel.events = [TrackingEvent(code: raw, title: parcel.statusText ?? "", status: status)]
        parcel.finalize()
        return parcel
    }

    /// Wyłącznie stałe nazwy, typy i przedziały. Bez treści zakupów, identyfikatorów i nieznanych kluczy.
    static func orderShape(_ payload: JSONValue) -> String {
        func kind(_ value: JSONValue) -> String {
            switch value {
            case .object(let map): return map.isEmpty ? "{}" : "object"
            case .array(let list): return list.isEmpty ? "[]" : "array"
            case .null: return "null"
            default: return "scalar"
            }
        }
        let mode = payload["viewMode"].text
        let view = mode == "REGISTERED" ? "registered" : (mode == nil ? "missing" : "other")
        var fields = ["root=\(kind(payload))", "view=\(view)", "total=\(orderTotal(payload).rawValue)"]
        for key in ["orderGroups", "myorders", "myOrders", "orders", "private", "business",
                    "data", "result", "items", "content", "error", "errors"] {
            if let value = payload.object?[key] { fields.append("\(key)=\(kind(value))") }
        }
        return fields.joined(separator: ", ")
    }
}
