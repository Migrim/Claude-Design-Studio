import SwiftUI

// Requests typed on one-auth.net, run by Claude Code on this Mac. Off unless the user turns it on, and only
// for designs set to collaborate. The app asks the server for work; nothing connects into the Mac.
// What such a request may do is set in `AppModel.runRemote`.

@MainActor
@Observable
final class RemotePrompts {
    static let shared = RemotePrompts()

    var enabled: Bool = UserDefaults.standard.bool(forKey: "remotePrompts") {
        didSet {
            guard enabled != oldValue else { return }
            UserDefaults.standard.set(enabled, forKey: "remotePrompts")
            if enabled { start() } else { stop() }
        }
    }
    private(set) var problem: String?

    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var activity: NSObjectProtocol?
    @ObservationIgnored private var busy = false
    /// The job being worked on, and whether the website asked to stop it.
    @ObservationIgnored private var current: Int?
    @ObservationIgnored private var cancelled = false
    @ObservationIgnored private var interrupted = false

    private var allowed: Bool {
        let sync = SyncEngine.shared
        return enabled && sync.enabled && !sync.paused && sync.anyCollab && !sync.needsKey && OneAuthAccount.shared.isSignedIn
    }

    func start() {
        guard enabled, loop == nil else { return }
        // Without this, App Nap slows the checks down while the app is in the background.
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                         reason: "Waiting for requests from one-auth.net")
        loop = Task { [weak self] in
            var online = false
            while !Task.isCancelled {
                guard let self else { return }
                if allowed { await poll(); online = true }
                else if online { await goOffline(); online = false }   // e.g. collaboration was turned off
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func stop() {
        loop?.cancel(); loop = nil; problem = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        Task { await goOffline() }
    }

    private func goOffline() async { _ = try? await SyncAPI.send("DELETE", "api/v1/remote") }

    private func post(_ path: String, _ body: [String: Any]) async throws -> SyncAPI.Response {
        try await SyncAPI.send("POST", path, body: try JSONSerialization.data(withJSONObject: body),
                               headers: ["Content-Type": "application/json"])
    }

    private func poll() async {
        do {
            let r = try await post("api/v1/remote/poll", ["hostname": Host.current().localizedName ?? "Mac", "busy": busy])
            // Switched off while the request was in the air: leave the job alone, it expires on the server.
            guard allowed else { return }
            if r.status == 404 { problem = "The One-Auth server needs an update first."; return }
            try r.require()
            problem = nil
            if let c = r.json["cancel"] as? Int, c == current {
                // Stop Claude once; if it isn't running yet, `run` sees the flag and doesn't start it.
                cancelled = true
                if !interrupted, let model = SyncEngine.shared.model, model.remotePID != nil {
                    model.stopRemote(); interrupted = true
                }
            }
            guard let job = r.json["job"] as? [String: Any], let id = job["id"] as? Int,
                  let pid = job["project_id"] as? String, let prompt = job["prompt"] as? String else { return }
            busy = true; current = id; cancelled = false; interrupted = false
            let picked = (job["selection"] as? [String: Any]).flatMap(Self.selection)
            Task { await run(id, pid, prompt, picked) }   // keep polling meanwhile, so the website sees the Mac is there
        } catch { problem = error.localizedDescription }
    }

    /// The element picked in the website's preview, and the page it is on.
    private static func selection(_ d: [String: Any]) -> (ElementSelection, page: String)? {
        func text(_ key: String, _ limit: Int) -> String { String((d[key] as? String ?? "").prefix(limit)) }
        let s = ElementSelection(selector: text("selector", 500).replacingOccurrences(of: "\"", with: "'"), html: text("html", 6000),
                                 tag: text("tag", 40) == "part" ? "element" : text("tag", 40), context: text("context", 3000),
                                 label: text("label", 80))
        return s.selector.isEmpty || s.html.isEmpty ? nil : (s, text("page", 200))
    }

    private func run(_ id: Int, _ pid: String, _ prompt: String, _ picked: (ElementSelection, page: String)?) async {
        defer { busy = false; current = nil }
        var result: [String: Any] = ["status": "done"]
        do {
            guard let model = SyncEngine.shared.model else { throw ClaudeError(message: "Design Studio isn't ready yet.") }
            await SyncEngine.shared.syncAndWait()   // edits made on the website first
            guard allowed else { throw ClaudeError(message: "Remote prompts were turned off.") }
            guard SyncEngine.shared.collaborates(id: pid) else { throw ClaudeError(message: "This design isn\u{2019}t set to collaborate.") }
            guard !cancelled else { throw ClaudeError(message: "Stopped.") }
            let version = try await model.runRemote(pid, String(prompt.prefix(4000)), selection: picked?.0, page: picked?.page)
            await SyncEngine.shared.syncAndWait()
            if version == nil { result["message"] = "No changes." }
        } catch {
            result = ["status": "failed", "message": error.localizedDescription]
            await SyncEngine.shared.syncAndWait()
        }
        _ = try? await post("api/v1/remote/jobs/\(id)", result)
    }
}

struct RemotePromptsToggle: View {
    @State private var remote = RemotePrompts.shared
    @State private var confirm = false

    var body: some View {
        Toggle(isOn: Binding(get: { remote.enabled }, set: { on in
            if on { confirm = true } else { remote.enabled = false }
        })) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Remote prompts (Claude runs on this Mac)")
                Text("Ask for changes on one-auth.net while this app is open.")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary)
                if remote.enabled, let p = remote.problem {
                    Text(p).font(.system(size: 11.5)).foregroundStyle(.orange)
                }
            }
        }
        .confirmationDialog("Allow remote prompts?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Allow") { remote.enabled = true }
        } message: {
            Text("Anyone signed in to your One-Auth account can then have Claude change your designs on this Mac, using your Claude plan. It can only read and edit the design\u{2019}s own files. Works only for designs set to collaborate.")
        }
    }
}

/// Shown in place of the window's content while a request from the website is being worked on.
struct RemoteControlScreen: View {
    let name: String
    let show: () -> Void
    let stop: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "desktopcomputer.and.arrow.down")
                .font(.system(size: 54, weight: .light))
                .foregroundStyle(.tint)
                .symbolEffect(.pulse)
            Text("Claude Code is being remote controlled")
                .font(.system(size: 22, weight: .semibold))
                .multilineTextAlignment(.center)
            Text(name).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
            HStack(spacing: 10) {
                Button(action: show) { Label("Show", systemImage: "eye").frame(width: 80) }
                Button(role: .destructive, action: stop) { Label("Stop", systemImage: "stop.fill").frame(width: 80) }
            }
            .controlSize(.large)
            .padding(.top, 8)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
