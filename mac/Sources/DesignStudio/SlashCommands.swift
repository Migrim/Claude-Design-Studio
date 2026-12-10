import Foundation

/// Commands typed in the composer, like Claude Code's: "/clear", "/compact focus on the hero", "/usage"…
enum SlashCommand: String, CaseIterable, Identifiable {
    case clear, compact, usage, context, terminal, permissions, model, effort, plan, polish, export, help
    var id: String { rawValue }
    var name: String { "/" + rawValue }

    var summary: String {
        switch self {
        case .clear: "Start a new conversation (Claude forgets this one)"
        case .compact: "Summarise the conversation to free up context"
        case .usage: "Plan limits and token usage"
        case .context: "How full this conversation's context is"
        case .terminal: "Every command Claude ran for this design, with its output"
        case .permissions: "What you chose to always allow in this design (\"/permissions clear\" forgets it)"
        case .model: "Switch model (fable, opus, sonnet, haiku)"
        case .effort: "Switch effort (low … max)"
        case .plan: "Turn plan mode on or off"
        case .polish: "Review the whole design and suggest improvements"
        case .export: "Export the design (PDF, PowerPoint, PNG, HTML, MP4, hand off to Claude Code…)"
        case .help: "List commands"
        }
    }

    /// What can follow the command ("" = nothing; Enter runs it at once).
    var argument: String {
        switch self {
        case .compact: "[what to keep]"
        case .permissions: "[clear]"
        case .model: "[fable|opus|sonnet|haiku]"
        case .effort: "[low|medium|high|xhigh|max]"
        case .export: "[\(ExportFormat.slashChoices)]"
        default: ""
        }
    }

    /// Commands whose name starts with what's typed ("/" alone lists all). Empty once there's a space.
    static func matching(_ text: String) -> [SlashCommand] {
        guard text.hasPrefix("/"), !text.contains(where: \.isWhitespace) else { return [] }
        let typed = text.dropFirst().lowercased()
        return allCases.filter { $0.rawValue.hasPrefix(typed) }
    }

    /// "/compact keep the colours" → (.compact, "keep the colours"). nil if it isn't a known command.
    static func parse(_ text: String) -> (SlashCommand, String)? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.hasPrefix("/") else { return nil }
        let word = t.dropFirst().prefix { !$0.isWhitespace }
        guard let cmd = SlashCommand(rawValue: word.lowercased()) else { return nil }
        return (cmd, t.dropFirst(word.count + 1).trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

extension AppModel {
    /// Runs a typed command. Returns false when the text isn't a command (send it as a request then).
    /// A "/word" that's no command is reported rather than sent, like Claude Code does.
    func runSlash(_ typed: String) -> Bool {
        let t = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.hasPrefix("/"), t.count > 1 else { return false }
        guard let (cmd, arg) = SlashCommand.parse(t) else {
            // "/Users/me/…" or similar: a request that happens to start with a slash.
            let word = t.dropFirst().prefix { !$0.isWhitespace }
            if word.contains("/") || word.contains(".") { return false }
            error = "Unknown command /\(word). Type /help for the list."
            return true
        }
        let busy = isGenerating
        switch cmd {
        case .clear:
            guard project != nil else { return needsDesign(cmd) }
            guard !busy else { return wait(cmd) }
            startNewConversation(forget: true)
        case .compact:
            guard project != nil else { return needsDesign(cmd) }
            guard !busy else { return wait(cmd) }
            guard currentContext != nil else { info("Nothing to compact yet: there's no conversation."); return true }
            compactConversation(instructions: arg.isEmpty ? nil : arg)
        case .usage:
            Task { [weak self] in
                guard let self else { return }
                if (limits?.updatedAt ?? 0) < Date().timeIntervalSince1970 - 60 { await refreshLimitsNow() }
                info(usageReport())
            }
        case .context:
            guard project != nil else { return needsDesign(cmd) }
            info(contextReport())
        case .terminal:
            guard project != nil else { return needsDesign(cmd) }
            showTerminal = true
        case .permissions:
            guard let p = project else { return needsDesign(cmd) }
            if arg.lowercased() == "clear" {
                let old = clearAllowedRules()
                info(old.isEmpty ? "Nothing was always allowed in this design." : "Forgot: " + old.map { "`\($0)`" }.joined(separator: ", ") + ". Claude asks again next time.")
            } else {
                let rules = p.allowedRules ?? []
                info(rules.isEmpty ? "**Permissions:** nothing is always allowed in this design. Claude asks before anything outside the basics."
                                   : "**Always allowed in this design**\n" + rules.map { "- `\($0)`" }.joined(separator: "\n") + "\nForget them with `/permissions clear`.")
            }
        case .model:
            if arg.isEmpty {
                info("**Model:** \(label(model)). Choose with `/model fable`, `/model opus`, `/model sonnet` or `/model haiku`.")
            } else if let m = modelOptions.first(where: { $0.id.localizedCaseInsensitiveContains(arg) || $0.label.localizedCaseInsensitiveContains(arg) }) {
                model = m.id
                info("Model set to **\(m.label)**" + (busy ? " (from the next request)." : "."))
            } else {
                error = "No model matches “\(arg)”. Try fable, opus, sonnet or haiku."
            }
        case .effort:
            if arg.isEmpty {
                info("**Effort:** \(effortOptions.first { $0.id == effort }?.label ?? effort) (`\(effort)`). Choose with `/effort " + effortOptions.map(\.id).joined(separator: "|") + "`.")
            } else if let e = effortOptions.first(where: { $0.id == arg.lowercased() || $0.label.lowercased() == arg.lowercased() }) {
                effort = e.id
                info("Effort set to **\(e.label)** (`\(e.id)`)" + (busy ? " (from the next request)." : "."))
            } else {
                error = "Unknown effort “\(arg)”. Use " + effortOptions.map(\.id).joined(separator: ", ") + "."
            }
        case .plan:
            planFirst.toggle()
            info(planFirst ? "**Plan mode on:** Claude plans first and asks you to approve before it changes anything."
                           : "**Plan mode off:** Claude works on the design straight away.")
        case .polish:
            guard project != nil, currentVersion != nil else { return needsDesign(cmd) }
            guard !busy else { return wait(cmd) }
            polish()
        case .export:
            guard let p = project, currentVersion != nil else { return needsDesign(cmd) }
            guard !busy else { return wait(cmd) }
            if arg.isEmpty { exportMenuOpen = true }
            else if let f = ExportFormat.parse(arg) {
                if f.isAvailable(for: p.type) {
                    export(f)
                    switch arg.lowercased() {   // the animation sheet opens on the format that was typed
                    case "apng": videoOptionsFormat = .apng
                    case "mov", "prores": videoOptionsFormat = .prores
                    default: break
                    }
                }
                else { error = "\(f.title) isn't available for this kind of design." }
            } else { error = "Unknown format “\(arg)”. Use " + ExportFormat.slashChoices.replacingOccurrences(of: "|", with: ", ") + "." }
        case .help:
            info("**Commands**\n" + SlashCommand.allCases.map {
                "- `\($0.name)\($0.argument.isEmpty ? "" : " " + $0.argument)`: \($0.summary)"
            }.joined(separator: "\n"))
        }
        return true
    }

    private func needsDesign(_ c: SlashCommand) -> Bool { error = "Open a design to use \(c.name)."; return true }
    private func wait(_ c: SlashCommand) -> Bool { error = "\(c.name) can't run while Claude is working. Stop it first (Esc)."; return true }
    private func label(_ id: String) -> String { modelOptions.first { $0.id == id }?.label ?? id }

    /// Command output in the design's chat (never sent to Claude), or the banner on Home.
    func info(_ markdown: String, copy: String? = nil) {
        guard var p = project else { error = markdown.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: ""); return }
        p.messages.append(ChatMessage(role: "command", text: markdown, at: Date().timeIntervalSince1970 * 1000, copyText: copy))
        project = p
        if let i = projects.firstIndex(where: { $0.id == p.id }) { projects[i] = p; Store.save(p) }   // not an edit: keep its date
    }

    private func contextReport() -> String {
        guard let c = currentContext else { return "**Context:** no conversation yet. The next request starts one." }
        guard let u = c.use, u.window > 0 else { return "**Context:** not measured yet. It shows after the next request." }
        let pct = Int((u.fraction * 100).rounded())
        var s = "**Context:** \(Transcript.k(u.used)) of \(Transcript.k(u.window)) tokens (\(pct)%)"
        if pct >= 60 { s += "\nRun `/compact` to summarise it, or `/clear` to start fresh." }
        return s
    }

    private func usageReport() -> String {
        var lines = ["**Usage**"]
        func window(_ name: String, _ w: LimitWindow?) {
            guard let w else { return }
            let reset = Date(timeIntervalSince1970: w.resetsAt)
            let when = reset.formatted(Calendar.current.isDateInToday(reset) ? .dateTime.hour().minute() : .dateTime.weekday().hour().minute())
            lines.append("- \(name): **\(Int((w.utilization * 100).rounded()))%** used, resets \(when)")
        }
        if let l = limits {
            window("Session (5 hours)", l.session)
            window("Week", l.week)
            if l.session == nil && l.week == nil { lines.append("- No plan limits reported (API key?).") }
        } else {
            lines.append("- Plan limits unavailable (is Claude Code logged in?).")
        }
        let now = Date()
        func tally(_ since: Date) -> (n: Int, tokens: Int) {
            let r = usage.filter { $0.at >= since.timeIntervalSince1970 }
            return (r.count, r.reduce(0) { $0 + $1.total })
        }
        let today = tally(Calendar.current.startOfDay(for: now))
        let week = tally(now.addingTimeInterval(-7 * 86400))
        lines.append("- Today: \(today.n) request\(today.n == 1 ? "" : "s"), \(Transcript.k(today.tokens)) tokens")
        lines.append("- Last 7 days: \(week.n) request\(week.n == 1 ? "" : "s"), \(Transcript.k(week.tokens)) tokens")
        if project != nil, let u = currentContext?.use, u.window > 0 {
            lines.append("- This conversation: \(Transcript.k(u.used)) of \(Transcript.k(u.window)) context (\(Int((u.fraction * 100).rounded()))%)")
        }
        return lines.joined(separator: "\n")
    }
}
