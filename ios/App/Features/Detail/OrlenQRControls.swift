import Foundation
import ImageIO
import ParcelAppCore
import ParcelKit
import PhotosUI
import SwiftUI
import Vision

/// System przekazuje wyłącznie wybrane zdjęcie. Do potwierdzenia trafia sama treść QR.
struct OrlenQRControls: View {
    @Environment(AppStore.self) private var store
    let detail: ParcelDetailModel
    @State private var selection: PhotosPickerItem?
    @State private var candidate: String?
    @State private var showsRemoval = false
    @State private var problem: String?
    @State private var changes = 0
    @AccessibilityFocusState private var problemFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if detail.hasImportedPickupQR {
                Button(role: .destructive) {
                    showsRemoval = true
                } label: {
                    Label(L("Usuń kod QR"), systemImage: "trash")
                        .font(DSFont.secondary)
                        .frame(minHeight: 44)
                }
                .accessibilityIdentifier("removeOrlenQR")
            } else if detail.orlenLocker, detail.qrPayload == nil {
                picker
            }
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .font(DSFont.secondary)
                    .foregroundStyle(DS.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityFocused($problemFocused)
                    .onAppear { problemFocused = true }
            }
        }
        .task(id: selection) {
            guard let item = selection else { return }
            problem = nil
            let payload = await OrlenQRReader().read(item)
            guard !Task.isCancelled, selection == item else { return }
            selection = nil
            if let payload {
                candidate = payload
            } else {
                problem = L("Nie udało się odczytać kodu. Wybierz wyraźne zdjęcie z jednym kodem QR.")
            }
        }
        .alert(L("Czy to kod odbioru tej paczki?"), isPresented: Binding(
            get: { candidate != nil },
            set: { if !$0 { candidate = nil } }
        ), presenting: candidate) { payload in
            Button(L("Zapisz kod QR")) { save(payload) }
            Button(L("Anuluj"), role: .cancel) {}
        } message: { _ in
            Text(verbatim: confirmation)
        }
        .alert(L("Usuń zapisany kod QR?"), isPresented: $showsRemoval) {
            Button(L("Usuń kod QR"), role: .destructive) { save(nil) }
            Button(L("Anuluj"), role: .cancel) {}
        } message: {
            Text(L("Kod QR zniknie z tej paczki. Zdjęcie pozostanie bez zmian."))
        }
        .successHaptics(trigger: changes)
    }

    private var picker: some View {
        VStack(alignment: .leading, spacing: 10) {
            PhotosPicker(selection: $selection, matching: .images, preferredItemEncoding: .current) {
                if selection == nil {
                    Label(L("Dodaj kod QR ze zdjęcia"), systemImage: "qrcode.viewfinder")
                } else {
                    ProgressView().accessibilityLabel(Text(L("Kod QR")))
                }
            }
            .buttonStyle(DSButtonStyle(kind: detail.pickupCode == nil ? .primary : .secondary))
            .disabled(selection != nil)
            .accessibilityIdentifier("importOrlenQR")
            Text(L("Wybierz zrzut ekranu z kodem odbioru z wiadomości lub aplikacji ORLEN Paczka."))
                .font(DSFont.secondary)
                .foregroundStyle(DS.text2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var confirmation: String {
        let number = store.tracked(detail.id)?.parcel.trackingNumber
        let note = L("Sprawdź numer przesyłki. Multi Parcels nie może zweryfikować kodu. Na urządzeniu zapiszemy tylko kod QR.")
        return [detail.title, number == detail.title ? nil : number, note]
            .compactMap { $0 }
            .joined(separator: "\n\n")
    }

    private func save(_ payload: String?) {
        guard store.setOrlenPickupQR(detail.id, payload: payload) else {
            problem = L("Nie można zapisać kodu dla tej paczki.")
            return
        }
        problem = nil
        changes += 1
    }
}

/// Dekodowanie poza głównym aktorem. Ani zdjęcie, ani wynik nie trafiają do plików lub logów.
private actor OrlenQRReader {
    func read(_ item: PhotosPickerItem) async -> String? {
        guard let data = try? await item.loadTransferable(type: Data.self), !Task.isCancelled,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2048
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              !Task.isCancelled else { return nil }
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        do {
            try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        } catch {
            return nil
        }
        guard let codes = request.results, codes.count == 1, let code = codes.first else { return nil }
        // Dla kodu numerycznego Vision może zwrócić sam tekst. Zachowujemy też zera i odstępy.
        let payload: String?
        if let bytes = code.payloadData, !bytes.isEmpty {
            payload = String(validating: bytes, as: UTF8.self)
        } else {
            payload = code.payloadStringValue
        }
        guard let payload, payload.utf8.count <= 1024, payload.nilIfBlank != nil,
              !payload.utf8.contains(0) else { return nil }
        return payload
    }
}
