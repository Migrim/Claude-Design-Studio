import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Edit with Claude panel

struct ClaudeSystemPanel: View {
    @Environment(AppModel.self) private var model
    let systemID: String
    var open: (SystemTab) -> Void = { _ in }
    @State private var request = ""
    @State private var sources: [String] = []
    @State private var images: [Attachment] = []
    @State private var showSources = false

    @FocusState private var requestFocused: Bool

    var body: some View {
        let job = model.systemJob?.systemID == systemID ? model.systemJob : nil
        let busyElsewhere = model.systemJob?.running == true && job == nil
        VStack(alignment: .leading, spacing: 0) {
            let chat = model.systems.doc(systemID)?.meta.chat ?? []
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        if chat.isEmpty && job == nil {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(["Make it warmer and more rounded", "Add tabs, toggle and modal components",
                                         "Use a serif display font for headings", "Tighten the spacing scale"], id: \.self) { s in
                                    Button(s) { request = s }.buttonStyle(PillButtonStyle())
                                }
                            }
                            .padding(.top, 4)
                        }
                        if !chat.isEmpty && job?.running != true {
                            HStack {
                                Spacer()
                                Button {
                                    model.systems.update(systemID) { $0.meta.chat = [] }
                                    if model.systemJob?.systemID == systemID { model.systemJob = nil }
                                } label: { Label("Clear chat", systemImage: "trash").font(.system(size: 11)) }
                                    .buttonStyle(.borderless).foregroundStyle(.tertiary)
                                    .help("Remove conversation")
                            }
                        }
                        ForEach(chat) { m in SystemChatRow(message: m, open: open) }
                        if let job { SystemJobProgress(job: job) }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: chat.count) { withAnimation { proxy.scrollTo("bottom") } }
                .onChange(of: (job?.text.count ?? 0) / 300 + (job?.activity.count ?? 0)) { proxy.scrollTo("bottom") }
                .onAppear { proxy.scrollTo("bottom") }
            }

            VStack(alignment: .leading, spacing: 8) {
                if showSources || !sources.isEmpty {
                    SourcesEditor(sources: $sources)
                }
                if let marks = model.systemMarks[systemID], !marks.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(Array(marks.enumerated()), id: \.element.selector) { i, m in
                                Chip(onRemove: { model.toggleMark(m, systemID: systemID) }) {
                                    Text("\(i + 1)").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                                        .frame(width: 16, height: 16).background(Circle().fill(Color.orange))
                                    Text(m.selector.split(separator: ">").last.map { $0.trimmingCharacters(in: .whitespaces) } ?? m.tag)
                                        .font(.system(size: 11, design: .monospaced)).lineLimit(1).frame(maxWidth: 120)
                                }
                                .help(m.selector)
                            }
                            Button("Clear") { model.systemMarks[systemID] = [] }
                                .buttonStyle(.borderless).font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                    }
                }
                if !images.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(images) { a in
                            Chip(onRemove: { images.removeAll { $0.id == a.id } }) {
                                if let img = a.thumbnail { Image(nsImage: img).resizable().scaledToFill().frame(width: 18, height: 18).clipShape(RoundedRectangle(cornerRadius: 3)) }
                                Text(a.name).lineLimit(1).frame(maxWidth: 80)
                            }
                        }
                    }
                }
                TextField((model.systemMarks[systemID] ?? []).isEmpty ? "Ask for a change…" : "What should change about the marked components?",
                          text: $request, axis: .vertical)
                    .textFieldStyle(.plain).font(.system(size: 14)).lineLimit(2...8)
                    .focused($requestFocused)
                    .shiftReturnNewline()
                    .onSubmit(send)
                HStack(spacing: 8) {
                    Button { pickImages() } label: { Image(systemName: "photo") }.buttonStyle(.borderless).help("Reference images").accessibilityLabel("Reference images")
                    Button { showSources.toggle() } label: { Image(systemName: "chevron.left.forwardslash.chevron.right") }
                        .buttonStyle(.borderless).foregroundStyle(showSources ? Color.appAccent : .secondary)
                        .help("Add repo or folder").accessibilityLabel("Add repo or folder")
                    Spacer()
                    Menu {
                        Picker("Model", selection: Binding(get: { model.systemModel }, set: { model.systemModel = $0 })) { ForEach(modelOptions, id: \.id) { Text($0.label).tag($0.id) } }
                        Picker("Effort", selection: Binding(get: { model.systemEffort }, set: { model.systemEffort = $0 })) { ForEach(effortOptions, id: \.id) { Text($0.label).tag($0.id) } }
                    } label: {
                        Text(modelOptions.first { $0.id == model.systemModel }?.label ?? "").font(.system(size: 11.5))
                    }
                    .menuStyle(.borderlessButton).fixedSize().foregroundStyle(.secondary)
                    Button {
                        if job?.running == true { model.stopSystemJob() } else { send() }
                    } label: {
                        Image(systemName: job?.running == true ? "stop.fill" : "arrow.up")
                            .font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(canSend || job?.running == true ? Color.appAccent : Color.secondary.opacity(0.35)))
                    }
                    .buttonStyle(.plain)
                    .disabled(!(canSend || job?.running == true) || busyElsewhere)
                    .keyboardShortcut(.return, modifiers: .command)
                    .help(job?.running == true ? "Stop" : "Send (⌘↩)")
                    .accessibilityLabel(job?.running == true ? "Stop" : "Send")
                }
            }
            .promptBox(focused: requestFocused)
            .padding(10)
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var canSend: Bool {
        model.systemJob?.running != true && (!request.trimmingCharacters(in: .whitespaces).isEmpty || !sources.isEmpty || !images.isEmpty)
    }

    private func send() {
        guard canSend else { return }
        model.runSystemJob(systemID: systemID, request: request.trimmingCharacters(in: .whitespacesAndNewlines),
                           isNew: false, sources: sources, images: images, marks: model.systemMarks[systemID] ?? [])
        request = ""; sources = []; images = []; showSources = false
        model.systemMarks[systemID] = []; model.markingComponents = false
    }

    private func pickImages() {
        let p = NSOpenPanel(); p.allowsMultipleSelection = true; p.allowedContentTypes = [.png, .jpeg, .gif, .webP, .heic]
        if p.runModal() == .OK {
            for u in p.urls { if let d = try? Data(contentsOf: u), let a = AppModel.makeAttachment(data: d, name: u.lastPathComponent) { images.append(a) } }
        }
    }
}

/// One message in a design system's Claude chat.
struct SystemChatRow: View {
    let message: ChatMessage
    var open: (SystemTab) -> Void = { _ in }

    /// "tokens.css · 6 changes" → (Tokens tab, "Tokens", "6 changes"); a full rewrite says "rewritten".
    private func change(_ entry: String) -> (tab: SystemTab, name: String, detail: String)? {
        let parts = entry.components(separatedBy: " · ")
        let tab: SystemTab
        switch parts[0] {
        case "tokens.css": tab = .tokens
        case "components.html": tab = .components
        case "guidelines.md": tab = .guidelines
        default: return nil
        }
        return (tab, tab.rawValue, parts.count > 1 ? parts[1] : "rewritten")
    }

    var body: some View {
        if message.role == "user" {
            HStack {
                Spacer(minLength: 30)
                VStack(alignment: .trailing, spacing: 5) {
                    Text(message.text)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 11).padding(.vertical, 7)
                        .background(Color.appAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    ForEach(message.sources ?? [], id: \.self) { src in
                        Label(src, systemImage: src.hasPrefix("/") ? "folder" : "chevron.left.forwardslash.chevron.right")
                            .font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    if let n = message.attachments, n > 0 {
                        Label("\(n) image\(n == 1 ? "" : "s")", systemImage: "photo").font(.system(size: 10.5)).foregroundStyle(.secondary)
                    }
                }
            }
            .font(.system(size: 12.5))
        } else {
            VStack(alignment: .leading, spacing: 7) {
                Text(message.text)
                    .font(.system(size: 12.5))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                let changes = (message.files ?? []).compactMap(change)
                if !changes.isEmpty {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark").foregroundStyle(.green)
                        ForEach(Array(changes.enumerated()), id: \.offset) { i, c in
                            if i > 0 { Text("·").foregroundStyle(.tertiary) }
                            Button { open(c.tab) } label: {
                                (Text(c.name).foregroundStyle(Color.appAccent) + Text(" \(c.detail)").foregroundStyle(.secondary))
                            }
                            .buttonStyle(.plain).onHover { $0 ? NSCursor.pointingHand.push() : NSCursor.pop() }
                            .help("Open \(c.name)")
                        }
                    }
                    .font(.system(size: 11)).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Live, step-by-step view of what Claude is doing to a design system.
struct SystemJobProgress: View {
    @Environment(AppModel.self) private var model
    let job: AppModel.SystemJob

    enum StepState { case pending, active, done }

    /// Files being streamed: full rewrites show KB, targeted edits show a change count.
    private var fileProgress: [(name: String, detail: String, started: Bool, done: Bool)] {
        let order = ["tokens.css", "components.html", "guidelines.md"]
        var out: [(String, String, Bool, Bool)] = []
        for name in order {
            if let start = job.text.range(of: "<file name=\"\(name)\">") {
                let rest = job.text[start.upperBound...]
                let end = rest.range(of: "</file>")
                let kb = Double((end.map { rest[..<$0.lowerBound] } ?? rest).utf8.count) / 1024
                out.append((name, String(format: "%.1f KB", kb), true, end != nil))
                continue
            }
            let opened = job.text.components(separatedBy: "<edit file=\"\(name)\">").count - 1
            if opened > 0 {
                // Count edits for this file that have closed.
                var closed = 0
                for part in job.text.components(separatedBy: "<edit file=\"\(name)\">").dropFirst() where part.contains("</edit>") { closed += 1 }
                out.append((name, "\(opened) change\(opened == 1 ? "" : "s")", true, closed == opened))
                continue
            }
            out.append((name, "", false, false))
        }
        return out
    }

    var body: some View {
        if let err = job.error {
            VStack(alignment: .leading, spacing: 6) {
                Label(err, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12)).foregroundStyle(.red).textSelection(.enabled)
                if err.contains(ClaudeAuth.errorPrefix) {
                    ClaudeSignInRetry().padding(.leading, 22)
                } else {
                    Button { model.fixSystemJobError() } label: {
                        Label("Fix with Claude", systemImage: "sparkles").font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(.plain).foregroundStyle(Color.appAccent).padding(.leading, 22)
                    .onHover { $0 ? NSCursor.pointingHand.push() : NSCursor.pop() }
                    .disabled(model.systemJob?.running == true)
                }
            }
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        } else {
            let hasRepos = !job.sources.isEmpty
            let fetching = job.fetching != nil || (hasRepos && job.fetched.count < job.sources.count)
            let writing = job.phase == .writing
            let summary = DSPrompts.parseFiles(job.text).summary
            VStack(alignment: .leading, spacing: 10) {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    let s = Int(ctx.date.timeIntervalSince(job.startedAt))
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(job.isNew ? "Creating the design system" : "Updating the design system")
                            .font(.system(size: 12.5, weight: .semibold))
                            .lineLimit(1).truncationMode(.tail)
                        Spacer()
                        Text(String(format: "%d:%02d", s / 60, s % 60)).font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                        Button { model.stopSystemJob() } label: { Image(systemName: "stop.circle.fill").font(.system(size: 15)) }
                            .buttonStyle(.plain).foregroundStyle(.secondary).help("Stop").accessibilityLabel("Stop")
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    if hasRepos {
                        ForEach(job.sources, id: \.self) { src in
                            let st: StepState = job.fetched.contains(src) ? .done : (job.fetching == src ? .active : .pending)
                            step(st, title: st == .done ? "Fetched \(src)" : "Fetching \(src)")
                        }
                        let studyState: StepState = writing ? .done : (fetching ? .pending : .active)
                        step(studyState, title: "Studying the code",
                             detail: job.filesRead > 0 ? "\(job.filesRead) file\(job.filesRead == 1 ? "" : "s") read" : nil)
                        if studyState == .active && !job.activity.isEmpty {
                            VStack(alignment: .leading, spacing: 2) {
                                ForEach(Array(job.activity.suffix(4).enumerated()), id: \.offset) { i, a in
                                    Text(a).font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(i == min(3, job.activity.count - 1) ? .secondary : .tertiary)
                                        .lineLimit(1).truncationMode(.middle)
                                }
                            }
                            .padding(.leading, 24)
                        }
                    } else {
                        step(writing ? .done : .active, title: "Thinking")
                    }
                    step(writing ? .active : .pending, title: "Writing the files")
                    if writing {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(fileProgress, id: \.name) { f in
                                let started = f.started
                                HStack(spacing: 6) {
                                    Image(systemName: f.done ? "checkmark.circle.fill" : (started ? "pencil.circle" : "circle.dotted"))
                                        .foregroundStyle(f.done ? Color.green : (started ? Color.appAccent : Color.secondary.opacity(0.5)))
                                        .font(.system(size: 11))
                                    Text(f.name).font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(started ? .primary : .tertiary)
                                        .lineLimit(1).truncationMode(.middle)
                                        .shimmer(started && !f.done, style: .ai)
                                    Spacer()
                                    if started { Text(f.detail).font(.system(size: 10.5).monospacedDigit()).foregroundStyle(.secondary).lineLimit(1).fixedSize() }
                                }
                            }
                        }
                        .padding(.leading, 24)
                    }
                }

                if writing && !summary.isEmpty {
                    Text(summary).font(.system(size: 12.5)).lineLimit(1).truncationMode(.tail)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.08)))
        }
    }

    @ViewBuilder
    private func step(_ state: StepState, title: String, detail: String? = nil) -> some View {
        HStack(spacing: 8) {
            Group {
                switch state {
                case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                case .active: ProgressView().controlSize(.mini)
                case .pending: Image(systemName: "circle").foregroundStyle(.tertiary)
                }
            }
            .font(.system(size: 12)).frame(width: 16)
            Text(title).font(.system(size: 12, weight: state == .active ? .medium : .regular))
                .foregroundStyle(state == .pending ? .tertiary : .primary)
                .lineLimit(1).truncationMode(.middle)
                .shimmer(state == .active)
            if let detail { Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).fixedSize() }
            Spacer(minLength: 0)
        }
    }
}
