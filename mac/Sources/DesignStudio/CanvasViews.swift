import SwiftUI
import UniformTypeIdentifiers


// MARK: - Canvas

/// A short note on what the active mode does; it fades after a moment.
struct ModeHint: View {
    let text: String
    let symbol: String
    var tint = Color.secondary
    @State private var gone = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(text).lineLimit(1)
        }
        .font(.system(size: 12, weight: .medium))
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(.regularMaterial, in: Capsule())
        .padding(.horizontal, 20).padding(.top, 26)
        .opacity(gone ? 0 : 1)
        .allowsHitTesting(false)
        .task {
            try? await Task.sleep(for: .seconds(3))
            withMotion(.easeOut(duration: 0.6)) { gone = true }
        }
    }
}

/// Decks, documents and motion have a canvas of their own; the Display choice in Tools still frames them at a device's shape.
struct DeviceOverride: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        let d = model.device
        if d == .desktop || d == .tablet || d == .mobile {
            let land = model.landscape && d != .desktop
            let size: CGSize = d == .desktop ? CGSize(width: 1440, height: 900)
                : d == .tablet ? (land ? CGSize(width: 1180, height: 820) : CGSize(width: 820, height: 1180))
                : (land ? CGSize(width: 844, height: 390) : CGSize(width: 390, height: 844))
            GeometryReader { geo in
                let k = min((geo.size.width - 48) / size.width, (geo.size.height - 48) / size.height)
                let r = RoundedRectangle(cornerRadius: d == .mobile ? 36 : 10, style: .continuous)
                content
                    .frame(width: max(size.width * k, 120), height: max(size.height * k, 120))
                    .clipShape(r)
                    .overlay(r.strokeBorder(Color.black.opacity(0.08), lineWidth: 1))
                    .shadow(color: .black.opacity(0.08), radius: 16, y: 6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(DotGrid())
        } else { content }
    }
}

extension View { func deviceOverride() -> some View { modifier(DeviceOverride()) } }

struct CanvasView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        ZStack(alignment: .top) {
            if let file = model.openFile {
                FileViewer(file: file)
            } else if model.showVariations && (!model.variationJobs.isEmpty || (model.project?.variations?.count ?? 0) > 1) {
                VariationsGrid()
            } else if model.currentHTML == nil {
                // Empty design: say what to do instead of a blank white page.
                VStack(spacing: 10) {
                    Image(systemName: "sparkles").font(.system(size: 28)).foregroundStyle(.tertiary)
                    Text(model.isGeneratingHere ? "Designing…" : model.directionPlan?.projectID == model.selectedID ? "Choose directions" : "No design yet")
                        .font(.system(size: 15, weight: .semibold))
                        .shimmer(model.isGeneratingHere)
                    Text(model.isGeneratingHere ? "Your design appears here as soon as Claude starts building it."
                         : model.directionPlan?.projectID == model.selectedID ? "Review the directions in the chat, then build them side by side."
                         : "Describe what you want in the chat and it will appear here.")
                        .font(.system(size: 12.5)).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(40)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(DotGrid())
            } else if model.presentedElsewhere, let id = model.selectedID {
                PresentingHold(id: id)
            } else if model.holdsPreview {
                OptimizeHold()
            } else if model.isDeck {
                deckCanvas.deviceOverride()
            } else if model.isMotion {
                // Motion: the player fills the canvas (stage scaled to fit, controls along the bottom).
                VStack(spacing: 0) {
                    designPreview(zoom: 1)
                        .background(Color(red: 0.055, green: 0.055, blue: 0.063))
                    MotionBar()
                }
                .deviceOverride()
            } else if model.isPrint {
                // Documents and flyers: the pages at a zoom that fits them (or the user's own), scrolling vertically.
                GeometryReader { geo in
                    // The page always lays out at the same width (page + its margin). Zoomed in past the canvas width, the
                    // canvas scrolls sideways from the left edge; otherwise the pages sit centred.
                    let fullW = ((model.printPageSize?.width ?? 794) + 64) * model.printZoomValue
                    ScrollView(.horizontal, showsIndicators: false) {
                        let z = model.printZoomValue
                        // Zoomed out, the page is laid out at its full size in a view 1/zoom times as big, and only the
                        // picture is scaled down into the visible frame, so the layout can't change with the zoom.
                        let layoutW = (model.printPageSize?.width ?? 794) + 64
                        designPreview(zoom: z)
                            .frame(width: z < 1 ? layoutW : fullW, height: z < 1 ? geo.size.height / z : geo.size.height)
                            .frame(width: fullW, height: geo.size.height, alignment: .topLeading)
                            .clipped()
                            .frame(minWidth: geo.size.width)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .onAppear { model.printCanvasSize = CGSize(width: geo.size.width - 32, height: geo.size.height - 32) }
                    .onChange(of: geo.size) { _, s in model.printCanvasSize = CGSize(width: s.width - 32, height: s.height - 32) }
                    .overlay(alignment: .bottom) { if model.printPageCount > 1 { PagePager().padding(.bottom, 16) } }
                }
                .background(DotGrid())
                .deviceOverride()
            } else {
                GeometryReader { geo in
                    let device: Device = model.device
                    let responsive = device == .responsive
                    // Responsive: the user's size, limited to the canvas (room left for the handles).
                    let maxSize = CGSize(width: geo.size.width - 56, height: geo.size.height - 64)
                    // Fixed devices render their real viewport width and scale down (page zoom) to fit.
                    // Tablet and mobile can be turned sideways (mobile 844×390, tablet 1180×820).
                    let land = model.landscape && (device == .tablet || device == .mobile)
                    let vw: CGFloat? = land ? (device == .mobile ? 844 : 1180) : device.width
                    let vh: CGFloat? = device == .mobile ? (land ? 390 : 844) : (land ? 820 : nil)
                    let zoom: CGFloat = vw.map { w in
                        min(1, (geo.size.width - 48) / w, vh.map { (geo.size.height - 48) / $0 } ?? 1)
                    } ?? 1
                    let w = responsive ? min(model.responsiveSize.width, maxSize.width)
                        : vw.map { $0 * zoom } ?? (geo.size.width - 32)
                    let h = responsive ? min(model.responsiveSize.height, maxSize.height)
                        : vh.map { $0 * zoom } ?? geo.size.height - (vw == nil ? 32 : 48)
                    designPreview(zoom: zoom)
                    .frame(width: max(w, 200), height: max(h, 200))
                    .clipShape(RoundedRectangle(cornerRadius: device == .mobile ? 36 : 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: device == .mobile ? 36 : 10, style: .continuous)
                            .strokeBorder(Color.black.opacity(0.08), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.08), radius: 16, y: 6)
                    .overlay {
                        if responsive {
                            ResizeHandles(size: CGSize(width: max(w, 200), height: max(h, 200)), maxSize: maxSize)
                        }
                    }
                    // Responsive previews hang from the top so the bottom handle follows the pointer 1:1.
                    .padding(.top, responsive ? 20 : 0)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: responsive ? .top : .center)
                    .motion(.spring(duration: 0.35), value: device)
                    .motion(.spring(duration: 0.35), value: model.landscape)
                }
                .background(DotGrid())
            }

            // Questions from Claude take over the canvas until they are answered.
            if let q = model.prompts.first(where: \.isQuestions) {
                QuestionsPanel(request: q).id(q.id).transition(.opacity)
            }

            // The empty state already says "Designing…", so the pill only shows over an existing design.
            if model.isGeneratingHere && !model.showCode && model.currentHTML != nil && !model.prompts.contains(where: \.isQuestions) {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(model.livePreview == nil ? "Designing…" : "Live preview, still writing…")
                        .font(.system(size: 12, weight: .medium))
                }
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.separator))
                .padding(.top, 26)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
            if !model.isGenerating && !model.showCode && !model.showVariations && model.openFile == nil
                && (!model.previewIssues.isEmpty || model.hasDirectEdits) {
                VStack(spacing: 10) {
                    Spacer()
                    if model.hasDirectEdits { DirectEditsPill() }
                    if !model.previewIssues.isEmpty { PreviewIssuesPill() }
                    if !model.staleComponents.isEmpty && !model.isGenerating { StaleComponentsPill() }
                }
                .padding(.bottom, 22)
            }
            if model.isGeneratingHere && (model.editingText || model.isEditMode) {
                ModeHint(text: "Editing unlocks when Claude finishes. Comments work now.", symbol: "lock")
            } else if model.editingText {
                ModeHint(text: "Click any text to edit it", symbol: "character.cursor.ibeam")
            }
            if model.inspecting && model.pickingExport {
                ExportPickBanner()
            } else if model.inspecting {
                ModeHint(text: "Click any element to edit it", symbol: "cursorarrow")
            }
        }
        .motion(.easeOut(duration: 0.2), value: model.isGeneratingHere)
    }
}

extension CanvasView {
    /// The live preview of the design, wired to every mode (inspect, edit, comment, measure, deck).
    func designPreview(zoom: CGFloat) -> some View {
        WebPreview(html: model.currentHTML ?? "", inspecting: model.inspecting, measuring: model.measuring, measureMode: model.measureMode.rawValue,
                   onNavigate: { model.openPage($0) }, reloadToken: model.reloadToken,
                   appearance: model.previewAppearance,
                   onIssues: { list in if !model.isGeneratingHere { model.previewIssues = list } },
                   editingText: model.editingText && !model.isGeneratingHere,
                   tweaks: model.isGeneratingHere ? [:] : model.tweakValues,
                   fonts: model.isGeneratingHere ? [] : Array(model.tweakFonts.values),
                   domSynced: model.domSyncedHTML,
                   onTextEdit: { model.applyTextEdit(old: $0, new: $1) },
                   editMode: model.isEditMode && !model.isGeneratingHere && !model.showVariations,
                   editState: model.editState, editScope: model.isEditMode ? model.editScope : nil,
                   onEdit: { if model.isEditMode { model.handleEditMessage($0) } },
                   selectedSelector: model.isEditMode ? model.editSelection?.selector : nil,
                   elementCSS: model.isGeneratingHere ? nil : model.liveElementCSS,
                   commands: model.previewCommands,
                   zoom: zoom, scaleOnly: model.isPrint,
                   scrollKey: "\(model.selectedID ?? "")|\(model.currentPage ?? "")",
                   scheme: model.previewScheme,
                   commenting: model.commenting,   // notes don't touch the design's files, so they work while Claude is writing
                   pins: model.commentPins,
                   onComment: { ev in
                       switch ev {
                       case .add(let sel, let text, let send): model.addComment(sel, text: text, send: send)
                       case .focus(let id): if model.focusedComment == id { model.focusedComment = nil } else { model.focusComment(id) }
                       case .pick(let sel, let pt): model.commentDraft = CommentDraft(selection: sel, point: pt)
                       case .cancel: model.commentDraft = nil
                       }
                   },
                   deckSlide: model.isDeck ? model.deckSlide : nil,
                   onDeck: { ev in
                       switch ev {
                       case .index(let i): if model.deckSlide != i { model.deckSlide = i }
                       case .slides(let list): if model.deckSlides != list { model.deckSlides = list }
                       }
                   },
                   onMotion: model.isMotion ? { model.handleMotion($0) } : nil,
                   onPageSize: model.isPrint ? { size, count in
                       if model.printPageSize != size { model.printPageSize = size }
                       if model.printPageCount != count { model.printPageCount = count }
                   } : nil,
                   onlyPage: model.isPrint && model.printPageCount > 1 ? min(model.printPage, model.printPageCount - 1) : nil,
                   threeView: model.threeView,
                   on3D: { if model.has3D != $0 { model.has3D = $0 }; if !$0 { model.three = ThreeScene() } },
                   on3DEvent: { model.handle3D($0) },
                   threeSpin: model.threeSpin,
                   threeAnimate: model.threeAnimate,
                   threeStage: model.threeStage,
                   threeScript: model.shows3D ? model.threeScript : "",
                   perfLite: model.perfLite,
                   onPerf: { model.handlePerf($0) },
                   onPageArrow: { model.stepPrintPage($0) },
                   clearBackdrop: model.isPrint) { sel in
            if model.pickingExport && model.inspecting {
                model.inspecting = false
                model.exportElement(sel)
            } else if model.isEditMode {
                model.editSelection = sel
            } else {
                model.selection = sel
                model.inspecting = false
            }
        }
        .overlay(alignment: .bottom) {
            if model.shows3D && model.three.animated && (model.project?.ownKind == .shader3D || model.isEditMode) { ThreeTimeline().padding(.bottom, 16) }
        }
        .overlay(alignment: .top) { PerfBanner() }
        .task(id: model.selectedID) { await model.runPeers() }
        .overlay(alignment: .topLeading) {
            // Native comment box anchored at the click point (CSS px × page zoom = points).
            if let d = model.commentDraft {
                Color.clear.frame(width: 1, height: 1)
                    .popover(isPresented: Binding(get: { model.commentDraft != nil },
                                                  set: { if !$0, model.commentDraft != nil { model.closeCommentDraft() } }),
                             arrowEdge: .bottom) {
                        CommentComposer(draft: d).environment(model)
                    }
                    .padding(.leading, max(0, d.point.x * zoom))
                    .padding(.top, max(0, d.point.y * zoom))
                    .id("\(d.point.x),\(d.point.y)")
            }
        }
    }

    /// Decks: the slide on screen at 16:9, speaker notes and the filmstrip.
    var deckCanvas: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                let w = max(200, min(geo.size.width - 48, (geo.size.height - 40) * 16 / 9))
                designPreview(zoom: 1)
                    .frame(width: w, height: w * 9 / 16)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.black.opacity(0.08), lineWidth: 1))
                    .shadow(color: .black.opacity(0.10), radius: 16, y: 6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(DotGrid())
            if model.showSlideNotes && !model.isGeneratingHere { DeckNotesBar() }
            DeckThumbnailStrip()
        }
    }
}

/// Renders slide thumbnails in the background whenever the deck changes (debounced, skipped while generating).
struct DeckThumbnailStrip: View {
    @Environment(AppModel.self) private var model
    @State private var thumbs: [NSImage] = []
    @State private var rendering = false

    var body: some View {
        let source = model.isGeneratingHere ? nil : model.currentRenderedHTML
        DeckStrip(thumbs: thumbs, rendering: rendering)
            .task(id: source) {
                guard let source else { return }
                try? await Task.sleep(for: .milliseconds(thumbs.isEmpty ? 150 : 700))
                guard !Task.isCancelled else { return }
                rendering = true
                let imgs = await DeckRenderer.thumbnails(source, width: 240)
                if !Task.isCancelled { thumbs = imgs }
                rendering = false
            }
    }
}

/// Drag handles on the right edge, bottom edge and bottom-right corner of a Responsive preview,
/// with a "W × H px" readout while dragging.
struct ResizeHandles: View {
    @Environment(AppModel.self) private var model
    var size: CGSize        // the preview's displayed size
    var maxSize: CGSize     // the most the canvas can show
    @State private var start: CGSize?
    @State private var hover = false

    private enum Edge { case right, bottom, corner }
    private static let minSize = CGSize(width: 240, height: 240)

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false)
            // Right edge: the preview is centred horizontally, so it grows on both sides (2× the drag).
            grip(width: 6, height: 44)
                .frame(width: 18, height: max(size.height - 24, 40))
                .contentShape(Rectangle())
                .position(x: size.width + 11, y: size.height / 2)
                .pointerStyle(.frameResize(position: .trailing))
                .gesture(drag(.right))
            grip(width: 44, height: 6)
                .frame(width: max(size.width - 24, 40), height: 18)
                .contentShape(Rectangle())
                .position(x: size.width / 2, y: size.height + 11)
                .pointerStyle(.frameResize(position: .bottom))
                .gesture(drag(.bottom))
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(start != nil ? Color.onAccent : Color.secondary)
                .frame(width: 20, height: 20)
                .background(Circle().fill(start != nil ? Color.appAccent : Color(nsColor: .controlBackgroundColor)))
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.12)))
                .contentShape(Circle())
                .position(x: size.width + 11, y: size.height + 11)
                .pointerStyle(.frameResize(position: .bottomTrailing))
                .gesture(drag(.corner))
        }
        .frame(width: size.width, height: size.height)
        .overlay(alignment: .top) {
            if start != nil {
                Text("\(Int(size.width)) × \(Int(size.height)) px")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Capsule().fill(Color.black.opacity(0.75)))
                    .padding(.top, 10)
                    .allowsHitTesting(false)
            }
        }
    }

    private func grip(width: CGFloat, height: CGFloat) -> some View {
        Capsule()
            .fill(start != nil ? Color.appAccent : Color.secondary.opacity(0.45))
            .frame(width: width, height: height)
    }

    private func drag(_ edge: Edge) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { v in
                let s = start ?? size
                if start == nil { start = size }
                var w = s.width, h = s.height
                if edge != .bottom { w = s.width + 2 * v.translation.width }
                if edge != .right { h = s.height + v.translation.height }
                model.responsiveSize = CGSize(
                    width: min(max(w, Self.minSize.width), maxSize.width).rounded(),
                    height: min(max(h, Self.minSize.height), maxSize.height).rounded())
            }
            .onEnded { _ in start = nil }
    }
}

struct DotGrid: View {
    var body: some View {
        Canvas { ctx, size in
            let step: CGFloat = 18
            var dots = Path()   // one path, one fill: thousands of separate fills made resizing the canvas lag
            var y: CGFloat = step / 2
            while y < size.height {
                var x: CGFloat = step / 2
                while x < size.width {
                    dots.addEllipse(in: CGRect(x: x, y: y, width: 1.4, height: 1.4))
                    x += step
                }
                y += step
            }
            ctx.fill(dots, with: .color(.primary.opacity(0.12)))
        }
        .background(Color(nsColor: .underPageBackgroundColor))
    }
}


/// Placed components whose library version has changed.
struct StaleComponentsPill: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let n = model.staleComponents.count
        HStack(spacing: 10) {
            Image(systemName: "rectangle.on.rectangle.angled").foregroundStyle(.secondary)
            Text("\(n) component\(n == 1 ? "" : "s") changed in your library").font(.system(size: 12, weight: .medium))
            Button("Update") { model.updateComponents() }.controlSize(.small).buttonStyle(.borderedProminent)
        }
        .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 6)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.separator))
    }
}

enum MeasureMode: String, CaseIterable, Hashable {
    case spacing, between, ruler
    var label: String { switch self { case .spacing: "Spacing"; case .between: "Elements"; case .ruler: "Ruler" } }
    var symbol: String { switch self { case .spacing: "plus.viewfinder"; case .between: "arrow.left.and.right.square"; case .ruler: "ruler" } }
    var hint: String {
        switch self {
        case .spacing: "Distance to the nearest edge on every side · hold ⌥ to measure to the page sides"
        case .between: "Click an element, then another · ↑ ↓ parent · ⌥ the page sides"
        case .ruler: "Drag anywhere to measure a rectangle"
        }
    }
}
