import SwiftUI

/// "Version 1.1.0 (12)" from the app bundle (set by build.sh from the VERSION file); "Development build" otherwise.
var appVersionLabel: String {
    let info = Bundle.main.infoDictionary
    guard let v = info?["CFBundleShortVersionString"] as? String else { return "Development build" }
    let b = info?["CFBundleVersion"] as? String
    return "Version \(v)" + (b.map { " (\($0))" } ?? "")
}

/// Launch splash: the welcome's opening animation, which then blurs away into the app.
struct SplashView: View {
    var onReveal: () -> Void = {}    // UI starts to come into focus, after the layout has settled
    var onFinished: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var footer = false
    @State private var dissolving = false  // phase 1: the logo dissolves
    @State private var leaving = false      // phase 2: the backdrop fades off the finished UI

    var body: some View {
        ZStack {
            // Hides the toolbar while the splash is up. Dropped once the fade starts, which brings the toolbar back.
            if !leaving { SplashGlass().transition(.identity) }
            WelcomeBackdrop(step: 0)
            HelloPage()
                .scaleEffect(dissolving && !reduceMotion ? 1.06 : 1)
                .blur(radius: dissolving && !reduceMotion ? 12 : 0)
                .opacity(dissolving ? 0 : 1)

            Text(appVersionLabel)
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(.tertiary)
                .blur(radius: footer ? 0 : 6)
                .opacity(footer && !dissolving ? 1 : 0)
                .padding(.trailing, 18).padding(.bottom, 14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        }
        .ignoresSafeArea()
        .opacity(leaving ? 0 : 1)
        .task { await run() }
        .allowsHitTesting(!leaving)
    }

    private func run() async {
        if reduceMotion {
            footer = true
            try? await Task.sleep(for: .milliseconds(1200))
            onReveal()
            withAnimation(.easeOut(duration: 0.3)) { dissolving = true; leaving = true }
            try? await Task.sleep(for: .milliseconds(320))
            onFinished(); return
        }
        withAnimation(.easeOut(duration: 0.7).delay(0.9)) { footer = true }
        try? await Task.sleep(for: .milliseconds(2600))   // the logo has landed and the glint has crossed it
        withAnimation(.easeInOut(duration: 0.5)) { dissolving = true }
        try? await Task.sleep(for: .milliseconds(520))
        onReveal()   // the UI (already laid out, toolbar included) comes into focus under the backdrop
        withAnimation(.easeInOut(duration: 0.7)) { leaving = true }
        try? await Task.sleep(for: .milliseconds(730))
        onFinished()
    }
}


/// Translucent splash backdrop: blurs whatever is behind the window, and makes the window itself
/// non-opaque while the splash is up (restored when it goes away).
private struct SplashGlass: NSViewRepresentable {
    func makeNSView(context: Context) -> GlassView {
        let v = GlassView()
        v.material = .underWindowBackground
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ v: GlassView, context: Context) {}
    static func dismantleNSView(_ v: GlassView, coordinator: ()) { v.restoreWindow() }

    final class GlassView: NSVisualEffectView {
        private weak var tinted: NSWindow?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let w = window, tinted == nil {
                tinted = w
                // The toolbar stays in the layout (so nothing shifts later) but is invisible until the reveal.
                Self.titlebar(of: w)?.alphaValue = 0
                w.isOpaque = false
                w.backgroundColor = .clear
            } else if window == nil {
                restoreWindow()
            }
        }
        /// The main window is always opaque with the standard background outside the splash.
        func restoreWindow() {
            guard let w = tinted else { return }
            w.isOpaque = true
            w.backgroundColor = .windowBackgroundColor
            tinted = nil
            if let bar = Self.titlebar(of: w) {
                NSAnimationContext.runAnimationGroup { $0.duration = 0.6; bar.animator().alphaValue = 1 }
            }
        }
        private static func titlebar(of w: NSWindow) -> NSView? {
            w.standardWindowButton(.closeButton)?.superview?.superview
        }
    }
}
