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

/// Odbiór: kod, QR, punkt, termin i nawigacja.
struct PickupCard: View {
    @Environment(AppRouter.self) private var router
    let detail: ParcelDetailModel
    @State private var showsFullCode: Bool = false
    @State private var copied: Bool = false

    private var skin: CarrierSkin { detail.carrier.skin }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let code = detail.pickupCode {
                codeRow(code)
            }
            if let point = detail.pickupPoint {
                pointRow(point)
            }
            if let deadline = detail.deadlineText {
                Label(deadline, systemImage: "hourglass")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(detail.isUrgent ? Color.orange : Color.secondary)
            }
            buttons
        }
        .padding(Theme.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardBackground()
        .fullScreenCover(isPresented: $showsFullCode) {
            FullCodeScreen(detail: detail)
        }
        .selectionHaptics(trigger: copied)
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
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Kod odbioru")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(code)
                    .font(.system(size: 38, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .kerning(3)
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                Button {
                    UIPasteboard.general.string = code
                    copied.toggle()
                } label: {
                    Label("Kopiuj", systemImage: "doc.on.doc")
                        .font(.footnote.weight(.semibold))
                }
            }
            Spacer(minLength: 8)
            if let payload = detail.qrPayload {
                Button {
                    showsFullCode = true
                } label: {
                    QRCodeView(payload: payload)
                        .frame(width: 104, height: 104)
                }
                .buttonStyle(CardButtonStyle())
                .accessibilityLabel(Text("Pokaż kod QR na pełnym ekranie"))
            }
        }
    }

    private func pointRow(_ point: PickupPoint) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "mappin.and.ellipse")
                .font(.title3)
                .foregroundStyle(skin.accent)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                if let name = point.name {
                    Text(name)
                        .font(.subheadline.weight(.semibold))
                }
                Text(address(point))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let hint = point.hint {
                    Text(hint)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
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

    private var buttons: some View {
        HStack(spacing: 10) {
            if detail.pickupCode != nil {
                Button {
                    showsFullCode = true
                } label: {
                    Label("Pokaż kod", systemImage: "qrcode.viewfinder")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .tint(Theme.brandFill)
            }
            if let url = mapsURL {
                Link(destination: url) {
                    Label("Nawiguj", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
            }
        }
        .controlSize(.large)
    }

    /// Adres do Map Apple: współrzędne punktu albo — gdy ich brak — wyszukiwanie po adresie.
    private var mapsURL: URL? {
        guard let point = detail.pickupPoint else { return nil }
        var components = URLComponents(string: "https://maps.apple.com/")
        if let location = point.location {
            components?.queryItems = [
                URLQueryItem(name: "daddr", value: "\(location.latitude),\(location.longitude)"),
                URLQueryItem(name: "dirflg", value: "d"),
            ]
        } else {
            let query: String = [point.name, point.street, point.city].compactMap { $0 }.joined(separator: " ")
            guard !query.isEmpty else { return nil }
            components?.queryItems = [URLQueryItem(name: "q", value: query)]
        }
        return components?.url
    }
}

/// Kod odbioru i QR na pełnym ekranie, z podbitą jasnością — do zeskanowania przy automacie.
struct FullCodeScreen: View {
    @Environment(\.dismiss) private var dismiss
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
                .accessibilityLabel(Text("Zamknij"))
            }
            Spacer(minLength: 0)
            if let payload = detail.qrPayload {
                QRCodeView(payload: payload)
                    .frame(maxWidth: 300, maxHeight: 300)
            }
            if let code = detail.pickupCode {
                Text(code)
                    .font(.system(size: 64, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .kerning(6)
                    .minimumScaleFactor(0.4)
                    .lineLimit(1)
                    .foregroundStyle(Color.black)
            }
            if let name = detail.pickupPoint?.name {
                Text(name)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Color.black.opacity(0.7))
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
