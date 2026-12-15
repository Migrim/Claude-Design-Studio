import SwiftUI
import ImageIO

// MARK: - Transcript
//
// What Claude did for a request, like Claude Code's transcript: its thinking, short notes, every tool call with
// its result, and the diff of each change. Built live from run events, then saved with the reply (shortened).

struct Transcript {
    var steps: [AgentStep] = []
    var plan: [PlanItem] = []
    private var counter = 0

    private mutating func nextID() -> String { counter += 1; return "s\(counter)" }

    mutating func apply(_ ev: GenEvent) {
        switch ev {
        case .thinkingStarted:
            steps.append(AgentStep(id: nextID(), kind: .thinking, text: ""))
        case .thinking(let t):
            if let i = steps.indices.last, steps[i].kind == .thinking { steps[i].text = (steps[i].text ?? "") + t }
            else { steps.append(AgentStep(id: nextID(), kind: .thinking, text: t)) }
        case .text(let t):
            if let i = steps.indices.last, steps[i].kind == .text { steps[i].text = (steps[i].text ?? "") + t }
            else { steps.append(AgentStep(id: nextID(), kind: .text, text: t)) }
        case .toolStarted(let id, let name):
            guard !steps.contains(where: { $0.id == id }) else { return }
            let title = name == "Write" ? "Writing…" : name == "Edit" ? "Editing…" : name == "Read" ? "Reading…"
                : name == DesignTools.screenshotTool ? "Taking a screenshot…" : name == DesignTools.captureTool ? "Capturing a site…" : name == "WebSearch" ? "Searching the web…"
                : name == "WebFetch" ? "Reading a web page…" : name == "Agent" || name == "Task" ? "Starting an agent…"
                : name == "Bash" ? "Running a command…" : name == "Skill" ? "Loading a skill…"
                : name == "AskUserQuestion" ? "Asking you…" : name == "ExitPlanMode" ? "Writing up the plan…" : name
            steps.append(AgentStep(id: id, kind: .tool, tool: name, title: title, running: true))
        case .toolCall(let info) where info.parent != nil:
            // A subagent's step goes inside its Agent step.
            guard let pi = steps.firstIndex(where: { $0.id == info.parent }) else { return }
            var kids = steps[pi].children ?? []
            if !kids.contains(where: { $0.id == info.id }) {
                kids.append(AgentStep(id: info.id, kind: .tool, tool: info.name, title: info.running, detail: info.detail, running: true,
                                      command: info.command, t0: Self.nowMs))
            }
            steps[pi].children = kids
            titles[info.id] = info.title
        case .toolCall(let info):
            if let i = steps.firstIndex(where: { $0.id == info.id }) {
                steps[i].tool = info.name; steps[i].title = info.running; steps[i].detail = info.detail
                steps[i].command = info.command; steps[i].t0 = Self.nowMs
            } else {
                steps.append(AgentStep(id: info.id, kind: .tool, tool: info.name, title: info.running, detail: info.detail, running: true,
                                       command: info.command, t0: Self.nowMs))
            }
            titles[info.id] = info.title
        case .toolResult(let r):
            let title = titles[r.id]
            func finish(_ s: inout AgentStep) {
                s.running = nil
                if let t0 = s.t0 { s.ms = max(0, Int(Self.nowMs - t0)) }
                s.title = title ?? s.title
                s.failed = r.failed ? true : nil
                s.output = r.output.isEmpty ? nil : r.output
                s.hunks = r.hunks
                s.added = r.added; s.removed = r.removed
                s.images = r.images
            }
            if let i = steps.firstIndex(where: { $0.id == r.id }) { finish(&steps[i]); return }
            for i in steps.indices {
                if let c = steps[i].children?.firstIndex(where: { $0.id == r.id }) { finish(&steps[i].children![c]); return }
            }
        case .planChanged(let items):
            plan = items
        case .steered(let t, let detail):
            steps.append(AgentStep(id: nextID(), kind: .user, detail: detail, text: t))
        case .compacted(let before, let after):
            steps.append(AgentStep(id: nextID(), kind: .tool, tool: "Compact", title: "Compacted the conversation",
                                   detail: "\(Transcript.k(before)) → \(Transcript.k(after)) tokens"))
        default: break
        }
    }
    private var titles: [String: String] = [:]

    static func k(_ n: Int) -> String { n >= 1000 ? "\(n / 1000)k" : "\(n)" }
    static var nowMs: Double { Date().timeIntervalSince1970 * 1000 }

    /// Long output cut in the middle (a terminal's start and end are what matter).
    static func clip(_ s: String, _ limit: Int) -> String {
        guard s.count > limit else { return s }
        let half = limit / 2
        return String(s.prefix(half)) + "\n… (\(s.count - limit) characters left out) …\n" + String(s.suffix(half))
    }

    /// Steps to save with the reply: empty thinking dropped, the final text (it is the reply) left out,
    /// long text, results and diffs shortened so design files stay small.
    func saved(reply: String) -> [AgentStep] {
        var out = steps.filter { s in
            switch s.kind {
            case .thinking, .text: return !(s.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            case .tool, .user: return true
            }
        }
        if let last = out.last, last.kind == .text,
           last.text?.trimmingCharacters(in: .whitespacesAndNewlines) == reply.trimmingCharacters(in: .whitespacesAndNewlines) || out.last?.id == steps.last?.id {
            out.removeLast()
        }
        func shorten(_ s: AgentStep) -> AgentStep {
            var s = s
            s.running = nil
            if let t = s.text, t.count > 3000 { s.text = String(t.prefix(3000)) + "…" }
            if let o = s.output {
                if s.tool == "Bash" { s.output = Self.clip(o, 8000) }
                else if o.count > 1200 { s.output = String(o.prefix(1200)) + "\n…" }
            }
            if let c = s.command, c.count > 4000 { s.command = String(c.prefix(4000)) + "…" }
            s.t0 = nil
            if let h = s.hunks {
                var budget = 160
                s.hunks = h.compactMap { hunk in
                    guard budget > 0 else { return nil }
                    let lines = Array(hunk.lines.prefix(budget)).map { $0.count > 400 ? String($0.prefix(400)) + "…" : $0 }
                    budget -= lines.count
                    return DiffHunk(oldStart: hunk.oldStart, newStart: hunk.newStart, lines: lines)
                }
            }
            if let kids = s.children { s.children = kids.suffix(40).map(shorten) }
            return s
        }
        return out.suffix(80).map(shorten)
    }

    /// One line for the collapsed transcript: "Read 3 files · 4 edits · 1 new file".
    static func summary(_ steps: [AgentStep]) -> String {
        let tools = steps.filter { $0.kind == .tool }
        func count(_ name: String) -> Int { tools.filter { $0.tool == name }.count }
        var parts: [String] = []
        let reads = count("Read"), edits = count("Edit"), writes = count("Write"), searches = count("Glob") + count("Grep")
        if reads > 0 { parts.append("read \(reads) file\(reads == 1 ? "" : "s")") }
        if searches > 0 { parts.append("\(searches) search\(searches == 1 ? "" : "es")") }
        if writes > 0 { parts.append("wrote \(writes) file\(writes == 1 ? "" : "s")") }
        if edits > 0 { parts.append("\(edits) edit\(edits == 1 ? "" : "s")") }
        let agents = count("Agent")
        if agents > 0 { parts.append("\(agents) agent\(agents == 1 ? "" : "s")") }
        let commands = count("Bash")
        if commands > 0 { parts.append("ran \(commands) command\(commands == 1 ? "" : "s")") }
        let shots = count("Screenshot"), web = count("WebSearch") + count("WebFetch") + count("CaptureSite")
        if shots > 0 { parts.append("\(shots) screenshot\(shots == 1 ? "" : "s")") }
        if web > 0 { parts.append("\(web) web lookup\(web == 1 ? "" : "s")") }
        let failed = tools.filter { $0.failed == true }.count
        if failed > 0 { parts.append("\(failed) retried") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Line diff

enum LineDiff {
    /// Unified-diff hunks between two texts (3 lines of context).
    static func hunks(old: String, new: String, context: Int = 3) -> [DiffHunk] {
        let a = old.components(separatedBy: "\n"), b = new.components(separatedBy: "\n")
        let diff = b.difference(from: a)
        var removed = Set<Int>(), inserted = Set<Int>()
        for c in diff {
            switch c {
            case .remove(let o, _, _): removed.insert(o)
            case .insert(let o, _, _): inserted.insert(o)
            }
        }
        // Walk both sides into one script of (" "|"-"|"+", line, oldLine, newLine).
        var script: [(String, String, Int, Int)] = []
        var i = 0, j = 0
        while i < a.count || j < b.count {
            if i < a.count, removed.contains(i) { script.append(("-", a[i], i, j)); i += 1 }
            else if j < b.count, inserted.contains(j) { script.append(("+", b[j], i, j)); j += 1 }
            else if i < a.count, j < b.count { script.append((" ", a[i], i, j)); i += 1; j += 1 }
            else if i < a.count { script.append(("-", a[i], i, j)); i += 1 }
            else { script.append(("+", b[j], i, j)); j += 1 }
        }
        let changed = script.indices.filter { script[$0].0 != " " }
        guard !changed.isEmpty else { return [] }
        // Group changes whose context overlaps.
        var groups: [ClosedRange<Int>] = []
        for k in changed {
            let r = max(0, k - context)...min(script.count - 1, k + context)
            if let last = groups.last, r.lowerBound <= last.upperBound + 1 { groups[groups.count - 1] = last.lowerBound...max(last.upperBound, r.upperBound) }
            else { groups.append(r) }
        }
        return groups.map { g in
            DiffHunk(oldStart: script[g.lowerBound].2 + 1, newStart: script[g.lowerBound].3 + 1,
                     lines: g.map { script[$0].0 + script[$0].1 })
        }
    }

    /// Undoes hunks in `text` (the "new" side of the diff they came from): the lines they added are taken out, the lines they
    /// removed put back. nil when the text no longer matches a hunk (it was edited since).
    static func revert(_ hunks: [DiffHunk], in text: String) -> String? {
        var lines = text.components(separatedBy: "\n")
        // Bottom to top, so the line numbers of the hunks still to do stay right.
        for h in hunks.sorted(by: { $0.newStart > $1.newStart }) {
            let now = h.lines.filter { $0.hasPrefix(" ") || $0.hasPrefix("+") }.map { String($0.dropFirst()) }
            let before = h.lines.filter { $0.hasPrefix(" ") || $0.hasPrefix("-") }.map { String($0.dropFirst()) }
            let start = h.newStart - 1
            guard start >= 0, start + now.count <= lines.count, Array(lines[start..<start + now.count]) == now else { return nil }
            lines.replaceSubrange(start..<start + now.count, with: before)
        }
        return lines.joined(separator: "\n")
    }

    static func stats(_ hunks: [DiffHunk]) -> (added: Int, removed: Int) {
        (hunks.reduce(0) { $0 + $1.lines.filter { $0.hasPrefix("+") }.count },
         hunks.reduce(0) { $0 + $1.lines.filter { $0.hasPrefix("-") }.count })
    }
}

// MARK: - Views

/// Claude's to-do list (from its plan.md).
struct TodoCard: View {
    let items: [PlanItem]
    var live = false

    var body: some View {
        let done = items.filter(\.done).count
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "checklist").foregroundStyle(Color.appAccent)
                Text("To-do").font(.system(size: 12, weight: .semibold))
                Spacer()
                Text("\(done) of \(items.count)").font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
            }
            ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                // The first open item is the one being worked on.
                let current = live && !item.done && (items.contains { $0.active == true } ? item.active == true : items.firstIndex(where: { !$0.done }) == i)
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Image(systemName: item.done ? "checkmark.circle.fill" : current ? "circle.dotted" : "circle")
                        .font(.system(size: 11))
                        .foregroundStyle(item.done ? Color.green : current ? Color.appAccent : Color.secondary)
                        .symbolEffect(.pulse, options: .repeating, isActive: current)
                    Text(item.text)
                        .font(.system(size: 12))
                        .strikethrough(item.done, color: .secondary)
                        .foregroundStyle(item.done ? .secondary : .primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// The steps of a request, one row each; rows with results expand.
struct TranscriptView: View {
    let steps: [AgentStep]
    var live = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(steps) { step in
                StepRow(step: step, live: live && step.id == steps.last?.id)
            }
        }
    }
}

extension EnvironmentValues {
    /// Set by the chat: the newest step is being opened, so keep the chat at its end if it is there.
    @Entry var followExpansion: () -> Void = {}
}

struct StepRow: View {
    let step: AgentStep
    var live = false
    @State private var open = false
    @Environment(\.followExpansion) private var followExpansion

    private var icon: String {
        switch step.kind {
        case .thinking: return "brain"
        case .text: return "text.bubble"
        case .user: return "person.fill"
        case .tool:
            switch step.tool {
            case "Read": return "doc.text"
            case "Write": return "doc.badge.plus"
            case "Edit": return "pencil"
            case "Glob": return "folder"
            case "Grep": return "magnifyingglass"
            case "Plan": return "checklist"
            case "Screenshot": return "camera.viewfinder"
            case "WebSearch": return "globe"
            case "WebFetch": return "network"
            case "CaptureSite": return "safari"
            case "Agent": return "person.2"
            case "Compact": return "arrow.down.right.and.arrow.up.left"
            case "Bash": return "terminal"
            case "Skill": return "sparkles"
            case "AskUserQuestion": return "questionmark.bubble"
            case "ExitPlanMode": return "list.bullet.clipboard"
            default: return "wrench.and.screwdriver"
            }
        }
    }

    private var expandable: Bool {
        switch step.kind {
        case .thinking: return !(step.text ?? "").isEmpty
        case .text, .user: return false
        case .tool: return step.command != nil || step.output != nil || !(step.hunks ?? []).isEmpty || !(step.images ?? []).isEmpty || !(step.children ?? []).isEmpty
        }
    }

    var body: some View {
        if step.kind == .user {
            // A message the user sent while Claude worked, where Claude picked it up.
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Image(systemName: "person.fill").font(.system(size: 10)).foregroundStyle(Color.appAccent).frame(width: 16)
                VStack(alignment: .leading, spacing: 2) {
                    Text((step.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
                        .font(.system(size: 12.5))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    if let d = step.detail { Text(d).font(.system(size: 10.5)).foregroundStyle(.secondary) }
                }
            }
            .padding(.vertical, 5).padding(.horizontal, 6)
            .background(Color.appAccent.opacity(0.1), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .padding(.vertical, 3)
        } else if step.kind == .text {
            // Claude's notes between tool calls read as text, like in Claude Code.
            MarkdownText(text: step.text ?? "", size: 12.5)
                .foregroundStyle(.secondary)
                .padding(.vertical, 3)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                header
                    .onTapGesture {
                        guard expandable else { return }
                        if live && !open { followExpansion() }
                        withMotion(.snappy(duration: 0.18)) { open.toggle() }
                    }
                // A command shows its terminal while it runs, then folds away (open it again to see the output).
                if open || (step.tool == "Bash" && step.running == true && step.command != nil) { expanded.transition(.opacity) }
                // The end of the current thought, while its row is closed.
                else if live, step.kind == .thinking, let t = step.text, !t.isEmpty {
                    Text(String(t.suffix(320)).trimmingCharacters(in: .whitespacesAndNewlines))
                        .font(.caption).foregroundStyle(.tertiary).lineLimit(4)
                        .padding(.leading, 23)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 7) {
            Group {
                if step.running == true { ProgressView().controlSize(.mini) }
                else { Image(systemName: step.failed == true ? "exclamationmark.triangle" : icon) }
            }
            .font(.system(size: 11))
            .foregroundStyle(step.failed == true ? Color.orange : Color.secondary)
            .frame(width: 16)
            Text(step.kind == .thinking ? (live ? "Thinking…" : "Thought") : step.title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(step.failed == true ? .secondary : .primary)
                .lineLimit(1).truncationMode(.middle)
                .shimmer(step.running == true || (live && step.kind == .thinking), style: .subtle)
            if step.running == true, let last = step.children?.last {
                Text(last.title).font(.system(size: 11)).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
            } else if let d = step.detail {
                Text(d).font(.system(size: 11)).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
            }
            if let n = step.children?.count, n > 0, step.running != true {
                Text("\(n) step\(n == 1 ? "" : "s")").font(.system(size: 11)).foregroundStyle(.tertiary)
            }
            if step.failed == true { Text("failed, retried").font(.system(size: 11)).foregroundStyle(.orange) }
            Spacer(minLength: 4)
            if step.tool != "Plan", let a = step.added, a > 0 { Text("+\(a)").font(.system(size: 10.5, weight: .medium).monospacedDigit()).foregroundStyle(.green) }
            if step.tool != "Plan", let r = step.removed, r > 0 { Text("−\(r)").font(.system(size: 10.5, weight: .medium).monospacedDigit()).foregroundStyle(.red) }
            if expandable {
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(open ? 90 : 0))
            }
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }

    @ViewBuilder private var expanded: some View {
        if step.tool == "Bash", let cmd = step.command {
            TerminalBlock(command: cmd, output: step.output, running: step.running == true, failed: step.failed == true, ms: step.ms)
                .padding(.leading, 23)
        } else { expandedOther }
    }

    @ViewBuilder private var expandedOther: some View {
        Group {
            if step.kind == .thinking {
                ScrollView {
                    Text(step.text ?? "").font(.system(size: 11.5)).foregroundStyle(.secondary).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 220)
            } else if let kids = step.children, !kids.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(kids) { StepRow(step: $0) }
                    if let o = step.output {
                        Text(o).font(.system(size: 11)).foregroundStyle(.secondary).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true).padding(.top, 4)
                    }
                }
            } else if let imgs = step.images, !imgs.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(imgs, id: \.self) { path in
                                StepImage(path: path)
                            }
                        }
                    }
                    if let o = step.output {
                        Text(o).font(.system(size: 10.5)).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
            } else if let h = step.hunks, !h.isEmpty {
                DiffView(hunks: h, maxHeight: 260)
            } else if let o = step.output {
                ScrollView {
                    Text(o).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 200)
            }
        }
        .padding(8)
        .background(Color.black.opacity(0.14), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .padding(.leading, 23)
    }
}

/// The transcript while Claude works: the newest steps, older ones folded away, the current thought shown as it streams.
struct LiveTranscript: View {
    let steps: [AgentStep]
    @State private var showAll = false
    private let recent = 8

    var body: some View {
        let hidden = showAll ? 0 : max(0, steps.count - recent)
        VStack(alignment: .leading, spacing: 2) {
            if hidden > 0 {
                Button { withMotion(.snappy(duration: 0.2)) { showAll = true } } label: {
                    Text("\(hidden) earlier step\(hidden == 1 ? "" : "s")").font(.system(size: 11)).foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }
            ForEach(steps.suffix(steps.count - hidden)) { step in
                StepRow(step: step, live: step.id == steps.last?.id)
            }
        }
    }
}

/// Unified diff with coloured lines.
struct DiffView: View {
    let hunks: [DiffHunk]
    var maxHeight: CGFloat? = nil

    var body: some View {
        ScrollView([.vertical, .horizontal]) {
            DiffLines(hunks: hunks)
        }
        .defaultScrollAnchor(.topLeading)
        .frame(maxHeight: maxHeight)
    }
}

struct DiffLines: View {
    let hunks: [DiffHunk]
    private static let charW = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular).maximumAdvancement.width
    private static let maxChars = 500   // longer lines (minified SVG, base64) are cut off on screen
    private static let rowH: CGFloat = 20

    private struct Item: Identifiable {
        var id: Int
        var label: String?   // a "Line N" header
        var row: Row?
    }

    var body: some View {
        // Rows are lazy, all the same width (from the longest line) and the same height, so only the visible ones are laid
        // out and scrolling never re-measures them.
        let longest = min(Self.maxChars, hunks.flatMap(\.lines).map(\.count).max() ?? 0)
        let codeW = ceil(CGFloat(max(longest, 20)) * Self.charW) + 12
        var items: [Item] = []
        for (hi, h) in hunks.enumerated() {
            if hi > 0 || h.newStart > 1 { items.append(Item(id: items.count, label: "Line \(h.newStart)", row: nil)) }
            for r in Self.rows(h) { items.append(Item(id: items.count, label: nil, row: r)) }
        }
        return LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(items) { item in
                if let r = item.row {
                    row(r, codeW: codeW)
                } else {
                    Text(item.label ?? "")
                        .font(.system(size: 10, weight: .medium)).foregroundStyle(.tertiary)
                        .padding(.leading, 4).frame(height: 28, alignment: .bottomLeading).padding(.bottom, 2)
                }
            }
        }
    }

    private struct Row { var mark: Character; var text: String; var number: Int }

    private static func rows(_ h: DiffHunk) -> [Row] {
        var o = h.oldStart, n = h.newStart
        return h.lines.map { line in
            let m = line.first ?? " "
            let t = String(line.dropFirst())
            switch m {
            case "+": defer { n += 1 }; return Row(mark: "+", text: t, number: n)
            case "-": defer { o += 1 }; return Row(mark: "-", text: t, number: o)
            default: defer { n += 1; o += 1 }; return Row(mark: " ", text: t, number: n)
            }
        }
    }

    private func row(_ r: Row, codeW: CGFloat) -> some View {
        let tint: Color? = r.mark == "+" ? .green : r.mark == "-" ? .red : nil
        return HStack(spacing: 0) {
            Rectangle().fill(tint?.opacity(0.7) ?? .clear).frame(width: 2)
            Text(String(r.number)).foregroundStyle(tint?.opacity(0.55) ?? Color.secondary.opacity(0.45))
                .frame(width: 38, alignment: .trailing)
            Text(r.mark == "+" ? "+" : r.mark == "-" ? "−" : " ")
                .foregroundStyle(tint ?? .clear).frame(width: 18)
            Text(r.text.isEmpty ? " " : r.text)
                .lineLimit(1)
                .foregroundStyle(tint == nil ? Color.secondary : Color.primary.opacity(0.9))
                .frame(width: codeW, alignment: .leading)
        }
        .font(.system(size: 11, design: .monospaced))
        .frame(height: Self.rowH)
        .background(tint?.opacity(0.11) ?? .clear)
    }
}

/// Collapsed "Worked for 1m 12s · read 3 files · 4 edits" above a reply; opens the full transcript.
struct WorkSummary: View {
    let message: ChatMessage
    @State private var open = false

    var body: some View {
        let steps = message.steps ?? []
        VStack(alignment: .leading, spacing: 6) {
            Button { withMotion(.snappy(duration: 0.2)) { open.toggle() } } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).rotationEffect(.degrees(open ? 90 : 0))
                    Text(WorkSummaryLabel.text(message)).lineLimit(1)
                }
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(open ? "Hide details" : "Show details")
            if open {
                VStack(alignment: .leading, spacing: 8) {
                    if let plan = message.plan, !plan.isEmpty { TodoCard(items: plan) }
                    TranscriptView(steps: steps)
                }
                .padding(.leading, 4)
                .transition(.opacity)
            }
        }
    }

}

enum WorkSummaryLabel {
    static func text(_ message: ChatMessage) -> String {
        var parts: [String] = []
        if let d = message.duration {
            let s = Int(d.rounded())
            parts.append("Worked for " + (s >= 60 ? "\(s / 60)m \(s % 60)s" : "\(s)s"))
        } else {
            parts.append("Steps")
        }
        let sum = Transcript.summary(message.steps ?? [])
        if !sum.isEmpty { parts.append(sum) }
        return parts.joined(separator: " · ")
    }
}

/// "View changes": the full diff from the version a reply started on to the one it made, page by page. Each change can be
/// kept or reverted (all the reverts become one new version) and commented on: the comment goes to Claude with the change quoted.
struct VersionDiffSheet: View {
    let title: String
    let old: DesignVersion?
    let new: DesignVersion
    var versionIndex: Int? = nil
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var page = ""
    /// Changes marked for reverting, as "file#number".
    @State private var reverting: Set<String> = []

    /// The diff is computed once per file, not on every redraw (typing a comment redraws the sheet).
    private final class Cache { var key = 0; var hunks: [DiffHunk] = [] }
    @State private var cache = Cache()

    private func hunks(of file: String) -> [DiffHunk] {
        let a = Workspace.text(of: old, file), b = Workspace.text(of: new, file)
        var h = Hasher(); h.combine(file); h.combine(a); h.combine(b)
        let key = h.finalize()
        if cache.key == key { return cache.hunks }
        let r = LineDiff.hunks(old: a, new: b)
        cache.key = key; cache.hunks = r
        return r
    }

    var body: some View {
        let changed = Workspace.changedPages(from: old, to: new)
        let shown = changed.contains(page) ? page : (changed.first ?? "index.html")
        let before = Workspace.text(of: old, shown)
        let after = Workspace.text(of: new, shown)
        let hunks = hunks(of: shown)
        let st = LineDiff.stats(hunks)
        // Changes to a file that existed before and still does can be reviewed one by one.
        let reviewable = old != nil && !before.isEmpty && !after.isEmpty && !model.isGenerating
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text(title).font(.headline)
                if changed.count > 1 {
                    Picker("", selection: Binding(get: { shown }, set: { page = $0 })) {
                        ForEach(changed, id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                } else {
                    Text(shown).font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary)
                }
                Text("+\(st.added)").foregroundStyle(.green).font(.system(size: 12, weight: .medium).monospacedDigit())
                Text("−\(st.removed)").foregroundStyle(.red).font(.system(size: 12, weight: .medium).monospacedDigit())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent).tint(Color.appAccent).controlSize(.regular)
            }
            if changed.isEmpty {
                Text("No changes.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !reviewable {
                if before.isEmpty { Text("New file · \(after.components(separatedBy: "\n").count) lines").font(.system(size: 11.5)).foregroundStyle(.secondary) }
                else if after.isEmpty { Text("File removed").font(.system(size: 11.5)).foregroundStyle(.secondary) }
                DiffView(hunks: hunks)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                ScrollView([.vertical, .horizontal]) {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(Array(hunks.enumerated()), id: \.offset) { i, h in
                            hunkRow(i, of: hunks.count, h, file: shown)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .defaultScrollAnchor(.topLeading)
            }
            if !reverting.isEmpty {
                HStack {
                    Text("\(reverting.count) change\(reverting.count == 1 ? "" : "s") marked to revert")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                    Spacer()
                    Button("Clear") { reverting = [] }
                    Button("Revert \(reverting.count) change\(reverting.count == 1 ? "" : "s")") { applyReverts(changed) }
                        .buttonStyle(.borderedProminent).tint(.red)
                        .help("Undo changes")
                }
            }
        }
        .padding(16)
        .frame(minWidth: 760, idealWidth: 900, minHeight: 480, idealHeight: 640)
    }

    @ViewBuilder
    private func hunkRow(_ i: Int, of n: Int, _ h: DiffHunk, file: String) -> some View {
        let key = "\(file)#\(i)"
        let marked = reverting.contains(key)
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text("Change \(i + 1) of \(n)").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                if marked { Text("will be reverted").font(.system(size: 11)).foregroundStyle(.red) }
                Spacer()
                if let vi = versionIndex {
                    Button("Comment") {
                        model.changeQuote = .init(file: file, hunk: h, versionIndex: vi)
                        dismiss()
                    }
                    .help("Comment in chat")
                }
                Button(marked ? "Keep" : "Revert") { if marked { reverting.remove(key) } else { reverting.insert(key) } }
                    .tint(marked ? nil : .red)
                    .help(marked ? "Keep" : "Remove")
            }
            .controlSize(.small)
            DiffLines(hunks: [h])
                .opacity(marked ? 0.45 : 1)
        }
    }

    private func applyReverts(_ files: [String]) {
        var byFile: [String: [DiffHunk]] = [:]
        for f in files {
            let hs = hunks(of: f)
            let picked = hs.indices.filter { reverting.contains("\(f)#\($0)") }.map { hs[$0] }
            if !picked.isEmpty { byFile[f] = picked }
        }
        if model.revertHunks(byFile, in: new) { dismiss() }
    }
}

// MARK: - Terminal

/// A command and what it printed, like a terminal. Commands run without a live feed (Claude Code returns the output when
/// the command ends), so a running command shows the prompt and a spinner.
struct TerminalBlock: View {
    let command: String
    let output: String?
    var running = false
    var failed = false
    var ms: Int? = nil
    var maxHeight: CGFloat = 240

    private var body0: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("$").foregroundStyle(Color.green)
                Text(command).foregroundStyle(Color.white)
            }
            if let output, !output.isEmpty {
                Text(output).foregroundStyle(Color.white.opacity(0.72))
            } else if running {
                HStack(spacing: 6) { ProgressView().controlSize(.mini).colorScheme(.dark); Text("running…").foregroundStyle(Color.white.opacity(0.5)) }
            } else {
                Text("(no output)").foregroundStyle(Color.white.opacity(0.4))
            }
        }
        .font(.system(size: 11, design: .monospaced))
        .textSelection(.enabled)
        .padding(9)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Short output is shown whole; long output scrolls in a box (a ScrollView alone would always take the full height).
            let rough = ((output ?? "").components(separatedBy: "\n").reduce(0) { $0 + max(1, ($1.count + 69) / 70) }) + 2
            if CGFloat(rough) * 15 > maxHeight {
                ScrollView { body0.frame(maxWidth: .infinity, alignment: .leading) }.frame(height: maxHeight)
            } else {
                body0
            }
            HStack(spacing: 8) {
                if failed { Label("failed", systemImage: "xmark.circle.fill").foregroundStyle(.orange) }
                else if !running { Label("done", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                if let ms { Text(ms >= 1000 ? String(format: "%.1fs", Double(ms) / 1000) : "\(ms) ms").foregroundStyle(.white.opacity(0.45)) }
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString("$ " + command + (output.map { "\n" + $0 } ?? ""), forType: .string)
                } label: { Image(systemName: "doc.on.doc") }
                    .buttonStyle(.plain).foregroundStyle(.white.opacity(0.55)).help("Copy")
            }
            .font(.system(size: 10.5))
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background(Color.white.opacity(0.06))
        }
        .background(Color(red: 0.08, green: 0.08, blue: 0.09), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// Every command Claude ran for this design, newest last, with its output (a Terminal log of the design's work).
struct TerminalSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let runs = model.terminalRuns
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Terminal", systemImage: "terminal").font(.headline)
                Text("\(runs.count) command\(runs.count == 1 ? "" : "s")").foregroundStyle(.secondary)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            if runs.isEmpty {
                Text("Claude hasn't run any commands for this design yet.").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(runs) { r in
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(r.when).font(.system(size: 10.5)).foregroundStyle(.tertiary)
                                    TerminalBlock(command: r.step.command ?? "", output: r.step.output, running: r.step.running == true,
                                                  failed: r.step.failed == true, ms: r.step.ms, maxHeight: 280)
                                }
                                .id(r.id)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .onAppear { if let last = runs.last { proxy.scrollTo(last.id, anchor: .bottom) } }
                    .onChange(of: runs.last?.step.output) { if let last = runs.last { proxy.scrollTo(last.id, anchor: .bottom) } }
                }
            }
        }
        .padding(16)
        .frame(minWidth: 640, idealWidth: 760, minHeight: 360, idealHeight: 560)
    }
}


/// A picture a step produced: decoded small and off the main thread, then remembered, so scrolling and redraws stay smooth.
private struct StepImage: View {
    let path: String
    @State private var image: NSImage?
    private static let cache: NSCache<NSString, NSImage> = { let c = NSCache<NSString, NSImage>(); c.countLimit = 120; return c }()

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFit().frame(height: 110)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.separator))
                    .onTapGesture { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
                    .help("Open in Preview")
            }
        }
        .task(id: path) {
            if let hit = Self.cache.object(forKey: path as NSString) { image = hit; return }
            let loaded = await Task.detached(priority: .utility) { () -> NSImage? in
                guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
                      let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                            kCGImageSourceCreateThumbnailWithTransform: true,
                                                                            kCGImageSourceThumbnailMaxPixelSize: 440] as CFDictionary) else { return nil }
                return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            }.value
            if let loaded { Self.cache.setObject(loaded, forKey: path as NSString); image = loaded }
        }
    }
}
