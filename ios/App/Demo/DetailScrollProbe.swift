#if DEBUG && targetEnvironment(simulator)
import SwiftUI

/// XCTest dostaje sterowanie dopiero po puszczeniu palca, gdy sprężyna mogła już cofnąć przesunięcie.
struct DetailScrollProbe: ViewModifier {
    private struct Motion: Equatable {
        let sideways: Bool
        let pulled: Bool
        let scrolled: Bool
    }

    @State private var sideways = false
    @State private var pulled = false
    @State private var scrolled = false

    func body(content: Content) -> some View {
        if ProcessInfo.processInfo.arguments.contains("-auditDetailScroll") {
            content
                .onScrollGeometryChange(for: Motion.self) { geometry in
                    let x = geometry.contentOffset.x + geometry.contentInsets.leading
                    let y = geometry.contentOffset.y + geometry.contentInsets.top
                    let overflow = geometry.contentSize.width - geometry.containerSize.width
                    return Motion(sideways: abs(x) > 1 || overflow > 1, pulled: y < -20, scrolled: y > 20)
                } action: { _, motion in
                    if motion.sideways { sideways = true }
                    if motion.pulled { pulled = true }
                    if motion.scrolled { scrolled = true }
                }
                .accessibilityIdentifier("detailScroll-\(sideways)-\(pulled)-\(scrolled)")
        } else {
            content
        }
    }
}
#endif
