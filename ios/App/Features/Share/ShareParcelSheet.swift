import SwiftUI
import UIKit
import ParcelKit
import ParcelAppCore

/// Paczka wskazana do udostępnienia (dla `.sheet(item:)`).
struct ShareTarget: Identifiable, Hashable {
    let id: String
}

/// Pliki `.mmparcel` przygotowane do wysłania. Zawierają kod odbioru, więc żyją krótko:
/// stare znikają przy każdym otwarciu arkusza i przy starcie aplikacji.
enum ShareFiles {
    private static var directory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("Shared", isDirectory: true)
    }

    static func clean() {
        try? FileManager.default.removeItem(at: directory)
    }

    static func write(_ shared: SharedParcel) -> URL? {
        guard let data = try? ParcelShareCodec.encode(shared) else { return nil }
        let folder: URL = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url: URL = folder.appendingPathComponent(ParcelShareCodec.fileName(for: shared))
            try data.write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen])
            return url
        } catch {
            return nil
        }
    }
}

/// Udostępnianie paczki innej osobie: plik dla aplikacji na drugim telefonie, zwykły tekst albo kod QR.
struct ShareParcelSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss

    @Environment(\.dynamicTypeSize) private var typeSize
    let parcelID: String

    @State private var includesCode: Bool = true
    @State private var includesPhone: Bool = true
    @State private var showsQR: Bool = false
    @State private var fileURL: URL?

    private var options: ParcelShareOptions {
        ParcelShareOptions(includesPickupCode: includesCode, includesPhone: includesPhone)
    }

    /// Wszystko, co da się dołączyć — żeby wiedzieć, które przełączniki mają sens.
    private var complete: SharedParcel? {
        store.sharedParcel(parcelID)
    }

    private var shared: SharedParcel? {
        store.sharedParcel(parcelID, options: options)
    }

    var body: some View {
        NavigationStack {
            content
                .dsScreenBackground()
                .navigationTitle(L("Udostępnij paczkę"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(L("Zamknij")) {
                            dismiss()
                        }
                    }
                }
        }
        .presentationDetents([.large])
        .onAppear {
            ShareFiles.clean()
            if store.isDemo, router.demoPresentation == "share-qr" {
                showsQR = true
            }
            prepare()
        }
        .onChange(of: options) { _, _ in
            prepare()
        }
    }

    @ViewBuilder
    private var content: some View {
        if let shared, let complete {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    SharedParcelSummary(parcel: shared, showsCode: false)
                    if complete.pickupCode != nil || complete.phone != nil {
                        optionsCard(complete)
                    }
                    actions(shared)
                    if showsQR, let link = ParcelShareCodec.link(for: shared) {
                        qrCard(link)
                    }
                    Text(L("Druga osoba otwiera plik albo skanuje kod i paczka pojawia się w jej Multi Parcels. Bez aplikacji przeczyta wszystko w wiadomości tekstowej."))
                        .font(DSFont.secondary)
                        .foregroundStyle(DS.text3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, DS.margin)
                .padding(.top, 10)
                .padding(.bottom, 28)
            }
        } else {
            ContentUnavailableView(L("Paczka niedostępna"), systemImage: "shippingbox",
                                   description: Text(L("Ta paczka została usunięta z listy.")))
        }
    }

    private func optionsCard(_ complete: SharedParcel) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(spacing: 0) {
                if complete.pickupCode != nil {
                    Toggle(isOn: $includesCode) {
                        Label(L("Dołącz kod odbioru"), systemImage: "key")
                            .labelStyle(DSRowLabelStyle())
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityHint(Text(L("Kto ma kod odbioru, może odebrać paczkę. Wysyłaj go tylko zaufanej osobie.")))
                    .padding(.vertical, typeSize.isAccessibilitySize ? 10 : 0)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 48)
                }
                if complete.pickupCode != nil, complete.phone != nil {
                    ActionDivider()
                }
                if let phone = complete.phone {
                    Toggle(isOn: $includesPhone) {
                        Label(L("Dołącz mój numer: \(PhoneNumber.formatted(phone))"), systemImage: "phone")
                            .labelStyle(DSRowLabelStyle())
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .privacySensitive()
                    .accessibilityHint(Text(L("Twój numer będzie etykietą tej paczki na liście drugiej osoby.")))
                    .padding(.vertical, typeSize.isAccessibilitySize ? 10 : 0)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 48)
                }
            }
            .tint(DS.accentFill)
            .dsCard()
            if complete.pickupCode != nil, includesCode {
                Label(L("Kto ma kod odbioru, może odebrać paczkę. Wysyłaj go tylko zaufanej osobie."), systemImage: "exclamationmark.triangle")
                    .font(DSFont.secondary)
                    .foregroundStyle(DS.amberText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            } else if complete.phone != nil, includesPhone {
                Text(L("Twój numer będzie etykietą tej paczki na liście drugiej osoby."))
                    .font(DSFont.secondary)
                    .foregroundStyle(DS.text3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
    }

    private func actions(_ shared: SharedParcel) -> some View {
        VStack(spacing: 10) {
            if let fileURL {
                ShareLink(item: fileURL, preview: SharePreview(title(shared), image: Image(systemName: "shippingbox"))) {
                    Label(L("Wyślij do aplikacji"), systemImage: "square.and.arrow.up")
                }
                .buttonStyle(DSButtonStyle(kind: .primary, height: 50))
            }
            let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
            layout {
                ShareLink(item: ParcelShareCodec.text(for: shared, now: Date())) {
                    Label(L("Jako tekst"), systemImage: "text.bubble")
                }
                .buttonStyle(DSButtonStyle(kind: .secondary, height: 46))
                Button {
                    showsQR.toggle()
                } label: {
                    Label(showsQR ? L("Ukryj kod QR") : L("Kod QR"), systemImage: "qrcode")
                }
                .buttonStyle(DSButtonStyle(kind: .secondary, height: 46))
            }
        }
    }

    private func qrCard(_ link: URL) -> some View {
        VStack(spacing: 12) {
            QRCodeView(payload: link.absoluteString)
                .frame(maxWidth: 260)
                .accessibilityLabel(Text(L("Kod QR z udostępnianą paczką")))
            Text(L("Zeskanuj aparatem drugiego telefonu"))
                .font(DSFont.secondary)
                .foregroundStyle(DS.text2)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 18)
        .dsCard()
    }

    private func title(_ shared: SharedParcel) -> String {
        if let name = shared.name?.nilIfBlank {
            return "\(shared.carrier.displayName) · \(name)"
        }
        return L("Paczka \(shared.carrier.displayName)")
    }

    private func prepare() {
        guard let shared else {
            fileURL = nil
            return
        }
        fileURL = ShareFiles.write(shared)
    }
}

/// Opis udostępnianej paczki: przewoźnik, nazwa, status, punkt, termin — taki sam u nadawcy i u odbiorcy.
struct SharedParcelSummary: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let parcel: SharedParcel
    /// U odbiorcy pokazujemy kod; u nadawcy wystarczy przełącznik „Dołącz kod odbioru”.
    var showsCode: Bool = true

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                CarrierIcon(carrier: parcel.carrier, size: 40)
                VStack(alignment: .leading, spacing: 3) {
                    Text(parcel.name?.nilIfBlank ?? parcel.sender?.nilIfBlank ?? parcel.carrier.displayName)
                        .font(DSFont.rowTitleStrong)
                        .foregroundStyle(DS.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    HStack(spacing: 6) {
                        StatusRing(status: parcel.status, size: 15)
                            .accessibilityHidden(true)
                        Text(statusText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .font(DSFont.body)
                    .foregroundStyle(DS.text2)
                }
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 10) {
                if let phone = parcel.phone {
                    fact("person", L("Od"), PhoneNumber.formatted(phone), identifier: phone)
                }
                if let point = parcel.pickupPoint, !point.isEmpty {
                    fact("mappin.and.ellipse", L("Punkt odbioru"),
                         [point.name?.nilIfBlank, point.addressLine].compactMap { $0 }.joined(separator: ", "))
                }
                if showsCode, let code = parcel.pickupCode?.nilIfBlank {
                    fact("key", L("Kod odbioru"), CodeFormat.spaced(code), identifier: code)
                }
                if let deadline = parcel.pickupDeadline {
                    fact("clock", L("Termin"), DayFormatter().pickupDeadline(deadline, now: Date()))
                }
                fact("number", L("Numer przesyłki"), CodeFormat.grouped(parcel.number), identifier: parcel.number)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard()
    }

    private var statusText: String {
        LT(parcel.statusText?.nilIfBlank ?? StatusNormalizer.sourceLabel(for: parcel.status))
    }

    private func fact(_ symbol: String, _ label: String, _ value: String, identifier: String? = nil) -> some View {
        let stacked = typeSize >= .xxLarge
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
        return layout {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: symbol)
                    .font(DSFont.secondary)
                    .frame(width: typeSize.isAccessibilitySize ? nil : 20)
                    .accessibilityHidden(true)
                Text(label)
                    .font(DSFont.body)
            }
            .foregroundStyle(DS.text3)
            if !stacked { Spacer(minLength: 8) }
            Group {
                if let identifier {
                    Text(value)
                        .font(DSFont.mono)
                        .parcelIdentifier(identifier)
                } else {
                    Text(value)
                        .font(DSFont.body)
                }
            }
            .foregroundStyle(DS.text)
            .multilineTextAlignment(stacked ? .leading : .trailing)
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
