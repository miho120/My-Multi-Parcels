import SwiftUI
import ParcelKit
import ParcelAppCore

/// Dziennik synchronizacji: co i kiedy sprawdzano oraz ostatnie żądania HTTP (bez treści i danych logowania).
/// Przydatny, gdy przewoźnik zmieni swoje nieoficjalne API.
struct DiagnosticsScreen: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize

    private var rowLayout: AnyLayout {
        typeSize >= .xxxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 8))
    }

    @State private var httpEntries: [HTTPLogEntry] = []
    @State private var copied: Bool = false
    @State private var probeResults: [LiveProbe.Result] = []
    @State private var isProbing: Bool = false
    @State private var lastCrash: String?
    @State private var carPlayTrail: [String] = []

    var body: some View {
        List {
            accountsSection
                .dsFormRow()
            metricsSection
                .dsFormRow()
            probeSection
                .dsFormRow()
            crashSection
                .dsFormRow()
            logSection
                .dsFormRow()
            httpSection
                .dsFormRow()
        }
        .dsForm()
        .navigationTitle(L("Dziennik"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        Task { await reload() }
                    } label: {
                        Label(L("Odśwież"), systemImage: "arrow.clockwise")
                    }
                    .disabled(store.isRefreshing)
                    if !measurements.isEmpty {
                        Button {
                            AppClipboard.copy(metricsText)
                            copied.toggle()
                        } label: {
                            Label(L("Kopiuj same pomiary"), systemImage: "chart.bar")
                        }
                    }
                    Button {
                        AppClipboard.copy(reportText)
                        copied.toggle()
                    } label: {
                        Label(L("Kopiuj raport"), systemImage: "doc.on.doc")
                    }
                    Button(role: .destructive) {
                        store.clearLog()
                        store.deps.httpLog?.clear()
                        httpEntries = []
                        CrashRecorder.clear()
                        DeviceMetrics.shared.clear()
                        lastCrash = nil
                        carPlayTrail = []
                    } label: {
                        Label(L("Wyczyść dziennik"), systemImage: "trash")
                    }
                } label: {
                    Label(L("Więcej"), systemImage: "ellipsis")
                }
            }
        }
        .onAppear {
            httpEntries = store.deps.httpLog?.entries ?? []
            lastCrash = CrashRecorder.lastCrash
            carPlayTrail = CrashRecorder.carPlayTrail
        }
        .refreshable { await reload() }
        .successHaptics(trigger: copied)
    }

    private func reload() async {
        _ = await store.refresh(reason: .manual)
        // Strony przewoźników są sprawdzane po zwykłym odświeżeniu.
        await store.waitForCarrierSites()
        httpEntries = store.deps.httpLog?.entries ?? []
    }

    private var accountsSection: some View {
        Section {
            if store.accounts.isEmpty {
                Text(L("Brak kont przewoźników"))
                    .font(DSFont.body)
                    .foregroundStyle(DS.text3)
            }
            ForEach(store.accounts) { account in
                accountRow(account)
            }
        } header: {
            DSSectionLabel(title: L("Konta"))
        }
    }

    private func accountRow(_ account: CarrierAccount) -> some View {
        let state: AccountSyncState = store.syncState(account.id)
        let profileName: String = store.profile(account.profileID)?.displayName ?? "—"
        return VStack(alignment: .leading, spacing: 4) {
            rowLayout {
                if typeSize < .xxxLarge {
                    CarrierIcon(carrier: account.carrier, size: 22)
                        .accessibilityHidden(true)
                }
                Text(account.carrier.displayName)
                    .font(DSFont.bodyStrong)
                    .foregroundStyle(DS.text)
                Text(profileName)
                    .font(DSFont.meta)
                    .foregroundStyle(DS.text3)
                if typeSize < .xxxLarge { Spacer() }
                if store.canUseAccount(account) {
                    Text(account.state == .needsLogin ? L("wymaga logowania") : L("aktywne"))
                        .font(DSFont.meta)
                        .foregroundStyle(account.state == .needsLogin ? DS.amberText : DS.text3)
                } else {
                    Text(L("Sprawdzanie wstrzymane"))
                        .font(DSFont.meta)
                        .foregroundStyle(DS.text3)
                }
            }
            if let date = state.lastSuccessAt {
                Text(L("Ostatnie udane sprawdzenie: \(DayFormatter().relativeDayAndTime(date, now: Date())) · \(Phrases.parcels(state.parcelCount))"))
                    .font(DSFont.secondary)
                    .foregroundStyle(DS.text3)
            }
            if let error = state.lastError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .accessibilityLabel(Text(L("Błąd: \(error)")))
                    .font(DSFont.secondary)
                    .foregroundStyle(DS.red)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    // MARK: Pomiary

    private struct MeasurementRow: Identifiable {
        let title: String
        let value: String
        var id: String { title }
    }

    private var measurements: [MeasurementRow] {
        var rows: [MeasurementRow] = []
        let http = HTTPMetrics(entries: httpEntries)
        if http.requests > 0 {
            rows.append(.init(title: L("Błędy / żądania HTTP"), value: "\(http.errors) / \(http.requests)"))
            if let p95 = http.p95Milliseconds {
                rows.append(.init(title: L("Czas żądania (p95)"), value: "\(p95) ms"))
            }
        }
        let metrics = DeviceMetrics.shared.metrics
        if let daily = metrics.performance {
            rows.append(.init(title: L("Raport dzienny"), value: daily.end.formatted(date: .numeric, time: .shortened)))
            if let seconds = daily.foregroundSeconds {
                rows.append(.init(title: L("Czas na ekranie"), value: Duration.seconds(seconds).formatted(.time(pattern: .hourMinuteSecond))))
            }
            if let mb = daily.peakMemoryMB {
                rows.append(.init(title: L("Szczytowe użycie pamięci"), value: "\(mb.formatted(.number.precision(.fractionLength(1)))) MB"))
            }
        }
        if let issues = metrics.diagnostics {
            rows.append(.init(title: L("Ostatni raport o problemach"), value: issues.end.formatted(date: .numeric, time: .shortened)))
            rows.append(.init(title: L("Awarie / zawieszenia"), value: "\(issues.crashes) / \(issues.hangs)"))
        }
        return rows
    }

    private var metricsSection: some View {
        let rows = measurements
        return Section {
            if rows.isEmpty {
                Text(L("Brak pomiarów"))
                    .font(DSFont.body)
                    .foregroundStyle(DS.text3)
            }
            ForEach(rows) { row in
                LabeledContent {
                    Text(row.value).font(DSFont.metaMono).foregroundStyle(DS.text3)
                } label: {
                    Text(row.title).font(DSFont.body).foregroundStyle(DS.text)
                }
            }
        } header: {
            DSSectionLabel(title: L("Wydajność i błędy"))
        } footer: {
            Text(L("Pomiary z ostatnich żądań HTTP i raportów iOS zostają na urządzeniu. Możesz skopiować je bez szczegółów dziennika."))
                .dsFooterText()
        }
    }

    private var metricsText: String {
        (["Multi Parcels \(BuildInfo.versionText)"] + measurements.map { "\($0.title): \($0.value)" })
            .joined(separator: "\n")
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
                    Label(L("Sprawdź połączenia"), systemImage: "antenna.radiowaves.left.and.right")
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
            DSSectionLabel(title: L("Test połączeń"))
        } footer: {
            Text(L("Sprawdza publiczne adresy przewoźników: strony logowania, serwery API i śledzenie po numerze. Niczego nie loguje, nie wysyła SMS-ów i nie używa Twoich numerów telefonów."))
                .dsFooterText()
        }
    }

    private func probeRow(_ result: LiveProbe.Result) -> some View {
        rowLayout {
            Image(systemName: result.isOK ? "checkmark" : "xmark")
                .accessibilityLabel(Text(result.isOK ? "OK" : L("błąd")))
                .font(Font.caption.weight(.bold))
                .foregroundStyle(result.isOK ? DS.green : DS.red)
                .frame(minWidth: 16)
                .padding(.top, 3)
            VStack(alignment: .leading, spacing: 2) {
                Text(result.title)
                    .font(DSFont.body)
                    .foregroundStyle(DS.text)
                Text(result.detail)
                    .font(DSFont.secondary)
                    .foregroundStyle(DS.text3)
                    .textSelection(.enabled)
            }
            if typeSize < .xxxLarge { Spacer(minLength: 4) }
            Text("\(result.durationMs) ms")
                .font(DSFont.metaMono)
                .foregroundStyle(DS.text2)
        }
        .accessibilityElement(children: .combine)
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

    // MARK: Awarie i ekran samochodu

    /// Komunikat błędu, który zamknął aplikację, i kroki ostatniego uruchomienia w CarPlay.
    private var crashSection: some View {
        Section {
            if let lastCrash {
                diagnosticText(lastCrash)
            } else {
                Text(L("Brak zapisanych awarii"))
                    .font(DSFont.body)
                    .foregroundStyle(DS.text3)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("CarPlay")
                    .font(DSFont.bodyStrong)
                    .foregroundStyle(DS.text)
                if carPlayTrail.isEmpty {
                    Text(L("Brak zapisanych uruchomień"))
                        .font(DSFont.secondary)
                        .foregroundStyle(DS.text3)
                } else {
                    diagnosticText(carPlayTrail.joined(separator: "\n"))
                }
            }
            .padding(.vertical, 2)
        } header: {
            DSSectionLabel(title: L("Ostatnia awaria"))
        } footer: {
            Text(L("Komunikat błędu, który zamknął aplikację, i kroki ostatniego uruchomienia na ekranie samochodu. Zostają na tym telefonie; do raportu trafiają dopiero, gdy go skopiujesz."))
                .dsFooterText()
        }
    }

    private func diagnosticText(_ text: String) -> some View {
        Text(text)
            .font(.caption2.monospaced())
            .foregroundStyle(DS.text3)
            .textSelection(.enabled)
    }

    private var logSection: some View {
        Section {
            if store.log.isEmpty {
                Text(L("Dziennik jest pusty"))
                    .font(DSFont.body)
                    .foregroundStyle(DS.text3)
            }
            ForEach(store.log.prefix(120)) { entry in
                logRow(entry)
            }
        } header: {
            DSSectionLabel(title: L("Synchronizacja"))
        }
    }

    private func logRow(_ entry: SyncLogEntry) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: entry.isError ? "xmark" : "checkmark")
                .accessibilityLabel(Text(entry.isError ? L("błąd") : "OK"))
                .font(Font.caption.weight(.bold))
                .foregroundStyle(entry.isError ? DS.red : DS.green)
                .frame(minWidth: 16)
                .padding(.top, 3)
            VStack(alignment: .leading, spacing: 2) {
                rowLayout {
                    Text(entry.title)
                        .font(DSFont.body)
                        .foregroundStyle(DS.text)
                    if typeSize < .xxxLarge { Spacer() }
                    Text(DayFormatter().relativeDayAndTime(entry.date, now: Date()))
                        .font(DSFont.meta)
                        .foregroundStyle(DS.text3)
                }
                Text(entry.message)
                    .font(DSFont.secondary)
                    .foregroundStyle(DS.text3)
                    .textSelection(.enabled)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var httpSection: some View {
        Section {
            if httpEntries.isEmpty {
                Text(L("Brak zapisanych żądań"))
                    .font(DSFont.body)
                    .foregroundStyle(DS.text3)
            }
            // Wpisy przychodzą od najnowszego.
            ForEach(Array(httpEntries.prefix(80).enumerated()), id: \.offset) { _, entry in
                httpRow(entry)
            }
        } header: {
            DSSectionLabel(title: L("Ostatnie żądania HTTP"))
        } footer: {
            Text(L("Zapisywane są tylko metoda, adres, kod odpowiedzi i czas — bez nagłówków, treści i tokenów. „WWW” to strona przewoźnika otwarta do śledzenia po numerze."))
                .dsFooterText()
        }
    }

    private func httpRow(_ entry: HTTPLogEntry) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            rowLayout {
                Text(entry.method)
                    .font(DSFont.metaMono)
                    .foregroundStyle(DS.text)
                Label(statusText(entry), systemImage: statusIcon(entry))
                    .font(DSFont.metaMono)
                    .foregroundStyle(statusColor(entry))
                if typeSize < .xxxLarge { Spacer() }
                Text("\(entry.durationMs) ms")
                    .font(DSFont.metaMono)
                    .foregroundStyle(DS.text2)
            }
            Text(entry.url)
                .font(.caption2.monospaced())
                .foregroundStyle(DS.text3)
                .lineLimit(typeSize >= .xxxLarge ? nil : 2)
            if let note = entry.note {
                // Przy udanym żądaniu notatka to opis danych (strony przewoźników), a nie błąd.
                let isSuccess: Bool = entry.status.map { (200..<300).contains($0) } ?? false
                Text(note)
                    .font(.caption2)
                    .foregroundStyle(isSuccess ? DS.text3 : DS.red)
                    .lineLimit(isSuccess && typeSize < .xxxLarge ? 4 : nil)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func statusIcon(_ entry: HTTPLogEntry) -> String {
        guard let status = entry.status, status < 400 else { return "xmark" }
        return status >= 300 ? "arrow.turn.up.right" : "checkmark"
    }

    private func statusText(_ entry: HTTPLogEntry) -> String {
        if let status = entry.status {
            return "\(status)"
        }
        return L("błąd")
    }

    private func statusColor(_ entry: HTTPLogEntry) -> Color {
        guard let status = entry.status else { return DS.red }
        if status >= 400 { return DS.red }
        if status >= 300 { return DS.amberText }
        return DS.green
    }

    /// Raport tekstowy do wklejenia np. w zgłoszeniu błędu. Numery telefonów są zamaskowane.
    private var reportText: String {
        var lines: [String] = [metricsText, ""]
        for account in store.accounts {
            let state: AccountSyncState = store.syncState(account.id)
            let error: String = state.lastError ?? "ok"
            lines.append("\(account.carrier.displayName) \(PhoneNumber.masked(account.login)): \(account.state.rawValue), \(error)")
        }
        if let lastCrash {
            lines.append("")
            lines.append(lastCrash)
        }
        if !carPlayTrail.isEmpty {
            lines.append("")
            lines.append("CarPlay:")
            lines.append(contentsOf: carPlayTrail)
        }
        lines.append("")
        for entry in store.log.prefix(60) {
            lines.append("\(entry.date.formatted(date: .numeric, time: .standard)) \(entry.isError ? L("BŁĄD") : "ok") \(entry.title): \(entry.message)")
        }
        if !probeResults.isEmpty {
            lines.append("")
            for result in probeResults {
                lines.append("\(result.isOK ? "ok" : L("BŁĄD")) \(result.title): \(result.detail)")
            }
        }
        lines.append("")
        for entry in httpEntries.prefix(60) {
            let note: String = entry.note.map { " — \($0)" } ?? ""
            lines.append("\(entry.method) \(entry.status.map { String($0) } ?? "-") \(entry.durationMs)ms \(entry.url)\(note)")
        }
        // Dziennik synchronizacji może zawierać komunikaty zapisane przez starsze wersje.
        return Redactor.maskIdentifiers(lines.joined(separator: "\n"))
    }
}
