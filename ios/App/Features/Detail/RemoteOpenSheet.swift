import SwiftUI
import UIKit
import ParcelKit
import ParcelAppCore

extension RemoteOpenFlow {
    var openedTitle: String {
        displayShipmentCount > 1 ? L("Skrytka otwarta") + "\n" + Phrases.multiCompartment(displayShipmentCount) : L("Skrytka otwarta")
    }

    var closedMessage: String {
        displayShipmentCount > 1 ? L("Skrytka zamknięta") + " · " + Phrases.parcels(displayShipmentCount) + "\n" + L("Czy wszystkie paczki są już wyjęte?")
            : L("Gotowe — paczka odebrana, skrytka zamknięta.")
    }
}

/// Zdalne otwarcie skrytki: najpierw sprawdzenie, czy telefon jest przy automacie, potem wyraźne potwierdzenie,
/// a po otwarciu — prowadzenie przez odbiór aż do zamkniętych drzwiczek.
struct RemoteOpenSheet: View {
    @Environment(LocationService.self) private var location
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase
    let flow: RemoteOpenFlow

    @State private var showsConfirmation: Bool = false
    @State private var showsClaimConfirmation = false
    @State private var claimPageUnavailable = false
    @State private var successCount: Int = 0

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    lockerHeader
                    phaseContent
                }
                .padding(.horizontal, DS.margin)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .dsScreenBackground()
            .navigationTitle(L("Zdalne otwieranie"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Zamknij")) {
                        dismiss()
                    }
                    .disabled(flow.blocksDismissal)
                }
            }
        }
        // Dopóki polecenie jest w drodze albo skrytka stoi otworem, ekranu nie da się przypadkiem zsunąć.
        .interactiveDismissDisabled(flow.blocksDismissal)
        .onAppear {
            location.start()
        }
        .onDisappear {
            location.stop()
            flow.leave()
        }
        .onChange(of: flow.phase) { _, phase in
            if phase == .open || phase == .finished {
                successCount += 1
            }
            // Zmiana stanu skrytki wymaga reakcji. Nie ogłaszamy co sekundę odczytów GPS.
            guard scenePhase == .active else { return }
            let announcement: String
            switch phase {
            case .open:
                let parts: [String?] = [flow.openedTitle, flow.compartment?.name, flow.compartment?.positionText,
                                         flow.displayShipmentCount > 1 ? L("Wyjmij wszystkie paczki i zamknij drzwiczki.") : nil]
                announcement = parts.compactMap { $0 }.joined(separator: ", ")
            case .notClosed: announcement = L("Automat nadal widzi otwartą skrytkę. Dociśnij drzwiczki, aż się zatrzasną.")
            case .finished: announcement = flow.closedMessage
            case .failed(let reason): announcement = reason
            default: return
            }
            UIAccessibility.post(notification: .announcement, argument: announcement)
        }
        .successHaptics(trigger: successCount)
        .confirmationDialog(confirmationTitle, isPresented: $showsConfirmation, titleVisibility: .visible) {
            Button(L("Otwórz skrytkę")) {
                let fix: DeviceFix? = location.fix
                Task {
                    await flow.open(fix: fix)
                }
            }
            Button(L("Anuluj"), role: .cancel) {}
        } message: {
            Text(confirmationMessage)
        }
    }

    private var confirmationTitle: String {
        if let name = flow.pointName {
            return L("Otworzyć skrytkę w automacie \(name)?")
        }
        return L("Otworzyć skrytkę w automacie \(flow.carrier.displayName)?")
    }

    private var confirmationMessage: String {
        let warning = L("Skrytka otworzy się od razu. Upewnij się, że stoisz przy tym automacie.")
        guard let count = flow.expectedCompartmentCount else { return warning }
        return Phrases.multiCompartment(count) + "\n" + warning
    }

    // MARK: Nagłówek

    private var lockerHeader: some View {
        HStack(alignment: .center, spacing: 12) {
            CarrierIcon(carrier: flow.carrier, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(flow.pointName ?? L("Automat \(flow.carrier.displayName)"))
                    .font(DSFont.heading)
                    .foregroundStyle(DS.text)
                if flow.phase == .ready, let count = flow.expectedCompartmentCount {
                    Label(Phrases.multiCompartment(count), systemImage: "square.stack.3d.up")
                        .font(DSFont.secondary)
                        .foregroundStyle(DS.accent)
                }
                Text(CodeFormat.grouped(flow.shipmentNumber))
                    .font(DSFont.metaMono)
                    .foregroundStyle(DS.text3)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                    .minimumScaleFactor(typeSize.isAccessibilitySize ? 1 : 0.7)
                    .parcelIdentifier(flow.shipmentNumber)
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: Fazy

    @ViewBuilder
    private var phaseContent: some View {
        switch flow.phase {
        case .ready:
            // Odczyt pozycji starzeje się sam, więc ocenę odległości odświeżamy co sekundę.
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                readyContent(flow.proximity(of: location.fix))
            }
        case .sending:
            progressCard(L("Wysyłam polecenie do \(flow.carrier.displayName)…"))
        case .waitingForDoor:
            progressCard(L("Automat otwiera skrytkę…"))
        case .open:
            openContent
        case .checkingClosed:
            progressCard(L("Sprawdzam, czy skrytka jest zamknięta…"))
        case .notClosed:
            notClosedContent
        case .finished:
            finishedContent
        case .failed(let message):
            failedContent(message)
        }
    }

    private func readyContent(_ verdict: ProximityVerdict) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            statusCard(verdict)
            Button {
                showsConfirmation = true
            } label: {
                Label(L("Otwórz skrytkę"), systemImage: "lock.open")
            }
            .buttonStyle(DSButtonStyle(kind: .primary, height: 50))
            .disabled(location.access != .allowed || !verdict.allowsOpening)
            Text(L("Przycisk działa do \(Phrases.distance(RemoteOpenPolicy.maxDistance)) od automatu. Aplikacja wysyła przewoźnikowi numer paczki i Twoją rzeczywistą pozycję — tym samym, nieoficjalnym połączeniem, z którego korzysta jego aplikacja. Gdyby coś poszło nie tak, wpisz kod odbioru na ekranie automatu."))
                .font(DSFont.secondary)
                .foregroundStyle(DS.text3)
        }
    }

    @ViewBuilder
    private func statusCard(_ verdict: ProximityVerdict) -> some View {
        switch location.access {
        case .allowed:
            VStack(alignment: .leading, spacing: 12) {
                statusRow(icon: verdict.allowsOpening ? "checkmark.circle.fill" : "location.circle",
                          tint: verdict.allowsOpening ? DS.green : DS.amberText, text: verdict.message)
                if !location.isPrecise {
                    statusRow(icon: "scope", tint: DS.amberText,
                              text: L("Aplikacja ma dostęp tylko do przybliżonej lokalizacji. Włącz „Dokładna lokalizacja” w ustawieniach systemu."))
                    settingsButton
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dsCard()
        case .undetermined:
            statusRow(icon: "location.circle", tint: DS.text3,
                      text: L("Zezwól na dostęp do lokalizacji — skrytkę da się otworzyć tylko wtedy, gdy stoisz przy automacie."))
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .dsCard()
        case .denied:
            VStack(alignment: .leading, spacing: 12) {
                statusRow(icon: "location.slash", tint: DS.red,
                          text: L("Aplikacja nie ma dostępu do lokalizacji, więc nie może sprawdzić, czy stoisz przy automacie."))
                settingsButton
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dsCard()
        case .restricted:
            statusRow(icon: "location.slash", tint: DS.red,
                      text: L("Lokalizacja jest zablokowana przez ograniczenia tego urządzenia. Użyj kodu odbioru na ekranie automatu."))
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .dsCard()
        }
    }

    private func statusRow(icon: String, tint: Color, text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(DSFont.heading)
                .foregroundStyle(tint)
                .frame(width: typeSize.isAccessibilitySize ? nil : 24)
                .accessibilityHidden(true)
            Text(text)
                .font(DSFont.body)
                .foregroundStyle(DS.text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var settingsButton: some View {
        Button {
            if let url = URL(string: UIApplication.openSettingsURLString) {
                openURL(url)
            }
        } label: {
            Label(L("Otwórz ustawienia systemu"), systemImage: "gear")
        }
        .buttonStyle(DSButtonStyle(kind: .secondary))
    }

    private func progressCard(_ text: String) -> some View {
        HStack(spacing: 14) {
            ProgressView()
                .accessibilityHidden(true)
            Text(text)
                .font(DSFont.body)
                .foregroundStyle(DS.text)
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard()
    }

    private var openContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Label(flow.openedTitle, systemImage: "lock.open.fill")
                    .font(DSFont.label)
                    .foregroundStyle(DS.green)
                compartmentText
                Text(flow.displayShipmentCount > 1 ? L("Wyjmij wszystkie paczki i zamknij drzwiczki.")
                    : L("Wyjmij paczkę i zamknij drzwiczki. Aplikacja sama zauważy, że skrytka jest zamknięta."))
                    .font(DSFont.body)
                    .foregroundStyle(DS.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dsCard()
            noteText
            Button {
                Task {
                    await flow.confirmClosed()
                }
            } label: {
                Label(flow.displayShipmentCount > 1 ? L("Skrytka zamknięta") : L("Paczka wyjęta, skrytka zamknięta"),
                      systemImage: "checkmark")
            }
            .buttonStyle(DSButtonStyle(kind: .primary, height: 50))
            reopenButton
        }
    }

    @ViewBuilder
    private var compartmentText: some View {
        if let name = flow.compartment?.name {
            Text(L("Skrytka \(name)"))
                .font(.largeTitle.weight(.semibold))
                .foregroundStyle(DS.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        }
        if let position = flow.compartment?.positionText {
            Text(position)
                .font(DSFont.bodyStrong)
                .foregroundStyle(DS.text)
        }
    }

    @ViewBuilder
    private var noteText: some View {
        if let note = flow.note {
            statusRow(icon: "exclamationmark.triangle", tint: DS.amberText, text: note)
        }
    }

    @ViewBuilder
    private var reopenButton: some View {
        if flow.canReopen {
            Button {
                let fix: DeviceFix? = location.fix
                Task {
                    await flow.reopen(fix: fix)
                }
            } label: {
                Label(L("Otwórz ponownie"), systemImage: "arrow.clockwise")
            }
            .buttonStyle(DSButtonStyle(kind: .secondary))
        }
    }

    private var notClosedContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                statusRow(icon: "exclamationmark.triangle.fill", tint: DS.amberText,
                          text: L("Automat nadal widzi otwartą skrytkę. Dociśnij drzwiczki, aż się zatrzasną."))
                compartmentText
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dsCard()
            noteText
            Button {
                Task {
                    await flow.confirmClosed()
                }
            } label: {
                Label(L("Sprawdź ponownie"), systemImage: "arrow.clockwise")
            }
            .buttonStyle(DSButtonStyle(kind: .primary, height: 50))
            reopenButton
            Button {
                dismiss()
            } label: {
                Text(L("Zamknij"))
            }
            .buttonStyle(DSButtonStyle(kind: .secondary))
        }
    }

    private var finishedContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            statusRow(icon: flow.displayShipmentCount > 1 ? "square.stack.3d.up" : "checkmark.circle.fill",
                      tint: flow.displayShipmentCount > 1 ? DS.accent : DS.green, text: flow.closedMessage)
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .dsCard()
            Button {
                dismiss()
            } label: {
                Text(flow.displayShipmentCount > 1 ? L("Tak, wszystkie") : L("Zamknij"))
            }
            .buttonStyle(DSButtonStyle(kind: .primary, height: 50))
            if flow.displayShipmentCount > 1, let help = URL(string: "https://inpost.pl/pomoc-co-w-przypadku-jesli-nie-wyjalem-wszystkich-przesylek-z-multiskrytki") {
                Link(destination: help) {
                    Label(L("Brakuje paczki"), systemImage: "arrow.up.right.square")
                }
                .buttonStyle(DSButtonStyle(kind: .secondary))
            }
            if let url = flow.claimFormURL {
                claimLink(url)
            }
        }
    }

    private func claimLink(_ url: URL) -> some View {
        VStack(spacing: 4) {
            Button {
                showsClaimConfirmation = true
            } label: {
                Label(L("Zgłoś reklamację"), systemImage: "arrow.up.right.square")
                    .font(DSFont.secondary)
                    .foregroundStyle(DS.accent)
                    .padding(.horizontal, 8)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(Text(verbatim: flow.carrier.displayName))
            .alert(L("Zgłoś reklamację"), isPresented: $showsClaimConfirmation) {
                Button(L("Anuluj"), role: .cancel) {}
                Button(L("Otwórz stronę przewoźnika")) {
                    openURL(url) { opened in claimPageUnavailable = !opened }
                }
            } message: {
                Text(verbatim: flow.carrier.displayName + "\n" + L("Formularz reklamacji wypełnisz i wyślesz na stronie przewoźnika. Aplikacja nie przekaże danych paczki."))
            }
            if claimPageUnavailable {
                statusRow(icon: "exclamationmark.triangle", tint: DS.red, text: L("Nie można otworzyć strony."))
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func failedContent(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            statusRow(icon: "xmark.octagon.fill", tint: DS.red, text: message)
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .dsCard()
            Button {
                flow.reset()
            } label: {
                Label(L("Spróbuj ponownie"), systemImage: "arrow.clockwise")
            }
            .buttonStyle(DSButtonStyle(kind: .primary, height: 50))
            Button {
                dismiss()
            } label: {
                Text(L("Zamknij"))
            }
            .buttonStyle(DSButtonStyle(kind: .secondary))
        }
    }
}
