import SwiftUI
import AppKit

/// The Claude Code sign-in, handled inside the app: its status (shared by Home, Settings and the error banners)
/// and signing in by running `claude auth login`, which opens the browser and also accepts a pasted code.
@MainActor
@Observable
final class ClaudeAuth {
    static let shared = ClaudeAuth()

    private(set) var status: ClaudeStatus?
    private(set) var checking = false
    /// A request was refused for the sign-in, whatever `claude auth status` says. Cleared once one works again.
    private(set) var rejected = false
    /// Goes up with every successful sign-in, so an error shown earlier can offer to send again.
    private(set) var signIns = 0

    // The sign-in in progress.
    var showingSheet = false
    private(set) var sheetInSettings = false
    private(set) var link: URL?
    private(set) var message: String?     // what the command said after a pasted code
    private(set) var failure: String?
    private var process: Process?
    private var input: FileHandle?
    private var output = ""
    private var answeredAt = 0            // output length when the code was sent
    private var checkedAt = Date.distantPast

    // MARK: Status

    func refresh() async {
        guard !checking else { return }
        checking = true
        status = await ClaudeStatus.check()
        checkedAt = Date(); checking = false
    }

    /// Checks again unless it did so a moment ago (Home and window activation).
    func refreshIfStale() async { if Date().timeIntervalSince(checkedAt) > 60 { await refresh() } }

    /// Test runs: as at launch, nothing checked yet.
    func forget() { status = nil; rejected = false; checkedAt = .distantPast }

    func requestRejected() { rejected = true; Task { await refresh() } }
    func requestWorked() { if rejected { rejected = false } }

    enum Warning: Equatable { case signedOut, ends(Date, days: Int), ended }

    /// What the user should act on (nil = the sign-in is fine, or unknown).
    var warning: Warning? { Self.warning(status, rejected: rejected, now: Date()) }

    /// Calendar days before the end date from which the warning shows.
    static let warnDays = 7

    static func warning(_ s: ClaudeStatus?, rejected: Bool, now: Date) -> Warning? {
        if rejected || s?.signedIn == false { return .signedOut }
        guard let end = s?.signInEnds else { return nil }
        if end <= now { return .ended }
        let cal = Calendar.current
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: end)).day ?? 0
        return days <= warnDays ? .ends(end, days: days) : nil
    }

    // MARK: Failed requests

    nonisolated static let errorPrefix = "Claude Code isn't signed in."

    /// Is this the message of a failure from `claude` that signing in would fix?
    nonisolated static func isSignInFailure(_ text: String) -> Bool {
        text.range(of: #"not logged in|please (run )?/?log ?in|\brun /login\b|failed to authenticate|authentication_error|invalid (api key|bearer token)|invalid authentication|oauth (access )?token.{0,40}(expired|revoked|invalid)|(expired|revoked) oauth|\bAPI Error: 401\b"#,
                   options: [.regularExpression, .caseInsensitive]) != nil
    }

    // MARK: Sign in

    var signingIn: Bool { process != nil }

    func signIn(fromSettings: Bool = false) {
        stop()
        sheetInSettings = fromSettings; showingSheet = true
        link = nil; message = nil; failure = nil; output = ""; answeredAt = 0
        Task {
            let found = await Task.detached { ClaudeRunner.findBinary() }.value
            guard showingSheet, process == nil else { return }
            guard let bin = found else { failure = "Claude Code wasn't found. Install it, or set its path in Settings → Advanced."; return }
            start(bin)
        }
    }

    private func start(_ bin: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        p.arguments = ["auth", "login", "--claudeai"]
        p.currentDirectoryURL = FileManager.default.temporaryDirectory
        p.environment = ClaudeStatus.environment
        let stdin = Pipe(), out = Pipe()
        p.standardInput = stdin; p.standardOutput = out; p.standardError = out
        do { try p.run() } catch { failure = "Couldn't start claude: \(error.localizedDescription)"; return }
        process = p; input = stdin.fileHandleForWriting
        let reader = out.fileHandleForReading
        Thread.detachNewThread {
            while true {
                let data = reader.availableData
                if data.isEmpty { break }
                let text = String(decoding: data, as: UTF8.self)
                DispatchQueue.main.async { MainActor.assumeIsolated { ClaudeAuth.shared.received(text, from: p) } }
            }
            p.waitUntilExit()
            let code = p.terminationStatus
            DispatchQueue.main.async { MainActor.assumeIsolated { ClaudeAuth.shared.ended(p, code: code) } }
        }
        // Nobody approved it: don't leave the command waiting for ever.
        DispatchQueue.main.asyncAfter(deadline: .now() + 600) { [weak self] in
            guard let self, process === p else { return }
            stop(); failure = "The sign-in timed out."
        }
    }

    private func received(_ text: String, from p: Process) {
        guard process === p else { return }
        output += text
        // Only complete lines, so a link split across two reads isn't cut short.
        if link == nil, let end = output.lastIndex(of: "\n"),
           let r = output[..<end].range(of: #"https://\S+"#, options: .regularExpression) {
            link = URL(string: String(output[r]))
        }
        if answeredAt > 0 {
            let said = output.dropFirst(answeredAt).replacingOccurrences(of: "Paste code here if prompted >", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !said.isEmpty { message = String(said.suffix(300)) }
        }
    }

    /// The code the browser shows when it can't hand the sign-in back by itself.
    func submit(code: String) {
        let c = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !c.isEmpty, let input else { return }
        message = nil; answeredAt = output.count
        try? input.write(contentsOf: Data((c + "\n").utf8))
    }

    private func ended(_ p: Process, code: Int32) {
        guard process === p else { return }   // cancelled or replaced
        process = nil; input = nil
        Task {
            checking = false
            await refresh()
            guard showingSheet, process == nil else { return }
            if code == 0 && status?.signedIn != false {
                rejected = false; signIns += 1; showingSheet = false
            } else {
                let last = output.split(separator: "\n").last.map(String.init) ?? ""
                failure = "The sign-in didn't finish." + (last.isEmpty ? "" : "\n" + String(last.suffix(300)))
            }
        }
    }

    private func stop() {
        let p = process
        process = nil; input = nil
        if p?.isRunning == true { p?.terminate() }
    }

    /// Cancels (the previous sign-in stays as it was).
    func cancel() { stop(); showingSheet = false }
}

/// The sheet while signing in.
struct ClaudeSignInSheet: View {
    @State private var auth = ClaudeAuth.shared
    @State private var code = ""

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "sparkles").font(.system(size: 30)).foregroundStyle(Color.appAccent)
            Text("Sign in to Claude").font(.system(size: 16, weight: .semibold))
            if let failure = auth.failure {
                note(failure)
                HStack {
                    Button("Cancel") { auth.cancel() }.keyboardShortcut(.cancelAction)
                    Button("Try Again") { code = ""; auth.signIn(fromSettings: auth.sheetInSettings) }.keyboardShortcut(.defaultAction)
                }
            } else {
                note("Approve the sign-in in your browser. This window closes by itself when it's done.")
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(auth.link == nil ? "Starting…" : "Waiting for your browser…").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                if let link = auth.link {
                    Divider()
                    note("Browser didn't open, or it shows a code? Open the link and paste the code here.")
                    HStack {
                        Button("Open Link") { NSWorkspace.shared.open(link) }
                        Button("Copy Link") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(link.absoluteString, forType: .string) }
                    }
                    HStack(spacing: 6) {
                        TextField("Code", text: $code).textFieldStyle(.roundedBorder).onSubmit { auth.submit(code: code) }
                        Button("Submit") { auth.submit(code: code) }.disabled(code.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    if let m = auth.message { Text(m).font(.system(size: 11.5)).foregroundStyle(.orange).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true) }
                }
                Button("Cancel") { auth.cancel() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(26)
        .frame(width: 380)
    }

    private func note(_ s: String) -> some View {
        Text(s).font(.system(size: 12.5)).foregroundStyle(.secondary)
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
    }
}

extension View {
    /// Shows the sign-in sheet in the window it was started from.
    func claudeSignInSheet(inSettings: Bool) -> some View { modifier(ClaudeSignInPresenter(inSettings: inSettings)) }
}

private struct ClaudeSignInPresenter: ViewModifier {
    var inSettings: Bool
    @State private var auth = ClaudeAuth.shared
    func body(content: Content) -> some View {
        content.sheet(isPresented: Binding(get: { auth.showingSheet && auth.sheetInSettings == inSettings },
                                           set: { if !$0 && auth.showingSheet { auth.cancel() } })) { ClaudeSignInSheet() }
    }
}

/// The warning on Home when the sign-in is gone or about to end.
struct ClaudeSignInWarning: View {
    @State private var auth = ClaudeAuth.shared

    var body: some View {
        Group {
            if let w = auth.warning {
                HStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 16)).foregroundStyle(tint(w))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title(w)).font(.system(size: 13, weight: .semibold))
                        Text(detail(w)).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Button(label(w)) { auth.signIn() }.buttonStyle(.borderedProminent)
                }
                .padding(12)
                .background(tint(w).opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(tint(w).opacity(0.35)))
            }
        }
    }

    private func tint(_ w: ClaudeAuth.Warning) -> Color { if case .ends = w { .orange } else { .red } }
    private func label(_ w: ClaudeAuth.Warning) -> String { if case .ends = w { "Sign In Again" } else { "Sign In" } }
    private func title(_ w: ClaudeAuth.Warning) -> String {
        switch w {
        case .signedOut: "You're signed out of Claude"
        case .ended: "Your Claude sign-in has ended"
        case .ends(_, let days): days <= 0 ? "Your Claude sign-in ends today" : days == 1 ? "Your Claude sign-in ends tomorrow" : "Your Claude sign-in ends in \(days) days"
        }
    }
    private func detail(_ w: ClaudeAuth.Warning) -> String {
        switch w {
        case .signedOut, .ended: "Designs can't be generated until you sign in."
        case .ends(let end, _): "It ends by \(end.formatted(date: .abbreviated, time: .omitted)), possibly a few days sooner."
        }
    }
}

extension View {
    /// Keeps the sign-in status current while this view is up. (On the view around the warning: with nothing to warn
    /// about, the warning is empty and would never run a task of its own.)
    func checksClaudeSignIn() -> some View {
        task { await ClaudeAuth.shared.refreshIfStale() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                Task { await ClaudeAuth.shared.refreshIfStale() }
            }
    }
}

/// "Sign In" under an error about the sign-in; once signed in, "Send Again" (when the request is back in the composer).
struct ClaudeSignInRetry: View {
    var resend: (() -> Void)? = nil
    @State private var auth = ClaudeAuth.shared
    @State private var before: Int?

    var body: some View {
        HStack(spacing: 8) {
            if let before, auth.signIns > before {
                Label("Signed in", systemImage: "checkmark.circle.fill").font(.system(size: 12)).foregroundStyle(.green)
                if let resend { Button("Send Again", action: resend).buttonStyle(.borderedProminent) }
            } else {
                Button("Sign In") { auth.signIn() }.buttonStyle(.borderedProminent)
            }
        }
        .controlSize(.small)
        .onAppear { if before == nil { before = auth.signIns } }
    }
}
