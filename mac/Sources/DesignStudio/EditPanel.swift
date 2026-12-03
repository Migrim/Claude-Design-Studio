import SwiftUI
import AppKit

/// The Edit tab of the left column: page-wide controls, or the selected element's properties.
/// Every change shows live in the preview and is saved with the other direct edits (Save as Version).
struct EditPanel: View {
    @Environment(AppModel.self) private var model
    @AppStorage("tweaksEnabled") private var tweaksEnabled = true

    var body: some View {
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
                    .id(s.selector)
            } else if tweaksEnabled {
                VStack(spacing: 0) {
                    ScrollView {
                        if !model.tweaks.isEmpty {
                            EditSection("Page") { PageStylesSection() }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(14)
                        }
                    }
                    PageControlsButton(curated: !model.tweaks.isEmpty)
                        .padding(10)
                }
            } else {
                Text("No element selected")
                    .font(.system(size: 12.5)).foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .disabled(model.isGeneratingHere)
    }
}

// MARK: - Element inspector

private struct ElementInspector: View {
    @Environment(AppModel.self) private var model
    let sel: ElementSelection
    @State private var ask = ""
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

    private var isFlexOrGrid: Bool { let d = model.elementValue("display"); return d.contains("flex") || d.contains("grid") }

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
                    .buttonStyle(.borderless).disabled(sel.parent.isEmpty)
                    .help("Select the parent element")
                Button { model.editSelection = nil } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .help("Deselect (Esc)")
            }
            .padding(.horizontal, 14).frame(height: 40)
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
                        Row("Align") {
                            Picker("", selection: Binding(get: { align }, set: { set("text-align", $0) })) {
                                Image(systemName: "text.alignleft").tag("left")
                                Image(systemName: "text.aligncenter").tag("center")
                                Image(systemName: "text.alignright").tag("right")
                                Image(systemName: "text.justify").tag("justify")
                            }
                            .pickerStyle(.segmented).labelsHidden().fixedSize()
                        }
                    }

                    EditSection("Fill") {
                        Row("Background") {
                            ColorField(value: model.elementValue("background-color"), allowNone: true) { set("background-color", $0) }
                        }
                        Row("Opacity") {
                            Slider(value: Binding(get: { Double(model.elementValue("opacity")) ?? 1 },
                                                  set: { set("opacity", Tweaks.format(($0 * 100).rounded() / 100, unit: "")) }), in: 0...1)
                                .controlSize(.small)
                            Text("\(Int(((Double(model.elementValue("opacity")) ?? 1) * 100).rounded()))%")
                                .font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary).frame(width: 34, alignment: .trailing)
                        }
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
                    }

                    EditSection("Size") {
                        Row("Width") { SizeField(value: model.elementValue("width")) { set("width", $0) } }
                        Row("Height") { SizeField(value: model.elementValue("height")) { set("height", $0) } }
                        Toggle("Hide this element", isOn: Binding(
                            get: { model.elementValue("display") == "none" },
                            set: { set("display", $0 ? "none" : "") }))
                            .toggleStyle(.checkbox)
                            .font(.system(size: 12))
                    }

                    if model.selectedElementEdited {
                        Button(role: .destructive) { model.resetSelectedElement() } label: {
                            Label("Reset This Element's Styles", systemImage: "arrow.uturn.backward")
                        }
                        .controlSize(.small)
                    }
                }
                .padding(14)
            }

            Divider()
            // Ask Claude about this element (the answer appears in the chat). Images can be attached or dropped.
            VStack(alignment: .leading, spacing: 8) {
            if !model.attachments.isEmpty { AttachmentChips() }
            HStack(spacing: 8) {
                Button { model.pickImages() } label: { Image(systemName: "paperclip") }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Attach images")
                TextField("Ask Claude to change this \(sel.tag)…", text: $ask, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .lineLimit(1...4)
                    .onSubmit(send)
                Button(action: send) {
                    Image(systemName: "arrow.up").font(.system(size: 12, weight: .semibold))
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(ask.trimmingCharacters(in: .whitespaces).isEmpty ? Color.secondary.opacity(0.3) : Color.appAccent))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .disabled(ask.trimmingCharacters(in: .whitespaces).isEmpty || model.isGenerating)
                .help("Send")
            }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(dropping ? Color.appAccent : Color.primary.opacity(0.12),
                              style: StrokeStyle(lineWidth: dropping ? 1.5 : 1, dash: dropping ? [5] : [])))
            .onDrop(of: [.image, .fileURL], isTargeted: $dropping) { model.handleImageDrop($0) }
            .padding(10)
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

    var body: some View {
        let busy = model.addingControlsID == model.selectedID && model.addingControlsID != nil
        HStack(spacing: 8) {
            TextField(busy ? "Adding page controls…" : "Describe the page controls you want…", text: $wishes, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .lineLimit(1...4)
                .onSubmit(send)
                .disabled(busy)
            Button(action: send) {
                Group {
                    if busy { ProgressView().controlSize(.small) } else { Image(systemName: "sparkles").font(.system(size: 12, weight: .semibold)) }
                }
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.appAccent.opacity(busy ? 0.15 : 1)))
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .disabled(busy || model.isGenerating)
            .help(wishes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                  ? (curated ? "Let Claude curate the page controls" : "Let Claude add page controls")
                  : "Add these page controls")
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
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

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title.uppercased())
                .font(.system(size: 10.5, weight: .semibold)).tracking(0.4)
                .foregroundStyle(.secondary)
            content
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
private struct ColorField: View {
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
                    .buttonStyle(.borderless).help("No background")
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
