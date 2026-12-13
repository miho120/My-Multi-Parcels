import Foundation
import WidgetKit
import ParcelAppCore

/// Zostawia widżetowi dane we wspólnym katalogu i prosi system o przerysowanie widżetów.
///
/// Zapis idzie poza głównym wątkiem, a widżety są odświeżane tylko wtedy, gdy plik faktycznie się zmienił —
/// system ogranicza liczbę odświeżeń, zwłaszcza gdy aplikacja działa w tle.
final class AppGroupWidgetPublisher: WidgetPublisher, @unchecked Sendable {
    private let queue = DispatchQueue(label: "widget-publisher", qos: .utility)

    func publish(_ data: WidgetData) {
        queue.async {
            if WidgetStorage.save(data) {
                WidgetCenter.shared.reloadAllTimelines()
            }
        }
    }
}
