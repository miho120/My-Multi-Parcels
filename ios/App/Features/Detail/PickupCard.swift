import SwiftUI
import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins
import ParcelKit
import ParcelAppCore

/// Kod i numer czytamy znak po znaku, bez grupowania tysięcy i pomijania początkowych zer.
/// Gdy system zasłania dane, nie przekazujemy surowej wartości także do VoiceOver.
private struct ParcelIdentifier: ViewModifier {
    @Environment(\.redactionReasons) private var redaction
    let value: String

    func body(content: Content) -> some View {
        content
            .privacySensitive()
            .accessibilityLabel(Text(verbatim: redaction.contains(.privacy) ? "" : value).speechSpellsOutCharacters())
            .accessibilityHidden(redaction.contains(.privacy))
    }
}

extension View {
    func parcelIdentifier(_ value: String) -> some View {
        modifier(ParcelIdentifier(value: value))
    }
}

private struct ParcelCode: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .title) private var size: CGFloat = 40
    let code: String
    var fullScreen = false

    var body: some View {
        Text(verbatim: CodeFormat.spaced(code))
            .font(.system(size: fullScreen ? size * 1.5 : size, weight: .semibold, design: .monospaced))
            .foregroundStyle(DS.text)
            .lineLimit(typeSize.isAccessibilitySize || code.count > 8 ? nil : 1)
            .minimumScaleFactor(typeSize.isAccessibilitySize ? 1 : (fullScreen ? 0.4 : 0.5))
            .fixedSize(horizontal: false, vertical: true)
            .parcelIdentifier(code)
    }
}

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
            .privacySensitive()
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

/// Code 128 z konta przewoźnika. Białe marginesy są częścią obrazu dla skanera.
private struct PickupBarcode: View {
    @Environment(\.redactionReasons) private var redaction
    let payload: String
    private static let context = CIContext()

    var body: some View {
        if !redaction.contains(.privacy), let image = barcode {
            Image(decorative: image, scale: 1)
                .interpolation(.none)
                .resizable()
                .aspectRatio(3.2, contentMode: .fit)
                .padding(.vertical, 8)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 10))
                .privacySensitive()
        }
    }

    private var barcode: CGImage? {
        let filter = CIFilter.code128BarcodeGenerator()
        filter.message = Data(payload.utf8)
        filter.quietSpace = 12
        guard let output = filter.outputImage else { return nil }
        return Self.context.createCGImage(output, from: output.extent)
    }
}

private struct PocztexSMSControls: View {
    @Environment(AppStore.self) private var store
    let detail: ParcelDetailModel
    @State private var invalidMessage = false

    var body: some View {
        if detail.hasImportedPocztexSMS {
            Button {
                store.setPocztexPickupSMS(detail.id, message: nil)
            } label: {
                Label(L("Usuń dane z SMS-a"), systemImage: "trash")
                    .frame(minHeight: 44)
            }
            .font(DSFont.secondary)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(L("Wklej SMS z Pocztexu"))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityHidden(true)
                    Spacer()
                    PasteButton(payloadType: String.self) { values in
                        let message = values.count == 1 ? values[0] : ""
                        DispatchQueue.main.async {
                            invalidMessage = !store.setPocztexPickupSMS(detail.id, message: message)
                        }
                    }
                    .labelStyle(.iconOnly)
                    .buttonBorderShape(.capsule)
                    .tint(DS.accentFill)
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityLabel(Text(L("Wklej SMS z Pocztexu")))
                }
                if invalidMessage {
                    Text(L("Wklej cały SMS z kodem odbioru tej paczki."))
                        .font(DSFont.secondary)
                        .foregroundStyle(DS.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                PocztexSMSPhotoButton(detail: detail)
            }
        }
    }
}

/// Odbiór albo nadanie: kod, QR, punkt, termin i nawigacja — na jednej wyniesionej powierzchni.
struct PickupCard: View {
    @Environment(AppStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.motionEnabled) private var motionEnabled
    let detail: ParcelDetailModel
    @Binding var markChangeCount: Int
    @State private var showsFullCode: Bool = false
    /// Aplikacje do wyboru po naciśnięciu „Nawiguj” (gdy jest ich kilka i żadna nie jest ustawiona jako domyślna).
    @State private var navigationApps: [NavigationApp] = []
    @State private var showsNavigationChoice: Bool = false
    @State private var openFlow: RemoteOpenFlow?
    @State private var showsOpenUnavailable: Bool = false
    @State private var orlenLinkFailed = false
    @State private var copyCount: Int = 0
    @State private var showsCopied: Bool = false

    private var isOutgoing: Bool {
        detail.direction == .outgoing
    }

    private var hasCode: Bool {
        detail.pickupCode != nil || detail.qrPayload != nil || detail.barcodePayload != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let count = detail.compartmentCount {
                Label(Phrases.multiCompartment(count), systemImage: "square.stack.3d.up")
                    .font(DSFont.bodyStrong)
                    .foregroundStyle(DS.accent)
            }
            if hasCode {
                codeRow
            }
            if detail.orlenLocker, detail.qrPayload != nil {
                Text(L("Na automacie wybierz „Odbierz paczkę” i pokaż kod QR czytnikowi."))
                    .font(DSFont.secondary)
                    .foregroundStyle(DS.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let point = detail.pickupPoint {
                pointRow(point)
            }
            if let deadline = detail.deadlineText ?? detail.estimatedPickupText {
                deadlineRow(deadline)
            }
            if hasCode || pickupDestination != nil {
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
            if (detail.orlenLocker && detail.qrPayload == nil) || detail.hasImportedPickupQR {
                OrlenQRControls(detail: detail)
                    .id(detail.id)
            }
            if detail.orlenLocker {
                orlenPickup
            }
            if detail.canImportPocztexSMS || detail.hasImportedPocztexSMS {
                PocztexSMSControls(detail: detail)
                    .id(detail.id)
            }
            if detail.canMarkPickedUp {
                VStack(alignment: .leading, spacing: 4) {
                    Divider()
                    ParcelMarkButton(parcelID: detail.id, mark: .pickup(pending: false), changeCount: $markChangeCount)
                        .buttonStyle(InlineParcelMarkStyle())
                        .accessibilityIdentifier("markParcelCollected")
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, detail.canMarkPickedUp ? 4 : 16)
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

    private var orlenPickup: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            if detail.qrPayload == nil {
                Text(L("Odbiór w aplikacji ORLEN Paczka"))
                    .font(DSFont.label)
                    .foregroundStyle(DS.text)
                    .accessibilityAddTraits(.isHeader)
                Text(L("Przy automacie wybierz tę przesyłkę w aplikacji ORLEN Paczka i stuknij „Otwórz zdalnie”. Potrzebny jest dostęp do lokalizacji."))
                    .font(DSFont.secondary)
                    .foregroundStyle(DS.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let page = URL(string: "https://apps.apple.com/pl/app/orlen-paczka/id1581130767") {
                Button {
                    openURL(page) { opened in orlenLinkFailed = !opened }
                } label: {
                    Label(L("ORLEN Paczka w App Store"), systemImage: "arrow.up.right.square")
                        .font(DSFont.body)
                        .frame(minHeight: 44)
                }
                .accessibilityAddTraits(.isLink)
                .accessibilityIdentifier("orlenApp")
            }
            if orlenLinkFailed {
                Label(L("Nie można otworzyć strony."), systemImage: "exclamationmark.triangle")
                    .font(DSFont.secondary)
            }
        }
    }

    private var codeRow: some View {
        let stacked = typeSize.isAccessibilitySize || detail.barcodePayload != nil
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 14))
        return layout {
            if let code = detail.pickupCode {
                VStack(alignment: .leading, spacing: 6) {
                    Text(detail.codeLabel)
                        .font(DSFont.label)
                        .foregroundStyle(DS.text3)
                        .accessibilityAddTraits(.isHeader)
                    ParcelCode(code: code)
                }
                if !stacked { Spacer(minLength: 8) }
            }
            if let payload = detail.barcodePayload {
                Button {
                    showsFullCode = true
                } label: {
                    PickupBarcode(payload: payload)
                        .frame(maxWidth: 250)
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .accessibilityLabel(Text(L("Pokaż kod")))
                .accessibilityIdentifier("pickupBarcode")
            } else if let payload = detail.qrPayload {
                let size: CGFloat = detail.pickupCode == nil ? 160 : 96
                Button {
                    showsFullCode = true
                } label: {
                    QRCodeView(payload: payload)
                        .frame(width: size, height: size)
                }
                .buttonStyle(.plain)
                .frame(maxWidth: detail.pickupCode == nil ? .infinity : nil)
                .accessibilityLabel(Text(L("Pokaż kod QR na pełnym ekranie")))
            }
        }
    }

    private func pointRow(_ point: PickupPoint) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "mappin.and.ellipse")
                .font(DSFont.body)
                .foregroundStyle(DS.text3)
                .frame(width: typeSize.isAccessibilitySize ? nil : 20)
                .accessibilityHidden(true)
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
        .accessibilityElement(children: .combine)
    }

    private func deadlineRow(_ deadline: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: detail.isUrgent ? "exclamationmark.triangle.fill" : "clock")
                .font(DSFont.body)
                .foregroundStyle(detail.isUrgent ? DS.red : DS.amberText)
                .frame(width: typeSize.isAccessibilitySize ? nil : 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(detail.estimatedPickupText != nil ? L("Szacowany termin odbioru")
                     : (isOutgoing ? L("Odbiorca ma czas do") : L("Odbierz do")))
                    .font(DSFont.secondary)
                    .foregroundStyle(DS.text3)
                Text(deadline)
                    .font(DSFont.bodyStrong)
                    .foregroundStyle(detail.isUrgent ? DS.red : DS.text)
                    .contentTransition(motionEnabled ? .numericText() : .identity)
                if let countdown = detail.countdown {
                    PickupCountdownBar(countdown: countdown, height: 4)
                        .padding(.top, 7)
                }
            }
        }
        .accessibilityElement(children: .combine)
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
    @ViewBuilder
    private var buttons: some View {
        if typeSize >= .xxLarge {
            buttonRow(showsIcons: true, stacked: true)
        } else {
            ViewThatFits(in: .horizontal) {
                buttonRow(showsIcons: true)
                buttonRow(showsIcons: false)
                buttonRow(showsIcons: true, stacked: true)
            }
        }
    }

    private func buttonRow(showsIcons: Bool, stacked: Bool = false) -> some View {
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            if hasCode {
                Button {
                    showsFullCode = true
                } label: {
                    buttonLabel(L("Pokaż kod"), systemImage: detail.barcodePayload == nil ? "qrcode" : "barcode",
                                showsIcon: showsIcons)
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
                    if stacked {
                        Label(showsCopied ? L("Skopiowano") : L("Kopiuj kod"), systemImage: showsCopied ? "checkmark" : "doc.on.doc")
                    } else {
                        Image(systemName: showsCopied ? "checkmark" : "doc.on.doc")
                            .contentTransition(motionEnabled ? .symbolEffect(.replace) : .identity)
                            .frame(width: 20)
                    }
                }
                .buttonStyle(DSButtonStyle(kind: .secondary, expands: stacked))
                .accessibilityLabel(Text(L("Kopiuj kod")))
                .accessibilityInputLabels([Text(L("Kopiuj kod")), Text(isOutgoing ? L("Kopiuj kod nadania") : L("Kopiuj kod odbioru"))])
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
        AppClipboard.copy(code)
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

/// Kod na pełnym ekranie. Tylko QR wymaga białego tła. Jasność zwiększamy na życzenie.
struct FullCodeScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    let detail: ParcelDetailModel
    @State private var previousBrightness: CGFloat?

    var body: some View {
        VStack(spacing: 24) {
            HStack {
                CarrierBadge(carrier: detail.carrier, height: 34)
                Spacer()
                if detail.qrPayload != nil || detail.barcodePayload != nil {
                    Toggle(isOn: Binding(
                        get: { previousBrightness != nil },
                        set: { enabled in
                            if enabled { raiseBrightness() } else { restoreBrightness() }
                        }
                    )) {
                        Label(L("Maksymalna jasność"), systemImage: previousBrightness == nil ? "sun.max" : "sun.max.fill")
                            .labelStyle(.iconOnly)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .toggleStyle(.button)
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(L("Maksymalna jasność")))
                }
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.headline)
                        .foregroundStyle(DS.text)
                        .frame(minWidth: 44, minHeight: 44)
                        .background {
                            Circle().fill(DS.fill)
                        }
                }
                .accessibilityLabel(Text(L("Zamknij")))
            }
            Spacer(minLength: 0)
            if typeSize.isAccessibilitySize {
                ScrollView {
                    VStack(spacing: 16) {
                        codeText
                        scannableCode
                        pointName
                    }
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
                }
            } else if verticalSizeClass == .compact, detail.pickupCode != nil {
                // Niski ekran (telefon w poziomie): obraz i kod cyfrowy obok siebie, żeby oba były duże.
                HStack(spacing: 32) {
                    scannableCode
                    VStack(spacing: 14) {
                        codeText
                        pointName
                    }
                    .frame(maxWidth: .infinity)
                }
            } else {
                scannableCode
                codeText
                pointName
            }
            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            DS.bg.ignoresSafeArea()
        }
        .accessibilityAction(.escape) { dismiss() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { restoreBrightness() }
        }
        .onDisappear {
            restoreBrightness()
        }
    }

    @ViewBuilder
    private var scannableCode: some View {
        if let payload = detail.barcodePayload {
            PickupBarcode(payload: payload)
                .frame(maxWidth: 580)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(detail.codeLabel))
                .accessibilityIdentifier("fullPickupBarcode")
        } else if let payload = detail.qrPayload {
            QRCodeView(payload: payload)
                .frame(maxWidth: 300, maxHeight: 300)
                .accessibilityLabel(Text(L("Kod QR")))
        }
    }

    @ViewBuilder
    private var codeText: some View {
        if let code = detail.pickupCode {
            VStack(spacing: 6) {
                Text(detail.codeLabel)
                    .font(Font.subheadline.weight(.medium))
                    .foregroundStyle(DS.text2)
                    .accessibilityAddTraits(.isHeader)
                ParcelCode(code: code, fullScreen: true)
            }
        }
    }

    @ViewBuilder
    private var pointName: some View {
        if let name = detail.pickupPoint?.name {
            Text(name)
                .font(.title3.weight(.semibold))
                .foregroundStyle(DS.text2)
        }
    }

    private var screen: UIScreen? {
        let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene
        return scene?.screen
    }

    private func raiseBrightness() {
        guard previousBrightness == nil, let screen else { return }
        previousBrightness = screen.brightness
        screen.brightness = 1
    }

    private func restoreBrightness() {
        guard let previousBrightness else { return }
        if let screen, screen.brightness == 1 { screen.brightness = previousBrightness }
        self.previousBrightness = nil
    }
}
