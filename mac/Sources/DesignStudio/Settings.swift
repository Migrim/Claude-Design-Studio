import SwiftUI
import AppKit

enum SettingsPane: String, CaseIterable, Identifiable {
    case general = "General", alerts = "Alerts", claude = "Claude", permissions = "Permissions", designs = "Designs",
         skills = "Skills", accounts = "Accounts", advanced = "Advanced"
    var id: String { rawValue }
    /// What the sidebar shows (the raw value stays as the saved name).
    var title: String {
        switch self { case .alerts: "Notifications"; case .accounts: "Account & Sync"; default: rawValue }
    }
    /// The sidebar's groups, in order.
    static let groups: [(name: String, panes: [SettingsPane])] = [
        ("App", [.general, .alerts, .accounts, .advanced]),
        ("Designs & Claude", [.designs, .claude, .permissions, .skills]),
    ]
    var symbol: String {
        switch self {
        case .general: "gearshape.fill"; case .alerts: "bell.badge.fill"; case .claude: "sparkles"; case .permissions: "hand.raised.fill"
        case .designs: "rectangle.on.rectangle"; case .skills: "book.fill"; case .accounts: "person.crop.circle.fill"
        case .advanced: "wrench.and.screwdriver.fill"
        }
    }
    var color: Color {
        switch self {
        case .general: .gray; case .alerts: .red; case .claude: .purple; case .permissions: .orange; case .designs: .blue
        case .skills: .teal; case .accounts: .green; case .advanced: Color(white: 0.45)
        }
    }
}

/// One searchable setting: its name, extra words that should find it, and the pane it lives in.
private struct SettingEntry: Identifiable {
    var title: String, pane: SettingsPane, keywords = ""
    var id: String { pane.rawValue + title }
}

private let settingsIndex: [SettingEntry] = [
    .init(title: "Theme", pane: .general, keywords: "appearance light dark mode"),
    .init(title: "Accent color", pane: .general, keywords: "appearance colour"),
    .init(title: "Working animation", pane: .general, keywords: "orb appearance"),
    .init(title: "Animate new messages", pane: .general, keywords: "chat"),
    .init(title: "Open on launch", pane: .general, keywords: "startup home library"),
    .init(title: "Show the splash screen", pane: .general, keywords: "startup"),
    .init(title: "Check for updates automatically", pane: .general, keywords: "software update version sparkle"),
    .init(title: "Check for Updates Now", pane: .general, keywords: "software update version"),
    .init(title: "Show up-to-date plan limits on Home", pane: .general, keywords: "usage session week"),
    .init(title: "Alert me when Claude needs an answer", pane: .alerts, keywords: "question notification sound"),
    .init(title: "Mute while I'm looking at that design", pane: .alerts),
    .init(title: "Notify me about designs that aren't on screen", pane: .alerts, keywords: "notifications"),
    .init(title: "Model and effort for designs", pane: .claude, keywords: "opus sonnet haiku"),
    .init(title: "Model and effort for design systems", pane: .claude, keywords: "opus sonnet haiku"),
    .init(title: "Design prompt", pane: .claude, keywords: "system prompt guidance instructions"),
    .init(title: "Search and read the web", pane: .permissions, keywords: "claude may internet"),
    .init(title: "Run commands", pane: .permissions, keywords: "claude may shell sandbox"),
    .init(title: "Ask you questions", pane: .permissions, keywords: "claude may"),
    .init(title: "Anything else", pane: .permissions, keywords: "claude may files"),
    .init(title: "Default design system", pane: .designs, keywords: "new designs"),
    .init(title: "Page controls in the Edit tab", pane: .designs, keywords: "tweaks"),
    .init(title: "Default device", pane: .designs, keywords: "preview"),
    .init(title: "Show the device switch in the toolbar", pane: .designs, keywords: "preview devices"),
    .init(title: "Review variation directions before building", pane: .designs, keywords: "while claude works versions"),
    .init(title: "Fix preview errors automatically", pane: .designs, keywords: "quality checks"),
    .init(title: "PNG resolution", pane: .designs, keywords: "export history scale"),
    .init(title: "Keep versions", pane: .designs, keywords: "history delete old"),
    .init(title: "Live preview", pane: .designs, keywords: "while claude works update interval"),
    .init(title: "Check designs with screenshots", pane: .designs, keywords: "quality checks verify"),
    .init(title: "Use skills", pane: .skills, keywords: "installed"),
    .init(title: "Use without One-Auth", pane: .accounts, keywords: "local account sign in banner sidebar offline"),
    .init(title: "Cloud sync", pane: .accounts, keywords: "cloud one-auth icloud"),
    .init(title: "What to sync", pane: .accounts, keywords: "assets only designs only cloud"),
    .init(title: "Collaborate on new designs", pane: .accounts, keywords: "sync cloud encryption encrypt collaboration comments readable share"),
    .init(title: "Include archived designs", pane: .accounts, keywords: "cloud archive"),
    .init(title: "Assets", pane: .accounts, keywords: "sync cloud library fonts images"),
    .init(title: "Recovery key", pane: .accounts, keywords: "sync"),
    .init(title: "Delete cloud data", pane: .accounts, keywords: "sync"),
    .init(title: "Summarize full conversations", pane: .advanced, keywords: "compact context"),
    .init(title: "Summarize when", pane: .advanced, keywords: "compact context full"),
    .init(title: "Chat history for new conversations", pane: .advanced, keywords: "messages context"),
    .init(title: "Imported codebases", pane: .advanced, keywords: "storage finder"),
    .init(title: "Temporary files", pane: .advanced, keywords: "storage clear cache"),
    .init(title: "Sounds", pane: .alerts, keywords: "finishes fails sound"),
    .init(title: "Offline mode", pane: .advanced, keywords: "network web"),
    .init(title: "Storage", pane: .advanced, keywords: "finder folder temporary files clear"),
    .init(title: "Reset", pane: .advanced, keywords: "version"),
]

/// System Settings–style window: sidebar on the left, the chosen pane on the right.
struct SettingsView: View {
    @AppStorage("settingsPane") private var pane: SettingsPane = .general
    @State private var query = ""

    private var results: [SettingEntry] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return settingsIndex.filter { $0.title.localizedCaseInsensitiveContains(q) || $0.keywords.localizedCaseInsensitiveContains(q)
            || $0.pane.title.localizedCaseInsensitiveContains(q) }
    }

    private var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        NavigationSplitView {
            List(selection: Binding(get: { Optional(pane) }, set: { if let p = $0 { pane = p; query = "" } })) {
                ForEach(SettingsPane.groups, id: \.name) { group in
                    Section(group.name) {
                        ForEach(group.panes) { p in
                            HStack(spacing: 8) {
                                Image(systemName: p.symbol)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 22, height: 22)
                                    .background(p.color.gradient, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                Text(p.title)
                            }
                            .padding(.vertical, 2)
                            .tag(p)
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(214)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            Group {
                if searching {
                    List {
                        if results.isEmpty { Text("No settings match “\(query)”").foregroundStyle(.secondary) }
                        ForEach(results) { r in
                            Button { pane = r.pane; query = "" } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: r.pane.symbol).font(.system(size: 10, weight: .semibold)).foregroundStyle(.white)
                                        .frame(width: 20, height: 20)
                                        .background(r.pane.color.gradient, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                                    Text(r.title)
                                    Spacer()
                                    Text(r.pane.title).font(.caption).foregroundStyle(.secondary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } else {
                switch pane {
                case .general: GeneralSettings()
                case .alerts: AlertSettings()
                case .claude: ClaudeSettings()
                case .permissions: PermissionSettings()
                case .designs: DesignSettings()
                case .skills: SkillSettings()
                case .accounts: AccountsSettings()
                case .advanced: AdvancedSettings()
                }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .navigationTitle(searching ? "Search" : pane.title)
        }
        .navigationSplitViewStyle(.balanced)
        .searchable(text: $query, placement: .sidebar, prompt: "Search")
        .frame(width: 740, height: 560)
        .tint(Color.appAccent)
        .claudeSignInSheet(inSettings: true)
    }
}

/// A setting's name with one line about what it does.
struct SettingLabel: View {
    var title: String
    var hint: String
    var warning = false
    init(_ title: String, _ hint: String, warning: Bool = false) { self.title = title; self.hint = hint; self.warning = warning }
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(hint).font(.caption).foregroundStyle(warning ? Color.orange : Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private let appBecameActive = NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)

// MARK: - General

private struct GeneralSettings: View {
    @AppStorage("showSplash") private var showSplash = true
    @AppStorage("animateMessages") private var animateMessages = true
    @AppStorage("theme") private var theme = "system"
    @AppStorage("orbStyle") private var orbStyle = "rubik"
    @State private var orbPreviewStart = Date()
    @AppStorage("launchPage") private var launchPage = "home"
    @AppStorage("autoHideSidebar") private var autoHideSidebar = false
    @AppStorage("autoRefreshLimits") private var autoRefresh = true

    var body: some View {
        @Bindable var accent = AccentStore.shared
        Form {
            Section("Appearance") {
                Picker("Theme", selection: $theme) {
                    Text("System").tag("system")
                    Text("Light").tag("light")
                    Text("Dark").tag("dark")
                }
                .pickerStyle(.segmented)
                .onChange(of: theme) { _, t in applyTheme(t) }
                LabeledContent("Accent color") {
                    HStack(spacing: 7) {
                        ForEach(accentChoices, id: \.id) { c in
                            AccentSwatch(hex: c.hex, selected: accent.hex == c.id) { accent.hex = c.id }
                                .help(c.name)
                        }
                        Divider().frame(height: 16)
                        ColorPicker("Custom accent color", selection: Binding(
                            get: { Color.appAccent },
                            set: { accent.hex = CSSColor.hex(NSColor($0)) }
                        ), supportsOpacity: false)
                        .labelsHidden()
                        .help("Custom color")
                    }
                }
                LabeledContent("Working animation") {
                    HStack(spacing: 10) {
                        Picker("Working animation", selection: $orbStyle) {
                            ForEach(OrbStyle.allCases) { Text($0.name).tag($0.rawValue) }
                            Divider()
                            Text("Random").tag("random")
                        }
                        .labelsHidden()
                        .fixedSize()
                        .onChange(of: orbStyle) { _, _ in orbPreviewStart = Date() }
                        // Live preview (Random cycles through the styles every few seconds).
                        TimelineView(.periodic(from: .now, by: 4)) { ctx in
                            OrbView(style: OrbStyle.resolve(orbStyle, seed: (ctx.date.timeIntervalSince1970 / 4).rounded(.down)),
                                    start: orbStyle == "random" ? ctx.date : orbPreviewStart)
                                .frame(width: 26, height: 26)
                        }
                    }
                }
                Toggle("Animate new messages", isOn: $animateMessages)
            }
            Section("Startup") {
                Toggle("Hide the sidebar while a design is open", isOn: $autoHideSidebar)
                Picker("Open on launch", selection: $launchPage) {
                    Text("Home").tag("home")
                    Text("Last design").tag("last")
                    Text("Library").tag("library")
                }
                Toggle("Show the splash screen", isOn: $showSplash)
            }
            Section("Usage") {
                Toggle(isOn: $autoRefresh) {
                    SettingLabel("Show up-to-date plan limits on Home", "Keeps the session and weekly usage fresh.")
                }
            }
            UpdateSection()
        }
        .formStyle(.grouped)
    }
}

/// Software updates: automatic checks, a button to check now, and the installed version.
private struct UpdateSection: View {
    @State private var automatic = AppUpdater.shared.automaticallyChecks
    private var version: String {
        let i = Bundle.main.infoDictionary
        return "\(i?["CFBundleShortVersionString"] as? String ?? "?") (build \(i?["CFBundleVersion"] as? String ?? "?"))"
    }
    var body: some View {
        Section("Updates") {
            LabeledContent("Version", value: version)
            LabeledContent("Updater", value: AppUpdater.shared.engineVersion)
            Toggle(isOn: $automatic) {
                SettingLabel("Check for updates automatically", "Looks for a new version in the background and asks before installing.")
            }
            .disabled(!AppUpdater.shared.isConfigured)
            .onChange(of: automatic) { _, on in AppUpdater.shared.automaticallyChecks = on }
            HStack {
                Button("Check for Updates Now") { AppUpdater.shared.checkForUpdates() }
                    .disabled(!AppUpdater.shared.isConfigured)
                if !AppUpdater.shared.isConfigured {
                    Text("Not available in this build.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct AccentSwatch: View {
    var hex: String?
    var selected: Bool
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            ZStack {
                if let hex, let c = CSSColor.parse(hex) {
                    Circle().fill(Color(nsColor: c))
                } else {
                    // "System": multicolour like macOS
                    Circle().fill(AngularGradient(colors: [.red, .orange, .yellow, .green, .blue, .purple, .pink, .red], center: .center))
                }
                if selected { Circle().fill(.white).frame(width: 6, height: 6) }
            }
            .frame(width: 18, height: 18)
            .overlay(Circle().strokeBorder(Color.primary.opacity(0.15)))
            .padding(2)
            .overlay(Circle().strokeBorder(selected ? Color.primary.opacity(0.35) : .clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Alerts

/// Sounds and notifications for when Claude finishes, fails or needs an answer. Picking a sound plays it.
private struct AlertSettings: View {
    @AppStorage("finishSound") private var finishSound = "Glass"
    @AppStorage("failSound") private var failSound = "Basso"
    @AppStorage("questionSound") private var questionSound = ""      // "" = not chosen yet: same as finishing
    @AppStorage("alertOnQuestion") private var alertOnQuestion = true
    @AppStorage("alertNotifications") private var alertNotifications = true
    @AppStorage("soundOnlyInBackground") private var muteOnScreen = false
    @State private var blocked = false
    private let sounds = RunAlerts.sounds

    var body: some View {
        Form {
            Section {
                soundRow("Claude finishes", $finishSound)
                soundRow("A request fails", $failSound)
                Toggle("Alert me when Claude needs an answer", isOn: $alertOnQuestion)
                if alertOnQuestion {
                    soundRow("Sound for questions", Binding(get: { questionSound.isEmpty ? finishSound : questionSound },
                                                               set: { questionSound = $0 }))
                }
                Toggle("Mute while I'm looking at that design", isOn: $muteOnScreen)
            } header: {
                Text("Sounds")
            }
            Section("Notifications") {
                Toggle("Notify me about designs that aren't on screen", isOn: $alertNotifications)
                if alertNotifications && blocked {
                    LabeledContent {
                        Button("Open System Settings") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
                        }
                    } label: {
                        Label("macOS is blocking notifications for Design Studio", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .task { blocked = await RunAlerts.notificationsBlocked() }
        .onReceive(appBecameActive) { _ in Task { blocked = await RunAlerts.notificationsBlocked() } }
    }

    private func soundRow(_ title: String, _ value: Binding<String>) -> some View {
        HStack {
            Picker(title, selection: Binding(get: { value.wrappedValue },
                                             set: { value.wrappedValue = $0; RunAlerts.play($0) })) {
                Text("None").tag("none")
                Divider()
                ForEach(sounds, id: \.self) { Text($0).tag($0) }
            }
            Button { RunAlerts.play(value.wrappedValue) } label: { Image(systemName: "play.fill") }
                .buttonStyle(.borderless)
                .disabled(value.wrappedValue == "none")
                .help("Play").accessibilityLabel("Play")
        }
    }
}

// MARK: - Claude

private struct ClaudeSettings: View {
    @Environment(AppModel.self) private var model
    @AppStorage("designInstructions") private var designInstructions = ""
    @AppStorage("systemInstructions") private var systemInstructions = ""
    @AppStorage("basePrompt") private var basePrompt = ""
    @State private var editingPrompt = false

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Picker("Model", selection: $model.model) { ForEach(modelOptions, id: \.id) { Text($0.label).tag($0.id) } }
                Picker("Effort", selection: $model.effort) { ForEach(effortOptions, id: \.id) { Text($0.label).tag($0.id) } }
            } header: {
                Text("Designs")
            } footer: {
                Text("Used to build and edit designs. Higher effort is slower and uses more of your plan.")
            }
            Section {
                Picker("Model", selection: $model.systemModel) { ForEach(modelOptions, id: \.id) { Text($0.label).tag($0.id) } }
                Picker("Effort", selection: $model.systemEffort) { ForEach(effortOptions, id: \.id) { Text($0.label).tag($0.id) } }
            } header: {
                Text("Design systems")
            } footer: {
                Text("Used to create and update design systems.")
            }
            Section {
                InstructionEditor(title: "For designs", text: $designInstructions,
                                  placeholder: "e.g. Write all copy in German. Mobile-first. No stock photos.")
                InstructionEditor(title: "For design systems", text: $systemInstructions,
                                  placeholder: "e.g. Always include a dark theme. Name tokens in kebab-case.")
            } header: {
                Text("Your instructions")
            }
            Section("System prompt") {
                CenteredRow {
                    HStack(spacing: 8) {
                        if !basePrompt.isEmpty {
                            Button("Reset to Default") { basePrompt = "" }
                        }
                        Button("Edit…") { editingPrompt = true }
                    }
                } label: {
                    if basePrompt.isEmpty { Text("Design prompt") } else { SettingLabel("Design prompt", "Customized", warning: true) }
                }
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $editingPrompt) { PromptEditorSheet(stored: $basePrompt) }
    }
}

/// Full-size editor for the design guidance part of the system prompt.
private struct PromptEditorSheet: View {
    @Binding var stored: String
    @State private var text = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Design prompt").font(.system(size: 15, weight: .semibold))
                    Text("The design guidance Claude follows in every request.")
                        .font(.system(size: 11.5)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Text("\(text.count) characters").font(.system(size: 11).monospacedDigit()).foregroundStyle(.tertiary)
            }
            TextEditor(text: $text)
                .font(.system(size: 12, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.1)))
            HStack {
                Button("Restore Default") { text = Prompting.defaultGuidance }
                    .disabled(text == Prompting.defaultGuidance)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    stored = (t.isEmpty || t == Prompting.defaultGuidance.trimmingCharacters(in: .whitespacesAndNewlines)) ? "" : text
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(18)
        .frame(width: 720, height: 560)
        .onAppear { text = stored.isEmpty ? Prompting.defaultGuidance : stored }
    }
}

private struct InstructionEditor: View {
    var title: String
    @Binding var text: String
    var placeholder: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
            ZStack(alignment: .topLeading) {
                TextEditor(text: $text)
                    .font(.system(size: 12.5))
                    .scrollContentBackground(.hidden)
                    .frame(height: 56)
                if text.isEmpty {
                    Text(placeholder).font(.system(size: 12.5)).foregroundStyle(.tertiary)
                        .padding(.leading, 5).padding(.top, 1).allowsHitTesting(false)
                }
            }
            .padding(6)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.1)))
        }
    }
}

// MARK: - Permissions

private struct PermissionSettings: View {
    @AppStorage("webTools") private var webTools = true
    @AppStorage("bashTools") private var bashTools = true
    @AppStorage("askQuestions") private var askQuestions = true
    @AppStorage("askPermissions") private var askPermissions = true
    @AppStorage("allowExternal") private var allowExternal = true

    var body: some View {
        Form {
            Section("Claude may") {
                Toggle(isOn: Binding(get: { webTools && allowExternal }, set: { webTools = $0 })) {
                    if allowExternal { Text("Search and read the web") }
                    else { SettingLabel("Search and read the web", "Off while offline mode is on.", warning: true) }
                }
                .disabled(!allowExternal)
                Toggle(isOn: $bashTools) {
                    SettingLabel("Run commands", "Sandboxed: they can only change the design's own files.")
                }
                Toggle(isOn: $askQuestions) {
                    SettingLabel("Ask you questions", "Otherwise Claude decides on its own.")
                }
            }
            Section {
                Picker(selection: $askPermissions) {
                    Text("Ask me").tag(true)
                    Text("Refuse").tag(false)
                } label: {
                    SettingLabel("Anything else", "Such as reading files outside the design.")
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Designs

private struct DesignSettings: View {
    @Environment(AppModel.self) private var model
    @AppStorage("defaultDevice") private var defaultDevice = "fill"
    @AppStorage("showDeviceSwitch") private var showDeviceSwitch = true
    @AppStorage("tweaksEnabled") private var tweaksEnabled = true
    @AppStorage("hiddenDevices") private var hiddenDevices = ""
    @AppStorage("livePreview") private var livePreview = true
    @AppStorage("livePreviewInterval") private var interval = 1.5
    @AppStorage("keepVersions") private var keepVersions = 0
    @AppStorage("exportScale") private var exportScale = 2
    @AppStorage("reviewDirections") private var reviewDirections = true
    @AppStorage("autoFixErrors") private var autoFixErrors = true
    @AppStorage("verifyMode") private var verifyMode = "new"
    /// A smaller "Keep versions" limit waiting for the user's OK, because designs have more than that.
    @State private var pendingKeep: Int?

    private var hidden: Set<String> { Set(hiddenDevices.split(separator: ",").map(String.init)) }

    /// Versions that designs on this Mac have beyond `keep`.
    private func excess(_ keep: Int) -> (versions: Int, designs: Int) {
        let over = model.projects.map { $0.versions.count - keep }.filter { $0 > 0 }
        return keep > 0 ? (over.reduce(0, +), over.count) : (0, 0)
    }

    var body: some View {
        Form {
            Section("New designs") {
                Picker("Design system", selection: Binding(
                    get: { model.systems.defaultID ?? "none" },
                    set: { model.systems.defaultID = $0 }
                )) {
                    Text("None").tag("none")
                    ForEach(model.systems.systems) { Text($0.name).tag($0.id) }
                }
                Toggle(isOn: $tweaksEnabled) {
                    SettingLabel("Page controls in the Edit tab", "Sliders and pickers for a design's colors and spacing.")
                }
            }
            Section("Preview") {
                Picker("Default device", selection: $defaultDevice) {
                    ForEach(Device.allCases) { d in Label(d.label, systemImage: d.symbol).tag(d.rawValue) }
                }
                Toggle("Show the device switch in the toolbar", isOn: $showDeviceSwitch)
                if showDeviceSwitch {
                    LabeledContent("Devices in the switch") {
                        HStack(spacing: 12) {
                            ForEach(Device.allCases) { d in
                                let isDefault = d.rawValue == defaultDevice
                                Toggle(d.label, isOn: Binding(
                                    get: { isDefault || !hidden.contains(d.rawValue) },
                                    set: { on in
                                        var h = hidden
                                        if on { h.remove(d.rawValue) } else { h.insert(d.rawValue) }
                                        hiddenDevices = Device.allCases.map(\.rawValue).filter(h.contains).joined(separator: ",")
                                    }))
                                .toggleStyle(.checkbox)
                                .fixedSize()
                                .disabled(isDefault)
                                .help(isDefault ? "The default device is always in the switch" : "Show \(d.label) in the switch")
                            }
                        }
                        .font(.system(size: 11.5))
                    }
                }
            }
            // Keep the open design on a device that's still available.
            .onChange(of: [defaultDevice, hiddenDevices, String(showDeviceSwitch)]) { _, _ in
                let visible = Device.visible(hidden: hiddenDevices, defaultID: defaultDevice)
                if !showDeviceSwitch || !visible.contains(model.device) {
                    model.device = Device(rawValue: defaultDevice) ?? .fill
                }
            }
            Section("While Claude works") {
                Picker(selection: Binding(get: { livePreview ? interval : 0 },
                                          set: { livePreview = $0 > 0; if $0 > 0 { interval = $0 } })) {
                    Text("Off").tag(0.0)
                    Text("Fast").tag(0.8)
                    Text("Normal").tag(1.5)
                    Text("Relaxed").tag(3.0)
                } label: {
                    SettingLabel("Live preview", "How often the preview updates as Claude writes.")
                }
                Toggle(isOn: $reviewDirections) {
                    SettingLabel("Review variation directions before building", "Pick which ideas get built.")
                }
            }
            Section("Quality checks") {
                Picker(selection: $verifyMode) {
                    Text("When Claude decides").tag("off")
                    Text("New designs").tag("new")
                    Text("Every request").tag("all")
                } label: {
                    SettingLabel("Check designs with screenshots", "Claude looks at its own result. Slower, but catches layout problems.")
                }
                Toggle(isOn: $autoFixErrors) {
                    SettingLabel("Fix preview errors automatically", "Claude retries when the preview shows an error.")
                }
            }
            Section("History and export") {
                Picker(selection: Binding(get: { keepVersions }, set: { n in
                    if excess(n).versions > 0 { pendingKeep = n } else { keepVersions = n }
                })) {
                    Text("All").tag(0)
                    Text("Last 10").tag(10)
                    Text("Last 25").tag(25)
                    Text("Last 50").tag(50)
                    Text("Last 100").tag(100)
                } label: {
                    SettingLabel("Keep versions", "Older versions are deleted as new ones are saved.")
                }
                Picker("PNG resolution", selection: $exportScale) {
                    Text("1× (as on screen)").tag(1)
                    Text("2× (sharp on Retina)").tag(2)
                    Text("3×").tag(3)
                }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Keep only the last \(pendingKeep ?? 0) versions?",
                            isPresented: Binding(get: { pendingKeep != nil }, set: { if !$0 { pendingKeep = nil } }),
                            presenting: pendingKeep) { n in
            Button("Keep Last \(n)", role: .destructive) { keepVersions = n }
        } message: { n in
            let e = excess(n)
            Text("\(e.versions) older version\(e.versions == 1 ? "" : "s") in \(e.designs) design\(e.designs == 1 ? "" : "s") will be deleted, each design the next time it saves. This can't be undone.")
        }
    }
}

// MARK: - Skills

private struct SkillSettings: View {
    @AppStorage("skillsEnabled") private var skillsEnabled = true
    @AppStorage("disabledSkills") private var disabledSkills = ""
    @AppStorage("allowExternal") private var allowExternal = true
    @State private var skills: [Skill] = []

    private var disabled: Set<String> { Set(disabledSkills.split(separator: ",").map(String.init)) }

    var body: some View {
        Form {
            Section {
                Toggle("Use skills", isOn: $skillsEnabled)
                CenteredRow {
                    Button("Show in Finder") { NSWorkspace.shared.open(Skills.userFolder) }
                } label: {
                    Text("Your skills")
                }
            }
            if skillsEnabled {
                Section("Installed") {
                    ForEach(skills) { skill in
                        let unavailable = !allowExternal && skill.needsInternet
                        Toggle(isOn: Binding(
                            get: { !unavailable && !disabled.contains(skill.name) },
                            set: { on in
                                var set = disabled
                                if on { set.remove(skill.name) } else { set.insert(skill.name) }
                                disabledSkills = set.sorted().joined(separator: ",")
                            })) {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(skill.name)
                                    Text(DesignType.allCases.filter { skill.types.contains($0) }.map(\.title).joined(separator: ", "))
                                        .font(.caption2).foregroundStyle(.secondary)
                                    if !skill.builtIn { Text("Yours").font(.caption2).foregroundStyle(.orange) }
                                }
                                if unavailable { Text("Needs the internet.").font(.caption).foregroundStyle(.orange) }
                            }
                            .help(skill.description)
                        }
                        .disabled(unavailable)
                    }
                    if skills.isEmpty { Text("No skills found").foregroundStyle(.secondary) }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: reload)
        .onReceive(appBecameActive) { _ in reload() }   // back from adding a skill in Finder
    }

    private func reload() { skills = Skills.all(includeDisabled: true) }
}

// MARK: - Advanced

private struct AdvancedSettings: View {
    @Environment(AppModel.self) private var model
    @AppStorage("autoCompact") private var autoCompact = true
    @AppStorage("autoCompactAt") private var autoCompactAt = 0.85
    @AppStorage("historyCount") private var historyCount = 12
    @AppStorage("allowExternal") private var allowExternal = true
    @State private var designBytes: Int64?
    @State private var temporaryBytes: Int64?
    @State private var confirmClear = false
    @State private var confirmReset = false

    private var busy: Bool { !model.runs.isEmpty || model.systemJob != nil || model.exporting != nil }

    var body: some View {
        Form {
            ClaudeCodeSection()
            Section("Conversations") {
                Toggle(isOn: $autoCompact) {
                    SettingLabel("Summarize full conversations", "Keeps long chats going by condensing older messages.")
                }
                if autoCompact {
                    Picker("Summarize when", selection: $autoCompactAt) {
                        Text("70% full").tag(0.7)
                        Text("85% full").tag(0.85)
                        Text("95% full").tag(0.95)
                    }
                }
                Picker(selection: $historyCount) {
                    Text("None").tag(0)
                    ForEach(Array(stride(from: 2, through: 30, by: 2)), id: \.self) { Text("\($0) messages").tag($0) }
                } label: {
                    SettingLabel("Chat history for new conversations", "Recent messages Claude sees when starting a new chat.")
                }
            }
            Section("Network") {
                Toggle(isOn: Binding(get: { !allowExternal }, set: { allowExternal = !$0 })) {
                    SettingLabel("Offline mode", "Designs and tools use nothing from the web.")
                }
            }
            Section("Storage") {
                CenteredRow {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Store.folder]) }
                } label: {
                    SettingLabel("Designs and design systems", size(designBytes))
                }
                LabeledContent {
                    Button("Show in Finder") { NSWorkspace.shared.open(CodebaseImporter.root) }
                } label: {
                    Text("Imported codebases")
                }
                CenteredRow {
                    Button("Clear…") { confirmClear = true }.disabled(busy || (temporaryBytes ?? 0) == 0)
                } label: {
                    SettingLabel("Temporary files", busy ? "Can't be cleared while something is running." : size(temporaryBytes))
                }
            }
            Section {
                LabeledContent("Version", value: version)
                CenteredRow {
                    Button("Reset…", role: .destructive) { confirmReset = true }
                } label: {
                    Text("Reset all settings")
                }
            }
        }
        .formStyle(.grouped)
        .task { await measure() }
        .confirmationDialog("Clear temporary files?", isPresented: $confirmClear) {
            Button("Clear", role: .destructive) {
                Task { await AppStorageUse.empty(AppStorageUse.temporaryFolders); await measure() }
            }
        } message: {
            Text("Removes working folders (including installed packages and files too large to save in a version), Claude Code handoff folders and cached thumbnails. Saved versions stay.")
        }
        .confirmationDialog("Reset all settings?", isPresented: $confirmReset) {
            Button("Reset", role: .destructive) {
                model.resetPreferences()
                Task { await ClaudeAuth.shared.refresh() }
            }
        } message: {
            Text("Your instructions and design prompt are reset too. Designs, design systems, skills and accounts stay.")
        }
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        guard let v = info?["CFBundleShortVersionString"] as? String else { return "Development build" }
        return v + ((info?["CFBundleVersion"] as? String).map { " (\($0))" } ?? "")
    }

    private func size(_ bytes: Int64?) -> String {
        bytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "Measuring…"
    }

    private func measure() async {
        designBytes = await AppStorageUse.bytes([Store.folder])
        temporaryBytes = await AppStorageUse.bytes(AppStorageUse.temporaryFolders)
    }
}
