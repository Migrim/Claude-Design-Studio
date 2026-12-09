import SwiftUI

/// A spinner on a plain background while a design loads; it fades away over the finished page.
struct PreviewLoading: View {
    /// Wait a moment before showing the spinner, so a page that loads at once doesn't flash it.
    var delay: Double = 0.12
    @State private var shown = false

    var body: some View {
        ProgressView()
            .controlSize(.regular)
            .opacity(shown ? 1 : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .textBackgroundColor))
            .onAppear { withAnimation(.easeOut(duration: 0.25).delay(delay)) { shown = true } }
            .accessibilityElement()
            .accessibilityLabel("Loading design")
    }
}
