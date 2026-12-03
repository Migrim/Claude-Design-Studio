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
    var html: String                    // the main page (mirrors pages[0] for multi-page designs)
    var pages: [DesignPage]? = nil      // set when the design has several pages
    var files: [DesignFile]? = nil      // every other file in the working folder (pages are top-level .html files)
    var prompt: String
    var model: String?
    var at: Double
    var designSystem: Bool?     // legacy flag from the single-design-system version
    var designSystemID: String? // the design system this version was made with ("none"/nil = none)
    var number: Int? = nil      // permanent version number (never reused or shifted when versions are deleted)
    /// The Claude Code session that knows this version: the one that made it, or (for direct, code and page-control
    /// edits) the one that made the version it was edited from. Requests based on this version continue it.
    var session: String? = nil
    /// True when this version is exactly what that session last left in its files (false/nil after edits outside Claude).
    var fromSession: Bool? = nil
    /// The working folder (lane) that session works in (nil = "main"; variations get their own).
    var lane: String? = nil

    /// Which system to render this version with.
    var renderSystemID: String? { designSystemID ?? (designSystem == true ? DSStore.legacyID : nil) }

    var isMultiPage: Bool { (pages?.count ?? 0) > 1 }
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
    /// The sidebar project this design is in (see Folders.swift).
    var folderID: String? = nil
    /// A kind of prototype chosen on Home (see `DesignPreset`): Claude is told to use its skill.
    var preset: String? = nil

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

/// Stores each design as one JSON file in iCloud Drive/Design Studio (falls back to Application Support).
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

    /// Designs iCloud has offloaded from this Mac (only a placeholder is here); their download has been requested.
    @MainActor static var pendingDownloads: Set<String> = []

    /// Every design on disk. Offloaded iCloud files are asked to download (see `pendingDownloads`).
    @MainActor static func loadAll() -> [Project] {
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
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return Set(names.compactMap { n in
            if n.hasPrefix("."), n.hasSuffix(".json.icloud") { return String(n.dropFirst().dropLast(".json.icloud".count)) }
            return n.hasSuffix(".json") ? String(n.dropLast(5)) : nil
        })
    }

    static func load(_ id: String) -> Project? {
        guard let data = try? Data(contentsOf: url(id)), var p = try? JSONDecoder().decode(Project.self, from: data) else { return nil }
        p.ensureVersionNumbers()
        return p
    }

    static func save(_ p: Project) {
        var p = p
        p.ensureVersionNumbers()
        guard let data = try? JSONEncoder().encode(p) else { return }
        try? data.write(to: url(p.id), options: .atomic)
        syncChanged()
    }

    static func delete(_ id: String) { try? FileManager.default.removeItem(at: url(id)); syncChanged() }

    /// Tells sync that something on disk changed (it waits for things to settle before uploading).
    static func syncChanged() { Task { @MainActor in SyncEngine.shared.noteChanged() } }

    /// Moves the design file to the Trash and returns where it went (so it can be restored).
    static func trash(_ id: String) -> URL? {
        var out: NSURL?
        try? FileManager.default.trashItem(at: url(id), resultingItemURL: &out)
        syncChanged()
        return out as URL?
    }
}

struct Attachment: Identifiable, Hashable {
    let id = UUID()
    var name: String
    var mediaType: String   // image/*, application/pdf, or text/plain for text and code files
    var data: Data
    var isImage: Bool { mediaType.hasPrefix("image/") }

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
}

/// A script for the preview to run once.
struct PreviewCommand: Equatable {
    let id: Int
    let js: String
}

/// Direct element edits live in one marked block in the page: <style data-ds-edits> selector { prop: value !important; } </style>.
enum ElementCSS {
    private static let blockRe = try! NSRegularExpression(pattern: #"\s*<style data-ds-edits[^>]*>([\s\S]*?)</style>"#, options: .caseInsensitive)
    private static let ruleRe = try! NSRegularExpression(pattern: #"([^{}]+)\{([^}]*)\}"#)

    /// Rules saved in a page: selector → property → value.
    static func saved(in html: String) -> [String: [String: String]] {
        let ns = html as NSString
        guard let m = blockRe.firstMatch(in: html, range: NSRange(location: 0, length: ns.length)) else { return [:] }
        let body = ns.substring(with: m.range(at: 1))
            .replacingOccurrences(of: #"/\*[\s\S]*?\*/"#, with: "", options: .regularExpression) as NSString
        var out: [String: [String: String]] = [:]
        for r in ruleRe.matches(in: body as String, range: NSRange(location: 0, length: body.length)) {
            let sel = body.substring(with: r.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            var props: [String: String] = [:]
            for decl in body.substring(with: r.range(at: 2)).split(separator: ";") {
                let parts = decl.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                guard parts.count == 2, !parts[0].isEmpty else { continue }
                props[parts[0]] = parts[1].replacingOccurrences(of: "!important", with: "").trimmingCharacters(in: .whitespaces)
            }
            if !props.isEmpty { out[sel] = props }
        }
        return out
    }

    static func css(_ rules: [String: [String: String]]) -> String {
        rules.keys.sorted().map { sel in
            let decls = rules[sel]!.keys.sorted().map { "\($0): \(rules[sel]![$0]!) !important;" }.joined(separator: " ")
            return "\(sel) { \(decls) }"
        }.joined(separator: "\n")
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
    case dashboard, mobileApp = "mobile-app", shader3D = "three-shader"

    var id: String { rawValue }
    var skill: String { rawValue }

    var title: String {
        switch self {
        case .dashboard: "Dashboard"
        case .mobileApp: "Mobile app"
        case .shader3D: "3D & shader"
        }
    }

    var symbol: String {
        switch self {
        case .dashboard: "chart.bar.xaxis"
        case .mobileApp: "iphone"
        case .shader3D: "cube.transparent"
        }
    }

    var subtitle: String {
        switch self {
        case .dashboard: "A working data tool: KPIs, charts, filterable tables, detail drawers."
        case .mobileApp: "Clickable iPhone app screens in a realistic device frame."
        case .shader3D: "A page with a live WebGL shader or Three.js scene."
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
            "A landing page for a music label with a flowing aurora shader hero…",
            "A product page for headphones with a slowly turning 3D model…",
            "A portfolio intro with a particle field that reacts to the mouse…",
            "A 404 page with a glitchy gradient mesh and one clear way back…",
            "A weather site whose hero is a live shader sky…",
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
