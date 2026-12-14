import SwiftUI
import StoreKit
import ParcelKit
import ParcelAppCore

/// Prośba po zakończeniu zadania. Apple nie zwraca informacji, czy okno się pojawiło.
struct ReviewAfterDelivery: ViewModifier {
    @Environment(ParcelAppCore.AppStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(AppSession.self) private var session
    @Environment(\.scenePhase) private var phase
    @Environment(\.requestReview) private var requestReview
    @AppStorage("appReviewRequested") private var requested = false
    @State private var returnedFrom: String?
    let isBusy: Bool

    private var usingParcels: Bool {
        phase == .active && !store.isDemo && !requested && router.tab == .parcels &&
            !store.parcels.isEmpty && !session.showsOnboarding && !session.lock.isCovered
    }

    private var canPresent: Bool {
        usingParcels && router.parcelPath.isEmpty && !router.showsAddParcel && !isBusy &&
            session.incomingShare == nil && session.notice == nil &&
            !session.updates.canPresent && session.updates.presentingScene == nil
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: usingParcels, initial: true) { _, active in
                if active { store.updateDevice { $0.recordParcelDay(Date()) } }
            }
            .onChange(of: router.parcelPath) { previous, current in
                returnedFrom = current.isEmpty && canPresent ? previous.last?.id : nil
            }
            .onChange(of: canPresent) { _, ready in
                if !ready { returnedFrom = nil }
            }
            .task(id: returnedFrom) {
                guard let id = returnedFrom else { return }
                // Daj animacji nawigacji dobiec końca. Nowe zadanie użytkownika anuluje prośbę.
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled, canPresent, !BuildInfo.isTestFlight,
                      store.device.canAskForReview(delivered: store.tracked(id)?.parcel.status == .delivered,
                                                  alreadyRequested: requested) else { return }
                requested = true
                requestReview()
            }
    }
}
