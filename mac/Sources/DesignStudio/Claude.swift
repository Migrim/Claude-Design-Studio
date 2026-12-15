import Foundation
import os

enum GenEvent {
    case text(String)
    case thinking(String)
    case thinkingStarted
    case finished(stopReason: String?, model: String?)
    case usage(UsageRecord)
    case limits(PlanLimits)
    case toolUse(String)        // human-readable activity, e.g. "Reading tailwind.config.js"
    case liveTokens(input: Int, output: Int)   // running totals while streaming (output partly estimated)
    case session(String)                        // the Claude Code session this run belongs to (new, resumed or forked)
    case fileWriting(name: String, partial: String)   // a Write still streaming: the file's content so far
    case fileChanged(String)                    // a Write/Edit to this file (name inside the workspace) went through
    case toolFailed(String)                     // a tool call was refused or failed (Claude sees it and usually retries)
    case reply(String)                          // the run's final reply text (the last assistant message)
    case toolStarted(id: String, name: String)  // a tool call began streaming (its input isn't known yet)
    case toolCall(ToolInfo)                     // a tool call's input is complete
    case toolResult(ToolResult)                 // what a tool call returned
    case planChanged([PlanItem])                // Claude's to-do list (plan.md) changed
    case steered(text: String, detail: String?) // Claude picked up a message the user sent while it worked
    case context(used: Int, window: Int)        // how full the conversation's context is after a turn
    case compacted(before: Int, after: Int)     // the conversation was summarised to free up context
    case permission(PermissionRequest)          // Claude asks the user something (a question, a plan, network access)
    case workspaceChanged                       // a shell command ran in the working folder (files may have changed)
}

/// Something Claude Code needs the user to decide, like its prompts in the terminal.
struct PermissionRequest: Identifiable, Sendable, Equatable {
    struct Option: Sendable, Equatable, Hashable { var label: String; var description: String }
    struct Question: Sendable, Equatable, Hashable {
        var question: String
        var header: String
        var options: [Option]
        var multiSelect: Bool
    }
    /// A tool call no rule allows: "Run this command?", "Read this file?"
    struct ToolAsk: Sendable, Equatable {
        var tool: String
        var title: String          // "Run a command"
        var detail: String?        // the command, path or address
        var reason: String?        // why Claude Code asks (outside the folder, not allowed yet…)
        var rules: [String]        // what "Always allow" remembers, e.g. "Bash(npm install:*)"
        var updates: Data?         // the permission updates sent back for "Always allow" (this session)
    }
    enum Kind: Sendable, Equatable { case questions([Question]), plan(String), network(String), tool(ToolAsk) }
    var id: String          // the control request id
    var kind: Kind
    var input: Data         // the tool input (JSON), sent back with the answer
}

/// The user's answer to a `PermissionRequest`.
enum PermissionAnswer: Sendable {
    case answers([String: String])     // question → chosen label(s) or typed text
    case approve                       // plan approved / network allowed / tool allowed once
    case approveAlways                 // tool allowed, and the same kind of call from now on (this design)
    case deny(String)                  // plan: keep planning with this feedback; network: not allowed
}

/// What a run may do beyond the basics (agent runs on a design's working folder).
struct AgentOptions: Sendable {
    var appendSystem = false        // add to Claude Code's own system prompt instead of replacing it
    var bash = false                // sandboxed shell in the working folder
    var plugin: URL? = nil          // a plugin folder whose skills Claude can use (Skill tool)
    var projectSettings = false     // read CLAUDE.md from the working folder
    var planMode = false            // start in plan mode: Claude plans, the user approves before it changes anything
    var interactive = false         // questions, plans and network requests go to the user (else they're declined)
    var askQuestions = true         // Claude may ask questions (when interactive)
    var offline = false             // no web tools and no network for commands
    var readable: [URL] = []        // folders besides the working folder and `dirs` that Claude may read unasked (skills)
    var askTools = false            // other tool calls no rule allows go to the user too (else they're refused)
    var extraAllowed: [String] = [] // rules the user chose "Always allow" for
}

/// A tool call, described for the chat transcript.
struct ToolInfo: Sendable {
    var id: String
    var name: String
    var title: String          // "Edited index.html" (as it reads once done)
    var running: String        // "Editing index.html" (while it runs)
    var detail: String?
    var file: String?          // the workspace file it touches, if any
    var parent: String? = nil  // the subagent (Agent tool call) that made it
    var command: String? = nil // Bash: the full command
}

struct ToolResult: Sendable {
    var id: String
    var output: String
    var failed: Bool
    var hunks: [DiffHunk]?
    var added: Int?
    var removed: Int?
    var images: [String]? = nil   // image files Claude Code saved from the result (screenshots)
    var parent: String? = nil     // the subagent that made the call
}

/// Hosts sandboxed shell commands may reach without asking: package registries, CDNs and fonts.
let sandboxHosts = ["registry.npmjs.org", "registry.yarnpkg.com", "cdn.jsdelivr.net", "unpkg.com", "esm.sh", "cdnjs.cloudflare.com",
                    "fonts.googleapis.com", "fonts.gstatic.com", "github.com", "codeload.github.com", "objects.githubusercontent.com",
                    "raw.githubusercontent.com", "pypi.org", "files.pythonhosted.org", "images.unsplash.com", "picsum.photos"]

/// Claude Code's own to-do tools (TaskCreate/TaskUpdate/…): shown as the to-do list, not as steps.
let todoTools: Set<String> = ["TaskCreate", "TaskUpdate", "TaskList", "TaskGet"]

/// How a run relates to Claude Code's saved conversations.
enum SessionMode {
    case new(String)                     // start a saved session with this id
    case resume(String, fork: Bool)      // continue a saved session (fork = branch off into a new id)
}

struct ClaudeError: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

/// The session to resume no longer exists (other Mac, cleared ~/.claude, …). Callers start a fresh one.
struct SessionMissingError: LocalizedError {
    var errorDescription: String? { "The saved Claude conversation for this design wasn't found." }
}

/// Runs the local `claude` CLI (Claude Code) headlessly, using the user's existing login.
final class ClaudeRunner: @unchecked Sendable {
    private var process: Process?

    /// The path typed in Settings, with "~" expanded ("" = find it automatically).
    static var customPath: String {
        ((UserDefaults.standard.string(forKey: "claudePath") ?? "").trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
    }

    static func isRunnable(_ path: String) -> Bool {
        var folder: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &folder) && !folder.boolValue
            && FileManager.default.isExecutableFile(atPath: path)
    }

    static func findBinary() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let custom = customPath
        let candidates = [custom, "\(home)/.local/bin/claude", "\(home)/.claude/local/claude",
                          "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
        if let hit = candidates.first(where: { !$0.isEmpty && isRunnable($0) }) { return hit }
        // Last resort: ask a login shell (slow, so remembered while the file is still there).
        if let c = shellHit.withLock({ $0 }), isRunnable(c) { return c }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-lc", "command -v claude"]
        let out = Pipe(); p.standardOutput = out; p.standardError = Pipe()
        try? p.run(); p.waitUntilExit()
        let path = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !path.isEmpty { shellHit.withLock { $0 = path } }
        return path.isEmpty ? nil : path
    }
    private static let shellHit = OSAllocatedUnfairLock<String?>(initialState: nil)

    // stdin stays open while a run works, so the user can send more messages into it (steering) or stop it
    // cleanly. It closes once a turn ends with every sent message picked up.
    private let inLock = NSLock()
    private var input: FileHandle?
    private var sent = 0                // user messages written to stdin
    private var interruptRequested = false

    /// Kills the process: its current turn is lost (use `interrupt()` to stop and keep the work).
    func cancel() { process?.terminate() }

    /// Sends another user message into the running conversation. Claude picks it up at its next step
    /// (after the current tool call), within the same turn. Returns false when the run is already ending.
    @discardableResult
    func send(_ content: [[String: Any]]) -> Bool {
        let msg: [String: Any] = ["type": "user", "message": ["role": "user", "content": content]]
        guard var line = try? JSONSerialization.data(withJSONObject: msg) else { return false }
        line.append(0x0A)
        inLock.lock(); defer { inLock.unlock() }
        guard let h = input, !interruptRequested else { return false }
        do { try h.write(contentsOf: line) } catch { return false }
        sent += 1
        return true
    }

    /// Stops the current turn the way Esc does in Claude Code: the work so far stays, in the files and in the
    /// saved conversation, and the run ends normally (stop reason "interrupted"). Kills it if it doesn't stop.
    func interrupt() {
        inLock.lock()
        let h = input
        interruptRequested = true
        inLock.unlock()
        guard let h, process?.isRunning == true else { cancel(); return }
        let req: [String: Any] = ["type": "control_request", "request_id": UUID().uuidString,
                                  "request": ["subtype": "interrupt"]]
        if var line = try? JSONSerialization.data(withJSONObject: req) {
            line.append(0x0A)
            try? h.write(contentsOf: line)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            if self?.process?.isRunning == true { self?.cancel() }
        }
    }

    var wasInterrupted: Bool { inLock.lock(); defer { inLock.unlock() }; return interruptRequested }

    /// Answers a permission request Claude Code sent (`control_request` / `can_use_tool`).
    fileprivate func respond(_ requestID: String, _ response: [String: Any]) {
        let msg: [String: Any] = ["type": "control_response",
                                  "response": ["subtype": "success", "request_id": requestID, "response": response]]
        guard var line = try? JSONSerialization.data(withJSONObject: msg) else { return }
        line.append(0x0A)
        inLock.lock(); defer { inLock.unlock() }
        try? input?.write(contentsOf: line)
    }

    /// The user's answer to a question, plan or network request.
    func answer(_ req: PermissionRequest, _ a: PermissionAnswer) {
        var input = (try? JSONSerialization.jsonObject(with: req.input) as? [String: Any]) ?? [:]
        switch (req.kind, a) {
        case (.questions, .answers(let answers)):
            input["answers"] = answers
            respond(req.id, ["behavior": "allow", "updatedInput": input])
        case (.plan, .approve):
            // Leaving plan mode: from here on Claude works normally.
            respond(req.id, ["behavior": "allow", "updatedInput": input,
                             "updatedPermissions": [["type": "setMode", "mode": "default", "destination": "session"]]])
        case (.network, .approve):
            respond(req.id, ["behavior": "allow", "updatedInput": input])
        case (.tool, .approve):
            respond(req.id, ["behavior": "allow", "updatedInput": input])
        case (.tool(let ask), .approveAlways):
            var r: [String: Any] = ["behavior": "allow", "updatedInput": input]
            if let d = ask.updates, let u = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]], !u.isEmpty { r["updatedPermissions"] = u }
            respond(req.id, r)
        case (_, .deny(let why)):
            respond(req.id, ["behavior": "deny", "message": why])
        default:
            respond(req.id, ["behavior": "deny", "message": "The user dismissed this."])
        }
    }

    /// A turn ended (`result`): close stdin unless a message is still waiting to be picked up, in which case
    /// Claude runs another turn for it.
    fileprivate func turnEnded(echoed: Int, failed: Bool) {
        inLock.lock(); defer { inLock.unlock() }
        guard let h = input else { return }
        if failed || interruptRequested || echoed >= sent || echoed == 0 {
            try? h.close(); input = nil
        }
    }

    /// Where system prompts are written for the length of a run.
    static let promptFolder = FileManager.default.temporaryDirectory.appendingPathComponent("DesignStudioPrompts")

    /// - tools: Claude Code tools to give and allow (e.g. ["Read","Glob","Grep","WebFetch"]); empty = none.
    /// - dirs: extra folders Claude may read.
    /// - workspace: the design's working folder. When set it is the working directory and Claude gets Write/Edit,
    ///   limited to top-level .html files in it (everything else is refused).
    /// - session: save the conversation (new id) or continue one; nil = a one-off run that isn't saved.
    /// - mcp: an `--mcp-config` JSON (the app's own tool server) and the MCP tools from it to allow.
    func run(system: String, model: String, effort: String, content: [[String: Any]],
             tools: [String] = [], dirs: [URL] = [], workspace: URL? = nil,
             session: SessionMode? = nil, mcp: (config: String, tools: [String])? = nil,
             options: AgentOptions = AgentOptions()) -> AsyncThrowingStream<GenEvent, Error> {
        AsyncThrowingStream { continuation in
            guard let bin = Self.findBinary() else {
                continuation.finish(throwing: ClaudeError(message: "Couldn't find the `claude` command. Install Claude Code, or set its path in Settings."))
                return
            }
            let p = Process()
            p.executableURL = URL(fileURLWithPath: bin)
            p.currentDirectoryURL = workspace ?? dirs.first ?? FileManager.default.temporaryDirectory
            var all = tools
            if workspace != nil { for t in ["Read", "Write", "Edit"] where !all.contains(t) { all.append(t) } }
            if options.bash, !all.contains("Bash") { all.append("Bash") }
            if options.plugin != nil, !all.contains("Skill") { all.append("Skill") }
            if options.interactive {
                for t in (options.askQuestions ? ["AskUserQuestion"] : []) + ["ExitPlanMode"] where !all.contains(t) { all.append(t) }
            }
            var args = ["-p", "--input-format", "stream-json", "--output-format", "stream-json",
                        "--include-partial-messages", "--verbose", "--replay-user-messages",
                        "--tools", all.joined(separator: ","), "--strict-mcp-config",
                        "--model", model, "--effort", effort,
                        "--thinking-display", "summarized"]
            // The system prompt goes in a file: on the command line it would show in `ps` and count against the size limit.
            let promptFile = Self.promptFolder.appendingPathComponent(UUID().uuidString + ".txt")
            if (try? FileManager.default.createDirectory(at: Self.promptFolder, withIntermediateDirectories: true)) != nil,
               (try? system.write(to: promptFile, atomically: true, encoding: .utf8)) != nil {
                args += [options.appendSystem ? "--append-system-prompt-file" : "--system-prompt-file", promptFile.path]
            } else {
                args += [options.appendSystem ? "--append-system-prompt" : "--system-prompt", system]
            }
            if let mcp { args += ["--mcp-config", mcp.config] }
            // Only the design's own settings (its CLAUDE.md): the user's personal Claude Code setup (hooks, plugins,
            // permissions) stays out of design runs.
            if options.projectSettings { args += ["--setting-sources", "project"] }
            if let plugin = options.plugin { args += ["--plugin-dir", plugin.path] }
            if options.planMode { args += ["--permission-mode", "plan"] }
            // Tool calls no rule allows come to the app (see `handlePermission`) instead of being refused outright.
            if workspace != nil { args += ["--permission-prompt-tool", "stdio"] }
            if options.bash {
                let settings: [String: Any] = ["sandbox": ["enabled": true, "autoAllowBashIfSandboxed": true, "allowUnsandboxedCommands": false,
                                                           "network": ["allowedDomains": options.offline ? [] : sandboxHosts]]]
                if let d = try? JSONSerialization.data(withJSONObject: settings), let j = String(data: d, encoding: .utf8) { args += ["--settings", j] }
            }
            switch session {
            case nil: args.append("--no-session-persistence")
            case .new(let id): args += ["--session-id", id]
            case .resume(let id, let fork): args += ["--resume", id] + (fork ? ["--fork-session"] : [])
            }
            // Each rule is its own argument, so folder paths with spaces stay intact.
            var allowed = tools.filter { $0 != "Write" && $0 != "Edit" } + (mcp?.tools ?? [])
            var denied: [String] = []
            if let ws = workspace {
                // Reading is pre-approved only in the design's folder, the extra folders and the skills; anywhere
                // else is a permission request like any other.
                allowed.removeAll { ["Read", "Glob", "Grep"].contains($0) }
                for dir in [ws] + dirs + options.readable {
                    for path in Set([dir.standardizedFileURL.path, Self.realPath(dir.path)]) { allowed.append("Read(/\(path)/**)") }
                }
                // "//abs/path" is Claude Code's syntax for an absolute path in a permission rule.
                let base = "/" + ws.standardizedFileURL.path
                allowed += ["Write(\(base)/**)", "Edit(\(base)/**)"]
                denied += ["Write(\(base)/.claude/**)", "Edit(\(base)/.claude/**)"]
            }
            allowed.removeAll { $0 == "Bash" || $0 == "Skill" || $0 == "AskUserQuestion" || $0 == "ExitPlanMode" }
            if options.bash { allowed.append("Bash") }   // the sandbox keeps it inside the folder
            allowed += options.extraAllowed.filter { !$0.hasPrefix("dir:") && !(options.offline && $0.hasPrefix("Web")) }
            if options.offline { denied += ["WebFetch", "WebSearch"] }
            if !allowed.isEmpty { args.append("--allowedTools"); args += allowed }
            if !denied.isEmpty { args.append("--disallowedTools"); args += denied }
            for d in dirs where d.standardizedFileURL != workspace?.standardizedFileURL { args += ["--add-dir", d.path] }
            // Folders the user chose "Always allow" for (see `PermissionRequest.ToolAsk`).
            for r in options.extraAllowed where r.hasPrefix("dir:") { args += ["--add-dir", String(r.dropFirst(4))] }
            p.arguments = args
            var env = ProcessInfo.processInfo.environment
            for k in env.keys where k == "CLAUDECODE" || k.hasPrefix("CLAUDE_CODE_") { env.removeValue(forKey: k) }
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            env["PATH"] = "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:" + (env["PATH"] ?? "")
            p.environment = env

            let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
            p.standardInput = stdin; p.standardOutput = stdout; p.standardError = stderr

            let state = ParseState()
            state.workspace = workspace?.standardizedFileURL.path
            state.runner = self
            state.fallbackModel = model
            state.interactive = options.interactive
            state.askTools = options.askTools
            state.askQuestions = options.askQuestions
            state.offline = options.offline
            continuation.onTermination = { [weak p] _ in if p?.isRunning == true { p?.terminate() } }

            inLock.lock(); input = stdin.fileHandleForWriting; sent = 0; interruptRequested = false; inLock.unlock()
            do {
                try p.run()
                self.process = p
            } catch {
                try? FileManager.default.removeItem(at: promptFile)
                continuation.finish(throwing: ClaudeError(message: "Couldn't start claude: \(error.localizedDescription)"))
                return
            }

            // Drain stderr on its own thread so it can never block the child.
            let errHandle = stderr.fileHandleForReading
            let errDone = DispatchSemaphore(value: 0)
            Thread.detachNewThread {
                let data = errHandle.readDataToEndOfFile()
                state.setStderr(data)
                errDone.signal()
            }

            // Blocking reader thread for stdout: parse JSON lines as they arrive, then wait for exit.
            let outHandle = stdout.fileHandleForReading
            Thread.detachNewThread {
                while true {
                    // availableData blocks until *some* bytes arrive and returns them immediately (empty = EOF).
                    let chunk = outHandle.availableData
                    if chunk.isEmpty { break }
                    for obj in state.feed(chunk) { Self.handle(obj, state: state, continuation: continuation) }
                }
                p.waitUntilExit()
                try? FileManager.default.removeItem(at: promptFile)
                errDone.wait()
                self.turnEnded(echoed: .max, failed: true)   // make sure stdin is closed
                let proc = p
                let interrupted = self.wasInterrupted
                let errors = (state.result?["errors"] as? [String]) ?? []
                if errors.contains(where: { $0.localizedCaseInsensitiveContains("No conversation found") }) {
                    continuation.finish(throwing: SessionMissingError()); return
                }
                if interrupted, state.result != nil {
                    // Stopped on request: the turn ended cleanly and its work is kept.
                    let text = state.replies.last ?? ""
                    if !text.isEmpty { continuation.yield(.reply(text)) }
                    continuation.yield(.finished(stopReason: "interrupted", model: state.model))
                    continuation.finish(); return
                }
                if proc.terminationReason == .uncaughtSignal {
                    continuation.finish(throwing: CancellationError()); return
                }
                if let r = state.result, (r["is_error"] as? Bool) != true {
                    continuation.yield(.reply(state.replies.last ?? ""))
                    continuation.yield(.finished(stopReason: state.stopReason ?? r["stop_reason"] as? String, model: state.model))
                    continuation.finish()
                    Task { @MainActor in ClaudeAuth.shared.requestWorked() }
                } else {
                    var msg = (state.result?["result"] as? String) ?? errors.first ?? String(data: state.stderrData, encoding: .utf8) ?? ""
                    msg = msg.trimmingCharacters(in: .whitespacesAndNewlines)
                    if msg.isEmpty { msg = "claude exited with code \(proc.terminationStatus)" }
                    if ClaudeAuth.isSignInFailure(msg) {
                        msg = ClaudeAuth.errorPrefix + " Sign in and try again.\n\n" + msg
                        Task { @MainActor in ClaudeAuth.shared.requestRejected() }
                    }
                    continuation.finish(throwing: ClaudeError(message: String(msg.prefix(600))))
                }
            }

            // Send the request. stdin stays open (see `turnEnded`).
            if !send(content) {
                p.terminate()
            }
        }
    }

    /// Human-readable title and detail of a tool call.
    private static func describe(id: String, name: String, input: [String: Any], state: ParseState) -> ToolInfo {
        let path = input["file_path"] as? String ?? ""
        let file = state.workspaceName(path)
        func short(_ s: String) -> String {
            if let f = state.workspaceName(s) { return f }
            return s.split(separator: "/").suffix(2).joined(separator: "/")
        }
        func folder(_ s: String?) -> String? {
            guard let s, !s.isEmpty, s != state.workspace else { return nil }
            return "in " + (s.split(separator: "/").last.map(String.init) ?? s)
        }
        let target = path.isEmpty ? "a file" : short(path)
        switch name {
        case "Read":
            var detail: String?
            if let off = (input["offset"] as? NSNumber)?.intValue { detail = "from line \(off)" }
            return ToolInfo(id: id, name: name, title: "Read " + target, running: "Reading " + target, detail: detail, file: file)
        case "Write" where file == "plan.md":
            defer { state.planWritten = true }
            return state.planWritten
                ? ToolInfo(id: id, name: "Plan", title: "Updated the plan", running: "Updating the plan", detail: nil, file: file)
                : ToolInfo(id: id, name: "Plan", title: "Made a plan", running: "Planning", detail: nil, file: file)
        case "Edit" where file == "plan.md":
            return ToolInfo(id: id, name: "Plan", title: "Updated the plan", running: "Updating the plan", detail: nil, file: file)
        case "Write":
            return ToolInfo(id: id, name: name, title: "Wrote " + target, running: "Writing " + target, detail: nil, file: file)
        case "Edit":
            return ToolInfo(id: id, name: name, title: "Edited " + target, running: "Editing " + target,
                            detail: (input["replace_all"] as? Bool) == true ? "all occurrences" : nil, file: file)
        case "Glob":
            let pat = input["pattern"] as? String ?? "files"
            return ToolInfo(id: id, name: name, title: "Listed " + pat, running: "Listing " + pat, detail: folder(input["path"] as? String), file: nil)
        case "Grep":
            let pat = String((input["pattern"] as? String ?? "").prefix(40))
            return ToolInfo(id: id, name: name, title: "Searched for “\(pat)”", running: "Searching for " + pat,
                            detail: folder(input["path"] as? String) ?? (input["glob"] as? String).map { "in " + $0 }, file: nil)
        case "Agent", "Task":
            let what = (input["description"] as? String) ?? "Subagent"
            return ToolInfo(id: id, name: "Agent", title: what, running: what,
                            detail: (input["subagent_type"] as? String).map { $0 == "general-purpose" ? "agent" : $0 }, file: nil)
        case DesignTools.screenshotTool:
            let page = (input["page"] as? String).map { URL(fileURLWithPath: $0).lastPathComponent } ?? "index.html"
            let slide = (input["slide"] as? NSNumber)?.intValue
            let what = slide.map { "slide \($0)" } ?? page
            return ToolInfo(id: id, name: "Screenshot", title: "Took a screenshot of " + what, running: "Taking a screenshot of " + what,
                            detail: input["device"] as? String == "mobile" ? "mobile" : nil, file: nil)
        case DesignTools.captureTool:
            let host = (input["url"] as? String).flatMap { URL(string: $0.contains("://") ? $0 : "https://" + $0)?.host } ?? (input["url"] as? String) ?? "a site"
            return ToolInfo(id: id, name: "CaptureSite", title: "Captured " + host, running: "Capturing " + host,
                            detail: (input["selector"] as? String) ?? (input["device"] as? String == "mobile" ? "mobile" : nil), file: nil)
        case "Bash":
            let cmd = (input["command"] as? String ?? "").replacingOccurrences(of: (state.workspace ?? "\u{0}") + "/", with: "")
            let what = (input["description"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? String(cmd.prefix(60))
            var info = ToolInfo(id: id, name: name, title: what, running: what,
                                detail: String(cmd.split(separator: "\n").first?.prefix(80) ?? ""), file: nil)
            info.command = cmd
            return info
        case "Skill":
            let skill = (input["skill"] as? String ?? "").replacingOccurrences(of: "studio:", with: "")
            return ToolInfo(id: id, name: name, title: "Used the \(skill) skill", running: "Loading the \(skill) skill", detail: nil, file: nil)
        case "AskUserQuestion":
            let qs = (input["questions"] as? [[String: Any]]) ?? []
            let first = (qs.first?["question"] as? String) ?? "a question"
            return ToolInfo(id: id, name: name, title: qs.count > 1 ? "Asked you \(qs.count) questions" : "Asked: " + first,
                            running: "Waiting for your answer", detail: nil, file: nil)
        case "ExitPlanMode":
            return ToolInfo(id: id, name: name, title: "Proposed a plan", running: "Waiting for you to approve the plan", detail: nil, file: nil)
        case "WebSearch":
            let q = String((input["query"] as? String ?? "").prefix(60))
            return ToolInfo(id: id, name: name, title: "Searched the web for “\(q)”", running: "Searching the web for " + q, detail: nil, file: nil)
        case "WebFetch":
            let url = input["url"] as? String ?? ""
            let host = URL(string: url)?.host?.replacingOccurrences(of: "www.", with: "") ?? url
            return ToolInfo(id: id, name: name, title: "Read " + host, running: "Reading " + host,
                            detail: URL(string: url).map { $0.path.count > 1 ? String($0.path.prefix(50)) : "" }.flatMap { $0.isEmpty ? nil : $0 }, file: nil)
        default:
            return ToolInfo(id: id, name: name, title: name, running: name, detail: nil, file: nil)
        }
    }

    /// A tool call no permission rule allowed. Questions, plans and network access go to the user (when the run is
    /// interactive); skills from the app's plugin are fine; anything else is refused, like a denied prompt.
    private static func handlePermission(_ rid: String, _ req: [String: Any], state: ParseState,
                                         continuation: AsyncThrowingStream<GenEvent, Error>.Continuation) {
        let tool = req["tool_name"] as? String ?? ""
        let input = req["input"] as? [String: Any] ?? [:]
        let data = (try? JSONSerialization.data(withJSONObject: input)) ?? Data("{}".utf8)
        func allow() { state.runner?.respond(rid, ["behavior": "allow", "updatedInput": input]) }
        func deny(_ m: String) { state.runner?.respond(rid, ["behavior": "deny", "message": m]) }
        switch tool {
        case "Skill":
            if (input["skill"] as? String ?? "").hasPrefix("studio:") { allow() } else { deny("Only the studio:* skills are available here.") }
        case "AskUserQuestion":
            guard state.interactive, state.askQuestions else { deny("The user can't answer questions during this run. Decide yourself and say what you assumed."); return }
            let qs: [PermissionRequest.Question] = ((input["questions"] as? [[String: Any]]) ?? []).map { q in
                .init(question: q["question"] as? String ?? "", header: q["header"] as? String ?? "",
                      options: ((q["options"] as? [[String: Any]]) ?? []).map { .init(label: $0["label"] as? String ?? "", description: $0["description"] as? String ?? "") },
                      multiSelect: q["multiSelect"] as? Bool ?? false)
            }
            continuation.yield(.permission(PermissionRequest(id: rid, kind: .questions(qs), input: data)))
        case "ExitPlanMode":
            guard state.interactive else { allow(); return }
            continuation.yield(.permission(PermissionRequest(id: rid, kind: .plan(input["plan"] as? String ?? ""), input: data)))
        case "SandboxNetworkAccess":
            guard state.interactive, state.askTools, !state.offline else { deny("Network access to this host isn't allowed in this run."); return }
            continuation.yield(.permission(PermissionRequest(id: rid, kind: .network(input["host"] as? String ?? "?"), input: data)))
        default:
            // Anything else no rule allows (a file outside the folder, a command the sandbox doesn't cover, a web page…):
            // the user decides, like the Allow / Deny prompts of Claude Code.
            guard state.interactive, state.askTools else {
                let path = input["file_path"] as? String
                deny(path != nil ? "Not allowed: you can only change files inside your working folder (and not .claude/)."
                                 : "\(tool) isn't available here.")
                return
            }
            let ask = toolAsk(tool: tool, input: input, req: req, state: state)
            continuation.yield(.permission(PermissionRequest(id: rid, kind: .tool(ask), input: data)))
        }
    }

    /// The real path with every symlink resolved (/tmp → /private/tmp; Foundation's resolvingSymlinksInPath undoes that one).
    fileprivate static func realPath(_ p: String) -> String {
        var buf = [CChar](repeating: 0, count: Int(PATH_MAX))
        return realpath(p, &buf) != nil ? String(cString: buf) : p
    }

    /// How a tool call no rule allowed reads on the approval card, and what "Always allow" would remember.
    fileprivate static func toolAsk(tool: String, input: [String: Any], req: [String: Any], state: ParseState) -> PermissionRequest.ToolAsk {
        func rel(_ p: String) -> String { state.workspaceName(p) ?? p }
        let path = input["file_path"] as? String ?? input["path"] as? String
        var title = "Use \(tool)", detail: String?
        switch tool {
        case "Bash":
            title = "Run a command"
            detail = (input["command"] as? String).map { $0.replacingOccurrences(of: (state.workspace ?? "\u{0}") + "/", with: "") }
        case "Read": title = "Read a file"; detail = path.map(rel)
        case "Write": title = "Write a file"; detail = path.map(rel)
        case "Edit": title = "Edit a file"; detail = path.map(rel)
        case "Glob", "Grep":
            title = "Search files"; detail = [input["pattern"] as? String, path.map(rel)].compactMap { $0 }.joined(separator: " in ")
        case "WebFetch": title = "Open a web page"; detail = input["url"] as? String
        case "WebSearch": title = "Search the web"; detail = input["query"] as? String
        default:
            if tool.hasPrefix("mcp__") {
                let parts = tool.split(separator: "_", omittingEmptySubsequences: true).map(String.init)
                title = "Use " + (parts.last ?? tool)
                if parts.count > 2 { detail = "from " + parts[1] }
            }
        }
        var reason = req["decision_reason"] as? String
        if reason == nil, let blocked = req["blocked_path"] as? String { reason = "Outside the design's folder: " + blocked }
        // "Always allow", kept to this session (never written into the design's files) and remembered by the app for the design.
        // A file outside the working folder: its folder joins the working folders, and the tool may use it ("dir:/path" + a rule).
        // Anything else: the rules Claude Code suggests, or one of our own as narrow as makes sense.
        var updates: [[String: Any]] = []
        var rules: [String] = []
        if let p = path, ["Read", "Write", "Edit", "Glob", "Grep"].contains(tool) {
            let dir = URL(fileURLWithPath: p).deletingLastPathComponent().path
            let real = realPath(dir)
            // Claude Code matches the real path: /tmp is /private/tmp.
            let contents = Array(NSOrderedSet(array: [real, dir]).array as? [String] ?? [real])
            // Claude Code's file rules are Edit(path) (they cover Write too) and Read(path); a Write(path) rule isn't matched.
            let ruleTool = tool == "Write" || tool == "Edit" ? "Edit" : tool
            updates = [["type": "addDirectories", "directories": [real], "destination": "session"],
                       ["type": "addRules", "behavior": "allow", "destination": "session",
                        "rules": contents.map { ["toolName": ruleTool, "ruleContent": "//" + $0.dropFirst() + "/**"] }]]
            rules = ["dir:" + real] + contents.map { "\(ruleTool)(//" + $0.dropFirst() + "/**)" }
        } else {
            for s in (req["permission_suggestions"] as? [[String: Any]]) ?? [] where s["type"] as? String == "addRules" && (s["behavior"] as? String ?? "allow") == "allow" {
                var u = s; u["destination"] = "session"; u["behavior"] = "allow"; updates.append(u)
            }
            if updates.isEmpty {
                let rule: [String: Any] = tool == "Bash" && input["command"] is String ? ["toolName": tool, "ruleContent": input["command"] as Any] : ["toolName": tool]
                updates = [["type": "addRules", "rules": [rule], "behavior": "allow", "destination": "session"]]
            }
            for u in updates {
                for r in (u["rules"] as? [[String: Any]]) ?? [] {
                    guard let name = r["toolName"] as? String else { continue }
                    rules.append((r["ruleContent"] as? String).map { "\(name)(\($0))" } ?? name)
                }
            }
        }
        return .init(tool: tool, title: title, detail: detail, reason: reason, rules: rules,
                     updates: try? JSONSerialization.data(withJSONObject: updates))
    }

    /// The diff of an Edit (its old and new text, placed where the new text now is) or a Write (the file before and after).
    static func fallbackDiff(call: (name: String, path: String, lines: Int?), edit: (old: String?, new: String?, before: String?),
                                     original: String?) -> [DiffHunk]? {
        guard let new = edit.new else { return nil }
        if call.name == "Write" {
            let before = original ?? edit.before ?? ""
            return before.isEmpty ? nil : LineDiff.hunks(old: before, new: new)
        }
        guard let old = edit.old else { return nil }
        var hunks = LineDiff.hunks(old: old, new: new, context: 1)
        if let now = try? String(contentsOfFile: call.path, encoding: .utf8), let r = now.range(of: new) {
            let offset = now[..<r.lowerBound].reduce(0) { $1 == "\n" ? $0 + 1 : $0 }
            hunks = hunks.map { DiffHunk(oldStart: $0.oldStart + offset, newStart: $0.newStart + offset, lines: $0.lines) }
        }
        return hunks
    }

    private static func handle(_ o: [String: Any], state: ParseState, continuation: AsyncThrowingStream<GenEvent, Error>.Continuation) {
        switch o["type"] as? String {
        case "stream_event":
            // A subagent's own stream: its finished steps arrive as messages (below), its text isn't the reply.
            if o["parent_tool_use_id"] is String { return }
            guard let ev = o["event"] as? [String: Any], let t = ev["type"] as? String else { return }
            if t == "message_start", let msg = ev["message"] as? [String: Any] {
                if let m = msg["model"] as? String { state.model = m }
                let u = msg["usage"] as? [String: Any] ?? [:]
                func n(_ k: String) -> Int { (u[k] as? NSNumber)?.intValue ?? 0 }
                state.startMessage(input: n("input_tokens") + n("cache_read_input_tokens") + n("cache_creation_input_tokens"),
                                   output: n("output_tokens"))
                continuation.yield(state.live)
            }
            if t == "message_delta", let out = ((ev["usage"] as? [String: Any])?["output_tokens"] as? NSNumber)?.intValue {
                state.setOutput(out); continuation.yield(state.live)
            }
            if t == "content_block_start", let block = ev["content_block"] as? [String: Any] {
                if block["type"] as? String == "thinking" { continuation.yield(.thinkingStarted) }
                if block["type"] as? String == "tool_use" {
                    let name = block["name"] as? String ?? ""
                    state.startTool(index: (ev["index"] as? NSNumber)?.intValue ?? -1, name: name)
                    if let id = block["id"] as? String, !todoTools.contains(name) { continuation.yield(.toolStarted(id: id, name: name)) }
                }
            }
            if t == "content_block_delta", let d = ev["delta"] as? [String: Any] {
                if d["type"] as? String == "text_delta", let s = d["text"] as? String {
                    continuation.yield(.text(s)); if state.addStreamed(s.count) { continuation.yield(state.live) }
                }
                if d["type"] as? String == "thinking_delta", let s = d["thinking"] as? String, !s.isEmpty {
                    continuation.yield(.thinking(s)); if state.addStreamed(s.count) { continuation.yield(state.live) }
                }
                if d["type"] as? String == "input_json_delta", let s = d["partial_json"] as? String {
                    if state.addStreamed(s.count) { continuation.yield(state.live) }
                    // A Write into the workspace: stream the file as it's written (a few times a second).
                    if let w = state.toolDelta(index: (ev["index"] as? NSNumber)?.intValue ?? -1, s) {
                        continuation.yield(.fileWriting(name: w.name, partial: w.content))
                    }
                }
            }
            if t == "message_delta", let r = (ev["delta"] as? [String: Any])?["stop_reason"] as? String { state.stopReason = r }
        case "assistant":
            // Complete assistant messages carry finished tool calls: surface them as activity.
            let parent = o["parent_tool_use_id"] as? String
            for b in ((o["message"] as? [String: Any])?["content"] as? [[String: Any]]) ?? [] where b["type"] as? String == "tool_use" {
                let input = b["input"] as? [String: Any] ?? [:]
                let name = b["name"] as? String ?? "Tool"
                let path = input["file_path"] as? String ?? ""
                let id = b["id"] as? String ?? UUID().uuidString
                state.toolCalls[id] = (name, path, (input["content"] as? String).map { $0.components(separatedBy: "\n").count })
                if name == "Edit" || name == "Write" {
                    // Kept to work out the diff when Claude Code doesn't send one.
                    state.editInputs[id] = (input["old_string"] as? String, input["new_string"] as? String ?? input["content"] as? String,
                                            name == "Write" ? (try? String(contentsOfFile: path, encoding: .utf8)) : nil)
                }
                if todoTools.contains(name) { state.todoInputs[id] = input; continue }
                var info = Self.describe(id: id, name: name, input: input, state: state)
                info.parent = parent
                continuation.yield(.toolCall(info))
                if parent == nil { continuation.yield(.toolUse(info.name == "Agent" ? "Agent: " + info.running : info.running)) }
            }
        case "user" where o["isReplay"] as? Bool == true:
            // A message we sent, echoed when Claude picks it up. The first is the request itself; later ones are
            // messages the user sent while Claude worked.
            state.echoed += 1
            if state.echoed > 1 {
                // Our steering message: attachments, an optional <selected_element> block, then the typed text last.
                let blocks = ((o["message"] as? [String: Any])?["content"] as? [[String: Any]]) ?? []
                let texts = blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
                let files = blocks.filter { $0["type"] as? String == "image" || $0["type"] as? String == "document" }.count
                    + texts.filter { $0.hasPrefix("<attached_file") }.count
                var detail: [String] = []
                if files > 0 { detail.append("\(files) attachment\(files == 1 ? "" : "s")") }
                if let sel = texts.first(where: { $0.hasPrefix("<selected_element") }),
                   let r = sel.range(of: #"selector="([^"]*)""#, options: .regularExpression) {
                    detail.append("on " + sel[r].dropFirst(10).dropLast())
                }
                continuation.yield(.steered(text: texts.last ?? "", detail: detail.isEmpty ? nil : detail.joined(separator: " · ")))
            }
        case "user":
            // Tool results: the transcript gets every result; files that changed and failures are reported too.
            let blocks = ((o["message"] as? [String: Any])?["content"] as? [[String: Any]]) ?? []
            let results = blocks.filter { $0["type"] as? String == "tool_result" }
            for b in results {
                guard let id = b["tool_use_id"] as? String else { continue }
                let failed = (b["is_error"] as? Bool) == true
                let extra0 = results.count == 1 ? o["tool_use_result"] as? [String: Any] : nil
                if let call = state.toolCalls[id], todoTools.contains(call.name) {
                    if !failed, state.applyTodo(call.name, input: state.todoInputs[id] ?? [:], result: extra0) {
                        continuation.yield(.planChanged(state.todoItems))
                    }
                    continue
                }
                // A subagent started in the background: its step stays running until its notification (below).
                if extra0?["isAsync"] as? Bool == true { continue }
                var text = (b["content"] as? String) ?? ((b["content"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined(separator: "\n")) ?? ""
                text = text.replacingOccurrences(of: "<tool_use_error>", with: "").replacingOccurrences(of: "</tool_use_error>", with: "")
                if let ws = state.workspace { text = text.replacingOccurrences(of: ws + "/", with: "") }
                // Images in a result (screenshots) come as "[Image: source: <file Claude Code saved>]".
                var images: [String] = []
                text = text.components(separatedBy: "\n").filter { line in
                    let t = line.trimmingCharacters(in: .whitespaces)
                    guard t.hasPrefix("[Image: source: "), t.hasSuffix("]") else { return true }
                    images.append(String(t.dropFirst("[Image: source: ".count).dropLast()))
                    return false
                }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                // Structured details (diffs) only come with a message that carries a single result.
                let extra = results.count == 1 ? o["tool_use_result"] as? [String: Any] : nil
                var result = ToolResult(id: id, output: Transcript.clip(text, state.toolCalls[id]?.name == "Bash" ? 24000 : 4000), failed: failed)
                result.parent = o["parent_tool_use_id"] as? String
                if !images.isEmpty { result.images = images }
                if let patch = extra?["structuredPatch"] as? [[String: Any]], !patch.isEmpty {
                    let hunks = patch.map { h in
                        DiffHunk(oldStart: (h["oldStart"] as? NSNumber)?.intValue ?? 0, newStart: (h["newStart"] as? NSNumber)?.intValue ?? 0,
                                 lines: (h["lines"] as? [String]) ?? [])
                    }
                    result.hunks = hunks
                    result.added = hunks.reduce(0) { $0 + $1.lines.filter { $0.hasPrefix("+") }.count }
                    result.removed = hunks.reduce(0) { $0 + $1.lines.filter { $0.hasPrefix("-") }.count }
                } else if !failed, let call = state.toolCalls[id], let ed = state.editInputs[id],
                          let hunks = Self.fallbackDiff(call: call, edit: ed, original: extra?["originalFile"] as? String), !hunks.isEmpty {
                    // No patch came with the result (several results in one message, or an older CLI): diff it ourselves.
                    let st = LineDiff.stats(hunks)
                    result.hunks = hunks; result.added = st.added; result.removed = st.removed
                } else if !failed, let call = state.toolCalls[id], call.name == "Write", let n = call.lines {
                    result.added = n; result.removed = 0   // a new file
                }
                continuation.yield(.toolResult(result))
                guard let call = state.toolCalls[id] else { continue }
                if failed {
                    let what = state.workspaceName(call.path) ?? call.path.split(separator: "/").last.map(String.init) ?? call.name
                    continuation.yield(.toolFailed("\(call.name) \(what): " + String(text.prefix(160))))
                } else if call.name == "Bash" {
                    continuation.yield(.workspaceChanged)
                } else if call.name == "Write" || call.name == "Edit", let f = state.workspaceName(call.path) {
                    if f == "plan.md" {
                        let md = (try? String(contentsOfFile: (state.workspace ?? "") + "/plan.md", encoding: .utf8)) ?? ""
                        continuation.yield(.planChanged(PlanItem.parse(md)))
                    } else {
                        continuation.yield(.fileChanged(f))
                    }
                }
            }
        case "system":
            switch o["subtype"] as? String {
            case "init":
                if let id = o["session_id"] as? String { continuation.yield(.session(id)) }
            case "task_notification":
                // A background subagent finished: its summary is the Agent step's result.
                if let id = o["tool_use_id"] as? String {
                    let status = o["status"] as? String ?? ""
                    let summary = (o["summary"] as? String ?? status)
                        .replacingOccurrences(of: #"<tools-used-before-summary>[\s\S]*?</tools-used-before-summary>"#, with: "", options: .regularExpression)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    continuation.yield(.toolResult(ToolResult(id: id, output: String(summary.prefix(4000)),
                                                              failed: status != "completed")))
                }
            case "compact_boundary":
                let m = o["compact_metadata"] as? [String: Any] ?? [:]
                continuation.yield(.compacted(before: (m["pre_tokens"] as? NSNumber)?.intValue ?? 0,
                                              after: (m["post_tokens"] as? NSNumber)?.intValue ?? 0))
            default: break
            }
        case "result":
            state.result = o
            if let u = UsageStore.parseUsage(o, model: state.model ?? state.fallbackModel) { continuation.yield(.usage(u)) }
            if (o["is_error"] as? Bool) != true, let t = o["result"] as? String,
               !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { state.replies.append(t) }
            // How full the context is: the last request's input (everything Claude saw) plus its output.
            let window = ((o["modelUsage"] as? [String: Any])?.values.compactMap { (($0 as? [String: Any])?["contextWindow"] as? NSNumber)?.intValue }.max()) ?? 0
            if window > 0, state.lastContext > 0 { continuation.yield(.context(used: state.lastContext, window: window)) }
            state.runner?.turnEnded(echoed: state.echoed, failed: (o["is_error"] as? Bool) == true)
        case "control_request":
            guard let rid = o["request_id"] as? String, let req = o["request"] as? [String: Any],
                  req["subtype"] as? String == "can_use_tool" else { return }
            handlePermission(rid, req, state: state, continuation: continuation)
        case "rate_limit_event":
            if let info = o["rate_limit_info"] as? [String: Any], let l = UsageStore.parseLimits(info) {
                continuation.yield(.limits(l))
            }
        default: break
        }
    }
}

private final class ParseState: @unchecked Sendable {
    private var buffer = Data()
    private let lock = NSLock()
    private(set) var stderrData = Data()
    func setStderr(_ d: Data) { lock.lock(); stderrData = d; lock.unlock() }
    var result: [String: Any]?
    var stopReason: String?
    var model: String?
    var workspace: String?
    var planWritten = false
    var interactive = false
    var askTools = false
    var askQuestions = true
    var offline = false
    /// Edit/Write inputs by tool id (old text, new text, the file before a Write), for diffs Claude Code doesn't send.
    var editInputs: [String: (old: String?, new: String?, before: String?)] = [:]
    weak var runner: ClaudeRunner?
    var fallbackModel = ""
    var echoed = 0                  // our user messages Claude has picked up
    var replies: [String] = []      // each turn's final text (more than one when a message arrived after a turn ended)
    var lastContext = 0             // the newest request's input + output tokens
    // Claude's to-do list, built from its TaskCreate/TaskUpdate calls.
    var todoInputs: [String: [String: Any]] = [:]
    private var todos: [(id: String, subject: String, activeForm: String?, status: String)] = []
    var todoItems: [PlanItem] {
        todos.map { PlanItem(text: $0.status == "in_progress" ? ($0.activeForm ?? $0.subject) : $0.subject,
                             done: $0.status == "completed", active: $0.status == "in_progress" ? true : nil) }
    }
    /// Applies a finished to-do tool call. True when the list changed.
    func applyTodo(_ name: String, input: [String: Any], result: [String: Any]?) -> Bool {
        switch name {
        case "TaskCreate":
            let id = ((result?["task"] as? [String: Any])?["id"] as? String) ?? "\(todos.count + 1)"
            todos.append((id, input["subject"] as? String ?? "", input["activeForm"] as? String, "pending"))
            return true
        case "TaskUpdate":
            let id = (input["taskId"] as? String) ?? (input["taskId"] as? NSNumber)?.stringValue ?? ""
            guard let i = todos.firstIndex(where: { $0.id == id }) else { return false }
            if let st = input["status"] as? String {
                if st == "deleted" { todos.remove(at: i); return true }
                todos[i].status = st
            }
            if let s = input["subject"] as? String { todos[i].subject = s }
            if let a = input["activeForm"] as? String { todos[i].activeForm = a }
            return true
        default: return false
        }
    }
    /// Tool calls of this run by id: name and file path (to match their results).
    var toolCalls: [String: (name: String, path: String, lines: Int?)] = [:]

    /// The file's path inside the workspace ("index.html", "assets/logo.svg"); nil for files elsewhere.
    func workspaceName(_ path: String) -> String? {
        guard let ws = workspace, !path.isEmpty else { return nil }
        let p = URL(fileURLWithPath: path).standardizedFileURL
        for base in [ws, URL(fileURLWithPath: ws).resolvingSymlinksInPath().path] {
            for full in [p.path, p.resolvingSymlinksInPath().path] where full.hasPrefix(base + "/") {
                return String(full.dropFirst(base.count + 1))
            }
        }
        return nil
    }

    // Streaming tool inputs (Write): block index → tool name and the JSON received so far.
    private var tools: [Int: (name: String, json: String, lastYield: Int)] = [:]
    func startTool(index: Int, name: String) { tools[index] = (name, "", 0) }
    /// Adds input JSON for a tool block. For a Write into the workspace, returns the file's content so far
    /// (about every 1.5 KB, so the preview updates a few times a second rather than per token).
    func toolDelta(index: Int, _ s: String) -> (name: String, content: String)? {
        guard var t = tools[index] else { return nil }
        t.json += s
        defer { tools[index] = t }
        guard t.name == "Write", t.json.count - t.lastYield >= 1500,
              let path = PartialJSON.string("file_path", in: t.json, complete: true), let name = workspaceName(path),
              Workspace.isPage(name),
              let content = PartialJSON.string("content", in: t.json, complete: false) else { return nil }
        t.lastYield = t.json.count
        return (name, content)
    }

    // Live token counting across the turns of one run (tool calls start new messages).
    private var doneIn = 0, doneOut = 0, curIn = 0, curOut = 0, streamedChars = 0, lastYield = 0
    func startMessage(input: Int, output: Int) {
        lastContext = input + output
        doneIn += curIn; doneOut += max(curOut, streamedChars / 4)
        curIn = input; curOut = output; streamedChars = 0; lastYield = 0
    }
    func setOutput(_ n: Int) { curOut = n; lastContext = curIn + n }
    /// Counts streamed characters (≈4 per token); true every ~50 tokens so the UI updates smoothly but not per token.
    func addStreamed(_ chars: Int) -> Bool {
        streamedChars += chars
        if streamedChars - lastYield >= 200 { lastYield = streamedChars; return true }
        return false
    }
    var live: GenEvent { .liveTokens(input: doneIn + curIn, output: doneOut + max(curOut, streamedChars / 4)) }

    func feed(_ data: Data) -> [[String: Any]] {
        lock.lock(); defer { lock.unlock() }
        buffer.append(data)
        var out: [[String: Any]] = []
        while let nl = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<nl]
            buffer.removeSubrange(buffer.startIndex...nl)
            if let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] { out.append(obj) }
        }
        return out
    }
}


/// Reads string values out of a JSON object that is still streaming in.
enum PartialJSON {
    /// The value of `"key": "…"`. With `complete` the closing quote must have arrived; otherwise
    /// returns what has arrived so far (escapes decoded, a cut-off escape at the end dropped).
    static func string(_ key: String, in json: String, complete: Bool) -> String? {
        guard let k = json.range(of: "\"\(key)\"") else { return nil }
        var i = k.upperBound
        // Skip whitespace and the colon up to the opening quote.
        while i < json.endIndex, json[i] == " " || json[i] == ":" || json[i] == "\n" { i = json.index(after: i) }
        guard i < json.endIndex, json[i] == "\"" else { return nil }
        i = json.index(after: i)
        var out = ""
        out.reserveCapacity(json.distance(from: i, to: json.endIndex))
        var chars = json[i...].unicodeScalars.makeIterator()
        while let c = chars.next() {
            if c == "\"" { return out }
            if c != "\\" { out.unicodeScalars.append(c); continue }
            guard let e = chars.next() else { break }
            switch e {
            case "n": out += "\n"
            case "t": out += "\t"
            case "r": out += "\r"
            case "b": out += "\u{08}"
            case "f": out += "\u{0C}"
            case "u":
                var hex = ""
                for _ in 0..<4 { if let h = chars.next() { hex.unicodeScalars.append(h) } }
                guard hex.count == 4, let v = UInt32(hex, radix: 16) else { return complete ? nil : out }
                if (0xD800...0xDBFF).contains(v) {
                    // Surrogate pair: \uD83D\uDE00
                    guard chars.next() == "\\", chars.next() == "u" else { return complete ? nil : out }
                    var lo = ""
                    for _ in 0..<4 { if let h = chars.next() { lo.unicodeScalars.append(h) } }
                    guard lo.count == 4, let l = UInt32(lo, radix: 16),
                          let s = Unicode.Scalar(0x10000 + ((v - 0xD800) << 10) + (l - 0xDC00)) else { return complete ? nil : out }
                    out.unicodeScalars.append(s)
                } else if let s = Unicode.Scalar(v) { out.unicodeScalars.append(s) }
            default: out.unicodeScalars.append(e)   // \" \\ \/
            }
        }
        return complete ? nil : out
    }
}

/// Models for the app's small background jobs (naming, plan limits, page controls). If one of them can't be used
/// (retired, not on the plan), the job runs once more on the model the user picked.
enum BackgroundModel {
    static let fast = "claude-haiku-5-5"
    static let balanced = "claude-sonnet-5-5"
}

extension ClaudeRunner {
    func runBackground(system: String, model preferred: String, effort: String, content: [[String: Any]]) -> AsyncThrowingStream<GenEvent, Error> {
        AsyncThrowingStream { c in
            let task = Task {
                var started = false
                do {
                    for try await ev in ClaudeRunner().run(system: system, model: preferred, effort: effort, content: content) { started = true; c.yield(ev) }
                    c.finish()
                } catch {
                    let own = await MainActor.run { AppModel.shared?.model }
                    guard !started, !(error is CancellationError), let own, own != preferred else { c.finish(throwing: error); return }
                    do {
                        for try await ev in ClaudeRunner().run(system: system, model: own, effort: effort, content: content) { c.yield(ev) }
                        c.finish()
                    } catch { c.finish(throwing: error) }
                }
            }
            c.onTermination = { _ in task.cancel() }
        }
    }
}
