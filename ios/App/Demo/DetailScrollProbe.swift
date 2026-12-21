#if DEBUG && targetEnvironment(simulator)
import SwiftUI

/// XCTest dostaje sterowanie dopiero po puszczeniu palca, gdy sprężyna mogła już cofnąć przesunięcie.
struct DetailScrollProbe: ViewModifier {
    @State private var sideways = false
    @State private var pulled = false
    @State private var scrolled = false

    func body(content: Content) -> some View {
        if ProcessInfo.processInfo.arguments.contains("-auditDetailScroll") {
            content
                .onScrollGeometryChange(for: CGPoint.self) { geometry in
                    CGPoint(x: geometry.contentOffset.x + geometry.contentInsets.leading,
                            y: geometry.contentOffset.y + geometry.contentInsets.top)
                } action: { _, offset in
                    if abs(offset.x) > 1 { sideways = true }
                    if offset.y < -20 { pulled = true }
                    if offset.y > 20 { scrolled = true }
                }
                .accessibilityIdentifier("detailScroll-\(sideways)-\(pulled)-\(scrolled)")
        } else {
            content
        }
    }
}
#endif
