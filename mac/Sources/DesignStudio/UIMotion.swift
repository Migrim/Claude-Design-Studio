import SwiftUI
import AppKit

/// Animation that respects System Settings → Accessibility → Display → Reduce motion.
/// Use `withMotion` / `.motion(_:value:)` in place of `withAnimation` / `.animation(_:value:)`.
enum UIMotion {
    static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
}

@discardableResult
func withMotion<R>(_ animation: Animation?, _ body: () throws -> R) rethrows -> R {
    try withAnimation(UIMotion.reduced ? nil : animation, body)
}

extension View {
    func motion<V: Equatable>(_ animation: Animation?, value: V) -> some View {
        self.animation(UIMotion.reduced ? nil : animation, value: value)
    }
}
