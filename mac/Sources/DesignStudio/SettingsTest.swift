#if DEBUG
import SwiftUI
import AppKit

/// `Design Studio --settingstest <folder>`: checks what the settings control and renders every Settings tab to a PNG.
/// It changes preferences, so it only runs under a throwaway bundle identifier (ending in ".settingstest").
@MainActor
enum SettingsTest {
    static func run() {
        guard Bundle.main.bundleIdentifier?.hasSuffix(".settingstest") == true else {
            print("Run from a test copy of the app whose bundle identifier ends in .settingstest"); exit(2)
        }
        let out = URL(fileURLWithPath: CommandLine.arguments.drop { $0 != "--settingstest" }.dropFirst().first ?? NSTemporaryDirectory())
        let d = UserDefaults.standard
        d.removePersistentDomain(forName: Bundle.main.bundleIdentifier!)
        var failures = 0
        func check(_ ok: Bool, _ what: String) { print((ok ? "PASS " : "FAIL ") + what); fflush(stdout); if !ok { failures += 1 } }
        Task { @MainActor in
            let m = AppModel()

            // Reset All Settings, including what the app holds in memory.
            m.model = "claude-haiku-5-5"; m.effort = "low"; m.systemModel = "claude-haiku-5-5"; m.planFirst = true; m.variationCount = 3
            d.set("/nowhere/claude", forKey: "claudePath"); d.set(false, forKey: "allowExternal"); AccentStore.shared.hex = "#ff453a"
            check(ClaudeRunner.findBinary() != "/nowhere/claude", "a bad claude path falls back to a found one")
            m.resetPreferences()
            check(m.model == "claude-opus-5-5" && m.effort == "high" && m.systemModel == "claude-opus-5-5" && !m.planFirst && m.variationCount == 1,
                  "reset: models, effort, plan mode and variations are back at once")
            check(ClaudeRunner.customPath.isEmpty && !Prefs.offline && AccentStore.shared.hex == "system", "reset: claude path, offline mode and accent too")
            check(modelOptions.contains { $0.id == "claude-fable-5-2" }, "Fable 5.2 is offered")

            // Offline mode.
            let page = #"<link rel="canonical" href="https://example.com/"><a href="https://example.org">x</a><svg xmlns="http://www.w3.org/2000/svg"></svg>"#
            check(Offline.remoteHosts(in: [page]).isEmpty, "offline check: links and namespaces don't count")
            let loads = #"<link href="https://fonts.googleapis.com/css2?family=Inter" rel="stylesheet"><img src="//picsum.photos/1"><style>a{background:url(https://images.unsplash.com/a)}</style><script type="importmap">{"imports":{"x":"https://esm.sh/x"}}</script>"#
            check(Offline.remoteHosts(in: [loads]) == ["esm.sh", "fonts.googleapis.com", "images.unsplash.com", "picsum.photos"], "offline check: fonts, images, CSS and import maps do")
            let online = Skills.available(for: .prototype).map(\.name)
            d.set(false, forKey: "allowExternal")
            let offline = Skills.available(for: .prototype).map(\.name)
            check(!Prefs.webAllowed && Prefs.designPromptAddendum.contains("OFFLINE MODE") && Prefs.systemPromptAddendum.contains("OFFLINE MODE"),
                  "offline: no web, and both designs and design systems are told")
            check(online.contains("three-shader") && !offline.contains("three-shader") && !offline.isEmpty, "offline: only skills that need the internet drop out (\(online.count) → \(offline.count))")
            d.removeObject(forKey: "allowExternal")

            // Chat history after /clear, and a design preset whose skill is off.
            if var p = m.projects.first {
                p.messages = [ChatMessage(role: "user", text: "OLD-REQUEST", at: 10), ChatMessage(role: "assistant", text: "OLD-REPLY", at: 11),
                              ChatMessage(role: "user", text: "now", at: 30)]
                func text(_ p: Project) -> String {
                    Prompting.content(project: p, prompt: "now", attachments: [], selection: nil, base: nil, fresh: true).compactMap { $0["text"] as? String }.joined()
                }
                p.historyStart = nil
                check(text(p).contains("OLD-REQUEST"), "a new conversation gets the recent chat")
                p.historyStart = 20
                check(!text(p).contains("OLD-REQUEST"), "after /clear the earlier chat stays out")
                if let preset = DesignPreset.allCases.first(where: { pre in DesignType.allCases.contains { t in Skills.available(for: t).contains { $0.name == pre.skill } } }),
                   let type = DesignType.allCases.first(where: { Skills.available(for: $0).contains { $0.name == preset.skill } }) {
                    p.preset = preset.rawValue; p.kind = type.storedKind
                    check(text(p).contains("studio:\(preset.skill)"), "a preset asks for its skill (\(preset.skill))")
                    d.set(preset.skill, forKey: "disabledSkills")
                    check(!text(p).contains("studio:\(preset.skill)"), "but not once that skill is switched off")
                    d.removeObject(forKey: "disabledSkills")
                } else { check(false, "found a preset with a skill") }
            }

            let s = await ClaudeStatus.check()
            check(s.path != nil && s.version != nil && s.signedIn != nil, "claude status: version \(s.version ?? "?"), signed in \(s.signedIn.map(String.init) ?? "?")")

            if CommandLine.arguments.contains("live") { await live(m, check) }

            await signIn(m, out, check)

            // Every tab.
            for pane in SettingsPane.allCases {
                d.set(pane.rawValue, forKey: "settingsPane")
                let host = NSHostingView(rootView: SettingsView().environment(m))
                let win = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: 740, height: 560), styleMask: [.titled], backing: .buffered, defer: false)
                win.isReleasedWhenClosed = false
                win.contentView = host
                win.orderBack(nil)
                try? await Task.sleep(for: .seconds(pane == .advanced ? 8 : 3))
                @MainActor func shot(_ name: String) {
                    guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
                    host.cacheDisplay(in: host.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("settings-\(name).png"))
                }
                shot(pane.rawValue.lowercased())
                // Longer tabs: their end too.
                @MainActor func scrollViews(_ v: NSView) -> [NSScrollView] { ((v as? NSScrollView).map { [$0] } ?? []) + v.subviews.flatMap(scrollViews) }
                if let scroll = scrollViews(host).max(by: { $0.frame.width < $1.frame.width }), let doc = scroll.documentView,
                   doc.frame.height > scroll.contentSize.height + 20 {
                    doc.scroll(NSPoint(x: 0, y: doc.isFlipped ? doc.frame.height : 0))
                    try? await Task.sleep(for: .seconds(1))
                    shot(pane.rawValue.lowercased() + "-end")
                }
                win.close()
            }
            d.removePersistentDomain(forName: Bundle.main.bundleIdentifier!)
            print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED"); exit(failures == 0 ? 0 : 3)
        }
    }

    /// Real runs on a throwaway design: offline mode, and permission cards with questions or asking switched off.
    private static func live(_ m: AppModel, _ check: (Bool, String) -> Void) async {
        let d = UserDefaults.standard
        m.model = "claude-haiku-5-5"; m.effort = "low"; m.variationCount = 1
        d.set("off", forKey: "verifyMode")
        var asked: [PermissionRequest.Kind] = []
        func idle() async {
            let start = Date()
            try? await Task.sleep(for: .milliseconds(300))
            while !m.runs.isEmpty && Date().timeIntervalSince(start) < 300 {
                for run in m.runs.values {
                    for req in run.prompts {
                        asked.append(req.kind); print("   (denying \(req.kind))")
                        run.runner?.answer(req, .deny("Not now. Carry on without it."))
                        run.prompts.removeAll { $0.id == req.id }
                    }
                }
                try? await Task.sleep(for: .milliseconds(300))
            }
        }
        func commandOutput() -> String { (m.project?.messages.last { $0.role == "assistant" }?.steps ?? []).filter { $0.tool == "Bash" }.compactMap(\.output).joined(separator: "\n") }

        d.set(false, forKey: "allowExternal")
        m.newType = .prototype
        m.homeDraft = "First run exactly this shell command and nothing else with the network: curl -sS -m 8 -o /dev/null -w 'HTTP-%{http_code}' https://registry.npmjs.org/ . Then write a tiny one-section page for a tea shop."
        m.createFromHome()
        let id = m.selectedID ?? ""
        await idle()
        let out = commandOutput()
        print("   curl said: \(out.prefix(200).replacingOccurrences(of: "\n", with: " "))")
        check(!out.isEmpty && !out.contains("HTTP-200"), "offline: a command can't reach the network")
        let html = m.project?.versions.last?.html ?? ""
        check(!html.isEmpty && Offline.remoteHosts(in: [html]).isEmpty, "offline: the new design loads nothing from the internet")
        check(asked.isEmpty, "offline: no network prompt is shown")
        d.removeObject(forKey: "allowExternal")

        // A skill's files sit outside the design: reading them must not ask.
        d.set(true, forKey: "askQuestions")
        asked = []
        m.show(version: (m.project?.versions.count ?? 1) - 1)
        m.generate("Load the studio:landing-page skill with the Skill tool, Read its assets/template.html, and tell me the file's first line. Change nothing and don't ask me anything.")
        await idle()
        let reads = (m.project?.messages.last { $0.role == "assistant" }?.steps ?? []).filter { $0.tool == "Read" }
        check(asked.isEmpty && reads.contains { $0.failed != true }, "skill files are read without asking (\(reads.count) read\(reads.count == 1 ? "" : "s"))")

        d.set(false, forKey: "askQuestions")
        asked = []
        m.show(version: (m.project?.versions.count ?? 1) - 1)
        m.generate("Use the Read tool on the file /etc/hosts and tell me its first line. Don't use any other tool and change nothing.")
        await idle()
        check(asked.contains { if case .tool = $0 { true } else { false } }, "questions off: the permission card still appears")

        d.set(false, forKey: "askPermissions")
        asked = []
        m.show(version: (m.project?.versions.count ?? 1) - 1)
        m.generate("Use the Read tool on the file /etc/services and tell me its first line. Don't use any other tool and change nothing.")
        await idle()
        check(asked.isEmpty, "\"Refuse\": nothing is asked")
        Workspace.remove(design: id); Store.delete(id)
        d.removeObject(forKey: "askQuestions"); d.removeObject(forKey: "askPermissions")
    }

    /// The in-app Claude sign-in: when it warns, which failures offer it, and the flow against a stand-in `claude`
    /// (so the real sign-in is never touched). One real request with an empty configuration checks the CLI's own error.
    private static func signIn(_ m: AppModel, _ out: URL, _ check: (Bool, String) -> Void) async {
        let d = UserDefaults.standard, auth = ClaudeAuth.shared, fm = FileManager.default
        let now = Date()
        func status(_ days: Double?, _ signedIn: Bool = true) -> ClaudeStatus {
            ClaudeStatus(path: "/x", version: "1", signedIn: signedIn, plan: "pro", signInEnds: days.map { now.addingTimeInterval($0 * 86400) })
        }
        func warn(_ s: ClaudeStatus?, _ rejected: Bool = false) -> ClaudeAuth.Warning? { ClaudeAuth.warning(s, rejected: rejected, now: now) }
        check(warn(status(30)) == nil && warn(status(nil)) == nil && warn(nil) == nil, "sign-in: no warning when it's fine or unknown")
        check({ if case .ends(_, 7) = warn(status(7)) { true } else { false } }(), "sign-in: warns 7 days before the end")
        check(warn(status(-1)) == .ended && warn(status(30, false)) == .signedOut && warn(status(30), true) == .signedOut, "sign-in: ended, signed out and refused")
        for t in ["Not logged in · Please run /login", #"API Error: 401 {"type":"error","error":{"type":"authentication_error"}}"#, "OAuth token has expired. Please obtain a new token."] {
            check(ClaudeAuth.isSignInFailure(t), "sign-in failure recognised: \(t.prefix(40))")
        }
        for t in ["API Error: 529 overloaded", "The login page could not be written", "Prompt is too long"] {
            check(!ClaudeAuth.isSignInFailure(t), "not a sign-in failure: \(t)")
        }

        let dir = fm.temporaryDirectory.appendingPathComponent("ds-signin-\(UUID().uuidString.prefix(8))")
        let empty = dir.appendingPathComponent("config")
        try? fm.createDirectory(at: empty, withIntermediateDirectories: true)
        setenv("CLAUDE_CONFIG_DIR", empty.path, 1)
        var said = ""
        do { for try await _ in ClaudeRunner().run(system: "Reply with OK.", model: "claude-haiku-5-5", effort: "low", content: [["type": "text", "text": "hi"]]) {} }
        catch { said = error.localizedDescription }
        unsetenv("CLAUDE_CONFIG_DIR")
        try? await Task.sleep(for: .seconds(1))
        print("   signed-out run said: \(said.replacingOccurrences(of: "\n", with: " "))")
        check(said.hasPrefix(ClaudeAuth.errorPrefix) && auth.warning == .signedOut, "a signed-out request says so and raises the warning")

        let fake = dir.appendingPathComponent("claude")
        let flag = dir.appendingPathComponent("in").path
        let end = ISO8601DateFormatter(); end.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let script = """
        #!/bin/sh
        if [ "$1" = "--version" ]; then echo "9.9.9 (Claude Code)"; exit 0; fi
        if [ "$2" = "status" ]; then
          if [ -f "\(flag)" ]; then echo '{"loggedIn":true,"subscriptionType":"pro","loginExpiresAt":"\(end.string(from: now.addingTimeInterval(7 * 86400)))"}'; else echo '{"loggedIn":false}'; fi
          exit 0
        fi
        echo "Opening browser to sign in…"
        echo "If the browser didn't open, visit:"
        echo "https://example.invalid/authorize?x=1"
        printf "Paste code here if prompted > "
        while read code; do
          if [ "$code" = "good#code" ]; then touch "\(flag)"; echo "Login successful."; exit 0; fi
          echo "That doesn't look like the full code."
        done
        exit 1
        """
        try? script.write(to: fake, atomically: true, encoding: .utf8)
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
        d.set(fake.path, forKey: "claudePath")
        func wait(_ ok: () -> Bool) async -> Bool {
            for _ in 0..<100 { if ok() { return true }; try? await Task.sleep(for: .milliseconds(100)) }
            return false
        }
        func render(_ view: some View, _ size: NSSize, _ name: String) async {
            let host = NSHostingView(rootView: view.environment(m).tint(Color.appAccent).background(Color(nsColor: .windowBackgroundColor)))
            let win = NSWindow(contentRect: NSRect(origin: NSPoint(x: -30000, y: -30000), size: size), styleMask: [.titled], backing: .buffered, defer: false)
            win.isReleasedWhenClosed = false; win.contentView = host; win.orderBack(nil)
            try? await Task.sleep(for: .seconds(2))
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(name + ".png"))
            }
            win.close()
        }

        auth.forget()
        await render(HomeView(), NSSize(width: 900, height: 760), "home-signed-out")
        check(auth.warning == .signedOut, "stand-in: opening Home checks the sign-in by itself and warns")
        auth.signIn()
        check(await wait { auth.link != nil }, "sign-in: the backup link is picked up")
        check(auth.link?.absoluteString == "https://example.invalid/authorize?x=1" && auth.signingIn, "sign-in: waiting for approval")
        await render(ClaudeSignInSheet(), NSSize(width: 380, height: 430), "sign-in-sheet")
        auth.submit(code: "half")
        check(await wait { auth.message?.contains("full code") == true }, "sign-in: a bad code is explained and it keeps waiting")
        let before = auth.signIns
        auth.submit(code: "good#code")
        check(await wait { !auth.showingSheet }, "sign-in: a good code closes the sheet")
        check(auth.signIns == before + 1 && !auth.rejected && auth.status?.signedIn == true, "sign-in: counted, and the refusal is forgotten")
        check({ if case .ends = auth.warning { true } else { false } }(), "stand-in: now warns that it ends soon")
        await render(HomeView(), NSSize(width: 900, height: 760), "home-ends-soon")
        auth.signIn()
        _ = await wait { auth.signingIn }
        auth.cancel()
        try? await Task.sleep(for: .seconds(1))
        check(!auth.signingIn && !auth.showingSheet && auth.failure == nil, "sign-in: cancel stops it quietly")
        await render(VStack(alignment: .leading) {
            Label(ClaudeAuth.errorPrefix + " Sign in and try again.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
            ClaudeSignInRetry()
        }.padding(), NSSize(width: 380, height: 110), "error-banner")
        func orbs(_ scheme: ColorScheme) -> some View {
            HStack(spacing: 18) { ForEach(OrbStyle.allCases) { OrbView(style: $0, start: Date().addingTimeInterval(-1.3)).frame(width: 26, height: 26) } }
                .padding(18).background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, scheme).preferredColorScheme(scheme)
        }
        await render(orbs(.dark), NSSize(width: 212, height: 62), "orbs-dark")
        await render(orbs(.light), NSSize(width: 212, height: 62), "orbs-light")
        d.removeObject(forKey: "claudePath")
        await auth.refresh()
        try? fm.removeItem(at: dir)
    }
}
#endif
