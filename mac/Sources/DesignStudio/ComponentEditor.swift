import SwiftUI

/// The state of editing one library component by pointing at it: the element picked and the changes made so far.
/// The changes are saved into the component as one block of CSS, so every design that uses it gets them on update.
@MainActor @Observable
final class ComponentEdit {
    struct Entry { var rel: String; var props: [String: String] }
    var picked: ElementSelection?
    var edits: [String: Entry] = [:]   // by the selector used in the preview
    var commands: [PreviewCommand] = []
    private var nextID = 0

    /// The selector the way it must be written inside a design: from the component's own root.
    func relative(_ s: ElementSelection, asset: String) -> String {
        let root = "[data-component=\"\(asset)\"]"
        let parts = s.selector.components(separatedBy: " > ")
        if parts.count > 1 { return ([root] + parts.dropFirst()).joined(separator: " > ") }
        if s.html.prefix(400).contains("data-component=") { return root }
        return s.selector
    }

    func css(rel: Bool) -> String {
        edits.map { raw, e in
            (rel ? e.rel : raw) + " { " + e.props.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value) !important" }.joined(separator: "; ") + " }"
        }.sorted().joined(separator: "\n")
    }

    private func run(_ js: String) {
        nextID += 1
        commands.append(PreviewCommand(id: nextID, js: js))
        if commands.count > 10 { commands.removeFirst() }
    }

    /// Puts unsaved changes back after the preview has loaded again.
    func reapply() { if !edits.isEmpty { apply() } }

    private func apply() {
        let text = (try? JSONSerialization.data(withJSONObject: css(rel: false), options: .fragmentsAllowed)).flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
        run("(()=>{let s=document.getElementById('ds-comp-live');if(!s){s=document.createElement('style');s.id='ds-comp-live';document.head.appendChild(s);}s.textContent=\(text);})()")
    }

    func set(_ props: [String: String], asset: String, shown: [String: String]? = nil) {
        guard let p = picked else { return }
        var e = edits[p.selector] ?? Entry(rel: relative(p, asset: asset), props: [:])
        for (k, v) in props { e.props[k] = v }
        edits[p.selector] = e
        for (k, v) in shown ?? props { picked?.styles[k] = v }
        apply()
    }

    func discard() {
        edits = [:]; picked = nil
        run("document.getElementById('ds-comp-live')?.remove()")
    }

    func px(_ k: String) -> Double? { picked?.styles[k].flatMap { Tweaks.number($0)?.0 } }

    /// The component's file with the changes added as one block of CSS.
    func merged(into source: String) -> String {
        var t = source
        let rules = css(rel: true)
        if let r = t.range(of: "<style data-comp-edits>"), let e = t.range(of: "</style>", range: r.upperBound..<t.endIndex) {
            t.insert(contentsOf: rules + "\n", at: e.lowerBound)
        } else {
            let block = "<style data-comp-edits>\n\(rules)\n</style>\n"
            if let e = t.range(of: "</style>\n") ?? t.range(of: "</style>") { t.insert(contentsOf: "\n" + block, at: e.upperBound) } else { t = block + t }
        }
        return t
    }
}

/// What the open component's screen and the window toolbar share.
@MainActor @Observable
final class ComponentSession {
    var editing = false { didSet { if !editing { ed.picked = nil } } }
    var ed = ComponentEdit()
    var undo: [String] = []
    var redo: [String] = []
    var reloads = 0
    var source = ""
    var messages: [ChatMessage] = [] {
        didSet { if let chat { try? JSONEncoder().encode(messages).write(to: chat, options: .atomic) } }
    }
    var draft = ""
    var dark = false
    var working = false
    var problem: String?
    /// What Claude has written so far, shown in place of the saved file.
    var live: String?
    /// Requests sent and not yet done, oldest first.
    @ObservationIgnored var queue: [(ask: String, part: String?)] = []
    @ObservationIgnored private var chat: URL?

    init(chat: URL? = nil) {
        self.chat = chat
        messages = chat.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode([ChatMessage].self, from: $0) } ?? []
    }
}

/// The window toolbar while a component is open: back to the library, save, undo, versions.
struct ComponentToolbarItems: View {
    @Environment(AppModel.self) private var model
    @State private var showVersions = false

    var body: some View {
        let session = model.componentSession
        if let id = model.openComponentID, let a = model.assets.asset(id) {
            if session.editing {
                Button("Discard") { session.ed.discard() }.disabled(session.ed.edits.isEmpty)
                Button("Save") {
                    let saved = session.ed.merged(into: session.source)
                    session.undo.append(session.source); session.redo = []
                    write(saved, to: a.id)
                    session.ed = ComponentEdit()
                }
                .disabled(session.ed.edits.isEmpty)
            }
            Menu {
                ForEach(model.projects.filter { !$0.versions.isEmpty }.prefix(15)) { p in
                    Button(p.name) { model.select(p.id); model.insertAsset(a) }
                }
            } label: { Label("Add to Design", systemImage: "plus.square.on.square") }
                .menuIndicator(.hidden)
                .help("Add this component to a design")
            Button { session.dark.toggle() } label: { Image(systemName: session.dark ? "moon.fill" : "sun.max") }
                .help(session.dark ? "Preview on a dark background" : "Preview on a light background")
            Button {
                if let last = session.undo.popLast() { session.redo.append(session.source); write(last, to: a.id) }
            } label: { Image(systemName: "arrow.uturn.backward") }
                .disabled(session.undo.isEmpty).help("Undo")
            Button {
                if let next = session.redo.popLast() { session.undo.append(session.source); write(next, to: a.id) }
            } label: { Image(systemName: "arrow.uturn.forward") }
                .disabled(session.redo.isEmpty).help("Redo")
            Button {
                if let text = try? String(contentsOf: model.assets.fileURL(a), encoding: .utf8) { session.source = text }
                session.reloads += 1
            } label: { Image(systemName: "arrow.clockwise") }
                .help("Reload")
            let versions = model.assets.versions(of: a)
            // A button with its own list: a toolbar menu ignores the label's font.
            Button { showVersions.toggle() } label: {
                HStack(spacing: 5) {
                    Image(systemName: "clock.arrow.circlepath")
                    Text("Versions").font(.system(size: 12))
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
                }
                .padding(.horizontal, 4)
            }
            .disabled(versions.isEmpty).help("Go back to an earlier version of this component")
            .popover(isPresented: $showVersions, arrowEdge: .bottom) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(versions) { v in
                            Button {
                                showVersions = false
                                guard let text = try? String(contentsOf: v.url, encoding: .utf8) else { return }
                                session.undo.append(session.source); session.redo = []
                                write(text, to: a.id)
                            } label: {
                                Text(v.date.formatted(date: .abbreviated, time: .shortened)).font(.system(size: 12))
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8).padding(.vertical, 5)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(6)
                }
                .frame(width: 190).frame(maxHeight: 280)
            }
            Button { NSWorkspace.shared.activateFileViewerSelecting([model.assets.fileURL(a)]) } label: { Image(systemName: "folder") }
                .help("Show in Finder")
        }
    }

    private func write(_ text: String, to id: String) {
        model.componentSession.source = text
        model.assets.update(id, content: Data(text.utf8)) { _ in }
    }
}

/// The component on the canvas. In edit mode a click picks a part of it.
struct ComponentCanvas: View {
    let source: String
    var ed: ComponentEdit
    var editing: Bool

    var dark = false
    var reloads = 0

    private var page: String {
        "<!doctype html><meta charset=utf-8>"
        + "<style>html,body{height:100%;margin:0}body{display:flex;align-items:center;justify-content:center;box-sizing:border-box;padding:32px;"
        + "font-family:-apple-system,system-ui;background:\(dark ? "#1d1d1f" : "#f4f4f6")}</style>"
        + "<body>" + source
    }

    var body: some View {
        WebPreview(html: page, inspecting: editing, interactive: true, reloadToken: reloads, appearance: NSAppearance(named: dark ? .darkAqua : .aqua),
                   selectedSelector: ed.picked?.selector, commands: ed.commands, onPick: { ed.picked = $0 })
    }
}

/// Colours, size, spacing and corners of the picked part.
struct ComponentProps: View {
    let asset: String
    var ed: ComponentEdit

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let p = ed.picked {
                Text(p.label.isEmpty ? p.tag : p.label).font(.system(size: 12.5, weight: .semibold, design: .monospaced)).lineLimit(1)
                row("Text") { ColorField(value: p.styles["color"] ?? "", compact: true) { ed.set(["color": $0], asset: asset) } }
                row("Background") { ColorField(value: p.styles["background-color"] ?? "", allowNone: true, compact: true) { ed.set(["background-color": $0], asset: asset) } }
                row("Font size") { NumberField(value: ed.px("font-size"), range: 1...400) { ed.set(["font-size": "\(Int($0))px"], asset: asset) } }
                row("Padding") {
                    NumberField(value: ed.px("padding-top"), range: 0...400) { v in
                        let s = "\(Int(v))px"
                        ed.set(["padding": s], asset: asset, shown: ["padding-top": s, "padding-right": s, "padding-bottom": s, "padding-left": s])
                    }
                }
                row("Corners") { NumberField(value: ed.px("border-top-left-radius"), range: 0...999) { ed.set(["border-radius": "\(Int($0))px"], asset: asset, shown: ["border-top-left-radius": "\(Int($0))px"]) } }
                row("Gap") { NumberField(value: ed.px("gap"), range: 0...200) { ed.set(["gap": "\(Int($0))px"], asset: asset) } }
            }
            Spacer()
        }
    }

    private func row<C: View>(_ title: String, @ViewBuilder _ c: () -> C) -> some View {
        HStack { Text(title).font(.system(size: 12)).foregroundStyle(.secondary); Spacer(minLength: 6); c() }
    }
}

/// A library component, full screen: toolbar on top, Claude's prompt on the left, the component in the middle,
/// and in edit mode its properties on the right.
struct ComponentWorkspace: View {
    @Environment(AppModel.self) private var model
    let id: String
    private var editing: Bool { model.componentSession.editing }
    private var ed: ComponentEdit { model.componentSession.ed }
    private var source: String { model.componentSession.source }
    private var working: Bool { model.componentSession.working }
    private var shown: String { model.componentSession.live ?? source }

    var body: some View {
        if let a = model.assets.asset(id) {
            VStack(spacing: 0) {
                Divider()   // as in a design: keeps the scrolling chat from tinting the toolbar
                HStack(spacing: 0) {
                    side(a).frame(width: 380)
                    Divider()
                    ComponentCanvas(source: shown, ed: ed, editing: editing, dark: model.componentSession.dark, reloads: model.componentSession.reloads)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .onChange(of: shown) { ed.reapply() }
            .onChange(of: model.componentSession.reloads) { ed.reapply() }
            .task(id: a.updatedAt) { model.componentSession.source = (try? String(contentsOf: model.assets.fileURL(a), encoding: .utf8)) ?? "" }
        }
    }

    private func side(_ a: LibraryAsset) -> some View {
        @Bindable var session = model.componentSession
        return VStack(spacing: 0) {
            if editing {
                ScrollView {
                    VStack(spacing: 16) { ComponentProps(asset: a.id, ed: ed); ComponentUsesView(assetID: a.id) }.padding(16)
                }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(session.messages) { MessageRow(message: $0) }
                        if working { ComponentWorkingRow() }
                        if let problem = session.problem {
                            Label(problem, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.red)
                                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                                .background(.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                        }
                        ComponentUsesView(assetID: a.id)
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding([.horizontal, .top], 16)
                }
                .defaultScrollAnchor(.bottom, for: .initialOffset)   // as in a design: open at the latest message
                .id(id)
                .onChange(of: session.messages.count) { withAnimation { proxy.scrollTo("bottom") } }
            }
            }
            ComposerView(text: $session.draft,
                         placeholder: editing && ed.picked != nil ? "What should change about this part?" : "Describe a change…",
                         minLines: 1, onSend: { refine(a) })
                .padding([.horizontal, .bottom], 12)
                .padding(.top, 8)
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }

    /// Sends a request. While Claude is still busy it waits its turn.
    private func refine(_ a: LibraryAsset) {
        let session = model.componentSession   // the answer belongs here even if another component is opened meanwhile
        let ask = session.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ask.isEmpty else { return }
        if SlashCommand.parse(ask)?.0 == .clear {
            session.draft = ""; session.problem = nil; session.messages = []; session.queue = []
            return
        }
        let part = ed.picked.map { $0.selector }
        session.editing = false   // show the request and what comes of it
        session.draft = ""; session.problem = nil
        session.messages.append(ChatMessage(role: "user", text: ask, at: Date().timeIntervalSince1970, element: part))
        session.queue.append((ask, part))
        guard !session.working else { return }
        session.working = true
        Task {
            while !session.queue.isEmpty { await run(session.queue.removeFirst(), on: a.id, session) }
            session.working = false
        }
    }

    private func run(_ request: (ask: String, part: String?), on id: String, _ session: ComponentSession) async {
        func file() -> String? { model.assets.asset(id).flatMap { try? String(contentsOf: model.assets.fileURL($0), encoding: .utf8) } }
        guard let current = file() else { return }
        defer { session.live = nil }
        // Embedded images and fonts are far too long to be written out again: Claude sees a short name instead.
        let (short, files) = Self.shorten(current)
        func full(_ t: String) -> String { files.enumerated().reversed().reduce(t) { $0.replacingOccurrences(of: "__FILE\($1.offset)__", with: $1.element) } }
        let stream = ClaudeRunner().runBackground(
            system: "You refine one reusable HTML component (a <style> block, then the markup). Keep it self-contained, keep the data-component attribute on the root unchanged, and keep what the user didn't ask to change. Names like __FILE0__ stand for embedded files: keep them as they are. Reply with one short plain sentence saying what you changed (no tags or code in it), then the complete updated file, style block and all of the markup, in a ```html code block.",
            model: BackgroundModel.balanced, effort: "medium",
            content: [["type": "text", "text": "Change\(request.part.map { " (about the part \($0))" } ?? ""): \(request.ask)\n\nCurrent file:\n\(short)"]])
        var raw = "", shownAt = Date.distantPast
        do {
            for try await ev in stream {
                guard case .text(let t) = ev else { continue }
                raw += t
                if Date().timeIntervalSince(shownAt) > 0.3 { shownAt = Date(); session.live = Self.preview(raw, over: short).map(full) }
            }
        } catch { session.problem = "Couldn't refine: \(error.localizedDescription)"; return }
        let out = full(Self.body(of: raw).trimmingCharacters(in: .whitespacesAndNewlines) + "\n")
        // A reply without the markup (or cut off) must never replace the component.
        guard out.contains("<"), !current.contains("data-component=") || out.contains("data-component=") else { session.problem = "Claude's answer wasn't a component. Try again."; return }
        // Saved or restored while Claude was writing: do the request again on top of that.
        guard file() == current else { session.queue.insert(request, at: 0); return }
        session.source = out
        session.undo.append(current); session.redo = []
        model.assets.update(id, content: Data(out.utf8)) { _ in }
        session.messages.append(ChatMessage(role: "assistant", text: Self.summary(of: raw), at: Date().timeIntervalSince1970))
    }

    static func shorten(_ source: String) -> (String, [String]) {
        var text = source, files: [String] = []
        while let r = text.range(of: #"data:[\w/+.-]+;base64,[A-Za-z0-9+/=]{200,}"#, options: .regularExpression) {
            files.append(String(text[r]))
            text.replaceSubrange(r, with: "__FILE\(files.count - 1)__")
        }
        return (text, files)
    }

    /// The file inside a reply, without a code fence around it.
    private static func body(of raw: String) -> String {
        var out = raw
        if let f = out.range(of: "```") {
            out = String(out[f.upperBound...])
            if let nl = out.firstIndex(of: "\n") { out = String(out[out.index(after: nl)...]) }
            if let e = out.range(of: "```", options: .backwards) { out = String(out[..<e.lowerBound]) }
        } else if let start = out.range(of: "<style") {
            out = String(out[start.lowerBound...])
        }
        return out
    }

    /// What Claude said it changed, ahead of the file.
    private static func summary(of raw: String) -> String {
        let end = raw.range(of: "```")?.lowerBound ?? raw.range(of: "<style")?.lowerBound ?? raw.startIndex
        let said = raw[..<end].trimmingCharacters(in: .whitespacesAndNewlines)
        return said.isEmpty ? "Updated the component." : said
    }

    /// A half-written reply as something to show: finished style rules on top of the old component first,
    /// then the new one as its markup arrives.
    private static func preview(_ raw: String, over old: String) -> String? {
        let new = body(of: raw)
        guard let style = new.range(of: "<style") else { return nil }
        if let end = new.range(of: "</style>"), new[end.upperBound...].contains(">") {
            // Leave off a tag that is only half there.
            return new.lastIndex(of: ">").map { String(new[...$0]) }
        }
        guard let open = new[style.upperBound...].firstIndex(of: ">"), let last = new.lastIndex(of: "}"), last > open else { return nil }
        return old + "<style>" + new[new.index(after: open)...last] + "</style>"
    }
}

/// Shown in the chat while Claude refines the component, like the design chat's status card.
private struct ComponentWorkingRow: View {
    var body: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text("Refining the component…").font(.system(size: 13, weight: .medium)).shimmer(true, style: .ai)
            Spacer()
        }
        .padding(10)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// The same pill as above a design's chat column.
struct ComponentModeSelector: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var session = model.componentSession
        AccentSegmented(selection: $session.editing, items: [
            (false, "bubble.left.and.bubble.right", "Chat"),
            (true, "pencil", "Edit: click parts of the component to change them"),
        ])
    }
}

/// Replaces the library's tab bar while a component is open.
struct ComponentBackButton: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Button { model.openAssets() } label: { Label("Library", systemImage: "chevron.left").labelStyle(.titleAndIcon) }
            .help("Back to the asset library")
    }
}

/// A library component on its own screen, apart from the library: no tabs, no search.
struct ComponentScreen: View {
    @Environment(AppModel.self) private var model
    let id: String

    var body: some View {
        ComponentWorkspace(id: id)
            .background(Color(nsColor: .windowBackgroundColor))
            .navigationTitle(model.assets.asset(id)?.name ?? "Component")
            .toolbar(removing: .title)
            .toolbar {
                if #available(macOS 26.0, *) { ToolbarSpacer(.fixed, placement: .navigation) }
                ToolbarItem(placement: .navigation) { ComponentBackButton() }
                if #available(macOS 26.0, *) { ToolbarSpacer(.fixed, placement: .navigation) }
                ToolbarItem(placement: .navigation) { ComponentModeSelector() }
                    .ownBackground()
                if #available(macOS 26.0, *) { ToolbarSpacer(.flexible) }
                ToolbarItemGroup(placement: .primaryAction) { ComponentToolbarItems() }
            }
    }
}
