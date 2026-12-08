import SwiftUI
import ParcelKit
import ParcelAppCore

/// Ręczne dodanie paczki po numerze przesyłki. Przewoźnik jest zgadywany z kształtu numeru.
struct AddParcelSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss
    @Environment(\.motionEnabled) private var motionEnabled

    @State private var number: String = ""
    @State private var name: String = ""
    @State private var pickedCarrier: Carrier?
    @State private var profileID: String = ""
    @State private var errorText: String?
    @FocusState private var numberFocused: Bool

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
                numberSection
                carrierSection
                detailsSection
                if let errorText {
                    Section {
                        Label(errorText, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(Color.red)
                    }
                }
            }
            .navigationTitle("Dodaj paczkę")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Anuluj") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Dodaj") {
                        add()
                    }
                    .disabled(!canAdd)
                }
            }
            .onAppear {
                if router.demoPresentation == "add-filled" {
                    // Tryb demo: wypełniony formularz bez klawiatury, żeby zrzut pokazał cały arkusz.
                    number = "1Z999AA10123456784"
                    name = "Słuchawki z USA"
                } else {
                    numberFocused = true
                }
            }
        }
        .presentationDetents([.large])
    }

    private var numberSection: some View {
        Section {
            HStack(spacing: 10) {
                TextField("Numer przesyłki", text: $number)
                    .font(.body.monospaced())
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .focused($numberFocused)
                    .submitLabel(.done)
                PasteButton(payloadType: String.self) { values in
                    let pasted: String = values.first ?? ""
                    DispatchQueue.main.async {
                        number = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                }
                .labelStyle(.iconOnly)
                .buttonBorderShape(.capsule)
            }
        } header: {
            Text("Numer")
        } footer: {
            Text("Paczki z kont przewoźników pojawiają się same. Tu dodasz przesyłkę, której nie ma na żadnym z Twoich kont.")
        }
    }

    private var carrierSection: some View {
        Section {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 10)], spacing: 10) {
                ForEach(Carrier.manualCarriers, id: \.self) { item in
                    carrierButton(item)
                }
            }
            .padding(.vertical, 4)
        } header: {
            Text("Przewoźnik")
        } footer: {
            Text(carrierHint)
        }
    }

    private func carrierButton(_ item: Carrier) -> some View {
        let selected: Bool = carrier == item
        let suggested: Bool = candidates.contains(item)
        return Button {
            withMotion(motionEnabled) {
                pickedCarrier = item
            }
        } label: {
            carrierTile(item)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(selected ? Color.accentColor.opacity(0.18) : Theme.subtleFill)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 2)
                }
                .overlay(alignment: .topTrailing) {
                    if suggested && !selected {
                        Circle()
                            .fill(Color.accentColor)
                            .frame(width: 8, height: 8)
                            .padding(6)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(item.displayName))
        .accessibilityAddTraits(selected ? AccessibilityTraits.isSelected : AccessibilityTraits())
    }

    /// Logotyp przewoźnika; „inny przewoźnik” nie ma logotypu, więc dostaje podpis.
    @ViewBuilder
    private func carrierTile(_ item: Carrier) -> some View {
        if item == .other {
            Label("Inny", systemImage: "shippingbox")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(height: 30)
        } else {
            CarrierBadge(carrier: item, height: 30)
        }
    }

    private var carrierHint: String {
        guard let carrier else {
            return "Wpisz numer — spróbuję rozpoznać przewoźnika."
        }
        let manual = ManualParcel(carrier: carrier, number: cleanedNumber.isEmpty ? "0" : cleanedNumber, profileID: nil, addedAt: Date())
        if store.canAutoTrack(manual) {
            return "\(carrier.displayName): status będzie sprawdzany automatycznie."
        }
        switch carrier {
        case .dhl, .ups:
            return "\(carrier.displayName): automatyczne śledzenie po numerze wymaga własnego klucza API (Ustawienia → Śledzenie po numerze). Bez niego dostaniesz link do strony przewoźnika."
        default:
            return "\(carrier.displayName): brak publicznego śledzenia po numerze — paczka będzie na liście z linkiem do strony przewoźnika."
        }
    }

    private var detailsSection: some View {
        Section("Szczegóły") {
            TextField("Nazwa, np. „Buty dla Ani” (opcjonalnie)", text: $name)
            if !store.profiles.isEmpty {
                Picker("Numer telefonu", selection: $profileID) {
                    Text("Bez przypisania").tag("")
                    ForEach(store.profiles) { profile in
                        Text(profile.displayName).tag(profile.id)
                    }
                }
            }
        }
    }

    private func add() {
        guard let carrier else { return }
        do {
            let trimmedName: String = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let id: String = try store.addManualParcel(
                carrier: carrier,
                number: cleanedNumber,
                profileID: profileID.isEmpty ? nil : profileID,
                name: trimmedName.isEmpty ? nil : trimmedName
            )
            let appStore = store
            Task {
                _ = await appStore.refreshManualParcel(id)
            }
            AppEnvironment.shared.askForNotificationsIfNeeded()
            dismiss()
        } catch {
            errorText = message(for: error)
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

    let parcelID: String
    let currentName: String
    let suggestion: String

    @State private var text: String = ""
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(suggestion, text: $text)
                        .focused($focused)
                        .submitLabel(.done)
                        .onSubmit {
                            save()
                        }
                } footer: {
                    Text("Własna nazwa zastępuje nazwę nadawcy na liście i w powiadomieniach. Zostaw puste, żeby wrócić do domyślnej.")
                }
            }
            .navigationTitle("Nazwa paczki")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Anuluj") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Zapisz") {
                        save()
                    }
                }
            }
            .onAppear {
                text = currentName
                focused = true
            }
        }
        .presentationDetents([.height(240)])
    }

    private func save() {
        let trimmed: String = text.trimmingCharacters(in: .whitespacesAndNewlines)
        store.rename(parcelID, to: trimmed.isEmpty ? nil : trimmed)
        dismiss()
    }
}
