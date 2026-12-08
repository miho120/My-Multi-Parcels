import SwiftUI
import ParcelKit
import ParcelAppCore

/// Dziennik synchronizacji: co i kiedy sprawdzano oraz ostatnie żądania HTTP (bez treści i danych logowania).
/// Przydatny, gdy przewoźnik zmieni swoje nieoficjalne API.
struct DiagnosticsScreen: View {
    @Environment(AppStore.self) private var store

    @State private var httpEntries: [HTTPLogEntry] = []
    @State private var copied: Bool = false
    @State private var probeResults: [LiveProbe.Result] = []
    @State private var isProbing: Bool = false

    var body: some View {
        List {
            accountsSection
            probeSection
            logSection
            httpSection
        }
        .navigationTitle("Dziennik")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        UIPasteboard.general.string = reportText
                        copied.toggle()
                    } label: {
                        Label("Kopiuj raport", systemImage: "doc.on.doc")
                    }
                    Button(role: .destructive) {
                        store.clearLog()
                        store.deps.httpLog?.clear()
                        httpEntries = []
                    } label: {
                        Label("Wyczyść dziennik", systemImage: "trash")
                    }
                } label: {
                    Label("Więcej", systemImage: "ellipsis")
                }
            }
        }
        .onAppear {
            httpEntries = store.deps.httpLog?.entries ?? []
        }
        .refreshable {
            _ = await store.refresh(reason: .manual)
            httpEntries = store.deps.httpLog?.entries ?? []
        }
        .successHaptics(trigger: copied)
    }

    private var accountsSection: some View {
        Section("Konta") {
            if store.accounts.isEmpty {
                Text("Brak kont przewoźników")
                    .foregroundStyle(.secondary)
            }
            ForEach(store.accounts) { account in
                accountRow(account)
            }
        }
    }

    private func accountRow(_ account: CarrierAccount) -> some View {
        let state: AccountSyncState = store.syncState(account.id)
        let profileName: String = store.profile(account.profileID)?.displayName ?? "—"
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                CarrierBadge(carrier: account.carrier, height: 22)
                Text(profileName)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(account.state == .needsLogin ? "wymaga logowania" : "aktywne")
                    .font(.caption)
                    .foregroundStyle(account.state == .needsLogin ? Color.orange : Color.secondary)
            }
            if let date = state.lastSuccessAt {
                Text("Ostatnie udane sprawdzenie: \(DayFormatter().relativeDayAndTime(date, now: Date())) · \(PolishText.parcels(state.parcelCount))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let error = state.lastError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(Color.red)
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: Test połączeń

    private var probeSection: some View {
        Section {
            Button {
                Task {
                    await runProbes()
                }
            } label: {
                HStack {
                    Label("Sprawdź połączenia z przewoźnikami", systemImage: "antenna.radiowaves.left.and.right")
                    Spacer()
                    if isProbing {
                        ProgressView()
                    }
                }
            }
            .disabled(isProbing || store.isDemo)
            ForEach(probeResults, id: \.id) { result in
                probeRow(result)
            }
        } header: {
            Text("Test połączeń")
        } footer: {
            Text("Sprawdza publiczne adresy przewoźników: strony logowania, serwery API i śledzenie po numerze. Niczego nie loguje, nie wysyła SMS-ów i nie używa Twoich numerów telefonów.")
        }
    }

    private func probeRow(_ result: LiveProbe.Result) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: result.isOK ? "checkmark.circle.fill" : "xmark.octagon.fill")
                .foregroundStyle(result.isOK ? Color.green : Color.red)
                .font(.footnote)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(result.title)
                    .font(.subheadline.weight(.medium))
                Text(result.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 4)
            Text("\(result.durationMs) ms")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.tertiary)
        }
    }

    /// Sondy idą po kolei, żeby nie zasypywać serwerów równoległymi żądaniami.
    private func runProbes() async {
        isProbing = true
        probeResults = []
        let transport = URLSessionTransport()
        for check in LiveProbe.checks {
            let result: LiveProbe.Result = await check.run(transport: transport)
            probeResults.append(result)
        }
        isProbing = false
    }

    private var logSection: some View {
        Section("Synchronizacja") {
            if store.log.isEmpty {
                Text("Dziennik jest pusty")
                    .foregroundStyle(.secondary)
            }
            ForEach(store.log.prefix(120)) { entry in
                logRow(entry)
            }
        }
    }

    private func logRow(_ entry: SyncLogEntry) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: entry.isError ? "xmark.octagon.fill" : "checkmark.circle.fill")
                .foregroundStyle(entry.isError ? Color.red : Color.green)
                .font(.footnote)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(entry.title)
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    Text(DayFormatter().relativeDayAndTime(entry.date, now: Date()))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(entry.message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
    }

    private var httpSection: some View {
        Section {
            if httpEntries.isEmpty {
                Text("Brak zapisanych żądań")
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(httpEntries.suffix(80).reversed().enumerated()), id: \.offset) { _, entry in
                httpRow(entry)
            }
        } header: {
            Text("Ostatnie żądania HTTP")
        } footer: {
            Text("Zapisywane są tylko metoda, adres, kod odpowiedzi i czas — bez nagłówków, treści i tokenów.")
        }
    }

    private func httpRow(_ entry: HTTPLogEntry) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(entry.method)
                    .font(.caption.weight(.bold).monospaced())
                Text(statusText(entry))
                    .font(.caption.weight(.semibold).monospaced())
                    .foregroundStyle(statusColor(entry))
                Spacer()
                Text("\(entry.durationMs) ms")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Text(entry.url)
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(2)
            if let note = entry.note {
                Text(note)
                    .font(.caption2)
                    .foregroundStyle(Color.red)
            }
        }
    }

    private func statusText(_ entry: HTTPLogEntry) -> String {
        if let status = entry.status {
            return "\(status)"
        }
        return "błąd"
    }

    private func statusColor(_ entry: HTTPLogEntry) -> Color {
        guard let status = entry.status else { return Color.red }
        if status >= 400 { return Color.red }
        if status >= 300 { return Color.orange }
        return Color.green
    }

    /// Raport tekstowy do wklejenia np. w zgłoszeniu błędu. Numery telefonów są zamaskowane.
    private var reportText: String {
        var lines: [String] = ["Multi Parcels \(BuildInfo.versionText)", ""]
        for account in store.accounts {
            let state: AccountSyncState = store.syncState(account.id)
            let error: String = state.lastError ?? "ok"
            lines.append("\(account.carrier.displayName) \(PhoneNumber.masked(account.login)): \(account.state.rawValue), \(error)")
        }
        lines.append("")
        for entry in store.log.prefix(60) {
            lines.append("\(entry.date.formatted(date: .numeric, time: .standard)) \(entry.isError ? "BŁĄD" : "ok") \(entry.title): \(entry.message)")
        }
        if !probeResults.isEmpty {
            lines.append("")
            for result in probeResults {
                lines.append("\(result.isOK ? "ok" : "BŁĄD") \(result.title): \(result.detail)")
            }
        }
        lines.append("")
        for entry in httpEntries.suffix(60) {
            lines.append("\(entry.method) \(entry.status.map { String($0) } ?? "-") \(entry.durationMs)ms \(entry.url)")
        }
        return lines.joined(separator: "\n")
    }
}
