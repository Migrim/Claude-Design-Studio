import WebKit
import PDFKit
import SwiftUI
import AppKit

@main
struct DesignStudioApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel()
    @State private var showSplash = Prefs.showSplash
    @State private var uiHidden = Prefs.showSplash
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        WindowGroup("Design Studio", id: "main") {
            ZStack {
                ContentView()
                    .environment(model)
                    // Rendered under the solid splash layer, which then fades off it. No .blur here: while blurred, the
                    // sidebar list lays out without its titlebar inset and visibly jumps down when the blur ends.
                    .background(Color(nsColor: .windowBackgroundColor))   // the UI relies on the window fill, which is clear during the splash
                    .opacity(uiHidden ? 0 : 1)
                    .motion(.easeOut(duration: 0.15), value: uiHidden)
                    .background(WindowCloseGuard())
                    .background(OpenWindowCapture())
                    .onAppear { AppModel.shared = model }
                    .modifier(OnboardingPresenter())
                    .environment(model)
                    .onKeyPress(.escape) {
                        if model.commenting { model.commenting = false; return .handled }
                        if model.inspecting { model.inspecting = false; return .handled }
                        if model.isEditMode {
                            if model.editSelection != nil { model.editSelection = nil } else { model.leftPanel = .chat }
                            return .handled
                        }
                        if model.measuring { model.measuring = false; return .handled }
                        if model.editingText { model.editingText = false; return .handled }
                        if model.markingComponents { model.markingComponents = false; return .handled }
                        if model.isGenerating { model.stop(); return .handled }
                        if model.focusedComment != nil, model.leftPanel == .comments { model.focusedComment = nil; return .handled }
                        return .ignored
                    }
                    // An overlay (not a ZStack sibling): its ignoresSafeArea must not change how the UI itself is laid out,
                    // or the sidebar and content jump down by the toolbar height when the splash is removed.
                    .overlay {
                        if showSplash {
                            SplashView(onReveal: { uiHidden = false }, onFinished: { showSplash = false })
                                .transition(.identity)
                        }
                    }
            }
            .tint(Color.appAccent)
            .onAppear { if Onboarding.isDue(hasDesigns: !model.projects.isEmpty || !Store.pendingDownloads.isEmpty) {
                model.showWelcome = true; showSplash = false; uiHidden = false   // the welcome opens with the same animation
            } }
            .onAppear { RunAlerts.open = { [weak model] pid in model?.select(pid) }; SyncEngine.shared.attach(model); AppUpdater.shared.start(); model.applyLaunchPage(); model.describeExistingDesigns(); model.loadOffloadedDesigns(); Store.removeUnusedVersions(of: model.projects); CodebaseImporter.removeOrphans(); Workspace.removeOrphans(); ThumbnailStore.trimDiskCache(); Export.sweepScratch() }
            .background(WindowFrameAutosave(name: "DesignStudioMainWindow"))
            .claudeSignInSheet(inSettings: false)
        }
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About Design Studio") { openWindow(id: "about") }
            }
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { AppUpdater.shared.checkForUpdates() }
                    .disabled(!AppUpdater.shared.isConfigured)
            }
            CommandGroup(replacing: .newItem) {
                Button("New Design") { model.homeDraft = ""; model.goHome(); AppDelegate.reopenWindowIfNone() }.keyboardShortcut("n")
                Button("Library: Designs") { model.openGallery() }.keyboardShortcut("d", modifiers: [.command, .shift])
                Button("Library: Design Systems") { model.openSystems() }.keyboardShortcut("y", modifiers: [.command, .shift])
            }
            CommandMenu("Design") {
                Button(model.isEditMode ? "Leave Edit Mode" : "Edit Mode") {
                    model.leftPanel = model.isEditMode ? .chat : .edit
                    if model.leftPanel == .edit { if model.showCode { model.openFile = nil }; model.measuring = false }
                }
                .keyboardShortcut("e")
                .disabled(model.project == nil)
                Button(model.commenting ? "Stop Commenting" : "Add Comments") { model.commenting.toggle() }
                    .keyboardShortcut("c", modifiers: [.command, .option])
                    .disabled(model.currentHTML == nil || model.isGeneratingHere)
                Button("Apply Open Comments") { model.applyComments() }
                    .disabled(model.openComments.isEmpty || model.isGenerating)
                Button("Measure") { model.measuring.toggle() }
                    .keyboardShortcut("m", modifiers: [.command, .option])
                    .disabled(model.currentHTML == nil)
                Button(model.showCode ? "Save Code as Version" : "Save Direct Edits as Version") { if model.showCode { model.saveCode() } else { model.saveDirectEdits() } }
                    .keyboardShortcut("s")
                    .disabled(model.showCode ? !model.codeIsDirty || model.isGeneratingHere : !model.hasDirectEdits)
                Button("Discard Direct Edits") { model.discardDirectEdits() }
                    .disabled(!model.hasDirectEdits)
                Button(model.showCode ? "Show Design" : "Show Code") { model.toggleCode() }
                    .keyboardShortcut("u", modifiers: [.command, .option])
                    .disabled(model.currentHTML == nil)
                Button("Reload Preview") { model.reloadToken += 1 }
                    .keyboardShortcut("r")
                Divider()
                Button("Previous Version") { if let v = model.viewing { model.show(version: v - 1) } }
                    .keyboardShortcut("[", modifiers: .command)
                Button("Next Version") { if let v = model.viewing { model.show(version: v + 1) } }
                    .keyboardShortcut("]", modifiers: .command)
                Divider()
                Button("Polish Design") { model.polish() }
                    .keyboardShortcut("p", modifiers: [.command, .option])
                    .disabled(model.currentHTML == nil || model.isGenerating)
                Button("Stop Generating") { model.stop() }
                    .keyboardShortcut(".", modifiers: .command)
                    .disabled(!model.isGenerating)
                Divider()
                Button(model.project?.isArchived == true ? "Move Out of Archive" : "Archive Design") {
                    if let p = model.project { model.setArchived(p.id, !p.isArchived) }
                }
                .disabled(model.project == nil)
                Divider()
                Button("Export…") { model.exportMenuOpen = true }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                    .disabled(model.currentHTML == nil)
                Menu("Export As") {
                    if let type = model.project?.type {
                        ForEach(ExportFormat.groups, id: \.name) { group in
                            let formats = group.formats.filter { $0.isAvailable(for: type) }
                            if !formats.isEmpty {
                                Menu(group.name) {
                                    ForEach(formats) { f in Button(f.title + (f == .claudeCode || f.isElement ? "" : "…")) { model.export(f) } }
                                }
                            }
                        }
                        Button(ExportFormat.share.title) { model.export(.share) }
                    }
                }
                .disabled(model.currentHTML == nil || model.exporting != nil)
                Button("Open in Browser") { model.openInBrowser() }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
                    .disabled(model.currentHTML == nil)
            }
            CommandGroup(before: .help) {
                Button("Welcome to Design Studio") { model.showWelcome = true }
                Divider()
            }
            CommandMenu("Slides") {
                Button("Present") { model.presentDeck() }
                    .keyboardShortcut(.return, modifiers: [.command, .option])
                    .disabled(!model.isDeck || model.currentHTML == nil)
                Button("Present from Start") { model.presentDeck(fromStart: true) }
                    .keyboardShortcut(.return, modifiers: [.command, .option, .shift])
                    .disabled(!model.isDeck || model.currentHTML == nil)
                Divider()
                Button("Previous Slide") { model.goToSlide(model.deckSlide - 1) }
                    .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                    .disabled(!model.isDeck || model.deckSlide == 0)
                Button("Next Slide") { model.goToSlide(model.deckSlide + 1) }
                    .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                    .disabled(!model.isDeck || model.deckSlide >= model.deckSlides.count - 1)
                Toggle("Show Speaker Notes", isOn: Binding(get: { model.showSlideNotes }, set: { model.showSlideNotes = $0 }))
                    .disabled(!model.isDeck)
                Divider()
                Button("Export PDF…") { model.export(.pdf) }
                    .disabled(!model.isDeck || model.currentHTML == nil || model.exporting != nil)
                Button("Export PowerPoint…") { model.export(.pptxEditable) }
                    .disabled(!model.isDeck || model.currentHTML == nil || model.exporting != nil)
                Button("Export Images…") { model.export(.png) }
                    .disabled(!model.isDeck || model.currentHTML == nil || model.exporting != nil)
            }
        }

        Window("About Design Studio", id: "about") {
            AboutView()
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)

        Settings {
            SettingsView().environment(model)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        Export.warmUp()
        Task.detached(priority: .utility) { _ = UserProfile.picture; _ = ClaudeRunner.findBinary() }
#if DEBUG
        if CommandLine.arguments.contains("--selftest") { runSelfTest(); return }
        if CommandLine.arguments.contains("--rendertest") { runRenderTest(); return }
        if CommandLine.arguments.contains("--agenttest") { NSApp.setActivationPolicy(.accessory); runAgentTest(); return }
        if CommandLine.arguments.contains("--seltest") { NSApp.setActivationPolicy(.accessory); runSelectTest(); return }
        if CommandLine.arguments.contains("--printtest") { NSApp.setActivationPolicy(.accessory); runPrintTest(); return }
        if CommandLine.arguments.contains("--exporttest") {
            NSApp.setActivationPolicy(.accessory)
            let args = CommandLine.arguments
            ExportTest.run(dir: URL(fileURLWithPath: args.drop { $0 != "--exporttest" }.dropFirst().first ?? NSTemporaryDirectory() + "export-test"))
            return
        }
        if CommandLine.arguments.contains("--settingstest") { NSApp.setActivationPolicy(.accessory); SettingsTest.run(); return }
        if CommandLine.arguments.contains("--sitetest") { NSApp.setActivationPolicy(.accessory); SiteTest.run(); return }
        if CommandLine.arguments.contains("--quittest") { NSApp.setActivationPolicy(.regular); runQuitTest(); return }
        if CommandLine.arguments.contains("--closetest") { NSApp.setActivationPolicy(.regular); runCloseTest(); return }
        if CommandLine.arguments.contains("--welcometest") {
            NSApp.setActivationPolicy(.accessory)
            OnboardingTest.run(dir: URL(fileURLWithPath: CommandLine.arguments.drop { $0 != "--welcometest" }.dropFirst().first ?? NSTemporaryDirectory() + "welcome-test"))
            return
        }
        if let i = CommandLine.arguments.firstIndex(of: "--offlinetest"), CommandLine.arguments.count > i + 2 { NSApp.setActivationPolicy(.accessory); OfflineBundleTest.run(src: CommandLine.arguments[i + 1], out: CommandLine.arguments[i + 2]); return }
        if CommandLine.arguments.contains("--storetest") { NSApp.setActivationPolicy(.accessory); StoreTest.run(); return }
        if CommandLine.arguments.contains("--synctest") { NSApp.setActivationPolicy(.accessory); SyncTest.run(); return }
        if CommandLine.arguments.contains("--decktest") { NSApp.setActivationPolicy(.accessory); runDeckTest(); return }
        if CommandLine.arguments.contains("--hovertest") { NSApp.setActivationPolicy(.accessory); runHoverTest(); return }
        if CommandLine.arguments.contains("--windowtest") { runWindowTest() }
#endif
        NSApp.setActivationPolicy(.regular)
        applyTheme()
        OneAuthAccount.shared.start()   // refresh the signed-in account now and every 6 hours
        NSApp.activate(ignoringOtherApps: true)
    }

#if DEBUG
    /// `Design Studio --hovertest`: shows a page through the Library's hover preview in a hidden window and checks it
    /// renders at the full 1280 px viewport, becomes ready, and is unloaded when the preview goes away.
    private func runHoverTest() {
        setvbuf(stdout, nil, _IONBF, 0)
        MainActor.assumeIsolated {
            let html = "<!doctype html><title>hover-ok</title><body style='margin:0;background:#c0392b'><h1 style='color:#fff;font:700 80px system-ui'>Hover preview</h1>"
            let win = OffscreenWindow(contentRect: NSRect(x: -30000, y: -30000, width: 320, height: 200), styleMask: .borderless, backing: .buffered, defer: false)
            win.isReleasedWhenClosed = false
            let web = HoverPreviewHost.shared.web
            Task { @MainActor in
                // 1) through the same view the Library card uses, at card size
                let t0 = Date()
                win.contentView = NSHostingView(rootView: HoverLivePreview(html: html).frame(width: 320, height: 200))
                win.orderBack(nil)
                var title = ""
                while title != "hover-ok" && Date().timeIntervalSince(t0) < 8 {
                    try? await Task.sleep(for: .milliseconds(50))
                    title = (try? await web.evaluateJavaScript("document.title") as? String) ?? ""
                }
                let size = (try? await web.evaluateJavaScript("window.innerWidth + 'x' + window.innerHeight") as? String) ?? "?"
                let cfg = WKSnapshotConfiguration(); cfg.snapshotWidth = 64
                let img = try? await web.takeSnapshot(configuration: cfg)
                var red = false
                if let t = img?.tiffRepresentation, let rep = NSBitmapImageRep(data: t), let c = rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh - 4)?.usingColorSpace(.sRGB) {
                    red = c.redComponent > 0.6 && c.greenComponent < 0.4
                }
                let loaded = title == "hover-ok"
                print("1) loaded in card view after \(Int(Date().timeIntervalSince(t0) * 1000)) ms: \(loaded) | viewport \(size) | page pixels render: \(red)")

                // 2) the card goes away: the preview must unload and detach
                win.contentView = NSView()
                try? await Task.sleep(for: .milliseconds(600))
                let after = (try? await web.evaluateJavaScript("document.title") as? String) ?? "?"
                print("2) after removal: attached=\(web.superview != nil), title='\(after)' (empty = unloaded)")

                // 3) the readiness callback (this is what starts the fade-in)
                var ready = false
                let t1 = Date()
                HoverPreviewHost.shared.load(html, dark: false) { ready = true }
                while !ready && Date().timeIntervalSince(t1) < 8 { try? await Task.sleep(for: .milliseconds(50)) }
                print("3) ready callback fired after \(Int(Date().timeIntervalSince(t1) * 1000)) ms: \(ready)")

                // 4) a newer load cancels the older one's callback
                var staleFired = false
                HoverPreviewHost.shared.load(html, dark: false) { staleFired = true }
                HoverPreviewHost.shared.unload()
                try? await Task.sleep(for: .seconds(1.5))
                print("4) cancelled load did not fire: \(!staleFired)")

                // 5) a motion design: stage size is read, the player fits it to a viewport of its own shape, and it plays
                let motionHTML = "<!doctype html><title>motion-ok</title><section class='stage' data-width='1080' data-height='1920' data-duration='4' style='background:#2c3e50'><div class='box' style='width:200px;height:200px;background:#e67e22;animation:slide 4s linear infinite'></div></section><style>@keyframes slide{from{transform:translateX(0)}to{transform:translateX(600px)}}</style>"
                let stage = Motion.stageSize(of: motionHTML)
                let vp = CGSize(width: 1080, height: 1920)
                var mready = false
                // a page only animates in a window that is on screen: use a tiny, almost transparent one
                let live = NSWindow(contentRect: NSRect(x: 4, y: 4, width: 48, height: 48), styleMask: .borderless, backing: .buffered, defer: false)
                live.isReleasedWhenClosed = false; live.alphaValue = 0.02; live.ignoresMouseEvents = true; live.level = .floating
                let box = NSView(frame: NSRect(x: 0, y: 0, width: 48, height: 48)); box.wantsLayer = true; box.layer?.masksToBounds = true
                web.removeFromSuperview(); web.frame = NSRect(origin: .zero, size: vp); box.addSubview(web)
                live.contentView = box; live.orderFrontRegardless()
                HoverPreviewHost.shared.load(Motion.wrap(motionHTML, mode: .player(native: true)), dark: false) { mready = true }
                let t2 = Date()
                while !mready && Date().timeIntervalSince(t2) < 8 { try? await Task.sleep(for: .milliseconds(50)) }
                let scale = (try? await web.evaluateJavaScript("getComputedStyle(document.documentElement).getPropertyValue('--ds-scale')") as? String) ?? "?"
                let t_a = (try? await web.evaluateJavaScript("document.getAnimations()[0] ? document.getAnimations()[0].currentTime : -1") as? Double) ?? -1
                try? await Task.sleep(for: .milliseconds(700))
                let t_b = (try? await web.evaluateJavaScript("document.getAnimations()[0] ? document.getAnimations()[0].currentTime : -1") as? Double) ?? -1
                let playing = t_b > t_a + 200 || (t_b >= 0 && t_b < t_a)   // advancing (or just looped)
                print("5) motion stage read as \(Int(stage.width))x\(Int(stage.height)) | player scale at its own viewport: \(scale) | animation playing: \(playing) (\(Int(t_a)) -> \(Int(t_b)) ms)")
                HoverPreviewHost.shared.unload(); live.orderOut(nil)
                let motionOK = stage == CGSize(width: 1080, height: 1920) && Double(scale.trimmingCharacters(in: .whitespaces)).map { abs($0 - 1) < 0.01 } == true && playing
                exit(loaded && red && size == "1280x800" && after.isEmpty && ready && !staleFired && motionOK ? 0 : 1)
            }
        }
    }

    /// `Design Studio --windowtest`: launches normally, then closes the app's REAL window while a run is pretended, and
    /// prints what happened (the window's delegate, whether it stayed open).
    private func runWindowTest() {
        setvbuf(stdout, nil, _IONBF, 0)   // show progress even if the test has to be killed
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            MainActor.assumeIsolated {
                for x in NSApp.windows { print("window '\(x.title)' visible=\(x.isVisible) delegate=\(String(describing: x.delegate.map { type(of: $0) })) class=\(type(of: x))") }
                guard let w = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) else { print("no main window"); exit(2) }
                guard let m = AppModel.shared else { print("AppModel.shared is nil"); exit(2) }
                m.runs["x"] = LiveRun(pid: "x")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { NSApp.stopModal(withCode: .alertFirstButtonReturn) }
                guard let red = w.standardWindowButton(.closeButton) else { print("no close button"); exit(2) }
                print("close button: target=\(String(describing: red.target.map { type(of: $0) })) action=\(String(describing: red.action))")
                red.performClick(nil)   // what clicking the red button does
                print("after clicking the red button with a run pretended: window visible = \(w.isVisible)")
                // and with nothing running it must close
                m.runs = [:]
                red.performClick(nil)
                print("after clicking it again with nothing running: window visible = \(w.isVisible)")
                // window is gone and Claude is "working": a quit starts, the user answers Keep Working -> the window must return
                m.runs["x"] = LiveRun(pid: "x"); m.quitApproved = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { NSApp.stopModal(withCode: .alertFirstButtonReturn) }
                NSApp.terminate(nil)
                print("app still running after Cmd+Q + Keep Working")
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    let back = NSApp.windows.filter { $0.isVisible && $0.canBecomeMain && $0.styleMask.contains(.titled) }
                    print("window brought back: \(!back.isEmpty) (\(back.map { $0.title }))")
                    exit(0)
                }
            }
        }
    }

    /// `Design Studio --closetest`: closes a window that has the close guard, first while Claude is "working" (answering
    /// Keep Working), then while idle, and prints whether the window stayed open / closed and the original delegate still hears of it.
    private func runCloseTest() {
        MainActor.assumeIsolated {
            final class Original: NSObject, NSWindowDelegate { var willClose = false; func windowWillClose(_ n: Notification) { willClose = true } }
            let m = AppModel(); AppModel.shared = m
            var p = Project.new(name: "Mood App Product Sheet"); p.id = "a"
            m.projects = [p]; m.runs["a"] = LiveRun(pid: "a")
            let original = Original()
            let w = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 400, height: 300), styleMask: [.titled, .closable], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.delegate = original
            w.makeKeyAndOrderFront(nil)
            let guardRef = CloseGuard.install(on: w)
            _ = guardRef
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { NSApp.stopModal(withCode: .alertFirstButtonReturn) }   // "Keep Working"
            for x in NSApp.windows where x !== w { x.orderOut(nil) }   // the app's own window is open in a test run: make ours the last one
            w.performClose(nil)
            print("1) busy, Keep Working -> window still open: \(w.isVisible)")
            m.runs = [:]
            w.performClose(nil)
            print("2) idle -> window closed: \(!w.isVisible), original delegate still notified: \(original.willClose)")
            // 3) busy again, answer "Quit and Abort": the window closes, and the quit that follows doesn't ask again
            let w2 = NSWindow(contentRect: NSRect(x: 220, y: 220, width: 400, height: 300), styleMask: [.titled, .closable], backing: .buffered, defer: false)
            w2.isReleasedWhenClosed = false; w2.makeKeyAndOrderFront(nil)
            let guard2 = CloseGuard.install(on: w2); _ = guard2
            m.runs["a"] = LiveRun(pid: "a"); m.quitApproved = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { NSApp.stopModal(withCode: .alertSecondButtonReturn) }
            w2.performClose(nil)
            let askedAgain = !m.confirmQuitWhileBusy()   // would block on a dialog if it asked; returns immediately when approved
            print("3) busy, Quit and Abort -> window closed: \(!w2.isVisible), quit not asked again: \(!askedAgain)")
            exit(w.isVisible || w2.isVisible || askedAgain ? 1 : 0)
        }
    }

    /// `Design Studio --quittest <out.png>`: pretends a design is being worked on and an export is running, shows the real
    /// "still busy" dialog, saves a picture of it and answers "Keep Working".
    private func runQuitTest() {
        MainActor.assumeIsolated {
        let out = CommandLine.arguments.drop { $0 != "--quittest" }.dropFirst().first ?? "/tmp/quit-dialog.png"
        let m = AppModel()
        var a = Project.new(name: "Mood App Product Sheet"), b = Project.new(name: "Glassy Spark Icon")
        a.id = "a"; b.id = "b"
        m.projects = [a, b]
        m.runs["a"] = LiveRun(pid: "a"); m.runs["b"] = LiveRun(pid: "b")
        m.exports["a"] = "Exporting…"
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            if let w = NSApp.modalWindow {
                let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                p.arguments = ["-x", "-o", "-l", String(w.windowNumber), out]
                try? p.run(); p.waitUntilExit()
                func texts(_ v: NSView) -> [String] {
                    (v as? NSTextField).map { [$0.stringValue] }.map { $0.filter { !$0.isEmpty } }.map { $0 } ?? v.subviews.flatMap(texts)
                }
                func buttons(_ v: NSView) -> [String] { (v as? NSButton).map { [$0.title] } ?? v.subviews.flatMap(buttons) }
                if let c = w.contentView { print("TEXT:", texts(c)); print("BUTTONS:", buttons(c)) }
            } else { print("no dialog") }
            NSApp.stopModal(withCode: .alertFirstButtonReturn)
        }
        let quit = m.confirmQuitWhileBusy()
        print("quit allowed: \(quit)")
        exit(quit ? 1 : 0)
            }
    }

    /// `Design Studio --selftest [model] [effort]`: runs one generation through the real runner and prints progress.
    private func runSelfTest() {
        let args = CommandLine.arguments.drop { $0 != "--selftest" }.dropFirst()
        let model = args.first ?? "claude-haiku-5-5", effort = args.dropFirst().first ?? "low"
        let start = Date()
        func log(_ s: String) { print(String(format: "%6.1fs ", Date().timeIntervalSince(start)) + s); fflush(stdout) }
        Task.detached {
            let content: [[String: Any]] = [["type": "text", "text": "<request>\nA minimal analog clock with Apple-style numerals\n</request>\n\n<reminder>This is a new design: first Write plan.md with every step unticked, then do the work, ticking each step with an Edit right after you've done it, then reply.</reminder>"]]
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ds-selftest-\(UUID().uuidString.prefix(8))")
            try? Workspace.prepare(dir, for: nil)
            var reply = "", events = 0, phase = ""
            do {
                for try await ev in ClaudeRunner().run(system: Prompting.system(designSystem: nil), model: model, effort: effort,
                                                       content: content, workspace: dir) {
                    events += 1
                    switch ev {
                    case .thinkingStarted: log("thinking…")
                    case .text:
                        if phase != "text" { phase = "text"; log("replying…") }
                    case .reply(let t): reply = t
                    case .finished(let s, let m): log("finished stop=\(s ?? "nil") model=\(m ?? "nil")")
                    case .usage(let u): log("usage in=\(u.input) out=\(u.output) cacheRead=\(u.cacheRead) total=\(u.total)")
                    case .limits(let l): log("limits session=\(l.session?.utilization ?? -1) week=\(l.week?.utilization ?? -1)")
                    case .toolUse(let t): log("tool \(t)")
                    case .toolFailed(let t): log("tool failed \(t)")
                    case .fileWriting(let n, let p): if phase != "write" { phase = "write"; log("writing \(n)… (\(p.count) chars so far)") }
                    case .fileChanged(let f): log("changed \(f)"); phase = ""
                    case .session(let id): log("session \(id)")
                    case .planChanged(let items): log("plan \(items.map { ($0.done ? "[x] " : "[ ] ") + $0.text })")
                    case .steered(let t, _): log("steered \(t)")
                    case .context(let u, let w): log("context \(u)/\(w)")
                    case .compacted(let b, let a): log("compacted \(b) → \(a)")
                    case .toolResult(let r): if let a = r.added { log("result +\(a) −\(r.removed ?? 0)") }
                    case .permission(let r): log("permission \(r.kind)")
                    case .workspaceChanged: log("workspace changed")
                    case .thinking, .liveTokens, .toolStarted, .toolCall: break
                    }
                }
                let html = Workspace.collect(dir, base: nil)?.html ?? ""
                try? FileManager.default.removeItem(at: dir)
                log("OK events=\(events) html=\(html.count) reply=\(reply.prefix(120))")
                exit(html.count > 100 ? 0 : 2)
            } catch {
                log("ERROR \(error.localizedDescription)"); exit(1)
            }
        }
    }
    /// `Design Studio --seltest`: opens the real window offscreen, selects the biggest designs one by one and prints how long
    /// the main thread was blocked (the longest gap between 5 ms heartbeats) while each one loaded.
    @MainActor private func runSelectTest() {
        let m = AppModel()
        let host = NSHostingView(rootView: ContentView().environment(m).tint(Color.appAccent))
        let win = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: 1500, height: 900),
                           styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.contentView = host
        win.orderBack(nil)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            let ids = m.projects.sorted { ($0.versions.last?.html.count ?? 0) + $0.messages.count * 2000 > ($1.versions.last?.html.count ?? 0) + $1.messages.count * 2000 }.prefix(4).map(\.id)
            for id in ids {
                var worst = 0.0, last = Date()
                let timer = Timer.scheduledTimer(withTimeInterval: 0.005, repeats: true) { _ in
                    let now = Date(); worst = max(worst, now.timeIntervalSince(last)); last = now
                }
                let t0 = Date()
                m.select(id)
                let sel = Date().timeIntervalSince(t0)
                try? await Task.sleep(for: .seconds(3))
                timer.invalidate()
                let name = m.projects.first { $0.id == id }?.name ?? id
                print(String(format: "%-32@ select() %.0f ms · worst main-thread stall %.0f ms", name as NSString, sel * 1000, worst * 1000)); fflush(stdout)
                m.select(nil)
                try? await Task.sleep(for: .seconds(1))
            }
            exit(0)
        }
    }

    /// `Design Studio --printtest <page.html> <out.pdf>`: exports a document or flyer page as PDF and prints the page sizes.
    @MainActor private func runPrintTest() {
        let args = Array(CommandLine.arguments.drop { $0 != "--printtest" }.dropFirst())
        guard args.count >= 2, let html = try? String(contentsOfFile: args[0], encoding: .utf8) else { print("usage: --printtest in.html out.pdf"); exit(2) }
        Task { @MainActor in
            do {
                try await PrintRenderer.exportPDF(html, title: "Test", to: URL(fileURLWithPath: args[1])) { _, _ in }
                let doc = PDFDocument(url: URL(fileURLWithPath: args[1]))
                for i in 0..<(doc?.pageCount ?? 0) {
                    let b = doc!.page(at: i)!.bounds(for: .mediaBox)
                    print("page \(i + 1): \(Int(b.width)) × \(Int(b.height)) pt")
                }
                exit(0)
            } catch { print("failed: \(error.localizedDescription)"); exit(1) }
        }
    }

    /// `Design Studio --rendertest <file.png>`: renders the chat transcript views with sample data (dark mode).
    @MainActor private func runRenderTest() {
        let out = CommandLine.arguments.drop { $0 != "--rendertest" }.dropFirst().first ?? "/tmp/transcript.png"
        let old = "<h1 class=\"hero\">Fresh lemonade</h1>\n<p>Made every morning.</p>\n<footer>Open daily</footer>"
        let new = "<h1 class=\"hero\">Fresh Squeezed <span>Daily</span></h1>\n<p>Made every morning.</p>\n<footer>Open Saturdays</footer>"
        let hunks = LineDiff.hunks(old: old, new: new)
        let st = LineDiff.stats(hunks)
        var steps = [
            AgentStep(id: "1", kind: .thinking, text: "The stand is small and local, so warm but not twee…"),
            AgentStep(id: "2", kind: .tool, tool: "Plan", title: "Made a plan", added: 3),
            AgentStep(id: "3", kind: .tool, tool: "Read", title: "Read SKILL.md", detail: "landing-page", output: "---\nname: landing-page\n---\n# Landing page"),
            AgentStep(id: "4", kind: .text, text: "Starting from the seed, with a citrus palette."),
            AgentStep(id: "5", kind: .tool, tool: "Write", title: "Wrote index.html", added: 162),
            AgentStep(id: "6", kind: .tool, tool: "Edit", title: "Edited index.html", output: "String to replace not found in file.", failed: true),
            AgentStep(id: "7", kind: .tool, tool: "Edit", title: "Edited index.html", hunks: hunks, added: st.added, removed: st.removed),
            AgentStep(id: "8", kind: .tool, tool: "Grep", title: "Searched for “--accent”", detail: "in src", running: true),
        ]
        steps[6].hunks = hunks
        let plan = [PlanItem(text: "Build the hero and menu", done: true), PlanItem(text: "Add opening hours", done: false), PlanItem(text: "Check mobile layout", done: false)]
        let msg = ChatMessage(role: "assistant", text: "", at: 0, steps: steps, plan: plan, duration: 74)
        let view = VStack(alignment: .leading, spacing: 14) {
            TodoCard(items: plan, live: true)
            Text(WorkSummaryLabel.text(msg)).font(.system(size: 11.5)).foregroundStyle(.secondary)
            TranscriptView(steps: steps, live: true)
            DiffLines(hunks: hunks).padding(8).background(Color.black.opacity(0.14), in: RoundedRectangle(cornerRadius: 7))
            TerminalBlock(command: "npm install tailwindcss", output: "added 42 packages in 3s\n\n7 packages are looking for funding", running: false, failed: false, ms: 3200)
            TerminalBlock(command: "node build.js", output: nil, running: true)
            PermissionCard(request: PermissionRequest(id: "x", kind: .tool(.init(tool: "Write", title: "Write a file", detail: "/Users/me/Desktop/notes.txt",
                                                                                 reason: "Path is outside allowed working directories", rules: ["Edit(//Users/me/Desktop/**)"], updates: nil)), input: Data()))
                .environment(AppModel())
        }
        .padding(16).frame(width: 380).background(Color(nsColor: .windowBackgroundColor))
        .environment(\.colorScheme, .dark)
        let r = ImageRenderer(content: view); r.scale = 2
        if let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: NSBitmapImageRep.FileType.png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: out)); print("wrote \(out)")
        }
        exit(0)
    }

    /// `Design Studio --agenttest [model]`: drives a throwaway design through the real AppModel (new design,
    /// follow-up, direct code edit, going back to an older version, a question) and prints how the files and
    /// Claude sessions behave. Deletes the design afterwards and restores the model settings.
    private func runAgentTest() {
        let args = CommandLine.arguments.drop { $0 != "--agenttest" }.dropFirst()
        let testModel = args.first ?? "claude-haiku-5-5"
        let start = Date()
        func log(_ s: String) { print(String(format: "%6.1fs ", Date().timeIntervalSince(start)) + s); fflush(stdout) }
        Task { @MainActor in
            let d = UserDefaults.standard
            let saved = ["model", "effort", "variationCount", "verifyMode", "reviewDirections", "planFirst"].map { ($0, d.object(forKey: $0)) }
            let m = AppModel()
            m.model = testModel; m.effort = "low"; m.variationCount = 1
            d.set("new", forKey: "verifyMode")
            var failures = 0
            @MainActor func check(_ ok: Bool, _ what: String) { log((ok ? "PASS " : "FAIL ") + what); if !ok { failures += 1 } }
            // Waits until every design's run has finished. Questions nobody expected get the first option, plans
            // and network requests are approved (and logged), so a run never waits forever.
            @MainActor func idle() async {
                try? await Task.sleep(for: .milliseconds(300))
                while !m.runs.isEmpty || m.directionPlan != nil {
                    for run in m.runs.values {
                        for req in run.prompts {
                            log("   (auto-answering \(req.kind))")
                            switch req.kind {
                            case .questions(let qs): run.runner?.answer(req, .answers(Dictionary(qs.map { ($0.question, $0.options.first?.label ?? "Yes") }, uniquingKeysWith: { a, _ in a })))
                            case .plan, .network, .tool: run.runner?.answer(req, .approve)
                            }
                            run.prompts.removeAll { $0.id == req.id }
                        }
                    }
                    try? await Task.sleep(for: .milliseconds(300))
                }
            }
            @MainActor func waitForPrompt(_ timeout: Double = 240) async -> PermissionRequest? {
                let t0 = Date()
                while Date().timeIntervalSince(t0) < timeout {
                    if let r = m.prompts.first { return r }
                    if m.runs.isEmpty { return nil }
                    try? await Task.sleep(for: .milliseconds(200))
                }
                return nil
            }
            @MainActor func dump(_ label: String) {
                guard let p = m.project else { return }
                log("— \(label): \(p.versions.count) versions")
                for v in p.versions {
                    log("   v\(v.number ?? 0) session=\(v.session?.prefix(8) ?? "nil") fromSession=\(v.fromSession ?? false) pages=\(Workspace.pages(of: v).map(\.name)) \(v.prompt.prefix(50))")
                }
                if let last = p.messages.last { log("   last message (\(last.role)): \(last.text.prefix(140)) files=\(last.files ?? [])") }
                if let e = m.error { log("   error: \(e)") }
            }
            func plain(_ h: String?) -> String {
                (h ?? "").replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                    .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            }
            func transcriptContains(_ session: String, _ needle: String) -> Bool {
                let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")
                for dir in (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] {
                    if let t = try? String(contentsOf: dir.appendingPathComponent("\(session).jsonl"), encoding: .utf8) { return t.contains(needle) }
                }
                return false
            }

            @MainActor func parity() async {
                // The diff when Claude Code sends no patch: worked out from the Edit itself, at the right line.
                let tmpFile = FileManager.default.temporaryDirectory.appendingPathComponent("ds-diff-\(UUID().uuidString.prefix(6)).css")
                try? "a { color: red; }\nb { color: navy; }\nc { color: green; }\n".write(to: tmpFile, atomically: true, encoding: .utf8)
                let fb = ClaudeRunner.fallbackDiff(call: ("Edit", tmpFile.path, nil), edit: ("b { color: blue; }", "b { color: navy; }", nil), original: nil) ?? []
                check(fb.first?.newStart == 2 && fb.flatMap(\.lines) == ["-b { color: blue; }", "+b { color: navy; }"], "diff: an Edit without a patch still gets its diff, at the right line")
                let fw = ClaudeRunner.fallbackDiff(call: ("Write", tmpFile.path, nil), edit: (nil, "a { color: red; }\n", "a { color: red; }\nb { color: blue; }\n"), original: nil) ?? []
                check(LineDiff.stats(fw).removed == 1, "diff: a Write over a file without a patch gets its diff")
                try? FileManager.default.removeItem(at: tmpFile)

                // Reverting single changes: the hunks of a diff undo cleanly, in any combination; an edited file is refused.
                let orig = (1...30).map { "line \($0)" }.joined(separator: "\n")
                var edited = orig.components(separatedBy: "\n")
                edited[2] = "line 3 changed"; edited.remove(at: 14); edited.insert("brand new", at: 25)
                let editedText = edited.joined(separator: "\n")
                let hs = LineDiff.hunks(old: orig, new: editedText)
                check(hs.count == 3, "review: three separate changes make three hunks (\(hs.count))")
                check(LineDiff.revert(hs, in: editedText) == orig, "review: reverting every hunk gives back the original")
                check(LineDiff.revert([hs[1]], in: editedText) == edited.enumerated().map { $0.offset == 14 ? "line 15\n" + $0.element : $0.element }.joined(separator: "\n"),
                      "review: reverting one hunk leaves the others")
                check(LineDiff.revert(hs, in: editedText.replacingOccurrences(of: "brand new", with: "something else")) == nil, "review: a file edited since is refused")
                let longOut = String(repeating: "x", count: 30000)
                check(Transcript.clip(longOut, 8000).count < 8100 && Transcript.clip("short", 8000) == "short", "terminal: long output is cut in the middle")

                // 8. Claude Code parity: any files (shared CSS, assets), Bash, CLAUDE.md, questions, plan mode, parallel designs.
                d.set("off", forKey: "verifyMode")
                m.newType = .prototype
                m.homeDraft = "A one-section page for a bike repair shop called Spoke & Chain. Put ALL the CSS in a separate styles.css linked from index.html (no <style> in the page). Use a Bash command to create assets/dot.svg (a small green circle SVG) and show it on the page with <img src=\"assets/dot.svg\">. Keep it short. Don't ask me anything."
                m.createFromHome()
                let fid = m.selectedID ?? ""
                await idle(); dump("after files design")
                let fv = m.project?.versions.last
                let paths = (fv?.files ?? []).map(\.path)
                log("   files: \(paths)")
                check(paths.contains("styles.css"), "files: the shared stylesheet is saved with the version")
                check(paths.contains("assets/dot.svg"), "files: the asset in a subfolder is saved with the version")
                check(m.project?.messages.last(where: { $0.role == "assistant" })?.steps?.contains { $0.tool == "Bash" && $0.failed != true } == true, "bash: the transcript shows a command that ran")
                check(m.terminalRuns.contains { $0.step.command?.isEmpty == false && $0.step.ms != nil }, "terminal: the Terminal log has the command and how long it took")
                let rendered = fv.map { m.render($0) } ?? ""
                check(rendered.contains("data-file=\"styles.css\"") && rendered.contains("data:image/svg+xml"), "files: the preview inlines the stylesheet and the image")
                // A CSS edit: the transcript has its diff, the new version has the new stylesheet.
                m.show(version: (m.project?.versions.count ?? 1) - 1)
                m.generate("In styles.css, change the page background colour to exactly #fdf6e3 (use Edit). Don't ask me anything.")
                await idle(); dump("after a css edit")
                let cssEdit = m.project?.messages.last?.steps?.first { $0.tool == "Edit" && $0.title.contains("styles.css") }
                check(cssEdit?.hunks?.isEmpty == false && (cssEdit?.added ?? 0) > 0, "diff: the stylesheet edit shows its diff")
                check(m.project?.versions.last?.files?.first { $0.path == "styles.css" }?.text?.lowercased().contains("#fdf6e3") == true, "files: the edited stylesheet is the new version's")
                check(m.project?.messages.last?.files?.contains("styles.css") == true, "files: the reply lists the changed stylesheet")
                // Review: undo the stylesheet change on its own (a new version), Claude is told about it afterwards.
                if let p = m.project, p.versions.count >= 2 {
                    let oldV = p.versions[p.versions.count - 2], newV = p.versions[p.versions.count - 1]
                    let hunks = LineDiff.hunks(old: Workspace.text(of: oldV, "styles.css"), new: Workspace.text(of: newV, "styles.css"))
                    let n0 = p.versions.count
                    check(m.revertHunks(["styles.css": hunks], in: newV), "review: reverting the stylesheet change worked")
                    let after = m.project?.versions.last
                    check((m.project?.versions.count ?? 0) == n0 + 1 && Workspace.text(of: after, "styles.css") == Workspace.text(of: oldV, "styles.css"),
                          "review: the revert is one new version with the old stylesheet")
                    check(after?.fromSession != true && after?.session == newV.session, "review: the revert leaves Claude's conversation behind (it is told)")
                }
                // CLAUDE.md is the design's memory, read by a brand-new conversation.
                if var p = m.project, let i = p.versions.indices.last {
                    var files = p.versions[i].files ?? []
                    files.append(DesignFile(path: "CLAUDE.md", text: "# Notes\nThe shop's dog is called Biscuit.\n"))
                    p.versions[i].files = files
                    m.persist(p); m.show(version: i)
                }
                m.startNewConversation()
                m.generate("Question only, don't change anything: what is the shop's dog called? Answer in a few words.")
                await idle(); dump("after a CLAUDE.md question")
                check(m.project?.messages.last?.text.contains("Biscuit") == true, "CLAUDE.md: a new conversation knows the design's memory")
                // Claude asks; the answer reaches it.
                m.show(version: (m.project?.versions.count ?? 1) - 1)
                m.generate("Before changing anything, use the AskUserQuestion tool to ask me which button label I want: \"Book a repair\" or \"Get a quote\". Then add one button with exactly the label I chose.")
                if let q = await waitForPrompt(), case .questions(let qs) = q.kind {
                    check(qs.first?.options.contains { $0.label.contains("quote") } == true, "questions: Claude's question reached the app with its options")
                    m.answerPrompt(q, .answers([qs[0].question: qs[0].options.first { $0.label.contains("quote") }?.label ?? "Get a quote"]))
                } else { check(false, "questions: Claude's question reached the app with its options") }
                await idle(); dump("after a question")
                let quotesBefore = plain(m.project.map { $0.versions[max(0, $0.versions.count - 2)].html }).components(separatedBy: "Get a quote").count
                check(plain(m.project?.versions.last?.html).components(separatedBy: "Get a quote").count > quotesBefore, "questions: Claude used the answer")
                // Tool permissions: a write outside the design's folder asks first; "Always allow" is remembered for the design.
                let permFile1 = "/tmp/ds-perm-\(UUID().uuidString.prefix(6)).txt", permFile2 = "/tmp/ds-perm-\(UUID().uuidString.prefix(6)).txt"
                m.show(version: (m.project?.versions.count ?? 1) - 1)
                m.generate("Use the Write tool to create the file \(permFile1) containing the word hello. Don't change the design. Don't ask me anything.")
                if let q = await waitForPrompt(), case .tool(let ask) = q.kind {
                    check(ask.tool == "Write" && ask.detail?.contains(permFile1) == true && !ask.rules.isEmpty, "permissions: a write outside the folder asks, with the path and a rule (\(ask.rules))")
                    log("   first prompt: updates=\(ask.updates.flatMap { String(data: $0, encoding: .utf8) } ?? "nil") reason=\(ask.reason ?? "nil")")
                    m.answerPrompt(q, .approveAlways)
                } else { check(false, "permissions: a write outside the folder asks, with the path and a rule") }
                await idle(); dump("after an always-allowed write")
                check(FileManager.default.fileExists(atPath: permFile1), "permissions: after Allow, the write went through")
                check(m.project?.allowedRules?.isEmpty == false, "permissions: Always allow is remembered for the design (\(m.project?.allowedRules ?? []))")
                m.show(version: (m.project?.versions.count ?? 1) - 1)
                m.generate("Use the Write tool to create the file \(permFile2) containing the word hello. Don't change the design. Don't ask me anything.")
                let again = await waitForPrompt(60)
                check(again == nil, "permissions: the same kind of write isn't asked about again")
                if let again { log("   second prompt: \(again.kind) input=\(String(data: again.input, encoding: .utf8) ?? "")"); m.answerPrompt(again, .deny("test")) }
                await idle()
                check(FileManager.default.fileExists(atPath: permFile2), "permissions: the remembered rule let the second write through")
                m.clearAllowedRules()
                for f in [permFile1, permFile2] { try? FileManager.default.removeItem(atPath: f) }
                // Plan mode: nothing changes until the plan is approved.
                let nPlan = m.project?.versions.count ?? 0
                m.show(version: nPlan - 1)
                m.planFirst = true
                m.generate("Add a small opening-hours section that says: Mon–Fri 9–6.")
                // Claude may ask something first (allowed in plan mode): answer until the plan comes.
                var planReq = await waitForPrompt()
                while let q = planReq, case .questions(let qs) = q.kind {
                    log("   (plan mode: Claude asked \(qs.map(\.question)))")
                    m.answerPrompt(q, .answers(Dictionary(qs.map { ($0.question, $0.options.first?.label ?? "Yes") }, uniquingKeysWith: { a, _ in a })))
                    try? await Task.sleep(for: .milliseconds(500))
                    planReq = await waitForPrompt()
                }
                if planReq == nil { log("   (plan mode: no plan came; last reply: \(m.project?.messages.last?.text.prefix(200) ?? ""))") }
                if let q = planReq, case .plan(let text) = q.kind {
                    check(!text.isEmpty && (m.project?.versions.count ?? 0) == nPlan, "plan mode: a plan to approve, no changes yet")
                    m.answerPrompt(q, .approve)
                } else { check(false, "plan mode: a plan to approve, no changes yet") }
                m.planFirst = false
                await idle(); dump("after plan mode")
                check((m.project?.versions.count ?? 0) == nPlan + 1 && plain(m.project?.versions.last?.html).contains("Mon–Fri"), "plan mode: after approval Claude built it")
                // Two designs at once.
                m.show(version: (m.project?.versions.count ?? 1) - 1)
                m.generate("Add a footer line that says exactly: Since 1998. Don't ask me anything.")
                try? await Task.sleep(for: .seconds(2))
                m.goHome()
                m.homeDraft = "A tiny page that says only: Hello from design two. Don't ask me anything."
                m.createFromHome()
                let sid2 = m.selectedID ?? ""
                check(m.runs.count == 2, "parallel: two designs are being worked on at once")
                await idle()
                check(plain(m.projects.first { $0.id == fid }?.versions.last?.html).contains("Since 1998"), "parallel: the first design got its change")
                check(plain(m.projects.first { $0.id == sid2 }?.versions.last?.html).contains("Hello from design two"), "parallel: the second design was made")
                for id in [fid, sid2] { Workspace.remove(design: id); Store.delete(id) }
            }
            if args.contains("parity") {
                await parity()
                for (k, v) in saved { if let v { d.set(v, forKey: k) } else { d.removeObject(forKey: k) } }
                log(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
                exit(failures == 0 ? 0 : 3)
            }

            // 1. New design (Claude checks its own work with the screenshot tool).
            m.newType = .prototype
            m.homeDraft = "A tiny one-section landing page for a neighbourhood lemonade stand called Sunny Cups. Keep it short."
            m.createFromHome()
            guard let pid = m.selectedID else { log("no design created"); exit(1) }
            await idle(); dump("after new design")
            let s1 = m.project?.versions.first?.session
            check(s1 != nil && m.project?.versions.first?.fromSession == true, "first version is linked to a saved session")
            let ctx1 = s1.flatMap { m.project?.contexts?[$0] }
            log("   context: \(ctx1?.used ?? 0) of \(ctx1?.window ?? 0)")
            check((ctx1?.used ?? 0) > 1000 && (ctx1?.window ?? 0) > 100_000, "context size recorded for the conversation")
            if let first = m.project?.messages.first(where: { $0.role == "assistant" }) {
                let steps = first.steps ?? []
                log("   transcript: \(steps.count) steps, plan \(first.plan?.map { ($0.done ? "[x] " : "[ ] ") + $0.text } ?? []), \(Int(first.duration ?? 0))s")
                for st in steps.prefix(12) { log("     · \(st.kind.rawValue) \(st.title) imgs=\((st.images ?? []).filter { FileManager.default.fileExists(atPath: $0) }.count) \(st.added.map { "+\($0)" } ?? "") \(st.output?.prefix(50).replacingOccurrences(of: "\n", with: " ") ?? "")") }
                check(steps.contains { $0.kind == .tool && $0.tool == "Write" && ($0.added ?? 0) > 0 }, "new design: transcript shows the Write with its size")
                check((first.duration ?? 0) > 0, "new design: work time saved")
                check(first.plan?.isEmpty == false, "new design: Claude made a to-do list")
                check(!steps.contains { $0.tool == "Plan" || ($0.tool ?? "").hasPrefix("Task") }, "to-do tool calls stay out of the step list")
                check(steps.contains { $0.tool == "Screenshot" && $0.failed != true && ($0.output ?? "").contains("1280px") }, "new design: Claude took a screenshot of its work")
                check(first.plan?.allSatisfy(\.done) == true, "new design: every to-do item ticked off")
                check(m.project?.versions.allSatisfy { !Workspace.pages(of: $0).map(\.name).contains("plan.md") } == true, "plan.md never becomes a page")
            }

            // 2. Follow-up: continues the conversation in place.
            let n2 = m.project?.versions.count ?? 0
            m.show(version: n2 - 1)
            m.generate("Change the main headline to exactly: Fresh Squeezed Daily")
            await idle(); dump("after follow-up")
            check((m.project?.versions.count ?? 0) == n2 + 1, "follow-up made a new version")
            check(m.project?.versions.last?.session == s1, "follow-up resumed the same session (no fork)")
            check(plain(m.project?.versions.last?.html).contains("Fresh Squeezed Daily"), "headline changed in the file")
            if let msg = m.project?.messages.last(where: { $0.role == "assistant" }) {
                let edit = msg.steps?.first { $0.tool == "Edit" }
                check(edit?.hunks?.isEmpty == false && (edit?.added ?? 0) > 0, "follow-up: transcript has the Edit with its diff")
                check(msg.baseVersion != nil && msg.baseVersion == m.project.map { $0.number(at: $0.versions.count - 2) }, "follow-up: reply knows the version it started from")
                let base = msg.baseVersion.flatMap { m.project?.index(ofNumber: $0) }.flatMap { m.project?.versions[$0] }
                let hunks = LineDiff.hunks(old: base?.html ?? "", new: m.project?.versions.last?.html ?? "")
                check(!hunks.isEmpty && hunks.flatMap(\.lines).contains { $0.hasPrefix("+") && $0.contains("Fresh Squeezed") || $0.hasPrefix("+") && $0.contains("Daily") }, "follow-up: View changes diff shows the new headline")
                log("   follow-up steps: \(msg.steps?.map(\.title) ?? [])")
            }

            // 3. A code edit outside Claude, then a request: Claude must be told the file changed.
            if let v = m.currentVersion ?? m.project?.versions.last {
                m.show(version: (m.project?.versions.count ?? 1) - 1)
                m.openCode(Workspace.pages(of: m.currentVersion).first?.name ?? "index.html")
                m.codeDraft = v.html.replacingOccurrences(of: "</body>", with: "<p id=\"hand\">Added by hand</p>\n</body>")
                m.saveCode()
            }
            m.generate("Make the text of the paragraph with id hand bold. Keep everything else.")
            await idle(); dump("after edit outside Claude")
            let s3 = m.project?.versions.last?.session
            check(s3 == s1, "still the same session after a direct edit")
            check(s1.map { transcriptContains($0, "<files_changed>") } == true, "Claude was told the file changed")
            check(m.project?.versions.last?.html.contains("Added by hand") == true, "the hand edit survived Claude's change")

            // 4. Back to version 1 and continue from there: branches into a forked session.
            m.show(version: 0)
            m.generate("Add a small footer that says: Open Saturdays")
            await idle(); dump("after continuing from v1")
            let s4 = m.project?.versions.last?.session
            check(s4 != nil && s4 != s1, "continuing from an old version forked the session")
            check(!plain(m.project?.versions.last?.html).contains("Fresh Squeezed Daily"), "the branch starts from v1's files")

            // 5. A question: no new version, the conversation remembers.
            let n5 = m.project?.versions.count ?? 0
            m.show(version: n5 - 1)
            m.generate("Question only, don't change anything: what text did you put in the footer? Answer in a few words.")
            await idle(); dump("after a question")
            check((m.project?.versions.count ?? 0) == n5, "a question made no new version")
            check(m.project?.messages.last?.text.localizedCaseInsensitiveContains("Saturday") == true, "Claude remembered its own work")

            // 5b. Steering: a message sent while Claude works lands in the same request.
            let n5s = m.project?.versions.count ?? 0
            m.show(version: n5s - 1)
            m.generate("Add a short section listing three lemonade flavours, each with a one-line description.")
            while m.isGenerating && m.agentAction == nil { try? await Task.sleep(for: .milliseconds(100)) }
            check(m.canSteer, "a running request can take more messages")
            m.attachments = [Attachment(name: "note.txt", mediaType: "text/plain", data: Data("The stand's phone number is 555-0142.".utf8))]
            m.steer("Also add a line at the very bottom of the page that says exactly: Cash only. And add the phone number from the attached note.")
            check(m.attachments.isEmpty, "steering: the attachment went with the message")
            await idle(); dump("after steering")
            check((m.project?.versions.count ?? 0) == n5s + 1, "steering: still one request, one new version")
            check(plain(m.project?.versions.last?.html).contains("Cash only"), "steering: the extra message was carried out")
            check(m.project?.messages.last?.steps?.contains { $0.kind == .user && ($0.text ?? "").contains("Cash only") && $0.detail == "1 attachment" } == true, "steering: the transcript shows where Claude picked it up, with its attachment")
            check(plain(m.project?.versions.last?.html).contains("555-0142"), "steering: Claude used the attachment")
            check(m.steerPending.isEmpty && m.queuedPrompt == nil, "steering: nothing left waiting")

            // 5b'. Stop mid-run: like Esc in Claude Code, the turn ends and its work is kept, in the files and the session.
            let n5b = m.project?.versions.count ?? 0
            m.show(version: n5b - 1)
            let sStop = m.project?.versions.last?.session
            let msgs5b = m.project?.messages.count ?? 0
            m.generate("Rewrite the whole page as a long, detailed menu with ten drinks, each with a description.")
            while m.isGenerating && m.agentAction == nil && m.phase != .writing { try? await Task.sleep(for: .milliseconds(200)) }
            try? await Task.sleep(for: .seconds(2))
            m.stop()
            await idle(); dump("after stopping")
            check(m.project?.messages.count == msgs5b + 2 && m.project?.messages.last?.text.hasPrefix("Stopped") == true, "a stopped request keeps your message and says it stopped")
            check(m.project?.interruptedSession == nil && m.error == nil, "a stopped request isn't treated as lost")
            check(sStop.map { transcriptContains($0, "[Request interrupted by user]") } == true, "the conversation knows it was stopped")
            m.show(version: (m.project?.versions.count ?? 1) - 1)
            m.generate("Make the footer text italic.")
            await idle(); dump("after the request following a stop")
            check(m.project?.versions.last?.session == sStop, "the next request continues the same conversation")

            // 5e. A subagent does research in parallel; its steps sit inside the Agent step.
            m.show(version: (m.project?.versions.count ?? 1) - 1)
            m.generate("Use a subagent (the Agent tool) to look up, with a web search, the year the Eiffel Tower opened. Then add a small line to the page that says exactly: Inspired by Paris since <year>.")
            await idle(); dump("after a subagent")
            let agentStep = m.project?.messages.last?.steps?.first { $0.tool == "Agent" }
            log("   agent: \(agentStep?.title ?? "none") children=\(agentStep?.children?.map(\.title) ?? []) output=\(agentStep?.output?.prefix(80) ?? "")")
            check(agentStep != nil && agentStep?.running == nil, "subagent: an Agent step that finished")
            check(agentStep?.children?.isEmpty == false, "subagent: its own steps are inside it")
            check(plain(m.project?.versions.last?.html).contains("1889"), "subagent: its finding landed in the design")

            // 5f. Compact the conversation: smaller context, same session, memory kept.
            m.show(version: (m.project?.versions.count ?? 1) - 1)
            let sC = m.currentContext?.session
            let before = m.currentContext?.use?.used ?? 0
            m.compactConversation()
            await idle(); dump("after compacting")
            let afterUse = m.currentContext?.use?.used ?? 0
            check(m.currentContext?.session == sC && afterUse > 0 && afterUse < before, "compacting shrank the context (\(before) → \(afterUse))")
            check(m.project?.messages.last?.text.hasPrefix("Compacted") == true, "compacting left a note")
            m.generate("Question only, don't change anything: what phone number is on the page? Answer in a few words.")
            await idle(); dump("after a question post-compact")
            check(m.project?.messages.last?.text.contains("555-0142") == true, "after compacting Claude still knows the page")

            // 5g. Start a new conversation on purpose.
            m.startNewConversation()
            check(m.currentContext == nil, "a new conversation is pending")
            m.generate("Question only, don't change anything: what is the name of the lemonade stand? Answer in a few words.")
            await idle(); dump("after a new conversation")
            let sFresh = m.project?.versions.last?.session
            check(sFresh != nil && sFresh != sC && m.project?.freshSession == nil, "the request started a new conversation")
            check(sFresh.map { transcriptContains($0, "<conversation_so_far") } == true, "the new conversation got the chat as context")

            // 5c. The saved conversation is gone (other Mac, cleared ~/.claude): a new one starts with the chat as context.
            if var p = m.project, let i = p.versions.indices.last {
                p.versions[i].session = UUID().uuidString.lowercased()
                m.persist(p)
                m.show(version: i)
            }
            m.generate("Change the footer text to: Open Saturdays and Sundays")
            await idle(); dump("after a missing session")
            let sNew = m.project?.versions.last?.session
            check(sNew != nil && plain(m.project?.versions.last?.html).contains("Sundays"), "fell back to a new session and made the change")
            check(sNew.map { transcriptContains($0, "<conversation_so_far") } == true, "the new session got the earlier chat")
            Workspace.remove(design: pid)
            Store.delete(pid)

            // 5d. Multi-page: separate files become pages; an emptied file removes its page.
            d.set("off", forKey: "verifyMode")
            m.newType = .prototype
            m.homeDraft = "A two-page site for a tiny bakery: index.html (home) and about.html, linked to each other. Very short pages."
            m.createFromHome()
            let mid = m.selectedID ?? ""
            await idle(); dump("after multi-page")
            check(Workspace.pages(of: m.project?.versions.last).map(\.name) == ["index.html", "about.html"], "two pages, home first")
            m.show(version: (m.project?.versions.count ?? 1) - 1)
            m.generate("Remove the about page completely, and remove the link to it from the home page.")
            await idle(); dump("after removing a page")
            check(m.project?.versions.last?.pages == nil && m.project?.versions.last?.html.contains("about.html") == false, "the page and its link are gone")
            Workspace.remove(design: mid)
            Store.delete(mid)

            // 6. Variations: each direction in its own folder and session; continuing one resumes its session.
            d.set(false, forKey: "reviewDirections")
            d.set("off", forKey: "verifyMode")
            m.variationCount = 2
            m.newType = .prototype
            m.homeDraft = "A one-section page announcing a small poetry reading night. Very short."
            m.createFromHome()
            let vid = m.selectedID ?? ""
            let waitStart = Date()
            while m.variationJobs.count < 2 && Date().timeIntervalSince(waitStart) < 120 { try? await Task.sleep(for: .milliseconds(100)) }
            try? await Task.sleep(for: .seconds(3))   // both runs started
            check(m.canSteer, "variations can take more messages")
            m.steer("Also add this exact line somewhere visible: Doors open at 7pm")
            await idle(); dump("after variations")
            check(m.project?.versions.count == 2 && m.project?.versions.allSatisfy { plain($0.html).contains("Doors open at 7pm") } == true, "steering reached every variation")
            let vs = m.project?.versions ?? []
            check(vs.count == 2 && Set(vs.compactMap(\.session)).count == 2, "two variations, each with its own session")
            check(vs.map(\.lane) == ["var-1", "var-2"], "variations keep their own working folders")
            m.variationCount = 1
            if vs.count == 2 {
                m.show(version: 1)
                m.generate("Add one line under the heading: Free entry")
                await idle(); dump("after continuing variation 2")
                let last = m.project?.versions.last
                check(last?.session == vs[1].session && last?.lane == "var-2", "continuing variation 2 resumed its session in its folder")
                check(plain(last?.html).contains("Free entry"), "the change landed")
            }
            Workspace.remove(design: vid)
            Store.delete(vid)

            // 7. Deck: one document, edited in place.
            m.newType = .presentation
            m.homeDraft = "A 3-slide deck introducing a community garden. Keep each slide minimal."
            m.createFromHome()
            let did = m.selectedID ?? ""
            await idle(); dump("after deck")
            let deckHTML = m.project?.versions.last?.html ?? ""
            let slides = deckHTML.components(separatedBy: "<section").count - 1
            log("   deck: \(slides) <section> elements, slide class: \(deckHTML.range(of: #"class="[^"]*\bslide\b"#, options: .regularExpression) != nil)")
            check(m.project?.versions.last?.pages == nil && slides >= 3, "deck is one document with its slides")
            Workspace.remove(design: did)
            Store.delete(did)

            await parity()

            // Clean up.
            for (k, v) in saved { if let v { d.set(v, forKey: k) } else { d.removeObject(forKey: k) } }
            log(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
            exit(failures == 0 ? 0 : 3)
        }
    }

    /// `Design Studio --decktest <folder>`: renders a sample deck offscreen and writes PDF, PPTX and PNG exports.
    private func runDeckTest() {
        let dir = URL(fileURLWithPath: CommandLine.arguments.drop { $0 != "--decktest" }.dropFirst().first ?? NSTemporaryDirectory())
        let html = """
        <!doctype html><html><head><style>
        section.slide{display:flex;flex-direction:column;justify-content:center;padding:120px;font-family:Georgia,serif}
        .a{background:#14213d;color:#fff}.b{background:#fca311;color:#000}
        h1{font-size:140px;margin:0}p{font-size:40px}
        .over{position:absolute;left:1700px;top:300px;width:600px;font-size:40px}
        </style></head><body>
        <section class="slide a" data-title="Title"><h1>Hello deck</h1><p>Slide one</p><aside class="notes">Welcome everyone.\n\nSecond paragraph & more.</aside></section>
        <section class="slide b"><h2 style="font-size:96px">Second</h2><div class="over">This text overflows the slide</div><aside class="notes">Notes two</aside></section>
        <section class="slide a" data-title="End"><h1>Thanks</h1></section>
        </body></html>
        """
        func log(_ s: String) { print(s); fflush(stdout) }
        log("deck test starting")
        DeckRenderer.debug = true
        Task { @MainActor in
            log("rendering thumbnails")
            let thumbs = await DeckRenderer.thumbnails(html, width: 240)
            log("thumbnails: \(thumbs.count) \(thumbs.first.map { "\($0.size)" } ?? "-")")
            let p = await DeckRenderer.polishShots(html)
            log("polish: shots=\(p.shots.count) total=\(p.total) issues=\(p.issues)")
            for (f, ext) in [(DeckRenderer.ExportFormat.pdf, "pdf"), (.pptx, "pptx"), (.pptxEditable, "editable.pptx"), (.png, "png")] {
                let url = dir.appendingPathComponent("deck-test" + (ext == "png" ? "-png" : "." + ext))
                do {
                    try await DeckRenderer.export(html, format: f, title: "Deck test", to: url) { _, _ in }
                    log("export \(ext): ok → \(url.path)")
                } catch { log("export \(ext): FAILED \(error.localizedDescription)") }
            }
            exit(0)
        }
    }
#endif
    /// Test runs have no real window (only offscreen render windows that come and go), so they must not quit when one closes.
    /// Opens the app's window again if none is on screen (after "Keep Working" in a quit that started by closing it).
    @MainActor static func reopenWindowIfNone() {
        let open = NSApp.windows.contains { $0.isVisible && $0.canBecomeMain && $0.styleMask.contains(.titled) }
        guard !open else { return }
        NSApp.activate(ignoringOtherApps: true)
        openMainWindow?()
    }

    /// SwiftUI's "open the main window" action, saved while the window exists so AppKit code can call it later.
    @MainActor static var openMainWindow: (() -> Void)?

    func applicationWillTerminate(_ notification: Notification) { Store.flush() }

    /// Dock click / re-launch with no window on screen: bring the main window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { AppDelegate.reopenWindowIfNone(); return false }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if let m = AppModel.shared, !m.confirmLeaveCode() { AppDelegate.reopenWindowIfNone(); return .terminateCancel }
        if let m = AppModel.shared, !m.confirmQuitWhileBusy() { AppDelegate.reopenWindowIfNone(); return .terminateCancel }   // (skipped when already confirmed at the window)
        ClaudeAuth.shared.cancel()   // don't leave a sign-in command waiting
        return .terminateNow
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !CommandLine.arguments.contains { $0.hasPrefix("--") && $0.hasSuffix("test") }
    }
}
