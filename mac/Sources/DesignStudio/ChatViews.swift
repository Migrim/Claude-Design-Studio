import SwiftUI
import UniformTypeIdentifiers


// MARK: - Chat

/// The chat's content height and how far its bottom is below the visible area.
private struct ChatScroll: Equatable { var height: CGFloat; var gap: CGFloat }

/// Which messages were already there when a design's chat appeared, so only later arrivals animate.
private final class SeenMessages { var project: String?; var ids: Set<ChatMessage.ID> = [] }

struct ChatView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("animateMessages") private var animateMessages = true
    @State private var seen = SeenMessages()

    /// Messages present when this design opened are never animated; call before building the rows.
    private func isNew(_ m: ChatMessage, in p: Project) -> Bool {
        if seen.project != p.id { seen.project = p.id; seen.ids = Set(p.messages.map(\.id)) }
        return animateMessages && !seen.ids.contains(m.id)
    }

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if let p = model.project {
                            ForEach(p.messages) { m in
                                let fresh = isNew(m, in: p)
                                MessageRow(message: m, arrives: fresh)
                                    .transition(fresh ? .asymmetric(insertion: .opacity, removal: .identity) : .identity)
                            }
                            if let plan = model.directionPlan, plan.projectID == p.id { DirectionsCard(plan: plan) }
                        }
                        if model.isGeneratingHere { if model.variationJobs.isEmpty { StreamingRow() } else { VariationsProgress(); SteerPendingList() } }
                        if let err = model.error {
                            VStack(alignment: .leading, spacing: 8) {
                                Label(err, systemImage: "exclamationmark.triangle.fill")
                                    .font(.callout)
                                    .foregroundStyle(.red)
                                    .textSelection(.enabled)
                                HStack(spacing: 6) {
                                    Button("Ignore") { model.error = nil; model.errorFix = nil }
                                        .buttonStyle(.bordered)
                                    if model.fixPrompt != nil {
                                        Button { model.fixError() } label: { Label("Fix", systemImage: "sparkles") }
                                            .buttonStyle(.borderedProminent)
                                            .disabled(model.isGenerating)
                                            .help("Ask Claude to fix this")
                                    }
                                }
                                .tint(.red).controlSize(.small)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                                if err.contains(ClaudeAuth.errorPrefix) {
                                    ClaudeSignInRetry(resend: model.draft.isEmpty ? nil : { model.error = nil; model.sendDraft() })
                                }
                            }
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                        }
                        if let id = model.selectedID, let text = model.exports[id] { ExportLiveRow(text: text) }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .motion(animateMessages ? .easeOut(duration: 0.2) : nil, value: model.project?.messages.count)
                    .transaction(value: model.selectedID) { $0.animation = nil }   // switching designs never animates
                    .padding([.horizontal, .top], 16)   // below, the spacing before "bottom" is enough
                }
                // A switched-to chat is laid out at its end from the first frame, not scrolled there afterwards.
                .defaultScrollAnchor(.bottom, for: .initialOffset)
                .overlay(alignment: .bottom) { ChatBottomFade() }
                .overlay {
                    if let p = model.project, p.messages.isEmpty, !model.isGeneratingHere, model.error == nil,
                       model.directionPlan?.projectID != p.id {
                        VStack(spacing: 10) {
                            Image(systemName: "sparkles").font(.system(size: 26)).foregroundStyle(.tertiary)
                            Text("Start designing").font(.system(size: 13, weight: .semibold))
                            Text("Describe what you'd like to design.").font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                        .allowsHitTesting(false)
                    }
                }
                // Follow the chat as it grows (thinking, tool steps, diffs, the reply) while it is scrolled to the
                // bottom, like a terminal. Scrolling up to read stops following until you're back at the bottom.
                .onScrollGeometryChange(for: ChatScroll.self) { g in
                    ChatScroll(height: g.contentSize.height,
                               gap: g.contentSize.height - (g.contentOffset.y + g.containerSize.height))
                } action: { old, new in
                    if new.height > old.height + 0.5, old.gap < 60 { proxy.scrollTo("bottom", anchor: .bottom) }
                }
                .onChange(of: model.project?.messages.count) { withAnimation { proxy.scrollTo("bottom") } }
                .onChange(of: model.prompts.count) { withAnimation { proxy.scrollTo("bottom") } }
            }
            .id(model.selectedID)
            ChatNotices().padding(.horizontal, 12)
            ComposerView(text: $model.draft,
                         placeholder: model.canSteer ? "Add something while Claude works…" : model.selection != nil ? "What should change about this \(model.selection!.tag)?" : "Describe a change…",
                         minLines: 1, onSend: model.sendDraft)
                .padding([.horizontal, .bottom], 12)
                .padding(.top, 8)
        }
        .background(Color(nsColor: .controlBackgroundColor))
        .sheet(isPresented: $model.showTerminal) { TerminalSheet() }
    }
}

/// Where the transcript runs into the composer: a short fade instead of a hard cut.
private struct ChatBottomFade: View {
    static let height: CGFloat = 16

    var body: some View {
        LinearGradient(colors: [Color(nsColor: .controlBackgroundColor).opacity(0), Color(nsColor: .controlBackgroundColor)],
                       startPoint: .top, endPoint: .bottom)
            .frame(height: Self.height)
            .padding(.trailing, 12)        // leaves the scroll bar clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Above the composer: "the conversation is almost full" (with Compact / New conversation) and the Terminal log.
struct ChatNotices: View {
    @Environment(AppModel.self) private var model

    /// From this fill level on the notice shows (auto-compact, when on, acts later).
    static let warnAt = 0.75

    var body: some View {
        let ctx = model.currentContext
        let use = ctx?.use
        let commands = model.terminalRuns.count
        let full = use.map { $0.window > 0 && $0.fraction >= Self.warnAt } ?? false
        let show = full && !(ctx.map { model.dismissedContextWarnings.contains($0.session) } ?? true)
        if show || commands > 0 {
            VStack(alignment: .leading, spacing: 6) {
                if show, let use, let sid = ctx?.session {
                    let pct = Int((use.fraction * 100).rounded())
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("This conversation is \(pct)% full").font(.system(size: 12, weight: .semibold))
                            Text(Prefs.autoCompact && use.fraction < Prefs.autoCompactAt
                                 ? "Claude will summarise it before your next request at \(Int(Prefs.autoCompactAt * 100))%, or do it now."
                                 : "Summarise it so Claude keeps what matters and has room to work, or start fresh.")
                                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 6)
                        Button("Compact") { model.compactConversation() }
                            .disabled(model.isGenerating)
                        Button("New") { model.startNewConversation() }
                            .disabled(model.isGenerating)
                            .help("New conversation")
                        Button { model.dismissedContextWarnings.insert(sid) } label: { Image(systemName: "xmark") }
                            .buttonStyle(.plain).foregroundStyle(.secondary).help("Dismiss").accessibilityLabel("Dismiss")
                    }
                    .controlSize(.small)
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.orange.opacity(0.3)))
                }
                if commands > 0 {
                    Button { model.showTerminal = true } label: {
                        Label("Terminal · \(commands) command\(commands == 1 ? "" : "s")", systemImage: "terminal")
                            .font(.system(size: 11.5)).foregroundStyle(.secondary)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Terminal (/terminal)")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
        }
    }
}

struct MessageRow: View {
    @Environment(AppModel.self) private var model
    let message: ChatMessage
    /// Just arrived (not loaded with the design): the reply's words fade in.
    var arrives = false

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var content: some View {
        switch message.role {
        case "user":
            HStack {
                Spacer(minLength: 40)
                VStack(alignment: .trailing, spacing: 4) {
                    if let el = message.element {
                        HStack(spacing: 5) {
                            Image(systemName: "cursorarrow.and.square.on.square.dashed").foregroundStyle(Color.appAccent)
                            Text(el).font(.system(size: 11, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                        }
                        .font(.system(size: 11))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Color.appAccent.opacity(0.08), in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.appAccent.opacity(0.25)))
                        .help("This request was about the selected \(el)")
                    }
                    Text(message.text)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(Color.appAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    if let names = message.attached, !names.isEmpty {
                        ForEach(Array(names.enumerated()), id: \.offset) { _, name in
                            let ext = (name as NSString).pathExtension.lowercased()
                            Label(name, systemImage: ModelImport.extensions.contains(ext) ? "cube"
                                  : ["png", "jpg", "jpeg", "gif", "webp", "heic", "tiff"].contains(ext) || ext.isEmpty ? "photo" : "doc")
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                    } else if let n = message.attachments, n > 0 {   // older messages kept only the count
                        Label("\(n) attachment\(n == 1 ? "" : "s")", systemImage: "paperclip").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        case "command":
            VStack(alignment: .leading, spacing: 8) {
                MarkdownText(text: message.text, size: 12)
                if let c = message.copyText { CopyPromptButton(text: c) }
            }
                .padding(.horizontal, 10).padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.07)))
        case "export":
            ExportedRow(name: message.text, path: message.exportPath)
        case "note":
            VStack(alignment: .leading, spacing: 6) {
                Text(message.text).font(.caption).foregroundStyle(.tertiary)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                // A request that failed for the sign-in while this design wasn't on screen.
                if message.text.contains(ClaudeAuth.errorPrefix), ClaudeAuth.shared.warning == .signedOut { ClaudeSignInRetry() }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        default:
            VStack(alignment: .leading, spacing: 8) {
                if !(message.steps ?? []).isEmpty || message.duration != nil { WorkSummary(message: message) }
                if arrives { RevealingMarkdown(text: message.text) } else { MarkdownText(text: message.text) }
                if message.truncated == true {
                    Label("Hit the length limit, so the design may be incomplete.", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange)
                }
                if let v = message.version, let idx = model.project?.index(ofNumber: v) {
                    let current = model.viewing == idx
                    Button { model.show(version: idx) } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "rectangle.portrait.on.rectangle.portrait")
                            Text("Version \(v)")
                        }
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .foregroundStyle(current ? Color.appAccent : .primary)
                        .background(current ? Color.appAccent.opacity(0.12) : Color.primary.opacity(0.05), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                ChangesButton(message: message)
            }
        }
    }
}

/// "3 files changed  +24 −9" under a reply; opens the full diff against the version it started from.
struct ChangesButton: View {
    @Environment(AppModel.self) private var model
    let message: ChatMessage
    @State private var showing = false

    var body: some View {
        if let p = model.project, let no = message.version, let i = p.index(ofNumber: no) {
            let new = p.versions[i]
            let old = message.baseVersion.flatMap { p.index(ofNumber: $0) }.map { p.versions[$0] }
            // The version it started from is still there (or it was the first): the diff can be shown.
            if message.baseVersion == nil || old != nil {
                let files = message.files ?? Workspace.changedPages(from: old, to: new)
                let st = stats(old: old, new: new, files: files)
                Button { showing = true } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus.forwardslash.minus")
                        Text(files.count == 1 ? files[0] : "\(files.count) files")
                        if st.added > 0 { Text("+\(st.added)").foregroundStyle(.green) }
                        if st.removed > 0 { Text("−\(st.removed)").foregroundStyle(.red) }
                    }
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Changes")
                .sheet(isPresented: $showing) {
                    VersionDiffSheet(title: old.map { _ in "Version \(message.baseVersion ?? 0) → \(no)" } ?? "Version \(no)", old: old, new: new, versionIndex: i)
                }
            }
        }
    }

    private func stats(old: DesignVersion?, new: DesignVersion, files: [String]) -> (added: Int, removed: Int) {
        var a = 0, r = 0
        for f in files {
            let before = Workspace.text(of: old, f)
            let after = Workspace.text(of: new, f)
            let s = LineDiff.stats(LineDiff.hunks(old: before, new: after, context: 0))
            a += s.added; r += s.removed
        }
        return (a, r)
    }
}

struct StreamingRow: View {
    @Environment(AppModel.self) private var model
    @AppStorage("liveOutputOpen") private var liveOpen = false

    var body: some View {
        let summary = model.replyText.trimmingCharacters(in: .whitespacesAndNewlines)
        let action = model.agentAction
        let writingCode = action.map { $0.hasPrefix("Writing ") || $0.hasPrefix("Editing ") } ?? false
        VStack(alignment: .leading, spacing: 10) {
            if !model.liveTranscript.plan.isEmpty { TodoCard(items: model.liveTranscript.plan, live: true) }
            if !model.liveTranscript.steps.isEmpty {
                LiveTranscript(steps: model.liveTranscript.steps)
            } else if !summary.isEmpty {
                Text(summary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            SteerPendingList()
            ForEach(model.prompts.filter { !$0.isQuestions }) { PermissionCard(request: $0) }
            // Live status card: phase, elapsed time and progress, ticking every second.
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                let elapsed = Int(ctx.date.timeIntervalSince(model.startedAt))
                let (icon, title, detail): (String, String, String) = {
                    if let note = model.codebaseNote { return ("chevron.left.forwardslash.chevron.right", note + "…", "Importing the codebase") }
                    let kb = String(format: "%.1f KB", Double(model.codeChars + model.liveCode.count) / 1024)
                    let touched = model.filesTouched.count
                    let done = touched > 0 ? "\(touched) file\(touched == 1 ? "" : "s") changed" : ""
                    if let a = action {
                        if a == "Planning" || a == "Updating the plan" {
                            let plan = model.liveTranscript.plan
                            return ("checklist", a + "…", plan.isEmpty ? "" : "\(plan.filter(\.done).count) of \(plan.count) done")
                        }
                        if a.hasPrefix("Writing ") {
                            return ("hammer", model.currentVersion == nil && touched == 0 ? "Building the design" : a,
                                    "\(String(format: "%.1f KB", Double(model.liveCode.count) / 1024)) written")
                        }
                        if a.hasPrefix("Editing ") {
                            return ("hammer", "Editing the design", "\(model.editCount) edit\(model.editCount == 1 ? "" : "s") so far")
                        }
                        let fromCodebase = model.project?.codebaseDir.map { a.contains(URL(fileURLWithPath: $0).lastPathComponent) } ?? false
                        return ("doc.text.magnifyingglass", a + "…", fromCodebase ? "Studying the codebase" : done)
                    }
                    switch model.phase {
                    case .starting: return ("bolt.horizontal", "Starting Claude…", "")
                    case .thinking: return ("brain", touched > 0 ? "Thinking" : "Thinking about the design",
                                            touched > 0 ? done : "This can take a minute")
                    case .writing: return ("text.bubble", touched > 0 ? "Wrapping up" : "Writing", touched > 0 ? "\(done) · \(kb)" : "")
                    }
                }()
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).font(.system(size: 13, weight: .medium))
                            .lineLimit(1).truncationMode(.tail)
                            .shimmer(model.phase != .writing || writingCode, style: model.phase == .writing ? .ai : .subtle)
                        let tokens = model.liveInputTokens + model.liveOutputTokens
                        let sub = [detail, tokens > 0 ? "\(LiveOutputPanel.short(tokens)) tokens" : ""].filter { !$0.isEmpty }
                        if !sub.isEmpty {
                            Text(sub.joined(separator: " · ")).font(.system(size: 11.5).monospacedDigit()).foregroundStyle(.secondary)
                                .lineLimit(1).truncationMode(.tail)
                                .help(tokens > 0 ? "Tokens so far: \(model.liveInputTokens) in, \(model.liveOutputTokens) out" : detail)
                        }
                    }
                    Spacer(minLength: 8)
                    Label(String(format: "%d:%02d", elapsed / 60, elapsed % 60), systemImage: icon)
                        .labelStyle(.titleAndIcon)
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(liveOpen ? 180 : 0))
                }
                .padding(10)
                .contentShape(Rectangle())
                .onTapGesture { withMotion(.snappy(duration: 0.2)) { liveOpen.toggle() } }
                .help(liveOpen ? "Hide live output" : "Live output")
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            if liveOpen {
                LiveOutputPanel()
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }
}

/// Messages sent while Claude works, until it picks them up (at its next step).
struct SteerPendingList: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let waiting = model.steerPending.map { ($0.text, $0.detail, true) } + [model.queuedPrompt].compactMap { $0 }.map { ($0, String?.none, false) }
        ForEach(Array(waiting.enumerated()), id: \.offset) { _, item in
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Image(systemName: "clock").font(.system(size: 10)).foregroundStyle(.secondary).frame(width: 16)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.0).font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true)
                    Text(([item.1].compactMap { $0 } + [item.2 ? (model.variationJobs.isEmpty ? "Claude reads this at its next step" : "Each direction reads this at its next step") : "Runs when this request finishes"]).joined(separator: " · "))
                        .font(.system(size: 10.5)).foregroundStyle(.tertiary)
                }
            }
            .padding(.vertical, 5).padding(.horizontal, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
    }
}

/// Live view of a running generation: Claude's thinking and the raw output, following the newest text.
struct LiveOutputPanel: View {
    @Environment(AppModel.self) private var model
    @State private var tab = "output"

    var body: some View {
        let hasThinking = !model.thinkingText.isEmpty
        let hasActivity = !model.activityLog.isEmpty
        let shown: String = {
            switch tab {
            case "activity" where hasActivity: return "activity"
            case "thinking" where hasThinking: return "thinking"
            case "output" where !model.streamText.isEmpty || !model.liveCode.isEmpty: return "output"
            default:
                // Follow whatever is happening right now.
                if !model.streamText.isEmpty || !model.liveCode.isEmpty { return "output" }
                if model.phase == .thinking && hasThinking { return "thinking" }
                if hasActivity { return "activity" }
                return hasThinking ? "thinking" : "output"
            }
        }()
        let text = shown == "thinking" ? model.thinkingText
                 : shown == "activity" ? model.activityLog.map { $0.hasPrefix("⚠︎") ? $0 : "› " + $0 }.joined(separator: "\n")
                 : model.streamText + (model.liveCode.isEmpty ? "" : (model.streamText.isEmpty ? "" : "\n") + model.liveCode)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if hasThinking || hasActivity {
                    Picker("", selection: Binding(get: { shown }, set: { tab = $0 })) {
                        if hasActivity { Text("Activity").tag("activity") }
                        if hasThinking { Text("Thinking").tag("thinking") }
                        Text("Output").tag("output")
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize().controlSize(.small)
                } else {
                    Text("Output").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Text(stats).font(.system(size: 10.5).monospacedDigit()).foregroundStyle(.tertiary).lineLimit(1)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(text.isEmpty ? (model.phase == .starting ? "Starting Claude…" : "Claude is working…") : String(text.suffix(8000)))
                            .font(.system(size: 11, design: shown == "thinking" ? .default : .monospaced))
                            .foregroundStyle(text.isEmpty ? .tertiary : .secondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Color.clear.frame(height: 1).id("end")
                    }
                    .padding(10)
                }
                .frame(height: 240)
                .background(Color.black.opacity(0.18), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .onChange(of: text.count / 120) { proxy.scrollTo("end", anchor: .bottom) }
                .onAppear { proxy.scrollTo("end", anchor: .bottom) }
            }
        }
    }

    static func short(_ n: Int) -> String {
        n >= 1_000_000 ? String(format: "%.1fM", Double(n) / 1e6) : n >= 1000 ? String(format: "%.1fK", Double(n) / 1000) : "\(n)"
    }

    private var stats: String {
        let kb = String(format: "%.1f KB", Double(model.codeChars + model.liveCode.count) / 1024)
        let edits = model.editCount
        let pages = model.filesTouched.count
        var parts = [modelOptions.first { $0.id == model.model }?.label ?? model.model]
        if model.liveInputTokens + model.liveOutputTokens > 0 {
            parts.append("↑\(Self.short(model.liveInputTokens)) ↓\(Self.short(model.liveOutputTokens)) tokens")
        }
        parts.append(kb)
        if edits > 0 { parts.append("\(edits) edit\(edits == 1 ? "" : "s")") }
        if pages > 0 { parts.append("\(pages) file\(pages == 1 ? "" : "s")") }
        return parts.joined(separator: " · ")
    }
}



/// An export in progress, shown in the chat of the design it belongs to.
struct ExportLiveRow: View {
    @Environment(AppModel.self) private var model
    let text: String

    var body: some View {
        let id = model.selectedID
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                Text(text).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                if let id, let f = model.exportFractions[id] {
                    ProgressView(value: min(1, max(0, f))).progressViewStyle(.linear).tint(Color.appAccent)
                } else {
                    ProgressView().progressViewStyle(.linear).tint(Color.appAccent)
                }
                if let eta = model.exportingETA { Text(eta).font(.caption).foregroundStyle(.secondary) }
            }
            Button { model.cancelExport() } label: { Image(systemName: "stop.circle.fill").font(.system(size: 17)) }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .help("Stop exporting").accessibilityLabel("Stop exporting")
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.07)))
        .accessibilityElement(children: .combine)
    }
}

/// A finished export: the saved file, with buttons to open it or show it in Finder.
struct ExportedRow: View {
    let name: String
    let path: String?

    private var url: URL? { path.map { URL(fileURLWithPath: $0) } }
    private var exists: Bool { path.map { FileManager.default.fileExists(atPath: $0) } ?? false }
    private var symbol: String {
        switch url?.pathExtension.lowercased() ?? "" {
        case "mp4", "mov", "webm", "gif": "film"
        case "png", "jpg", "jpeg", "webp": "photo"
        case "pdf": "doc.richtext"
        case "zip": "doc.zipper"
        default: "square.and.arrow.up"
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 18)).foregroundStyle(Color.appAccent).frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text("Exported").font(.caption).foregroundStyle(.secondary)
                Text(name).font(.system(size: 12.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
                if !exists { Text("The file was moved or deleted.").font(.caption).foregroundStyle(.tertiary) }
            }
            Spacer(minLength: 6)
            if exists, let url {
                Button("Open") { NSWorkspace.shared.open(url) }.help("Open the exported file")
                Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label: { Image(systemName: "folder") }
                    .help("Show in Finder").accessibilityLabel("Show in Finder")
            }
        }
        .buttonStyle(.borderless).controlSize(.small)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.07)))
    }
}
