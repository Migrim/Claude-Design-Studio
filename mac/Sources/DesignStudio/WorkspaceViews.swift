import SwiftUI
import UniformTypeIdentifiers


// MARK: - Workspace (chat + canvas)

/// Middle column while a design is open: the chat or the design's files.
struct ChatColumn: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            Divider()
            switch model.leftPanel {
            case .chat: ChatView()
            // The Edit panel's rows have fixed widths; measured inside a GeometryReader they can't make the column wider
            // than it is on the other pages.
            case .edit: GeometryReader { g in EditPanel().frame(width: g.size.width, height: g.size.height).clipped() }
            case .comments: CommentsPanel()
            case .files: FilesView()
            }
        }
        .toolbar {
            if model.sidebarHidden { ToolbarItemGroup(placement: .navigation) { SidebarToggleButton(); GoToMenu() } }
            if #available(macOS 26.0, *) { ToolbarSpacer(.flexible) }
            ToolbarItem {
                AccentSegmented(selection: $model.leftPanel, items: [
                    (.chat, "bubble.left.and.bubble.right", "Chat"),
                    (.edit, "pencil", "Edit: click elements in the preview to change them (⌘E)"),
                    (.comments, model.openComments.isEmpty ? "plus.bubble" : "plus.bubble.fill",
                     model.openComments.isEmpty ? "Comments (⌥⌘C to add)" : "Comments: \(model.openComments.count) open"),
                    (.files, "folder", "Files"),
                ])
            }
            .ownBackground()
        }
        .toolbar(removing: .title)
    }
}

/// Right column while a design is open: the canvas (and the tweak panel).
struct CanvasColumn: View {
    @Environment(AppModel.self) private var model
    @State private var fullScreen = false

    var body: some View {
        VStack(spacing: 0) {
            Divider()   // a clear line under the toolbar
            CanvasView()
        }
        .frame(minWidth: 420)
        .background(FullScreenReader(isFullScreen: $fullScreen))
        // The name stays the window's title (Window menu, Mission Control) but isn't shown in the toolbar:
        // the design is already highlighted in the sidebar.
        .navigationTitle(model.project?.name ?? "")
        .toolbar(removing: .title)
        .toolbar { DesignToolbar(model: model, fullScreen: fullScreen) }
    }
}

/// Icon segmented control drawn as one pill: the selected segment is filled edge to edge in the app's
/// accent colour and slides between segments. Used with the toolbar's own item background turned off
/// (see `ownBackground()`), since that background's padding would keep the fill away from the edges.
struct AccentSegmented<Value: Hashable>: View {
    @Binding var selection: Value
    var items: [(value: Value, symbol: String, help: String)]
    var titled = false   // show each item's name beside its icon
    var titleSelectedOnly = false   // with `titled`: only the selected item shows its name
    var selectedWidth: CGFloat? = nil   // the selected item is always this wide, so the pill's size never changes
    @Namespace private var ns
    static var height: CGFloat { 34 }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items.indices, id: \.self) { i in
                let item = items[i]
                let on = item.value == selection
                Button {
                    withMotion(.snappy(duration: 0.22)) { selection = item.value }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: item.symbol)
                        if titled && (on || !titleSelectedOnly) { Text(item.help).font(.system(size: 13, weight: .medium)).lineLimit(1).fixedSize() }
                    }
                        .font(.system(size: 14))
                        .foregroundStyle(on ? Color.onAccent : Color.secondary)
                        .padding(.horizontal, titled ? 14 : 0)
                        .frame(minWidth: 42, minHeight: Self.height, maxHeight: Self.height)
                        .frame(width: on ? selectedWidth : nil)
                        .background {
                            if on {
                                Capsule().fill(Color.appAccent)
                                    .matchedGeometryEffect(id: "highlight", in: ns)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(item.help)
                .accessibilityLabel(item.help)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .background { pillBackground }
        .clipShape(Capsule())
    }

    @ViewBuilder private var pillBackground: some View {
        if #available(macOS 26.0, *) {
            Color.clear.glassEffect(.regular, in: Capsule())
        } else {
            Capsule().fill(Color.primary.opacity(0.08))
        }
    }
}

extension ToolbarContent {
    /// Hides the toolbar's shared item background (macOS 26+) for controls that draw their own.
    @ToolbarContentBuilder
    func ownBackground() -> some ToolbarContent {
        if #available(macOS 26.0, *) {
            self.sharedBackgroundVisibility(.hidden)
        } else {
            self
        }
    }
}

/// An SF Symbol pre-coloured with the accent: toolbar menus render their label icons as grey templates otherwise.
func accentSymbol(_ name: String) -> Image {
    let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
        .applying(.init(paletteColors: [AccentStore.shared.hex == "system" ? .controlAccentColor
                                       : (CSSColor.parse(Prefs.accentHex) ?? .controlAccentColor)]))
    guard let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) else {
        return Image(systemName: name)
    }
    img.isTemplate = false
    return Image(nsImage: img)
}

/// The window toolbar while a design is open: panels and versions · device sizes · tools.
struct DesignToolbar: ToolbarContent {
    @Bindable var model: AppModel
    /// The window is full screen: the Cursor · Comment · Edit choice joins the toolbar.
    var fullScreen = false
    @AppStorage("showDeviceSwitch") private var showDeviceSwitch = true
    @AppStorage("codeWrapLines") private var wrapCode = false
    @AppStorage("editLayersOpen") private var showLayers = false

    private var hasDesign: Bool { model.currentHTML != nil }

    /// A toolbar toggle bound to one of the model's modes.
    private func mode(_ title: String, _ symbol: String, _ help: String, isOn: Bool, set: @escaping (Bool) -> Void) -> some View {
        Toggle(isOn: Binding(get: { isOn }, set: set)) { Label(title, systemImage: symbol) }
            .help(help)
    }

    var body: some ToolbarContent {
        // Version · pages · variations on the left, device sizes centred, tools on the right of the canvas section.
        ToolbarItemGroup {
            VersionsButton()
                .disabled((model.project?.versions.isEmpty ?? true) || model.isGeneratingHere)

            if let pages = model.currentVersion?.pages, pages.count > 1, !model.showVariations {
                let cur = pages.first { $0.name == model.currentPage } ?? pages[0]
                Menu {
                    ForEach(pages, id: \.name) { pg in
                        Button { model.openPage(pg.name) } label: {
                            Text("\(pg.name == cur.name ? "✓ " : "")\(pg.name)")
                        }
                    }
                } label: {
                    Label(cur.name, systemImage: "doc.on.doc")
                        .labelStyle(.titleAndIcon)
                }
                .help("Pages")
            }

            if (model.project?.variations?.count ?? 0) > 1 || !model.variationJobs.isEmpty {
                mode("Variations", "square.grid.2x2", "Variations", isOn: model.showVariations) { model.showVariations = $0 }
            }
        }

        if model.showCode { codeItems } else { canvasItems }
    }

    /// While a file is open in the code editor, its controls replace the canvas ones.
    @ToolbarContentBuilder private var codeItems: some ToolbarContent {
        if #available(macOS 26.0, *) { ToolbarSpacer(.flexible) }
        ToolbarItem {
            AccentSegmented(selection: $model.codeShowsDiff,
                            items: [(false, "chevron.left.forwardslash.chevron.right", "Code"), (true, "plus.forwardslash.minus", "Diff")], titled: true)
        }
        .ownBackground()
        if #available(macOS 26.0, *) { ToolbarSpacer(.flexible) }
        ToolbarItemGroup {
            mode("Wrap", "arrow.turn.down.left", "Line wrapping", isOn: wrapCode) { wrapCode = $0 }
                .labelStyle(.titleAndIcon)
                .disabled(model.codeShowsDiff)
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(model.codeDraft, forType: .string)
            } label: { Label("Copy", systemImage: "doc.on.doc").labelStyle(.titleAndIcon) }
                .help("Copy file")
        }
        if #available(macOS 26.0, *) { ToolbarSpacer(.fixed) }
        ToolbarItem { CloseSaveGroup() }
            .ownBackground()
    }

    /// Device sizes (or the print zoom).
    @ToolbarContentBuilder private var deviceItems: some ToolbarContent {
        if model.isPrint {
            ToolbarItem { PrintZoomBar().disabled(!hasDesign) }
        } else if model.shows3D || (showDeviceSwitch && !model.isDeck && !model.isMotion) {
            ToolbarItem { ViewSwitch() }
            .ownBackground()
        }
    }

    private var centred: Bool { fullScreen && hasDesign && !model.showCode }

    /// Presentations: slide controls in a group of their own.
    @ToolbarContentBuilder private var deckItems: some ToolbarContent {
        if model.isDeck {
            ToolbarItemGroup {
                Button { model.goToSlide(model.deckSlide - 1) } label: { Label("Previous Slide", systemImage: "chevron.left") }
                    .help("Previous slide (←)")
                    .disabled(!hasDesign || model.deckSlide <= 0)
                Button { model.goToSlide(model.deckSlide + 1) } label: { Label("Next Slide", systemImage: "chevron.right") }
                    .help("Next slide (→)")
                    .disabled(!hasDesign || model.deckSlide >= model.deckSlides.count - 1)
                mode("Notes", "note.text", "Speaker notes", isOn: model.showSlideNotes) { model.showSlideNotes = $0 }
                    .disabled(!hasDesign)
            }
            if #available(macOS 26.0, *) { ToolbarSpacer(.fixed) }
        }
    }

    @ToolbarContentBuilder private var canvasItems: some ToolbarContent {
        if centred {
            // Full screen: the device sizes, document zoom and slide controls and Cursor · Comment · Edit all sit on the left.
            // A fixed spacer keeps them out of the Version pill's shared background.
            if #available(macOS 26.0, *) { ToolbarSpacer(.fixed) }
            deviceItems
            if #available(macOS 26.0, *), model.isDeck { ToolbarSpacer(.fixed) }
            deckItems
            if #available(macOS 26.0, *) { ToolbarSpacer(.fixed) }
            ToolbarItem { CanvasToolSelector().disabled(model.isGeneratingHere) }
                .ownBackground()
        } else {
            if #available(macOS 26.0, *) { ToolbarSpacer(.flexible) }
            deviceItems
        }
        if #available(macOS 26.0, *) { ToolbarSpacer(.flexible) }

        // A fixed spacer splits the toolbar's shared background, so the tools get a pill of their own.
        if #available(macOS 26.0, *) { ToolbarSpacer(.fixed) }

        if !centred { deckItems }

        // Edit mode: layers, undo and redo.
        if model.isEditMode && hasDesign {
            ToolbarItemGroup {
                mode("Layers", "square.3.layers.3d", "The page's elements as a list", isOn: showLayers) {
                    showLayers = $0
                    if $0, model.leftPanel != .edit { model.leftPanel = .edit }   // armed Edit keeps the old panel until now
                }
                    .labelStyle(.titleAndIcon)
                Button { model.undoEdit() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                    .disabled(!model.canUndoEdit || model.isGeneratingHere).help("Undo (⌘Z)")
                Button { model.redoEdit() } label: { Label("Redo", systemImage: "arrow.uturn.forward") }
                    .disabled(!model.canRedoEdit || model.isGeneratingHere).help("Redo (⇧⌘Z)")
            }
            if #available(macOS 26.0, *) { ToolbarSpacer(.fixed) }
        }

        // Everything that works on the preview behind one wrench; it turns accent while a tool is on.
        ToolbarItem { ToolsMenu().disabled(!hasDesign) }

        // Output (present, export) in a pill of its own, apart from the design tools.
        if #available(macOS 26.0, *) { ToolbarSpacer(.fixed) }
        ToolbarItem {
          HStack(spacing: 12) {
            PresentButton().disabled(!hasDesign).opacity(hasDesign ? 1 : 0.35)
            ExportButton()
                .disabled(!hasDesign || model.exporting != nil)
                .opacity(hasDesign ? 1 : 0.35)
          }
          .padding(.horizontal, 8)
          .buttonStyle(.borderless)
          .menuStyle(.borderlessButton).menuIndicator(.hidden)
          .tint(.primary).foregroundStyle(.primary)
        }
    }
}

/// A hairline progress bar. It glides between updates; while the length is unknown, a short piece slides across.
struct ExportBar: View {
    var fraction: Double?
    @Environment(\.backgroundProminence) private var prominence
    private var tint: Color { prominence == .increased ? .white : .appAccent }
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.12))
                if let fraction {
                    Capsule().fill(tint)
                        .frame(width: g.size.width * fraction)
                        .motion(.smooth(duration: 0.6), value: fraction)
                } else {
                    TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
                        let p = ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.4) / 1.4
                        let w = g.size.width * 0.35
                        Capsule().fill(tint).frame(width: w)
                            .offset(x: -w + (g.size.width + w) * (0.5 - cos(p * .pi) / 2))
                    }
                }
            }
            .clipShape(Capsule())
        }
        .frame(height: 2)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The sidebar's spinner for a running export; on hover it turns into a stop button.
struct ExportSpinner: View {
    var text: String
    var stop: () -> Void
    @State private var hover = false
    @Environment(\.backgroundProminence) private var prominence   // increased on a selected, accent-filled row
    var body: some View {
        Button(action: stop) {
            ZStack {
                if hover {
                    Image(systemName: "stop.circle.fill").font(.system(size: 14))
                        .foregroundStyle(prominence == .increased ? Color.white : Color.appAccent)
                } else {
                    ProgressView().controlSize(.small).scaleEffect(0.8)
                }
            }
            .frame(width: 16, height: 16).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(hover ? "Stop exporting" : text)
        .accessibilityLabel(hover ? "Stop exporting" : text)
    }
}

/// "Copy prompt" under a command's output; says "Copied" for a moment.
struct CopyPromptButton: View {
    var text: String
    @State private var copied = false
    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copied = true
            Task { try? await Task.sleep(for: .seconds(1.6)); copied = false }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                Text(copied ? "Copied" : "Copy prompt")
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Color.primary.opacity(0.07), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("Copy the Claude Code prompt again")
    }
}

struct HeaderButton: View {
    var symbol: String
    var label: String? = nil
    var on: Bool = false
    var help: String
    var action: () -> Void
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 13))
                if let label { Text(label).font(.system(size: 12, weight: .medium)) }
            }
            .padding(.horizontal, label == nil ? 7 : 9)
            .frame(height: 26)
            .foregroundStyle(on ? Color.appAccent : (enabled ? Color.primary.opacity(0.8) : Color.secondary.opacity(0.5)))
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(on ? Color.appAccent.opacity(0.14) : Color.primary.opacity(hover && enabled ? 0.07 : 0))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
    }
}



/// Everything that works on the preview, in a popover laid out like the 3D one.
struct ToolsMenu: View {
    @Environment(AppModel.self) private var model
    @State private var open = false
    @AppStorage("defaultDevice") private var defaultDevice = "fill"
    @AppStorage("hiddenDevices") private var hiddenDevices = ""

    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 6) {
                Image(systemName: model.commenting || model.measuring ? "wrench.fill" : "wrench").font(.system(size: 12.5))
                Text("Tools").font(.system(size: 12.5))
            }
        }
        .help("Tools").accessibilityLabel("Tools")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            content.font(.system(size: 13)).padding(8).frame(width: 264)
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 2) {
            header("Review")
            toggle("plus.bubble", "Comment", Binding(get: { model.commenting }, set: { model.commenting = $0 }))
                .disabled(model.isGeneratingHere || model.showVariations)
            toggle("ruler", "Measure", Binding(get: { model.measuring }, set: { model.measuring = $0 }))
                .disabled(model.isGeneratingHere)
            if model.measuring {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                    ForEach(MeasureMode.allCases, id: \.self) { m in
                        tile(m.symbol, m.label, on: model.measureMode == m) { model.measureMode = m }.help(m.hint)
                    }
                }
                .padding(.horizontal, 4).padding(.vertical, 2)
                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
            }
            Divider().padding(.vertical, 4)
            header("Display")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(Device.visible(hidden: hiddenDevices, defaultID: defaultDevice).filter { $0 == model.device || $0 != .responsive || model.supportsDeviceWindows && !model.shows3D }) { d in
                    tile(d.symbol, d.label, on: model.device == d) { withMotion(.spring(duration: 0.35)) { model.device = d } }
                }
            }
            .padding(.horizontal, 4).padding(.bottom, 2)
            if model.canRotate {
                toggle(model.landscape ? "rectangle.landscape.rotate" : "rectangle.portrait.rotate", "Landscape",
                       Binding(get: { model.landscape }, set: { v in withMotion(.spring(duration: 0.35)) { model.landscape = v } }))
            }
            Divider().padding(.vertical, 4)
            header("Appearance")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                tile("circle.lefthalf.filled", "Auto", on: model.previewScheme == "auto") { model.previewScheme = "auto" }
                tile("sun.max", "Light", on: model.previewScheme == "light") { model.previewScheme = "light" }
                tile("moon", "Dark", on: model.previewScheme == "dark") { model.previewScheme = "dark" }
            }
            .padding(.horizontal, 4).padding(.bottom, 2)
            Divider().padding(.vertical, 4)
            Button { open = false; model.polish() } label: { row("sparkles", "Polish", "⌥⌘P") }
                .buttonStyle(.plain).disabled(model.isGenerating || model.showVariations)
            Button { model.reloadToken += 1 } label: { row("arrow.clockwise", "Reload", "⌘R") }
                .buttonStyle(.plain)
        }
        .motion(.easeOut(duration: 0.22), value: model.measuring)
    }

    private func header(_ s: String) -> some View {
        Text(s).font(.system(size: 11, weight: .medium)).foregroundStyle(.tertiary).padding(.horizontal, 8).padding(.bottom, 2)
    }

    private func row(_ symbol: String, _ title: String, _ hint: String = "") -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).frame(width: 18).foregroundStyle(.secondary)
            Text(title)
            Spacer()
            Text(hint).font(.system(size: 11.5)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 8).padding(.vertical, 4).contentShape(Rectangle())
    }

    private func toggle(_ symbol: String, _ title: String, _ on: Binding<Bool>) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).frame(width: 18).foregroundStyle(.secondary)
            Text(title)
            Spacer()
            Toggle(title, isOn: on).toggleStyle(.switch).controlSize(.mini).labelsHidden()
        }
        .padding(.horizontal, 8).padding(.vertical, 4).contentShape(Rectangle())
    }

    private func tile(_ symbol: String, _ title: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 17)).frame(height: 20)
                    .foregroundStyle(on ? Color.primary : Color.primary.opacity(0.75))
                Text(title).font(.system(size: 10.5, weight: on ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.8)
                    .foregroundStyle(on ? Color.primary : Color.secondary)
            }
            .frame(maxWidth: .infinity).frame(height: 52)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(on ? 0.09 : 0.05)))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(on ? Color.appAccent : .clear, lineWidth: 1.5))
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(title).accessibilityLabel(title)
    }
}


/// Stands in for the sidebar's Library and Start buttons while the sidebar is hidden.
struct GoToMenu: View {
    @Environment(AppModel.self) private var model
    @State private var open = false

    var body: some View {
        Button { open.toggle() } label: { Label("Go to", systemImage: "square.grid.2x2") }
            .help("Start or Library")
            .popover(isPresented: $open, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    row("Start", "square.and.pencil") { model.homeDraft = ""; model.goHome() }
                    row("Library", "square.grid.2x2") { model.openGallery() }
                }
                .padding(6).frame(width: 150)
            }
    }

    private func row(_ title: String, _ icon: String, _ go: @escaping () -> Void) -> some View {
        Button { open = false; go() } label: {
            Label(title, systemImage: icon).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain).padding(.horizontal, 8).padding(.vertical, 5)
    }
}


/// Our own sidebar toggle (the system one can't share a group with other buttons).
struct SidebarToggleButton: View {
    var body: some View {
        Button { NSApp.sendAction(#selector(NSSplitViewController.toggleSidebar(_:)), to: nil, from: nil) } label: {
            Label("Sidebar", systemImage: "sidebar.left")
        }
        .help("Show or hide the sidebar (⌥⌘S)")
    }
}
