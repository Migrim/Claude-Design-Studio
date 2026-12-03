import SwiftUI

/// "Version 1.1.0 (12)" from the app bundle (set by build.sh from the VERSION file); "Development build" otherwise.
var appVersionLabel: String {
    let info = Bundle.main.infoDictionary
    guard let v = info?["CFBundleShortVersionString"] as? String else { return "Development build" }
    let b = info?["CFBundleVersion"] as? String
    return "Version \(v)" + (b.map { " (\($0))" } ?? "")
}

/// Launch splash: the ASCII logo resolves out of a blur line by line behind a soft diagonal wipe,
/// one colour glint crosses it, then everything blurs away into the app.
struct SplashView: View {
    var onReveal: () -> Void = {}    // UI starts to come into focus, after the layout has settled
    var onFinished: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var linesIn = false     // per-line blur reveal (staggered)
    @State private var wipe: CGFloat = 0   // 0 → 1 soft diagonal mask edge
    @State private var sweep: CGFloat = 0  // 0 → 1 moves the glint across
    @State private var footer = false
    @State private var dissolving = false  // phase 1: glass turns solid, logo dissolves
    @State private var leaving = false      // phase 2: the solid layer fades off the finished UI

    private static let lines = brandBanner.components(separatedBy: "\n")
    private static let font = Font.system(size: 9.5, design: .monospaced)

    private static let stops: [Gradient.Stop] = [
        .init(color: .clear, location: 0),
        .init(color: Color(red: 0.13, green: 0.83, blue: 0.93), location: 0.14),   // cyan
        .init(color: Color(red: 0.25, green: 0.52, blue: 1.0), location: 0.30),    // blue
        .init(color: Color(red: 0.55, green: 0.36, blue: 0.97), location: 0.45),   // violet
        .init(color: .white, location: 0.53),                                      // bright core
        .init(color: Color(red: 0.96, green: 0.36, blue: 0.62), location: 0.64),   // rose
        .init(color: Color(red: 0.99, green: 0.66, blue: 0.24), location: 0.82),   // amber
        .init(color: .clear, location: 1),
    ]

    /// The logo as stacked lines, so each line can resolve on its own beat.
    /// Lines only blur/fade/scale in place (no vertical slide), so the g's tail never tucks under the line above.
    /// Each line cut into fixed-width column chunks (monospaced, so they line up exactly). Chunks further
    /// right start a little later, which tilts the reveal front slightly diagonal.
    private static let chunkWidth = 15
    private static let chunks: [[String]] = lines.map { line in
        let chars = Array(line)
        return stride(from: 0, to: max(chars.count, 1), by: chunkWidth).map {
            String(chars[$0..<min($0 + chunkWidth, chars.count)])
        }
    }

    private func logo(animated: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(Self.chunks.enumerated()), id: \.offset) { i, parts in
                HStack(spacing: 0) {
                    ForEach(Array(parts.enumerated()), id: \.offset) { j, part in
                        Text(part)
                            .font(Self.font)
                            .fixedSize()
                            .blur(radius: !animated || linesIn ? 0 : 14)
                            .opacity(!animated || linesIn ? 1 : 0)
                            .scaleEffect(!animated || linesIn ? 1 : 1.06, anchor: .center)
                            .animation(.spring(response: 0.9, dampingFraction: 0.9)
                                .delay(0.06 * Double(i) + 0.035 * Double(j)), value: linesIn)
                    }
                }
            }
        }
        .fixedSize()
    }

    /// Soft-edged diagonal wipe: a feathered edge sweeps from the top-left to the bottom-right.
    /// Built as a horizontal wipe in a rotated frame; `span` is the logo's length along the sweep direction.
    private static let wipeAngle = Angle.degrees(28)

    private var wipeMask: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            let a = CGFloat(Self.wipeAngle.radians)
            let span = w * cos(a) + h * sin(a)   // logo extent along the sweep
            let edge = span * 0.4                // feather width
            // 0: everything (feather included) sits before the logo; 1: the solid part exactly covers it.
            let start = -span / 2 - (span + edge) * (1 - wipe)
            HStack(spacing: 0) {
                Rectangle().frame(width: span)
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: edge)
            }
            .frame(width: span + edge, height: span * 2)    // tall enough to cover the logo once rotated
            .frame(width: w, height: h)                     // centred on the logo
            .offset(x: start + (span + edge) / 2)
            .rotationEffect(Self.wipeAngle)                 // around the logo's centre
        }
    }

    var body: some View {
        ZStack {
            // Dropped (instantly) once the solid layer fully covers it: SwiftUI opacity can't fade a behind-window blur,
            // so leaving it in would show the desktop again while the solid layer fades off.
            if !leaving { SplashGlass().transition(.identity) }
            Color(nsColor: .windowBackgroundColor).opacity(dissolving ? 1 : 0)
            ZStack {
                logo(animated: true)
                    .foregroundStyle(Color.primary.opacity(0.88))
                    .overlay {
                        GeometryReader { g in
                            let band = g.size.width * 0.6
                            LinearGradient(stops: Self.stops, startPoint: .leading, endPoint: .trailing)
                                .frame(width: band)
                                .offset(x: -band + (g.size.width + band) * sweep)
                        }
                        .mask(logo(animated: false))
                    }
                    .mask(wipeMask)
            }
            .scaleEffect(dissolving ? 1.06 : 1)
            .blur(radius: dissolving ? 12 : 0)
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
            linesIn = true; wipe = 1; footer = true
            try? await Task.sleep(for: .milliseconds(1200))
            onReveal()
            withAnimation(.easeOut(duration: 0.3)) { dissolving = true; leaving = true }
            try? await Task.sleep(for: .milliseconds(320))
            onFinished(); return
        }
        try? await Task.sleep(for: .milliseconds(120))
        linesIn = true
        withAnimation(.easeOut(duration: 1.25)) { wipe = 1 }
        withAnimation(.easeOut(duration: 0.7).delay(0.8)) { footer = true }
        try? await Task.sleep(for: .milliseconds(1000))
        withAnimation(.easeInOut(duration: 1.3)) { sweep = 1 }
        try? await Task.sleep(for: .milliseconds(1400))
        withAnimation(.easeInOut(duration: 0.5)) { dissolving = true }
        try? await Task.sleep(for: .milliseconds(520))
        onReveal()   // the UI (already laid out, toolbar included) comes into focus under the solid layer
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
