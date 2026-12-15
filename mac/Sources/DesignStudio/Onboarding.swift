import SwiftUI
import AppKit

/// The first-run welcome: five short pages over the app (hello, connect Claude, appearance, what to make, first prompt).
/// Shown once to someone with no designs yet; Help → Welcome to Design Studio brings it back.
enum Onboarding {
    static let doneKey = "onboardingDone"

    /// Whether this launch should open with the welcome. People who already have designs never see it unasked.
    static func isDue(hasDesigns: Bool) -> Bool {
        let d = UserDefaults.standard
        guard !d.bool(forKey: doneKey) else { return false }
        if hasDesigns { d.set(true, forKey: doneKey); return false }
        return true
    }

    enum Step: Int, CaseIterable { case hello, claude, look, make, start }

    static func summary(_ t: DesignType) -> String {
        switch t {
        case .prototype: "Apps and websites"
        case .presentation: "Slide decks"
        case .wireframe: "Quick layouts"
        case .document: "Reports and one-pagers"
        case .flyer: "Print and social"
        case .motion: "Animations, GIFs, video"
        }
    }

    static func starters(_ t: DesignType) -> [String] {
        switch t {
        case .prototype: ["A habit tracker app with a calm, focused home screen", "A landing page for a neighbourhood coffee roaster", "A dashboard for a small online shop"]
        case .presentation: ["A 6-slide pitch for a bike repair subscription", "A project kickoff deck with timeline and roles", "A year-in-review deck for a design team"]
        case .wireframe: ["A booking flow for a hair salon", "A settings area for a team chat app", "Onboarding screens for a language app"]
        case .document: ["A one-page product sheet for wireless headphones", "A project proposal with scope and pricing", "A clean two-page CV"]
        case .flyer: ["An A5 flyer for a Saturday flea market", "A poster for a small jazz night", "A square post announcing a summer sale"]
        case .motion: ["A 6-second animated logo reveal", "A transparent “New!” sticker as a looping GIF", "A kinetic type intro for a podcast"]
        }
    }
}

// MARK: - Container

struct OnboardingView: View {
    /// Called with the prompt picked on the last page (nil = none) once the user is through.
    var onFinish: (String?) -> Void

    init(onFinish: @escaping (String?) -> Void, step: Onboarding.Step = .hello) {
        self.onFinish = onFinish
        _step = State(initialValue: step)
    }

    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var step: Onboarding.Step
    @State private var forward = true
    @State private var prompt: String?
    @Namespace private var dots

    var body: some View {
        ZStack {
            WelcomeBackdrop(step: step.rawValue)
            VStack(spacing: 0) {
                ZStack {
                    page
                        .id(step)
                        .transition(reduceMotion ? .opacity : .asymmetric(
                            insertion: .modifier(active: PageShift(x: forward ? 70 : -70, blur: 10, opacity: 0, scale: 0.98), identity: PageShift()),
                            removal: .modifier(active: PageShift(x: forward ? -70 : 70, blur: 10, opacity: 0, scale: 0.98), identity: PageShift())))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                footer
            }
            .padding(.horizontal, 32).padding(.top, 36).padding(.bottom, 26)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .background(WelcomeChrome())
        .accessibilityAddTraits(.isModal)
    }

    @ViewBuilder private var page: some View {
        switch step {
        case .hello: HelloPage()
        case .claude: ClaudePage()
        case .look: LookPage()
        case .make: MakePage()
        case .start: StartPage(prompt: $prompt)
        }
    }

    private var footer: some View {
        ZStack {
            HStack(spacing: 7) {
                ForEach(Onboarding.Step.allCases, id: \.self) { s in
                    ZStack {
                        Capsule().fill(Color.primary.opacity(0.16)).frame(width: s == step ? 22 : 7, height: 7)
                        if s == step { Capsule().fill(Color.appAccent).frame(width: 22, height: 7).matchedGeometryEffect(id: "dot", in: dots) }
                    }
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Step \(step.rawValue + 1) of \(Onboarding.Step.allCases.count)")
            HStack {
                if step != .hello {
                    Button("Back") { go(-1) }.buttonStyle(WelcomeButton(primary: false))
                        .keyboardShortcut(.cancelAction)
                        .transition(.opacity.combined(with: .offset(x: 8)))
                } else {
                    Button("Skip") { onFinish(nil) }.buttonStyle(WelcomeButton(primary: false))
                        .transition(.opacity)
                }
                Spacer()
                Button { if step == .start { onFinish(prompt) } else { go(1) } } label: {
                    HStack(spacing: 7) {
                        Text(step == .hello ? "Get Started" : step == .start ? "Start Designing" : "Continue")
                            .contentTransition(.opacity)
                        Image(systemName: "arrow.right").font(.system(size: 11, weight: .bold))
                    }
                }
                .buttonStyle(WelcomeButton(primary: true))
                .keyboardShortcut(.defaultAction)
            }
        }
        .frame(maxWidth: 760)
    }

    private func go(_ d: Int) {
        guard let next = Onboarding.Step(rawValue: step.rawValue + d) else { return }
        // The direction has to be in place before the page changes, so the leaving page slides the right way too.
        forward = d > 0
        DispatchQueue.main.async {
            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.62, dampingFraction: 0.88)) { step = next }
        }
    }
}

// MARK: - Pieces

private struct PageShift: ViewModifier {
    var x: CGFloat = 0, blur: CGFloat = 0, opacity: Double = 1, scale: CGFloat = 1
    func body(content: Content) -> some View {
        content.scaleEffect(scale).blur(radius: blur).opacity(opacity).offset(x: x)
    }
}

/// Each element of a page drifts up into place a beat after the one before.
private struct Rise: ViewModifier {
    var index: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false
    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 16)
            .blur(radius: shown || reduceMotion ? 0 : 6)
            .onAppear { withAnimation(.spring(response: 0.7, dampingFraction: 0.86).delay(0.1 + Double(index) * 0.07)) { shown = true } }
    }
}

private extension View {
    func rise(_ index: Int) -> some View { modifier(Rise(index: index)) }
}

/// The dot grid with two soft pools of the accent colour that wander slowly and move along with the pages.
struct WelcomeBackdrop: View {
    var step: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            DotGrid().opacity(0.6)
            TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { ctx in
                let t = ctx.date.timeIntervalSinceReferenceDate
                GeometryReader { g in
                    ZStack {
                        pool(0.22).position(x: g.size.width * (0.2 + 0.05 * sin(t * 0.23)), y: g.size.height * (0.12 + 0.06 * cos(t * 0.19)))
                        pool(0.14).position(x: g.size.width * (0.82 + 0.05 * cos(t * 0.17)), y: g.size.height * (0.9 + 0.05 * sin(t * 0.21)))
                    }
                }
            }
            .offset(x: CGFloat(step) * -26)
            .animation(.spring(response: 1.1, dampingFraction: 0.9), value: step)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func pool(_ strength: Double) -> some View {
        Circle()
            .fill(RadialGradient(colors: [Color.appAccent.opacity(strength), Color.appAccent.opacity(0)], center: .center, startRadius: 0, endRadius: 360))
            .frame(width: 720, height: 720)
    }
}

private struct WelcomeButton: ButtonStyle {
    var primary: Bool
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, primary: primary) }

    private struct Face: View {
        let configuration: Configuration
        var primary: Bool
        @State private var hover = false
        var body: some View {
            configuration.label
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(primary ? Color.onAccent : Color.secondary)
                .padding(.horizontal, primary ? 20 : 14).frame(height: 34)
                .background(Capsule().fill(primary ? Color.appAccent : Color.primary.opacity(hover ? 0.08 : 0)))
                .brightness(primary && hover ? 0.06 : 0)
                .shadow(color: primary ? Color.appAccent.opacity(hover ? 0.45 : 0.25) : .clear, radius: hover ? 12 : 8, y: 4)
                .scaleEffect(configuration.isPressed ? 0.96 : hover && primary ? 1.025 : 1)
                .contentShape(Capsule())
                .onHover { hover = $0 }
                .animation(.spring(response: 0.3, dampingFraction: 0.75), value: hover)
                .animation(.spring(response: 0.22, dampingFraction: 0.7), value: configuration.isPressed)
        }
    }
}

/// A selectable tile: lifts under the pointer, takes an accent outline when chosen.
private struct Tile<Content: View>: View {
    var selected: Bool
    var action: () -> Void
    @ViewBuilder var content: Content
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            content
                .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Color(nsColor: .controlBackgroundColor).opacity(0.85)))
                .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(selected ? Color.appAccent : Color.primary.opacity(hover ? 0.18 : 0.08), lineWidth: selected ? 1.5 : 1))
                .shadow(color: .black.opacity(hover ? 0.16 : 0.05), radius: hover ? 14 : 5, y: hover ? 8 : 2)
                .offset(y: hover ? -3 : 0)
                .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .animation(.spring(response: 0.34, dampingFraction: 0.75), value: hover)
        .animation(.easeOut(duration: 0.2), value: selected)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct Heading: View {
    var title: String
    var subtitle: String? = nil
    var body: some View {
        VStack(spacing: 8) {
            Text(title).font(.system(size: 28, weight: .bold)).tracking(-0.4).rise(0)
            if let subtitle { Text(subtitle).font(.system(size: 14)).foregroundStyle(.secondary).rise(1) }
        }
        .multilineTextAlignment(.center)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Pages

/// The logo sliding into focus line by line with one accent glint: the first page of the welcome, and the splash screen.
struct HelloPage: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false
    @State private var glint: CGFloat = 0

    private var logo: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(BrandLogo.rows.indices, id: \.self) { i in
                BrandLogo(cell: 5.4, row: i)
                    .opacity(shown ? 1 : 0)
                    .blur(radius: shown || reduceMotion ? 0 : 12)
                    .offset(x: shown || reduceMotion ? 0 : -18)
                    .animation(.spring(response: 0.8, dampingFraction: 0.85).delay(0.15 + Double(i) * 0.06), value: shown)
            }
        }
        .fixedSize()
    }

    var body: some View {
        VStack(spacing: 34) {
            logo
                .foregroundStyle(Color.primary.opacity(0.85))
                .overlay {
                    if !reduceMotion {
                        GeometryReader { g in
                            LinearGradient(colors: [.clear, Color.appAccent, .clear], startPoint: .leading, endPoint: .trailing)
                                .frame(width: g.size.width * 0.45)
                                .offset(x: -g.size.width * 0.45 + g.size.width * 1.45 * glint)
                        }
                        .mask(logo)
                    }
                }
                .accessibilityLabel("Design Studio")
            Text("Design with Claude, right on your Mac.").font(.system(size: 15)).foregroundStyle(.secondary).rise(8)
        }
        .onAppear {
            shown = true
            withAnimation(.easeInOut(duration: 1.5).delay(0.9)) { glint = 1 }
        }
    }
}

private struct ClaudePage: View {
    @State private var auth = ClaudeAuth.shared

    var body: some View {
        let s = auth.status
        VStack(spacing: 18) {
            Heading(title: "Connect your accounts").padding(.bottom, 8)
            VStack(spacing: 0) {
                row("Claude Code installed", state: s.map { $0.path != nil }, detail: s?.version.map { "Version \($0)" })
                Divider().padding(.leading, 50)
                row("Signed in", state: s.flatMap { $0.path == nil ? false : $0.signedIn }, detail: s?.plan.map { $0.capitalized + " plan" })
            }
            .frame(width: 420)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(nsColor: .controlBackgroundColor).opacity(0.85)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
            .rise(2)
            if s != nil, s?.signedIn != true {
                HStack(spacing: 8) {
                    if s?.path == nil {
                        Button("Get Claude Code") { NSWorkspace.shared.open(URL(string: "https://docs.claude.com/en/docs/claude-code")!) }
                            .buttonStyle(WelcomeButton(primary: true))
                    } else if s?.signedIn == false {
                        Button("Sign In") { auth.signIn() }.buttonStyle(WelcomeButton(primary: true))
                    }
                    if auth.checking { ProgressView().controlSize(.small).frame(height: 34) }
                    else { Button("Check Again") { Task { await auth.refresh() } }.buttonStyle(WelcomeButton(primary: false)) }
                }
                .frame(height: 34)
                .transition(.opacity)
            }
            OneAuthCard().rise(3)
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.8), value: s?.signedIn)
        .animation(.spring(response: 0.45, dampingFraction: 0.8), value: s?.path)
        .task { await auth.refresh() }
    }

    private func row(_ title: String, state: Bool?, detail: String?) -> some View {
        HStack(spacing: 12) {
            ZStack {
                if auth.status == nil {
                    ProgressView().controlSize(.small).transition(.opacity)
                } else {
                    Image(systemName: state == true ? "checkmark.circle.fill" : state == false ? "circle.dashed" : "questionmark.circle")
                        .font(.system(size: 20))
                        .foregroundStyle(state == true ? Color.green : Color.secondary)
                        .contentTransition(.symbolEffect(.replace))
                        .transition(.scale(scale: 0.3).combined(with: .opacity))
                }
            }
            .frame(width: 24, height: 24)
            Text(title).font(.system(size: 14, weight: .medium))
            Spacer()
            if let detail, state == true { Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).transition(.opacity) }
        }
        .padding(.horizontal, 14).frame(height: 52)
        .accessibilityElement(children: .combine)
        .accessibilityValue(state == true ? "Yes" : state == false ? "Not yet" : "Unknown")
    }
}

/// The optional One-Auth account and syncing designs between Macs.
private struct OneAuthCard: View {
    @State private var account = OneAuthAccount.shared
    @State private var sync = SyncEngine.shared
    @State private var recovery = ""
    @State private var unlocking = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Group {
                    if account.isSignedIn { AccountAvatar(user: account.user, size: 24).transition(.scale(scale: 0.3).combined(with: .opacity)) }
                    else { Image(systemName: "person.crop.circle").font(.system(size: 20)).foregroundStyle(.secondary) }
                }
                .frame(width: 24, height: 24)
                label("One-Auth", account.user?.displayName ?? "Optional")
                Spacer()
                if !account.isSignedIn {
                    Button("Sign In") { account.signIn() }.controlSize(.regular)
                }
            }
            .padding(.horizontal, 14).frame(height: 54)
            Divider().padding(.leading, 50)
            HStack(spacing: 12) {
                Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 15)).foregroundStyle(.secondary).frame(width: 24)
                label("Sync designs", account.isSignedIn ? "End-to-end encrypted" : "Sign in to turn on")
                Spacer()
                if sync.syncing { ProgressView().controlSize(.small) }
                Toggle("Sync designs", isOn: Binding(get: { sync.enabled && account.isSignedIn }, set: { on in
                    if on { Task { await sync.turnOn() } } else { sync.turnOff() }
                }))
                .toggleStyle(.switch).labelsHidden().tint(Color.appAccent)
                .disabled(!account.isSignedIn)
            }
            .padding(.horizontal, 14).frame(height: 54)
            if account.isSignedIn, sync.enabled, sync.needsKey {
                HStack(spacing: 8) {
                    TextField("Recovery key from your other Mac", text: $recovery)
                        .textFieldStyle(.roundedBorder).font(.system(size: 12, design: .monospaced))
                    Button("Unlock") {
                        unlocking = true
                        Task { if await sync.unlock(recovery: recovery) { recovery = "" }; unlocking = false }
                    }
                    .disabled(recovery.isEmpty || unlocking)
                }
                .padding(.horizontal, 14).padding(.bottom, 12)
            }
            if account.isSignedIn, let e = sync.error {
                Text(e).font(.system(size: 11.5)).foregroundStyle(.red).lineLimit(2)
                    .padding(.horizontal, 14).padding(.bottom, 10)
            }
        }
        .frame(width: 420)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(nsColor: .controlBackgroundColor).opacity(0.85)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
        .animation(.spring(response: 0.45, dampingFraction: 0.8), value: account.isSignedIn)
        .animation(.spring(response: 0.45, dampingFraction: 0.8), value: sync.needsKey)
        // The sidebar's own sheet stays out of the way while the welcome is up.
        .sheet(isPresented: Binding(get: { account.showingSignIn && !account.signInFromSettings }, set: { if !$0 { account.cancelSignIn() } })) {
            OneAuthSignInSheet()
        }
        .sheet(isPresented: $sync.showRecovery) { RecoveryKeySheet() }
    }

    private func label(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.system(size: 14, weight: .medium))
            Text(detail).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

private struct LookPage: View {
    @AppStorage("theme") private var theme = "system"
    @AppStorage("orbStyle") private var orbStyle = "rubik"
    @State private var start = Date()

    var body: some View {
        @Bindable var accent = AccentStore.shared
        VStack(spacing: 24) {
            Heading(title: "Make it yours", subtitle: "Change it any time in Settings.")
            HStack(spacing: 14) {
                ForEach(Array([("system", "Auto"), ("light", "Light"), ("dark", "Dark")].enumerated()), id: \.offset) { i, t in
                    Tile(selected: theme == t.0, action: { theme = t.0; applyTheme(t.0) }) {
                        VStack(spacing: 8) {
                            miniature(t.0)
                            Text(t.1).font(.system(size: 12, weight: .medium))
                        }
                        .padding(10)
                    }
                    .rise(2 + i)
                }
            }
            HStack(spacing: 11) {
                ForEach(accentChoices, id: \.id) { c in
                    Button { withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) { accent.hex = c.id } } label: {
                        ZStack {
                            if let hex = c.hex, let color = CSSColor.parse(hex) { Circle().fill(Color(nsColor: color)) }
                            else { Circle().fill(AngularGradient(colors: [.red, .orange, .yellow, .green, .blue, .purple, .pink, .red], center: .center)) }
                            Circle().fill(.white).frame(width: 8, height: 8).scaleEffect(accent.hex == c.id ? 1 : 0)
                        }
                        .frame(width: 24, height: 24)
                        .scaleEffect(accent.hex == c.id ? 1.18 : 1)
                        .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(c.name).accessibilityLabel("Accent \(c.name)")
                }
            }
            .rise(5)
            HStack(spacing: 12) {
                ForEach(OrbStyle.allCases) { style in
                    Tile(selected: orbStyle == style.rawValue, action: { orbStyle = style.rawValue }) {
                        VStack(spacing: 7) {
                            OrbView(style: style, start: start).frame(width: 30, height: 30)
                            Text(style.name).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .frame(width: 96, height: 70)
                    }
                    .help("Working animation: \(style.name)")
                }
            }
            .rise(6)
        }
    }

    /// A tiny window in the theme's colours ("system" is split between both).
    private func miniature(_ theme: String) -> some View {
        func window(dark: Bool) -> some View {
            HStack(spacing: 0) {
                Rectangle().fill(Color(white: dark ? 0.2 : 0.9)).frame(width: 34)
                VStack(alignment: .leading, spacing: 5) {
                    Capsule().fill(Color(white: dark ? 0.75 : 0.25)).frame(width: 48, height: 5)
                    Capsule().fill(Color(white: dark ? 0.4 : 0.72)).frame(width: 66, height: 4)
                    Spacer(minLength: 0)
                    Capsule().fill(Color.appAccent).frame(width: 30, height: 9)
                }
                .padding(9).frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(white: dark ? 0.12 : 1))
            }
            .frame(width: 128, height: 76)
        }
        return ZStack {
            window(dark: theme == "dark")
            if theme == "system" {
                window(dark: true).mask(alignment: .trailing) { Rectangle().frame(width: 64) }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
        .accessibilityHidden(true)
    }
}

private struct MakePage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 28) {
            Heading(title: "What will you make first?")
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(196), spacing: 14), count: 3), spacing: 14) {
                ForEach(Array(DesignType.allCases.enumerated()), id: \.element.id) { i, t in
                    Tile(selected: model.newType == t, action: { model.newType = t }) {
                        VStack(alignment: .leading, spacing: 10) {
                            TypeIcon(type: t, size: 22).foregroundStyle(model.newType == t ? Color.appAccent : Color.secondary)
                                .frame(height: 26)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(t.title).font(.system(size: 14, weight: .semibold))
                                Text(Onboarding.summary(t)).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        .padding(14).frame(width: 196, height: 100, alignment: .leading)
                    }
                    .rise(2 + i)
                }
            }
            .fixedSize()
        }
    }
}

private struct StartPage: View {
    @Binding var prompt: String?
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 28) {
            Heading(title: "You’re ready", subtitle: "Pick an idea, or start with your own.")
            VStack(spacing: 10) {
                ForEach(Array(Onboarding.starters(model.newType).enumerated()), id: \.element) { i, idea in
                    Tile(selected: prompt == idea, action: { prompt = prompt == idea ? nil : idea }) {
                        HStack(spacing: 11) {
                            TypeIcon(type: model.newType, size: 15).foregroundStyle(.secondary).frame(width: 20)
                            Text(idea).font(.system(size: 13)).multilineTextAlignment(.leading)
                            Spacer(minLength: 8)
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.appAccent)
                                .opacity(prompt == idea ? 1 : 0).scaleEffect(prompt == idea ? 1 : 0.4)
                        }
                        .padding(.horizontal, 14).frame(width: 460, height: 48)
                    }
                    .rise(2 + i)
                }
            }
            Text("Tip: comment on any element to change just that.").font(.system(size: 12)).foregroundStyle(.tertiary).rise(6)
        }
        .onAppear { if let p = prompt, !Onboarding.starters(model.newType).contains(p) { prompt = nil } }
    }
}

/// While the welcome is up the window has no title; it comes back when the welcome goes.
private struct WelcomeChrome: NSViewRepresentable {
    func makeNSView(context: Context) -> Tracker { Tracker() }
    func updateNSView(_ v: Tracker, context: Context) {}
    static func dismantleNSView(_ v: Tracker, coordinator: ()) { v.restore() }

    final class Tracker: NSView {
        private weak var changed: NSWindow?
        private var title = NSWindow.TitleVisibility.visible
        private var transparent = false
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let w = window, changed == nil else { return }
            changed = w; title = w.titleVisibility; transparent = w.titlebarAppearsTransparent
            w.titleVisibility = .hidden; w.titlebarAppearsTransparent = true
        }
        func restore() {
            changed?.titleVisibility = title; changed?.titlebarAppearsTransparent = transparent
            changed = nil
        }
    }
}

// MARK: - Presenting

/// Lays the welcome over the app and dissolves it away at the end.
struct OnboardingPresenter: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var leaving = false

    func body(content: Content) -> some View {
        content
            .disabled(model.showWelcome)                   // nothing behind takes keys while the welcome is up
            .accessibilityHidden(model.showWelcome)
            // The toolbar returns first, under the welcome, so the app has settled by the time it shows.
            .toolbar(model.showWelcome && !leaving ? .hidden : .automatic, for: .windowToolbar)
            .overlay {
                if model.showWelcome {
                    OnboardingView(onFinish: finish)
                        .scaleEffect(leaving && !reduceMotion ? 1.05 : 1)
                        .blur(radius: leaving && !reduceMotion ? 14 : 0)
                        .opacity(leaving ? 0 : 1)
                        .allowsHitTesting(!leaving)
                }
            }
    }

    private func finish(_ prompt: String?) {
        guard !leaving else { return }
        UserDefaults.standard.set(true, forKey: Onboarding.doneKey)
        model.goHome()
        if let prompt { model.homeDraft = prompt }
        withAnimation(.easeInOut(duration: 0.65).delay(0.12)) { leaving = true }
        Task {
            try? await Task.sleep(for: .milliseconds(800))
            model.showWelcome = false
            leaving = false
        }
    }
}
