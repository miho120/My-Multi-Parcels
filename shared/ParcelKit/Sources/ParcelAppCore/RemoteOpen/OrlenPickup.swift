import ParcelKit

extension TrackedParcel {
    /// ORLEN otwiera skrytkę we własnej aplikacji. Ten skrót nie rozpoczyna sesji
    /// otwierania i nie potwierdza odbioru po powrocie do Multi Parcels.
    public var canUseOrlenApp: Bool {
        parcel.carrier == .orlen && parcel.deliveryMethod == .locker
            && isWaitingForPickup && parcel.canOpenRemotely != false
    }
}
