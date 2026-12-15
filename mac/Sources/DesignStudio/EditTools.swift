import SwiftUI
import AppKit
import WebKit

// MARK: - Layers and canvas drags

struct LayerNode: Identifiable, Hashable {
    var id: Int
    var selector: String
    var label: String
    var text: String
    var depth: Int
    var slide = -1   // deck slide or document page it's on (-1 = none)
    var page = -1
}

/// Direct edits as they were before a change, for undo and redo.
struct EditSnapshot {
    var elements: [String: [String: [String: String]]]
    var cleared: [String: Set<String>]
    var tweaks: [String: String]
    var fonts: [String: String]
    var pages: [String: String]
    var texts: Int
}

extension AppModel {
    static let phoneQuery = "@media (max-width: 600px)"

    /// "Phones only" counts while the phone preview is showing.
    var editsPhoneOnly: Bool { editPhoneOnly && device == .mobile }

    /// The selector the panel's changes are written under: this element or all similar, a state, phones only.
    var editTargetKey: String? {
        guard let s = editSelection else { return nil }
        let sel = (editScope ?? s.selector) + (editState.isEmpty ? "" : ":\(editState)")
        return editsPhoneOnly ? Self.phoneQuery + ElementCSS.mediaSeparator + sel : sel
    }

    // MARK: undo

    private var historyKey: String { "\(selectedID ?? "")|\(viewing ?? -1)" }
    private var snapshot: EditSnapshot {
        EditSnapshot(elements: elementEdits, cleared: clearedSelectors, tweaks: tweakValues, fonts: tweakFonts, pages: directPages, texts: textEditCount)
    }
    var canUndoEdit: Bool { historyScope == historyKey && !undoStack.isEmpty }
    var canRedoEdit: Bool { historyScope == historyKey && !redoStack.isEmpty }

    /// Call before a direct edit. Changes with the same tag in quick succession (a slider drag) undo as one.
    func recordEdit(_ tag: String) {
        if historyScope != historyKey { clearEditHistory(); historyScope = historyKey }
        let now = Date()
        if tag != lastEditTag || now.timeIntervalSince(lastEditAt) > 0.8 {
            undoStack.append(snapshot)
            if undoStack.count > 100 { undoStack.removeFirst() }
        }
        redoStack = []
        lastEditTag = tag; lastEditAt = now
    }

    func clearEditHistory() { undoStack = []; redoStack = []; lastEditTag = "" }

    func undoEdit() {
        guard canUndoEdit, !isGeneratingHere, let s = undoStack.popLast() else { return }
        redoStack.append(snapshot); restore(s)
    }

    func redoEdit() {
        guard canRedoEdit, !isGeneratingHere, let s = redoStack.popLast() else { return }
        undoStack.append(snapshot); restore(s)
    }

    private func restore(_ s: EditSnapshot) {
        // Element styles are re-pushed live; text and page variables need the page loaded again.
        let reload = s.pages != directPages || s.tweaks != tweakValues || s.fonts != tweakFonts
        elementEdits = s.elements; clearedSelectors = s.cleared
        tweakValues = s.tweaks; tweakFonts = s.fonts; directPages = s.pages; textEditCount = s.texts
        lastEditTag = ""
        if reload { domSyncedHTML = nil; reloadToken += 1 }
        refreshEditSelection()
    }

    // MARK: messages from the canvas

    func handleEditMessage(_ d: [String: Any]) {
        if let props = d["drag"] as? [String: String] {
            runInPreview("window.__ldsDragDone && window.__ldsDragDone()")   // runs after the CSS below is in the page
            lastEditTag = ""
            setElementStyle(props)
        }
        if let c = d["component"] as? [String: Any] { saveComponent(html: c["html"] as? String ?? "", css: c["css"] as? String ?? "",
                                                                     label: c["label"] as? String ?? "", text: c["text"] as? String ?? "", place: c) }
        if let tree = d["tree"] as? [[String: Any]] {
            layers = tree.enumerated().map { i, n in
                LayerNode(id: i, selector: n["selector"] as? String ?? "", label: n["label"] as? String ?? "",
                          text: n["text"] as? String ?? "", depth: (n["depth"] as? NSNumber)?.intValue ?? 0,
                          slide: (n["slide"] as? NSNumber)?.intValue ?? -1, page: (n["page"] as? NSNumber)?.intValue ?? -1)
            }
        }
    }

    /// Goes to the slide or page the element is on, selects it and points at it.
    func hunt(_ n: LayerNode) {
        if isDeck, n.slide >= 0 { goToSlide(n.slide) }
        if isPrint, n.page >= 0 { printPage = n.page }
        selectElement(n.selector)
        runInPreview("window.__ldsHunt && window.__ldsHunt(\((try? JSONSerialization.data(withJSONObject: n.selector, options: .fragmentsAllowed)).map { String(decoding: $0, as: UTF8.self) } ?? "''"))")
    }

    /// Asks the page for the selected element as a component; it comes back in handleEditMessage.
    func saveSelectionAsComponent() {
        guard let sel = editSelection ?? selection else { return }
        componentPending = true
        componentTarget = savedAsset(for: sel)?.id
        componentKey = "\(selectedID ?? "")|\(sel.selector)"
        runInPreview("window.__ldsComponent && window.__ldsComponent(\(jsString(sel.selector)))")
    }

    /// Stores the element in the asset library as a component that remembers where it came from.
    func saveComponent(html: String, css: String, label: String, text: String, place: [String: Any]) {
        guard componentPending, !html.isEmpty else { return }
        componentPending = false
        let base = text.isEmpty ? label : text
        let name = base.isEmpty ? "Component" : String(base.prefix(32)).capitalized
        let file = "<style>\n\(css)\n</style>\n\(html)\n"
        do {
            let a: LibraryAsset
            if let target = componentTarget, assets.asset(target) != nil {
                assets.update(target, content: Data(file.utf8)) { _ in }   // the earlier file stays under Versions
                a = assets.asset(target)!
                if let pid = selectedID { setStamp(pid, a.id, a.revision) }
            } else {
                a = try assets.add(data: Data(file.utf8), filename: name + ".html", name: name, kind: .component,
                                   note: "Saved from \(project?.name ?? "a design"). Reusable \(label) component.")
                if let pid = selectedID { setOrigin(a.id, pid) }
                nameComponent(a, html: html, label: label, text: text)
            }
            markComponent(a, at: place)
            savedComponent = a.name
            if let k = componentKey { componentAssets[k] = a.id }
            Task { try? await Task.sleep(for: .seconds(3.5)); if savedComponent == assets.asset(a.id)?.name { savedComponent = nil } }
        } catch { self.error = "Couldn't save the component: \(error.localizedDescription)" }
    }

    /// A fast model gives the new component a short name, unless you have renamed it meanwhile.
    private func nameComponent(_ a: LibraryAsset, html: String, label: String, text: String) {
        let ask = "Name this UI component for a component library in 1 to 3 words, by what it is (e.g. \"Profile Header\", \"Buy Button\"). Reply with the name only.\n\nElement: \(label)\nText: \(text)\n\n"
            + String(ComponentWorkspace.shorten(html).0.prefix(3000))
        Task {
            var raw = ""
            let stream = ClaudeRunner().runBackground(system: "You name UI components. Reply with the name only.",
                                                      model: BackgroundModel.fast, effort: "low", content: [["type": "text", "text": ask]])
            do { for try await ev in stream { if case .text(let t) = ev { raw += t } } } catch { return }
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: .newlines)[0]
            let name = String(line.trimmingCharacters(in: CharacterSet(charactersIn: " \"'.*#`")).prefix(40))
            guard !name.isEmpty, assets.asset(a.id)?.name == a.name else { return }
            assets.update(a.id) { $0.name = name }
            if savedComponent == a.name {
                savedComponent = name
                Task { try? await Task.sleep(for: .seconds(3)); if savedComponent == name { savedComponent = nil } }
            }
        }
    }

    func loadLayers() { runInPreview("window.__ldsTree && window.__ldsTree()") }
}

// MARK: - Undo keys

/// ⌘Z / ⇧⌘Z while the Edit tab is open. A focused text field keeps its own undo.
struct UndoKeys: NSViewRepresentable {
    var model: AppModel

    final class Keys: NSView {
        var model: AppModel?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
                MainActor.assumeIsolated { self?.handle(e) == true } ? nil : e
            }
        }

        private func handle(_ e: NSEvent) -> Bool {
            let flags = e.modifierFlags.intersection([.command, .shift, .option, .control])
            guard let model, e.window === window, e.charactersIgnoringModifiers?.lowercased() == "z",
                  flags == .command || flags == [.command, .shift] else { return false }
            let redo = flags.contains(.shift)
            var view = window?.firstResponder as? NSView
            if view is NSText { return false }
            while let v = view, !(v is WKWebView) { view = v.superview }
            if let web = view as? WKWebView {   // typing in the page itself: undo the typing
                web.evaluateJavaScript("!!(window.__ldsTextCur && window.__ldsTextCur())") { typing, _ in
                    MainActor.assumeIsolated {
                        if typing as? Bool == true { web.evaluateJavaScript("document.execCommand('\(redo ? "redo" : "undo")')") }
                        else if redo { model.redoEdit() } else { model.undoEdit() }
                    }
                }
            } else if redo { model.redoEdit() } else { model.undoEdit() }
            return true
        }
    }

    func makeNSView(context: Context) -> Keys { let v = Keys(); v.model = model; return v }
    func updateNSView(_ v: Keys, context: Context) { v.model = model }
}

// MARK: - Layers list

struct LayersList: View {
    @Environment(AppModel.self) private var model
    @State private var hovered: Int?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(model.layers) { n in
                        let on = n.selector == model.editSelection?.selector
                        HStack(spacing: 0) {
                        Button { model.selectElement(n.selector) } label: {
                            HStack(spacing: 6) {
                                Text(n.label).font(.system(size: 11.5, design: .monospaced))
                                Text(n.text).font(.system(size: 11)).foregroundStyle(.secondary)
                                Spacer(minLength: 0)
                            }
                            .lineLimit(1)
                            .padding(.leading, 14 + CGFloat(min(n.depth, 12)) * 12).padding(.trailing, 8).frame(height: 20)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if model.isDeck && n.slide >= 0 || model.isPrint && n.page >= 0 {
                            Text(model.isDeck ? "Slide \(n.slide + 1)" : "Page \(n.page + 1)")
                                .font(.system(size: 10)).opacity(0.6).padding(.trailing, 6)
                        }
                        Button { model.hunt(n) } label: { Image(systemName: "scope").frame(width: 28, height: 20).contentShape(Rectangle()) }
                            .buttonStyle(.plain)
                            .help("Find it on the page")
                            .accessibilityLabel("Find \(n.label) on the page")
                            .opacity(hovered == n.id ? 1 : 0)   // keeps its space, so rows don't shift
                        }
                        .background(on ? Color.appAccent.opacity(0.22) : .clear)
                        .onHover { over in if over { hovered = n.id } else if hovered == n.id { hovered = nil } }
                        .id(n.id)
                    }
                }
                .padding(.vertical, 4)
            }
            .onChange(of: model.editSelection?.selector) { _, s in
                if let n = model.layers.first(where: { $0.selector == s }) { proxy.scrollTo(n.id) }
            }
        }
        .frame(maxHeight: .infinity)
        .task(id: "\(model.selectedID ?? "")|\(model.viewing ?? -1)|\(model.currentPage ?? "")") {
            model.loadLayers()
            try? await Task.sleep(for: .seconds(1.2))   // again, once a page that was still loading is there
            if !Task.isCancelled { model.loadLayers() }
        }
    }
}

// MARK: - What the changes apply to

struct TargetBar: View {
    @Environment(AppModel.self) private var model
    let sel: ElementSelection

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 10) {
            row("Apply to") {
                Picker("Apply to", selection: $model.editScope) {
                    Text("This element").tag(String?.none)
                    ForEach(sel.similar, id: \.selector) { s in Text("All \(s.selector) (\(s.count))").tag(String?.some(s.selector)) }
                }
                .fixedSize().tint(.primary)
            }
            row("State") {
                Picker("State", selection: $model.editState) {
                    Text("Normal").tag("")
                    Text("Hover").tag("hover")
                    Text("Focus").tag("focus")
                    Text("Active").tag("active")
                }
                .pickerStyle(.segmented).tint(Color.appAccent)
            }
            if model.device == .mobile {
                row("Screens") {
                    Picker("Screens", selection: $model.editPhoneOnly) {
                        Text("All").tag(false)
                        Text("Phones only").tag(true)
                    }
                    .pickerStyle(.segmented).tint(Color.appAccent)
                }
            }
        }
        .labelsHidden()
        .padding(14)
        .onChange(of: model.editScope) { model.refreshEditSelection() }
        .onChange(of: model.editState) { model.refreshEditSelection() }
        .onChange(of: model.editPhoneOnly) { model.refreshEditSelection() }
    }

    /// Laid out like the panel's other rows.
    private func row(_ label: String, @ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 64, alignment: .leading)
            content()
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Values with several parts

/// Splits at `separator`, but not inside parentheses.
func splitCSS(_ s: String, by separator: Character) -> [String] {
    var out: [String] = [], current = "", depth = 0
    for c in s {
        if c == "(" { depth += 1 } else if c == ")" { depth -= 1 }
        if c == separator && depth == 0 { out.append(current); current = "" } else { current.append(c) }
    }
    out.append(current)
    return out.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
}

struct ShadowLayer: Equatable {
    var x = 0.0, y = 8.0, blur = 24.0, spread = 0.0
    var color = "rgba(0, 0, 0, 0.15)"
    var inset = false

    static func parse(_ value: String) -> [ShadowLayer] {
        guard value != "none" else { return [] }
        return splitCSS(value, by: ",").map { part in
            var layer = ShadowLayer(x: 0, y: 0, blur: 0), lengths: [Double] = []
            for token in splitCSS(part, by: " ") {
                if token == "inset" { layer.inset = true }
                else if let n = Double(token.hasSuffix("px") ? String(token.dropLast(2)) : token) { lengths.append(n) }
                else { layer.color = token }
            }
            if lengths.count > 0 { layer.x = lengths[0] }
            if lengths.count > 1 { layer.y = lengths[1] }
            if lengths.count > 2 { layer.blur = lengths[2] }
            if lengths.count > 3 { layer.spread = lengths[3] }
            return layer
        }
    }

    static func css(_ layers: [ShadowLayer]) -> String {
        guard !layers.isEmpty else { return "none" }
        func n(_ v: Double) -> String { "\(Int(v.rounded()))px" }
        return layers.map { "\($0.inset ? "inset " : "")\(n($0.x)) \(n($0.y)) \(n($0.blur)) \(n($0.spread)) \($0.color)" }.joined(separator: ", ")
    }
}

struct CSSGradient: Equatable {
    struct Stop: Equatable { var color: String; var at: Double }
    var radial = false
    var angle = 180.0
    var stops: [Stop] = [Stop(color: "#a78bfa", at: 0), Stop(color: "#f0abfc", at: 100)]

    /// nil for anything else (a picture, several layers).
    static func parse(_ value: String) -> CSSGradient? {
        guard splitCSS(value, by: ",").count == 1, value.hasSuffix(")") else { return nil }
        let radial = value.hasPrefix("radial-gradient(")
        guard radial || value.hasPrefix("linear-gradient("), let open = value.firstIndex(of: "(") else { return nil }
        var parts = splitCSS(String(value[value.index(after: open)...].dropLast()), by: ",")
        var g = CSSGradient(radial: radial)
        if let first = parts.first {
            let sides = ["to top": 0.0, "to right": 90, "to bottom": 180, "to left": 270,
                         "to top right": 45, "to bottom right": 135, "to bottom left": 225, "to top left": 315]
            if first.hasSuffix("deg"), let a = Double(first.dropLast(3)) { g.angle = a; parts.removeFirst() }
            else if let a = sides[first] { g.angle = a; parts.removeFirst() }
            else if radial, first.hasPrefix("circle") || first.hasPrefix("ellipse") || first.hasPrefix("at ") { parts.removeFirst() }
        }
        guard parts.count >= 2 else { return nil }
        g.stops = parts.enumerated().map { i, part in
            var tokens = splitCSS(part, by: " "), at = Double(i) / Double(parts.count - 1) * 100
            if tokens.count > 1, let last = tokens.last, last.hasSuffix("%"), let n = Double(last.dropLast()) { at = n; tokens.removeLast() }
            return Stop(color: tokens.joined(separator: " "), at: at)
        }
        return g
    }

    var css: String {
        let list = stops.map { "\($0.color) \(Int($0.at.rounded()))%" }.joined(separator: ", ")
        return radial ? "radial-gradient(circle, \(list))" : "linear-gradient(\(Int(angle.rounded()))deg, \(list))"
    }
}

private struct SliderRow: View {
    var label: String
    var value: Double
    var range: ClosedRange<Double>
    var set: (Double) -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(label).font(.system(size: 11.5)).foregroundStyle(.secondary).frame(width: 46, alignment: .leading)
            Slider(value: Binding(get: { min(max(value, range.lowerBound), range.upperBound) }, set: { set($0.rounded()) }), in: range)
                .controlSize(.small).tint(Color.appAccent)
            Text("\(Int(value.rounded()))").font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary).frame(width: 30, alignment: .trailing)
        }
    }
}

private func colorBinding(_ css: String, _ set: @escaping (String) -> Void) -> Binding<Color> {
    Binding(get: { Color(nsColor: CSSColor.parse(css) ?? .gray) }, set: { set(CSSColor.hex(NSColor($0))) })
}

struct ShadowEditor: View {
    @Environment(AppModel.self) private var model
    @State private var open = false

    var body: some View {
        let layers = ShadowLayer.parse(model.elementValue("box-shadow").isEmpty ? "none" : model.elementValue("box-shadow"))
        func write(_ new: [ShadowLayer]) { model.setElementStyle(["box-shadow": ShadowLayer.css(new)]) }
        func change(_ i: Int, _ edit: (inout ShadowLayer) -> Void) { var l = layers; edit(&l[i]); write(l) }
        return VStack(alignment: .leading, spacing: 8) {
            Button { open.toggle() } label: { Label("Edit shadow", systemImage: open ? "chevron.down" : "chevron.right") }
                .buttonStyle(.borderless).font(.system(size: 12))
            if open {
                ForEach(layers.indices, id: \.self) { i in
                    VStack(spacing: 5) {
                        HStack {
                            ColorPicker("", selection: colorBinding(layers[i].color) { c in change(i) { $0.color = c } }, supportsOpacity: true).labelsHidden()
                            Toggle("Inside", isOn: Binding(get: { layers[i].inset }, set: { on in change(i) { $0.inset = on } }))
                                .toggleStyle(.checkbox).tint(Color.appAccent).font(.system(size: 11.5))
                            Spacer()
                            Button { var l = layers; l.remove(at: i); write(l) } label: { Image(systemName: "xmark") }
                                .buttonStyle(.borderless).foregroundStyle(.secondary).help("Remove").accessibilityLabel("Remove shadow")
                        }
                        SliderRow(label: "X", value: layers[i].x, range: -100...100) { v in change(i) { $0.x = v } }
                        SliderRow(label: "Y", value: layers[i].y, range: -100...100) { v in change(i) { $0.y = v } }
                        SliderRow(label: "Blur", value: layers[i].blur, range: 0...150) { v in change(i) { $0.blur = v } }
                        SliderRow(label: "Spread", value: layers[i].spread, range: -50...50) { v in change(i) { $0.spread = v } }
                    }
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
                }
                Button { write(layers + [ShadowLayer()]) } label: { Label("Add layer", systemImage: "plus") }
                    .controlSize(.small)
            }
        }
    }
}

struct GradientEditor: View {
    @Environment(AppModel.self) private var model
    @State private var open = false

    var body: some View {
        let value = model.elementValue("background-image")
        let gradient = CSSGradient.parse(value)
        func write(_ g: CSSGradient) { model.setElementStyle(["background-image": g.css]) }
        func change(_ edit: (inout CSSGradient) -> Void) { guard var g = gradient else { return }; edit(&g); write(g) }
        return VStack(alignment: .leading, spacing: 8) {
            Button { open.toggle() } label: { Label("Edit gradient", systemImage: open ? "chevron.down" : "chevron.right") }
                .buttonStyle(.borderless).font(.system(size: 12))
            if open {
                if let g = gradient {
                    HStack {
                        Picker("", selection: Binding(get: { g.radial }, set: { r in change { $0.radial = r } })) {
                            Text("Linear").tag(false)
                            Text("Radial").tag(true)
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize().tint(Color.appAccent)
                        Spacer()
                        Button("Remove") { model.setElementStyle(["background-image": "none"]) }.controlSize(.small)
                    }
                    if !g.radial { SliderRow(label: "Angle", value: g.angle, range: 0...360) { v in change { $0.angle = v } } }
                    ForEach(g.stops.indices, id: \.self) { i in
                        HStack(spacing: 6) {
                            ColorPicker("", selection: colorBinding(g.stops[i].color) { c in change { $0.stops[i].color = c } }, supportsOpacity: true).labelsHidden()
                            SliderRow(label: "At %", value: g.stops[i].at, range: 0...100) { v in change { $0.stops[i].at = v } }
                            Button { change { $0.stops.remove(at: i) } } label: { Image(systemName: "xmark") }
                                .buttonStyle(.borderless).foregroundStyle(.secondary).disabled(g.stops.count <= 2)
                                .help("Remove").accessibilityLabel("Remove colour")
                        }
                    }
                    Button { change { $0.stops.append(.init(color: $0.stops.last?.color ?? "#ffffff", at: 100)) } } label: { Label("Add colour", systemImage: "plus") }
                        .controlSize(.small)
                } else {
                    Button(value == "none" || value.isEmpty ? "Add gradient" : "Replace with a gradient") { write(CSSGradient()) }
                        .controlSize(.small)
                }
            }
        }
    }
}

extension AppModel {
    /// The library asset this element was saved as (nil when it wasn't, or the asset is gone).
    func savedAsset(for sel: ElementSelection) -> LibraryAsset? {
        // A placed copy says which component it is.
        if let id = Self.componentIDs(in: String(sel.html.prefix { $0 != ">" })).first, let a = assets.asset(id) { return a }
        return componentAssets["\(selectedID ?? "")|\(sel.selector)"].flatMap { assets.asset($0) }
    }
}
