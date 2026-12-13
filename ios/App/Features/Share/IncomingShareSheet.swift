import SwiftUI
import ParcelKit
import ParcelAppCore

/// Paczka przysłana przez inną osobę: podgląd i decyzja, czy dodać ją do listy.
/// Nic nie dzieje się samo — otwarcie pliku albo odnośnika tylko pokazuje ten arkusz.
struct IncomingShareSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss

    @Environment(\.dynamicTypeSize) private var typeSize
    let share: IncomingShare

    /// Paczkę z własnego konta przewoźnika znamy lepiej niż z cudzego opisu — wtedy tylko ją pokazujemy.
    private var isOwn: Bool {
        guard let tracked = store.tracked(share.parcel.id) else { return false }
        return !tracked.accountIDs.isEmpty
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    SharedParcelSummary(parcel: share.parcel)
                    note
                    VStack(spacing: 10) {
                        Button {
                            session.accept(share)
                        } label: {
                            Label(isOwn ? L("Pokaż paczkę") : L("Dodaj do moich paczek"),
                                  systemImage: isOwn ? "shippingbox" : "plus")
                        }
                        .buttonStyle(DSButtonStyle(kind: .primary, height: 50))
                        Button(L("Nie dodawaj")) {
                            dismiss()
                        }
                        .buttonStyle(DSButtonStyle(kind: .secondary, height: 46))
                    }
                }
                .padding(.horizontal, DS.margin)
                .padding(.top, 10)
                .padding(.bottom, 28)
            }
            .dsScreenBackground()
            .navigationTitle(L("Udostępniona paczka"))
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
        .accessibilityAction(.escape) { dismiss() }
    }

    private var note: some View {
        Text(noteText)
            .font(DSFont.secondary)
            .foregroundStyle(DS.text3)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
    }

    private var noteText: String {
        if isOwn {
            return L("Tę paczkę masz już na liście ze swojego konta przewoźnika.")
        }
        if share.parcel.phone != nil {
            return L("Numer nadawcy będzie etykietą tej paczki na Twojej liście. Nie trafi do zakładki Konta. Status będzie odświeżany, jeśli przewoźnik pozwala śledzić po numerze przesyłki.")
        }
        return L("Paczka trafi na Twoją listę jako udostępniona. Status będzie odświeżany, jeśli przewoźnik pozwala śledzić po numerze przesyłki.")
    }
}
