import SwiftUI
import MapKit
import ParcelKit
import ParcelAppCore

/// Mapa trasy paczki: skąd → gdzie teraz → dokąd. Trasa jest przybliżona (odcinki między miejscowościami).
struct ParcelMapCard: View {
    @Environment(\.motionEnabled) private var motionEnabled
    @Environment(\.dynamicTypeSize) private var typeSize
    let route: ParcelRoute

    @State private var camera: MapCameraPosition = .automatic
    @State private var didAnimate: Bool = false

    /// Trasa w kolorze „w drodze” — tym samym, którym lista oznacza paczki w transporcie.
    private var tint: Color { DS.accentFill }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            let stacked = typeSize >= .xxLarge
            let layout = stacked
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
            layout {
                DSSectionLabel(title: L("Trasa"))
                if !stacked { Spacer(minLength: 8) }
                Text(stacked ? routeSummary : caption)
                    .font(DSFont.secondary)
                    .foregroundStyle(DS.text3)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(Text(routeSummary))
            }
            map
                .frame(height: 220)
                .clipShape(RoundedRectangle(cornerRadius: DS.radius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: DS.radius, style: .continuous)
                        .strokeBorder(DS.line, lineWidth: DS.hairline)
                }
        }
        .task(id: motionEnabled) {
            await flyIn()
        }
        .onChange(of: route) { _, _ in
            // Trasa bywa uzupełniana po chwili (miejscowości spoza Polski) — kadr ma objąć nowe punkty.
            guard didAnimate else { return }
            withAnimation(motionEnabled ? .easeInOut(duration: 0.8) : nil) {
                camera = .region(region(scale: 1))
            }
        }
    }

    private var map: some View {
        Map(position: $camera) {
            if route.travelled.count >= 2 {
                MapPolyline(coordinates: route.travelled.map { coordinate($0) })
                    .stroke(tint, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
            }
            if route.remaining.count >= 2 {
                MapPolyline(coordinates: route.remaining.map { coordinate($0) })
                    .stroke(tint.opacity(0.55), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round, dash: [2, 8]))
            }
            ForEach(route.stops) { stop in
                Annotation(stop.name, coordinate: coordinate(stop.location), anchor: .center) {
                    RouteStopMarker(role: stop.role, tint: tint)
                        .accessibilityLabel(Text(stopSummary(stop)))
                }
            }
        }
        .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
    }

    // Kolejność i znaczenie znaczników są dostępne bez przesuwania mapy.
    private var routeSummary: String {
        route.stops.map(stopSummary).joined(separator: "\n")
    }

    private func stopSummary(_ stop: RouteStop) -> String {
        let role: String
        switch stop.role {
        case .origin: role = L("Miejsce nadania")
        case .waypoint: role = L("W drodze")
        case .current: role = L("Położenie")
        case .destination: role = L("Miejsce przeznaczenia")
        }
        return role + " · " + stop.name
    }

    private var caption: String {
        let names: [String] = route.stops.map { $0.name }
        guard let first = names.first, let last = names.last, names.count >= 2 else {
            return names.first ?? ""
        }
        return "\(first) → \(last)"
    }

    private func coordinate(_ point: GeoPoint) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: point.latitude, longitude: point.longitude)
    }

    /// Obszar obejmujący wszystkie punkty trasy, z marginesem.
    private func region(scale: Double) -> MKCoordinateRegion {
        let points: [GeoPoint] = route.allPoints
        let latitudes: [Double] = points.map { $0.latitude }
        let longitudes: [Double] = points.map { $0.longitude }
        let minLat: Double = latitudes.min() ?? 52.0
        let maxLat: Double = latitudes.max() ?? 52.0
        let minLon: Double = longitudes.min() ?? 19.0
        let maxLon: Double = longitudes.max() ?? 19.0
        let center = CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2)
        // Trasa przez ocean nie może wyjść poza zakres, który mapa potrafi pokazać.
        let span = MKCoordinateSpan(latitudeDelta: min(140, max(0.04, (maxLat - minLat) * 1.6) * scale),
                                    longitudeDelta: min(340, max(0.04, (maxLon - minLon) * 1.6) * scale))
        return MKCoordinateRegion(center: center, span: span)
    }

    /// Przelot kamery: od szerokiego ujęcia do trasy.
    private func flyIn() async {
        guard motionEnabled else {
            didAnimate = true
            camera = .region(region(scale: 1))
            return
        }
        guard !didAnimate else { return }
        camera = .region(region(scale: 3))
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }
        didAnimate = true
        withAnimation(.easeInOut(duration: 1.4)) {
            camera = .region(region(scale: 1))
        }
    }
}

/// Znacznik punktu trasy; bieżąca pozycja pulsuje.
struct RouteStopMarker: View {
    @Environment(\.motionEnabled) private var motionEnabled
    let role: RouteStop.Role
    let tint: Color
    @State private var isPulsing: Bool = false

    var body: some View {
        ZStack {
            if role == .current && motionEnabled {
                Circle()
                    .fill(tint.opacity(0.30))
                    .frame(width: 44, height: 44)
                    .scaleEffect(isPulsing ? 1.0 : 0.45)
                    .opacity(isPulsing ? 0.0 : 0.9)
            }
            Image(systemName: symbol)
                .font(.system(size: size * 0.5, weight: .bold))
                .foregroundStyle(Color.white)
                .frame(width: size, height: size)
                .background {
                    Circle().fill(role == .waypoint ? tint.opacity(0.7) : tint)
                }
                .overlay {
                    Circle().strokeBorder(Color.white, lineWidth: 2)
                }
                .shadow(color: Color.black.opacity(0.25), radius: 3, y: 1)
        }
        .onAppear {
            guard motionEnabled, role == .current else { return }
            withAnimation(.easeOut(duration: 1.6).repeatForever(autoreverses: false)) {
                isPulsing = true
            }
        }
    }

    private var size: CGFloat {
        switch role {
        case .waypoint: return 14
        case .origin: return 24
        case .current: return 28
        case .destination: return 26
        }
    }

    private var symbol: String {
        switch role {
        case .origin: return "shippingbox.fill"
        case .waypoint: return "circle.fill"
        case .current: return "truck.box.fill"
        case .destination: return "house.fill"
        }
    }
}
