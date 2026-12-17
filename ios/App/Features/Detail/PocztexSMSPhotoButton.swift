import Foundation
import ImageIO
import ParcelAppCore
import ParcelKit
import PhotosUI
import SwiftUI
import Vision

struct PocztexSMSPhotoButton: View {
    @Environment(AppStore.self) private var store
    let detail: ParcelDetailModel
    @State private var selection: PhotosPickerItem?
    @State private var preview: PocztexSMSPreview?
    @State private var problem: String?
    @AccessibilityFocusState private var problemFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            PhotosPicker(selection: $selection, matching: .images, preferredItemEncoding: .current) {
                if selection == nil {
                    Label(L("Dodaj kod ze zdjęcia"), systemImage: "text.viewfinder")
                        .frame(minHeight: 44)
                } else {
                    ProgressView().accessibilityLabel(Text(L("Kod odbioru")))
                        .frame(minHeight: 44)
                }
            }
            .disabled(selection != nil)
            .accessibilityIdentifier("importPocztexSMSPhoto")
            if let problem {
                Text(problem)
                    .foregroundStyle(DS.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityFocused($problemFocused)
                    .onAppear { problemFocused = true }
            }
        }
        .font(DSFont.secondary)
        .task(id: selection) {
            guard let item = selection, let number = store.tracked(detail.id)?.parcel.trackingNumber else { return }
            problem = nil
            let result = await PocztexPhotoReader().read(item, for: number)
            guard !Task.isCancelled, selection == item else { return }
            selection = nil
            if let result {
                preview = result
            } else {
                problem = L("Wybierz zrzut ekranu z całym SMS-em z Pocztexu.")
            }
        }
        .alert(L("Czy to kod odbioru tej paczki?"), isPresented: Binding(
            get: { preview != nil },
            set: { if !$0 { preview = nil } }
        ), presenting: preview) { candidate in
            Button(L("Zapisz")) {
                if !store.setPocztexPickupSMS(detail.id, message: candidate.message) {
                    problem = L("Nie można zapisać kodu dla tej paczki.")
                }
            }
            Button(L("Anuluj"), role: .cancel) {}
        } message: { candidate in
            let number = store.tracked(detail.id)?.parcel.trackingNumber ?? detail.title
            Text(verbatim: [number, candidate.address, CodeFormat.spaced(candidate.code)].joined(separator: "\n"))
        }
    }
}

/// Vision działa lokalnie i tylko na materiale wybranym w systemowym oknie.
/// Ani zdjęcie, ani treść pozostałych wiadomości nie opuszczają tego aktora.
private actor PocztexPhotoReader {
    func read(_ item: PhotosPickerItem, for number: String) async -> PocztexSMSPreview? {
        guard let data = try? await item.loadTransferable(type: Data.self), !Task.isCancelled,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2560
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              !Task.isCancelled else { return nil }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        do {
            if try request.supportedRecognitionLanguages().contains("pl-PL") {
                request.recognitionLanguages = ["pl-PL", "en-US"]
            }
            try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        } catch {
            return nil
        }
        guard !Task.isCancelled, let results = request.results else { return nil }
        let text = results.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        return PocztexSMSPreview(recognizedText: text, for: number, now: Date())
    }
}
