import Foundation
import ParcelKit

// parcelctl — narzędzie diagnostyczne pakietu (macOS i Linux).
//
//   parcelctl probe [przewoźnik…]       sprawdza na żywo publiczne kroki integracji: strony logowania, wyzwanie DHL,
//                                       token aplikacji ORLEN, śledzenie po numerze. Bez logowania i bez SMS-ów.
//   parcelctl track <przewoźnik> <nr>   śledzenie po numerze tym samym kodem, którego używa aplikacja
//                                       (klucze z DHL_API_KEY, UPS_CLIENT_ID/UPS_CLIENT_SECRET, FEDEX_CLIENT_ID/FEDEX_CLIENT_SECRET)
//   parcelctl detect <nr>               zgadywanie przewoźnika z kształtu numeru

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}

func carrier(named name: String) -> Carrier {
    let wanted = name.lowercased()
    if let match = Carrier.allCases.first(where: { $0.rawValue.lowercased() == wanted || $0.displayName.lowercased() == wanted }) {
        return match
    }
    fail("Nieznany przewoźnik „\(name)”. Dostępni: " + Carrier.allCases.map(\.rawValue).joined(separator: ", "))
}

func runProbe(_ names: [String]) async -> Int32 {
    let only: Set<Carrier>? = names.isEmpty ? nil : Set(names.map(carrier(named:)))
    let results = await LiveProbe.runAll(transport: URLSessionTransport(), only: only) { result in
        let mark = result.isOK ? "OK  " : "BŁĄD"
        print("\(mark)  \(result.title) — \(result.detail)  [\(result.durationMs) ms]")
    }
    let failed = results.filter { !$0.isOK }.count
    print(failed == 0 ? "Wszystkie sondy (\(results.count)) zakończone powodzeniem." : "Nieudane sondy: \(failed) z \(results.count).")
    return failed == 0 ? 0 : 1
}

func runTrack(_ name: String, _ rawNumber: String) async -> Int32 {
    let environment = ProcessInfo.processInfo.environment
    let keys = APIKeys(dhlAPIKey: environment["DHL_API_KEY"] ?? "",
                       upsClientID: environment["UPS_CLIENT_ID"] ?? "", upsClientSecret: environment["UPS_CLIENT_SECRET"] ?? "",
                       fedexClientID: environment["FEDEX_CLIENT_ID"] ?? "", fedexClientSecret: environment["FEDEX_CLIENT_SECRET"] ?? "")
    let target = carrier(named: name)
    let number = CarrierDetector.clean(rawNumber)
    guard let tracker = NumberTrackers.tracker(for: target, number: number, keys: keys), tracker.isAvailable(keys: keys) else {
        print("\(target.displayName): brak śledzenia po numerze (albo brak klucza API).")
        return 1
    }
    do {
        guard let parcel = try await tracker.track(number: number, keys: keys, http: HTTPSession(transport: URLSessionTransport())) else {
            print("\(target.displayName): przewoźnik nie zna numeru \(number).")
            return 1
        }
        print("\(target.displayName) \(parcel.trackingNumber): \(parcel.status.rawValue)" + (parcel.statusText.map { " — \($0)" } ?? ""))
        for event in parcel.events {
            let date = event.date.map { ISO8601DateFormatter().string(from: $0) } ?? "—"
            print("  \(date)  \(event.title)" + (event.place.map { " (\($0))" } ?? ""))
        }
        return 0
    } catch {
        print("Błąd: \(error.userMessage)")
        return 1
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case "probe":
    exit(await runProbe(Array(arguments.dropFirst())))
case "track" where arguments.count == 3:
    exit(await runTrack(arguments[1], arguments[2]))
case "detect" where arguments.count == 2:
    let candidates = CarrierDetector.candidates(for: arguments[1])
    print(candidates.isEmpty ? "Nie rozpoznano przewoźnika." : candidates.map(\.displayName).joined(separator: ", "))
default:
    fail("Użycie: parcelctl probe [przewoźnik…] | track <przewoźnik> <numer> | detect <numer>")
}
