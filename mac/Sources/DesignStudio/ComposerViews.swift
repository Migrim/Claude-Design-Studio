import SwiftUI
import UniformTypeIdentifiers


// MARK: - Composer

struct ComposerView: View {
    @Environment(AppModel.self) private var model
    @Binding var text: String
    var placeholder: String
    var minLines: Int
    var onSend: () -> Void
    /// Home: an example typed out by the caller, drawn over the empty field so it can fade (nil = plain placeholder).
    var animatedPlaceholder: TypedPlaceholder? = nil
    @FocusState private var focused: Bool
    @State private var dropping = false
    @State private var hoverSend = false
    @State private var slashIndex = 0

    /// Commands matching what's typed (shown above the field while typing "/…").
    private var slashMatches: [SlashCommand] { SlashCommand.matching(text) }

    /// Picks a suggested command: one that takes nothing runs at once, one with an argument waits for it.
    private func pickSlash(_ c: SlashCommand) {
        if c.argument.isEmpty { text = c.name; onSend() } else { text = c.name + " " }
        slashIndex = 0
    }

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 8) {
            if !slashMatches.isEmpty {
                SlashSuggestions(commands: slashMatches, selected: min(slashIndex, slashMatches.count - 1), pick: pickSlash)
            }
            if model.selection != nil || model.changeQuote != nil || !model.attachments.isEmpty || model.pendingCodebase != nil || !model.composerReferences.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        if let s = model.selection {
                            Chip(onRemove: { model.selection = nil }) {
                                Image(systemName: "cursorarrow.and.square.on.square.dashed").foregroundStyle(Color.appAccent)
                                Text(s.selector).font(.system(size: 11, design: .monospaced)).lineLimit(1).truncationMode(.head)
                            }
                            .frame(maxWidth: 260)
                        }
                        if let q = model.changeQuote {
                            Chip(onRemove: { model.changeQuote = nil }) {
                                Image(systemName: "plus.forwardslash.minus").foregroundStyle(Color.appAccent)
                                Text("\(q.file) · line \(q.hunk.newStart)").font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                            }
                            .frame(maxWidth: 260)
                            .help("Change in \(q.file)")
                        }
                        if let c = model.pendingCodebase {
                            Chip(onRemove: { model.pendingCodebase = nil }) {
                                Image(systemName: c.hasPrefix("/") ? "folder.fill" : "chevron.left.forwardslash.chevron.right")
                                    .foregroundStyle(Color.appAccent)
                                Text(CodebaseImporter.label(c)).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                            }
                            .frame(maxWidth: 260)
                            .help("Codebase")
                        }
                        ForEach(model.composerReferences) { r in
                            Chip(onRemove: { model.removeReference(r.id) }) {
                                Image(systemName: "link").foregroundStyle(Color.appAccent)
                                ProjectIcon(project: r, size: 14).foregroundStyle(.secondary)
                                Text(r.name).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                            }
                            .frame(maxWidth: 220)
                            .help(r.name)
                        }
                        ForEach(model.attachments) { a in
                            Chip(onRemove: { model.attachments.removeAll { $0.id == a.id } }) {
                                if a.isImage, let img = a.thumbnail {
                                    Image(nsImage: img).resizable().scaledToFill().frame(width: 20, height: 20)
                                        .clipShape(RoundedRectangle(cornerRadius: 4))
                                } else if a.loading {
                                    ProgressView().controlSize(.small).scaleEffect(0.7).frame(width: 16, height: 16)
                                } else {
                                    Image(systemName: a.isModel ? "cube" : a.mediaType == "application/pdf" ? "doc.richtext" : "doc.text").foregroundStyle(.secondary)
                                }
                                Text(a.name).lineLimit(1).frame(maxWidth: 120)
                            }
                        }
                    }
                }
            }

            if let e = model.attachError {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(e).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button { model.attachError = nil } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                        .buttonStyle(.borderless).foregroundStyle(.secondary).accessibilityLabel("Dismiss")
                }
                .font(.system(size: 12))
            }

            let animated = model.pendingCodebase == nil ? animatedPlaceholder : nil
            TextField(model.pendingCodebase != nil ? "What should it build from this codebase? (leave empty to rebuild the main screens)"
                      : animated != nil ? "" : placeholder,
                      text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .lineLimit(minLines...10)
                .focused($focused)
                .shiftReturnNewline()
                .onSubmit {
                    // Enter on a partly typed command picks the highlighted suggestion.
                    let m = slashMatches
                    if !m.isEmpty, SlashCommand.parse(text) == nil { pickSlash(m[min(slashIndex, m.count - 1)]) } else { onSend() }
                }
                .onKeyPress(.tab) {
                    let m = slashMatches
                    guard !m.isEmpty else { return .ignored }
                    let c = m[min(slashIndex, m.count - 1)]
                    text = c.name + (c.argument.isEmpty ? "" : " "); slashIndex = 0
                    return .handled
                }
                .onKeyPress(.downArrow) {
                    guard !slashMatches.isEmpty else { return .ignored }
                    slashIndex = (min(slashIndex, slashMatches.count - 1) + 1) % slashMatches.count; return .handled
                }
                .onKeyPress(.upArrow) {
                    guard !slashMatches.isEmpty else { return .ignored }
                    slashIndex = (min(slashIndex, slashMatches.count - 1) + slashMatches.count - 1) % slashMatches.count; return .handled
                }
                .onChange(of: text) { slashIndex = 0 }
                .overlay(alignment: .topLeading) {
                    if let animated, text.isEmpty { AnimatedPlaceholderText(typed: animated) }
                }

            // Shrinks gracefully: full labels → shorter labels → icons only, so it always fits the column.
            // Only the first row that fits is shown. Each row's width is measured off-screen once, so resizing the column
            // (or sliding a panel) compares two numbers instead of re-measuring five layouts on every frame.
            let fit = rowWidths.count == Self.rowSizes.count ? (rowWidths.firstIndex { $0 <= rowSpace + 0.5 } ?? Self.rowSizes.count - 1) : 0
            bottomRow(pill: Self.rowSizes[fit].0, model: Self.rowSizes[fit].1)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { rowSpace = $0 }
                .background(alignment: .topLeading) {
                    ForEach(Self.rowSizes.indices, id: \.self) { i in
                        bottomRow(pill: Self.rowSizes[i].0, model: Self.rowSizes[i].1)
                            .fixedSize()
                            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
                                if rowWidths.count != Self.rowSizes.count { rowWidths = Array(repeating: 0, count: Self.rowSizes.count) }
                                if abs(rowWidths[i] - w) > 0.5 { rowWidths[i] = w }
                            }
                            .hidden().frame(height: 0).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
        }
        .promptBox(focused: focused, dropping: dropping)
        .onDrop(of: [.image, .fileURL], isTargeted: $dropping) { model.handleImageDrop($0) }
        .onAppear { focused = true }
    }

    enum LabelSize { case full, short, icon }
    /// Widest to narrowest: full labels → shorter labels → icons only.
    private static let rowSizes: [(LabelSize, LabelSize)] = [(.full, .full), (.full, .short), (.short, .short), (.icon, .short), (.icon, .icon)]
    @State private var rowWidths: [CGFloat] = []
    @State private var rowSpace: CGFloat = 0

    @ViewBuilder
    private func bottomRow(pill: LabelSize, model size: LabelSize) -> some View {
        @Bindable var model = model
        HStack(spacing: 8) {
            AddMenuButton()
            DesignSystemPill(compact: pill != .full)
            AssetsPill(compact: pill == .icon)
            PlanFirstToggle(compact: pill == .icon)
            if model.project == nil && model.openComponentID == nil {
                DesignTypePill(compact: pill == .icon)
                VariationsPill(compact: pill == .icon)
            }
            Spacer(minLength: 4)
            if model.project != nil { ContextMeter(compact: size != .full) }
            ModelMenu(model: $model.model, effort: $model.effort) {
                let m = modelOptions.first { $0.id == model.model }?.label ?? ""
                let e = effortOptions.first { $0.id == model.effort }?.label ?? ""
                switch size {
                case .full: Text("\(m) · \(e)").font(.system(size: 12))
                case .short: Text(m).font(.system(size: 12))
                case .icon: Image(systemName: "cpu")
                }
            }

            if model.isGenerating && model.canSteer && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button { onSend() } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Color.onAccent)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Color.appAccent))
                }
                .buttonStyle(.plain)
                .help("Send now (↩)")
            }
            Button { if model.isGenerating { model.stop() } else { onSend() } } label: {
                    if model.isGenerating {
                        GeneratingOrb(hovering: hoverSend)
                    } else {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(sendEnabled ? Color.onAccent : Color.white)
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(sendEnabled ? Color.appAccent : Color.secondary.opacity(0.35)))
                    }
                }
                .buttonStyle(.plain)
                .onHover { hoverSend = $0 }
                .disabled(!sendEnabled)
                .keyboardShortcut(.return, modifiers: .command)
                .help(model.isGenerating ? "Stop" : "Send (⌘↩)")
                .accessibilityLabel(model.isGenerating ? "Stop" : "Send")
        }
    }

    private var sendEnabled: Bool {
        model.isGenerating || model.pendingCodebase != nil || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// How full the design's Claude conversation is, with Compact and Start New Conversation.
struct ContextMeter: View {
    @Environment(AppModel.self) private var model
    var compact = false

    var body: some View {
        let ctx = model.currentContext
        let use = ctx?.use
        let f = use?.fraction ?? 0
        let tint: Color = f >= 0.8 ? .orange : .secondary
        Menu {
            if let use {
                Text("\(Int((f * 100).rounded()))% of the context used (\(Transcript.k(use.used)) of \(Transcript.k(use.window)) tokens)")
            } else if ctx == nil {
                Text(model.project?.freshSession == true ? "The next request starts a new conversation" : "No conversation yet")
            } else {
                Text("Context size shows after the next request")
            }
            Divider()
            Button("Compact Conversation") { model.compactConversation() }
                .disabled(model.isGenerating || ctx == nil)
            Button("Start New Conversation") { model.startNewConversation() }
                .disabled(model.isGenerating || ctx == nil)
        } label: {
            HStack(spacing: 4) {
                ZStack {
                    Circle().stroke(Color.secondary.opacity(0.25), lineWidth: 2)
                    Circle().trim(from: 0, to: max(0.02, f)).stroke(tint, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .frame(width: 12, height: 12)
                if !compact, use != nil { Text("\(Int((f * 100).rounded()))%").font(.system(size: 11).monospacedDigit()) }
            }
            .foregroundStyle(tint)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(use.map { _ in "Context: \(Int((f * 100).rounded()))% used" } ?? "Conversation")
    }
}

/// Composer menu: which design system the next request uses (per design; on Home it sets the default).
struct DesignSystemPill: View {
    @Environment(AppModel.self) private var model
    var compact = false

    var body: some View {
        let current = model.systems.doc(model.composerSystemID)
        Menu {
            Picker("Design system", selection: Binding(get: { model.composerSystemID }, set: { model.composerSystemID = $0 })) {
                Text("None").tag("none")
                ForEach(model.systems.systems) { d in Text(d.name).tag(d.id) }
            }
            .pickerStyle(.inline)
            Divider()
            Button("Manage Design Systems…") { model.openSystems() }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: current != nil ? "swatchpalette.fill" : "swatchpalette").font(.system(size: 11))
                if !compact {
                    Text(current?.name ?? "No design system").font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                        .frame(maxWidth: 140, alignment: .leading)
                }
            }
            .foregroundStyle(current != nil ? Color.appAccent : Color.secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .padding(.horizontal, 8).frame(height: 22)
        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(current != nil ? Color.appAccent.opacity(0.13) : Color.primary.opacity(0.05)))
        .help((model.project == nil ? "Design system for new designs" : "Design system for this design") + ": " + (current?.name ?? "none"))
    }
}

/// Toolbar button showing the version being viewed; opens the version list.
struct VersionsButton: View {
    @Environment(AppModel.self) private var model
    @State private var open = false

    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 8) {
                accentSymbol("clock.arrow.circlepath")
                Text(model.viewing != nil ? "Version \(model.currentVersionNumber)" : "No versions")
            }
            .padding(.horizontal, 10).padding(.vertical, 2)
        }
        .help("Versions (⌘[ ⌘])")
        .popover(isPresented: $open, arrowEdge: .bottom) { VersionsList { open = false } }
    }
}

/// Every version of the design, newest first: click to view, hover to delete (with undo).
struct VersionsList: View {
    @Environment(AppModel.self) private var model
    var close: () -> Void
    @State private var hovered: Int?

    var body: some View {
        let versions = model.project?.versions ?? []
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Versions").font(.system(size: 13, weight: .semibold))
                Text("\(versions.count)").font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 8)

            if let d = model.lastDeletedVersion, d.projectID == model.selectedID {
                HStack(spacing: 8) {
                    Image(systemName: "trash").foregroundStyle(.secondary)
                    Text("Version \(d.version.number ?? d.index + 1) deleted").font(.system(size: 12))
                    Spacer()
                    Button("Undo") { model.undoDeleteVersion() }
                        .buttonStyle(.borderless).fontWeight(.semibold).foregroundStyle(Color.appAccent)
                }
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .padding(.horizontal, 8).padding(.bottom, 6)
            }

            Divider()
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(Array(versions.enumerated()).reversed(), id: \.offset) { i, v in
                        row(i, v, canDelete: versions.count > 1)
                    }
                }
                .padding(6)
            }
            .frame(maxHeight: 380)
        }
        .frame(width: 330)
    }

    private func row(_ i: Int, _ v: DesignVersion, canDelete: Bool) -> some View {
        let current = model.viewing == i
        let no = model.project?.number(at: i) ?? i + 1
        let modelName = v.model.flatMap { id in modelOptions.first { $0.id == id }?.label } ?? "By hand"
        return HStack(alignment: .top, spacing: 10) {
            Text("\(no)")
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(current ? Color.onAccent : Color.secondary)
                .frame(width: 24, height: 24)
                .background(Circle().fill(current ? Color.appAccent : Color.primary.opacity(0.07)))
            VStack(alignment: .leading, spacing: 2) {
                Text(v.prompt.isEmpty ? "Version \(no)" : v.prompt)
                    .font(.system(size: 12.5, weight: current ? .semibold : .regular))
                    .lineLimit(2).truncationMode(.tail)
                Text("\(Date(timeIntervalSince1970: v.at / 1000).formatted(.relative(presentation: .named))) · \(modelName)\(v.isMultiPage ? " · \(v.pages?.count ?? 0) pages" : "")")
                    .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            if canDelete && hovered == i {
                Button { model.deleteVersion(i) } label: { Image(systemName: "trash").font(.system(size: 12)) }
                    .buttonStyle(.borderless).foregroundStyle(.red.opacity(0.85))
                    .help("Delete version \(no)").accessibilityLabel("Delete version \(no)")
            } else if current {
                Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.appAccent)
                    .padding(.top, 5)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(current ? Color.appAccent.opacity(0.10) : hovered == i ? Color.primary.opacity(0.05) : .clear))
        .contentShape(Rectangle())
        .onHover { hovered = $0 ? i : (hovered == i ? nil : hovered) }
        .onTapGesture { model.show(version: i); close() }
    }
}

/// The pending image attachments as removable chips (composer and Edit tab).
struct AttachmentChips: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(model.attachments) { a in
                    Chip(onRemove: { model.attachments.removeAll { $0.id == a.id } }) {
                        if a.loading {
                            ProgressView().controlSize(.small).scaleEffect(0.7).frame(width: 16, height: 16)
                        } else if a.isModel {
                            Image(systemName: "cube").foregroundStyle(.secondary)
                        } else if let img = a.thumbnail {
                            Image(nsImage: img).resizable().scaledToFill().frame(width: 20, height: 20)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                        }
                        Text(a.name).lineLimit(1).frame(maxWidth: 120)
                    }
                }
            }
        }
    }
}

struct Chip<Content: View>: View {
    var onRemove: () -> Void
    @ViewBuilder var content: Content
    var body: some View {
        HStack(spacing: 6) {
            content
            Button(action: onRemove) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                .buttonStyle(.borderless).foregroundStyle(.secondary)
                .help("Remove").accessibilityLabel("Remove")
        }
        .font(.system(size: 12))
        .padding(.leading, 7).padding(.trailing, 6).padding(.vertical, 4)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

/// The code editor's Close and Save in one pill, like the segmented one beside it.
/// Save, the main action, is filled once there is something to save.
struct CloseSaveGroup: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let on = model.codeIsDirty && !model.isGeneratingHere
        HStack(spacing: 0) {
            Button { if model.confirmLeaveCode() { model.openFile = nil } } label: { segment("Close", "xmark", .primary) }
                .help("Show design (⌥⌘U)")
            Button { model.saveCode() } label: {
                segment("Save", "square.and.arrow.down", on ? .white : .secondary)
                    .background { if on { Capsule().fill(Color.appAccent) } }
            }
            .disabled(!on)
            .help("Save as a new version (⌘S)")
        }
        .buttonStyle(.plain)
        .background {
            if #available(macOS 26.0, *) { Color.clear.glassEffect(.regular, in: Capsule()) }
            else { Capsule().fill(Color.primary.opacity(0.08)) }
        }
        .clipShape(Capsule())
    }

    private func segment(_ title: String, _ symbol: String, _ color: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
            Text(title).font(.system(size: 13, weight: .medium))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 14)
        .frame(height: 34)
        .contentShape(Capsule())
    }
}

/// The toolbar's middle switch: devices, or how to draw the object when a real 3D one is on the canvas.
struct ViewSwitch: View {
    @Environment(AppModel.self) private var model
    @AppStorage("defaultDevice") private var defaultDevice = "fill"
    @AppStorage("hiddenDevices") private var hiddenDevices = ""

    var body: some View {
        @Bindable var model = model
        if model.shows3D {
            ThreeMenu()
        } else {
            AccentSegmented(selection: $model.device,
                            items: Device.visible(hidden: hiddenDevices, defaultID: defaultDevice).map { ($0, $0.symbol, $0.label) })
        }
    }
}


/// Reads the typing state itself, so only this text redraws while an example is typed out.
private struct AnimatedPlaceholderText: View {
    var typed: TypedPlaceholder
    var body: some View {
        Text(typed.text)
            .font(.system(size: 14))
            .foregroundStyle(Color(nsColor: .placeholderTextColor))
            .opacity(typed.opacity)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
