import SwiftUI
import AppKit
import UniformTypeIdentifiers

enum Device: String, CaseIterable, Identifiable {
    case fill, desktop, tablet, mobile, responsive
    var id: String { rawValue }
    /// Real viewport width, scaled down to fit when the canvas is smaller (nil = fill the canvas;
    /// responsive uses `AppModel.responsiveSize`).
    var width: CGFloat? { switch self { case .fill, .responsive: nil; case .desktop: 1440; case .tablet: 820; case .mobile: 390 } }
    /// Devices offered in the toolbar switch (Settings → Designs → Preview devices); the default is always included.
    static func visible(hidden: String, defaultID: String) -> [Device] {
        let off = Set(hidden.split(separator: ",").map(String.init))
        return allCases.filter { !off.contains($0.rawValue) || $0.rawValue == defaultID }
    }

    var symbol: String {
        switch self {
        case .fill: "macwindow"; case .desktop: "desktopcomputer"; case .tablet: "ipad"; case .mobile: "iphone"
        case .responsive: "arrow.up.left.and.arrow.down.right"
        }
    }
    var label: String { rawValue.capitalized }
}

let modelOptions: [(id: String, label: String)] = [
    ("claude-fable-5-2", "Fable 5.2"), ("claude-opus-5-5", "Opus 5.5"), ("claude-sonnet-5-5", "Sonnet 5.5"), ("claude-haiku-5-5", "Haiku 5.5"),
]
let effortOptions: [(id: String, label: String)] = [
    ("low", "Fast"), ("medium", "Balanced"), ("high", "Thorough"), ("xhigh", "Extra thorough"), ("max", "Max"),
]

@MainActor
@Observable
final class AppModel {
    var projects: [Project] = Store.loadAll()
    /// Sidebar projects (groups of designs).
    var folders: [DesignFolder] = FolderStore.load() { didSet { FolderStore.save(folders) } }
    var selectedID: String?
    var viewing: Int?                 // 0-based version index

    // composer
    var draft = ""
    /// The Terminal log (every command Claude ran for the design) is open.
    var showTerminal = false
    /// Conversations whose "context is getting full" notice the user closed.
    var dismissedContextWarnings: Set<String> = []
    var homeDraft = ""
    var attachments: [Attachment] = []
    /// Why the last file couldn't be attached (shown in the prompt box, on Home too).
    var attachError: String?
    var selection: ElementSelection?

    // generation: one run per design, so several designs can be worked on at once
    var runs: [String: LiveRun] = [:]
    /// The run of the design on screen (nil = it isn't working).
    var live: LiveRun? { selectedID.flatMap { runs[$0] } }
    /// The design a request from one-auth.net is working on. The window says so until the user looks elsewhere.
    var remotePID: String?
    var remoteHidden = false
    private static let idleRun = LiveRun(pid: "")
    private var cur: LiveRun { live ?? Self.idleRun }
    /// True while the design on screen has a request running.
    var isGenerating: Bool { live != nil }
    var isGeneratingHere: Bool { live != nil }
    func isRunning(_ id: String) -> Bool { runs[id] != nil }
    /// True when a design's run is waiting for the user (a question, a plan, a network request).
    func needsInput(_ id: String) -> Bool { !(runs[id]?.prompts.isEmpty ?? true) }
    enum Phase { case starting, thinking, writing }
    // The design on screen's run, for the views.
    var streamText: String { cur.streamText }
    var thinkingText: String { cur.thinkingText }
    var phase: Phase { cur.phase }
    var startedAt: Date { cur.startedAt }
    var writingStartedAt: Date? { cur.writingStartedAt }
    var livePreview: String? { cur.livePreview }
    var error: String?
    /// An error Claude can put right: shown with a Fix button while that error is up on that design.
    var errorFix: (design: String, error: String, prompt: String)?
    /// What Fix would ask for the error on screen (nil = no button).
    var fixPrompt: String? { errorFix.flatMap { $0.design == selectedID && $0.error == error ? $0.prompt : nil } }
    func fixError() {
        guard let prompt = fixPrompt, !isGenerating else { return }
        error = nil; errorFix = nil
        generate(prompt, images: [])
    }
    /// Claude starts the next request in plan mode: it plans, you approve, then it builds (like Shift+Tab in Claude Code).
    var planFirst: Bool = UserDefaults.standard.bool(forKey: "planFirst") {
        didSet { UserDefaults.standard.set(planFirst, forKey: "planFirst") }
    }

    // usage
    var usage: [UsageRecord] = UsageStore.loadRecords()
    var limits: PlanLimits? = UsageStore.loadLimits()
    var refreshingLimits = false

    // canvas
    var device: Device = Device(rawValue: Prefs.defaultDevice) ?? .fill
    /// Tablet and mobile previews turned sideways.
    var landscape = false
    var canRotate: Bool { device == .tablet || device == .mobile }

    /// Colour scheme the preview is shown in: "auto" (follow the app), "light" or "dark".
    var previewScheme: String = UserDefaults.standard.string(forKey: "previewScheme") ?? "auto" {
        didSet { UserDefaults.standard.set(previewScheme, forKey: "previewScheme") }
    }
    var previewAppearance: NSAppearance? {
        switch previewScheme {
        case "light": NSAppearance(named: .aqua)
        case "dark": NSAppearance(named: .darkAqua)
        default: nil
        }
    }
    /// Preview size in Responsive mode, set by dragging the preview's edges (remembered between launches).
    var responsiveSize = CGSize(width: UserDefaults.standard.object(forKey: "responsiveWidth") as? Double ?? 1024,
                                height: UserDefaults.standard.object(forKey: "responsiveHeight") as? Double ?? 720) {
        didSet {
            UserDefaults.standard.set(Double(responsiveSize.width), forKey: "responsiveWidth")
            UserDefaults.standard.set(Double(responsiveSize.height), forKey: "responsiveHeight")
        }
    }
    var inspecting = false { didSet { if inspecting { measuring = false; editingText = false; commenting = false } else { pickingExport = false } } }
    /// The element picker is on to choose an element to export as PNG (not to edit).
    var pickingExport = false
    var pickingPicture: PictureFormat = .png
    /// The Export popover is open (⇧⌘E opens it).
    var exportMenuOpen = false
    /// Left column of a design: chat, element editing, comments or the file tree.
    enum LeftPanel: String { case chat, edit, comments, files }
    var leftPanel: LeftPanel = LeftPanel(rawValue: UserDefaults.standard.string(forKey: "leftPanel") ?? "") ?? .chat {
        didSet {
            UserDefaults.standard.set(leftPanel.rawValue, forKey: "leftPanel")
            editArmed = false
            if leftPanel != .comments { commenting = false; commentDraft = nil }
            // Opening the Comments panel goes straight into comment mode (there's no separate Add button).
            else if oldValue != .comments, project?.versions.isEmpty == false { commenting = true }
        }
    }

    /// Edit chosen with the Cursor · Comment · Edit selector: elements can be picked in the preview while the left
    /// column stays as it is. It opens the Edit panel only once an element is clicked.
    var editArmed = false
    var isEditMode: Bool { (leftPanel == .edit || editArmed) && project != nil }

    // comments
    /// Opening the Comments panel starts comment mode, but choosing Comment with the selector must not open it.
    var keepPanelForComments = false
    /// Comment mode: clicking an element in the preview opens a note for it.
    var commenting = false {
        didSet {
            guard commenting, !oldValue else { return }
            inspecting = false; measuring = false; editingText = false; editArmed = false; if showCode { openFile = nil }
            if leftPanel != .comments, !keepPanelForComments { leftPanel = .comments }
        }
    }
    /// The comment highlighted in the panel and the preview.
    var focusedComment: String? { didSet { if editingComment != focusedComment { editingComment = nil } } }
    /// The comment whose text is being edited in the Comments list (the selected one).
    var editingComment: String?
    /// The comment being written in the native popover.
    var commentDraft: CommentDraft?

    // decks
    /// Home: the type of the next new design (the selected tab).
    var newType: DesignType = .prototype
    var newPreset: DesignPreset?              // a kind of prototype (dashboard, mobile app, 3D) chosen on Home
    /// Composer: a repo or folder to start the next request from (picked via the + button).
    var pendingCodebase: String?
    /// A change from the diff view that the next message is about (shown as a chip in the composer).
    struct ChangeQuote: Equatable { var file: String; var hunk: DiffHunk; var versionIndex: Int }
    var changeQuote: ChangeQuote?
    /// Designs to reference in the design Home creates next.
    var pendingReferences: [String] = []
    /// Assets to use in the design Home creates next.
    var pendingAssetUse: AssetUse?
    let assets = AssetStore()
    // The design on screen's run, for the views (see LiveRun).
    var codebaseNote: String? { cur.codebaseNote }
    var activityLog: [String] { cur.activityLog }
    var agentAction: String? { cur.agentAction }
    var liveCode: String { cur.liveCode }
    var codeChars: Int { cur.codeChars }
    var filesTouched: [String] { cur.filesTouched }
    var editCount: Int { cur.editCount }
    var replyText: String { cur.replyText }
    var liveTranscript: Transcript { cur.liveTranscript }
    var liveInputTokens: Int { cur.liveInputTokens }
    var liveOutputTokens: Int { cur.liveOutputTokens }
    var steerPending: [SteerMessage] { cur.steerPending }
    var queuedPrompt: String? { cur.queuedPrompt }
    var variationJobs: [VariationJob] { cur.variationJobs }
    var prompts: [PermissionRequest] { cur.prompts }
    var isDeck: Bool { project?.isDeck ?? false }
    /// A document or flyer: fixed-size printed pages, exported as PDF.
    var isPrint: Bool { project?.isPrint ?? false }
    var isMotion: Bool { project?.isMotion ?? false }

    /// The motion player's state, as the page reports it (the bar under the canvas shows and drives it).
    struct MotionState: Equatable { var time = 0.0; var duration = 8.0; var playing = true; var loop = true; var speed = 1.0; var stamp = Date() }
    var motion = MotionState()
    private var holdPaused = false
    var motionDragging = false

    func handleMotion(_ d: [String: Any]) {
        if d["ready"] != nil {   // a (re)loaded page starts from defaults: bring back the user's loop and speed
            if !motion.loop { runInPreview("window.__dsMotion&&__dsMotion.setLoop(false)") }
            if motion.speed != 1 { runInPreview("window.__dsMotion&&__dsMotion.setSpeed(\(motion.speed))") }
            // While Claude is still writing, the live preview reloads over and over: keep it paused where the user paused it.
            if isGeneratingHere && !motion.playing {
                runInPreview("window.__dsMotion&&(__dsMotion.seek(\(motion.time)),__dsMotion.toggle())")
                holdPaused = true
            }
        }
        var m = motion
        if let dur = (d["duration"] as? NSNumber)?.doubleValue, dur > 0 { m.duration = dur }
        if !motionDragging, let t = (d["t"] as? NSNumber)?.doubleValue { m.time = t; m.stamp = Date() }
        if d["ready"] == nil {
            if let p = d["playing"] as? Bool { m.playing = p }
            if let l = d["loop"] as? Bool { m.loop = l }
            if let s = (d["speed"] as? NSNumber)?.doubleValue { m.speed = s }
        } else if holdPaused { holdPaused = false; m.playing = false }
        else { m.playing = true }
        if m != motion { motion = m }
    }
    /// Where the animation is at `date`: the last reported time carried forward at the playback speed, so the bar moves
    /// smoothly between the page's reports.
    func motionDisplayTime(at date: Date) -> Double {
        let m = motion
        guard m.playing, !motionDragging else { return min(m.time, m.duration) }
        let x = m.time + date.timeIntervalSince(m.stamp) * m.speed
        if x < m.duration { return max(0, x) }
        return m.loop ? x.truncatingRemainder(dividingBy: m.duration) : m.duration
    }
    func motionToggle() { motion.time = motionDisplayTime(at: Date()); motion.stamp = Date(); motion.playing.toggle(); runInPreview("window.__dsMotion&&__dsMotion.toggle()") }
    func motionSeek(_ t: Double) { motion.time = t; motion.stamp = Date(); runInPreview("window.__dsMotion&&__dsMotion.seek(\(t))") }
    func motionSetLoop(_ on: Bool) { motion.loop = on; runInPreview("window.__dsMotion&&__dsMotion.setLoop(\(on))") }
    func motionSetSpeed(_ s: Double) { motion.speed = s; runInPreview("window.__dsMotion&&__dsMotion.setSpeed(\(s))") }

    /// The design as a standalone file (Open in Browser, Export HTML): a motion design carries its own small player.
    var shareableHTML: String? {
        guard isMotion, let html = currentRenderedHTML else { return currentHTML }
        return Motion.wrap(html, mode: .player(native: false))
    }
    /// Documents and flyers: how the canvas zooms the pages, the largest page (CSS px) and the canvas size.
    var printZoom: PrintZoom = .fitWidth
    var printPageSize: CGSize?
    /// Multi-page documents show one page at a time: which one (0-based) and how many there are.
    var printPage = 0
    var printPageCount = 1
    func stepPrintPage(_ d: Int) { printPage = min(max(printPage + d, 0), max(printPageCount - 1, 0)) }
    var printCanvasSize: CGSize = .zero
    /// Slide on screen (0-based) and what the deck's runtime reported about its slides.
    var deckSlide = 0
    var deckSlides: [Deck.SlideInfo] = []
    var showSlideNotes: Bool = UserDefaults.standard.object(forKey: "showSlideNotes") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showSlideNotes, forKey: "showSlideNotes") }
    }
    /// Progress text while a deck export runs.
    /// Exports in progress, per design (so a video keeps rendering while you work on another design; the sidebar shows it).
    var exports: [String: String] = [:]
    /// How far each export is (0…1); missing while it can't tell.
    var exportFractions: [String: Double] = [:]
    /// Rough time left per export, shown only for longer ones.
    var exportETAs: [String: String] = [:]
    @ObservationIgnored var exportStarts: [String: Date] = [:]
    /// Designs whose progress pill was hidden: the export carries on, shown only in the sidebar.
    var hiddenExports: Set<String> = []
    @ObservationIgnored var exportTasks: [String: Task<Void, Never>] = [:]
    /// What the open design's export is doing right now (nil = nothing).
    var exportingETA: String? { selectedID.flatMap { exportETAs[$0] } }
    var exporting: String? {
        get { selectedID.flatMap { exports[$0] } }
        set { if let id = selectedID { exports[id] = newValue } }
    }
    /// The video options sheet is open.
    var videoOptionsOpen = false
    /// The first-run welcome is on screen.
    var showWelcome = false
    var videoOptionsFormat = MotionVideo.Format.mp4
    func cancelExport(_ id: String? = nil) { if let id = id ?? selectedID { exportTasks[id]?.cancel() } }

    /// A non-design file opened from the Files tree (shown in place of the canvas).
    struct OpenFile: Equatable {
        var name: String
        var text: String?
        var imageURL: URL?
        var imageData: Data? = nil
        var systemID: String?
        var tab: SystemTab?
        var editPath: String? = nil   // set for a text file of the version: it opens in the code editor
    }
    var openFile: OpenFile?

    /// Components marked in a design system's Components tab, per system (sent with the next Claude request).
    var systemMarks: [String: [ElementSelection]] = [:]
    var markingComponents = false

    func toggleMark(_ sel: ElementSelection, systemID: String) {
        var list = systemMarks[systemID] ?? []
        if let i = list.firstIndex(where: { $0.selector == sel.selector }) { list.remove(at: i) } else { list.append(sel) }
        systemMarks[systemID] = list
    }

    var measureMode: MeasureMode = MeasureMode(rawValue: UserDefaults.standard.string(forKey: "measureMode") ?? "") ?? .spacing {
        didSet { UserDefaults.standard.set(measureMode.rawValue, forKey: "measureMode") }
    }
    var measuring = false { didSet { if measuring { inspecting = false; editingText = false; commenting = false; if showCode { openFile = nil } } } }
    /// The preview shows a real 3D object, and how to draw it (remembered per design while the app runs).
    var has3D = false
    private var stillDesigns: Set<String> = []
    /// Whether the 3D object may turn by itself in the preview.
    var threeSpin: Bool {
        get { !stillDesigns.contains(selectedID ?? "") }
        set { if newValue { stillDesigns.remove(selectedID ?? "") } else { stillDesigns.insert(selectedID ?? "") } }
    }
    var three = ThreeScene()
    var threeTime = 0.0
    var threeLengths: [String: Double] = [:]
    private var pausedDesigns: Set<String> = []
    /// Whether the 3D object's own animation plays in the preview.
    var threeAnimate: Bool {
        get { !pausedDesigns.contains(selectedID ?? "") }
        set { if newValue { pausedDesigns.remove(selectedID ?? "") } else { pausedDesigns.insert(selectedID ?? "") } }
    }
    private var stageChoices: [String: Bool] = [:]
    /// The shared studio backdrop, grid and light in the preview: on for 3D objects unless switched off.
    var threeStage: Bool {
        get { stageChoices[selectedID ?? ""] ?? (project?.ownKind == .shader3D) }
        set { stageChoices[selectedID ?? ""] = newValue }
    }
    /// A 3D object is what's on the canvas: the view switch takes the device switch's place.
    var shows3D: Bool { has3D && currentHTML != nil && openFile == nil && !showVariations }
    // MARK: Slow designs
    struct PerfReport: Equatable { var fps: Double, stallMs: Double }
    var perfReports: [String: PerfReport] = [:]
    var perfDismissed: Set<String> = []
    /// Designs that opened lightened, remembered between launches (the last measurement was slow).
    private var perfLiteDesigns: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "liteDesigns") ?? [])
    /// The lighter preview (capped frame rate, no backdrop blur) is on for this design.
    var perfLite: Bool {
        get { perfLiteDesigns.contains(selectedID ?? "") }
        set {
            if newValue { perfLiteDesigns.insert(selectedID ?? "") } else { perfLiteDesigns.remove(selectedID ?? "") }
            UserDefaults.standard.set(Array(perfLiteDesigns), forKey: "liteDesigns")
        }
    }
    /// What to tell about the open design, if it runs slowly.
    var perfBanner: PerfReport? {
        guard let id = selectedID, !perfDismissed.contains(id), !isGeneratingHere, currentHTML != nil, openFile == nil else { return nil }
        return perfReports[id]
    }
    func handlePerf(_ d: [String: Any]) {
        guard let id = selectedID, !isGeneratingHere, let fps = (d["fps"] as? NSNumber)?.doubleValue else { return }
        if fps < 24 {
            perfReports[id] = PerfReport(fps: fps, stallMs: (d["longMs"] as? NSNumber)?.doubleValue ?? 0)
            if fps < 6 { setHeavy(id, true) }   // next time, ask before loading it
            if fps < 15 && !perfLite && !perfDismissed.contains(id) { perfLite = true }   // very slow: lighten at once, no waiting for a click
        } else {
            perfReports[id] = nil
            if heavyDesigns.contains(id) { setHeavy(id, false) }
            if perfLite && fps >= 45 && !perfDismissed.contains(id) { perfLite = false }   // it runs well on its own now
        }
    }
    /// Designs measured as barely running: their preview stays closed until they are optimized or opened on purpose.
    private var heavyDesigns: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "heavyDesigns") ?? [])
    private var openedAnyway: Set<String> = []
    private func setHeavy(_ id: String, _ on: Bool) {
        if on { heavyDesigns.insert(id) } else { heavyDesigns.remove(id) }
        UserDefaults.standard.set(Array(heavyDesigns), forKey: "heavyDesigns")
    }
    /// An optimize run is working on the open design.
    var isOptimizingHere: Bool { live?.optimizing == true }
    /// The open design is held back (not loaded) so a heavy page can't freeze or crash the app.
    /// The design is on show in a window of its own: the canvas steps aside (see `PresentingState`).
    var presentedElsewhere: Bool { PresentingState.shared.isPresenting(selectedID) }
    var holdsPreview: Bool {
        guard let id = selectedID, currentHTML != nil, openFile == nil else { return false }
        return isOptimizingHere || (heavyDesigns.contains(id) && !openedAnyway.contains(id))
    }
    var isHeavyHere: Bool { heavyDesigns.contains(selectedID ?? "") }
    func openHeavyAnyway() { if let id = selectedID { openedAnyway.insert(id) } }

    /// Optimizes at once: no prompt to review, shown as its own kind of work, and the page isn't loaded meanwhile.
    func optimize() {
        saveDirectEdits()
        guard let id = selectedID, project != nil, !isGenerating, currentVersion != nil else { return }
        let fps = perfReports[id].map { Int($0.fps.rounded()) }
        let three = has3D || project?.ownKind == .shader3D
        let hint = fps.map { " (about \($0) frames per second in the preview)" } ?? ""
        let what = three
            ? "Reduce triangle and draw-call counts, merge or instance repeated meshes, cap the pixel ratio at 2, make shadows and lights cheaper (smaller shadow maps, fewer lights), drop costly post-processing, shrink textures, simplify shaders, and dispose of unused geometry and materials."
            : "Cut expensive effects (blur, backdrop-filter, large shadows), heavy animation and per-frame work, shrink oversized images, and keep motion on the GPU."
        generate("This design runs slowly in the preview\(hint). Optimize it now without changing how it looks or behaves. \(what) Work from the code only: do not render, screenshot or open the design while you work, it may freeze the app. Don't ask questions.",
                 display: "Optimize: make the design run faster", images: [], kind: .optimize)
        if live?.optimizing == true { perfDismissed.remove(id); openedAnyway.remove(id) }
    }
    /// After an optimize run: measure afresh, load normally.
    private func optimizeFinished(_ id: String) {
        setHeavy(id, false); perfReports[id] = nil; perfDismissed.remove(id); perfLiteDesigns.remove(id)
        UserDefaults.standard.set(Array(perfLiteDesigns), forKey: "liteDesigns")
    }

    private var threeRigUIs: [String: ThreeRigUI] = [:]
    var threeRigUI: ThreeRigUI {
        get { threeRigUIs[selectedID ?? ""] ?? ThreeRigUI() }
        set { threeRigUIs[selectedID ?? ""] = newValue }
    }
    /// A one-shot rig command for the preview: "rig", "unrig", "key", "play", "stop" or "clear".
    func threeRig(_ name: String, at time: Double = 0) {
        var ui = threeRigUI
        ui.cmd = (name, time, ui.cmd.2 + 1)
        if name == "unrig" || name == "rig" { ui.pose = [:]; ui.bone = nil }
        threeRigUI = ui
    }
    private var threeLooks: [String: ThreeLook] = [:]
    /// Backdrop, grid, shadow and lens of the 3D preview (remembered per design while the app runs).
    var threeLook: ThreeLook {
        get { threeLooks[selectedID ?? ""] ?? ThreeLook() }
        set { threeLooks[selectedID ?? ""] = newValue }
    }
    /// The latest camera move asked for; the counter makes the same move repeatable.
    var threeCameraCmd: (ThreeCamera, Int) = (.iso, 0)
    func moveThreeCamera(_ c: ThreeCamera) {
        threeSpin = false   // a turning camera would swing straight back
        threeCameraCmd = (c, threeCameraCmd.1 + 1)
    }
    private var threeViews: [String: ThreeView] = [:]
    var threeView: ThreeView {
        get { threeViews[selectedID ?? ""] ?? .material }
        set { threeViews[selectedID ?? ""] = newValue }
    }
    /// True while a text file is open in the code editor (it replaces the canvas).
    var showCode: Bool { openFile?.editPath != nil }
    /// The code editor shows changes instead of the text (switched in the toolbar).
    var codeShowsDiff = false
    /// Unsaved edits of files in the code editor, by "version/path" (they survive switching files).
    var codeDrafts: [String: String] = [:]
    private func draftKey(_ path: String) -> String { "\(viewing ?? -1)/\(path)" }
    /// What the open file holds in the version on screen.
    var codeOriginal: String { openFile?.editPath.map { Workspace.text(of: currentVersion, $0) } ?? "" }
    /// The open file's text as edited so far.
    var codeDraft: String {
        get { openFile?.editPath.flatMap { codeDrafts[draftKey($0)] } ?? codeOriginal }
        set {
            guard let path = openFile?.editPath else { return }
            if newValue == codeOriginal { codeDrafts[draftKey(path)] = nil } else { codeDrafts[draftKey(path)] = newValue }
        }
    }
    var codeIsDirty: Bool { openFile?.editPath.map { codeDrafts[draftKey($0)] != nil } ?? false }
    func hasDraft(_ path: String) -> Bool { codeDrafts[draftKey(path)] != nil }

    /// Opens a text file of the version on screen in the code editor (a page also becomes the page being viewed).
    func openCode(_ path: String) {
        guard let v = currentVersion else { return }
        saveDirectEdits(); editingText = false; inspecting = false; measuring = false; commenting = false
        let isPage = Workspace.pages(of: v).contains { $0.name == path }
        if isPage { currentPage = (v.pages?.count ?? 0) > 1 ? path : nil; domSyncedHTML = nil; editSelection = nil }
        guard isPage || v.files?.contains(where: { $0.path == path && $0.text != nil }) == true else { return }
        openFile = OpenFile(name: path, text: nil, imageURL: nil, systemID: nil, tab: nil, editPath: path)
    }

    /// ⌥⌘U: the code of the page on screen, or back to the design.
    func toggleCode() {
        if showCode { if confirmLeaveCode() { openFile = nil }; return }
        if let name = currentPage ?? Workspace.pages(of: currentVersion).first?.name { openCode(name) }
    }
    var reloadToken = 0

    var model: String = UserDefaults.standard.string(forKey: "model") ?? "claude-opus-5-5" {
        didSet { UserDefaults.standard.set(model, forKey: "model") }
    }
    var effort: String = UserDefaults.standard.string(forKey: "effort") ?? "high" {
        didSet { UserDefaults.standard.set(effort, forKey: "effort") }
    }
    /// Separate defaults for design-system work.
    var systemModel: String = UserDefaults.standard.string(forKey: "systemModel") ?? "claude-opus-5-5" {
        didSet { UserDefaults.standard.set(systemModel, forKey: "systemModel") }
    }
    var systemEffort: String = UserDefaults.standard.string(forKey: "systemEffort") ?? "high" {
        didSet { UserDefaults.standard.set(systemEffort, forKey: "systemEffort") }
    }

    /// Puts every preference back to its default, including the ones the app holds in memory.
    func resetPreferences() {
        model = "claude-opus-5-5"; effort = "high"; systemModel = "claude-opus-5-5"; systemEffort = "high"
        planFirst = false; variationCount = 1
        Prefs.allKeys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
        AccentStore.shared.reload()
        systems.defaultID = systems.systems.first?.id
        device = Device(rawValue: Prefs.defaultDevice) ?? .fill
        applyTheme()
    }

    private var launched = false
    /// Opens Home, the last design or the Library, per Settings (once per launch).
    func applyLaunchPage() {
        guard !launched else { return }
        launched = true
        switch Prefs.launchPage {
        case "last":
            if let id = UserDefaults.standard.string(forKey: "lastDesignID"), projects.contains(where: { $0.id == id }) { select(id) }
        case "library": openGallery()
        default: break
        }
    }

    var project: Project? {
        get { projects.first { $0.id == selectedID } }
        set {
            guard let newValue, let i = projects.firstIndex(where: { $0.id == newValue.id }) else { return }
            projects[i] = newValue
        }
    }

    /// What the preview shows and what gets exported (design-system stylesheet included).
    var currentHTML: String? {
        guard let html = currentRenderedHTML else { return nil }
        return isDeck ? Deck.wrap(html) : isMotion ? Motion.wrap(html) : html
    }

    /// The design as rendered (design-system stylesheet included) without the deck runtime.
    var currentRenderedHTML: String? {
        _ = systems.revision   // re-render when a design system changes
        if let run = live, let html = run.livePreview, !html.isEmpty {
            return systems.render(html, systemID: run.systemID)
        }
        guard let v = currentVersion else { return nil }
        let src = directPages[pageKey(v)] ?? v.html(page: currentPage)
        // The views ask for this several times per update: remember the last result (keyed by everything it depends on).
        var h = Hasher()
        h.combine(src); h.combine(v.renderSystemID); h.combine(systems.revision)
        for f in v.files ?? [] { h.combine(f.path); h.combine(f.size); if let t = f.text { h.combine(t) } }
        let key = h.finalize()
        if let c = renderCache, c.key == key { return c.html }
        let out = systems.render(v.standalone(src), systemID: v.renderSystemID)
        renderCache = (key, out)
        return out
    }
    @ObservationIgnored private var renderCache: (key: Int, html: String)?

    /// Page of a multi-page design being viewed (nil = main page).
    var currentPage: String?
    var currentVersion: DesignVersion? {
        guard let p = project, let v = viewing, p.versions.indices.contains(v) else { return nil }
        return p.versions[v]
    }

    func openPage(_ name: String) {
        guard currentVersion?.pages?.contains(where: { $0.name == name }) == true else { return }
        domSyncedHTML = nil
        editSelection = nil
        currentPage = name; openFile = nil
    }

    /// A version for a gallery card: a motion design shows one frame from the middle of its timeline.
    /// Identifies what `thumbnailHTML` would produce without building it or loading the version from disk; nil if not known yet.
    func thumbnailIdentity(_ v: DesignVersion, for p: Project) -> String? {
        guard let h = v.body.knownHash else { return nil }
        return "\(h)|\(v.renderSystemID ?? "")|\(systems.doc(v.renderSystemID)?.meta.updatedAt ?? 0)|\(p.isMotion)"
    }

    func thumbnailHTML(_ v: DesignVersion, for p: Project) -> String {
        let html = render(v)
        return p.isMotion ? Motion.wrap(html, mode: .still(fraction: 0.5, seconds: nil)) : html
    }

    func render(_ v: DesignVersion, deck: Bool = false) -> String {
        let html = systems.render(v.standalone(v.html), systemID: v.renderSystemID)
        return deck ? Deck.wrap(html) : html
    }

    /// The design's own HTML as Claude wrote it (what the code editor shows).
    var currentRawHTML: String? { currentVersion?.html(page: currentPage) }

    // MARK: design systems

    let systems = DSStore()

    /// The system a design uses (its own choice, else the default). nil = none.
    func systemID(for p: Project?) -> String? {
        let id = p?.designSystemID ?? systems.defaultID
        return systems.doc(id)?.id
    }

    /// Bound to the composer's design-system menu: per design when one is open, the default on Home.
    var composerSystemID: String {
        get { (project?.designSystemID ?? systems.defaultID) ?? "none" }
        set {
            if var p = project { p.designSystemID = newValue; persist(p) } else { systems.defaultID = newValue }
        }
    }

    struct SystemJob {
        var systemID: String
        var isNew: Bool
        var startedAt = Date()
        var phase: Phase = .starting
        var activity: [String] = []
        var text = ""
        var summary: String?
        var error: String?
        var running = true
        var sources: [String] = []      // repos/folders requested
        var fetching: String?           // repo currently being fetched
        var fetched: [String] = []      // repos fetched so far
        var filesRead = 0               // files Claude has read so far
        var request = ""                // what was asked (used by "Fix" after an error)
        var marks: [ElementSelection] = []
    }
    var systemJob: SystemJob?
    private var systemRunner: ClaudeRunner?
    private var systemTask: Task<Void, Never>?

    /// Creates or edits a design system with Claude. Sources are GitHub repos / local folders to study.
    func runSystemJob(systemID: String, request: String, isNew: Bool, sources: [String], images: [Attachment],
                      marks: [ElementSelection] = [], display: String? = nil) {
        guard systemJob?.running != true, systems.doc(systemID) != nil else { return }
        systemJob = SystemJob(systemID: systemID, isNew: isNew, sources: sources, request: request, marks: marks)
        let model = self.systemModel, effort = self.systemEffort
        // Log the request in the system's chat.
        let doc0 = systems.doc(systemID)
        let shown = display ?? (!request.isEmpty ? request
            : isNew ? (doc0?.meta.notes.isEmpty == false ? doc0!.meta.notes : "Create “\(doc0?.name ?? "design system")”")
            : (!marks.isEmpty ? "Change the marked components" : "Update the design system"))
        let marksNote = marks.isEmpty ? "" : "\n\nMarked: " + marks.enumerated().map { "\($0.offset + 1). \($0.element.selector.split(separator: ">").last.map { $0.trimmingCharacters(in: .whitespaces) } ?? $0.element.tag)" }.joined(separator: ", ")
        systems.update(systemID) { d in
            var chat = d.meta.chat ?? []
            chat.append(ChatMessage(role: "user", text: shown + marksNote, attachments: images.isEmpty ? nil : images.count,
                                    at: Date().timeIntervalSince1970 * 1000, sources: sources.isEmpty ? nil : sources))
            d.meta.chat = chat
        }
        let workDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/DesignStudioBuild/repos/\(UUID().uuidString.prefix(8))")

        systemTask = Task { [weak self] in
            guard let self else { return }
            do {
                // 1. Fetch repos (off the main thread).
                var dirs: [URL] = []
                var images = images
                var siteNotes: [String] = []
                if !sources.isEmpty {
                    try? FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
                    for s in sources {
                        systemJob?.fetching = s
                        if SiteCapture.isSite(s) {
                            // A website: look at it (screenshots + the palette, type, radii it really uses) and keep its logo.
                            let r = try await SiteCapture.capture(url: s, mobile: false, selector: nil, saveAssets: true, into: workDir)
                            for (i, d) in r.images.prefix(3).enumerated() {
                                if let a = Self.makeAttachment(data: d, name: "\(URL(string: r.finalURL)?.host ?? "site")-\(i + 1).png") { images.append(a) }
                            }
                            siteNotes.append("<website_capture url=\"\(r.finalURL)\" note=\"measured from the live page; the screenshots are attached\">\n\(SiteCapture.text(r, mobile: false))\n</website_capture>")
                            for rel in r.saved.filter({ $0.contains("/logo.") || $0.contains("/favicon.") }) {
                                systems.addAsset(systemID, from: workDir.appendingPathComponent(rel), description: "Logo from \(r.finalURL)")
                            }
                        } else {
                            let d = try await runCancellable { try RepoFetcher.fetch(s, into: workDir) }
                            dirs.append(d)
                        }
                        systemJob?.fetched.append(s)
                    }
                    systemJob?.fetching = nil
                    systems.update(systemID) { doc in
                        for s in sources where !doc.meta.sources.contains(s) { doc.meta.sources.append(s) }
                    }
                }
                guard let doc = systems.doc(systemID) else { return }
                // SVG assets can't be sent as images: include their source so Claude knows the logo.
                let svgs: [(String, String)] = doc.meta.assets.filter { $0.ext == "svg" }.compactMap { a in
                    guard let s = try? String(contentsOf: self.systems.assetURL(doc, a), encoding: .utf8), s.count < 12_000 else { return nil }
                    return (a.file, s)
                }
                var content = DSPrompts.content(for: doc, request: request, isNew: isNew, sources: dirs.map(\.path), images: images, svgSources: svgs, marks: marks)
                if !siteNotes.isEmpty { content.append(["type": "text", "text": siteNotes.joined(separator: "\n\n") + "\n\nBuild the system from these measured values (palette, type, radii, shadows, widths) rather than guessing from the screenshots. Take the system, not the site's copy or trademarks, unless the user says the site is theirs."]) }
                let system = DSPrompts.system + (dirs.isEmpty ? "" : DSPrompts.repoAddendum) + Prefs.systemPromptAddendum

                // 2. Ask Claude.
                let runner = ClaudeRunner(); systemRunner = runner
                let stream = runner.run(system: system, model: model, effort: effort, content: content,
                                        tools: dirs.isEmpty ? [] : ["Read", "Glob", "Grep"], dirs: dirs)
                var raw = "", lastUI = Date.distantPast
                for try await ev in stream {
                    switch ev {
                    case .thinkingStarted: if systemJob?.phase == .starting { systemJob?.phase = .thinking }
                    case .toolUse(let t):
                        if t.hasPrefix("Reading") { systemJob?.filesRead += 1 }
                        systemJob?.activity.append(t)
                        if (systemJob?.activity.count ?? 0) > 40 { systemJob?.activity.removeFirst() }
                    case .text(let t):
                        raw += t
                        systemJob?.phase = .writing
                        if Date().timeIntervalSince(lastUI) > 0.2 { systemJob?.text = raw; lastUI = Date() }
                    case .usage(let u): record(u)
                    case .limits(let l): limits = l; UsageStore.save(l)
                    default: break
                    }
                }
                systemJob?.text = raw

                // 3. Apply.
                let (summary, fullFiles) = DSPrompts.parseFiles(raw)
                let edits = DSPrompts.parseEdits(raw)
                guard !fullFiles.isEmpty || !edits.isEmpty else {
                    throw ClaudeError(message: summary.isEmpty ? "Claude didn't return any changes." : summary)
                }
                // Start from the current files, overlay full rewrites, then apply targeted edits (all-or-nothing).
                guard let current = systems.doc(systemID) else { return }
                var base = ["tokens.css": current.css, "components.html": current.components, "guidelines.md": current.guidelines]
                for (k, v) in fullFiles where base[k] != nil { base[k] = v }
                var files: [String: String]
                switch DSPrompts.apply(edits, to: base) {
                case .success(let f): files = f
                case .failure(let e): throw e
                }
                let touched = Set(fullFiles.keys).union(edits.map(\.file))
                files = files.filter { touched.contains($0.key) }
                if let list = fullFiles["import-assets.txt"] { files["import-assets.txt"] = list }
                if !isNew { systems.snapshot(systemID, label: request.isEmpty ? "Before edit" : "Before: \(request.prefix(60))") }
                systems.update(systemID) { d in
                    if let c = files["tokens.css"] { d.css = c }
                    if let h = files["components.html"] { d.components = h }
                    if let g = files["guidelines.md"] { d.guidelines = g }
                }
                if let list = files["import-assets.txt"] {
                    let allowed = ["svg", "png", "jpg", "jpeg", "webp", "gif", "woff2", "woff", "ttf", "otf"]
                    let existing = Set(systems.doc(systemID)?.meta.assets.map(\.file) ?? [])
                    for line in list.split(separator: "\n").prefix(15) {
                        let url = URL(fileURLWithPath: line.trimmingCharacters(in: .whitespaces))
                        // Only import files that live inside the fetched repos.
                        guard dirs.contains(where: { url.standardizedFileURL.path.hasPrefix($0.standardizedFileURL.path) }),
                              allowed.contains(url.pathExtension.lowercased()),
                              !existing.contains(url.lastPathComponent),
                              let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int), size < 5_000_000
                        else { continue }
                        systems.addAsset(systemID, from: url, description: "Imported from repository")
                    }
                }
                let changed = ["tokens.css", "components.html", "guidelines.md"].filter { files[$0] != nil }
                    .map { f in edits.contains(where: { $0.file == f }) && fullFiles[f] == nil
                        ? "\(f) · \(edits.filter { $0.file == f }.count) change\(edits.filter { $0.file == f }.count == 1 ? "" : "s")" : f }
                systems.update(systemID) { d in
                    var chat = d.meta.chat ?? []
                    chat.append(ChatMessage(role: "assistant", text: summary.isEmpty ? "Updated the design system." : summary,
                                            at: Date().timeIntervalSince1970 * 1000, files: changed))
                    d.meta.chat = chat
                }
                systemJob = nil
            } catch {
                systemJob?.running = false
                if !(error is CancellationError) { systemJob?.error = error.localizedDescription }
                else { systemJob = nil }
            }
            try? FileManager.default.removeItem(at: workDir)
        }
    }

    func stopSystemJob() { systemRunner?.cancel(); systemTask?.cancel() }

    /// Retries a failed design-system job, telling Claude what went wrong.
    func fixSystemJobError() {
        guard let job = systemJob, let err = job.error, !job.running else { return }
        let asked = job.request.isEmpty ? (job.isNew ? "Create the design system." : "Update the design system.") : job.request
        let prompt = """
        Your previous attempt at this request failed and nothing was changed.

        Original request:
        \(asked)

        Error:
        \(err)

        Fix it and complete the original request. Work from the current files exactly as they are now. \
        For targeted edits, copy each find text character-for-character from the current file and make it long enough to be unique; \
        if a file needs many changes, send the whole file instead.
        """
        runSystemJob(systemID: job.systemID, request: prompt, isNew: false, sources: [], images: [],
                     marks: job.marks, display: "Fix the error: \(err)")
    }

    // MARK: projects

    func select(_ id: String?) {
        if id != selectedID, !confirmLeaveCode() { return }
        if remotePID != nil { remoteHidden = true }
        saveDirectEdits()
        let switching = id != selectedID
        if switching { lastDeletedVersion = nil }
        editingText = false
        editSelection = nil
        selectedID = id
        if let id { UserDefaults.standard.set(id, forKey: "lastDesignID"); device = Device(rawValue: Prefs.defaultDevice) ?? .fill }
        editArmed = false
        printPage = 0; selection = nil; changeQuote = nil; attachments = []; attachError = nil; error = nil; inspecting = false; measuring = false; openFile = nil; codeDrafts = [:]
        currentPage = nil; previewIssues = []
        showVariations = id.map { !(runs[$0]?.variationJobs.isEmpty ?? true) } ?? false   // a design building variations shows them
        commenting = false; focusedComment = nil
        if switching { deckSlide = 0; deckSlides = [] }
        viewing = project.map { $0.versions.isEmpty ? nil : $0.versions.count - 1 } ?? nil
    }

    enum Page: Equatable { case home, gallery, systems, assets, system(String), component(String) }
    var page: Page = .home
    /// The sidebar is collapsed; the toolbar then offers Library and Start in one popover.
    var sidebarHidden = false

    func goHome() { select(nil); page = .home }
    func openGallery() { select(nil); page = .gallery }
    func openSystems() { select(nil); page = .systems }
    func openSystem(_ id: String) { select(nil); page = .system(id) }

    func show(version i: Int) {
        saveDirectEdits()
        editSelection = nil
        guard let p = project, p.versions.indices.contains(i) else { return }
        openFile = nil
        // Stay on the same page if the new version has it.
        if let cp = currentPage, p.versions[i].pages?.contains(where: { $0.name == cp }) != true { currentPage = nil }
        viewing = i
    }

    func persist(_ p: Project) {
        var p = p
        p.ensureVersionNumbers()
        p.updatedAt = Date().timeIntervalSince1970 * 1000
        project = p
        Store.save(p)
        projects.sort { $0.updatedAt > $1.updatedAt }
    }

    // MARK: titles & descriptions

    /// The name a design gets until Claude has titled it (the start of the prompt).
    static func placeholderName(for prompt: String) -> String {
        String(prompt.prefix(48)).components(separatedBy: .newlines).first ?? "Untitled"
    }

    /// Generates a short title and a one-line description in the background. The title only replaces
    /// the placeholder name, never one the user typed.
    func nameDesign(_ id: String, prompt: String) {
        Task { [weak self] in
            guard let d = await Prompting.describeDesign(prompt: prompt), let self,
                  let i = self.projects.firstIndex(where: { $0.id == id }) else { return }
            var p = self.projects[i]
            if p.name == Self.placeholderName(for: prompt) { p.name = d.title }
            if !d.description.isEmpty { p.summary = d.description }
            self.projects[i] = p
            Store.save(p)   // keeps updatedAt: naming isn't an edit
        }
    }

    /// Titles and describes designs made before this existed (once, one after another, in the background).
    func describeExistingDesigns() {
        let todo = projects.filter { $0.summary == nil }
            .compactMap { p in p.messages.first(where: { $0.role == "user" }).map { (p.id, $0.text) } }
        guard !todo.isEmpty else { return }
        Task { [weak self] in
            for (id, prompt) in todo {
                guard let d = await Prompting.describeDesign(prompt: prompt), let self,
                      let i = self.projects.firstIndex(where: { $0.id == id }) else { continue }
                var p = self.projects[i]
                if p.name == Self.placeholderName(for: prompt) { p.name = d.title }
                p.summary = d.description   // "" = asked, nothing useful: don't ask again
                self.projects[i] = p
                Store.save(p)
            }
        }
    }

    func rename(_ id: String, to name: String) {
        guard let i = projects.firstIndex(where: { $0.id == id }), !name.isEmpty else { return }
        var p = projects[i]; p.name = name
        p.updatedAt = Date().timeIntervalSince1970 * 1000
        projects[i] = p; Store.save(p)
    }

    /// Designs iCloud had offloaded from this Mac: once their files are downloaded, add them to the library.
    func loadOffloadedDesigns() {
        guard !Store.pendingDownloads.isEmpty else { return }
        Task { [weak self] in
            for _ in 0..<60 {   // up to ~2 minutes
                try? await Task.sleep(for: .seconds(2))
                guard let self else { return }
                let known = Set(projects.map(\.id))
                for id in Store.pendingDownloads where !known.contains(id) {
                    guard let p = Store.load(id) else { continue }
                    Store.pendingDownloads.remove(id)
                    projects.append(p)
                    projects.sort { $0.updatedAt > $1.updatedAt }
                }
                if Store.pendingDownloads.isEmpty { return }
            }
        }
    }

    /// Sync wrote or removed design files: bring the in-memory library in line.
    func syncApplied(changed: [String], removed: [String]) {
        for id in removed {
            projects.removeAll { $0.id == id }
            if selectedID == id { select(nil) }
        }
        for id in changed {
            guard let p = Store.load(id) else { continue }
            if let i = projects.firstIndex(where: { $0.id == id }) { projects[i] = p } else { projects.append(p) }
        }
        projects.sort { $0.updatedAt > $1.updatedAt }
    }

    /// Designs in the main list (not archived), newest first.
    var activeProjects: [Project] { projects.filter { !$0.isArchived } }
    /// Archived designs, most recently archived first.
    var archivedProjects: [Project] {
        projects.filter(\.isArchived).sorted { ($0.archivedAt ?? 0) > ($1.archivedAt ?? 0) }
    }

    /// Moves a design to the Archive (or back). Doesn't count as an edit, so its date and place in the list stay.
    func setArchived(_ id: String, _ archived: Bool) {
        guard let i = projects.firstIndex(where: { $0.id == id }), projects[i].isArchived != archived else { return }
        projects[i].archivedAt = archived ? Date().timeIntervalSince1970 * 1000 : nil
        Store.save(projects[i])
    }

    func duplicate(_ id: String) {
        guard let src = projects.first(where: { $0.id == id }) else { return }
        var c = src
        c.id = UUID().uuidString.lowercased(); c.name = src.name + " copy"; c.archivedAt = nil
        c.updatedAt = Date().timeIntervalSince1970 * 1000
        // The copy gets its own codebase folder, so deleting one design never removes the other's code.
        if let dir = src.codebaseDir, let moved = CodebaseImporter.duplicate(dir, from: src.id, to: c.id) { c.codebaseDir = moved }
        // Claude's conversations remember the original's files, so the copy starts its own (with the chat as context).
        for i in c.versions.indices { c.versions[i].session = nil; c.versions[i].fromSession = nil; c.versions[i].lane = nil }
        c.interruptedSession = nil; c.contexts = nil; c.freshSession = nil
        projects.insert(c, at: 0); Store.save(c)
        select(c.id)
    }

    /// Recently deleted design, for the "Undo" toast.
    struct DeletedDesign: Equatable { var project: Project; var trashedAt: URL? }
    var lastDeleted: DeletedDesign?

    /// Moves a design to the Trash. Undo with ⌘Z (Edit → Undo Delete Design) or the toast.
    func delete(_ id: String, undoManager: UndoManager? = nil) {
        guard let p = projects.first(where: { $0.id == id }) else { return }
        if let run = runs[id] {   // stop its run: nothing to save it into any more
            run.runner?.cancel(); run.variationRunners.forEach { $0.cancel() }; run.task?.cancel()
            runs[id] = nil
        }
        let trashed = Store.trash(id)
        projects.removeAll { $0.id == id }
        if selectedID == id { select(nil) }
        let entry = DeletedDesign(project: p, trashedAt: trashed)
        lastDeleted = entry
        undoManager?.registerUndo(withTarget: self) { m in m.restore(entry) }
        undoManager?.setActionName("Delete Design")
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(7))
            if self?.lastDeleted == entry { self?.lastDeleted = nil }
        }
    }

    func restore(_ d: DeletedDesign) {
        let fm = FileManager.default
        let dest = Store.url(d.project.id)
        if let from = d.trashedAt, fm.fileExists(atPath: from.path), !fm.fileExists(atPath: dest.path) {
            try? fm.moveItem(at: from, to: dest)
        }
        SyncEngine.shared.forget(d.project.id)   // undo of a delete: the cloud copy must come back, not be deleted again
        if !fm.fileExists(atPath: dest.path) { Store.save(d.project) }   // Trash was emptied: rewrite from memory
        if !projects.contains(where: { $0.id == d.project.id }) {
            projects.append(d.project)
            projects.sort { $0.updatedAt > $1.updatedAt }
        }
        if lastDeleted == d { lastDeleted = nil }
    }

    func createFromHome() {
        let typed = homeDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if runSlash(typed) { homeDraft = ""; return }
        let codebase = pendingCodebase
        guard !typed.isEmpty || codebase != nil, !isGenerating else { return }
        let prompt = typed.isEmpty ? Self.defaultCodebasePrompt : typed
        let atts = attachments
        var p = Project.new(name: Self.placeholderName(for: typed.isEmpty ? CodebaseImporter.label(codebase!) : typed))
        p.type = newType
        p.preset = newType == .prototype ? newPreset?.rawValue : nil
        if !pendingReferences.isEmpty { p.references = pendingReferences; pendingReferences = [] }
        if let use = pendingAssetUse { p.assetUse = use; pendingAssetUse = nil }
        projects.insert(p, at: 0); Store.save(p)
        nameDesign(p.id, prompt: codebase.map { "Based on the codebase \(CodebaseImporter.label($0)): " + prompt } ?? prompt)
        homeDraft = ""
        select(p.id)
        attachments = atts
        pendingCodebase = codebase
        if variationCount > 1 && codebase == nil { planVariations(prompt, count: variationCount) } else { generate(prompt) }
    }

    static let defaultCodebasePrompt = "Rebuild this app's UI as an editable design: its main screens, with the real styles, components and copy."

    func sendDraft() {
        let typed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if runSlash(typed) { draft = ""; return }
        if isGenerating {
            if canSteer && !typed.isEmpty { draft = ""; steer(typed) } else if typed.isEmpty { stop() }
            return
        }
        if let q = changeQuote {
            guard !typed.isEmpty else { return }
            draft = ""; changeQuote = nil
            commentOnChange(typed, file: q.file, hunk: q.hunk, versionIndex: q.versionIndex)
            return
        }
        guard !typed.isEmpty || pendingCodebase != nil else { return }
        draft = ""
        generate(typed.isEmpty ? Self.defaultCodebasePrompt : typed)
    }

    func stop() {
        if directionPlan?.planning == true { cancelDirections(); return }
        guard let run = live else { return }
        run.prompts = []
        // Like Esc in Claude Code: the turn stops, and what it did so far is kept.
        if let r = run.runner, run.variationJobs.isEmpty { r.interrupt(); return }
        run.runner?.cancel()
        run.variationRunners.forEach { $0.cancel() }
        if run.variationJobs.isEmpty { run.task?.cancel() }   // variations finish up with whatever completed
    }

    /// Answers a question, plan or network request of the design on screen's run.
    func answerPrompt(_ req: PermissionRequest, _ answer: PermissionAnswer) {
        guard let run = live, let r = run.runner else { return }
        r.answer(req, answer)
        run.prompts.removeAll { $0.id == req.id }
        switch (req.kind, answer) {
        case (.plan, .approve): run.activityLog.append("Plan approved")
        case (.plan, .deny): run.activityLog.append("Asked Claude to change the plan")
        case (.network(let host), .approve): run.activityLog.append("Allowed \(host)")
        case (.tool(let ask), .approve): run.activityLog.append("Allowed: \(ask.title)")
        case (.tool(let ask), .approveAlways):
            run.activityLog.append("Always allowed: \(ask.rules.joined(separator: ", "))")
            if var p = projects.first(where: { $0.id == run.pid }) {
                p.allowedRules = Array(Set((p.allowedRules ?? []) + ask.rules)).sorted()
                if let i = projects.firstIndex(where: { $0.id == p.id }) { projects[i] = p; Store.save(p) }   // not an edit: keep its date
            }
        default: break
        }
    }

    // MARK: steering

    /// A message sent into a running request; `waiting` = how many runs haven't picked it up yet
    /// (one, or one per variation still working).
    struct SteerMessage: Identifiable {
        let id = UUID()
        var text: String
        var detail: String?
        var waiting: Int
    }

    /// True while the design on screen has a request running that can take more messages.
    var canSteer: Bool {
        guard let run = live, directionPlan == nil else { return false }
        return run.variationJobs.isEmpty ? run.runner != nil : run.variationJobs.contains { !$0.done && $0.failed == nil }
    }

    /// Sends a message, with the composer's attachments and selected element, into the running request:
    /// Claude takes it into account at its next step, like typing while Claude Code works. While variations
    /// are being built, every direction still working gets it.
    func steer(_ text: String) {
        guard canSteer, let run = live else { return }
        let content = Prompting.steerContent(text, attachments: attachments, selection: selection,
                                             page: (currentVersion?.pages?.count ?? 0) > 1 ? currentPage : nil)
        let targets = run.variationJobs.isEmpty ? [run.runner].compactMap { $0 } : run.variationRunners
        let lanes = run.variationJobs.isEmpty ? [currentVersion?.lane ?? "main"] : run.variationJobs.map { "var-\($0.id)" }
        lanes.forEach { ModelImport.place(attachments, in: Workspace.dir(design: run.pid, lane: $0)) }
        let sent = targets.filter { $0.send(content) }.count
        if sent > 0 {
            var detail: [String] = []
            if !attachments.isEmpty { detail.append("\(attachments.count) attachment\(attachments.count == 1 ? "" : "s")") }
            if let s = selection { detail.append("on " + (s.label.isEmpty ? s.tag : s.label)) }
            run.steerPending.append(SteerMessage(text: text, detail: detail.isEmpty ? nil : detail.joined(separator: " · "), waiting: sent))
            attachments = []; selection = nil
        } else if run.variationJobs.isEmpty {
            // The request is just finishing: run this next (the composer's attachments go with it then).
            run.queuedPrompt = [run.queuedPrompt, text].compactMap { $0 }.joined(separator: "\n\n")
        } else {
            draft = text
        }
    }

    /// A run picked up the oldest message still waiting.
    private func steerDelivered(_ run: LiveRun) {
        guard let i = run.steerPending.firstIndex(where: { $0.waiting > 0 }) else { return }
        run.steerPending[i].waiting -= 1
        if run.steerPending[i].waiting == 0 { run.steerPending.remove(at: i) }
    }

    // MARK: conversation context

    /// The Claude conversation the next request continues, and how full its context is
    /// (nil = there is none yet, or the next request starts a new one).
    var currentContext: (session: String, use: ContextUse?)? {
        guard let p = project, p.freshSession != true else { return nil }
        guard let bi = viewing ?? (p.versions.isEmpty ? nil : p.versions.count - 1),
              let sid = p.versions[safe: bi]?.session else { return nil }
        return (sid, p.contexts?[sid])
    }

    /// The next request starts a new conversation, with the recent chat and the current files as context.
    /// - forget: leave the earlier chat out too (/clear).
    func startNewConversation(forget: Bool = false) {
        guard var p = project, !isGenerating else { return }
        p.freshSession = true
        let now = Date().timeIntervalSince1970 * 1000
        if forget { p.historyStart = now; p.messages = [] }
        else { p.messages.append(ChatMessage(role: "note", text: "New conversation: Claude starts fresh with the recent chat and the current files.", at: now)) }
        project = p
        if let i = projects.firstIndex(where: { $0.id == p.id }) { projects[i] = p; Store.save(p) }   // not an edit: keep its date
    }

    /// Summarises the conversation (Claude Code's /compact) so it keeps going with a much smaller context.
    func compactConversation(instructions: String? = nil, then: (() -> Void)? = nil) {
        guard let p = project, !isGenerating, let sid = currentContext?.session else { return }
        let pid = p.id
        let base = (viewing ?? (p.versions.isEmpty ? nil : p.versions.count - 1)).flatMap { p.versions[safe: $0] }
        let dir = Workspace.dir(design: pid, lane: base?.lane ?? "main")
        let system = agentSetup(p, system: systems.doc(systemID(for: p)), firstVersion: false).system
        let model = self.model
        let run = startRun(pid); error = nil
        run.agentAction = "Compacting the conversation"
        run.task = Task { [weak self] in
            guard let self else { return }
            var result: (before: Int, after: Int)?
            do {
                try? Workspace.prepare(dir, for: base)
                for try await ev in ClaudeRunner().run(system: system, model: model, effort: "low",
                                                       content: [["type": "text", "text": "/compact" + (instructions.map { " " + $0 } ?? "")]],
                                                       workspace: dir, session: .resume(sid, fork: false),
                                                       options: AgentOptions(appendSystem: true, projectSettings: true)) {
                    switch ev {
                    case .compacted(let b, let a): result = (b, a)
                    case .usage(let u): record(u)
                    case .limits(let l): limits = l; UsageStore.save(l)
                    default: break
                    }
                }
            } catch {
                if !(error is CancellationError) { report(error.localizedDescription, pid) }
            }
            if let r = result, var p = projects.first(where: { $0.id == pid }) {
                let window = p.contexts?[sid]?.window ?? 0
                p.contexts = (p.contexts ?? [:]).merging([sid: ContextUse(used: r.after, window: window)]) { $1 }
                p.messages.append(ChatMessage(role: "note", text: "Compacted the conversation: \(Transcript.k(r.before)) → \(Transcript.k(r.after)) tokens. Claude keeps a summary of everything so far.",
                                              at: Date().timeIntervalSince1970 * 1000))
                if let i = projects.firstIndex(where: { $0.id == pid }) { projects[i] = p; Store.save(p) }
            } else if !Task.isCancelled {
                report("Couldn't compact the conversation.", pid)
            }
            endRun(run)
            if !Task.isCancelled { then?() }   // go on with the request even if summarising failed
        }
    }

    /// The conversation is full enough that the next request should start by compacting it (Settings → Claude).
    var shouldAutoCompact: Bool {
        guard Prefs.autoCompact, let use = currentContext?.use else { return false }
        return use.window > 0 && use.fraction >= Prefs.autoCompactAt
    }

    private var importingNothingPending: Bool { pendingCodebase == nil }

    /// Set when a request is re-sent after auto-compacting, so it can't loop if the summary is still big.
    private var autoCompacted = false

    /// Starts a design's run (its live state starts empty).
    private func startRun(_ pid: String) -> LiveRun {
        let run = LiveRun(pid: pid)
        runs[pid] = run
        return run
    }

    /// The run is over: the design no longer shows live state.
    private func endRun(_ run: LiveRun) {
        if run.optimizing { optimizeFinished(run.pid) }
        if runs[run.pid] === run { runs[run.pid] = nil }
    }

    /// Sound and notification for a design's request that ended or needs the user (see RunAlerts).
    private func alert(_ event: RunAlerts.Event, _ pid: String, _ detail: String) {
        let name = projects.first(where: { $0.id == pid })?.name ?? "Design"
        RunAlerts.post(event, design: name, pid: pid, detail: detail, onScreen: selectedID == pid)
    }

    /// Shows a problem where the user will see it: in the error banner when the design is on screen, else as a note in its chat.
    private func report(_ message: String, _ pid: String) {
        if selectedID == pid { error = message; return }
        guard var p = projects.first(where: { $0.id == pid }) else { return }
        p.messages.append(ChatMessage(role: "note", text: "⚠︎ " + message, at: Date().timeIntervalSince1970 * 1000))
        if let i = projects.firstIndex(where: { $0.id == pid }) { projects[i] = p; Store.save(p) }
    }

    // MARK: generation

    /// What kind of request a generation is (decides which automatic follow-ups may run after it).
    enum GenKind { case normal, polish, fix, optimize }

    /// - display: what the chat shows for the request (defaults to the prompt).
    /// - images: attachments to send instead of the composer's.
    /// - onDone: called with the new version's number when the request produced one.
    func generate(_ prompt: String, display: String? = nil, images: [Attachment]? = nil, kind: GenKind = .normal,
                  onDone: ((Int) -> Void)? = nil) {
        lastDeletedVersion = nil
        saveDirectEdits()   // Claude should see (and build on) the user's own edits
        editingText = false
        guard var p = project, !isGenerating else { return }
        // A nearly full conversation is summarised first, then the request goes ahead (like Claude Code's auto-compact).
        if kind == .normal, !autoCompacted, shouldAutoCompact, importingNothingPending {
            autoCompacted = true
            info("The conversation is \(Int(((currentContext?.use?.fraction ?? 0) * 100).rounded()))% full, so Claude summarises it first, then continues with your request.")
            compactConversation { [weak self] in self?.generate(prompt, display: display, images: images, kind: kind, onDone: onDone) }
            return
        }
        autoCompacted = false
        let atts = images ?? attachments, sel = selection, base = viewing, page = currentPage
        let isFirst = p.versions.isEmpty
        let importing = pendingCodebase; pendingCodebase = nil
        attachments = []; selection = nil; inspecting = false; error = nil; showVariations = false
        if directionPlan?.projectID == p.id { directionPlan = nil }
        let pid = p.id
        let run = startRun(pid)
        run.optimizing = kind == .optimize

        let deck = p.isDeck
        let slide: (index: Int, title: String?)? = deck && !p.versions.isEmpty ? (deckSlide, deckSlides[safe: deckSlide]?.title) : nil
        p.messages.append(ChatMessage(role: "user", text: display ?? prompt, attachments: atts.isEmpty || images != nil ? nil : atts.count,
                                      at: Date().timeIntervalSince1970 * 1000,
                                      element: sel.map { $0.label.isEmpty ? $0.tag : $0.label },
                                      attached: atts.isEmpty || images != nil ? nil : atts.map(\.name)))
        project = p

        let ds = systems.doc(systemID(for: p))
        run.systemID = ds?.id
        let baseIndex = base.flatMap { p.versions.indices.contains($0) ? $0 : nil } ?? (p.versions.isEmpty ? nil : p.versions.count - 1)
        let lane = baseIndex.flatMap { p.versions[$0].lane } ?? "main"
        let model = self.model, effort = self.effort
        // Claude checks its own work with screenshots (Settings → Quality).
        let check = kind == .normal && (Prefs.verifyMode == "all" || (Prefs.verifyMode == "new" && isFirst))
        let plan = kind == .normal && planFirst

        run.task = Task { [weak self] in
            guard let self else { return }
            do {
                // Codebase: clone/copy + prune a newly picked one, then let Claude read it.
                if let importing {
                    let note: @Sendable (String) -> Void = { t in
                        Task { @MainActor in run.codebaseNote = t; run.activityLog.append(t) }
                    }
                    let r = try await runCancellable { try CodebaseImporter.importSource(importing, designID: pid, progress: note) }
                    if var pc = projects.first(where: { $0.id == pid }) {
                        pc.codebase = importing; pc.codebaseDir = r.dir.path; persist(pc)
                    }
                    run.activityLog.append("Kept \(r.kept) files, removed \(r.removed)")
                    run.codebaseNote = nil
                }
                let pNow = projects.first(where: { $0.id == pid }) ?? p
                let setup = agentSetup(pNow, system: ds, firstVersion: isFirst || importing != nil)
                let dir = Workspace.dir(design: pid, lane: lane)
                let out = try await runAgent(pid: pid, lane: lane, system: setup.system, prompt: prompt, attachments: atts,
                                             selection: sel, baseIndex: baseIndex, page: page, slide: slide, dirs: setup.dirs,
                                             model: model, effort: effort, check: check, planMode: plan, interactive: true, forceAsk: kind == .polish,
                                             register: { run.runner = $0 },
                                             onEvent: { [weak self] ev in self?.handleLive(ev, run: run, dir: dir) })
                var p2 = projects.first(where: { $0.id == pid })
                let no = p2 != nil ? applyAgent(&p2!, out, prompt: display ?? prompt, baseIndex: baseIndex, lane: lane, label: nil, systemID: run.systemID) : nil
                if let p2 { save(p2) }
                endRun(run)
                run.runner = nil
                if let no, selectedID == pid, let idx = projects.first(where: { $0.id == pid })?.index(ofNumber: no) { show(version: idx) }
                if no != nil { noteComponents(pid) }
                if let no { onDone?(no) }
                let stopped = out.stop == "interrupted"
                if !stopped {
                    if out.stop == "refusal" { alert(.failed, pid, "The model declined this request.") }
                    else { alert(.finished, pid, out.reply.isEmpty ? (no != nil ? "Updated the design." : "Done.") : out.reply) }
                }
                restoreUnsentSteering(run, keepQueued: !stopped && selectedID == pid)
                if let next = run.queuedPrompt, !stopped, selectedID == pid {
                    generate(next)
                } else if let no, kind == .normal, !stopped {
                    followUp(pid: pid, version: no)
                }
            } catch {
                endRun(run)
                run.runner = nil
                if selectedID == pid, let importing, projects.first(where: { $0.id == pid })?.codebaseDir == nil { pendingCodebase = importing }
                // Roll back the optimistic user message and put the prompt back.
                if let i = projects.firstIndex(where: { $0.id == pid }),
                   let u = projects[i].messages.lastIndex(where: { $0.role == "user" }),
                   !projects[i].messages[u...].contains(where: { $0.role == "assistant" }) {
                    projects[i].messages.remove(at: u)
                    if selectedID != pid { Store.save(projects[i]) }
                }
                if selectedID == pid && display == nil { draft = prompt }
                restoreUnsentSteering(run, keepQueued: false)
                if !(error is CancellationError) {
                    alert(.failed, pid, error.localizedDescription)
                    report(error.localizedDescription + (selectedID == pid ? "" : " (request: “\(prompt.prefix(80))”)"), pid)
                }
            }
        }
    }

    /// Saves a design that may not be on screen (persist() updates the one on screen).
    private func save(_ p: Project) {
        if p.id == selectedID { persist(p); return }
        var p = p
        p.ensureVersionNumbers()
        p.updatedAt = Date().timeIntervalSince1970 * 1000
        if let i = projects.firstIndex(where: { $0.id == p.id }) { projects[i] = p }
        Store.save(p)
        projects.sort { $0.updatedAt > $1.updatedAt }
    }

    /// Messages sent into a request that ended before Claude picked them up go back into the composer
    /// (with `keepQueued`, one sent just as it finished stays queued to run next). If the design isn't on screen
    /// they're kept as a note in its chat.
    private func restoreUnsentSteering(_ run: LiveRun, keepQueued: Bool) {
        var left = run.steerPending.map(\.text)
        run.steerPending = []
        if !keepQueued, let q = run.queuedPrompt { left.append(q); run.queuedPrompt = nil }
        guard !left.isEmpty else { return }
        if selectedID == run.pid {
            draft = (left + [draft]).filter { !$0.isEmpty }.joined(separator: "\n\n")
        } else {
            report("Not sent (the request ended first): " + left.joined(separator: " / "), run.pid)
        }
    }

    /// Updates a run's live status, its Output/Activity panel and the canvas preview from one run event.
    private func handleLive(_ ev: GenEvent, run: LiveRun, dir: URL) {
        run.liveTranscript.apply(ev)
        /// Shows a page of the working folder (its stylesheets, scripts and images inlined) on the canvas.
        func showPage(_ name: String?) {
            guard Prefs.livePreview else { return }
            let page = name ?? run.lastPage ?? (selectedID == run.pid ? currentPage : nil) ?? "index.html"
            guard let html = Workspace.read(page, in: dir), html.count > 20 else { return }
            run.livePreview = Workspace.inline(html, dir: dir); run.lastPreview = Date()
        }
        switch ev {
        case .text(let t):
            if run.agentAction != nil { run.agentAction = nil }
            run.streamText += t; run.replyText += t
            if run.phase != .writing { run.phase = .writing; run.writingStartedAt = Date() }
        case .thinking(let t): run.thinkingText += t
        case .thinkingStarted: run.phase = .thinking; run.agentAction = nil
        case .toolUse(let t):
            run.activityLog.append(t)
            run.agentAction = t; run.replyText = ""
            if !run.streamText.isEmpty && !run.streamText.hasSuffix("\n") { run.streamText += "\n" }
            run.streamText += "› \(t)\n"
            if t.hasPrefix("Editing ") { run.editCount += 1 }
        case .fileWriting(let name, let partial):
            if run.phase != .writing { run.phase = .writing; run.writingStartedAt = Date() }
            run.agentAction = "Writing \(name)"
            run.liveCode = partial
            run.lastPage = name
            if Prefs.livePreview, partial.count > 400, Date().timeIntervalSince(run.lastPreview) > Prefs.livePreviewInterval {
                run.livePreview = Workspace.inline(partial, dir: dir); run.lastPreview = Date()
            }
        case .fileChanged(let name):
            if !run.filesTouched.contains(name) { run.filesTouched.append(name) }
            run.codeChars += run.liveCode.isEmpty ? 0 : run.liveCode.count
            run.liveCode = ""
            // Show the finished file at once (an Edit only becomes visible here); a stylesheet or script
            // refreshes the page that uses it.
            if Workspace.isPage(name) { run.lastPage = name; showPage(name) } else { showPage(nil) }
        case .workspaceChanged:
            showPage(nil)
        case .permission(let req):
            run.prompts.append(req)
            run.agentAction = nil
            switch req.kind {
            case .questions(let qs): alert(.needsInput, run.pid, qs.first?.question ?? "Claude has a question.")
            case .plan: alert(.needsInput, run.pid, "A plan is ready for you to approve.")
            case .network(let host): alert(.needsInput, run.pid, "Allow network access to \(host)?")
            case .tool(let ask): alert(.needsInput, run.pid, "Claude wants to " + ask.title.lowercased() + (ask.detail.map { ": " + $0 } ?? "") + ".")
            }
        case .toolFailed(let t):
            run.activityLog.append("⚠︎ " + t)
        case .liveTokens(let i, let o): run.liveInputTokens = i; run.liveOutputTokens = o
        case .usage(let u): record(u)
        case .limits(let l): limits = l; UsageStore.save(l)
        case .steered: steerDelivered(run)
        case .compacted: run.activityLog.append("Compacted the conversation")
        case .finished, .session, .reply, .toolStarted, .toolCall, .toolResult, .planChanged, .context: break
        }
    }

    // MARK: Claude working on the design's files

    /// What one run produced.
    struct AgentOutcome {
        var reply = ""
        var stop: String?
        var model: String?
        var session: String?
        var design: (html: String, pages: [DesignPage]?, files: [DesignFile]?)?   // nil = the files didn't change
        var skipped: [String] = []       // files too big to keep with the version
        var changed: [String] = []
        var steps: [AgentStep] = []      // the transcript, shortened for saving
        var plan: [PlanItem] = []
        var duration: Double = 0
        var context: ContextUse?
    }

    /// Which saved Claude conversation a request based on version `baseIndex` continues.
    private struct SessionLink {
        var session: String
        var fork: Bool              // the base is older than where the conversation got to: branch off
        var changed: [String]       // files that differ from what the conversation last saw
        var interrupted: Bool       // its last turn was stopped and thrown away
    }

    private func sessionLink(_ p: Project, baseIndex: Int?) -> SessionLink? {
        guard let bi = baseIndex, p.versions.indices.contains(bi), let sid = p.versions[bi].session else { return nil }
        let base = p.versions[bi]
        // The newest version that is exactly what this conversation left in its files.
        guard let last = p.versions.lastIndex(where: { $0.session == sid && $0.fromSession == true }) else {
            return SessionLink(session: sid, fork: false, changed: Workspace.pages(of: base).map(\.name), interrupted: false)
        }
        var link = SessionLink(session: sid, fork: bi < last, changed: Workspace.changedPages(from: p.versions[last], to: base), interrupted: false)
        if p.interruptedSession == sid {
            link.interrupted = true
            link.changed = Array(Set(link.changed).union(Workspace.pages(of: base).map(\.name))).sorted()
        }
        return link
    }

    /// System prompt and readable folders for a design request (codebase and skills included).
    private func agentSetup(_ p: Project, system ds: DesignSystemDoc?, firstVersion: Bool) -> (system: String, dirs: [URL]) {
        var system = Prompting.system(designSystem: ds, type: p.type) + Prefs.designPromptAddendum
        var dirs: [URL] = []
        if let src = p.codebase, let d = p.codebaseDir, FileManager.default.fileExists(atPath: d) {
            dirs.append(URL(fileURLWithPath: d))
            system += "\n\n" + Prompting.codebasePrompt(source: src, dir: d, firstVersion: firstVersion)
        }
        let refs = referenceFolders(p)
        if !refs.isEmpty {
            dirs += refs.map(\.dir)
            system += "\n\n" + Prompting.referencesPrompt(refs)
        }
        let chosen = assets.resolve(p.assetUse)
        if !chosen.isEmpty {
            let staged = assets.stage(chosen, for: p.id)
            dirs.append(staged.dir)
            system += "\n\n" + Prompting.assetsPrompt(staged)
        }
        return (system, dirs)
    }

    /// Runs one request as Claude working on the design's files, like Claude Code on a repo: puts version
    /// `baseIndex` into the lane's working folder, continues the conversation that knows it (or starts one),
    /// streams every event to `onEvent`, then reads the files back.
    private func runAgent(pid: String, lane: String, system: String, prompt: String, attachments: [Attachment],
                          selection: ElementSelection?, baseIndex: Int?, page: String?,
                          slide: (index: Int, title: String?)? = nil, dirs: [URL], model: String, effort: String,
                          check: Bool = false, planMode: Bool = false, interactive: Bool = false, forceAsk: Bool = false,
                          remote: Bool = false,
                          register: @escaping (ClaudeRunner) -> Void,
                          onEvent: @escaping (GenEvent) -> Void) async throws -> AgentOutcome {
        guard let p = projects.first(where: { $0.id == pid }) else { throw CancellationError() }
        let base = baseIndex.flatMap { p.versions.indices.contains($0) ? p.versions[$0] : nil }
        let dir = Workspace.dir(design: pid, lane: lane)
        try Workspace.prepare(dir, for: base)
        var attachments = attachments
        for i in attachments.indices where attachments[i].isModel && attachments[i].preview == nil {
            attachments[i] = await ModelImport.describe(attachments[i])
        }
        ModelImport.place(attachments, in: dir)

        // Claude's own tools: the app's screenshot tool for this folder, plus reading and (optionally) the web.
        let systemID = base?.renderSystemID ?? systemID(for: p)
        let tools = remote ? nil : await DesignTools.shared.register(.init(workspace: dir, deck: p.isDeck, motion: p.isMotion, web: Prefs.webAllowed,
                                                            render: { [weak self] in self?.systems.render($0, systemID: systemID) ?? $0 }))
        defer { if let t = tools?.token { DesignTools.shared.unregister(t) } }
        let mcp = tools.map { (config: $0.config, tools: [DesignTools.screenshotTool] + (Prefs.webAllowed ? [DesignTools.captureTool] : [])) }
        let builtIn = remote ? ["Read", "Glob", "Grep"]
            : ["Read", "Glob", "Grep", "Agent", "TaskCreate", "TaskUpdate", "TaskList"] + (Prefs.webAllowed ? ["WebSearch"] : [])
        // Like Claude Code: its own system prompt with the design rules added, a sandboxed shell, the design's
        // CLAUDE.md, skills as a plugin, and questions/plans that come to the user.
        let plugin = remote ? nil : Skills.plugin(for: p.type)
        // A request from the website may only edit this design's files: no shell, web, skills, questions or
        // "Always allow" rules, since whoever is signed in to the account (or the server) could have written it.
        let options = remote ? AgentOptions(appendSystem: true, projectSettings: true, askQuestions: false, offline: true)
            : AgentOptions(appendSystem: true, bash: Prefs.bashTools, plugin: plugin,
                                   projectSettings: true, planMode: planMode, interactive: interactive || planMode,
                                   askQuestions: Prefs.askQuestions || forceAsk || planMode, offline: Prefs.offline,
                                   readable: Skills.readableFolders(plugin: plugin, type: p.type),
                                   askTools: Prefs.askPermissions, extraAllowed: p.allowedRules ?? [])

        func attempt(_ link: SessionLink?) async throws -> AgentOutcome {
            let content = Prompting.content(project: p, prompt: prompt, attachments: attachments, selection: selection,
                                            base: base, currentPage: page, slide: slide, fresh: link == nil,
                                            changedFiles: link?.changed ?? [], interrupted: link?.interrupted ?? false,
                                            check: check && mcp != nil)
            let mode: SessionMode = link.map { .resume($0.session, fork: $0.fork) } ?? .new(UUID().uuidString.lowercased())
            var out = AgentOutcome()
            var transcript = Transcript()
            let started = Date()
            if case .new(let id) = mode { out.session = id }
            let runner = ClaudeRunner(); register(runner)
            do {
                var finished = false
                for try await ev in runner.run(system: system, model: model, effort: effort, content: content,
                                               tools: builtIn, dirs: dirs,
                                               workspace: dir, session: mode, mcp: mcp, options: options) {
                    switch ev {
                    case .session(let id): out.session = id
                    case .reply(let t): out.reply = t
                    case .finished(let s, let m): out.stop = s; out.model = m; finished = true
                    case .fileChanged(let f): if !out.changed.contains(f) { out.changed.append(f) }
                    case .context(let used, let window): out.context = ContextUse(used: used, window: window)
                    case .compacted(_, let after): out.context?.used = after
                    default: break
                    }
                    transcript.apply(ev)
                    onEvent(ev)
                }
                out.steps = transcript.saved(reply: out.reply)
                out.plan = transcript.plan
                out.duration = Date().timeIntervalSince(started)
                // A cancelled task just ends the stream: only a run that reported its result counts as done.
                if Task.isCancelled || !finished { throw CancellationError() }
            } catch {
                // Continuing a conversation in place: its memory now holds a turn whose changes are thrown away.
                if case .resume(let sid, false) = mode, !(error is SessionMissingError) { markInterrupted(pid, sid) }
                throw error
            }
            return out
        }

        var out: AgentOutcome
        // Remote requests never continue a conversation: it may hold things read from the user's code.
        let link = remote || p.freshSession == true ? nil : sessionLink(p, baseIndex: baseIndex)
        do { out = try await attempt(link) }
        catch is SessionMissingError {
            onEvent(.toolUse("Starting a new conversation (the saved one isn't on this Mac)"))
            try Workspace.prepare(dir, for: base)
            ModelImport.place(attachments, in: dir)
            out = try await attempt(nil)
        }
        if !remote, p.freshSession == true, let i = projects.firstIndex(where: { $0.id == pid }) {
            projects[i].freshSession = nil; Store.save(projects[i])
        }
        if let link, link.interrupted, var pc = projects.first(where: { $0.id == pid }), pc.interruptedSession == link.session {
            pc.interruptedSession = nil
            if let i = projects.firstIndex(where: { $0.id == pid }) { projects[i] = pc; Store.save(pc) }
        }
        ModelImport.prune(in: dir, base: base)
        if let d = Workspace.collect(dir, base: base) {
            var v = DesignVersion(html: d.html, pages: d.pages, files: d.files, prompt: "", model: nil, at: 0)
            if p.isDeck { v.pages = nil }   // a deck is one document
            if !Workspace.changedPages(from: base, to: v).isEmpty { out.design = (v.html, v.pages, v.files) }
            out.skipped = d.skipped
        }
        return out
    }

    private func markInterrupted(_ pid: String, _ session: String) {
        guard let i = projects.firstIndex(where: { $0.id == pid }) else { return }
        projects[i].interruptedSession = session
        Store.save(projects[i])   // not an edit: keep its date
    }

    /// Saves what a run produced: a new version when the files changed (linked to the run's conversation),
    /// plus the reply in the chat. Returns the new version's number.
    @discardableResult
    private func applyAgent(_ p: inout Project, _ out: AgentOutcome, prompt: String, baseIndex: Int?, lane: String, label: String?,
                            systemID: String?) -> Int? {
        let now = Date().timeIntervalSince1970 * 1000
        var versionNo: Int?
        if let d = out.design {
            versionNo = p.addVersion(DesignVersion(html: d.html, pages: d.pages, files: d.files, prompt: label ?? prompt, model: out.model, at: now,
                                                   designSystemID: systemID ?? "none",
                                                   session: out.session, fromSession: true, lane: lane == "main" ? nil : lane))
            Self.pruneVersions(&p)
        } else if let bi = baseIndex, p.versions.indices.contains(bi), let sid = out.session {
            // Nothing changed: the base is now exactly what this conversation last saw.
            p.versions[bi].session = sid; p.versions[bi].fromSession = true; p.versions[bi].lane = lane == "main" ? nil : lane
        }
        if let sid = out.session, let c = out.context {
            p.contexts = (p.contexts ?? [:]).merging([sid: c]) { $1 }
            dismissedContextWarnings.remove(sid)   // a new reading: warn again if it's still full
        }
        if out.stop == "refusal" { error = "The model declined this request." }
        var reply = out.reply.trimmingCharacters(in: .whitespacesAndNewlines)
        if out.stop == "interrupted" {
            reply = versionNo != nil ? "Stopped. What was done so far is saved as this version." : "Stopped."
        }
        if reply.isEmpty { reply = versionNo != nil ? "Updated the design." : "Done." }
        if !out.skipped.isEmpty {
            reply += "\n\n_Not saved with the version (over \(Workspace.maxFileSize / 1_000_000) MB, or the design's \(Workspace.maxTotalSize / 1_000_000) MB limit): " + out.skipped.joined(separator: ", ") + "_"
        }
        if Prefs.offline, let d = out.design {
            let hosts = Offline.remoteHosts(in: [d.html] + (d.pages ?? []).map(\.html) + (d.files ?? []).compactMap(\.text))
            if !hosts.isEmpty { reply += "\n\n_Offline mode is on, but this version still loads from: \(hosts.joined(separator: ", "))._" }
        }
        p.messages.append(ChatMessage(role: "assistant", text: label.map { "\($0): \(reply)" } ?? reply, version: versionNo,
                                      at: now, truncated: out.stop == "max_tokens" ? true : nil,
                                      files: out.design != nil && !out.changed.isEmpty ? out.changed : nil,
                                      steps: out.steps.isEmpty ? nil : out.steps, plan: out.plan.isEmpty ? nil : out.plan,
                                      duration: out.duration > 0 ? out.duration : nil,
                                      baseVersion: baseIndex.flatMap { p.versions.indices.contains($0) ? p.number(at: $0) : nil }))
        return versionNo
    }

    // MARK: requests sent from one-auth.net

    /// Runs a request typed on the website (see RemotePrompts), locked down to the design's own files.
    /// Returns the new version's number, or nil if nothing changed.
    func runRemote(_ pid: String, _ prompt: String, selection: ElementSelection? = nil, page: String? = nil) async throws -> Int? {
        guard var p = projects.first(where: { $0.id == pid }) else { throw ClaudeError(message: "This Mac doesn't have that design.") }
        guard runs[pid] == nil else { throw ClaudeError(message: "Claude is already working on this design.") }
        if selectedID == pid {
            saveDirectEdits()
            p = projects.first(where: { $0.id == pid }) ?? p
        }
        let run = startRun(pid)
        remotePID = pid; remoteHidden = false
        defer {
            remotePID = nil
            // Typed on this Mac too late to join the request: back into the composer, not lost.
            if let late = run.queuedPrompt, selectedID == pid { draft = late }
            endRun(run); run.runner = nil
        }
        let now = Date().timeIntervalSince1970 * 1000
        let on = selection.map { " · on " + ($0.label.isEmpty ? $0.tag : $0.label) } ?? ""
        p.messages.append(ChatMessage(role: "note", text: "Sent from one-auth.net" + on, at: now))
        p.messages.append(ChatMessage(role: "user", text: prompt, at: now + 1))
        save(p)

        let ds = systems.doc(systemID(for: p))
        run.systemID = ds?.id
        let baseIndex = p.versions.isEmpty ? nil : p.versions.count - 1
        let system = Prompting.system(designSystem: ds, type: p.type) + Prefs.designPromptAddendum
            + "\n\nThis request was sent remotely: you can only read and edit files in your working folder."
        let dir = Workspace.dir(design: pid, lane: "remote")
        var result: Result<AgentOutcome, Error> = .failure(CancellationError())
        run.task = Task { [weak self] in   // the app's Stop button cancels it like any other request
            guard let self else { return }
            do {
                result = .success(try await runAgent(pid: pid, lane: "remote", system: system, prompt: prompt, attachments: [],
                                                     selection: selection, baseIndex: baseIndex, page: page, dirs: [],
                                                     model: self.model, effort: self.effort, remote: true,
                                                     register: { run.runner = $0 },
                                                     onEvent: { [weak self] ev in self?.handleLive(ev, run: run, dir: dir) }))
            } catch { result = .failure(error) }
        }
        await run.task?.value
        do {
            let out = try result.get()
            guard var p2 = projects.first(where: { $0.id == pid }) else { return nil }
            let no = applyAgent(&p2, out, prompt: prompt, baseIndex: baseIndex, lane: "remote", label: nil, systemID: run.systemID)
            save(p2)
            if let no, selectedID == pid, let i = projects.first(where: { $0.id == pid })?.index(ofNumber: no) { show(version: i) }
            alert(.finished, pid, out.reply.isEmpty ? "Updated from one-auth.net." : out.reply)
            return no
        } catch {
            let why = error is CancellationError ? "Stopped on the Mac." : error.localizedDescription
            report("Request from one-auth.net failed: " + why, pid)
            throw ClaudeError(message: why)
        }
    }

    func stopRemote() {
        guard let pid = remotePID, let run = runs[pid] else { return }
        // As with Stop in the chat: the turn ends, and what it did so far is kept.
        if let r = run.runner { r.interrupt() } else { run.task?.cancel() }
    }

    // MARK: polish & render checks

    /// Problems the canvas preview reported for the page on screen (JS errors, failed loads).
    var previewIssues: [String] = []

    /// After a normal generation: fix render errors Claude didn't catch itself.
    private func followUp(pid: String, version no: Int) {
        guard Prefs.autoFixErrors else { return }
        Task { [weak self] in
            guard let self, selectedID == pid, !isGenerating,
                  let i = project?.index(ofNumber: no), let v = project?.versions[safe: i] else { return }
            let issues = await DesignSnapshotter.issues(render(v))
            // Only fix it if that version is still the one on screen.
            guard !issues.isEmpty, selectedID == pid, !isGenerating, let now = project?.index(ofNumber: no), viewing == now else { return }
            fixIssues(issues, automatic: true)
        }
    }

    /// A polish pass: Claude screenshots the design with its own tool, critiques it and refines it.
    func polish() {
        saveDirectEdits()
        guard project != nil, !isGenerating, currentVersion != nil else { return }
        generate(isDeck ? Deck.polishRequest : Prompting.polishRequest,
                 display: isDeck ? "Polish: review the slides and suggest improvements" : "Polish: review the whole design and suggest improvements",
                 images: [], kind: .polish)
    }

    /// Sends render problems to Claude to fix.
    func fixIssues(_ issues: [String]? = nil, automatic: Bool = false) {
        let list = issues ?? previewIssues
        guard !list.isEmpty, !isGenerating else { return }
        previewIssues = []
        generate(Prompting.fixRequest(issues: list),
                 display: (automatic ? "Auto-fix: " : "Fix ") + "\(list.count) problem\(list.count == 1 ? "" : "s") found in the preview",
                 images: [], kind: .fix)
    }

    // MARK: variations

    /// How many directions to generate for a new design from Home (1 = off).
    var variationCount: Int = max(1, UserDefaults.standard.integer(forKey: "variationCount")) {
        didSet { UserDefaults.standard.set(variationCount, forKey: "variationCount") }
    }
    struct VariationJob: Identifiable {
        var id: Int                // 1-based
        var name: String
        var phase: Phase = .starting
        var text = ""
        var live: String?
        var done = false
        var failed: String?
        var model: String?         // the model that actually answered
        var code = 0               // characters of code written so far
        var outcome: AgentOutcome?
    }

    /// Directions for a set of variations, planned for this request and editable before building.
    struct DirectionPlan {
        var projectID: String
        var prompt: String
        var attachments: [Attachment]
        var count: Int
        var directions: [Prompting.Direction] = []
        var planning = true
    }
    var directionPlan: DirectionPlan?

    /// Plans directions that fit the request (fast model), then builds them, or waits for review per Settings.
    func planVariations(_ prompt: String, count: Int) {
        guard let p = project else { return }
        let atts = attachments
        attachments = []; error = nil
        directionPlan = DirectionPlan(projectID: p.id, prompt: prompt, attachments: atts, count: count)
        let hasSystem = systems.doc(systemID(for: p)) != nil
        Task { [weak self] in
            let dirs = await Prompting.planDirections(prompt: prompt, count: count, designSystem: hasSystem)
            guard let self, directionPlan?.projectID == p.id, directionPlan?.planning == true else { return }
            directionPlan?.directions = dirs
            directionPlan?.planning = false
            if !Prefs.reviewDirections { buildVariations() }
        }
    }

    func replanDirections() {
        guard let plan = directionPlan, !plan.planning else { return }
        attachments = plan.attachments
        planVariations(plan.prompt, count: max(2, plan.directions.count))
    }

    func cancelDirections() {
        guard let plan = directionPlan else { return }
        directionPlan = nil
        if selectedID == plan.projectID { draft = plan.prompt; attachments = plan.attachments }
    }

    func buildVariations() {
        guard let plan = directionPlan, !plan.planning, selectedID == plan.projectID else { return }
        let dirs = plan.directions.filter { !$0.name.trimmingCharacters(in: .whitespaces).isEmpty || !$0.brief.trimmingCharacters(in: .whitespaces).isEmpty }
        directionPlan = nil
        attachments = plan.attachments
        if dirs.count < 2 {
            generate(plan.prompt + (dirs.first.map { "\n\nDirection: \($0.brief)" } ?? ""))
        } else {
            generateVariations(plan.prompt, directions: dirs)
        }
    }

    var showVariations = false

    /// Generates the given directions in parallel; each becomes its own version.
    func generateVariations(_ prompt: String, directions: [Prompting.Direction]) {
        saveDirectEdits()
        let n = directions.count
        guard var p = project, !isGenerating, n > 1 else { return }
        let atts = attachments
        attachments = []; selection = nil; error = nil
        let pid = p.id
        let run = startRun(pid)
        run.variationJobs = directions.enumerated().map { VariationJob(id: $0.offset + 1, name: $0.element.name) }
        showVariations = true

        p.messages.append(ChatMessage(role: "user", text: prompt, attachments: atts.isEmpty ? nil : atts.count,
                                      at: Date().timeIntervalSince1970 * 1000,
                                      attached: atts.isEmpty ? nil : atts.map(\.name)))
        project = p
        let ds = systems.doc(systemID(for: p))
        run.systemID = ds?.id
        let setup = agentSetup(p, system: ds, firstVersion: true)
        let model = self.model, effort = self.effort

        run.task = Task { [weak self] in
            guard let self else { return }
            await withTaskGroup(of: Void.self) { group in
                for k in 1...n {
                    let dir = directions[k - 1]
                    let others = directions.enumerated().filter { $0.offset != k - 1 }.map { $0.element.name }.joined(separator: ", ")
                    let ask = prompt + "\n\n(This is variation \(k) of \(n). Direction “\(dir.name)”: \(dir.brief) The other variations explore \(others), so commit fully to this one." +
                        (ds != nil ? " Stay within the design system: vary layout, composition, imagery and type scale rather than its colours and fonts.)" : ")")
                    // Each direction works in its own folder and conversation, so they never touch each other's files,
                    // and continuing from one later picks up its own conversation.
                    let lane = "var-\(k)"
                    let folder = Workspace.dir(design: pid, lane: lane)
                    group.addTask { @MainActor [weak self] in
                        guard let self else { return }
                        var lastLive = Date.distantPast
                        @MainActor func update(_ f: (inout VariationJob) -> Void) {
                            if let i = run.variationJobs.firstIndex(where: { $0.id == k }) { f(&run.variationJobs[i]) }
                        }
                        do {
                            let out = try await runAgent(
                                pid: pid, lane: lane, system: setup.system, prompt: ask, attachments: atts, selection: nil,
                                baseIndex: nil, page: nil, dirs: setup.dirs, model: model, effort: effort,
                                register: { run.variationRunners.append($0) },
                                onEvent: { [weak self] ev in
                                    guard let self else { return }
                                    switch ev {
                                    case .thinkingStarted: update { if $0.phase == .starting { $0.phase = .thinking } }
                                    case .text(let t): update { $0.text += t }
                                    case .toolUse: update { $0.text = "" }
                                    case .fileWriting(_, let partial):
                                        update { $0.phase = .writing; $0.code = partial.count }
                                        if Prefs.livePreview, partial.count > 400, Date().timeIntervalSince(lastLive) > Prefs.livePreviewInterval * 2   /* several previews at once: half as often */ {
                                            update { $0.live = Workspace.inline(partial, dir: folder) }; lastLive = Date()
                                        }
                                    case .fileChanged(let f):
                                        let page = Workspace.isPage(f) ? f : "index.html"
                                        if let h = Workspace.read(page, in: folder), h.count > 20 {
                                            update { $0.live = Workspace.inline(h, dir: folder); $0.phase = .writing }
                                        }
                                    case .usage(let u): record(u)
                                    case .limits(let l): limits = l; UsageStore.save(l)
                                    case .steered: steerDelivered(run)
                                    default: break
                                    }
                                })
                            update { $0.outcome = out; $0.model = out.model; $0.text = out.reply; $0.done = true }
                        } catch {
                            update { $0.failed = error is CancellationError ? "Stopped" : error.localizedDescription }
                        }
                    }
                }
            }
            finishVariations(run, prompt: prompt)
        }
    }

    private func finishVariations(_ run: LiveRun, prompt: String) {
        let pid = run.pid
        guard var p = projects.first(where: { $0.id == pid }) else { endRun(run); return }
        var made: [Int] = []
        for job in run.variationJobs.sorted(by: { $0.id < $1.id }) {
            let name = job.name
            if job.done, var out = job.outcome, out.design != nil {
                out.model = out.model ?? model
                if let no = applyAgent(&p, out, prompt: prompt, baseIndex: nil, lane: "var-\(job.id)", label: "Variation \(job.id) · \(name)",
                                       systemID: run.systemID) {
                    made.append(no)
                }
            } else if job.done {
                p.messages.append(ChatMessage(role: "note", text: "Variation \(job.id) didn't produce a design.", at: Date().timeIntervalSince1970 * 1000))
            } else if let f = job.failed, f != "Stopped" {
                p.messages.append(ChatMessage(role: "note", text: "Variation \(job.id) failed: \(f.prefix(160))", at: Date().timeIntervalSince1970 * 1000))
            }
        }
        // Version numbers may have shifted if old versions were pruned; keep the ones that still exist.
        p.variations = made.filter { p.index(ofNumber: $0) != nil }
        if made.isEmpty, let u = p.messages.lastIndex(where: { $0.role == "user" }), !p.messages[u...].contains(where: { $0.role == "assistant" }) {
            p.messages.remove(at: u); if selectedID == pid { draft = prompt }
        }
        save(p)
        endRun(run)
        let failures = run.variationJobs.compactMap { $0.failed }.filter { $0 != "Stopped" }
        if !made.isEmpty {
            alert(.finished, pid, "\(made.count) variation\(made.count == 1 ? "" : "s") ready" + (failures.isEmpty ? "." : ", \(failures.count) failed."))
        } else if let f = failures.first {
            alert(.failed, pid, "No variation was made: " + f)
        }
        restoreUnsentSteering(run, keepQueued: false)
        guard selectedID == pid else { return }
        if let first = made.first, let idx = p.index(ofNumber: first) {
            show(version: idx)
            showVariations = made.count > 1
        } else { showVariations = false }
    }

    // MARK: deleting versions

    /// The last deleted version, so it can be restored (until something new happens in the design).
    struct DeletedVersion {
        let projectID: String
        let index: Int
        let version: DesignVersion
        let messages: [ChatMessage]
        let variations: [Int]?
    }
    var lastDeletedVersion: DeletedVersion?

    /// Deletes a version (not the only one). Chat links to later versions are renumbered; links to it are removed.
    func deleteVersion(_ i: Int) {
        guard !isGeneratingHere else { return }
        saveDirectEdits()   // keep unsaved edits as their own version first
        guard var p = project, p.versions.indices.contains(i), p.versions.count > 1 else { return }
        p.ensureVersionNumbers()
        lastDeletedVersion = DeletedVersion(projectID: p.id, index: i, version: p.versions[i], messages: p.messages, variations: p.variations)
        let n = p.number(at: i)
        p.versions.remove(at: i)
        p.lastVersionNumber = max(p.lastVersionNumber ?? 0, n)      // never hand this number out again
        // Only links to the deleted version go; every other version keeps its number.
        for m in p.messages.indices where p.messages[m].version == n { p.messages[m].version = nil }
        p.variations = p.variations?.filter { $0 != n }
        if (p.variations?.count ?? 0) < 2 { p.variations = nil; showVariations = false }
        let was = viewing
        persist(p)
        editSelection = nil
        if let was {
            if was == i { show(version: min(i, p.versions.count - 1)) }
            else if was > i { viewing = was - 1 }
        }
    }

    func undoDeleteVersion() {
        guard let d = lastDeletedVersion, var p = projects.first(where: { $0.id == d.projectID }) else { return }
        lastDeletedVersion = nil
        p.versions.insert(d.version, at: min(d.index, p.versions.count))
        p.messages = d.messages
        p.variations = d.variations
        if p.id == selectedID {
            persist(p)
            show(version: min(d.index, p.versions.count - 1))
        } else if let j = projects.firstIndex(where: { $0.id == p.id }) {
            projects[j] = p
            Store.save(p)
        }
    }

    /// Drops the oldest versions beyond the "Keep versions" setting and renumbers chat links. Returns how many were removed.
    @discardableResult
    static func pruneVersions(_ p: inout Project) -> Int {
        let keep = Prefs.keepVersions
        guard keep > 0, p.versions.count > keep else { return 0 }
        let k = p.versions.count - keep
        p.ensureVersionNumbers()
        let removed = Set(p.versions.prefix(k).compactMap(\.number))
        p.versions.removeFirst(k)
        for i in p.messages.indices where p.messages[i].version.map(removed.contains) == true { p.messages[i].version = nil }
        p.variations = p.variations?.filter { !removed.contains($0) }
        return k
    }

    /// Files of the version on screen with unsaved edits.
    var unsavedCode: [String] {
        let prefix = "\(viewing ?? -1)/"
        return codeDrafts.keys.filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }.sorted()
    }

    /// Saves every edited file of the version on screen as one new version ("Manual edit"); the editor stays open.
    func saveCode() {
        guard var p = project else { return }
        let prefix = "\(viewing ?? -1)/"
        let edits = unsavedCode.compactMap { path in codeDrafts[prefix + path].map { (path, $0) } }
            .filter { !($0.1.isEmpty && Workspace.isPage($0.0)) }
        guard !edits.isEmpty else { return }
        let base = viewing.flatMap { p.versions.indices.contains($0) ? p.versions[$0] : nil }
        var pages = base?.pages
        var files = base?.files
        var main = base?.html ?? edits[0].1
        for (path, text) in edits {
            if Workspace.isPage(path) {
                if var pg = pages, let i = pg.firstIndex(where: { $0.name == path }) { pg[i].html = text; pages = pg; main = pg[0].html }
                else { main = text }
            } else if let i = files?.firstIndex(where: { $0.path == path }) {
                files?[i].text = text
            }
        }
        let no = p.addVersion(DesignVersion(html: main, pages: pages, files: files, prompt: "Manual edit", model: nil,
                                            at: Date().timeIntervalSince1970 * 1000,
                                            designSystem: base?.designSystem, designSystemID: base?.designSystemID,
                                            session: base?.session, lane: base?.lane))
        let what = edits.count == 1 ? edits[0].0 : "\(edits.count) files"
        p.messages.append(ChatMessage(role: "note", text: "\(what) edited by hand, saved as version \(no)", version: no, at: Date().timeIntervalSince1970 * 1000))
        Self.pruneVersions(&p)
        persist(p)
        let reopen = openFile?.editPath
        for (path, _) in edits { codeDrafts[prefix + path] = nil }
        let page = currentPage
        show(version: p.versions.count - 1)
        currentPage = page
        if let reopen { openCode(reopen) }
    }

    /// Asks what to do with unsaved code edits before the editor (or the design) is left. false = stay.
    func confirmLeaveCode() -> Bool {
        let files = unsavedCode
        guard !files.isEmpty else { return true }
        let a = NSAlert()
        a.messageText = files.count == 1 ? "Save changes to \(files[0])?" : "Save changes to \(files.count) files?"
        a.informativeText = "Your edits will be lost if you don't save them."
        a.addButton(withTitle: "Save as New Version")
        a.addButton(withTitle: "Don't Save")
        a.addButton(withTitle: "Cancel")
        switch a.runModal() {
        case .alertFirstButtonReturn: saveCode(); return true
        case .alertSecondButtonReturn:
            let prefix = "\(viewing ?? -1)/"
            codeDrafts = codeDrafts.filter { !$0.key.hasPrefix(prefix) }
            return true
        default: return false
        }
    }

    /// The user already agreed to abort running work for this quit, so it isn't asked a second time.
    var quitApproved = false

    /// Before quitting: warns when Claude is still working, an export is running or sync is in progress, because quitting
    /// stops all of that. false = keep the app open.
    func confirmQuitWhileBusy() -> Bool {
        var lines: [String] = []
        var titles: [String] = []

        let working = runs.keys.sorted()
        if !working.isEmpty {
            let names = working.compactMap { id in projects.first(where: { $0.id == id })?.name }
            let list = names.prefix(2).map { "“\($0)”" }.joined(separator: " and ")
            let more = names.count > 2 ? " and \(names.count - 2) more" : ""
            lines.append(working.count == 1
                ? "Claude is still working on \(list.isEmpty ? "a design" : list). That work will be aborted."
                : "Claude is still working on \(working.count) designs (\(list)\(more)). That work will be aborted.")
            titles.append("Claude is still working")
        }
        if !exports.isEmpty {
            lines.append(exports.count == 1 ? "An export is still running and will be cancelled." : "\(exports.count) exports are still running and will be cancelled.")
            titles.append("an export is still running")
        }
        if SyncEngine.shared.syncing {
            lines.append("Sync is still running. It stops now and picks up again the next time you open Design Studio.")
            titles.append("sync is still running")
        }
        guard !lines.isEmpty, !quitApproved else { return true }   // already confirmed (e.g. when the window was closed)

        let a = NSAlert()
        a.alertStyle = .warning
        a.messageText = titles.count == 1 ? titles[0].prefix(1).uppercased() + titles[0].dropFirst() : "Design Studio is still busy"
        a.informativeText = lines.joined(separator: "\n\n")
        a.addButton(withTitle: "Keep Working")                  // default: stay
        let quit = a.addButton(withTitle: "Quit and Abort")
        quit.hasDestructiveAction = true
        guard a.runModal() == .alertSecondButtonReturn else { return false }
        quitApproved = true

        // Stop everything cleanly so no Claude process is left running behind the closed app.
        for run in runs.values { run.runner?.cancel(); run.variationRunners.forEach { $0.cancel() }; run.task?.cancel() }
        return true
    }

    /// Set by the app so the delegate can ask before quitting.
    @MainActor static weak var shared: AppModel?

    // MARK: reviewing Claude's changes

    /// Undoes the chosen hunks of a reply's changes (file → hunks, as the diff showed them): one new version, made from
    /// the version `new`. Like a hand edit, it leaves Claude's conversation behind; Claude is told which files changed.
    @discardableResult
    func revertHunks(_ byFile: [String: [DiffHunk]], in new: DesignVersion) -> Bool {
        guard var p = project, !isGenerating else { error = "Wait until Claude is done, then review the changes."; return false }
        var pages = Workspace.pages(of: new)
        var files = new.files
        var count = 0
        var names: [String] = []
        for (name, hunks) in byFile.sorted(by: { $0.key < $1.key }) where !hunks.isEmpty {
            if let i = pages.firstIndex(where: { $0.name == name }) {
                guard let t = LineDiff.revert(hunks, in: pages[i].html) else { error = "\(name) was edited since, so that change can't be undone cleanly."; return false }
                pages[i].html = t
            } else if let i = files?.firstIndex(where: { $0.path == name }), let text = files?[i].text {
                guard let t = LineDiff.revert(hunks, in: text) else { error = "\(name) was edited since, so that change can't be undone cleanly."; return false }
                files?[i].text = t
            } else { continue }
            count += hunks.count; names.append(name)
        }
        guard count > 0 else { return false }
        let now = Date().timeIntervalSince1970 * 1000
        let what = "\(count) change\(count == 1 ? "" : "s") in " + (names.count == 1 ? names[0] : "\(names.count) files")
        let no = p.addVersion(DesignVersion(html: pages[0].html, pages: new.pages != nil ? pages : nil, files: files, prompt: "Reverted " + what, model: nil, at: now,
                                            designSystem: new.designSystem, designSystemID: new.designSystemID,
                                            session: new.session, lane: new.lane))
        p.messages.append(ChatMessage(role: "note", text: "Reverted \(what), saved as version \(no)", version: no, at: now))
        Self.pruneVersions(&p)
        persist(p)
        show(version: p.versions.count - 1)
        return true
    }

    /// Sends a comment on one change to Claude, with the change quoted: "this heading is too small".
    func commentOnChange(_ comment: String, file: String, hunk: DiffHunk, versionIndex: Int) {
        guard !isGenerating else { return }
        show(version: versionIndex)
        let diff = hunk.lines.map { $0.isEmpty ? " " : $0 }.joined(separator: "\n")
        let prompt = "About your change in \(file) (around line \(hunk.newStart)):\n\n```diff\n\(diff)\n```\n\n\(comment)"
        generate(prompt, display: "On the change in \(file) (line \(hunk.newStart)): \(comment)")
    }

    // MARK: running commands

    struct TerminalRun: Identifiable {
        var id: String
        var step: AgentStep
        var when: String
    }

    /// The commands Claude ran for the design on screen, oldest first (the running request's included).
    var terminalRuns: [TerminalRun] {
        guard let p = project else { return [] }
        var out: [TerminalRun] = []
        func collect(_ steps: [AgentStep], when: String, prefix: String) {
            for s in steps where s.kind == .tool {
                if s.tool == "Bash", s.command != nil { out.append(TerminalRun(id: prefix + s.id, step: s, when: when)) }
                if let kids = s.children { collect(kids, when: when, prefix: prefix + s.id + "/") }
            }
        }
        for m in p.messages where m.role == "assistant" {
            collect(m.steps ?? [], when: Date(timeIntervalSince1970: m.at / 1000).formatted(date: .abbreviated, time: .shortened), prefix: "\(m.at)/")
        }
        if live != nil { collect(liveTranscript.steps, when: "Now", prefix: "live/") }
        return out
    }

    /// Forgets the "Always allow" choices of the design on screen. Returns what was forgotten.
    @discardableResult
    func clearAllowedRules() -> [String] {
        guard var p = project else { return [] }
        let old = p.allowedRules ?? []
        p.allowedRules = nil
        if let i = projects.firstIndex(where: { $0.id == p.id }) { projects[i] = p; Store.save(p) }
        return old
    }

    // MARK: direct edits (tweaks + in-place text)

    /// Edit Text mode: click text in the preview to change it without asking Claude.
    var editingText = false { didSet { if editingText { inspecting = false; measuring = false; commenting = false; if showCode { openFile = nil } } } }
    var showTweaks: Bool = UserDefaults.standard.bool(forKey: "showTweaks") {
        didSet { UserDefaults.standard.set(showTweaks, forKey: "showTweaks") }
    }
    /// Changed tweak values (variable name → new value), applied live in the preview until saved.
    var tweakValues: [String: String] = [:]
    /// Google Fonts picked in font tweaks (variable name → family), loaded live and linked on save.
    var tweakFonts: [String: String] = [:]
    /// Page sources with in-place text edits applied (page file name → HTML).
    var directPages: [String: String] = [:]
    var textEditCount = 0
    /// 3D parts moved with the arrows, not yet saved (page file name → move table as JSON).
    var movedParts: [String: String] = [:]
    /// The rendered HTML the preview's DOM already shows after an in-place edit (so it isn't reloaded).
    var domSyncedHTML: String?

    var hasDirectEdits: Bool { !movedParts.isEmpty || !directPages.isEmpty || !tweakValues.isEmpty || !elementEdits.isEmpty || !clearedSelectors.isEmpty }
    var directEditCount: Int {
        textEditCount + tweakValues.count + movedParts.count
            + elementEdits.values.reduce(0) { $0 + $1.count } + clearedSelectors.values.reduce(0) { $0 + $1.count }
    }

    /// Controls for the page being viewed.
    var tweaks: [Tweak] { currentRawHTML.map(Tweaks.parse) ?? [] }

    /// Permanent number of the version being viewed.
    var currentVersionNumber: Int { project?.number(at: viewing ?? 0) ?? 1 }

    func pageKey(_ v: DesignVersion) -> String { currentPage ?? v.pages?.first?.name ?? "index.html" }

    func setTweak(_ t: Tweak, _ value: String, font: String? = nil) {
        guard !value.isEmpty else { return }
        recordEdit("tweak \(t.name)")
        if value == t.value { tweakValues[t.name] = nil; tweakFonts[t.name] = nil; return }
        tweakValues[t.name] = value
        tweakFonts[t.name] = font
    }

    func resetTweak(_ name: String) {
        recordEdit("reset tweak \(name)")
        tweakValues[name] = nil; tweakFonts[name] = nil
        reloadToken += 1   // the live value was set in the page; reload to get the original back
    }

    /// Applies a text edit made in the preview to the current page's source. False = couldn't place it (the preview reverts).
    func applyTextEdit(old: String, new: String) -> Bool {
        guard let v = currentVersion, !isGeneratingHere else { return false }
        let key = pageKey(v)
        let src = directPages[key] ?? v.html(page: currentPage)
        guard let out = TextPatch.apply(old: old, new: new, in: src) else {
            let message = "Couldn't find that text in the design's source (it may be generated by a script). Select the element and ask Claude to change it instead."
            error = message
            if let id = selectedID {
                let page = currentPage.map { " (page \($0))" } ?? ""
                errorFix = (id, message, "I edited text directly in the preview\(page), but it couldn't be located in the HTML source, probably because a script generates it. Change the text from:\n\n\(old)\n\nto:\n\n\(new)\n\nFind where it comes from (script, data, template) and edit that so the preview shows the new text.")
            }
            return false
        }
        recordEdit("text \(textEditCount)")
        directPages[key] = out
        textEditCount += 1
        domSyncedHTML = currentHTML
        if isEditMode { refreshEditSelection() }
        return true
    }

    func discardDirectEdits() {
        guard hasDirectEdits else { return }
        tweakValues = [:]; tweakFonts = [:]; directPages = [:]; textEditCount = 0; domSyncedHTML = nil
        elementEdits = [:]; clearedSelectors = [:]; movedParts = [:]
        clearEditHistory()
        reloadToken += 1
        refreshEditSelection()
    }

    /// Saves tweaks and text edits as a new version (all pages get the tweak values).
    func saveDirectEdits() {
        guard hasDirectEdits else { return }
        let values = tweakValues, fonts = Array(tweakFonts.values), drafts = directPages, texts = textEditCount
        let labels = tweaks.filter { values[$0.name] != nil }.map(\.label)
        let elements = elementEdits, cleared = clearedSelectors, moves = movedParts
        let styled = Set(elements.values.flatMap(\.keys)).union(cleared.values.flatMap { $0 }).count
        tweakValues = [:]; tweakFonts = [:]; directPages = [:]; textEditCount = 0; domSyncedHTML = nil
        elementEdits = [:]; clearedSelectors = [:]; movedParts = [:]
        clearEditHistory()
        guard var p = project, let i = viewing, p.versions.indices.contains(i) else { return }
        let base = p.versions[i]
        var pages = base.pages ?? [DesignPage(name: "index.html", title: "Home", html: base.html)]
        for k in pages.indices {
            if let d = drafts[pages[k].name] { pages[k].html = d }
            if !values.isEmpty { pages[k].html = Tweaks.write(values, fonts: fonts, into: pages[k].html) }
            let name = pages[k].name
            if let table = moves[name] { pages[k].html = ThreeMoves.write(table, into: pages[k].html) }
            if elements[name] != nil || cleared[name] != nil {
                let rules = Self.mergedRules(saved: ElementCSS.saved(in: pages[k].html), edits: elements[name] ?? [:], cleared: cleared[name] ?? [])
                pages[k].html = ElementCSS.write(rules, into: pages[k].html)
            }
        }
        var parts: [String] = []
        if texts > 0 { parts.append("\(texts) text edit\(texts == 1 ? "" : "s")") }
        if !moves.isEmpty { parts.append("moved parts") }
        if styled > 0 { parts.append("\(styled) element\(styled == 1 ? "" : "s") styled") }
        if !labels.isEmpty { parts.append(labels.prefix(4).joined(separator: ", ") + (labels.count > 4 ? " +\(labels.count - 4)" : "")) }
        else if !values.isEmpty { parts.append("\(values.count) tweak\(values.count == 1 ? "" : "s")") }
        let summary = parts.joined(separator: " · ")
        let no = p.addVersion(DesignVersion(html: pages[0].html, pages: pages.count > 1 ? pages : nil, files: base.files, prompt: "Direct edit: \(summary)", model: nil,
                                            at: Date().timeIntervalSince1970 * 1000,
                                            designSystem: base.designSystem, designSystemID: base.designSystemID,
                                            session: base.session, lane: base.lane))
        p.messages.append(ChatMessage(role: "note", text: "Edited directly (\(summary)), saved as version \(no)",
                                      version: no, at: Date().timeIntervalSince1970 * 1000))
        Self.pruneVersions(&p)
        persist(p)
        let keep = editSelection?.selector
        show(version: p.versions.count - 1)
        if let keep, isEditMode { selectElement(keep) }   // stay on the element being edited
    }

    // MARK: Edit panel (element editing)

    /// The element being edited in the Edit panel.
    var editSelection: ElementSelection? {
        didSet {
            if oldValue?.selector != editSelection?.selector { editScope = nil; editState = "" }
            // Clicking an element while Edit is armed from the selector opens the Edit panel.
            if editSelection != nil, editArmed, leftPanel != .edit { leftPanel = .edit }
        }
    }
    /// What the changes apply to: a selector for all similar elements (nil = this one), a state, phones only.
    var editScope: String?
    var editState = ""
    var editPhoneOnly = false
    var layers: [LayerNode] = []
    /// Name of the component just saved to the library (shown on the Edit panel's button for a moment).
    var savedComponent: String?
    /// The library component open in its own workspace.
    var openComponentID: String? {
        didSet {
            guard let id = openComponentID, let a = assets.asset(id) else { return }
            let chat = assets.fileURL(a).deletingLastPathComponent().appendingPathComponent("chat.json")
            componentSession = componentSessions[id] ?? ComponentSession(chat: chat)
            componentSessions[id] = componentSession
        }
    }
    var componentSession = ComponentSession()
    /// Kept while the app runs, so mode, unsaved changes and undo survive leaving a component.
    @ObservationIgnored private var componentSessions: [String: ComponentSession] = [:]
    /// Library assets saved from elements of designs, by "design|selector".
    var componentAssets: [String: String] = [:]
    var componentKey: String?
    /// The component a save overwrites (nil: it becomes a new one).
    var componentTarget: String?
    /// A save was asked for and not yet answered: replayed old commands must not save again.
    var componentPending = false
    var undoStack: [EditSnapshot] = []
    var redoStack: [EditSnapshot] = []
    @ObservationIgnored var historyScope = ""
    @ObservationIgnored var lastEditTag = ""
    @ObservationIgnored var lastEditAt = Date.distantPast
    /// Pending style changes: page → selector → CSS property → value ("" removes the property).
    var elementEdits: [String: [String: [String: String]]] = [:]
    /// Elements whose saved edits are being reset: page → selectors.
    var clearedSelectors: [String: Set<String>] = [:]
    /// One-off scripts for the preview (run once each, in order).
    var previewCommands: [PreviewCommand] = []
    private var nextCommandID = 0


    func runInPreview(_ js: String) {
        nextCommandID += 1
        previewCommands.append(PreviewCommand(id: nextCommandID, js: js))
        if previewCommands.count > 20 { previewCommands.removeFirst(previewCommands.count - 20) }
    }

    func jsString(_ s: String) -> String {
        (try? JSONSerialization.data(withJSONObject: s, options: .fragmentsAllowed)).flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
    }

    /// Re-reads the selected element from the page (after its styles or text changed).
    func refreshEditSelection() {
        guard let s = editSelection else { return }
        runInPreview("window.__ldsPick && window.__ldsPick(\(jsString(s.selector)))")
    }

    func selectElement(_ selector: String) {
        runInPreview("window.__ldsPick && window.__ldsPick(\(jsString(selector)))")
    }

    /// The page source being edited (with unsaved text edits).
    private var editPageSource: String? {
        guard let v = currentVersion else { return nil }
        return directPages[pageKey(v)] ?? v.html(page: currentPage)
    }

    static func mergedRules(saved: [String: [String: String]], edits: [String: [String: String]], cleared: Set<String>) -> [String: [String: String]] {
        var rules = saved
        for s in cleared { rules[s] = nil }
        for (sel, props) in edits {
            var cur = rules[sel] ?? [:]
            for (p, v) in props { cur[p] = v.isEmpty ? nil : v }
            rules[sel] = cur.isEmpty ? nil : cur
        }
        return rules
    }

    /// The element CSS the preview should show (nil when nothing is pending on this page).
    var liveElementCSS: String? {
        guard let v = currentVersion, let src = editPageSource else { return nil }
        let key = pageKey(v)
        // Also after undoing everything: the page still shows what was undone.
        guard elementEdits[key] != nil || clearedSelectors[key] != nil || canUndoEdit || canRedoEdit else { return nil }
        return ElementCSS.css(Self.mergedRules(saved: ElementCSS.saved(in: src), edits: elementEdits[key] ?? [:], cleared: clearedSelectors[key] ?? []))
    }

    /// Current value of a property of the selected element: pending edit, else what the page renders.
    func elementValue(_ prop: String) -> String {
        guard let s = editSelection, let v = currentVersion, let target = editTargetKey else { return "" }
        if let p = elementEdits[pageKey(v)]?[target]?[prop], !p.isEmpty { return p }
        return s.styles[prop] ?? ""
    }

    /// The selected element's own declarations: saved ones with the pending changes applied.
    var elementOverrides: [String: String] {
        guard let target = editTargetKey, let v = currentVersion, let src = editPageSource else { return [:] }
        let key = pageKey(v)
        return Self.mergedRules(saved: ElementCSS.saved(in: src), edits: elementEdits[key] ?? [:], cleared: clearedSelectors[key] ?? [])[target] ?? [:]
    }

    func setElementStyle(_ props: [String: String]) {
        guard let target = editTargetKey, let v = currentVersion, !isGeneratingHere else { return }
        let key = pageKey(v)
        recordEdit("\(key) \(target) \(props.keys.sorted().joined(separator: ","))")
        var page = elementEdits[key] ?? [:]
        var cur = page[target] ?? [:]
        for (p, val) in props { cur[p] = val }
        page[target] = cur
        elementEdits[key] = page
        refreshEditSelection()   // re-read what the page now renders (e.g. line height after a size change)
    }

    /// Does the selected element have edits (pending, or saved earlier in the page)?
    var selectedElementEdited: Bool {
        guard let target = editTargetKey, let v = currentVersion, let src = editPageSource else { return false }
        let key = pageKey(v)
        if elementEdits[key]?[target] != nil { return true }
        return ElementCSS.saved(in: src)[target] != nil && clearedSelectors[key]?.contains(target) != true
    }

    /// Removes all direct style edits of the selected element (pending and saved).
    func resetSelectedElement() {
        guard let target = editTargetKey, let v = currentVersion, let src = editPageSource else { return }
        let key = pageKey(v)
        recordEdit("reset \(target)")
        elementEdits[key]?[target] = nil
        if elementEdits[key]?.isEmpty == true { elementEdits[key] = nil }
        if ElementCSS.saved(in: src)[target] != nil { clearedSelectors[key, default: []].insert(target) }
        refreshEditSelection()
    }

    /// Replaces the text of the selected (text-only) element.
    func setElementText(_ text: String) {
        guard let s = editSelection, s.leaf else { return }
        let escaped = text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
        guard escaped != s.inner, applyTextEdit(old: s.inner, new: escaped) else { return }
        runInPreview("window.__ldsSetInner && window.__ldsSetInner(\(jsString(s.selector)), \(jsString(escaped)))")
        refreshEditSelection()
    }

    /// Asks Claude to change the selected element; the reply shows in the chat.
    func askClaudeAboutSelection(_ prompt: String) {
        guard let s = editSelection, !prompt.isEmpty else { return }
        selection = s
        leftPanel = .chat
        editSelection = nil
        generate(prompt)
    }

    // MARK: Page controls (background)

    /// The design whose page controls Claude is adding right now.
    var addingControlsID: String?

    /// Asks Claude, with a dedicated prompt and without a chat message, to add @tweak page controls,
    /// then saves the result as a new version.
    func addPageControls(wishes: String? = nil) {
        saveDirectEdits()
        guard let p = project, let i = viewing, p.versions.indices.contains(i), addingControlsID == nil, !isGeneratingHere else { return }
        let base = p.versions[i], pid = p.id, page = currentPage, countAtStart = p.versions.count
        addingControlsID = pid
        Task { [weak self] in
            guard let self else { return }
            var text = ""
            var failure: String?
            do {
                for try await ev in ClaudeRunner().runBackground(system: Prompting.tweakControlsSystem, model: BackgroundModel.balanced, effort: "medium",
                                                       content: [["type": "text", "text": Prompting.tweakControlsRequest(base, wishes: wishes)]]) {
                    switch ev {
                    case .text(let t): text += t
                    case .usage(let u): record(u)
                    default: break
                    }
                }
            } catch {
                failure = error.localizedDescription
            }
            addingControlsID = nil
            guard var p = projects.first(where: { $0.id == pid }) else { return }
            guard p.versions.count == countAtStart else {
                self.error = "The design changed while page controls were being added. Try again."
                return
            }
            if let failure { self.error = "Couldn't add page controls: \(failure)"; return }
            do {
                guard let r = try Prompting.result(from: text, base: base, currentPage: page) else {
                    self.error = "Claude didn't return any page controls. Try again."
                    return
                }
                let label = wishes.map { "Page controls: " + String($0.prefix(60)) } ?? "Page controls added"
                let no = p.addVersion(DesignVersion(html: r.html, pages: r.pages, files: base.files, prompt: label, model: BackgroundModel.balanced,
                                                    at: Date().timeIntervalSince1970 * 1000,
                                                    designSystem: base.designSystem, designSystemID: base.designSystemID,
                                                    session: base.session, lane: base.lane))
                p.messages.append(ChatMessage(role: "note", text: (wishes.map { "Page controls (\($0))" } ?? "Added page controls") + ", saved as version \(no)",
                                              version: no, at: Date().timeIntervalSince1970 * 1000))
                Self.pruneVersions(&p)
                if selectedID == pid {
                    project = p
                    Store.save(p)
                    show(version: p.versions.count - 1)
                } else if let j = projects.firstIndex(where: { $0.id == pid }) {
                    projects[j] = p
                    Store.save(p)
                }
            } catch {
                self.error = "Couldn't apply the page controls: \(error.localizedDescription)"
            }
        }
    }

    // MARK: usage

    private func record(_ u: UsageRecord) {
        usage.append(u)
        UsageStore.save(usage)
    }

    func tokens(since: Date) -> (total: Int, output: Int, requests: Int) {
        let t = since.timeIntervalSince1970
        let rs = usage.filter { $0.at >= t }
        return (rs.reduce(0) { $0 + $1.total }, rs.reduce(0) { $0 + $1.output }, rs.count)
    }

    /// Average tokens (and seconds, where recorded) per request since a date.
    func averagePerRequest(since: Date) -> (tokens: Int, seconds: Double?) {
        let rs = usage.filter { $0.at >= since.timeIntervalSince1970 }
        guard !rs.isEmpty else { return (0, nil) }
        let timed = rs.compactMap(\.durationMs)
        return (rs.reduce(0) { $0 + $1.total } / rs.count, timed.isEmpty ? nil : timed.reduce(0, +) / Double(timed.count) / 1000)
    }

    /// Asks Claude Code for a tiny reply just to read the current plan limits (costs a handful of Haiku tokens).
    func refreshLimits() {
        Task { await refreshLimitsNow() }
    }

    /// Checks the plan limits now (a tiny Haiku request) and waits for the answer.
    func refreshLimitsNow() async {
        guard !refreshingLimits else { return }
        refreshingLimits = true
        let stream = ClaudeRunner().runBackground(system: "Reply with OK.", model: BackgroundModel.fast, effort: "low",
                                        content: [["type": "text", "text": "ok"]])
        do {
            for try await ev in stream {
                if case .limits(let l) = ev { limits = l; UsageStore.save(l) }
                if case .usage(let u) = ev { record(u) }
            }
        } catch {}
        refreshingLimits = false
    }

    // MARK: attachments

    /// Images dropped on a prompt field (files or raw image data) become attachments.
    func handleImageDrop(_ providers: [NSItemProvider]) -> Bool {
        for p in providers {
            if p.canLoadObject(ofClass: URL.self) {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    if let url { Task { @MainActor in self.addImage(url: url) } }
                }
            } else {
                p.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    if let data { Task { @MainActor in self.addImage(data: data, name: "Dropped image") } }
                }
            }
        }
        return true
    }

    func pickImages() { pickFiles() }

    /// + → Upload files: images, PDFs, 3D models and text/code files.
    func pickFiles() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, .pdf, .text, .sourceCode, .html, .json, .svg, .commaSeparatedText, .xml, .yaml]
            + ModelImport.extensions.sorted().compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK { panel.urls.forEach(addImage(url:)) }
    }

    /// + → Local folder: start from a project on this Mac.
    func pickCodebaseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false
        panel.prompt = "Use Folder"
        panel.message = "Choose the app's project folder"
        if panel.runModal() == .OK, let u = panel.urls.first { pendingCodebase = u.path }
    }

    /// Adds any supported file: images are normalised, PDFs and text files are sent as they are.
    func addImage(url: URL) {
        attachError = nil
        let name = url.lastPathComponent
        guard let data = try? Data(contentsOf: url) else { attachError = "Couldn't read \(name)."; return }
        let ext = url.pathExtension.lowercased()
        if ModelImport.extensions.contains(ext) {   // before the image check: NSImage opens some model files
            guard data.count <= ModelImport.maxSize else {
                let size = ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
                attachError = "\(name) is \(size). 3D models can be up to 100 MB."
                return
            }
            let a = Attachment(name: name, mediaType: "model/" + ext, data: data, loading: true)
            attachments.append(a)
            Task {
                var done = await ModelImport.describe(a)
                done.loading = false
                if done.preview == nil { attachError = "\(name) couldn't be previewed. Is it a complete 3D file?" }
                if let i = attachments.firstIndex(where: { $0.id == a.id }) { attachments[i] = done }
            }
            return
        }
        let type = UTType(filenameExtension: ext)
        let isSVG = type?.conforms(to: .svg) == true, isPDF = type?.conforms(to: .pdf) == true
        if !isSVG && !isPDF && (type?.conforms(to: .image) == true || NSImage(data: data) != nil) {
            addImage(data: data, name: url.lastPathComponent); return
        }
        if isPDF {
            guard data.count < 25_000_000 else { attachError = "\(name) is too large (PDFs up to 25 MB)."; return }
            attachments.append(Attachment(name: url.lastPathComponent, mediaType: "application/pdf", data: data)); return
        }
        guard String(data: data, encoding: .utf8) != nil else { attachError = "\(name) isn't an image, PDF, 3D model or text file."; return }
        guard data.count < 400_000 else { attachError = "\(name) is too large (text files up to 400 KB)."; return }
        attachments.append(Attachment(name: url.lastPathComponent, mediaType: "text/plain", data: data))
    }

    func addImage(data: Data, name: String) {
        if let a = Self.makeAttachment(data: data, name: name) { attachments.append(a) }
    }

    /// Normalises any image to PNG/JPEG under ~4 MB and at most 2000px, ready to send to Claude.
    static func makeAttachment(data: Data, name: String) -> Attachment? {
        guard let img = NSImage(data: data), let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        let maxSide = CGFloat(max(rep.pixelsWide, rep.pixelsHigh))
        var out = rep
        if maxSide > 2000 {
            let s = 2000 / maxSide
            let w = Int(CGFloat(rep.pixelsWide) * s), h = Int(CGFloat(rep.pixelsHigh) * s)
            if let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) {
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
                rep.draw(in: NSRect(x: 0, y: 0, width: w, height: h))
                NSGraphicsContext.restoreGraphicsState()
                out = r
            }
        }
        if let png = out.representation(using: .png, properties: [:]), png.count < 3_500_000 {
            return Attachment(name: name, mediaType: "image/png", data: png)
        } else if let jpg = out.representation(using: .jpeg, properties: [.compressionFactor: 0.82]) {
            return Attachment(name: name, mediaType: "image/jpeg", data: jpg)
        }
        return nil
    }

    // MARK: decks

    func goToSlide(_ i: Int) {
        let count = deckSlides.count
        guard isDeck, count == 0 || (0..<count).contains(i) else { return }
        deckSlide = i
    }

    /// Plays the deck full screen from the slide on screen (or the first).
    func presentDeck(fromStart: Bool = false) {
        saveDirectEdits()
        guard isDeck, let html = currentRenderedHTML else { return }
        commenting = false; inspecting = false; measuring = false; editingText = false
        let pid = selectedID
        Presenter.start(html: html, at: fromStart ? 0 : deckSlide, design: pid) { [weak self] last in
            guard let self, self.selectedID == pid else { return }
            self.goToSlide(last)
        }
    }

    // MARK: export

    /// Writes a version (pages rendered, every other file as it is) into a folder.
    private func writePages(_ v: DesignVersion, to dir: URL) {
        // A browser won't load a 3D model from a file next to the page, so those pages carry it inside.
        let inline = (v.files ?? []).contains { ModelImport.isModel($0.path) }
        Workspace.export(v, to: dir) { systems.render(inline ? v.standalone($0) : $0, systemID: v.renderSystemID) }
    }

    /// The design as a file on disk (every page and asset written next to it), for the browser and the in-app window.
    func shareableFileURL() -> URL? {
        saveDirectEdits()
        guard let html = shareableHTML else { return nil }
        let tmp = FileManager.default.temporaryDirectory
        if let v = currentVersion, v.isMultiPage || !(v.files ?? []).isEmpty {
            let dir = tmp.appendingPathComponent("design-\(selectedID ?? "x")-v\(currentVersionNumber)")
            writePages(v, to: dir)
            return dir.appendingPathComponent(currentPage ?? v.pages?.first?.name ?? "index.html")
        }
        let url = tmp.appendingPathComponent("design-\(selectedID ?? "x")-v\(currentVersionNumber).html")
        try? html.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    func openInBrowser() {
        if let url = shareableFileURL() { NSWorkspace.shared.open(url) }
    }

    /// The design in a window of its own inside the app; `fullscreen` takes that window full screen.
    func openInWindow(fullscreen: Bool = false, size: PreviewSize = .standard) {
        saveDirectEdits()
        guard let p = project, currentHTML != nil else { return }
        let pid = p.id
        PreviewWindow.open(title: p.name, fullscreen: fullscreen, size: size, design: pid) { [weak self] page in self?.presentedHTML(pid, page: page) }
    }

    /// What a presentation window shows: what the canvas does while the design is open, else its newest state.
    func presentedHTML(_ pid: String, page: String?) -> String? {
        guard let p = projects.first(where: { $0.id == pid }) else { return nil }
        if selectedID == pid, page == nil { return shareableHTML }
        let v = selectedID == pid ? currentVersion : p.versions.last
        let html: String
        if page == nil, let run = runs[pid], let live = run.livePreview, !live.isEmpty {
            html = systems.render(live, systemID: run.systemID)
        } else if let v {
            html = systems.render(v.standalone(page.map { v.html(page: $0) } ?? v.html), systemID: v.renderSystemID)
        } else { return nil }
        return p.isDeck ? Deck.wrap(html) : p.isMotion ? Motion.wrap(html, mode: .player(native: false)) : html
    }

    /// Screen-based designs (prototypes, wireframes) can be shown at a device size; decks, documents and motion have a fixed canvas.
    var supportsDeviceWindows: Bool { !isDeck && !isPrint && !isMotion }

    /// Presents the design: a deck runs its own full-screen slideshow, anything else goes full screen in a window.
    func presentFullscreen() {
        if isDeck { presentDeck() } else { openInWindow(fullscreen: true) }
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

/// Runs blocking work off the main thread. Cancelling the caller cancels the work too
/// (code inside can check `Task.isCancelled`, e.g. to stop a git clone).
func runCancellable<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
    let t = Task.detached { try work() }
    return try await withTaskCancellationHandler { try await t.value } onCancel: { t.cancel() }
}
