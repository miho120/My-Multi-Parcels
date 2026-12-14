import SwiftUI
import UIKit
import ParcelKit
import ParcelAppCore

/// Ręczne dodanie paczki po numerze przesyłki. Przewoźnik jest zgadywany z kształtu numeru.
struct AddParcelSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.motionEnabled) private var motionEnabled
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    @State private var number: String = ""
    @State private var name: String = ""
    @State private var pickedCarrier: Carrier?
    @State private var profileID: String = ""
    @State private var direction: ParcelDirection = .incoming
    @State private var errorText: String?
    @State private var showingScanner = false
    @State private var scanCount = 0
    @State private var initialized = false
    @FocusState private var numberFocused: Bool
    @AccessibilityFocusState private var numberReaderFocused: Bool

    private var expanded: Bool { typeSize >= .xxLarge }

    private var cleanedNumber: String {
        CarrierDetector.clean(number)
    }

    private var candidates: [Carrier] {
        CarrierDetector.candidates(for: number)
    }

    private var carrier: Carrier? {
        pickedCarrier ?? candidates.first
    }

    private var canAdd: Bool {
        cleanedNumber.count >= 6 && carrier != nil
    }

    var body: some View {
        NavigationStack {
            Form {
                directionSection
                numberSection
                carrierSection
                detailsSection
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if let errorText {
                    Label(errorText, systemImage: "exclamationmark.triangle")
                        .font(DSFont.secondary)
                        .foregroundStyle(DS.red)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, DS.margin)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(DS.bg)
                }
            }
            .scrollContentBackground(.hidden)
            .dsScreenBackground()
            .contentMargins(.top, 6, for: .scrollContent)
            .listSectionSpacing(.compact)
            .navigationTitle(L("Dodaj paczkę"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Anuluj")) {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Dodaj")) {
                        add()
                    }
                    .disabled(!canAdd)
                }
            }
            .onAppear {
                guard !initialized else { return }
                initialized = true
                // Dodawanie z listy „Wysłane” domyślnie dodaje paczkę wysłaną.
                direction = store.listPrefs.direction
                if router.demoPresentation == "add-filled" {
                    // Tryb demo: wypełniony formularz bez klawiatury, żeby zrzut pokazał cały arkusz.
                    number = "1Z999AA10123456784"
                    name = L("Słuchawki z USA")
                } else if router.demoPresentation == "add-sent" {
                    direction = .outgoing
                    number = "0000777888999D"
                    name = L("Zwrot do sklepu")
                } else if !voiceOver {
                    numberFocused = true
                }
            }
        }
        .presentationDetents([.large])
        .successHaptics(trigger: scanCount)
        .sheet(isPresented: $showingScanner, onDismiss: { numberReaderFocused = true }) {
            ParcelBarcodeScanner { value in
                guard showingScanner else { return }
                // Tylko wypełniamy pole. Użytkownik może poprawić numer i wybrać przewoźnika.
                number = value
                errorText = nil
                scanCount += 1
                showingScanner = false
            }
        }
        .onChange(of: number) { _, value in
            errorText = nil
            openSharedParcel(in: value)
        }
    }

    /// Wklejona wiadomość z udostępnioną paczką (z odnośnikiem `mymultiparcels://…`) otwiera podgląd tej paczki.
    private func openSharedParcel(in text: String) {
        guard let link = ParcelShareCodec.link(in: text) else { return }
        number = ""
        dismiss()
        let session: AppSession = session
        Task { @MainActor in
            // Podgląd udostępnionej paczki pokazuje się po zamknięciu tego arkusza.
            try? await Task.sleep(for: .milliseconds(500))
            _ = session.open(link)
        }
    }

    private var directionPicker: some View {
        Picker(L("Kierunek"), selection: $direction) {
            Text(L("Odbieram")).tag(ParcelDirection.incoming)
            Text(L("Wysyłam")).tag(ParcelDirection.outgoing)
        }
    }

    private var directionSection: some View {
        Section {
            if expanded {
                directionPicker.pickerStyle(.inline).dsFormRow()
            } else {
                directionPicker
                    .pickerStyle(.segmented)
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                    .listRowBackground(Color.clear)
            }
        }
    }

    private var entryLayout: AnyLayout {
        expanded ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
    }

    private var numberSection: some View {
        Section {
            entryLayout {
                TextField(L("Numer przesyłki"), text: $number, axis: .vertical)
                    .font(.body.monospaced())
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .focused($numberFocused)
                    .submitLabel(.done)
                    .lineLimit(1...4)
                    .privacySensitive()
                    .accessibilityLabel(Text(L("Numer przesyłki")))
                    .accessibilityFocused($numberReaderFocused)
                HStack(spacing: 6) {
                    Button {
                        numberFocused = false
                        showingScanner = true
                    } label: {
                        Label(L("Skanuj kod kreskowy"), systemImage: "barcode.viewfinder")
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    PasteButton(payloadType: String.self) { values in
                        let pasted: String = values.first ?? ""
                        DispatchQueue.main.async {
                            number = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                    }
                    .buttonBorderShape(.capsule)
                    .tint(DS.accentFill)
                    .frame(minWidth: 44, minHeight: 44)
                }
                .labelStyle(.iconOnly)
            }
            .dsFormRow()
        } header: {
            DSSectionLabel(title: L("Numer przesyłki"))
        } footer: {
            Text(numberHint)
                .dsFooterText()
        }
    }

    private var numberHint: String {
        if direction == .outgoing {
            return L("Paczki nadane z kont InPost, DHL, DPD, ORLEN i Pocztex pojawiają się same. Tu dodasz przesyłkę nadaną inaczej, np. zwrot do sklepu.")
        }
        return L("Paczki z kont przewoźników pojawiają się same. Tu dodasz przesyłkę, której nie ma na żadnym z Twoich kont. Możesz też wkleić wiadomość z paczką udostępnioną przez inną osobę.")
    }

    private var carrierSection: some View {
        Section {
            LazyVGrid(columns: [GridItem(expanded ? .flexible() : .adaptive(minimum: 76), spacing: 6)], spacing: 6) {
                ForEach(Carrier.manualCarriers, id: \.self) { item in
                    carrierButton(item)
                }
            }
            // Form zaokrągla także przezroczysty wiersz. Odsuwamy kafelki od jego narożników.
            .listRowInsets(EdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 6))
            .listRowBackground(Color.clear)
        } header: {
            DSSectionLabel(title: L("Przewoźnik"))
        } footer: {
            Text(carrierHint)
                .dsFooterText()
        }
    }

    private func carrierButton(_ item: Carrier) -> some View {
        let selected: Bool = carrier == item
        let suggested: Bool = candidates.contains(item)
        let title = item == .other ? L("Inny") : item.displayName
        let layout = expanded ? AnyLayout(HStackLayout(spacing: 10)) : AnyLayout(VStackLayout(spacing: 6))
        return Button {
            withMotion(motionEnabled) {
                pickedCarrier = item
                errorText = nil
            }
        } label: {
            layout {
                CarrierIcon(carrier: item, size: 26)
                    .accessibilityHidden(true)
                Text(title)
                    .font(expanded ? DSFont.bodyStrong : .caption2.weight(.medium))
                    .foregroundStyle(selected ? DS.text : DS.text2)
                    .lineLimit(expanded ? nil : 1)
                    .minimumScaleFactor(expanded ? 1 : 0.75)
                    .multilineTextAlignment(.leading)
                if expanded {
                    Spacer(minLength: 0)
                    if selected { Image(systemName: "checkmark") }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .padding(.horizontal, expanded ? 12 : 4)
            .background {
                RoundedRectangle(cornerRadius: DS.controlRadius, style: .continuous)
                    .fill(selected ? DS.fill : DS.surface)
            }
            .overlay {
                RoundedRectangle(cornerRadius: DS.controlRadius, style: .continuous)
                    .strokeBorder(selected ? DS.text : DS.line, lineWidth: selected ? 1.5 : DS.hairline)
            }
            .overlay(alignment: .topTrailing) {
                // Kropka: przewoźnik pasuje do kształtu wpisanego numeru.
                if selected && !expanded {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(DS.text)
                        .padding(4)
                } else if suggested && !selected {
                    Circle()
                        .fill(DS.accent)
                        .frame(width: 6, height: 6)
                        .padding(6)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
        .accessibilityInputLabels([Text(title)])
        .accessibilityAddTraits(selected ? AccessibilityTraits.isSelected : AccessibilityTraits())
    }

    private var carrierHint: String {
        guard let carrier else {
            return L("Wpisz numer — spróbuję rozpoznać przewoźnika.")
        }
        let manual = ManualParcel(carrier: carrier, number: cleanedNumber.isEmpty ? "0" : cleanedNumber, profileID: nil, addedAt: Date(),
                                  direction: direction)
        guard store.canAutoTrack(manual) else {
            return L("\(carrier.displayName): brak publicznego śledzenia po numerze — paczka będzie na liście z linkiem do strony przewoźnika.")
        }
        guard store.usesCarrierSite(manual) else {
            return L("\(carrier.displayName): status będzie sprawdzany automatycznie.")
        }
        // UPS, DHL i FedEx: status czytany ze strony przewoźnika, a w tle tylko przez własny klucz API.
        let keys: APIKeys = store.apiKeys
        switch carrier {
        case .dhl where keys.hasDHL, .ups where keys.hasUPS, .fedex where keys.hasFedEx:
            return L("\(carrier.displayName): status będzie sprawdzany automatycznie — na stronie przewoźnika, a w tle Twoim kluczem API.")
        case .fedex:
            return L("FedEx: przesyłki krajowe są sprawdzane automatycznie, międzynarodowe na stronie przewoźnika — gdy aplikacja jest otwarta.")
        default:
            return L("\(carrier.displayName): status będzie sprawdzany na stronie przewoźnika — gdy aplikacja jest otwarta. Sprawdzanie w tle wymaga własnego klucza API (Ustawienia → Śledzenie po numerze).")
        }
    }

    private var detailsSection: some View {
        Section {
            TextField(direction == .outgoing ? L("Nazwa, np. „Zwrot butów” (opcjonalnie)") : L("Nazwa, np. „Buty dla Ani” (opcjonalnie)"),
                      text: $name, axis: expanded ? .vertical : .horizontal)
                .accessibilityLabel(Text(L("Nazwa paczki")))
                .lineLimit(1...4)
                .dsFormRow()
            if !store.profiles.isEmpty {
                if expanded {
                    profilePicker.pickerStyle(.inline).dsFormRow()
                } else {
                    profilePicker.dsFormRow()
                }
            }
        } header: {
            DSSectionLabel(title: L("Szczegóły"))
        }
    }

    private var profilePicker: some View {
        Picker(L("Numer telefonu"), selection: $profileID) {
            Text(L("Bez przypisania")).tag("")
            ForEach(store.profiles) { profile in
                Text(profile.displayName).tag(profile.id)
            }
        }
        .tint(DS.text2)
    }

    private func add() {
        guard let carrier else { return }
        do {
            let trimmedName: String = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let id: String = try store.addManualParcel(
                carrier: carrier,
                number: cleanedNumber,
                profileID: profileID.isEmpty ? nil : profileID,
                name: trimmedName.isEmpty ? nil : trimmedName,
                direction: direction
            )
            // Nowa paczka ma być od razu widoczna — także gdy dodano ją z drugiej listy.
            if store.listPrefs.direction != direction {
                let chosen: ParcelDirection = direction
                store.updateListPrefs { prefs in
                    prefs.direction = chosen
                }
            }
            let appStore = store
            Task {
                _ = await appStore.refreshManualParcel(id)
            }
            AppEnvironment.shared.askForNotificationsIfNeeded()
            dismiss()
        } catch {
            numberFocused = false
            let failure = message(for: error)
            errorText = failure
            UIAccessibility.post(notification: .announcement, argument: failure)
        }
    }

    private func message(for error: Error) -> String {
        if let storeError = error as? StoreError {
            return storeError.description
        }
        return error.userMessage
    }
}

/// Nadanie paczce własnej nazwy.
struct RenameSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    let parcelID: String
    let currentName: String
    let suggestion: String

    @State private var text: String = ""
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(suggestion, text: $text, axis: typeSize >= .xxLarge ? .vertical : .horizontal)
                        .accessibilityLabel(Text(L("Nazwa paczki")))
                        .lineLimit(1...4)
                        .focused($focused)
                        .submitLabel(.done)
                        .onSubmit {
                            save()
                        }
                        .dsFormRow()
                } footer: {
                    Text(L("Własna nazwa zastępuje nazwę nadawcy na liście i w powiadomieniach. Zostaw puste, żeby wrócić do domyślnej."))
                        .dsFooterText()
                }
            }
            .scrollContentBackground(.hidden)
            .dsScreenBackground()
            .navigationTitle(L("Nazwa paczki"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Anuluj")) {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Zapisz")) {
                        save()
                    }
                }
            }
            .onAppear {
                text = currentName
                focused = true
            }
        }
        .presentationDetents(typeSize >= .xxLarge ? [.large] : [.height(240), .large])
    }

    private func save() {
        let trimmed: String = text.trimmingCharacters(in: .whitespacesAndNewlines)
        store.rename(parcelID, to: trimmed.isEmpty ? nil : trimmed)
        dismiss()
    }
}
