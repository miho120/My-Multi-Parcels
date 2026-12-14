import AVFoundation
import ParcelAppCore
import ParcelKit
import SwiftUI
import UIKit
import Vision
import VisionKit

/// Odczyt kodu z etykiety przez VisionKit. Do formularza trafia wyłącznie numer przesyłki.
struct ParcelBarcodeScanner: View {
    @Environment(AppSession.self) private var session
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @AccessibilityFocusState private var rejectionFocused: Bool

    private enum Mode {
        case checking, denied, unavailable
        case ready(DataScannerViewController)
    }

    @State private var mode: Mode = .checking
    @State private var rejected = false
    let onScan: (String) -> Void

    private var active: Bool { scenePhase == .active && !session.lock.isCovered }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    if active {
                        content
                    }
                }
                .padding(DS.margin)
                .frame(maxWidth: DSLayout.readableWidth)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .multilineTextAlignment(.center)
            .dsScreenBackground()
            .navigationTitle(L("Skanuj kod kreskowy"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Anuluj")) { dismiss() }
                }
            }
        }
        .task(id: active) { await prepareCamera() }
    }

    @ViewBuilder private var content: some View {
        switch mode {
        case .checking:
            ProgressView()
        case .ready(let scanner):
            Text(L("Umieść kod kreskowy z etykiety w ramce."))
                .font(DSFont.body)
            BarcodePreview(scanner: scanner) { event in
                guard active else { return }
                switch event {
                case .number(let value): onScan(value)
                case .invalid: rejected = true
                case .unavailable: mode = .unavailable
                }
            }
            .id(ObjectIdentifier(scanner))
            .aspectRatio(2, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: DS.radius))
            .overlay {
                RoundedRectangle(cornerRadius: DS.radius)
                    .strokeBorder(DS.accent, lineWidth: 3)
                    .allowsHitTesting(false)
            }
            .privacySensitive()
            .accessibilityHidden(true)
            .onAppear {
                do { try scanner.startScanning() }
                catch { mode = .unavailable }
            }
            if rejected {
                Label(L("Ten kod nie zawiera numeru przesyłki. Zeskanuj inny kod."), systemImage: "exclamationmark.triangle")
                    .accessibilityFocused($rejectionFocused)
                    .onAppear { rejectionFocused = true }
            }
        case .denied:
            Text(L("Zezwól na dostęp do aparatu w ustawieniach lub wpisz numer przesyłki ręcznie."))
            if let url = URL(string: UIApplication.openSettingsURLString) {
                Button { openURL(url) } label: {
                    Label(L("Otwórz ustawienia systemu"), systemImage: "gear")
                }
                .buttonStyle(DSButtonStyle(kind: .secondary))
            }
        case .unavailable:
            Text(L("Aparat jest niedostępny. Wpisz numer przesyłki ręcznie."))
        }
    }

    private func prepareCamera() async {
        mode = .checking
        rejected = false
        guard active else { return }
        guard DataScannerViewController.isSupported else {
            mode = .unavailable
            return
        }
        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
            _ = await AVCaptureDevice.requestAccess(for: .video)
        }
        guard !Task.isCancelled, active else { return }
        if AVCaptureDevice.authorizationStatus(for: .video) == .denied {
            mode = .denied
            return
        }
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized, DataScannerViewController.isAvailable else {
            mode = .unavailable
            return
        }
        mode = .ready(DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.code128, .code39, .code93, .i2of5, .itf14, .ean8, .ean13])],
            qualityLevel: .accurate,
            recognizesMultipleItems: false,
            isHighFrameRateTrackingEnabled: false,
            isPinchToZoomEnabled: true,
            isGuidanceEnabled: false,
            isHighlightingEnabled: true
        ))
    }
}

private struct BarcodePreview: UIViewControllerRepresentable {
    enum Event {
        case number(String), invalid, unavailable
    }

    let scanner: DataScannerViewController
    let onEvent: (Event) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onEvent: onEvent) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}

    static func dismantleUIViewController(_ controller: DataScannerViewController, coordinator: Coordinator) {
        coordinator.stop(controller)
    }

    @MainActor final class Coordinator: DataScannerViewControllerDelegate {
        private let onEvent: (Event) -> Void
        private var stopped = false

        init(onEvent: @escaping (Event) -> Void) { self.onEvent = onEvent }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            guard !stopped else { return }
            for case .barcode(let barcode) in items {
                guard let payload = barcode.payloadStringValue, let number = CarrierDetector.scannedNumber(payload) else {
                    onEvent(.invalid)
                    continue
                }
                stop(scanner)
                onEvent(.number(number))
                return
            }
        }

        func dataScanner(_ scanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            guard !stopped else { return }
            stop(scanner)
            onEvent(.unavailable)
        }

        func stop(_ scanner: DataScannerViewController) {
            guard !stopped else { return }
            stopped = true
            scanner.delegate = nil
            scanner.stopScanning()
        }
    }
}
