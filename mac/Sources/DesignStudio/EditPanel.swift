import SwiftUI
import AppKit

/// The Edit tab of the left column: page-wide controls, or the selected element's properties.
/// Every change shows live in the preview and is saved with the other direct edits (Save as Version).
struct EditPanel: View {
    @Environment(AppModel.self) private var model
    @AppStorage("tweaksEnabled") private var tweaksEnabled = true
    @AppStorage("editLayersOpen") private var showLayers = false

    var body: some View {
        VStack(spacing: 0) {
            if model.currentVersion != nil && showLayers { LayersList() } else { panel }
        }
        .background(UndoKeys(model: model))
        .disabled(model.isGeneratingHere)
    }

    private var panel: some View {
        Group {
            if model.currentVersion == nil {
                VStack(spacing: 8) {
                    Image(systemName: "cursorarrow.rays").font(.system(size: 24)).foregroundStyle(.tertiary)
                    Text("Nothing to edit yet").font(.system(size: 13, weight: .semibold))
                    Text("Create a design in the chat first.").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let s = model.editSelection {
                ElementInspector(sel: s)
                    .id("\(s.selector) \(model.editTargetKey ?? "")")
            } else if tweaksEnabled {
                VStack(spacing: 0) {
                    InsertAssetButton().padding(.horizontal, 12).padding(.top, 10)
                    ScrollView {
                        if !model.tweaks.isEmpty {
                            EditSection("Page") { PageStylesSection() }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(14)
                        }
                    }
                    PageControlsButton(curated: !model.tweaks.isEmpty)
                        .padding([.horizontal, .bottom], 12)
                        .padding(.top, 8)
                }
            } else {
                Text("No element selected")
                    .font(.system(size: 12.5)).foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

// MARK: - Element inspector

private struct ElementInspector: View {
    @Environment(AppModel.self) private var model
    let sel: ElementSelection
    @State private var ask = ""
    @FocusState private var asking: Bool
    @State private var dropping = false

    private func px(_ prop: String) -> Double? { Tweaks.number(model.elementValue(prop))?.0 }
    private func set(_ prop: String, _ value: String) { model.setElementStyle([prop: value]) }
    private func setPx(_ prop: String) -> (Double) -> Void { { set(prop, Tweaks.format($0, unit: "px")) } }

    private var lineHeightRatio: Double? {
        let v = model.elementValue("line-height")
        if v == "normal" { return 1.2 }
        guard let (n, unit) = Tweaks.number(v) else { return nil }
        if unit.isEmpty { return n }
        if unit == "px", let fs = px("font-size"), fs > 0 { return (n / fs * 100).rounded() / 100 }
        return nil
    }

    private var align: String {
        switch model.elementValue("text-align") {
        case "center": "center"; case "right", "end": "right"; case "justify": "justify"; default: "left"
        }
    }

    /// Written the way the page reports them back, so a saved choice is still recognised.
    private static let shadows: [(name: String, css: String)] = [
        ("None", "none"),
        ("Soft", "rgba(0, 0, 0, 0.08) 0px 2px 8px 0px"),
        ("Medium", "rgba(0, 0, 0, 0.14) 0px 8px 24px 0px"),
        ("Strong", "rgba(0, 0, 0, 0.24) 0px 16px 48px 0px"),
    ]

    private func blur(_ prop: String) -> Double {
        let v = model.elementValue(prop)
        guard let r = v.range(of: "blur(") else { return 0 }
        return Tweaks.number(String(v[r.upperBound...].prefix { $0 != ")" }))?.0 ?? 0
    }

    private var isFlexOrGrid: Bool { let d = model.elementValue("display"); return d.contains("flex") || d.contains("grid") }

    /// An element's tag in words, for the "Ask Claude…" hint (a bare "ol" or "li" means nothing to most people).
    static func plainName(_ tag: String) -> String {
        let t = tag.lowercased()
        let names = ["ol": "list", "ul": "list", "li": "list item", "p": "paragraph", "a": "link", "img": "image", "svg": "graphic",
                     "button": "button", "nav": "navigation", "header": "header", "footer": "footer", "section": "section",
                     "div": "block", "span": "text", "form": "form", "input": "field", "table": "table", "video": "video",
                     "figure": "figure", "blockquote": "quote", "label": "label", "main": "page", "article": "article"]
        if t.count == 2, t.hasPrefix("h"), t.last?.isNumber == true { return "heading" }
        return names[t] ?? "element"
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header: what is selected, select parent, deselect.
            HStack(spacing: 8) {
                Image(systemName: "square.dashed").foregroundStyle(Color.appAccent)
                Text(sel.label.isEmpty ? sel.tag : sel.label)
                    .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                Button { model.selectElement(sel.parent) } label: { Image(systemName: "arrow.up.left") }
                    .buttonStyle(.borderless).foregroundStyle(.secondary).disabled(sel.parent.isEmpty)
                    .help("Select the parent element").accessibilityLabel("Select the parent element")
                Button { model.editSelection = nil } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless).foregroundStyle(.secondary)
                    .help("Deselect (Esc)").accessibilityLabel("Deselect")
            }
            .padding(.horizontal, 14).frame(height: 40)
            Divider()
            HStack(spacing: 8) {
                Button { model.saveSelectionAsComponent() } label: {
                    if let n = model.savedComponent {
                        Label("Saved “\(n)”", systemImage: "checkmark.circle.fill").frame(maxWidth: .infinity).foregroundStyle(.green)
                    } else {
                        Label(model.savedAsset(for: sel) == nil ? "Save as Component" : "Update Component", systemImage: "rectangle.on.rectangle.angled").frame(maxWidth: .infinity)
                    }
                }
                .controlSize(.regular)
                if let saved = model.savedAsset(for: sel) {
                    Button { model.openComponent(saved.id) } label: { Image(systemName: "arrow.right") }
                        .controlSize(.regular).help("Open the component").accessibilityLabel("Open the component")
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .motion(.easeOut(duration: 0.2), value: model.savedComponent)
            .help("Saves this element to your asset library so you can reuse and refine it")
            InsertAssetButton(title: "Insert After").padding(.horizontal, 14).padding(.bottom, 8)
            Divider()
            TargetBar(sel: sel)
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if sel.leaf {
                        EditSection("Text") {
                            ElementTextField(text: textContent) { model.setElementText($0) }
                        }
                    }

                    EditSection("Typography") {
                        Row("Size") { NumberField(value: px("font-size"), range: 1...400, commit: setPx("font-size")) }
                        Row("Weight") {
                            Picker("", selection: Binding(
                                get: { Int(model.elementValue("font-weight")) ?? 400 },
                                set: { set("font-weight", String($0)) })) {
                                ForEach([100, 200, 300, 400, 500, 600, 700, 800, 900], id: \.self) { w in
                                    Text(weightName(w)).tag(w)
                                }
                            }
                            .labelsHidden().fixedSize()
                        }
                        Row("Line height") {
                            NumberField(value: lineHeightRatio, unit: "×", step: 0.05, range: 0.5...4) { set("line-height", Tweaks.format($0, unit: "")) }
                        }
                        Row("Letter spacing") {
                            NumberField(value: model.elementValue("letter-spacing") == "normal" ? 0 : px("letter-spacing"), step: 0.25,
                                        range: -20...40, commit: setPx("letter-spacing"))
                        }
                        Row("Color") { ColorField(value: model.elementValue("color")) { set("color", $0) } }
                        ValueRow("Font", "font-family", width: 160)
                        ChoiceRow("Style", "font-style", ["normal", "italic"])
                        ChoiceRow("Case", "text-transform", ["none", "uppercase", "lowercase", "capitalize"])
                        ChoiceRow("Decoration", "text-decoration-line", ["none", "underline", "line-through", "overline"])
                        ValueRow("Text shadow", "text-shadow", width: 160)
                        Row("Align") {
                            Picker("", selection: Binding(get: { align }, set: { set("text-align", $0) })) {
                                Image(systemName: "text.alignleft").tag("left")
                                Image(systemName: "text.aligncenter").tag("center")
                                Image(systemName: "text.alignright").tag("right")
                                Image(systemName: "text.justify").tag("justify")
                            }
                            .pickerStyle(.segmented).labelsHidden().fixedSize().tint(Color.appAccent)
                        }
                    }

                    EditSection("Fill") {
                        Row("Background") {
                            ColorField(value: model.elementValue("background-color"), allowNone: true) { set("background-color", $0) }
                        }
                        ValueRow("Image", "background-image", width: 160)
                        GradientEditor()
                        Row("Opacity") {
                            Slider(value: Binding(get: { Double(model.elementValue("opacity")) ?? 1 },
                                                  set: { set("opacity", Tweaks.format(($0 * 100).rounded() / 100, unit: "")) }), in: 0...1)
                                .controlSize(.small).tint(Color.appAccent)
                            Text("\(Int(((Double(model.elementValue("opacity")) ?? 1) * 100).rounded()))%")
                                .font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary).frame(width: 34, alignment: .trailing)
                        }
                    }

                    EditSection("Layout") {
                        ChoiceRow("Display", "display", ["block", "inline", "inline-block", "flex", "inline-flex", "grid", "none"])
                        if isFlexOrGrid {
                            if model.elementValue("display").contains("grid") {
                                ValueRow("Columns", "grid-template-columns", width: 160)
                            } else {
                                ChoiceRow("Direction", "flex-direction", ["row", "row-reverse", "column", "column-reverse"])
                                ChoiceRow("Wrap", "flex-wrap", ["nowrap", "wrap"])
                            }
                            ChoiceRow("Justify", "justify-content", ["normal", "flex-start", "center", "flex-end", "space-between", "space-around", "space-evenly"])
                            ChoiceRow("Align items", "align-items", ["normal", "stretch", "flex-start", "center", "flex-end", "baseline"])
                        }
                        ChoiceRow("Position", "position", ["static", "relative", "absolute", "fixed", "sticky"])
                        if !["", "static"].contains(model.elementValue("position")) {
                            ForEach(["top", "right", "bottom", "left"], id: \.self) { ValueRow($0.capitalized, $0, pixels: true) }
                        }
                        ValueRow("Layer", "z-index")
                        ChoiceRow("Overflow", "overflow", ["visible", "hidden", "scroll", "auto"])
                    }

                    EditSection("Spacing") {
                        BoxField(title: "Padding", prop: "padding")
                        BoxField(title: "Margin", prop: "margin")
                        if isFlexOrGrid {
                            Row("Gap") { NumberField(value: model.elementValue("gap") == "normal" ? 0 : px("gap"), range: 0...400, commit: setPx("gap")) }
                        }
                    }

                    EditSection("Shape") {
                        Row("Radius") {
                            NumberField(value: px("border-top-left-radius"), range: 0...999) { set("border-radius", Tweaks.format($0, unit: "px")) }
                        }
                        Row("Border") {
                            NumberField(value: px("border-top-width"), range: 0...40, width: 40) { w in
                                model.setElementStyle(["border-width": Tweaks.format(w, unit: "px"),
                                                       "border-style": w > 0 ? "solid" : "none"])
                            }
                            ColorField(value: model.elementValue("border-top-color"), compact: true) { set("border-color", $0) }
                        }
                        ChoiceRow("Border style", "border-top-style", ["none", "solid", "dashed", "dotted", "double"], writes: "border-style")
                        Row("Shadow") {
                            let now = model.elementValue("box-shadow").isEmpty ? "none" : model.elementValue("box-shadow")
                            Picker("", selection: Binding(get: { now }, set: { set("box-shadow", $0) })) {
                                ForEach(Self.shadows, id: \.css) { Text($0.name).tag($0.css) }
                                if !Self.shadows.contains(where: { $0.css == now }) { Text("Custom").tag(now) }
                            }
                            .labelsHidden().fixedSize()
                        }
                        ShadowEditor()
                    }

                    EditSection("Size") {
                        Row("Width") { SizeField(value: model.elementValue("width")) { set("width", $0) } }
                        Row("Height") { SizeField(value: model.elementValue("height")) { set("height", $0) } }
                        ValueRow("Min width", "min-width", pixels: true)
                        ValueRow("Max width", "max-width", pixels: true)
                        ValueRow("Min height", "min-height", pixels: true)
                        ValueRow("Max height", "max-height", pixels: true)
                        Toggle("Hide this element", isOn: Binding(
                            get: { model.elementValue("display") == "none" },
                            set: { set("display", $0 ? "none" : "") }))
                            .toggleStyle(.checkbox).tint(Color.appAccent)
                            .font(.system(size: 12))
                    }

                    EditSection("Effects") {
                        Row("Blur") { NumberField(value: blur("filter"), range: 0...200) { set("filter", $0 > 0 ? "blur(\(Tweaks.format($0, unit: "px")))" : "none") } }
                        Row("Backdrop blur") { NumberField(value: blur("backdrop-filter"), range: 0...200) { set("backdrop-filter", $0 > 0 ? "blur(\(Tweaks.format($0, unit: "px")))" : "none") } }
                        ValueRow("Rotate", "rotate")
                        ValueRow("Scale", "scale")
                        ChoiceRow("Blend", "mix-blend-mode", ["normal", "multiply", "screen", "overlay", "darken", "lighten", "difference"])
                        ChoiceRow("Cursor", "cursor", ["auto", "default", "pointer", "text", "move", "grab", "not-allowed"])
                        ValueRow("Transition", "transition", width: 160)
                    }

                    EditSection("CSS") { CustomCSS() }

                    if model.selectedElementEdited {
                        Button(role: .destructive) { model.resetSelectedElement() } label: {
                            Label("Reset This Element's Styles", systemImage: "arrow.uturn.backward")
                        }
                        .controlSize(.small)
                    }
                }
                .padding(14)
            }
            .tint(.primary)   // menus and links in the text colour; the accent stays for sending

            Divider()
            // Ask Claude about this element (the answer appears in the chat). Images can be attached or dropped.
            VStack(alignment: .leading, spacing: 8) {
                if !model.attachments.isEmpty { AttachmentChips() }
                TextField("Ask Claude to change this \(Self.plainName(sel.tag))…", text: $ask, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .lineLimit(1...4)
                    .focused($asking)
                    .shiftReturnNewline()
                    .onSubmit(send)
                HStack(spacing: 8) {
                    Button { model.pickImages() } label: {
                        Image(systemName: "paperclip")
                            .font(.system(size: 12, weight: .semibold))
                            .frame(width: 22, height: 22)
                            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.primary.opacity(0.05)))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Attach images")
                    Spacer()
                    Button(action: send) {
                        Image(systemName: "arrow.up").font(.system(size: 12, weight: .bold))
                            .foregroundStyle(ask.trimmingCharacters(in: .whitespaces).isEmpty ? Color.white : Color.onAccent)
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(ask.trimmingCharacters(in: .whitespaces).isEmpty ? Color.secondary.opacity(0.35) : Color.appAccent))
                    }
                    .buttonStyle(.plain)
                    .disabled(ask.trimmingCharacters(in: .whitespaces).isEmpty || model.isGenerating)
                    .help("Send")
                }
            }
            .promptBox(focused: asking, dropping: dropping)
            .onDrop(of: [.image, .fileURL], isTargeted: $dropping) { model.handleImageDrop($0) }
            .padding([.horizontal, .bottom], 12)
            .padding(.top, 8)
        }
    }

    private var textContent: String {
        // innerHTML of a text-only element: undo the HTML escaping.
        sel.inner.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&nbsp;", with: " ").replacingOccurrences(of: "&amp;", with: "&")
    }

    private func send() {
        let p = ask.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !p.isEmpty, !model.isGenerating else { return }
        ask = ""
        model.askClaudeAboutSelection(p)
    }

    private func weightName(_ w: Int) -> String {
        switch w {
        case 100: "100 Thin"; case 200: "200 Extra Light"; case 300: "300 Light"; case 400: "400 Regular"
        case 500: "500 Medium"; case 600: "600 Semibold"; case 700: "700 Bold"; case 800: "800 Extra Bold"
        default: "900 Black"
        }
    }

    /// Four values (top, right, bottom, left) for padding or margin.
    private struct BoxField: View {
        @Environment(AppModel.self) private var model
        var title: String
        var prop: String

        var body: some View {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 12)).foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    ForEach([("top", "T"), ("right", "R"), ("bottom", "B"), ("left", "L")], id: \.0) { side, short in
                        VStack(spacing: 2) {
                            NumberField(value: Tweaks.number(model.elementValue("\(prop)-\(side)"))?.0, unit: "", showStepper: false,
                                        range: prop == "margin" ? -999...999 : 0...999, width: 44) { v in
                                model.setElementStyle(["\(prop)-\(side)": Tweaks.format(v, unit: "px")])
                            }
                            Text(short).font(.system(size: 9.5, weight: .medium)).foregroundStyle(.tertiary)
                        }
                    }
                }
            }
        }
    }
}

/// Bottom of the Edit tab: describe the page controls you want; Claude adds them in the background.
/// Sending it empty lets Claude pick (or curate) the controls itself.
private struct PageControlsButton: View {
    @Environment(AppModel.self) private var model
    var curated: Bool
    @State private var wishes = ""
    @FocusState private var focused: Bool

    var body: some View {
        let busy = model.addingControlsID == model.selectedID && model.addingControlsID != nil
        VStack(alignment: .trailing, spacing: 8) {
            TextField(busy ? "Adding page controls…" : "Describe the page controls you want…", text: $wishes, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .lineLimit(1...4)
                .focused($focused)
                .shiftReturnNewline()
                .onSubmit(send)
                .disabled(busy)
            Button(action: send) {
                Group {
                    if busy { ProgressView().controlSize(.small) } else { Image(systemName: "sparkles").font(.system(size: 12, weight: .semibold)) }
                }
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.appAccent.opacity(busy ? 0.15 : 1)))
                .foregroundStyle(busy ? Color.primary : Color.onAccent)
            }
            .buttonStyle(.plain)
            .disabled(busy || model.isGenerating)
            .help(wishes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                  ? (curated ? "Let Claude curate the page controls" : "Let Claude add page controls")
                  : "Add these page controls")
        }
        .promptBox(focused: focused)
    }

    private func send() {
        guard model.addingControlsID == nil, !model.isGenerating else { return }
        let w = wishes.trimmingCharacters(in: .whitespacesAndNewlines)
        wishes = ""
        model.addPageControls(wishes: w.isEmpty ? nil : w)
    }
}

// MARK: - Building blocks

struct EditSection<Content: View>: View {
    var title: String
    @ViewBuilder var content: Content
    @AppStorage("editClosedSections") private var closed = ""

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            let isClosed = closed.split(separator: ",").contains(Substring(title))
            Button {
                var set = Set(closed.split(separator: ",").map(String.init))
                if set.remove(title) == nil { set.insert(title) }
                closed = set.sorted().joined(separator: ",")
            } label: {
                HStack(spacing: 5) {
                    Text(title.uppercased()).font(.system(size: 10.5, weight: .semibold)).tracking(0.4)
                    Image(systemName: isClosed ? "chevron.right" : "chevron.down").font(.system(size: 8, weight: .bold))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if !isClosed { content }
        }
    }
}

private struct Row<Content: View>: View {
    var label: String
    @ViewBuilder var content: Content

    init(_ label: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(label).font(.system(size: 12)).foregroundStyle(.secondary)
                .frame(width: 92, alignment: .leading)
            content
            Spacer(minLength: 0)
        }
    }
}

/// A property with a fixed set of values; anything else the page uses stays selectable.
private struct ChoiceRow: View {
    @Environment(AppModel.self) private var model
    var label: String, prop: String, options: [String]
    var writes: String?

    init(_ label: String, _ prop: String, _ options: [String], writes: String? = nil) {
        self.label = label; self.prop = prop; self.options = options; self.writes = writes
    }

    var body: some View {
        let now = writes.flatMap { model.elementOverrides[$0] } ?? model.elementValue(prop)
        Row(label) {
            Picker("", selection: Binding(get: { now }, set: { model.setElementStyle([writes ?? prop: $0]) })) {
                ForEach(options, id: \.self) { Text($0).tag($0) }
                if !options.contains(now) { Text(now.isEmpty ? "–" : now).tag(now) }
            }
            .labelsHidden().fixedSize()
        }
    }
}

/// A property typed as CSS. With `pixels`, a bare number means px.
private struct ValueRow: View {
    @Environment(AppModel.self) private var model
    var label: String, prop: String
    var width: CGFloat
    var pixels: Bool

    init(_ label: String, _ prop: String, width: CGFloat = 96, pixels: Bool = false) {
        self.label = label; self.prop = prop; self.width = width; self.pixels = pixels
    }

    var body: some View {
        Row(label) {
            TweakTextField(value: model.elementValue(prop)) { v in
                model.setElementStyle([prop: pixels && Double(v) != nil ? v + "px" : v])
            }
            .frame(width: width)
        }
    }
}

/// Any CSS property: the element's own declarations, editable, and a field to add more.
private struct CustomCSS: View {
    @Environment(AppModel.self) private var model
    @State private var new = ""

    var body: some View {
        let own = model.elementOverrides
        ForEach(own.keys.sorted(), id: \.self) { prop in
            HStack(spacing: 6) {
                Text(prop).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).frame(width: 112, alignment: .leading).help(prop)
                TweakTextField(value: own[prop] ?? "") { add("\(prop): \($0)") }
                Button { model.setElementStyle([prop: ""]) } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless).foregroundStyle(.secondary)
                    .help("Remove").accessibilityLabel("Remove \(prop)")
            }
        }
        TextField("property: value", text: $new)
            .textFieldStyle(.roundedBorder)
            .font(.system(size: 11.5, design: .monospaced))
            .onSubmit { if add(new) { new = "" } }
    }

    /// Takes one or more "property: value" pairs. Braces and tags would break the saved style block.
    @discardableResult private func add(_ text: String) -> Bool {
        guard !text.contains(where: { "{}<>".contains($0) }) else { return false }
        var props: [String: String] = [:]
        for decl in text.split(separator: ";") {
            let parts = decl.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard let name = parts.first, !name.isEmpty, name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }) else { return false }
            props[name.hasPrefix("--") ? name : name.lowercased()] = parts.count == 2
                ? parts[1].replacingOccurrences(of: "!important", with: "").trimmingCharacters(in: .whitespaces) : ""
        }
        guard !props.isEmpty, text.contains(":") else { return false }
        model.setElementStyle(props)
        return true
    }
}

/// A number with optional stepper and unit; commits on Return, losing focus or stepping.
struct NumberField: View {
    var value: Double?
    var unit: String = "px"
    var step: Double = 1
    var showStepper = true
    var range: ClosedRange<Double> = -9999...9999
    var width: CGFloat = 52
    var commit: (Double) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    private func clamp(_ v: Double) -> Double { min(max(v, range.lowerBound), range.upperBound) }
    private var parsed: Double? { Double(text.replacingOccurrences(of: ",", with: ".").filter { "-0123456789.".contains($0) }) }

    var body: some View {
        HStack(spacing: 3) {
            TextField("", text: $text)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11.5).monospacedDigit())
                .multilineTextAlignment(.trailing)
                .frame(width: width)
                .focused($focused)
                .onSubmit { if let n = parsed { commit(clamp(n)) } }
            if showStepper {
                Stepper("", onIncrement: { commit(clamp((value ?? 0) + step)) },
                        onDecrement: { commit(clamp((value ?? 0) - step)) })
                    .labelsHidden().controlSize(.small)
            }
            if !unit.isEmpty { Text(unit).font(.system(size: 11)).foregroundStyle(.secondary) }
        }
        .onChange(of: value, initial: true) { _, v in if !focused { text = v.map { Tweaks.format($0, unit: "") } ?? "" } }
        .onChange(of: focused) { _, f in if !f, let n = parsed, n != value { commit(clamp(n)) } }
    }
}

/// Colour picker plus hex field. allowNone adds a "none" button (transparent).
struct ColorField: View {
    var value: String
    var allowNone = false
    var compact = false
    var commit: (String) -> Void

    private var color: NSColor? { CSSColor.parse(value) }
    private var isNone: Bool { (color?.alphaComponent ?? 0) == 0 }

    var body: some View {
        HStack(spacing: 6) {
            ColorPicker("", selection: Binding(
                get: { Color(nsColor: color ?? .clear) },
                set: { commit(CSSColor.hex(NSColor($0))) }), supportsOpacity: true)
                .labelsHidden()
            if !compact {
                TweakTextField(value: isNone ? "none" : (color.map(CSSColor.hex) ?? value)) { v in
                    commit(v == "none" ? "transparent" : v)
                }
                .frame(width: 84)
            }
            if allowNone {
                Button { commit("transparent") } label: { Image(systemName: "nosign") }
                    .buttonStyle(.borderless).help("No background").accessibilityLabel("No background")
                    .disabled(isNone)
            }
        }
    }
}

/// Free size value: auto, 320 (px), 50%, 20rem…
private struct SizeField: View {
    var value: String
    var commit: (String) -> Void

    var body: some View {
        TweakTextField(value: Tweaks.number(value).map { Tweaks.format(($0.0).rounded(), unit: $0.1) } ?? value) { v in
            let t = v.trimmingCharacters(in: .whitespaces)
            commit(Double(t) != nil ? t + "px" : t)
        }
        .frame(width: 96)
        .help("e.g. auto, 320, 50%, 20rem")
    }
}

/// Multi-line text for a text-only element; commits on Return or losing focus.
private struct ElementTextField: View {
    var text: String
    var commit: (String) -> Void
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("Text", text: $draft, axis: .vertical)
            .textFieldStyle(.roundedBorder)
            .font(.system(size: 12.5))
            .lineLimit(1...8)
            .focused($focused)
            .onSubmit { if draft != text { commit(draft) } }
            .onChange(of: focused) { _, f in if !f, draft != text { commit(draft) } }
            .onChange(of: text, initial: true) { _, t in if !focused { draft = t } }
    }
}
