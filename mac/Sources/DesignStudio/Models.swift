import ImageIO
import AppKit
import Foundation

/// One page of a multi-page design (e.g. index.html, signup.html).
struct DesignPage: Codable, Hashable {
    var name: String
    var title: String
    var html: String
}

/// Any other file of a design's working folder (stylesheets, scripts, images, CLAUDE.md, …), saved with the version.
struct DesignFile: Codable, Hashable {
    var path: String          // relative to the working folder, e.g. "styles.css" or "assets/logo.svg"
    var text: String? = nil   // text files
    var data: Data? = nil     // binary files
    var size: Int { text?.utf8.count ?? data?.count ?? 0 }
    var bytes: Data { text.map { Data($0.utf8) } ?? data ?? Data() }
}

struct DesignVersion: Codable, Hashable {
    /// Pages and files, loaded from disk when first used (see VersionBody).
    private(set) var body: VersionBody
    var html: String {                  // the main page (mirrors pages[0] for multi-page designs)
        get { body.shown.html }
        set { change { $0.html = newValue } }
    }
    var pages: [DesignPage]? {          // set when the design has several pages
        get { body.shown.pages }
        set { change { $0.pages = newValue } }
    }
    var files: [DesignFile]? {          // every other file in the working folder (pages are top-level .html files)
        get { body.shown.files }
        set { change { $0.files = newValue } }
    }
    var prompt: String
    var model: String?
    var at: Double
    var designSystem: Bool?     // legacy flag from the single-design-system version
    var designSystemID: String? // the design system this version was made with ("none"/nil = none)
    var number: Int?            // permanent version number (never reused or shifted when versions are deleted)
    /// The Claude Code session that knows this version: the one that made it, or (for direct, code and page-control
    /// edits) the one that made the version it was edited from. Requests based on this version continue it.
    var session: String?
    /// True when this version is exactly what that session last left in its files (false/nil after edits outside Claude).
    var fromSession: Bool?
    /// The working folder (lane) that session works in (nil = "main"; variations get their own).
    var lane: String?

    init(html: String, pages: [DesignPage]? = nil, files: [DesignFile]? = nil, prompt: String, model: String? = nil, at: Double,
         designSystem: Bool? = nil, designSystemID: String? = nil, number: Int? = nil, session: String? = nil,
         fromSession: Bool? = nil, lane: String? = nil) {
        body = VersionBody(.init(html: html, pages: pages, files: files))
        self.prompt = prompt; self.model = model; self.at = at; self.designSystem = designSystem; self.designSystemID = designSystemID
        self.number = number; self.session = session; self.fromSession = fromSession; self.lane = lane
    }

    private mutating func change(_ edit: (inout VersionBody.Content) -> Void) {
        // An unreadable body is left alone: replacing it with a partial one would lose the version.
        guard var c = try? body.content() else { return }
        edit(&c)
        body = VersionBody(c)
    }

    private enum CodingKeys: String, CodingKey {
        case html, pages, files, body, prompt, model, at, designSystem, designSystemID, number, session, fromSession, lane
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let folder = decoder.userInfo[VersionBody.folderKey] as? URL, c.contains(.body) {
            body = VersionBody(try c.decode(VersionBody.Ref.self, forKey: .body), in: folder)
        } else {
            body = VersionBody(.init(html: try c.decode(String.self, forKey: .html),
                                     pages: try c.decodeIfPresent([DesignPage].self, forKey: .pages),
                                     files: try c.decodeIfPresent([DesignFile].self, forKey: .files)))
        }
        prompt = try c.decode(String.self, forKey: .prompt)
        model = try c.decodeIfPresent(String.self, forKey: .model)
        at = try c.decode(Double.self, forKey: .at)
        designSystem = try c.decodeIfPresent(Bool.self, forKey: .designSystem)
        designSystemID = try c.decodeIfPresent(String.self, forKey: .designSystemID)
        number = try c.decodeIfPresent(Int.self, forKey: .number)
        session = try c.decodeIfPresent(String.self, forKey: .session)
        fromSession = try c.decodeIfPresent(Bool.self, forKey: .fromSession)
        lane = try c.decodeIfPresent(String.self, forKey: .lane)
    }

    /// Inline (the whole version, as sync and older files have it) unless the coder names a version folder.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if let folder = encoder.userInfo[VersionBody.folderKey] as? URL {
            try c.encode(body.store(in: folder), forKey: .body)
        } else {
            let content = try body.content()
            try c.encode(content.html, forKey: .html)
            try c.encodeIfPresent(content.pages, forKey: .pages)
            try c.encodeIfPresent(content.files, forKey: .files)
        }
        try c.encode(prompt, forKey: .prompt)
        try c.encodeIfPresent(model, forKey: .model)
        try c.encode(at, forKey: .at)
        try c.encodeIfPresent(designSystem, forKey: .designSystem)
        try c.encodeIfPresent(designSystemID, forKey: .designSystemID)
        try c.encodeIfPresent(number, forKey: .number)
        try c.encodeIfPresent(session, forKey: .session)
        try c.encodeIfPresent(fromSession, forKey: .fromSession)
        try c.encodeIfPresent(lane, forKey: .lane)
    }

    static func == (a: DesignVersion, b: DesignVersion) -> Bool {
        a.prompt == b.prompt && a.at == b.at && a.number == b.number && a.model == b.model && a.designSystem == b.designSystem
            && a.designSystemID == b.designSystemID && a.session == b.session && a.fromSession == b.fromSession && a.lane == b.lane
            && a.body.isSame(as: b.body)
    }

    /// Leaves the content out, so hashing a design never reads its versions.
    func hash(into h: inout Hasher) { h.combine(number); h.combine(at); h.combine(prompt) }

    /// Which system to render this version with.
    var renderSystemID: String? { designSystemID ?? (designSystem == true ? DSStore.legacyID : nil) }

    var isMultiPage: Bool { body.pageCount > 1 }
    /// HTML of a page by file name (nil/unknown = the main page).
    func html(page name: String?) -> String {
        guard let name, let p = pages?.first(where: { $0.name == name }) else { return html }
        return p.html
    }

    /// A page ready to show on its own: the stylesheets, scripts and images it uses from the version's files inlined.
    func standalone(_ pageHTML: String) -> String {
        guard let files, !files.isEmpty else { return pageHTML }
        return Workspace.inline(pageHTML, files: files)
    }
}

struct ChatMessage: Codable, Hashable, Identifiable {
    var role: String            // "user" | "assistant" | "note" | "command" (a slash command's output, never sent to Claude)
    var text: String
    var attachments: Int?
    var version: Int?           // 1-based version produced by this message
    var at: Double
    var truncated: Bool?
    var sources: [String]? = nil   // design-system chat: repos/folders used for this request
    var files: [String]? = nil     // design-system chat: files Claude changed
    var element: String? = nil     // the selected element the request was about (e.g. "h1.hero-title")
    var steps: [AgentStep]? = nil  // what Claude did for this reply: thinking, notes, tool calls with results and diffs
    var plan: [PlanItem]? = nil    // Claude's to-do list for this request, as it ended
    var duration: Double? = nil    // seconds Claude worked on it
    var baseVersion: Int? = nil    // the version this reply's changes were made on (for "View changes")
    var copyText: String? = nil    // a "Copy prompt" button under a command's output (the Claude Code handoff)
    var attached: [String]? = nil  // names of the attached files
    var exportPath: String? = nil  // role "export": the file or folder an export saved
    var id: String { "\(role)-\(at)-\(text.hashValue)" }
}

/// One step of Claude's work on a request, as shown in the chat transcript.
struct AgentStep: Codable, Hashable, Identifiable {
    enum Kind: String, Codable { case thinking, text, tool, user }   // user: a message sent while Claude worked
    var id: String
    var kind: Kind
    var tool: String? = nil        // Read, Write, Edit, Glob, Grep, Plan, …
    var title: String = ""         // "Edited index.html"
    var detail: String? = nil      // e.g. a search pattern or folder
    var text: String? = nil        // thinking or text (kind .thinking / .text)
    var output: String? = nil      // the tool's result, shortened
    var failed: Bool? = nil
    var running: Bool? = nil       // live only
    var hunks: [DiffHunk]? = nil   // what an Edit/Write changed
    var added: Int? = nil
    var removed: Int? = nil
    var images: [String]? = nil    // screenshots Claude looked at (files Claude Code keeps with the session)
    var children: [AgentStep]? = nil   // a subagent's own steps (kind .tool, tool "Agent")
    var command: String? = nil     // Bash: the full command
    var t0: Double? = nil          // when the call began (ms since 1970)
    var ms: Int? = nil             // how long the call took
}

/// A unified-diff hunk: lines start with " ", "-" or "+".
struct DiffHunk: Codable, Hashable {
    var oldStart: Int
    var newStart: Int
    var lines: [String]
}

/// One item of Claude's to-do list (its plan.md checklist).
/// Tokens a conversation's context holds after its last turn, and how many fit.
struct ContextUse: Codable, Hashable {
    var used: Int
    var window: Int
    var fraction: Double { window > 0 ? min(1, Double(used) / Double(window)) : 0 }
}

struct PlanItem: Codable, Hashable {
    var text: String
    var done: Bool
    var active: Bool? = nil     // being worked on (its "doing" form is the text then)

    /// Reads a Markdown checklist ("- [ ] step" / "- [x] step").
    static func parse(_ md: String) -> [PlanItem] {
        md.components(separatedBy: .newlines).compactMap { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            for (mark, done) in [("- [ ] ", false), ("- [x] ", true), ("- [X] ", true), ("* [ ] ", false), ("* [x] ", true)] where t.hasPrefix(mark) {
                let text = String(t.dropFirst(mark.count)).trimmingCharacters(in: .whitespaces)
                return text.isEmpty ? nil : PlanItem(text: text, done: done)
            }
            return nil
        }
    }
}

struct Project: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var createdAt: Double
    var updatedAt: Double
    var messages: [ChatMessage]
    var versions: [DesignVersion]
    var designSystemID: String?     // per-design choice; nil = use the default system
    var variations: [Int]? = nil    // version numbers of the latest set of variations
    var lastVersionNumber: Int? = nil // highest number ever given out, so deleted numbers aren't reused
    var summary: String? = nil      // one-line description, generated by Claude when the design is created
    var kind: String? = nil         // DesignType storage: "deck" = presentation; nil = prototype
    var comments: [DesignComment]? = nil   // notes pinned on elements (open and resolved)
    var codebase: String? = nil     // repo/folder this design was started from ("owner/repo" or a path)
    var codebaseDir: String? = nil  // local pruned copy Claude can read on every request
    var archivedAt: Double? = nil   // set while the design is archived (ms since 1970)
    /// A Claude session whose last turn was stopped or thrown away (its memory of the files is out of date).
    var interruptedSession: String? = nil
    /// How full each Claude conversation's context is, by session id.
    var contexts: [String: ContextUse]? = nil
    /// The next request starts a new Claude conversation (the user asked for a fresh start).
    var freshSession: Bool? = nil
    /// After /clear: chat messages up to this time are never sent to Claude again.
    var historyStart: Double? = nil
    /// Tool rules the user chose "Always allow" for in this design (e.g. "Bash(npm install:*)"), passed to every run.
    var allowedRules: [String]? = nil
    /// Other designs this one builds on (ids): Claude reads their latest version, e.g. a flyer for an app design.
    var references: [String]? = nil
    /// Assets of the asset library this design uses (everything, some folders or single assets).
    var assetUse: AssetUse? = nil
    /// The sidebar project this design is in (see Folders.swift).
    var folderID: String? = nil
    /// A kind of prototype chosen on Home (see `DesignPreset`): Claude is told to use its skill.
    var preset: String? = nil
    /// Collaboration: true = kept readable in the cloud, so people it is shared with can preview, comment and edit it
    /// on one-auth.net. nil = follows the account default (Settings → Account & Sync). Everything else is encrypted.
    var collab: Bool? = nil

    var isArchived: Bool { archivedAt != nil }

    var isDeck: Bool { type == .presentation }
    var isPrint: Bool { type == .document || type == .flyer }
    var isMotion: Bool { type == .motion }
    var type: DesignType {
        get { DesignType.from(kind) }
        set { kind = newValue.storedKind }
    }

    static func new(name: String) -> Project {
        let now = Date().timeIntervalSince1970 * 1000
        return Project(id: UUID().uuidString.lowercased(), name: name, createdAt: now, updatedAt: now, messages: [], versions: [])
    }
}

extension Project {
    /// 3D objects and shaders are shown as types of their own (underneath they work like prototypes).
    var ownKind: DesignPreset? {
        preset.flatMap(DesignPreset.init(rawValue:)).flatMap { $0.isOwnType && type == .prototype ? $0 : nil }
    }
    var typeTitle: String { ownKind?.title ?? type.title }

    /// The permanent number of the version at an index.
    func number(at i: Int) -> Int { versions.indices.contains(i) ? (versions[i].number ?? i + 1) : i + 1 }
    /// Index of the version with this number (nil if it was deleted).
    func index(ofNumber n: Int) -> Int? { versions.firstIndex { $0.number == n } }

    /// Gives numbers to versions that have none (older designs: 1, 2, 3… in order).
    mutating func ensureVersionNumbers() {
        var last = 0
        for i in versions.indices {
            if let n = versions[i].number { last = max(last, n) } else { last += 1; versions[i].number = last }
        }
        lastVersionNumber = max(lastVersionNumber ?? 0, last)
    }

    /// Adds a version with the next number and returns that number.
    @discardableResult
    mutating func addVersion(_ v: DesignVersion) -> Int {
        ensureVersionNumbers()
        var v = v
        let n = (lastVersionNumber ?? 0) + 1
        v.number = n
        lastVersionNumber = n
        versions.append(v)
        return n
    }
}

/// Stores each design as a JSON file (chat and version list) plus one file per version's content, in
/// iCloud Drive/Design Studio (falls back to Application Support). Writing happens in the background, in order;
/// everything that reads or removes files waits for pending writes first.
enum Store {
    static let folder: URL = {
        let fm = FileManager.default
        let icloud = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
        let base: URL
        if let o = ProcessInfo.processInfo.environment["DESIGN_STUDIO_DATA"], !o.isEmpty {   // tests: a folder of their own
            base = URL(fileURLWithPath: o).appendingPathComponent("designs")
        } else if fm.fileExists(atPath: icloud.path) {
            base = icloud.appendingPathComponent("Design Studio")
        } else {
            base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Design Studio")
        }
        try? fm.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }()

    static func url(_ id: String) -> URL { folder.appendingPathComponent("\(id).json") }
    static func versionsFolder(_ id: String) -> URL { folder.appendingPathComponent("Versions/\(id)", isDirectory: true) }

    private static let writer = DispatchQueue(label: "designstudio.store", qos: .userInitiated)

    /// Waits until every save so far is on disk.
    static func flush() { writer.sync {} }

    /// Where a design file in the old, single-file layout is kept before it is first rewritten.
    static var backups: URL {
        let env = ProcessInfo.processInfo.environment["DESIGN_STUDIO_DATA"]
        let base = env.flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Design Studio")
        return base.appendingPathComponent("Backups/single-file", isDirectory: true)
    }

    /// Designs iCloud has offloaded from this Mac (only a placeholder is here); their download has been requested.
    @MainActor static var pendingDownloads: Set<String> = []

    /// Every design on disk. Offloaded iCloud files are asked to download (see `pendingDownloads`).
    @MainActor static func loadAll() -> [Project] {
        flush()
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var out: [Project] = []
        for f in files {
            let name = f.lastPathComponent
            if name.hasPrefix("."), name.hasSuffix(".json.icloud") {
                // ".<id>.json.icloud" placeholder: fetch the real file.
                let id = String(name.dropFirst().dropLast(".json.icloud".count))
                try? fm.startDownloadingUbiquitousItem(at: url(id))
                pendingDownloads.insert(id)
            } else if f.pathExtension == "json" {
                if let p = load(f.deletingPathExtension().lastPathComponent) { out.append(p) }
                else { NSLog("Design Studio: couldn't read design file %@ (left untouched)", name) }
            }
        }
        return out.sorted { $0.updatedAt > $1.updatedAt }
    }

    /// IDs of every design file here, including ones iCloud has offloaded.
    static func allIDs() -> Set<String> {
        flush()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return Set(names.compactMap { n in
            if n.hasPrefix("."), n.hasSuffix(".json.icloud") { return String(n.dropFirst().dropLast(".json.icloud".count)) }
            return n.hasSuffix(".json") ? String(n.dropLast(5)) : nil
        })
    }

    /// The design, without reading its versions' content. nil if the file, or any version file it names, isn't here
    /// (yet): iCloud may bring them in any order, so missing ones are asked for and the design is tried again later.
    @MainActor static func load(_ id: String) -> Project? {
        flush()
        let versions = versionsFolder(id)
        let decoder = JSONDecoder(); decoder.userInfo[VersionBody.folderKey] = versions
        guard let data = try? Data(contentsOf: url(id)), var p = try? decoder.decode(Project.self, from: data) else { return nil }
        let fm = FileManager.default
        var complete = true
        for v in p.versions where !v.body.isLoaded {
            guard let h = v.body.knownHash else { continue }
            let file = VersionBody.file(h, in: versions)
            if !fm.fileExists(atPath: file.path) { complete = false; try? fm.startDownloadingUbiquitousItem(at: file) }
        }
        guard complete else {
            pendingDownloads.insert(id)
            return nil
        }
        p.ensureVersionNumbers()
        return p
    }

    static func save(_ p: Project) {
        var p = p
        p.ensureVersionNumbers()
        writer.async { [p] in
            do { try write(p) }
            catch {
                NSLog("Design Studio: couldn't save design %@: %@", p.id, error.localizedDescription)
                let name = p.name, why = error.localizedDescription
                Task { @MainActor in
                    guard let app = AppModel.shared, app.error == nil else { return }
                    app.error = "Couldn't save “\(name)”: \(why) Your latest changes may be lost if you quit."
                }
            }
            syncChanged()
        }
    }

    private static func write(_ p: Project) throws {
        let file = url(p.id), versions = versionsFolder(p.id), fm = FileManager.default
        if fm.fileExists(atPath: file.path), !fm.fileExists(atPath: versions.path) {   // first rewrite of an old file
            let copy = backups.appendingPathComponent("\(p.id).json")
            if !fm.fileExists(atPath: copy.path) {
                try fm.createDirectory(at: backups, withIntermediateDirectories: true)
                try fm.copyItem(at: file, to: copy)
            }
        }
        try fm.createDirectory(at: versions, withIntermediateDirectories: true)
        let encoder = JSONEncoder(); encoder.userInfo[VersionBody.folderKey] = versions
        try encoder.encode(p).write(to: file, options: .atomic)   // after its version files, so it never names a missing one
    }

    static func delete(_ id: String) {
        flush()
        try? FileManager.default.removeItem(at: url(id))
        try? FileManager.default.removeItem(at: versionsFolder(id))
        syncChanged()
    }

    /// Removes version files no design refers to any more (deleted or pruned versions). Only old ones, and only at
    /// launch: an undo may still need a recent one, and another Mac's design file may not have arrived yet.
    static func removeUnusedVersions(of projects: [Project]) {
        let used = projects.map { ($0.id, Set($0.versions.compactMap { $0.body.knownHash })) }
        writer.async {
            let fm = FileManager.default, limit = Date().addingTimeInterval(-30 * 86_400)
            for (id, hashes) in used {
                let dir = versionsFolder(id)
                for f in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
                where f.pathExtension == "json" && !hashes.contains(f.deletingPathExtension().lastPathComponent) {
                    if let d = try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, d < limit {
                        try? fm.removeItem(at: f)
                    }
                }
            }
        }
    }

    /// Tells sync that something on disk changed (it waits for things to settle before uploading).
    static func syncChanged() { Task { @MainActor in SyncEngine.shared.noteChanged() } }

    /// Moves the design file to the Trash and returns where it went (so it can be restored).
    @MainActor static func trash(_ id: String) -> URL? {
        // What goes to the Trash is complete on its own: every version back inside the one file.
        if let p = load(id), let whole = try? JSONEncoder().encode(p) { try? whole.write(to: url(id), options: .atomic) }
        var out: NSURL?
        do { try FileManager.default.trashItem(at: url(id), resultingItemURL: &out) }
        catch {
            // The Trash refused it (full disk, permissions): remove the file so the design doesn't come back at the
            // next launch. Undo then rewrites it from memory.
            NSLog("Design Studio: couldn't move design %@ to the Trash: %@", id, error.localizedDescription)
            try? FileManager.default.removeItem(at: url(id))
            if FileManager.default.fileExists(atPath: url(id).path) {
                AppModel.shared?.error = "Couldn't delete the design: \(error.localizedDescription)"
            }
        }
        syncChanged()
        return out as URL?
    }
}

struct Attachment: Identifiable, Hashable {
    let id = UUID()
    var name: String
    var mediaType: String   // image/*, application/pdf, or text/plain for text and code files
    var data: Data
    var preview: Data? = nil   // 3D models: rendered views (PNG or JPEG)
    var info = ""              // 3D models: size, parts, triangles
    var loading = false        // 3D models: the views are still being rendered
    var isImage: Bool { mediaType.hasPrefix("image/") }
    var isModel: Bool { mediaType.hasPrefix("model/") }

    @MainActor private static let thumbnails = NSCache<NSString, NSImage>()

    /// A small copy of an image for its chip, made once instead of decoding the full image on every redraw.
    @MainActor var thumbnail: NSImage? {
        let key = "\(id)-\(data.count)" as NSString
        if let img = Self.thumbnails.object(forKey: key) { return img }
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceThumbnailMaxPixelSize: 160] as CFDictionary
        let small = CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, options) }
        guard let img = small.map({ NSImage(cgImage: $0, size: .zero) }) ?? NSImage(data: data) else { return nil }
        Self.thumbnails.setObject(img, forKey: key)
        return img
    }

    /// What is sent to Claude for this attachment.
    var contentBlocks: [[String: Any]] {
        guard isModel else { return [contentBlock] }
        var out: [[String: Any]] = [["type": "text", "text": ModelImport.note(self)]]
        if let p = preview {
            out.append(["type": "image", "source": ["type": "base64", "media_type": p.first == 0x89 ? "image/png" : "image/jpeg", "data": p.base64EncodedString()]])
        }
        return out
    }

    /// The content block sent to Claude for this attachment.
    var contentBlock: [String: Any] {
        if isImage {
            return ["type": "image", "source": ["type": "base64", "media_type": mediaType, "data": data.base64EncodedString()]]
        }
        if mediaType == "application/pdf" {
            return ["type": "document", "source": ["type": "base64", "media_type": mediaType, "data": data.base64EncodedString()],
                    "title": name]
        }
        let text = String(decoding: data, as: UTF8.self)
        return ["type": "text", "text": "<attached_file name=\"\(name)\">\n\(text)\n</attached_file>"]
    }
}

struct ElementSelection: Hashable {
    var selector: String
    var html: String
    var tag: String
    var context: String = ""   // rendered size, position and key computed styles
    var styles: [String: String] = [:]   // computed values of the properties the Edit panel offers
    var inner: String = ""               // innerHTML (for text edits)
    var leaf: Bool = false               // only text inside (its text can be edited in the panel)
    var parent: String = ""              // selector of the parent element ("" = none)
    var label: String = ""               // e.g. "h1.hero-title"
    var place: ElementPlace? = nil       // where it is in the page's source
    var similar: [SimilarElements] = []  // selectors that also match other elements
}

struct ElementPlace: Hashable {
    var tag: String
    var index: Int      // among the page's elements of this tag
    var classes: String
    var id: String
}

struct SimilarElements: Hashable {
    var selector: String
    var count: Int
}

/// A script for the preview to run once.
struct PreviewCommand: Equatable {
    let id: Int
    let js: String
}

/// Direct element edits live in one marked block in the page: <style data-ds-edits> selector { prop: value !important; } </style>.
enum ElementCSS {
    private static let blockRe = try! NSRegularExpression(pattern: #"\s*<style data-ds-edits[^>]*>([\s\S]*?)</style>"#, options: .caseInsensitive)

    /// A rule for some screens only is keyed "@media (…) >> selector".
    static let mediaSeparator = " >> "

    /// Rules saved in a page: selector → property → value.
    static func saved(in html: String) -> [String: [String: String]] {
        let ns = html as NSString
        guard let m = blockRe.firstMatch(in: html, range: NSRange(location: 0, length: ns.length)) else { return [:] }
        let body = ns.substring(with: m.range(at: 1))
            .replacingOccurrences(of: #"/\*[\s\S]*?\*/"#, with: "", options: .regularExpression)
        var out: [String: [String: String]] = [:]
        read(body, prefix: "", into: &out)
        return out
    }

    private static func read(_ css: String, prefix: String, into out: inout [String: [String: String]]) {
        var prelude = "", body = "", depth = 0
        for c in css {
            if c == "{" { depth += 1; if depth == 1 { continue } }
            if c == "}" {
                depth -= 1
                if depth == 0 {
                    let sel = prelude.trimmingCharacters(in: .whitespacesAndNewlines)
                    if sel.hasPrefix("@media") {
                        read(body, prefix: sel + mediaSeparator, into: &out)
                    } else {
                        var props: [String: String] = [:]
                        for decl in body.split(separator: ";") {
                            let parts = decl.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                            guard parts.count == 2, !parts[0].isEmpty else { continue }
                            props[parts[0]] = parts[1].replacingOccurrences(of: "!important", with: "").trimmingCharacters(in: .whitespaces)
                        }
                        if !props.isEmpty { out[prefix + sel] = props }
                    }
                    prelude = ""; body = ""
                    continue
                }
            }
            if depth == 0 { prelude.append(c) } else { body.append(c) }
        }
    }

    static func css(_ rules: [String: [String: String]]) -> String {
        func rule(_ sel: String, _ props: [String: String]) -> String {
            let decls = props.keys.sorted().map { "\($0): \(props[$0]!) !important;" }.joined(separator: " ")
            return "\(sel) { \(decls) }"
        }
        var plain: [String] = [], media: [String: [String]] = [:]
        for key in rules.keys.sorted() {
            if let r = key.range(of: mediaSeparator), key.hasPrefix("@media") {
                media[String(key[..<r.lowerBound]), default: []].append(rule(String(key[r.upperBound...]), rules[key]!))
            } else {
                plain.append(rule(key, rules[key]!))
            }
        }
        // Screen-size rules last, so they win over the ones for all screens.
        return (plain + media.keys.sorted().map { "\($0) {\n\(media[$0]!.joined(separator: "\n"))\n}" }).joined(separator: "\n")
    }

    /// Replaces the page's block with these rules (adds it before </head>, removes it when empty).
    static func write(_ rules: [String: [String: String]], into html: String) -> String {
        let ns = html as NSString
        let block = rules.isEmpty ? "" : "\n<style data-ds-edits>\n/* Direct edits made in Design Studio */\n\(css(rules))\n</style>"
        if let m = blockRe.firstMatch(in: html, range: NSRange(location: 0, length: ns.length)) {
            return ns.replacingCharacters(in: m.range, with: block)
        }
        guard !block.isEmpty else { return html }
        if let r = html.range(of: "</head>", options: .caseInsensitive) {
            var out = html; out.insert(contentsOf: block, at: r.lowerBound); return out
        }
        return block + "\n" + html
    }
}

/// What kind of thing a design is. Each type gets its own tab on the home screen,
/// its own prompt addendum and its own chip in the library. Add new cases here.
/// Kinds of prototype with their own entry on Home. They are prototypes (same files, preview and exports) that start
/// from a built-in skill; the skill carries the seed, patterns and checklist.
enum DesignPreset: String, CaseIterable, Identifiable {
    case dashboard, mobileApp = "mobile-app", shader3D = "three-shader", shader

    var id: String { rawValue }
    var skill: String { rawValue }
    /// Listed as a type, not as a kind of prototype.
    var isOwnType: Bool { self == .shader3D || self == .shader }

    var title: String {
        switch self {
        case .dashboard: "Dashboard"
        case .mobileApp: "Mobile app"
        case .shader3D: "3D object"
        case .shader: "Shader"
        }
    }

    var symbol: String {
        switch self {
        case .dashboard: "chart.bar.xaxis"
        case .mobileApp: "iphone"
        case .shader3D: "cube.transparent"
        case .shader: "water.waves"
        }
    }

    var subtitle: String {
        switch self {
        case .dashboard: "A working data tool: KPIs, charts, filterable tables, detail drawers."
        case .mobileApp: "Clickable iPhone app screens in a realistic device frame."
        case .shader3D: "Just a 3D object, filling the canvas."
        case .shader: "Just a live shader, filling the canvas."
        }
    }

    var placeholder: String { examples[0] }

    var examples: [String] {
        switch self {
        case .dashboard: [
            "A dark-mode analytics dashboard for a podcast network…",
            "An admin panel for a small online shop: orders, customers, refunds…",
            "A finance overview for a freelancer: income, invoices, tax set-aside…",
            "A server monitoring wall with incidents and uptime per service…",
            "A sales pipeline board with filters, forecasts and a rep leaderboard…",
        ]
        case .mobileApp: [
            "A habit tracker with streaks: onboarding, today, stats…",
            "A recipe app: browse, filter by diet, then cook step by step…",
            "A banking app: balance, send money, transaction details…",
            "A plant-care app with reminders and a photo diary…",
            "A ride-sharing app: pick-up, driver on the way, trip summary…",
        ]
        case .shader3D: [
            "A glass app icon that slowly turns…",
            "A pair of over-ear headphones in brushed aluminium…",
            "A chunky 3D logo made of soft matte clay…",
            "A little rocket in glossy toy plastic…",
            "A mechanical keyboard keycap, glossy and translucent…",
        ]
        case .shader: [
            "A flowing aurora in deep blue and green…",
            "Soft gradient blobs that drift toward the pointer…",
            "Water ripples spreading from the mouse…",
            "A warped technical grid with a quiet glow…",
            "A warm sunset haze with fine film grain…",
        ]
        }
    }
}

enum DesignType: String, CaseIterable, Identifiable {
    case prototype, presentation, wireframe, document, flyer, motion

    var id: String { rawValue }

    var title: String {
        switch self {
        case .prototype: "Prototype"
        case .presentation: "Presentation"
        case .wireframe: "Wireframe"
        case .document: "Document"
        case .flyer: "Flyer"
        case .motion: "Motion"
        }
    }

    var symbol: String {
        switch self {
        case .prototype: "rectangle.on.rectangle"
        case .presentation: "rectangle.inset.filled.and.person.filled"
        case .wireframe: "square.dashed"
        case .document: "doc.richtext"
        case .flyer: "doc.text.image"
        case .motion: "play.rectangle"
        }
    }

    var subtitle: String {
        switch self {
        case .prototype: "Clickable HTML: working buttons, links, forms and screens."
        case .presentation: "A 16:9 slide deck to present full screen or export as PDF / PowerPoint."
        case .wireframe: "Low-fidelity greyscale layout: structure and flow before visual style."
        case .document: "A printable multi-page document (A4 or Letter): reports, proposals, one-pagers, CVs. Exports as PDF."
        case .flyer: "A single printed piece: flyer, poster, postcard or handout. Exports as print-ready PDF."
        case .motion: "A short animation: title sequence, logo reveal, kinetic type or animated post, with a play, scrub and loop player."
        }
    }

    var placeholder: String {
        switch self {
        case .prototype: "A calm pricing page for a note-taking app…"
        case .presentation: "A 10-slide investor pitch for a solar-powered cargo bike startup…"
        case .wireframe: "Wireframe the onboarding flow for a habit tracker app…"
        case .document: "A 6-page project proposal for a community garden…"
        case .flyer: "An A5 flyer for a Saturday flea market in the old town…"
        case .motion: "An 8-second logo reveal for a coffee roaster, warm and playful…"
        }
    }

    /// Example requests the Home prompt box types out one after another.
    var examples: [String] {
        switch self {
        case .prototype: [
            "A calm pricing page for a note-taking app…",
            "A checkout flow for an indie coffee roaster, cart to confirmation…",
            "A dark-mode analytics dashboard for a podcast network…",
            "An onboarding flow for a language-learning app with streaks…",
            "A landing page for a privacy-first VPN, with a live speed test…",
            "A recipe app: browse, filter by diet, then cook step by step…",
            "A booking page for a small yoga studio with a weekly timetable…",
            "A settings screen for a smart-home app, with rooms and devices…",
            "A portfolio site for an architecture studio, big photos, few words…",
            "A kanban board for a five-person design team…",
        ]
        case .presentation: [
            "A 10-slide investor pitch for a solar-powered cargo bike startup…",
            "A quarterly business review for a SaaS support team…",
            "A conference talk on why design systems fail, with diagrams…",
            "An onboarding deck for new engineers joining a fintech…",
            "A product launch keynote for a minimalist e-reader…",
            "A 6-slide case study of a hospital app redesign…",
            "A board update: growth, burn, hiring and next quarter's bets…",
        ]
        case .wireframe: [
            "Wireframe the onboarding flow for a habit tracker app…",
            "Wireframe a marketplace listing page with filters and a map…",
            "Wireframe the signup and first-run flow of a team chat app…",
            "Wireframe an admin panel for managing orders and refunds…",
            "Wireframe a mobile banking home screen and transfer flow…",
            "Wireframe a help center: search, categories and an article…",
        ]
        case .document: [
            "A 6-page project proposal for a community garden…",
            "A one-page product spec sheet for a smart thermostat…",
            "An annual report for a small nonprofit, with charts…",
            "A two-page CV for a senior product designer…",
            "A brand guidelines booklet for a craft brewery…",
            "A restaurant menu with starters, mains, desserts and wine…",
        ]
        case .flyer: [
            "An A5 flyer for a Saturday flea market in the old town…",
            "An A3 concert poster for a jazz trio's spring tour…",
            "A launch flyer for this app, with a QR code to the download page…",
            "A postcard inviting neighbours to a street party…",
            "An event handout for a design meetup: agenda, speakers, venue map…",
            "A gym opening flyer with a first-month discount…",
        ]
        case .motion: [
            "An 8-second logo reveal for a coffee roaster, warm and playful…",
            "Kinetic typography for the line “Make something people want”…",
            "A vertical story announcing a summer sale, with bouncy price tags…",
            "A looping loader animation for a banking app, calm and precise…",
            "A product teaser for a smart lamp: light sweeps over the shape…",
            "An animated explainer of how a heat pump works, in four beats…",
        ]
        }
    }

    /// Value saved in Project.kind (nil keeps older prototype files unchanged).
    var storedKind: String? {
        switch self {
        case .prototype: nil
        case .presentation: "deck"
        case .wireframe: "wireframe"
        case .document: "document"
        case .flyer: "flyer"
        case .motion: "motion"
        }
    }

    static func from(_ kind: String?) -> DesignType {
        allCases.first { $0.storedKind == kind } ?? .prototype
    }
}
