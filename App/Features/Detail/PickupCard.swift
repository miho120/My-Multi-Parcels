import SwiftUI
import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins
import ParcelKit
import ParcelAppCore

/// Generowanie kodu QR (CoreImage).
enum QRCode {
    static func image(for text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled: CIImage = output.transformed(by: CGAffineTransform(scaleX: 12, y: 12))
        let context = CIContext()
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

/// Obraz kodu QR na białym tle (czytelny także w trybie ciemnym).
struct QRCodeView: View {
    let payload: String

    var body: some View {
        content
            .padding(10)
            .background {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white)
            }
    }

    @ViewBuilder
    private var content: some View {
        if let image = QRCode.image(for: payload) {
            Image(uiImage: image)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
        } else {
            Image(systemName: "qrcode")
                .resizable()
                .scaledToFit()
                .foregroundStyle(Color.black)
        }
    }
}

/// Odbiór albo nadanie: kod, QR, punkt, termin i nawigacja — na jednej wyniesionej powierzchni.
struct PickupCard: View {
    @Environment(AppStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(\.openURL) private var openURL
    let detail: ParcelDetailModel
    @State private var showsFullCode: Bool = false
    /// Aplikacje do wyboru po naciśnięciu „Nawiguj” (gdy jest ich kilka i żadna nie jest ustawiona jako domyślna).
    @State private var navigationApps: [NavigationApp] = []
    @State private var showsNavigationChoice: Bool = false
    @State private var openFlow: RemoteOpenFlow?
    @State private var showsOpenUnavailable: Bool = false
    @State private var copyCount: Int = 0
    @State private var showsCopied: Bool = false

    private var isOutgoing: Bool {
        detail.direction == .outgoing
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let code = detail.pickupCode {
                codeRow(code)
            }
            if let point = detail.pickupPoint {
                pointRow(point)
            }
            if let deadline = detail.deadlineText {
                deadlineRow(deadline)
            }
            if detail.pickupCode != nil || pickupDestination != nil {
                buttons
                    .confirmationDialog(L("Nawiguj w aplikacji"), isPresented: $showsNavigationChoice, titleVisibility: .visible) {
                        ForEach(navigationApps) { app in
                            Button(app.title) {
                                open(app)
                            }
                        }
                        Button(L("Anuluj"), role: .cancel) {}
                    }
            }
            if detail.canOpenRemotely {
                remoteOpenButton
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard()
        .fullScreenCover(isPresented: $showsFullCode) {
            FullCodeScreen(detail: detail)
        }
        .sheet(item: $openFlow) { flow in
            RemoteOpenSheet(flow: flow)
        }
        .alert(L("Zdalne otwieranie"), isPresented: $showsOpenUnavailable) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(L("Nie udało się przygotować otwarcia skrytki. Odśwież paczki albo zaloguj się ponownie do przewoźnika w zakładce Konta."))
        }
        .selectionHaptics(trigger: copyCount)
        .onChange(of: router.demoPresentation, initial: true) { _, name in
            // Tryb demo: pełnoekranowy kod otwierany na żądanie skryptu robiącego zrzuty.
            if name == "code" {
                showsFullCode = true
            } else if name == nil, showsFullCode {
                showsFullCode = false
            }
        }
    }

    private func codeRow(_ code: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text(detail.codeLabel)
                    .font(DSFont.label)
                    .foregroundStyle(DS.text3)
                Text(CodeFormat.spaced(code))
                    .font(.system(size: 40, weight: .semibold, design: .monospaced))
                    .foregroundStyle(DS.text)
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                    .privacySensitive()
                    .accessibilityLabel(Text("\(detail.codeLabel) \(code)"))
            }
            Spacer(minLength: 8)
            if let payload = detail.qrPayload {
                Button {
                    showsFullCode = true
                } label: {
                    QRCodeView(payload: payload)
                        .frame(width: 96, height: 96)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(L("Pokaż kod QR na pełnym ekranie")))
            }
        }
    }

    private func pointRow(_ point: PickupPoint) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "mappin.and.ellipse")
                .font(DSFont.body)
                .foregroundStyle(DS.text3)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                if isOutgoing {
                    // Nadawca nadaje gdziekolwiek — ten punkt to miejsce, w którym paczkę odbierze adresat.
                    Text(L("Odbiorca odbierze w"))
                        .font(DSFont.secondary)
                        .foregroundStyle(DS.text3)
                }
                if let name = point.name {
                    Text(name)
                        .font(DSFont.bodyStrong)
                        .foregroundStyle(DS.text)
                }
                Text(address(point))
                    .font(DSFont.secondary)
                    .foregroundStyle(DS.text2)
                if let hint = point.hint {
                    Text(hint)
                        .font(DSFont.secondary)
                        .foregroundStyle(DS.text3)
                }
            }
        }
    }

    private func deadlineRow(_ deadline: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "clock")
                .font(DSFont.body)
                .foregroundStyle(detail.isUrgent ? DS.red : DS.amberText)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(isOutgoing ? L("Odbiorca ma czas do") : L("Odbierz do"))
                    .font(DSFont.secondary)
                    .foregroundStyle(DS.text3)
                Text(deadline)
                    .font(DSFont.bodyStrong)
                    .foregroundStyle(detail.isUrgent ? DS.red : DS.text)
                    .contentTransition(.numericText())
                if let countdown = detail.countdown {
                    PickupCountdownBar(countdown: countdown, height: 4)
                        .padding(.top, 7)
                }
            }
        }
    }

    private func address(_ point: PickupPoint) -> String {
        var parts: [String] = []
        if let street = point.street, !street.isEmpty {
            parts.append(street)
        }
        let city: String = [point.postalCode, point.city].compactMap { $0 }.joined(separator: " ")
        if !city.isEmpty {
            parts.append(city)
        }
        return parts.joined(separator: ", ")
    }

    /// Wąska karta (zewnętrzny ekran iPhone'a Duo, długie tłumaczenia) nie mieści ikon obok napisów —
    /// wtedy zostają same napisy zamiast uciętych „Pokaż k…”.
    private var buttons: some View {
        ViewThatFits(in: .horizontal) {
            buttonRow(showsIcons: true)
            buttonRow(showsIcons: false)
        }
    }

    private func buttonRow(showsIcons: Bool) -> some View {
        HStack(spacing: 8) {
            if detail.pickupCode != nil {
                Button {
                    showsFullCode = true
                } label: {
                    buttonLabel(L("Pokaż kod"), systemImage: "qrcode", showsIcon: showsIcons)
                }
                .buttonStyle(DSButtonStyle(kind: .primary))
            }
            if let destination = pickupDestination {
                Button {
                    navigate(to: destination)
                } label: {
                    buttonLabel(L("Nawiguj"), systemImage: "location", showsIcon: showsIcons)
                }
                .buttonStyle(DSButtonStyle(kind: .secondary))
            }
            if let code = detail.pickupCode {
                Button {
                    copy(code)
                } label: {
                    Image(systemName: showsCopied ? "checkmark" : "doc.on.doc")
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 20)
                }
                .buttonStyle(DSButtonStyle(kind: .secondary, expands: false))
                .accessibilityLabel(Text(L("Kopiuj kod")))
            }
        }
    }

    @ViewBuilder
    private func buttonLabel(_ title: String, systemImage: String, showsIcon: Bool) -> some View {
        if showsIcon {
            Label(title, systemImage: systemImage)
        } else {
            // Ostatnia deska ratunku: napis lekko się zmniejsza, zanim zostanie ucięty.
            Text(title)
                .minimumScaleFactor(0.8)
        }
    }

    /// Sam przycisk niczego nie otwiera: prowadzi do ekranu, który sprawdza odległość i prosi o potwierdzenie.
    private var remoteOpenButton: some View {
        Button {
            if let flow = store.makeRemoteOpenFlow(for: detail.id) {
                openFlow = flow
            } else {
                showsOpenUnavailable = true
            }
        } label: {
            Label(L("Otwórz skrytkę zdalnie"), systemImage: "lock.open")
        }
        .buttonStyle(DSButtonStyle(kind: .secondary))
    }

    private func copy(_ code: String) {
        UIPasteboard.general.string = code
        copyCount += 1
        showsCopied = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            showsCopied = false
        }
    }

    /// Nawigacja ma sens tylko dla odbiorcy — nadawca nie jedzie do punktu, w którym paczkę odbierze ktoś inny.
    private var pickupDestination: PickupDestination? {
        isOutgoing ? nil : PickupDestination(point: detail.pickupPoint)
    }

    /// Otwiera trasę w aplikacji z ustawień; gdy żadna nie jest wybrana, a jest ich kilka — pyta.
    private func navigate(to destination: PickupDestination) {
        let installed: [NavigationApp] = InstalledNavigationApps.current()
        let choice = NavigationChoice.resolve(preferred: store.settings.navigationApp, installed: installed,
                                              destination: destination)
        switch choice {
        case .open(_, let url):
            openURL(url)
        case .ask(let apps):
            navigationApps = apps
            showsNavigationChoice = true
        case .unavailable:
            break
        }
    }

    private func open(_ app: NavigationApp) {
        guard let destination = pickupDestination, let url = app.url(to: destination) else { return }
        openURL(url)
    }
}

/// Aplikacje do nawigacji obecne na tym urządzeniu. System odpowiada tylko na schematy wymienione
/// w `LSApplicationQueriesSchemes` (Info.plist).
@MainActor
enum InstalledNavigationApps {
    static func current() -> [NavigationApp] {
        NavigationApp.allCases.filter { app in
            guard let url = URL(string: "\(app.scheme)://") else { return false }
            return UIApplication.shared.canOpenURL(url)
        }
    }
}

/// Kod odbioru albo nadania i QR na pełnym ekranie, z podbitą jasnością — do zeskanowania przy automacie.
/// Zawsze na białym tle: czytniki automatów gorzej radzą sobie z odwróconym kontrastem.
struct FullCodeScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    let detail: ParcelDetailModel
    @State private var previousBrightness: CGFloat?

    var body: some View {
        VStack(spacing: 24) {
            HStack {
                CarrierBadge(carrier: detail.carrier, height: 34)
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.headline)
                        .foregroundStyle(Color.black)
                        .padding(12)
                        .background {
                            Circle().fill(Color.black.opacity(0.08))
                        }
                }
                .accessibilityLabel(Text(L("Zamknij")))
            }
            Spacer(minLength: 0)
            if verticalSizeClass == .compact {
                // Niski ekran (telefon w poziomie): kod QR i kod cyfrowy obok siebie, żeby oba były duże.
                HStack(spacing: 32) {
                    qrCode
                    VStack(spacing: 14) {
                        codeText
                        pointName
                    }
                    .frame(maxWidth: .infinity)
                }
            } else {
                qrCode
                codeText
                pointName
            }
            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            Color.white.ignoresSafeArea()
        }
        .onAppear {
            raiseBrightness()
        }
        .onDisappear {
            restoreBrightness()
        }
    }

    @ViewBuilder
    private var qrCode: some View {
        if let payload = detail.qrPayload {
            QRCodeView(payload: payload)
                .frame(maxWidth: 300, maxHeight: 300)
        }
    }

    @ViewBuilder
    private var codeText: some View {
        if let code = detail.pickupCode {
            VStack(spacing: 6) {
                Text(detail.codeLabel)
                    .font(Font.subheadline.weight(.medium))
                    .foregroundStyle(Color.black.opacity(0.55))
                Text(CodeFormat.spaced(code))
                    .font(.system(size: 60, weight: .semibold, design: .monospaced))
                    .minimumScaleFactor(0.4)
                    .lineLimit(1)
                    .foregroundStyle(Color.black)
            }
        }
    }

    @ViewBuilder
    private var pointName: some View {
        if let name = detail.pickupPoint?.name {
            Text(name)
                .font(.title3.weight(.semibold))
                .foregroundStyle(Color.black.opacity(0.7))
        }
    }

    private var screen: UIScreen? {
        let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene
        return scene?.screen
    }

    private func raiseBrightness() {
        guard let screen else { return }
        previousBrightness = screen.brightness
        screen.brightness = 1
    }

    private func restoreBrightness() {
        guard let screen, let previousBrightness else { return }
        screen.brightness = previousBrightness
    }
}
