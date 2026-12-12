import SwiftUI
import UserNotifications
import ParcelKit
import ParcelAppCore

// Strony ustawień dotyczące tego urządzenia: język, blokada i CarPlay. Nie są synchronizowane przez iCloud.

// MARK: - Język i kraj

/// Wspólny wybór kraju w samouczku i ustawieniach.
struct CountryPicker: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        Picker(L("Kraj"), selection: store.deviceBinding(\.country)) {
            ForEach(AppCountry.allCases, id: \.self) { country in
                Text(country.label).tag(country)
            }
        }
    }
}

struct LanguageSettingsPage: View {
    @Environment(AppSession.self) private var session
    @Environment(\.openURL) private var openURL

    var body: some View {
        Form {
            Section {
                CountryPicker()
                    .pickerStyle(.menu)
                    .tint(DS.text2)
            }
            .dsFormRow()

            Section {
                languageRow(nil)
            } footer: {
                Text(L("Aplikacja wybiera język telefonu, a gdy go nie zna — angielski."))
                    .dsFooterText()
            }
            .dsFormRow()

            Section {
                ForEach(LanguageChoice.ordered, id: \.self) { language in
                    languageRow(language)
                }
            } header: {
                DSSectionLabel(title: L("Języki"))
            } footer: {
                Text(L("Zmiana działa od razu — także w powiadomieniach i widżecie. Statusy opisane przez przewoźnika słowami spoza słownika aplikacji zostają w oryginale."))
                    .dsFooterText()
            }
            .dsFormRow()

            Section {
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        openURL(url)
                    }
                } label: {
                    Label(L("Język okien systemowych — otwórz Ustawienia"), systemImage: "gear")
                }
            } footer: {
                Text(L("Okna systemu (zgody, arkusz udostępniania) mają język ustawiony dla aplikacji w ustawieniach iPhone’a."))
                    .dsFooterText()
            }
            .dsFormRow()
        }
        .dsForm()
        .navigationTitle(SettingsPage.language.title)
        .navigationBarTitleDisplayMode(.inline)
        .selectionHaptics(trigger: session.language)
    }

    private func languageRow(_ language: AppLanguage?) -> some View {
        let isSelected: Bool = session.languageChoice == language
        return Button {
            session.setLanguage(language)
        } label: {
            HStack {
                if let language {
                    Text(language.nativeName)
                        .foregroundStyle(DS.text)
                } else {
                    Text(L("Systemowy"))
                        .foregroundStyle(DS.text)
                }
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(DSFont.bodyStrong)
                        .foregroundStyle(DS.accent)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? AccessibilityTraits.isSelected : AccessibilityTraits())
    }
}

// MARK: - Blokada aplikacji

struct SecuritySettingsPage: View {
    @Environment(AppStore.self) private var store
    @Environment(AppSession.self) private var session

    @State private var isChanging: Bool = false

    var body: some View {
        Form {
            Section {
                Toggle(session.biometry.toggleTitle, isOn: lockBinding)
                    .disabled(isChanging || (!session.biometry.isAvailable && !store.device.appLockEnabled))
                if store.device.appLockEnabled {
                    Picker(L("Blokuj ponownie"), selection: store.deviceBinding(\.lockDelay)) {
                        ForEach(AppLockDelay.allCases) { delay in
                            Text(delay.label).tag(delay)
                        }
                    }
                    .tint(DS.text2)
                }
            } footer: {
                Text(footer)
                    .dsFooterText()
            }
            .dsFormRow()

            Section {
                Toggle(L("Kod odbioru w treści powiadomienia"), isOn: store.binding(\.showPickupCodeInNotification))
                Toggle(L("Kody odbioru w CarPlay"), isOn: store.deviceBinding(\.carPlayShowsCodes))
            } header: {
                DSSectionLabel(title: L("Kody odbioru poza aplikacją"))
            } footer: {
                Text(L("Blokada chroni to, co widać po otwarciu aplikacji. Powiadomienia i ekran samochodu są poza nią — tu wybierasz, czy mogą pokazywać kody odbioru. Widżet nigdy ich nie pokazuje."))
                    .dsFooterText()
            }
            .dsFormRow()
        }
        .dsForm()
        .navigationTitle(SettingsPage.security.title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            session.refreshBiometry()
        }
    }

    private var footer: String {
        if !session.biometry.isAvailable {
            return L("To urządzenie nie ma ustawionego kodu ani Face ID / Touch ID. Ustaw je w ustawieniach systemu, żeby włączyć blokadę.")
        }
        return L("Aplikację otwiera dopiero \(session.biometry.name). W przełączniku aplikacji zamiast paczek widać pusty ekran. Gdy biometria zawiedzie, system zapyta o kod urządzenia.")
    }

    /// Przełącznik zmienia ustawienie dopiero po potwierdzeniu tożsamości.
    private var lockBinding: Binding<Bool> {
        Binding(
            get: { store.device.appLockEnabled },
            set: { enabled in
                isChanging = true
                Task {
                    _ = await session.setLockEnabled(enabled)
                    isChanging = false
                }
            }
        )
    }
}

// MARK: - CarPlay

struct CarPlaySettingsPage: View {
    @Environment(AppStore.self) private var store
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    /// Przełącznik CarPlay w systemowych ustawieniach powiadomień aplikacji.
    @State private var carNotifications: UNNotificationSetting = .notSupported

    var body: some View {
        Form {
            Section {
                step("1", L("Podłącz iPhone’a do samochodu z CarPlay."))
                step("2", L("Na ekranie widżetów CarPlay dodaj widżet „Paczki” — pokazuje paczki do odbioru i w drodze."))
                step("3", L("Aplikacja Multi Parcels na ekranie CarPlay pokazuje Twoje paczki, prowadzi do punktu odbioru i otwiera skrytkę."))
            } header: {
                DSSectionLabel(title: L("Jak to działa"))
            } footer: {
                Text(L("W samochodzie aplikacja pokazuje aktywne paczki: najpierw gotowe do odbioru, potem w doręczeniu i w drodze. „Prowadź do punktu” otwiera na ekranie samochodu aplikację do nawigacji wybraną w ustawieniach, jeśli działa ona w CarPlay, a w pozostałych przypadkach Mapy Apple."))
                    .dsFooterText()
            }
            .dsFormRow()

            Section {
                LabeledContent(L("Powiadomienia w CarPlay"), value: carNotificationsText)
                Button {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                        openURL(url)
                    }
                } label: {
                    Label(L("Otwórz ustawienia powiadomień"), systemImage: "bell.badge")
                }
            } header: {
                DSSectionLabel(title: L("Powiadomienia"))
            } footer: {
                Text(L("W samochodzie pokazują się tylko powiadomienia o odbiorze: paczka czeka w punkcie, punkt odbioru jest w pobliżu albo kończy się termin. Powiadomienie z kodem odbioru pokaże się tam tylko przy włączonych kodach w CarPlay. Przełącznik CarPlay znajdziesz w Ustawieniach iPhone’a, w powiadomieniach Multi Parcels."))
                    .dsFooterText()
            }
            .dsFormRow()

            Section {
                Toggle(L("Kody odbioru w CarPlay"), isOn: store.deviceBinding(\.carPlayShowsCodes))
            } footer: {
                Text(L("Domyślnie wyłączone: ekran samochodu widzą pasażerowie. Zdalne otwarcie skrytki działa tak jak w telefonie — tylko przy automacie (do \(Phrases.distance(RemoteOpenPolicy.maxDistance))), po potwierdzeniu i przy odblokowanej aplikacji."))
                    .dsFooterText()
            }
            .dsFormRow()
        }
        .dsForm()
        .navigationTitle(SettingsPage.carPlay.title)
        .navigationBarTitleDisplayMode(.inline)
        // Po powrocie z Ustawień systemu stan przełącznika mógł się zmienić.
        .task(id: scenePhase) {
            carNotifications = await AppEnvironment.shared.poster.carPlaySetting()
        }
    }

    private var carNotificationsText: String {
        switch carNotifications {
        case .enabled: return L("Włączone")
        case .disabled: return L("Wyłączone")
        default: return L("Niedostępne")
        }
    }

    private func step(_ number: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(number)
                .font(DSFont.metaMono)
                .foregroundStyle(DS.text3)
                .frame(minWidth: 18)
            Text(text)
                .font(DSFont.body)
                .foregroundStyle(DS.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
