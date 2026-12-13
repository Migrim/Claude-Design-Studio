import SwiftUI

// MARK: - 3D view modes

/// How a real Three.js object is drawn in the preview. Only the preview: the design and its exports stay as they are.
enum ThreeView: String, CaseIterable {
    case material, wireShaded, wire, clay, chrome, xray, uv, depth, normals

    var label: String {
        switch self {
        case .material: "Material"
        case .wireShaded: "Shaded Wire"
        case .wire: "Wireframe"
        case .clay: "Clay"
        case .chrome: "Chrome"
        case .xray: "X-Ray"
        case .uv: "UV Check"
        case .depth: "Depth"
        case .normals: "Normals"
        }
    }

    var symbol: String {
        switch self {
        case .material: "cube.fill"
        case .wireShaded: "grid"
        case .wire: "cube.transparent"
        case .clay: "cube"
        case .chrome: "circle.lefthalf.filled"
        case .xray: "eye"
        case .uv: "checkerboard.rectangle"
        case .depth: "square.stack.3d.down.right"
        case .normals: "paintpalette"
        }
    }
}

/// The studio stage's backdrop.
enum ThreeBackdrop: String, CaseIterable {
    case dark, light, gradient
    var label: String { rawValue.capitalized }
}

/// Stage and lens choices for one design's 3D preview.
struct ThreeLook: Equatable {
    var backdrop = ThreeBackdrop.dark
    var grid = true
    var shadow = true
    var fov: Double?   // nil: the page's own lens
}

/// A camera move the preview can make: looks at the object from that side, framed to fit.
enum ThreeCamera: String, CaseIterable {
    case iso, front, right, back, left, top, frame
    var label: String {
        switch self {
        case .iso: "Perspective"; case .front: "Front"; case .right: "Right"; case .back: "Back"
        case .left: "Left"; case .top: "Top"; case .frame: "Fit"
        }
    }
    var symbol: String {
        switch self {
        case .iso: "cube"; case .front: "square.fill.on.square"; case .right: "arrow.right.square"; case .back: "arrow.uturn.backward.square"
        case .left: "arrow.left.square"; case .top: "arrow.up.square"; case .frame: "arrow.up.left.and.arrow.down.right"
        }
    }
}

/// What the 3D object on the canvas is made of.
struct ThreeStats: Equatable {
    var triangles = 0, vertices = 0, objects = 0, materials = 0
    var size: [Double] = []   // width, height, depth in scene units (metres)
    var blocked = 0           // parts a model file can't hold

    var sizeLabel: String? {
        guard size.count == 3, let big = size.max(), big > 0 else { return nil }
        let cm = big < 1
        return size.map { String(format: "%.3g", cm ? $0 * 100 : $0) }.joined(separator: " × ") + (cm ? " cm" : " m")
    }

    var warnings: [String] {
        var out: [String] = []
        if triangles > 200_000 { out.append("Heavy for web and AR") }
        if blocked > 0 { out.append("\(blocked) part\(blocked == 1 ? "" : "s") won't export") }
        return out
    }

    static func short(_ n: Int) -> String {
        n < 1000 ? "\(n)" : n < 1_000_000 ? String(format: "%.1fk", Double(n) / 1000) : String(format: "%.1fM", Double(n) / 1_000_000)
    }
}

/// One object of the model, found by its position in the scene.
struct ThreePart: Identifiable, Equatable {
    var id: String
    var name: String
    var depth: Int
    var info: String
}

/// What the preview reports about the 3D scene, and what is hidden or picked in it.
struct ThreeScene {
    var stats: ThreeStats?
    var parts: [ThreePart] = []
    var hidden: Set<String> = []
    var solo: String?
    var picked: [ThreePart] = []
    var animated = false
    var length = 5.0
    var seek: Double?
    var rig = ThreeRig()
}

/// What the preview reports about the model's animation clips and skeleton.
struct ThreeRig: Equatable {
    struct Clip: Identifiable, Equatable { var id: String, name: String, duration: Double }
    struct Bone: Identifiable, Equatable { var id: String, name: String, depth: Int }
    var clips: [Clip] = []
    var bones: [Bone] = []
    var rigged = false      // the preview's own spine rig is on the model
    var keys: [Double] = []
    var playing = false
}

/// The user's choices for clips, skeleton, poses and keyframes (one set per design while the app runs).
struct ThreeRigUI: Equatable {
    var clip: String?                       // nil: the page's own animation
    var speed = 1.0
    var showBones = false
    var bone: String?
    var pose: [String: [Double]] = [:]      // bone → degrees around x, y, z
    var keyTime = 0.0
    var length = 2.0
    var cmd = ("", 0.0, 0)                  // one-shot: name, time, counter
    static func == (a: ThreeRigUI, b: ThreeRigUI) -> Bool {
        a.clip == b.clip && a.speed == b.speed && a.showBones == b.showBones && a.bone == b.bone && a.pose == b.pose
            && a.keyTime == b.keyTime && a.length == b.length && a.cmd.0 == b.cmd.0 && a.cmd.2 == b.cmd.2
    }
}

extension AppModel {
    /// Messages from the 3D preview.
    func handle3D(_ d: [String: Any]) {
        func n(_ k: String) -> Int { (d[k] as? NSNumber)?.intValue ?? 0 }
        func f(_ k: String) -> Double { (d[k] as? NSNumber)?.doubleValue ?? 0 }
        switch d["kind"] as? String {
        case "stats":
            three.stats = ThreeStats(triangles: n("triangles"), vertices: n("vertices"), objects: n("objects"), materials: n("materials"),
                                     size: (d["size"] as? [NSNumber])?.map(\.doubleValue) ?? [], blocked: n("blocked"))
            let parts = (d["parts"] as? [[String: Any]] ?? []).map {
                ThreePart(id: $0["id"] as? String ?? "", name: $0["name"] as? String ?? "Part",
                          depth: ($0["depth"] as? NSNumber)?.intValue ?? 0, info: $0["info"] as? String ?? "")
            }
            if parts.map(\.id) != three.parts.map(\.id) { three.hidden = []; three.solo = nil; three.picked = [] }
            three.parts = parts
        case "rig":
            let clips = (d["clips"] as? [[String: Any]] ?? []).map {
                ThreeRig.Clip(id: $0["id"] as? String ?? "", name: $0["name"] as? String ?? "Clip", duration: ($0["duration"] as? NSNumber)?.doubleValue ?? 0)
            }
            let bones = (d["bones"] as? [[String: Any]] ?? []).map {
                ThreeRig.Bone(id: $0["id"] as? String ?? "", name: $0["name"] as? String ?? "Bone", depth: ($0["depth"] as? NSNumber)?.intValue ?? 0)
            }
            let rig = ThreeRig(clips: clips, bones: bones, rigged: d["rigged"] as? Bool ?? false,
                               keys: (d["keys"] as? [NSNumber])?.map(\.doubleValue) ?? [], playing: d["playing"] as? Bool ?? false)
            if three.rig != rig { three.rig = rig }
            if !bones.contains(where: { $0.id == threeRigUI.bone }) && threeRigUI.bone != nil { threeRigUI.bone = nil }
        case "time":
            // The clock ticks apart from `three`, so only the timeline redraws with it.
            let animated = d["animated"] as? Bool ?? false, length = max(1, f("length"))
            if three.animated != animated { three.animated = animated; if !animated { three.seek = nil } }
            if three.length != length { three.length = length }
            threeTime = f("time")
        case "moved":
            guard !isGeneratingHere, let v = currentVersion,
                  let data = try? JSONSerialization.data(withJSONObject: d["moves"] ?? [String: Any](), options: .sortedKeys),
                  let table = String(data: data, encoding: .utf8) else { return }
            movedParts[pageKey(v)] = table
        case "pick":
            let add = d["add"] as? Bool ?? false
            let name = d["name"] as? String ?? "Part", info = d["info"] as? String ?? ""
            if commenting {
                // Like clicking an element: the first click elsewhere closes an open comment box.
                if commentDraft != nil { closeCommentDraft() }
                else if let id = d["id"] as? String {
                    three.picked = [ThreePart(id: id, name: name, depth: 0, info: info)]
                    commentDraft = CommentDraft(selection: ElementSelection(selector: "3d:" + id, html: info, tag: "part", label: name),
                                                point: CGPoint(x: f("x"), y: f("y")))
                }
            } else if let id = d["id"] as? String {
                pickPart(id, name: name, info: info, add: add)
                inspecting = false
            } else if !add, selection?.tag == "part" { selection = nil }
        default: break
        }
    }

    /// Picked parts go with the next message, like a selected element. `add` (⌘ or ⇧ click) adds to or takes from them.
    func pickPart(_ id: String, name: String, info: String, add: Bool = false) {
        let part = ThreePart(id: id, name: name, depth: 0, info: info)
        if add, selection?.tag == "part" {
            if let i = three.picked.firstIndex(where: { $0.id == id }) { three.picked.remove(at: i) } else { three.picked.append(part) }
        } else {
            three.picked = [part]
        }
        guard let first = three.picked.first else { selection = nil; return }
        let one = three.picked.count == 1
        selection = ElementSelection(selector: one ? first.name : three.picked.map(\.name).joined(separator: ", "),
                                     html: three.picked.map(\.info).joined(separator: "\n"), tag: "part",
                                     label: one ? first.name : "\(three.picked.count) parts")
    }

    /// The loop length the user chose for this design (else the design's own).
    var threeLength: Double? {
        get { threeLengths[selectedID ?? ""] }
        set { threeLengths[selectedID ?? ""] = newValue }
    }

    func playThree(_ on: Bool) {
        if on { three.seek = nil }
        threeAnimate = on
    }

    /// Parts, loop length, scrubbing and picking, as the preview takes them.
    var threeScript: String {
        func json(_ o: Any) -> String {
            (try? JSONSerialization.data(withJSONObject: o, options: .fragmentsAllowed)).flatMap { String(data: $0, encoding: .utf8) } ?? "null"
        }
        // The part to outline: the one being commented on, the focused comment's, or the selected one.
        let focused = commentPins.first { $0.active && $0.selector.hasPrefix("3d:") }.map { String($0.selector.dropFirst(3)) }
        let ids = three.picked.map(\.id)
        let picked = commentDraft?.selection.tag == "part" ? ids : focused.map { [$0] } ?? (selection?.tag == "part" ? ids : [])
        let movable = selection?.tag == "part" && !commenting && commentDraft == nil && focused == nil && !isGeneratingHere
        let picking = !(editingText || measuring || isEditMode || pickingExport && inspecting)
        let pins: [[String: Any]] = commentPins.filter { $0.selector.hasPrefix("3d:") }
            .map { ["id": $0.id, "n": $0.n, "part": String($0.selector.dropFirst(3)), "text": $0.text, "active": $0.active] }
        let ui = threeRigUI
        let moves = currentVersion.flatMap { movedParts[pageKey($0)] }
        return (moves.map { "window.__ds3dMoves && window.__ds3dMoves(\($0));" } ?? "")
            + "window.__ds3dParts && window.__ds3dParts(\(json(Array(three.hidden).sorted())), \(json(three.solo as Any? ?? NSNull())), \(json(picked)), \(picking), \(movable));"
            + "window.__ds3dPins && window.__ds3dPins(\(json(pins)));"
            + "window.__ds3dLook && window.__ds3dLook(\(json(["backdrop": threeLook.backdrop.rawValue, "grid": threeLook.grid, "shadow": threeLook.shadow]))); "
            + "window.__ds3dCam && window.__ds3dCam(\(threeLook.fov.map { "\($0)" } ?? "null"), \(json(threeCameraCmd.0.rawValue)), \(threeCameraCmd.1));"
            + "window.__ds3dRig && window.__ds3dRig(\(json(["clip": ui.clip as Any? ?? NSNull(), "speed": ui.speed, "show": ui.showBones, "bone": ui.bone as Any? ?? NSNull(), "pose": ui.pose, "cmd": ui.cmd.0, "t": ui.cmd.1, "len": ui.length, "n": ui.cmd.2])));"
            + "window.__ds3dTime && window.__ds3dTime(\(threeLength.map { "\($0)" } ?? "null"), \(three.seek.map { "\($0)" } ?? "null"));"
    }
}

/// Play, scrub and loop length: only for models that move.
struct ThreeTimeline: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let length = model.threeLength ?? model.three.length
        HStack(spacing: 10) {
            Button { model.playThree(!model.threeAnimate) } label: {
                Image(systemName: model.threeAnimate ? "pause.fill" : "play.fill").frame(width: 16)
            }
            .buttonStyle(.plain)
            .help(model.threeAnimate ? "Pause" : "Play")
            Slider(value: Binding(get: { min(model.three.seek ?? model.threeTime, length) },
                                  set: { model.threeAnimate = false; model.three.seek = min($0, length - 0.01) }),
                   in: 0...length)
                .controlSize(.small)
            Text(String(format: "%.1f s", model.three.seek ?? model.threeTime)).monospacedDigit().frame(width: 40, alignment: .trailing)
            Menu("\(String(format: "%g", length)) s loop") {
                ForEach([1.0, 2, 3, 5, 8, 10, 15, 20, 30], id: \.self) { s in
                    Button("\(Int(s)) s") { model.three.seek = nil; model.threeLength = s }
                }
            }
            .menuStyle(.borderlessButton).fixedSize()
            .help("Loop length, also used for export")
        }
        .font(.system(size: 12))
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(.regularMaterial, in: Capsule())
        .frame(maxWidth: 440)
        .padding(.horizontal, 16)
    }
}

/// The one 3D button of the toolbar: view, playback, what the model is made of, and Blender.
struct ThreeMenu: View {
    @Environment(AppModel.self) private var model
    @State private var open = false
    @State private var showsParts = false
    @State private var showsCamera = false
    @State private var showsRig = false

    var body: some View {
        @Bindable var model = model
        Button { open.toggle() } label: {
            HStack(spacing: 7) {
                Image(systemName: model.threeView.symbol).font(.system(size: 14)).foregroundStyle(Color.appAccent)
                // Sized for the longest count, so the button keeps its width while loading and between models.
                Text("999.9k tris").hidden()
                    .overlay {
                        Text(model.three.stats.map { "\(ThreeStats.short($0.triangles)) tris" } ?? "Loading…")
                            .foregroundStyle(model.three.stats == nil ? .secondary : .primary)
                            .fixedSize()
                    }
                    .font(.system(size: 12, weight: .medium)).monospacedDigit()
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 13).frame(height: 34)
            .background {
                if #available(macOS 26.0, *) { Color.clear.glassEffect(.regular, in: Capsule()) }
                else { Capsule().fill(Color.primary.opacity(0.08)) }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("3D view")
        .accessibilityLabel("3D view")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            Group { if showsParts { parts } else if showsCamera { camera } else if showsRig { rigPage } else { content } }
                .font(.system(size: 13))
                .padding(8)
                .frame(width: showsParts ? 270 : 264)
        }
        .onChange(of: open) { _, o in if o { showsParts = false; showsCamera = false; showsRig = false } }
    }

    private var parts: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Button { showsParts = false } label: { Label("Parts", systemImage: "chevron.left").fontWeight(.semibold) }
                    .buttonStyle(.plain)
                Spacer()
                if !model.three.hidden.isEmpty || model.three.solo != nil {
                    Button("Show all") { model.three.hidden = []; model.three.solo = nil }.buttonStyle(.link)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
            ScrollView {
                LazyVStack(spacing: 0) { ForEach(model.three.parts) { partRow($0) } }
            }
            .frame(height: min(CGFloat(model.three.parts.count) * 26, 320))
        }
    }

    private func partRow(_ p: ThreePart) -> some View {
        let hidden = model.three.hidden.contains(p.id), solo = model.three.solo == p.id
        let picked = model.selection?.tag == "part" && model.three.picked.contains { $0.id == p.id }
        func icon(_ symbol: String, _ help: String, on: Bool = false, _ action: @escaping () -> Void) -> some View {
            Button(action: action) { Image(systemName: symbol).font(.system(size: 11)).frame(width: 18, height: 22) }
                .buttonStyle(.plain).foregroundStyle(on ? Color.appAccent : Color.secondary)
                .help(help).accessibilityLabel(help)
        }
        return HStack(spacing: 2) {
            Button {
                model.pickPart(p.id, name: p.name, info: p.info, add: !NSEvent.modifierFlags.isDisjoint(with: [.command, .shift]))
            } label: {
                Text(p.name).lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(picked ? Color.appAccent : hidden ? Color.secondary : Color.primary)
                    .padding(.leading, CGFloat(min(p.depth, 6)) * 12)
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            icon("pencil", "Rename") {
                model.pickPart(p.id, name: p.name, info: p.info)
                model.draft = "Rename this part to "
                open = false
            }
            icon("scope", "Show only this", on: solo) { model.three.solo = solo ? nil : p.id }
            icon(hidden ? "eye.slash" : "eye", hidden ? "Show" : "Hide") {
                if hidden { model.three.hidden.remove(p.id) } else { model.three.hidden.insert(p.id) }
            }
        }
        .padding(.horizontal, 8).frame(height: 26)
    }

    private var content: some View {
        @Bindable var model = model
        return VStack(alignment: .leading, spacing: 2) {
            header("View")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                ForEach(ThreeView.allCases, id: \.self) { v in viewTile(v) }
            }
            .padding(.horizontal, 4).padding(.bottom, 2)
            Button { showsRig = true } label: {
                row("figure.walk.motion", "Animation & Rig") { Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary) }
            }
            .buttonStyle(.plain)
            Button { showsCamera = true } label: {
                row("camera.aperture", "Camera & Stage") { Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary) }
            }
            .buttonStyle(.plain)
            Divider().padding(.vertical, 4)
            header("Playback")
            toggle("rotate.3d", "Rotate", $model.threeSpin)
            if model.three.animated {
                toggle("play", "Animation", Binding(get: { model.threeAnimate }, set: { model.playThree($0) }))
            }
            if let s = model.three.stats {
                Divider().padding(.vertical, 4)
                header("Model")
                stat("Triangles", s.triangles); stat("Vertices", s.vertices); stat("Objects", s.objects); stat("Materials", s.materials)
                if let size = s.sizeLabel {
                    HStack { Text("Size").foregroundStyle(.secondary); Spacer(); Text(size).monospacedDigit() }
                        .padding(.horizontal, 8).padding(.vertical, 2)
                }
                ForEach(s.warnings, id: \.self) { w in
                    Label(w, systemImage: "exclamationmark.triangle").font(.system(size: 12)).foregroundStyle(.orange)
                        .padding(.horizontal, 8).padding(.vertical, 2)
                }
                if !model.three.parts.isEmpty {
                    Button { showsParts = true } label: {
                        row("list.bullet.indent", "Parts") { Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary) }
                    }
                    .buttonStyle(.plain)
                }
            }
            if Blender.app != nil {
                Divider().padding(.vertical, 4)
                Button { open = false; DispatchQueue.main.async { model.export(.blender) } } label: {
                    HStack(spacing: 8) {
                        Blender.icon.frame(width: 18, height: 18)
                        Text("Open in Blender")
                        Spacer()
                    }
                    .padding(.horizontal, 8).padding(.vertical, 5).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(model.exporting != nil)
            }
        }
    }

    /// Animation clips, the skeleton, bone poses and keyframes.
    private var rigPage: some View {
        @Bindable var model = model
        let rig = model.three.rig, ui = model.threeRigUI
        func set(_ edit: (inout ThreeRigUI) -> Void) { var u = model.threeRigUI; edit(&u); model.threeRigUI = u }
        return ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Button { showsRig = false } label: { Label("Animation & Rig", systemImage: "chevron.left").fontWeight(.semibold) }
                        .buttonStyle(.plain)
                    Spacer()
                }
                .padding(.horizontal, 8).padding(.vertical, 4)

                header("Animation")
                clipRow("Page's own", on: ui.clip == nil && !rig.playing) { set { $0.clip = nil }; model.threeRig("stop") }
                ForEach(rig.clips) { c in
                    clipRow(c.name, detail: String(format: "%.1fs", c.duration), on: ui.clip == c.id && !rig.playing) {
                        set { $0.clip = c.id }; model.threeRig("stop"); model.playThree(true)
                    }
                }
                if rig.clips.isEmpty {
                    Text("This model has no animation clips.").font(.system(size: 12)).foregroundStyle(.secondary)
                        .padding(.horizontal, 8).padding(.vertical, 2)
                }
                row("speedometer", "Speed") {
                    Picker("Speed", selection: Binding(get: { ui.speed }, set: { v in set { $0.speed = v } })) {
                        ForEach([0.25, 0.5, 1.0, 1.5, 2.0], id: \.self) { Text($0 == 1 ? "1×" : "\($0.formatted())×").tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }

                Divider().padding(.vertical, 4)
                header("Skeleton")
                if rig.bones.isEmpty {
                    Text("This model has no bones. Add a simple spine rig to bend and animate it.")
                        .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 8).padding(.vertical, 2)
                    Button { model.threeRig("rig") } label: { row("figure.arms.open", "Add Spine Rig") { EmptyView() } }
                        .buttonStyle(.plain)
                } else {
                    toggle("point.3.connected.trianglepath.dotted", "Show bones", Binding(get: { ui.showBones }, set: { v in set { $0.showBones = v } }))
                    if rig.rigged {
                        Button { model.threeRig("unrig") } label: { row("trash", "Remove Rig") { EmptyView() } }.buttonStyle(.plain)
                    }
                    ScrollView {
                        LazyVStack(spacing: 0) { ForEach(rig.bones) { b in boneRow(b, ui: ui, set: set) } }
                    }
                    .frame(height: min(CGFloat(rig.bones.count) * 24, 150))
                    if let id = ui.bone, rig.bones.contains(where: { $0.id == id }) {
                        let d = ui.pose[id] ?? [0, 0, 0]
                        VStack(spacing: 2) {
                            ForEach(0..<3, id: \.self) { k in
                                HStack(spacing: 8) {
                                    Text(["X", "Y", "Z"][k]).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).frame(width: 12)
                                    Slider(value: Binding(get: { d[k] }, set: { v in
                                        set { var p = $0.pose[id] ?? [0, 0, 0]; p[k] = v.rounded(); $0.pose[id] = p }
                                    }), in: -120...120).controlSize(.small)
                                    Text("\(Int(d[k]))°").font(.system(size: 11)).monospacedDigit().frame(width: 36, alignment: .trailing)
                                }
                            }
                            HStack {
                                Spacer()
                                Button("Reset pose") { set { $0.pose = [:] } }.buttonStyle(.link).font(.system(size: 12))
                            }
                        }
                        .padding(.horizontal, 8).padding(.vertical, 4)
                    }

                    Divider().padding(.vertical, 4)
                    header("Keyframes")
                    VStack(spacing: 2) {
                        HStack {
                            Text("Time").foregroundStyle(.secondary)
                            Spacer()
                            Text(String(format: "%.1fs of %.0fs", ui.keyTime, ui.length)).monospacedDigit()
                        }
                        Slider(value: Binding(get: { ui.keyTime }, set: { v in set { $0.keyTime = (v * 10).rounded() / 10 } }), in: 0...ui.length)
                            .controlSize(.small)
                        if !rig.keys.isEmpty {
                            Text("Keys at " + rig.keys.map { String(format: "%.1f", $0) }.joined(separator: ", ") + " s")
                                .font(.system(size: 11)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    Button { model.threeRig("key", at: ui.keyTime) } label: { row("plus.diamond", "Add Key at This Time") { EmptyView() } }
                        .buttonStyle(.plain)
                    HStack(spacing: 6) {
                        Button { rig.playing ? model.threeRig("stop") : model.threeRig("play") } label: {
                            Label(rig.playing ? "Stop" : "Play", systemImage: rig.playing ? "stop.fill" : "play.fill").frame(maxWidth: .infinity)
                        }
                        .disabled(!rig.playing && rig.keys.count < 2)
                        Button { model.threeRig("clear") } label: { Label("Clear Keys", systemImage: "xmark").frame(maxWidth: .infinity) }
                            .disabled(rig.keys.isEmpty)
                    }
                    .controlSize(.regular)
                    .padding(.horizontal, 8).padding(.top, 4)
                    Text("Pose the bones, add a key, move the time and pose again. Needs two keys to play.")
                        .font(.system(size: 11)).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 8).padding(.top, 2)
                }
            }
        }
        .frame(maxHeight: 480)
    }

    private func clipRow(_ title: String, detail: String = "", on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            row(on ? "largecircle.fill.circle" : "circle", title) {
                if !detail.isEmpty { Text(detail).font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary) }
            }
        }
        .buttonStyle(.plain)
    }

    private func boneRow(_ b: ThreeRig.Bone, ui: ThreeRigUI, set: @escaping ((inout ThreeRigUI) -> Void) -> Void) -> some View {
        let picked = ui.bone == b.id, posed = (ui.pose[b.id] ?? [0, 0, 0]).contains { $0 != 0 }
        return Button { set { $0.bone = picked ? nil : b.id } } label: {
            HStack(spacing: 6) {
                Image(systemName: "circle.fill").font(.system(size: 5)).foregroundStyle(posed ? Color.appAccent : Color.secondary.opacity(0.6))
                Text(b.name).lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(picked ? Color.appAccent : Color.primary)
                Spacer()
            }
            .padding(.leading, 8 + CGFloat(min(b.depth, 8)) * 10).padding(.trailing, 8)
            .frame(height: 24).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(picked ? Color.appAccent.opacity(0.14) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func viewTile(_ v: ThreeView) -> some View {
        let on = model.threeView == v
        return Button { withAnimation(.easeOut(duration: 0.15)) { model.threeView = v } } label: {
            VStack(spacing: 5) {
                Image(systemName: v.symbol).font(.system(size: 17)).frame(height: 20)
                    .foregroundStyle(on ? Color.appAccent : Color.primary.opacity(0.75))
                Text(v.label).font(.system(size: 10.5, weight: on ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.8)
                    .foregroundStyle(on ? Color.primary : Color.secondary)
            }
            .frame(maxWidth: .infinity).frame(height: 52)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(on ? Color.appAccent.opacity(0.14) : Color.primary.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(on ? Color.appAccent.opacity(0.55) : .clear, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(v.label).accessibilityLabel(v.label)
    }

    /// Camera moves, lens and the studio stage.
    private var camera: some View {
        @Bindable var model = model
        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                Button { showsCamera = false } label: { Label("Camera & Stage", systemImage: "chevron.left").fontWeight(.semibold) }
                    .buttonStyle(.plain)
                Spacer()
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
            header("Look from")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                ForEach(ThreeCamera.allCases.filter { $0 != .frame }, id: \.self) { c in
                    Button { model.moveThreeCamera(c) } label: {
                        VStack(spacing: 4) {
                            Image(systemName: c.symbol).font(.system(size: 15)).frame(height: 18)
                            Text(c.label).font(.system(size: 10.5)).lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .foregroundStyle(.primary.opacity(0.8))
                        .frame(maxWidth: .infinity).frame(height: 46)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.05)))
                        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help(c == .frame ? "Frame the whole object" : "View from the \(c.label.lowercased())")
                    .accessibilityLabel(c.label)
                }
            }
            .padding(.horizontal, 4).padding(.bottom, 2)
            Button { model.moveThreeCamera(.frame) } label: {
                row("arrow.up.left.and.arrow.down.right", "Fit Object in View") { EmptyView() }
            }
            .buttonStyle(.plain)
            Divider().padding(.vertical, 4)
            header("Lens")
            VStack(spacing: 2) {
                HStack {
                    Text("Field of view").foregroundStyle(.secondary)
                    Spacer()
                    if model.threeLook.fov != nil {
                        Button("Reset") { model.threeLook.fov = nil }.buttonStyle(.link)
                    }
                    Text(model.threeLook.fov.map { "\(Int($0))°" } ?? "Page").monospacedDigit()
                        .frame(minWidth: 38, alignment: .trailing)
                }
                Slider(value: Binding(get: { model.threeLook.fov ?? 50 }, set: { model.threeLook.fov = $0.rounded() }), in: 15...85)
                    .controlSize(.small)
            }
            .padding(.horizontal, 8).padding(.vertical, 2)
            Divider().padding(.vertical, 4)
            header("Stage")
            toggle("grid", "Studio look", $model.threeStage)
            if model.threeStage {
                Picker("Backdrop", selection: $model.threeLook.backdrop) {
                    ForEach(ThreeBackdrop.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden()
                .padding(.horizontal, 8).padding(.vertical, 4)
                toggle("squareshape.split.2x2", "Floor grid", $model.threeLook.grid)
                toggle("circle.dotted", "Soft shadow", $model.threeLook.shadow)
            }
        }
    }

    private func header(_ s: String) -> some View {
        Text(s).font(.system(size: 11, weight: .medium)).foregroundStyle(.tertiary).padding(.horizontal, 8).padding(.bottom, 2)
    }

    private func row<C: View>(_ symbol: String, _ title: String, @ViewBuilder _ trailing: () -> C) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).frame(width: 18).foregroundStyle(.secondary)
            Text(title)
            Spacer()
            trailing()
        }
        .padding(.horizontal, 8).padding(.vertical, 4).contentShape(Rectangle())
    }

    private func toggle(_ symbol: String, _ title: String, _ on: Binding<Bool>) -> some View {
        row(symbol, title) { Toggle(title, isOn: on).toggleStyle(.switch).controlSize(.mini).labelsHidden() }
    }

    private func stat(_ title: String, _ n: Int) -> some View {
        HStack { Text(title).foregroundStyle(.secondary); Spacer(); Text(n.formatted()).monospacedDigit() }
            .padding(.horizontal, 8).padding(.vertical, 2)
    }
}

/// Parts the user moved by hand. The same few lines run in the preview and, written into the design, everywhere else
/// (browser, exports): each part is shifted only while it is drawn, so the page's own animation carries on.
enum ThreeMoves {
    static let runtime = """
    if (!window.__dsMoves) (() => {
      const moves = window.__dsMoves = { table: {} };   // "child.index.path": [x, y, z, "name|type"]
      moves.apply = (scene) => {
        const done = [];
        for (const id in moves.table) {
          const [x, y, z, key] = moves.table[id];
          const o = id.split('.').reduce((p, i) => p && p.children[i], scene);
          if (!o || o.name + '|' + o.type !== key) continue;
          done.push([o, o.position.clone()]);
          o.position.x += x; o.position.y += y; o.position.z += z;
        }
        return () => done.reverse().forEach(([o, p]) => o.position.copy(p));
      };
      const hub = window.__THREE_DEVTOOLS__ || (window.__THREE_DEVTOOLS__ = new EventTarget());
      hub.addEventListener('observe', (e) => {
        const r = e.detail;
        if (!r || typeof r.render !== 'function' || !r.domElement) return;
        const render = r.render;
        r.render = function (scene) {
          const undo = scene && scene.isScene ? moves.apply(scene) : null;
          try { return render.apply(this, arguments); } finally { if (undo) undo(); }
        };
      });
    })();
    """

    /// Puts the table into a page, replacing an earlier one.
    static func write(_ table: String, into html: String) -> String {
        var out = html.replacingOccurrences(of: #"<script data-ds3d-moves>[\s\S]*?</script>\n?"#, with: "", options: .regularExpression)
        guard table != "{}" else { return out }
        let block = """
        <script data-ds3d-moves>
        // Parts the user moved by hand. To keep them in the code instead, change the positions there and delete this script.
        \(runtime)
        window.__dsMoves.table = \(table.replacingOccurrences(of: "<", with: "\\u003c"));
        </script>

        """
        let at = out.range(of: "</head>", options: .caseInsensitive)?.lowerBound
            ?? out.range(of: "<!doctype[^>]*>", options: [.regularExpression, .caseInsensitive])?.upperBound ?? out.startIndex
        out.insert(contentsOf: block, at: at)
        return out
    }
}

/// Watches the page's Three.js renderers, reports when a real object is on screen, and swaps materials while drawing.
let threeViewJS = """
(() => {
  let mode = 'material', mats = null, overlay = null, T = null, loading = null, found = false;
  const renderers = new Map();   // renderer → last [scene, camera] drawn to the screen
  const flat = (o) => /Plane/.test(o.geometry && o.geometry.type);

  // Animation off: the page's clock stands still, so clips and time-driven motion pause. Rotation is separate.
  const realNow = performance.now.bind(performance), realFrame = window.requestAnimationFrame.bind(window);
  let heldAt = null, lag = 0;
  performance.now = () => heldAt ?? realNow() - lag;
  window.requestAnimationFrame = (cb) => realFrame((t) => cb(heldAt ?? t - lag));
  window.__ds3dAnimate = (on) => {
    if (on && heldAt !== null) { lag = realNow() - heldAt; heldAt = null; }
    else if (!on && heldAt === null) heldAt = realNow() - lag;
  };

  // Parts are found by their position in the scene ("0.2.1"), which survives a reload.
  const post = (d) => window.webkit?.messageHandlers?.lds3d?.postMessage(d);
  const pathOf = (o, scene) => { const p = []; for (; o && o !== scene && o.parent; o = o.parent) p.unshift(o.parent.children.indexOf(o)); return p.join('.'); };
  const partAt = (scene, id) => id.split('.').reduce((o, i) => o && o.children[i], scene);
  const within = (id, root) => id === root || id.startsWith(root + '.');
  const nameOf = (o) => o.name || (o.geometry ? o.geometry.type.replace(/(Buffer)?Geometry$/, '') || 'Mesh' : o.type === 'Object3D' ? 'Group' : o.type);
  const round = (v) => +v.toPrecision(3);
  const bounds = (root) => {
    let lo = null, hi = null;
    root.updateWorldMatrix(true, true);
    root.traverseVisible(o => {
      if (!o.isMesh || o.userData.dsExport === false || !o.geometry.attributes.position) return;
      if (!o.geometry.boundingBox) o.geometry.computeBoundingBox();
      const a = o.geometry.boundingBox.min, b = o.geometry.boundingBox.max;
      for (let i = 0; i < 8; i++) {
        const v = a.clone().set(i & 1 ? b.x : a.x, i & 2 ? b.y : a.y, i & 4 ? b.z : a.z).applyMatrix4(o.matrixWorld);
        if (!lo) { lo = v.clone(); hi = v.clone(); } else { lo.min(v); hi.max(v); }
      }
    });
    return lo ? { size: hi.clone().sub(lo).toArray().map(round), centre: hi.add(lo).multiplyScalar(0.5).toArray().map(round) } : null;
  };
  const describe = (o, scene) => {
    const chain = [];
    for (let p = o; p && p !== scene; p = p.parent) chain.unshift(nameOf(p));
    const m = [].concat(o.material || [])[0], b = bounds(o);
    return 'Three.js ' + o.type + ' "' + nameOf(o) + '", in the scene at ' + chain.join(' > ')
      + (o.geometry ? '; geometry ' + o.geometry.type : '')
      + (m ? '; material ' + m.type + (m.color ? ' #' + m.color.getHexString() : '') + (m.name ? ' "' + m.name + '"' : '') : '')
      + (b ? '; size ' + b.size.join(' × ') + ', centre ' + b.centre.join(', ') : '');
  };
  const listParts = (scene) => {
    const out = [];
    const walk = (o, depth) => {
      if (out.length >= 200 || o.userData.dsExport === false || o.isLight || o.isCamera) return;
      let solid = false;
      o.traverse(c => { if (c.isMesh) solid = true; });
      if (!solid) return;
      out.push({ id: pathOf(o, scene), name: nameOf(o), depth, info: describe(o, scene) });
      o.children.forEach(c => walk(c, depth + 1));
    };
    scene.children.forEach(c => walk(c, 0));
    return out;
  };

  // Polycount, size and parts, sent when they change.
  let counting = 0, counted = '';
  const count = (scene) => {
    const s = { kind: 'stats', triangles: 0, vertices: 0, objects: 0, blocked: 0 }, mats = new Set();
    scene.traverseVisible(o => {
      if ((o.isMesh || o.isPoints) && o.userData.dsExport !== false && !flat(o) && [].concat(o.material).some(m => m.isShaderMaterial)) s.blocked++;
      if (!o.isMesh || o.userData.dsExport === false || !o.geometry.attributes.position) return;
      if (flat(o) && [].concat(o.material).some(m => m.isShaderMaterial)) return;
      const g = o.geometry, n = o.isInstancedMesh ? o.count : 1;
      s.objects++;
      s.vertices += g.attributes.position.count * n;
      s.triangles += Math.floor((g.index ? g.index.count : g.attributes.position.count) / 3) * n;
      [].concat(o.material).forEach(m => mats.add(m));
    });
    s.materials = mats.size;
    if (!s.objects) return;
    const unmove = window.__dsMoves?.apply(scene);
    s.size = bounds(scene)?.size || [];
    const parts = listParts(scene);
    unmove?.();
    const key = JSON.stringify([s.triangles, s.vertices, s.blocked, parts.map(p => [p.id, p.name])]);   // not the size: it changes as things move
    if (key !== counted) { counted = key; post({ ...s, parts }); }
  };

  // Timeline: where the loop is, and whether anything moves at all (turning the whole object doesn't count).
  let shown = null, origin = null, chosen = null, moving = false, ticks = 0, pose = '', sentTime = '';
  const loop = () => chosen || Number(window.ds3d?.duration) || 5;
  setInterval(() => {
    if (!found || !shown || document.hidden) return;
    if (origin === null) origin = performance.now();
    if (!moving && heldAt === null && ticks++ % 5 === 0) {
      let n = 0, sig = '';
      shown.traverse(o => {
        if (o === shown || o.isCamera || o.isLight || n > 500) return;
        n++;
        sig += [...o.position.toArray(), ...o.scale.toArray(), ...(o.parent === shown ? [] : o.quaternion.toArray()), ...(o.morphTargetInfluences || [])]
          .map(v => v.toFixed(3)).join() + ';';
      });
      sig = n + '|' + sig;
      if (pose && pose !== sig && pose.split('|')[0] === sig.split('|')[0]) moving = true;
      pose = sig;
    }
    const animated = moving || !!window.ds3d?.duration, len = loop();
    const msg = { kind: 'time', animated, length: len, time: animated ? +((((performance.now() - origin) / 1000) % len + len) % len).toFixed(1) : 0 };
    const key = JSON.stringify(msg);
    if (key !== sentTime) { sentTime = key; post(msg); }
  }, 100);
  window.__ds3dTime = (length, seek) => {
    chosen = length;
    if (seek === null || origin === null) return;
    const len = loop(), cycle = Math.floor((performance.now() - origin) / 1000 / len);
    heldAt = origin + (cycle * len + seek) * 1000;
  };

  // Size of the whole object, kept for a second so drawing every frame stays cheap.
  const extents = new WeakMap();
  const extent = (scene) => {
    const now = realNow(), e = extents.get(scene);
    if (e && now - e.at < 1000) return e.v;
    const unmove = window.__dsMoves?.apply(scene);
    const b = bounds(scene);
    unmove?.();
    const v = b && { centre: new T.Vector3().fromArray(b.centre), radius: Math.max(Math.hypot(...b.size) / 2, 0.001) };
    extents.set(scene, { at: now, v });
    return v;
  };

  // Camera: a lens override (drawn only, like the other preview changes) and one-shot moves to a side of the object.
  let camFov = null, camN = 0, camCmd = null;
  window.__ds3dCam = (fov, cmd, n) => {
    if (fov !== camFov) { camFov = fov; redraw(); }
    if (n === camN) return;
    camN = n; camCmd = cmd; if (!T) load(); redraw();
  };
  const sides = { iso: [1, 0.7, 1], front: [0, 0, 1], back: [0, 0, -1], right: [1, 0, 0], left: [-1, 0, 0], top: [0, 1, 0.0001], frame: null };
  const moveCamera = (scene, camera, cmd) => {
    const b = extent(scene);
    if (!b || !camera.isPerspectiveCamera) return;
    const dir = sides[cmd] ? new T.Vector3(...sides[cmd]).normalize() : camera.position.clone().sub(b.centre).normalize();
    const fov = (camFov ?? camera.fov) * Math.PI / 180, dist = b.radius / Math.sin(Math.min(fov / 2, 1.2)) * 1.15;
    offset = null;
    camera.position.copy(b.centre).addScaledVector(dir, dist);
    camera.lookAt(b.centre);
    camera.updateMatrixWorld(true);
    held.set(camera, { q: camera.quaternion.clone(), p: camera.position.clone() });   // so a still camera keeps it
  };

  // Hidden and picked parts, and picking by clicking the object (a drag still turns it).
  let hiddenParts = [], solo = null, picked = [], picking = true, movable = false, press = null;
  window.__ds3dParts = (hidden, only, pick, canPick, canMove) => {
    picking = canPick;
    if (movable !== !!canMove) { movable = !!canMove; if (!movable) arrows?.remove(), arrows = null; else redraw(); }
    const key = JSON.stringify([hidden, only, pick]);
    if (key === JSON.stringify([hiddenParts, solo, picked])) return;
    hiddenParts = hidden; solo = only; picked = pick;
    if (!picked.length) arrows?.remove(), arrows = null;
    if (picked.length && !T) load(); else redraw();
  };
  // The element tools leave the 3D canvas (and its pins) to this script.
  window.__ds3dOwns = (el) => picking && (!!el?.closest?.('[data-ds3d-pin],[data-ds3d-arrows]') || (found && [...renderers.keys()].some(r => r.domElement === el)));

  // Comment pins that follow their part.
  let pins = [], layer = null, pinKey = '';
  const middles = new WeakMap();
  window.__ds3dPins = (list) => {
    const key = JSON.stringify(list);
    if (key === pinKey) return;
    pinKey = key;
    layer?.remove(); layer = null;
    pins = list.map(p => {
      if (!layer) { layer = document.createElement('div'); layer.setAttribute('data-lds-ui', ''); document.documentElement.appendChild(layer); }
      const el = document.createElement('div');
      el.setAttribute('data-ds3d-pin', '');
      el.textContent = p.n; el.title = p.text;
      el.style.cssText = 'position:fixed;display:none;z-index:2147483646;width:24px;height:24px;border-radius:12px 12px 12px 3px;background:#f26522;color:#fff;'
        + 'font:700 11.5px/24px -apple-system,system-ui,sans-serif;text-align:center;cursor:pointer;box-shadow:0 2px 6px rgba(0,0,0,.28),0 0 0 2px #fff'
        + (p.active ? ';transform:scale(1.18);transform-origin:0 100%' : '');
      el.addEventListener('pointerup', (e) => { e.stopPropagation(); window.webkit?.messageHandlers?.ldsComment?.postMessage({ focus: p.id }); });
      layer.appendChild(el);
      return { part: p.part, el };
    });
    redraw();
  };
  const placePins = (r, scene, camera) => pins.forEach(p => {
    const o = partAt(scene, p.part);
    if (!o) return;
    let middle = middles.get(o);
    if (!middle) {
      const b = bounds(o);
      if (!b) return;
      middle = o.worldToLocal(o.position.clone().fromArray(b.centre));
      middles.set(o, middle);
    }
    const v = o.localToWorld(middle.clone()).project(camera), box = r.domElement.getBoundingClientRect();
    p.el.style.display = v.z < 1 ? 'block' : 'none';
    p.el.style.left = box.left + (v.x + 1) / 2 * box.width + 'px';
    p.el.style.top = box.top + (1 - v.y) / 2 * box.height - 24 + 'px';
  });

  // Move arrows on the picked parts: drag one to slide them along that axis. Registered before the other pointer
  // handlers, so a drag on an arrow reaches nothing else.
  let arrows = null, axes = [], drag = null;
  window.__ds3dMoves = (table) => {
    if (!window.__dsMoves || JSON.stringify(table) === JSON.stringify(window.__dsMoves.table)) return;
    window.__dsMoves.table = table; redraw();
  };
  const SVG = 'http://www.w3.org/2000/svg';
  const draw = (r, scene, camera) => {
    const roots = picked.filter(id => !picked.some(x => x !== id && within(id, x)));
    const targets = roots.map(id => [id, partAt(scene, id)]).filter(t => t[1]);
    let sum = null, n = 0;
    targets.forEach(([, o]) => {
      const b = bounds(o);
      if (!b) return;
      const c = o.position.clone().fromArray(b.centre);
      sum = sum ? sum.add(c) : c; n++;
    });
    if (!n) { arrows?.remove(); arrows = null; return; }
    const centre = sum.divideScalar(n), box = r.domElement.getBoundingClientRect();
    const screen = (v) => { const p = v.clone().project(camera); return [box.left + (p.x + 1) / 2 * box.width, box.top + (1 - p.y) / 2 * box.height, p.z]; };
    if (!arrows) {
      arrows = document.createElementNS(SVG, 'svg');
      arrows.setAttribute('data-ds3d-arrows', ''); arrows.setAttribute('data-lds-ui', '');
      arrows.style.cssText = 'position:fixed;left:0;top:0;width:100%;height:100%;overflow:visible;pointer-events:none;z-index:2147483645';
      ['#e5484d', '#46a758', '#3e8ef7'].forEach((color, k) => {
        const g = document.createElementNS(SVG, 'g');
        g.dataset.axis = k;
        g.innerHTML = `<line stroke="${color}" stroke-width="4" stroke-linecap="round"/><polygon fill="${color}"/>`
          + '<line stroke="transparent" stroke-width="18" style="pointer-events:stroke;cursor:grab"/>';
        arrows.appendChild(g);
      });
      document.documentElement.appendChild(arrows);
    }
    const from = screen(centre), step = Math.max(camera.position.distanceTo(centre), 0.001) * 0.1;
    axes = [0, 1, 2].map(k => {
      const unit = centre.clone().set(+(k === 0), +(k === 1), +(k === 2));
      const to = screen(centre.clone().addScaledVector(unit, step));
      const dx = to[0] - from[0], dy = to[1] - from[1], len = Math.hypot(dx, dy), g = arrows.children[k];
      const seen = from[2] < 1 && len > box.height * 0.012;   // pointing at the camera: nothing to drag
      g.style.display = seen ? '' : 'none';
      if (seen) {
        const ux = dx / len, uy = dy / len, end = [from[0] + ux * 72, from[1] + uy * 72];
        [g.children[0], g.children[2]].forEach((l, i) => {
          l.setAttribute('x1', from[0] + ux * (i ? 14 : 4)); l.setAttribute('y1', from[1] + uy * (i ? 14 : 4));
          l.setAttribute('x2', end[0] + (i ? ux * 12 : 0)); l.setAttribute('y2', end[1] + (i ? uy * 12 : 0));
        });
        g.children[1].setAttribute('points', [[end[0] + ux * 13, end[1] + uy * 13], [end[0] - uy * 7, end[1] + ux * 7], [end[0] + uy * 7, end[1] - ux * 7]].join(' '));
      }
      return { unit, px: dx / step, py: dy / step };   // screen pixels per scene unit along this axis
    });
    if (!drag) arrows.dataset.targets = roots.join(' ');
  };
  const onArrow = (e) => e.target?.closest?.('[data-ds3d-arrows] g');
  addEventListener('pointerdown', (e) => {
    const g = onArrow(e);
    if (!g || e.button !== 0) return;
    e.preventDefault(); e.stopImmediatePropagation();
    const axis = axes[g.dataset.axis], hit = [...renderers].find(([, last]) => last);
    if (!axis || !hit || !window.__dsMoves) return;
    const scene = hit[1][0], table = window.__dsMoves.table;
    const items = arrows.dataset.targets.split(' ').map(id => {
      const o = partAt(scene, id);
      if (!o) return null;
      // The move is along a scene axis; stored in the parent's own space.
      const inverse = o.parent.matrixWorld.clone().invert().elements, u = axis.unit;
      const local = [0, 1, 2].map(i => inverse[i] * u.x + inverse[i + 4] * u.y + inverse[i + 8] * u.z);
      return { id, local, was: (table[id] || [0, 0, 0]).slice(0, 3), key: o.name + '|' + o.type };
    }).filter(Boolean);
    drag = { x: e.clientX, y: e.clientY, px: axis.px, py: axis.py, items, moved: false };
  }, true);
  addEventListener('pointermove', (e) => {
    if (!drag) return;
    e.preventDefault(); e.stopImmediatePropagation();
    const t = ((e.clientX - drag.x) * drag.px + (e.clientY - drag.y) * drag.py) / (drag.px * drag.px + drag.py * drag.py);
    const table = { ...window.__dsMoves.table };
    drag.items.forEach(i => table[i.id] = [...i.was.map((v, k) => +(v + i.local[k] * t).toFixed(5)), i.key]);
    window.__dsMoves.table = table; drag.moved = true;
    redraw();
  }, true);
  addEventListener('pointerup', (e) => {
    if (!drag && !onArrow(e)) return;
    e.stopImmediatePropagation();
    if (drag?.moved) post({ kind: 'moved', moves: window.__dsMoves.table });
    drag = null;
  }, true);

  addEventListener('pointerdown', (e) => { press = e.button === 0 ? [e.clientX, e.clientY] : null; }, true);
  addEventListener('pointerup', async (e) => {
    const from = press; press = null;
    if (!picking || !from || Math.hypot(e.clientX - from[0], e.clientY - from[1]) > 4) return;
    const hit = [...renderers].find(([r, last]) => last && r.domElement === e.target);
    if (!hit) return;
    await load();
    if (!T) return;
    const [r, [scene, camera]] = hit, box = r.domElement.getBoundingClientRect(), ray = new T.Raycaster();
    const moved = offset && offset.clone();
    if (moved) { camera.position.add(moved); camera.updateMatrixWorld(); }
    const unmove = window.__dsMoves?.apply(scene);
    scene.updateMatrixWorld(true);
    ray.setFromCamera(new T.Vector2((e.clientX - box.left) / box.width * 2 - 1, 1 - (e.clientY - box.top) / box.height * 2), camera);
    const found3 = ray.intersectObjects(scene.children, true).find(h => {
      if (!h.object.isMesh) return false;
      const id = pathOf(h.object, scene);
      if (hiddenParts.some(x => within(id, x)) || (solo !== null && !within(id, solo))) return false;
      for (let o = h.object; o; o = o.parent) if (!o.visible || o.userData.dsExport === false) return false;
      return true;
    });
    if (moved) { camera.position.sub(moved); camera.updateMatrixWorld(); }
    const o = found3 && found3.object;
    const add = e.shiftKey || e.metaKey;
    post(o ? { kind: 'pick', add, id: pathOf(o, scene), name: nameOf(o), info: describe(o, scene), x: e.clientX, y: e.clientY } : { kind: 'pick', add });
    unmove?.();
  }, true);

  const redraw = () => {
    renderers.forEach((last, r) => { if (last) r.render(last[0], last[1]); });
    window.dispatchEvent(new Event('resize'));   // for pages that only draw when something changes
  };
  const load = (quiet) => T ? Promise.resolve() : loading || (loading = (async () => {
    try {
      try { T = await import('three'); }
      catch (e) { if (quiet) throw e; T = await import('https://esm.sh/three@0.' + parseInt(window.__THREE__) + '.0'); }
      // Matcaps (a lit sphere painted on a canvas) need no lights, so they work on any scene.
      const matcap = (stops) => {
        const c = document.createElement('canvas'); c.width = c.height = 128;
        const g = c.getContext('2d'), grad = g.createRadialGradient(48, 40, 6, 64, 64, 64);
        stops.forEach(([o, col]) => grad.addColorStop(o, col));
        g.fillStyle = grad; g.fillRect(0, 0, 128, 128);
        const t = new T.CanvasTexture(c); t.colorSpace = T.SRGBColorSpace; return t;
      };
      const checker = () => {
        const c = document.createElement('canvas'); c.width = c.height = 128;
        const g = c.getContext('2d');
        for (let y = 0; y < 8; y++) for (let x = 0; x < 8; x++) { g.fillStyle = (x + y) % 2 ? '#f2f2f2' : '#3a3f4b'; g.fillRect(x * 16, y * 16, 16, 16); }
        const t = new T.CanvasTexture(c); t.wrapS = t.wrapT = T.RepeatWrapping; t.colorSpace = T.SRGBColorSpace; t.anisotropy = 4; return t;
      };
      mats = {
        wire: new T.MeshBasicMaterial({ color: 0x8b7cf6, wireframe: true }),
        clay: new T.MeshMatcapMaterial({ color: 0xcfcac4, side: T.DoubleSide }),
        chrome: new T.MeshMatcapMaterial({ side: T.DoubleSide, matcap: matcap([[0, '#ffffff'], [0.25, '#cfd8e3'], [0.55, '#5b6675'], [0.8, '#1b2028'], [1, '#8a97a8']]) }),
        xray: new T.MeshBasicMaterial({ color: 0x7cc4ff, transparent: true, opacity: 0.2, depthWrite: false, blending: T.AdditiveBlending, side: T.DoubleSide }),
        uv: new T.MeshBasicMaterial({ map: checker(), side: T.DoubleSide }),
        depth: new T.ShaderMaterial({
          side: T.DoubleSide, uniforms: { near: { value: 0.1 }, far: { value: 10 } },
          vertexShader: ['varying float d;', 'void main() {', 'vec4 p = vec4(position, 1.0);', '#ifdef USE_INSTANCING', 'p = instanceMatrix * p;', '#endif',
            'vec4 mv = modelViewMatrix * p;', 'd = -mv.z;', 'gl_Position = projectionMatrix * mv;', '}'].join(String.fromCharCode(10)),
          fragmentShader: 'uniform float near; uniform float far; varying float d; void main() {'
            + ' float t = clamp((d - near) / max(far - near, 0.0001), 0.0, 1.0);'
            + ' gl_FragColor = vec4(mix(vec3(1.0, 0.95, 0.82), vec3(0.05, 0.09, 0.22), t), 1.0); }'
        }),
        normals: new T.MeshNormalMaterial({ side: T.DoubleSide })
      };
      overlay = new T.MeshBasicMaterial({ color: 0x8b7cf6, wireframe: true, transparent: true, opacity: 0.6, depthWrite: false,
                                          polygonOffset: true, polygonOffsetFactor: -1, polygonOffsetUnits: -1 });
      patchMixer();
      redraw();
    } catch (e) {} finally { loading = null; }
  })());
  window.__ds3dView = (m) => {
    if (m === mode) return;
    mode = m;
    if (m !== 'material' && !mats) load(); else redraw();
  };

  // Studio stage: the same backdrop, floor grid and lighting for every object, like a modelling viewport.
  // Swapped in only while drawing, so the page's own scene is left as it was.
  let stage = false, building = false, css = null, look = { backdrop: 'dark', grid: true, shadow: true }, lookKey = '';
  const rigs = new WeakMap(), backs = {}, solids = new WeakMap();
  let floors = new WeakMap();
  const page = () => look.backdrop === 'light' ? '#d9d9d9' : look.backdrop === 'gradient' ? 'linear-gradient(#5d6270, #23252b)' : '#3d3d3d';
  const backFor = () => backs[look.backdrop] || (backs[look.backdrop] = look.backdrop === 'light' ? new T.Color(0xd9d9d9)
    : look.backdrop === 'gradient' ? (() => {
        const c = document.createElement('canvas'); c.width = 2; c.height = 256;
        const g = c.getContext('2d'), grad = g.createLinearGradient(0, 0, 0, 256);
        grad.addColorStop(0, '#5d6270'); grad.addColorStop(1, '#23252b');
        g.fillStyle = grad; g.fillRect(0, 0, 2, 256);
        const t = new T.CanvasTexture(c); t.colorSpace = T.SRGBColorSpace; return t;
      })() : new T.Color(0x3d3d3d));
  const paint = () => {
    const want = stage && found;
    if (want && !css) { css = document.createElement('style'); document.documentElement.appendChild(css); }
    if (want) css.textContent = 'html,body{background:' + page() + ' !important}';
    else if (css) { css.remove(); css = null; }
  };
  window.__ds3dLook = (o) => {
    const key = JSON.stringify(o);
    if (key === lookKey) return;
    lookKey = key; look = { ...look, ...o }; floors = new WeakMap(); paint();
    if (stage && !T) load(); else redraw();
  };
  window.__ds3dStage = (on) => {
    if (on === stage) return;
    stage = on; paint();
    if (on && !T) load(); else redraw();
  };
  const rig = (r) => {
    let g = rigs.get(r);
    if (g) return g;
    const room = new T.Scene(), box = new T.BoxGeometry(1, 1, 1);
    const panel = (light, x, y, z, w, h, d) => {
      const m = new T.Mesh(box, new T.MeshBasicMaterial({ color: new T.Color().setScalar(light), side: T.BackSide }));
      m.position.set(x, y, z); m.scale.set(w, h, d); room.add(m);
    };
    panel(0.22, 0, 0, 0, 20, 20, 20);
    panel(5, 0, 8, 0, 8, 0.2, 8); panel(2.5, -8, 2, 3, 0.2, 6, 6); panel(1.5, 8, 1, -2, 0.2, 5, 5); panel(1, 0, 2, 8, 6, 3, 0.2);
    building = true;
    const gen = new T.PMREMGenerator(r);
    let env;
    try { env = gen.fromScene(room, 0.04).texture; } finally { building = false; gen.dispose(); }
    const lights = new T.Group();
    const key = new T.DirectionalLight(0xffffff, 1.6); key.position.set(4, 6, 5);
    const fill = new T.DirectionalLight(0xffffff, 0.5); fill.position.set(-5, 1, 2);
    lights.add(key, fill);
    g = { env, lights };
    rigs.set(r, g);
    return g;
  };
  const floor = (scene) => {
    let g = floors.get(scene);
    if (g) return g;
    const box = new T.Box3();
    scene.updateMatrixWorld();
    scene.traverseVisible(o => { if (o.isMesh && !flat(o) && o.userData.dsExport !== false) box.expandByObject(o); });
    if (box.isEmpty()) return null;
    const radius = box.getSize(new T.Vector3()).length() / 2 || 1;
    const cell = Math.pow(10, Math.floor(Math.log10(radius))), half = cell * 20;
    g = new T.Group();
    const tone = look.backdrop === 'light' ? 0xb4b4b4 : look.backdrop === 'gradient' ? 0x4a4e58 : 0x545454;
    const lines = new T.GridHelper(half * 2, 40, tone, tone);
    lines.material.toneMapped = false;
    const rad = document.createElement('canvas'); rad.width = rad.height = 128;
    const rg = rad.getContext('2d'), rgrad = rg.createRadialGradient(64, 64, 4, 64, 64, 64);
    rgrad.addColorStop(0, 'rgba(0,0,0,0.6)'); rgrad.addColorStop(0.55, 'rgba(0,0,0,0.22)'); rgrad.addColorStop(1, 'rgba(0,0,0,0)');
    rg.fillStyle = rgrad; rg.fillRect(0, 0, 128, 128);
    const blobTex = new T.CanvasTexture(rad); blobTex.colorSpace = T.SRGBColorSpace;
    const blob = new T.Mesh(new T.PlaneGeometry(radius * 3, radius * 3),
                            new T.MeshBasicMaterial({ map: blobTex, transparent: true, depthWrite: false, toneMapped: false }));
    blob.rotation.x = -Math.PI / 2; blob.position.set((box.min.x + box.max.x) / 2, radius * 0.004, (box.min.z + box.max.z) / 2);
    blob.visible = look.shadow;
    lines.visible = look.grid;
    const axis = (color, x, z) => {
      const l = new T.Line(new T.BufferGeometry().setFromPoints([new T.Vector3(-x, 0, -z), new T.Vector3(x, 0, z)]),
                           new T.LineBasicMaterial({ color, toneMapped: false }));
      l.position.y = radius * 0.002; return l;
    };
    g.add(lines, blob);
    if (look.grid) g.add(axis(0x9a4a56, half, 0), axis(0x5f8a35, 0, half));   // X red, depth green
    g.position.y = box.min.y - radius * 0.12;
    floors.set(scene, g);
    return g;
  };
  const dress = (r, scene) => {
    const g = rig(r), ground = floor(scene);
    if (!ground) return null;
    const was = { background: scene.background, environment: scene.environment, fog: scene.fog,
                  strength: scene.environmentIntensity, tone: r.toneMapping, exposure: r.toneMappingExposure };
    const hidden = [];
    scene.traverseVisible(o => { if (o.isLight || (o.isMesh && o.userData.dsExport === false)) hidden.push(o); });
    hidden.forEach(o => o.visible = false);
    scene.add(g.lights, ground);
    scene.background = backFor(); scene.environment = g.env; scene.fog = null;
    if (was.strength !== undefined) scene.environmentIntensity = 1;
    r.toneMapping = T.AgXToneMapping || T.ACESFilmicToneMapping; r.toneMappingExposure = 1.15;
    return () => {
      scene.remove(g.lights, ground);
      hidden.forEach(o => o.visible = true);
      scene.background = was.background; scene.environment = was.environment; scene.fog = was.fog;
      if (was.strength !== undefined) scene.environmentIntensity = was.strength;
      r.toneMapping = was.tone; r.toneMappingExposure = was.exposure;
    };
  };

  // Rotation off: objects and camera keep the pose they had, whatever the page's loop does. Dragging still works.
  let spin = true, held = new WeakMap(), down = false, until = 0;
  const touched = () => { until = realNow() + 900; };   // lets damped controls settle
  addEventListener('pointerdown', () => { down = true; }, true);
  ['pointerup', 'pointercancel'].forEach(n => addEventListener(n, () => { down = false; touched(); }, true));
  addEventListener('wheel', touched, { capture: true, passive: true });
  // A page may handle this itself through window.ds3d = { spin(on), moves } (the 3D starter does).
  let told = true;
  const tell = () => { if (window.ds3d?.spin && told !== spin) { told = spin; window.ds3d.spin(spin); } };
  window.__ds3dSpin = (on) => { if (on !== spin) { spin = on; held = new WeakMap(); } tell(); };

  // WASD / arrows move through the scene (Q E down and up, Shift faster, R back). Added only while drawing,
  // so the page's own camera code is untouched.
  const keys = new Set(), moveKeys = /^(Key[WASDQE]|Arrow(Up|Down|Left|Right)|Shift(Left|Right))$/;
  let offset = null, flying = 0, before = 0, view = null;
  const fly = (now) => {
    const dt = Math.min((now - before) / 1000, 0.05); before = now;
    const has = (...k) => k.some(x => keys.has(x)) ? 1 : 0;
    const ahead = has('KeyW', 'ArrowUp') - has('KeyS', 'ArrowDown'), side = has('KeyD', 'ArrowRight') - has('KeyA', 'ArrowLeft');
    const rise = has('KeyE') - has('KeyQ');
    if (view && (ahead || side || rise)) {
      const dir = view.getWorldDirection(view.position.clone()), right = dir.clone().cross(view.up).normalize();
      const step = dir.multiplyScalar(ahead).add(right.multiplyScalar(side)).add(view.up.clone().multiplyScalar(rise));
      step.multiplyScalar(dt * Math.max(1, view.position.length()) * 0.7 * (has('ShiftLeft', 'ShiftRight') ? 3 : 1));
      offset = offset ? offset.add(step) : step;
      redraw();
    }
    flying = keys.size ? realFrame(fly) : 0;
  };
  addEventListener('keydown', (e) => {
    const page = document.scrollingElement, t = e.target;
    if (!found || window.ds3d?.moves || e.defaultPrevented || e.metaKey || e.ctrlKey || e.altKey) return;
    if (t && (t.isContentEditable || /^(INPUT|TEXTAREA|SELECT)$/.test(t.tagName))) return;
    if (page && page.scrollHeight > innerHeight + 2) return;   // a page that scrolls keeps its keys
    if (e.code === 'KeyR') { offset = null; redraw(); return; }
    if (!moveKeys.test(e.code)) return;
    e.preventDefault(); keys.add(e.code);
    if (!flying) { before = realNow(); flying = realFrame(fly); }
  });
  addEventListener('keyup', (e) => keys.delete(e.code));
  addEventListener('blur', () => keys.clear());
  const keep = (o, free, move) => {
    const s = held.get(o);
    if (!s || free) held.set(o, { q: o.quaternion.clone(), p: o.position.clone() });
    else { o.quaternion.copy(s.q); if (move) o.position.copy(s.p); }
  };
  const still = (scene, camera) => {
    tell();
    if (spin || window.ds3d?.spin || !camera || camera.fov === 90) return;   // 90° cameras build reflections: leave them alone
    keep(camera, down || realNow() < until, true);
    scene.children.forEach(o => { if (o !== camera) keep(o, false, false); });   // deeper parts belong to the animation
  };


  // Rigging: the page's animation clips, its skeleton, a simple spine auto-rig for static models, bone poses and
  // keyframed animations. Like the other preview tools it only changes what is drawn here, not the design's code.
  const mixers = new Set(), speeds = new WeakMap(), rests = new WeakMap(), skeletons = new WeakMap();
  let rigState = { clip: null, speed: 1, show: false, bone: null, pose: {} }, rigN = 0, rigKey = '', rigSent = '', rigPoseKey = '';
  let custom = null, rigKeys = [], autoRigged = null, lastCustom = 0, marker = null;
  const enforce = (m) => {
    if (m.__mine) return;
    if (!speeds.has(m)) speeds.set(m, m.timeScale);
    m.timeScale = speeds.get(m) * rigState.speed;
    const mine = !!(custom && custom.playing), want = !mine && rigState.clip;
    (m._actions || []).forEach(a => {
      if (!mine && !want) { if (a.__ds0) { a.__ds0 = false; a.setEffectiveWeight(1); } return; }
      const on = !mine && a._clip.uuid === want;
      if (!on) { a.__ds0 = true; a.setEffectiveWeight(0); }
      else { a.__ds0 = false; a.enabled = true; a.setEffectiveWeight(1); if (!a.isRunning()) a.play(); }
    });
  };
  const patchMixer = () => {
    const P = T && T.AnimationMixer && T.AnimationMixer.prototype;
    if (!P || P.__ds) return;
    const update = P.update;
    P.update = function (dt) { mixers.add(this); enforce(this); return update.call(this, dt); };
    P.__ds = true;
  };
  const skinnedIn = (scene) => { const out = []; scene.traverse(o => { if (o.isSkinnedMesh && o.skeleton && o.userData.dsExport !== false) out.push(o); }); return out; };
  const boneList = (scene) => {
    const seen = new Set(), out = [];
    skinnedIn(scene).forEach(m => m.skeleton.bones.forEach(b => { if (!seen.has(b.uuid)) { seen.add(b.uuid); out.push(b); } }));
    return out;
  };
  setInterval(() => {
    if (!found || !shown || !T || document.hidden) return;
    const bones = boneList(shown), ids = new Set(bones.map(b => b.uuid)), clips = new Map();
    mixers.forEach(m => { if (!m.__mine) (m._actions || []).forEach(a => clips.set(a._clip.uuid, { id: a._clip.uuid, name: a._clip.name || 'Clip', duration: +a._clip.duration.toFixed(2) })); });
    const msg = { kind: 'rig', clips: [...clips.values()].slice(0, 40), rigged: !!autoRigged, keys: rigKeys.map(k => k.t), playing: !!(custom && custom.playing),
      bones: bones.slice(0, 200).map(b => { let d = 0; for (let p = b.parent; p && ids.has(p.uuid); p = p.parent) d++; return { id: pathOf(b, shown), name: b.name || 'Bone', depth: d }; }) };
    const key = JSON.stringify(msg);
    if (key !== rigSent) { rigSent = key; post(msg); }
  }, 800);

  // A spine of bones along the object's longest side, with each vertex following its two nearest bones.
  const autoRig = (scene) => {
    if (autoRigged || !T) return;
    const meshes = [];
    scene.traverseVisible(o => {
      if (o.isMesh && !o.isSkinnedMesh && !o.isInstancedMesh && !flat(o) && o.userData.dsExport !== false && o.geometry.attributes.position) meshes.push(o);
    });
    const b = bounds(scene);
    if (!meshes.length || !b) return;
    const c = new T.Vector3().fromArray(b.centre), size = b.size;
    const k = size[1] >= size[0] && size[1] >= size[2] ? 1 : size[0] >= size[2] ? 0 : 2;
    const N = 6, lo = c.getComponent(k) - size[k] / 2, step = size[k] / (N - 1);
    const group = new T.Group(), bones = [];
    group.name = 'Rig';
    for (let i = 0; i < N; i++) {
      const bone = new T.Bone();
      bone.name = 'Spine ' + (i + 1);
      if (i === 0) { bone.position.copy(c).setComponent(k, lo); group.add(bone); }
      else { bone.position.set(0, 0, 0).setComponent(k, step); bones[i - 1].add(bone); }
      bones.push(bone);
    }
    scene.add(group); scene.updateMatrixWorld(true);
    const skeleton = new T.Skeleton(bones);
    skeleton.calculateInverses();
    const made = [], p = new T.Vector3();
    meshes.forEach(m => {
      const g = m.geometry.clone(), pos = g.attributes.position, idx = [], wt = [];
      m.updateWorldMatrix(true, false);
      for (let i = 0; i < pos.count; i++) {
        p.fromBufferAttribute(pos, i).applyMatrix4(m.matrixWorld);
        const t = Math.min(Math.max((p.getComponent(k) - lo) / step, 0), N - 1.0001), a = Math.floor(t), f = t - a;
        idx.push(a, a + 1, 0, 0); wt.push(1 - f, f, 0, 0);
      }
      g.setAttribute('skinIndex', new T.Uint16BufferAttribute(idx, 4));
      g.setAttribute('skinWeight', new T.Float32BufferAttribute(wt, 4));
      const sm = new T.SkinnedMesh(g, m.material);
      sm.name = m.name; sm.frustumCulled = false; sm.castShadow = m.castShadow; sm.receiveShadow = m.receiveShadow;
      sm.position.copy(m.position); sm.quaternion.copy(m.quaternion); sm.scale.copy(m.scale);
      m.parent.add(sm); sm.updateMatrixWorld(true);
      sm.bind(skeleton, sm.matrixWorld);
      m.visible = false; made.push([m, sm]);
    });
    autoRigged = { group, made };
    redraw();
  };
  const unrig = () => {
    if (!autoRigged) return;
    autoRigged.made.forEach(([m, sm]) => { sm.parent && sm.parent.remove(sm); sm.geometry.dispose(); m.visible = true; });
    autoRigged.group.parent && autoRigged.group.parent.remove(autoRigged.group);
    autoRigged = null; rigKeys = []; custom = null; rigState.pose = {};
    redraw();
  };

  // Poses: each bone turns by the given degrees from its rest pose, applied last so they win over the page's clip.
  const poseBones = (scene) => {
    if (!T || (custom && custom.playing)) return;
    const eul = new T.Euler(), q = new T.Quaternion();
    for (const id in rigState.pose) {
      const bone = partAt(scene, id);
      if (!bone || !bone.isBone) continue;
      if (!rests.has(bone)) rests.set(bone, bone.quaternion.clone());
      const d = rigState.pose[id];
      eul.set(d[0] * Math.PI / 180, d[1] * Math.PI / 180, d[2] * Math.PI / 180);
      bone.quaternion.copy(rests.get(bone)).multiply(q.setFromEuler(eul));
    }
  };
  const addKey = (scene, t) => {
    const q = {};
    boneList(scene).forEach(b => q[b.uuid] = b.quaternion.toArray());
    rigKeys = rigKeys.filter(k => Math.abs(k.t - t) > 0.04).concat([{ t, q }]).sort((a, b) => a.t - b.t);
  };
  const stopCustom = () => { if (custom) { custom.mixer.stopAllAction(); custom.playing = false; } redraw(); };
  const playCustom = (scene, len) => {
    if (!T || rigKeys.length < 2) return;
    const bones = boneList(scene), last = rigKeys[rigKeys.length - 1].t, end = Math.max(len, last);
    const frames = last < end - 0.01 ? rigKeys.concat([{ t: end, q: rigKeys[0].q }]) : rigKeys;
    const tracks = bones.map(b => new T.QuaternionKeyframeTrack(b.uuid + '.quaternion', frames.map(f => f.t), frames.flatMap(f => f.q[b.uuid] || b.quaternion.toArray())));
    if (custom) custom.mixer.stopAllAction();
    const mixer = new T.AnimationMixer(scene);
    mixer.__mine = true;
    mixer.clipAction(new T.AnimationClip('Custom', end, tracks)).play();
    custom = { mixer, playing: true };
    lastCustom = realNow();
  };
  window.__ds3dRig = (o) => {
    const key = JSON.stringify([o.clip, o.speed, o.show, o.bone, o.pose]);
    rigState = { clip: o.clip, speed: o.speed, show: o.show, bone: o.bone, pose: o.pose || {} };
    const fresh = o.n !== rigN;
    if (key === rigKey && !fresh) return;
    rigKey = key;
    if (fresh) {
      rigN = o.n;
      if (o.cmd === 'rig') { if (!T) load().then(() => shown && autoRig(shown)); else if (shown) autoRig(shown); }
      else if (o.cmd === 'unrig') unrig();
      else if (o.cmd === 'key' && shown) addKey(shown, o.t);
      else if (o.cmd === 'play' && shown) playCustom(shown, o.len);
      else if (o.cmd === 'stop') stopCustom();
      else if (o.cmd === 'clear') { stopCustom(); rigKeys = []; }
    }
    redraw();
  };
  // Skeleton overlay: lines through every bone, and a dot on the chosen one, drawn over everything.
  const rigOverlay = (scene) => {
    const added = [];
    if (!T || (!rigState.show && !rigState.bone)) return added;
    if (rigState.show) skinnedIn(scene).forEach(m => {
      const root = m.skeleton.bones.find(b => !b.parent || !b.parent.isBone);
      if (!root) return;
      let h = skeletons.get(root);
      if (!h) {
        h = new T.SkeletonHelper(root);
        h.material.depthTest = false; h.material.toneMapped = false; h.renderOrder = 999;
        skeletons.set(root, h);
      }
      scene.add(h); added.push(h);
    });
    const bone = rigState.bone && partAt(scene, rigState.bone);
    if (bone && bone.isBone) {
      const e = extent(scene), r = e ? e.radius / 45 : 0.05;
      if (!marker) marker = new T.Mesh(new T.SphereGeometry(1, 16, 12), new T.MeshBasicMaterial({ color: 0xff9f0a, depthTest: false, toneMapped: false }));
      marker.renderOrder = 1000; marker.scale.setScalar(r);
      marker.position.setFromMatrixPosition(bone.matrixWorld);
      scene.add(marker); added.push(marker);
    }
    return added;
  };

  const hub = new EventTarget();
  hub.addEventListener('observe', (e) => {
    const r = e.detail;
    if (!r || typeof r.render !== 'function' || !r.domElement) return;
    const render = r.render;
    r.render = function (scene, camera) {
      if (building || !scene || !scene.isScene) return render.apply(this, arguments);
      if (!r.getRenderTarget || !r.getRenderTarget()) renderers.set(r, [scene, camera]);
      if (!found) scene.traverseVisible(o => {
        if (!found && o.isMesh && !flat(o)) { found = true; window.webkit?.messageHandlers?.lds3d?.postMessage(true); paint(); load(true); }
      });
      still(scene, camera);
      const onScreen = !(r.getRenderTarget && r.getRenderTarget());
      if (onScreen && camera && camera.fov !== 90) shown = scene;
      if (onScreen && !counting) counting = setTimeout(() => { counting = 0; count(scene); }, 500);
      // Hidden parts leave the camera's layer (their children stay); the picked part gets a box around it.
      const unseen = [];
      if (hiddenParts.length || solo !== null) scene.traverse(o => {
        if (!o.isMesh && !o.isPoints && !o.isLine) return;
        const id = pathOf(o, scene);
        if (hiddenParts.some(x => within(id, x)) || (solo !== null && !within(id, solo))) { unseen.push([o, o.layers.mask]); o.layers.mask = 0; }
      });
      if (custom && custom.playing && onScreen) {
        const now = realNow();
        if (now !== lastCustom) { custom.mixer.update(Math.min((now - lastCustom) / 1000, 0.1)); lastCustom = now; }
      } else if (onScreen) poseBones(scene);
      const outlines = onScreen ? rigOverlay(scene) : [];
      if (T && onScreen) picked.forEach(id => {
        const target = partAt(scene, id);
        if (!target) return;
        const outline = new T.Box3Helper(new T.Box3().setFromObject(target), 0x8b7cf6);
        outline.material.depthTest = false; outline.material.toneMapped = false; outline.__tmp = true;
        outlines.push(outline);
      });
      outlines.forEach(o => scene.add(o));
      const rep = mats && mats[mode], swapped = [];
      if (rep && mode === 'depth' && camera && T) {
        const b = extent(scene);
        if (b) { const d = camera.position.distanceTo(b.centre); rep.uniforms.near.value = Math.max(d - b.radius, 0.001); rep.uniforms.far.value = d + b.radius; }
      }
      if (rep) scene.traverseVisible(o => {
        if (o.isMesh && !(flat(o) && [].concat(o.material).some(m => m.isShaderMaterial))) { swapped.push([o, o.material]); o.material = rep; }
      });
      let moved = null, undress = null, lens = null;
      if (camera && camera.fov !== 90) {
        if (camCmd && T && onScreen) { try { moveCamera(scene, camera, camCmd); } catch (e) {} camCmd = null; }
        if (camFov !== null && camera.isPerspectiveCamera && camera.fov !== camFov) {
          lens = camera.fov; camera.fov = camFov; camera.updateProjectionMatrix();
        }
        let solid = false;
        if (stage && T) {
          const memo = solids.get(scene), now = realNow();
          if (memo && now - memo.at < 1500) solid = memo.v;
          else { scene.traverseVisible(o => { if (!solid && o.isMesh && !flat(o)) solid = true; }); solids.set(scene, { at: now, v: solid }); }
        }
        if (solid) try { undress = dress(r, scene); } catch (e) {}
        view = camera;
        if (offset) { moved = offset.clone(); camera.position.add(moved); camera.updateMatrixWorld(); }
      }
      try {
        const done = render.apply(this, arguments);
        if (mode === 'wireShaded' && overlay && onScreen) {
          // A second pass draws the wire over the shaded object, pulled slightly towards the camera.
          const auto = r.autoClear, back = scene.background, env = scene.environment, fog = scene.fog, over = scene.overrideMaterial;
          r.autoClear = false; scene.background = null; scene.environment = null; scene.fog = null; scene.overrideMaterial = overlay;
          try { render.apply(this, arguments); }
          finally { r.autoClear = auto; scene.background = back; scene.environment = env; scene.fog = fog; scene.overrideMaterial = over; }
        }
        if (onScreen && pins.length && camera && camera.fov !== 90) placePins(r, scene, camera);
        if (onScreen && movable && picked.length && camera && camera.fov !== 90) draw(r, scene, camera);
        return done;
      }
      finally {
        swapped.forEach(([o, m]) => o.material = m);
        if (moved) camera.position.sub(moved);
        if (lens !== null) { camera.fov = lens; camera.updateProjectionMatrix(); }
        if (undress) undress();
        unseen.forEach(([o, mask]) => o.layers.mask = mask);
        outlines.forEach(o => { scene.remove(o); if (o.__tmp) { o.geometry.dispose(); o.material.dispose(); } });
      }
    };
  });
  window.__THREE_DEVTOOLS__ = hub;
})();
"""
