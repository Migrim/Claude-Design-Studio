import Foundation
import AppKit
import SwiftUI

// MARK: - Model

struct DSAsset: Codable, Hashable, Identifiable {
    var file: String
    var description: String = ""
    var id: String { file }

    var isImage: Bool { ["png", "jpg", "jpeg", "gif", "webp", "svg"].contains(ext) }
    var isFont: Bool { ["woff2", "woff", "ttf", "otf"].contains(ext) }
    var ext: String { (file as NSString).pathExtension.lowercased() }
    var mime: String {
        switch ext {
        case "png": "image/png"; case "jpg", "jpeg": "image/jpeg"; case "gif": "image/gif"; case "webp": "image/webp"
        case "svg": "image/svg+xml"; case "woff2": "font/woff2"; case "woff": "font/woff"; case "ttf": "font/ttf"; case "otf": "font/otf"
        default: "application/octet-stream"
        }
    }
}

struct DSMeta: Codable, Hashable {
    var id: String
    var name: String
    var createdAt: Double
    var updatedAt: Double
    var sources: [String] = []        // GitHub repos / local folders it was generated from
    var notes: String = ""            // the original description
    var assets: [DSAsset] = []
    var chat: [ChatMessage]? = nil    // conversation with Claude about this system
}

/// One design system: a folder with system.json, tokens.css, guidelines.md, components.html and assets/.
struct DesignSystemDoc: Identifiable, Hashable {
    var meta: DSMeta
    var css: String
    var guidelines: String
    var components: String
    var id: String { meta.id }
    var name: String { meta.name }
    var folder: URL { DSStore.root.appendingPathComponent(meta.id) }
    var assetsFolder: URL { folder.appendingPathComponent("assets") }
}

// MARK: - Store

@MainActor
@Observable
final class DSStore {
    nonisolated static let root: URL = Store.folder.appendingPathComponent("Design Systems")

    var systems: [DesignSystemDoc] = []
    /// System used for new designs ("none" = no system).
    var defaultID: String? {
        didSet { UserDefaults.standard.set(defaultID, forKey: "defaultDesignSystemID") }
    }
    /// Bumped whenever a system's files change, so previews re-render.
    var revision = 0

    private var saveTasks: [String: Task<Void, Never>] = [:]
    private var dataURICache: [String: [String: String]] = [:]

    init() {
        try? FileManager.default.createDirectory(at: Self.root, withIntermediateDirectories: true)
        migrateLegacy()
        reload()
        if systems.isEmpty { _ = createStarter(name: "Starter") }
        let stored = UserDefaults.standard.string(forKey: "defaultDesignSystemID")
        if stored == "none" || systems.contains(where: { $0.id == stored }) { defaultID = stored } else { defaultID = systems.first?.id }
    }

    func doc(_ id: String?) -> DesignSystemDoc? {
        guard let id, id != "none" else { return nil }
        return systems.first { $0.id == id }
    }

    // MARK: Load / save

    func reload() {
        let fm = FileManager.default
        let dirs = (try? fm.contentsOfDirectory(at: Self.root, includingPropertiesForKeys: nil)) ?? []
        systems = dirs.compactMap(Self.read).sorted { $0.meta.createdAt < $1.meta.createdAt }
        dataURICache = [:]
        revision += 1
    }

    private static func read(_ dir: URL) -> DesignSystemDoc? {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("system.json")),
              var meta = try? JSONDecoder().decode(DSMeta.self, from: data) else { return nil }
        func text(_ n: String) -> String { (try? String(contentsOf: dir.appendingPathComponent(n), encoding: .utf8)) ?? "" }
        // Pick up asset files added in Finder.
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("assets").path)) ?? [])
            .filter { !$0.hasPrefix(".") }
        meta.assets = meta.assets.filter { files.contains($0.file) }
        for f in files.sorted() where !meta.assets.contains(where: { $0.file == f }) { meta.assets.append(DSAsset(file: f)) }
        return DesignSystemDoc(meta: meta, css: text("tokens.css"), guidelines: text("guidelines.md"), components: text("components.html"))
    }

    private func write(_ d: DesignSystemDoc) {
        do {
            try FileManager.default.createDirectory(at: d.assetsFolder, withIntermediateDirectories: true)
            try JSONEncoder.pretty.encode(d.meta).write(to: d.folder.appendingPathComponent("system.json"), options: .atomic)
            try d.css.write(to: d.folder.appendingPathComponent("tokens.css"), atomically: true, encoding: .utf8)
            try d.guidelines.write(to: d.folder.appendingPathComponent("guidelines.md"), atomically: true, encoding: .utf8)
            try d.components.write(to: d.folder.appendingPathComponent("components.html"), atomically: true, encoding: .utf8)
        } catch { Self.reportSaveFailure(d.meta.name, error) }
    }

    private static func reportSaveFailure(_ name: String, _ error: Error) {
        NSLog("Design Studio: couldn't save design system %@: %@", name, error.localizedDescription)
        Task { @MainActor in
            guard let app = AppModel.shared, app.error == nil else { return }
            app.error = "Couldn't save the design system “\(name)”: \(error.localizedDescription)"
        }
    }

    /// Updates a system in memory immediately and writes it to disk shortly after (debounced).
    func update(_ id: String, _ change: (inout DesignSystemDoc) -> Void) {
        guard let i = systems.firstIndex(where: { $0.id == id }) else { return }
        change(&systems[i])
        systems[i].meta.updatedAt = Date().timeIntervalSince1970
        revision += 1
        let snapshot = systems[i]
        saveTasks[id]?.cancel()
        saveTasks[id] = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.write(snapshot)
        }
    }

    // MARK: Create / duplicate / delete

    @discardableResult
    func create(name: String, css: String = "", guidelines: String = "", components: String = "", notes: String = "", sources: [String] = []) -> String {
        let now = Date().timeIntervalSince1970
        let d = DesignSystemDoc(meta: DSMeta(id: UUID().uuidString.lowercased(), name: name, createdAt: now, updatedAt: now, sources: sources, notes: notes),
                                css: css, guidelines: guidelines, components: components)
        write(d)
        systems.append(d)
        revision += 1
        return d.id
    }

    @discardableResult
    func createStarter(name: String) -> String {
        create(name: name, css: DSStarter.css, guidelines: DSStarter.guidelines, components: DSStarter.components)
    }

    func duplicate(_ id: String) -> String? {
        guard let src = doc(id) else { return nil }
        let newID = create(name: src.name + " copy", css: src.css, guidelines: src.guidelines, components: src.components,
                           notes: src.meta.notes, sources: src.meta.sources)
        let fm = FileManager.default
        if let files = try? fm.contentsOfDirectory(at: src.assetsFolder, includingPropertiesForKeys: nil), let dst = doc(newID) {
            for f in files { try? fm.copyItem(at: f, to: dst.assetsFolder.appendingPathComponent(f.lastPathComponent)) }
        }
        update(newID) { $0.meta.assets = src.meta.assets }
        return newID
    }

    /// Moves the system's folder to the Trash (recoverable).
    func delete(_ id: String) {
        guard let d = doc(id) else { return }
        try? FileManager.default.trashItem(at: d.folder, resultingItemURL: nil)
        systems.removeAll { $0.id == id }
        if defaultID == id { defaultID = systems.first?.id }
        revision += 1
    }

    // MARK: Assets

    func addAsset(_ id: String, from url: URL, description: String = "") {
        guard let d = doc(id) else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: d.assetsFolder, withIntermediateDirectories: true)
        var name = url.lastPathComponent.replacingOccurrences(of: " ", with: "-")
        let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        var n = 2
        while fm.fileExists(atPath: d.assetsFolder.appendingPathComponent(name).path) { name = "\(base)-\(n).\(ext)"; n += 1 }
        guard (try? fm.copyItem(at: url, to: d.assetsFolder.appendingPathComponent(name))) != nil else { return }
        dataURICache[id] = nil
        update(id) { $0.meta.assets.append(DSAsset(file: name, description: description)) }
    }

    func removeAsset(_ id: String, file: String) {
        guard let d = doc(id) else { return }
        try? FileManager.default.trashItem(at: d.assetsFolder.appendingPathComponent(file), resultingItemURL: nil)
        dataURICache[id] = nil
        update(id) { $0.meta.assets.removeAll { $0.file == file } }
    }

    func assetURL(_ d: DesignSystemDoc, _ a: DSAsset) -> URL { d.assetsFolder.appendingPathComponent(a.file) }

    private func dataURIs(_ d: DesignSystemDoc) -> [String: String] {
        if let c = dataURICache[d.id] { return c }
        var out: [String: String] = [:]
        for a in d.meta.assets {
            if let data = try? Data(contentsOf: assetURL(d, a)), data.count < 8_000_000 {
                out[a.file] = "data:\(a.mime);base64,\(data.base64EncodedString())"
            }
        }
        dataURICache[d.id] = out
        return out
    }

    // MARK: History (snapshots before AI edits)

    struct HistoryEntry: Identifiable, Hashable { var id: String; var date: Date; var label: String }

    func snapshot(_ id: String, label: String) {
        guard let d = doc(id) else { return }
        let ts = String(Int(Date().timeIntervalSince1970 * 1000))
        let dir = d.folder.appendingPathComponent(".history").appendingPathComponent(ts)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try d.css.write(to: dir.appendingPathComponent("tokens.css"), atomically: true, encoding: .utf8)
            try d.guidelines.write(to: dir.appendingPathComponent("guidelines.md"), atomically: true, encoding: .utf8)
            try d.components.write(to: dir.appendingPathComponent("components.html"), atomically: true, encoding: .utf8)
            try label.write(to: dir.appendingPathComponent("label.txt"), atomically: true, encoding: .utf8)
        } catch { Self.reportSaveFailure(d.meta.name, error) }
        // Keep the last 30.
        let all = history(id)
        for old in all.dropFirst(30) { try? FileManager.default.removeItem(at: d.folder.appendingPathComponent(".history/\(old.id)")) }
    }

    func history(_ id: String) -> [HistoryEntry] {
        guard let d = doc(id) else { return [] }
        let dir = d.folder.appendingPathComponent(".history")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return names.compactMap { n -> HistoryEntry? in
            guard let ms = Double(n) else { return nil }
            let label = (try? String(contentsOf: dir.appendingPathComponent("\(n)/label.txt"), encoding: .utf8)) ?? "Snapshot"
            return HistoryEntry(id: n, date: Date(timeIntervalSince1970: ms / 1000), label: label)
        }.sorted { $0.date > $1.date }
    }

    func restore(_ id: String, entry: HistoryEntry) {
        guard let d = doc(id) else { return }
        let dir = d.folder.appendingPathComponent(".history/\(entry.id)")
        func text(_ n: String) -> String? { try? String(contentsOf: dir.appendingPathComponent(n), encoding: .utf8) }
        snapshot(id, label: "Before restoring “\(entry.label)”")
        update(id) {
            if let c = text("tokens.css") { $0.css = c }
            if let g = text("guidelines.md") { $0.guidelines = g }
            if let h = text("components.html") { $0.components = h }
        }
    }

    // MARK: Rendering

    private static let assetRef = try! NSRegularExpression(pattern: #"(?<=["'(=])\s*assets/([A-Za-z0-9._\-]+)"#)

    /// Replaces `assets/<file>` references with inline data URIs so designs and exports are self-contained.
    func resolveAssets(_ text: String, _ d: DesignSystemDoc) -> String {
        let uris = dataURIs(d)
        guard !uris.isEmpty else { return text }
        let ns = text as NSString
        var out = "", last = 0
        for m in Self.assetRef.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let file = ns.substring(with: m.range(at: 1))
            guard let uri = uris[file] else { continue }
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last)) + uri
            last = m.range.location + m.range.length
        }
        out += ns.substring(from: last)
        return out
    }

    /// The design's HTML with the system's stylesheet inserted at the top of <head> and assets resolved.
    func render(_ html: String, systemID: String?) -> String {
        guard let d = doc(systemID) else { return html }
        let tag = "<style data-design-system=\"\(d.name)\">\n\(resolveAssets(d.css, d))\n</style>\n"
        var out = resolveAssets(html, d)
        if let head = out.range(of: "<head[^>]*>", options: [.regularExpression, .caseInsensitive]) {
            out.insert(contentsOf: "\n" + tag, at: head.upperBound)
        } else if let root = out.range(of: "<html[^>]*>", options: [.regularExpression, .caseInsensitive]) {
            out.insert(contentsOf: "\n<head>\n\(tag)</head>", at: root.upperBound)
        } else {
            out = tag + out
        }
        return out
    }

    // MARK: Migration from the single-folder version

    private func migrateLegacy() {
        let fm = FileManager.default
        let legacy = Store.folder.appendingPathComponent("Design System")
        guard fm.fileExists(atPath: legacy.path) else { return }
        let hasSystems = !((try? fm.contentsOfDirectory(atPath: Self.root.path)) ?? []).filter { !$0.hasPrefix(".") }.isEmpty
        if !hasSystems {
            func text(_ n: String) -> String { (try? String(contentsOf: legacy.appendingPathComponent(n), encoding: .utf8)) ?? "" }
            let id = UUID().uuidString.lowercased(), now = Date().timeIntervalSince1970
            let d = DesignSystemDoc(meta: DSMeta(id: id, name: "Starter", createdAt: now, updatedAt: now),
                                    css: text("tokens.css"), guidelines: text("guidelines.md"), components: DSStarter.components)
            write(d)
            UserDefaults.standard.set(id, forKey: "legacyDesignSystemID")
            UserDefaults.standard.set(id, forKey: "defaultDesignSystemID")
        }
        try? fm.trashItem(at: legacy, resultingItemURL: nil)
    }

    nonisolated static var legacyID: String? { UserDefaults.standard.string(forKey: "legacyDesignSystemID") }
}

extension JSONEncoder {
    static var pretty: JSONEncoder { let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]; return e }
}

// MARK: - Tokens (CSS custom properties)

enum TokenCategory: String, CaseIterable, Identifiable {
    case colors = "Colors", typography = "Typography", spacing = "Spacing", radius = "Radius",
         shadows = "Shadows", motion = "Motion", other = "Other"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .colors: "paintpalette"; case .typography: "textformat"; case .spacing: "arrow.left.and.right"
        case .radius: "square.on.circle"; case .shadows: "shadow"; case .motion: "wind"; case .other: "ellipsis.curlybraces"
        }
    }
}

struct CSSToken: Identifiable, Hashable {
    var name: String          // without leading "--"
    var light: String?
    var dark: String?
    var id: String { name }

    var category: TokenCategory {
        let n = name.lowercased(), v = (light ?? dark ?? "").lowercased()
        if CSSColor.parse(v) != nil || n.hasPrefix("color") || n.contains("-color") { return .colors }
        if n.contains("shadow") || n.contains("elevation") { return .shadows }
        if n.contains("radius") || n.contains("rounded") { return .radius }
        if n.contains("font") || n.hasPrefix("text") || n.contains("weight") || n.contains("leading")
            || n.contains("line-height") || n.contains("tracking") || n.contains("letter") { return .typography }
        if n.contains("space") || n.contains("gap") || n.hasPrefix("size") || n.contains("padding") || n.contains("margin") { return .spacing }
        if n.contains("ease") || n.contains("duration") || n.contains("transition") { return .motion }
        return .other
    }
    var isFontFamily: Bool { name.lowercased().contains("font") && !name.lowercased().contains("size") && !name.lowercased().contains("weight") }
}

enum CSSTokens {
    private static func ns(_ s: String) -> NSString { s as NSString }

    /// Range of the *contents* of the block whose opening brace is at `open`.
    private static func blockContents(_ s: NSString, open: Int) -> NSRange? {
        var depth = 0, i = open
        while i < s.length {
            let c = s.character(at: i)
            if c == 123 { depth += 1 }             // {
            else if c == 125 {                      // }
                depth -= 1
                if depth == 0 { return NSRange(location: open + 1, length: i - open - 1) }
            }
            i += 1
        }
        return nil
    }

    private static let darkMedia = try! NSRegularExpression(pattern: #"@media\s*\(\s*prefers-color-scheme\s*:\s*dark\s*\)\s*\{"#, options: .caseInsensitive)
    private static let rootRe = try! NSRegularExpression(pattern: #":root\s*\{"#)
    private static let declRe = try! NSRegularExpression(pattern: #"--([A-Za-z0-9_-]+)\s*:\s*([^;{}]+);"#)

    /// (light :root contents, dark :root contents) ranges.
    static func blocks(_ css: String) -> (light: NSRange?, dark: NSRange?, darkMedia: NSRange?) {
        let s = ns(css), all = NSRange(location: 0, length: s.length)
        var darkMediaRange: NSRange?, darkRoot: NSRange?
        if let m = darkMedia.firstMatch(in: css, range: all), let inner = blockContents(s, open: m.range.location + m.range.length - 1) {
            darkMediaRange = NSRange(location: m.range.location, length: inner.location + inner.length + 1 - m.range.location)
            if let r = rootRe.firstMatch(in: css, range: inner) { darkRoot = blockContents(s, open: r.range.location + r.range.length - 1) }
        }
        var light: NSRange?
        for r in rootRe.matches(in: css, range: all) {
            if let dm = darkMediaRange, NSLocationInRange(r.range.location, dm) { continue }
            light = blockContents(s, open: r.range.location + r.range.length - 1); break
        }
        return (light, darkRoot, darkMediaRange)
    }

    private static func decls(_ css: String, in r: NSRange?) -> [(String, String)] {
        guard let r else { return [] }
        let s = ns(css)
        return declRe.matches(in: css, range: r).map { (s.substring(with: $0.range(at: 1)), s.substring(with: $0.range(at: 2)).trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    static func parse(_ css: String) -> [CSSToken] {
        let b = blocks(css)
        var order: [String] = [], map: [String: CSSToken] = [:]
        for (n, v) in decls(css, in: b.light) { if map[n] == nil { order.append(n) }; map[n, default: CSSToken(name: n)].light = v }
        for (n, v) in decls(css, in: b.dark) { if map[n] == nil { order.append(n) }; map[n, default: CSSToken(name: n)].dark = v }
        return order.compactMap { map[$0] }
    }

    static func hasDarkBlock(_ css: String) -> Bool { blocks(css).dark != nil }

    /// Sets (or adds) `--name: value;` in the light or dark :root block.
    static func set(_ css: String, name: String, value: String, dark: Bool) -> String {
        let b = blocks(css)
        let target = dark ? b.dark : b.light
        let s = NSMutableString(string: css)
        if let r = target {
            let esc = NSRegularExpression.escapedPattern(for: name)
            let re = try! NSRegularExpression(pattern: "--\(esc)\\s*:\\s*[^;{}]+;")
            if let m = re.firstMatch(in: css, range: r) {
                s.replaceCharacters(in: m.range, with: "--\(name): \(value);")
            } else {
                s.insert("  --\(name): \(value);\n", at: r.location + r.length)
            }
            return s as String
        }
        if dark {
            return css + "\n@media (prefers-color-scheme: dark) {\n  :root {\n    --\(name): \(value);\n  }\n}\n"
        }
        return ":root {\n  --\(name): \(value);\n}\n\n" + css
    }

    static func remove(_ css: String, name: String) -> String {
        let esc = NSRegularExpression.escapedPattern(for: name)
        let re = try! NSRegularExpression(pattern: "[ \\t]*--\(esc)\\s*:\\s*[^;{}]+;[ \\t]*\\n?")
        return re.stringByReplacingMatches(in: css, range: NSRange(location: 0, length: ns(css).length), withTemplate: "")
    }

    static func rename(_ css: String, from: String, to: String) -> String {
        let re = try! NSRegularExpression(pattern: "--\(NSRegularExpression.escapedPattern(for: from))(?![A-Za-z0-9_-])")
        return re.stringByReplacingMatches(in: css, range: NSRange(location: 0, length: ns(css).length), withTemplate: "--\(to)")
    }

    /// Adds a Google Fonts @import for `family` if the stylesheet doesn't load it yet.
    static func ensureGoogleFont(_ css: String, family: String) -> String {
        let q = family.replacingOccurrences(of: " ", with: "+")
        if css.contains("family=\(q)") { return css }
        return "@import url(\"https://fonts.googleapis.com/css2?family=\(q):wght@300;400;500;600;700;800&display=swap\");\n" + css
    }
}

enum CSSColor {
    /// Parses #rgb, #rrggbb, #rrggbbaa, rgb()/rgba() into an NSColor.
    static func parse(_ raw: String) -> NSColor? {
        let v = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if v.hasPrefix("#") {
            var h = String(v.dropFirst())
            if h.count == 3 || h.count == 4 { h = h.map { "\($0)\($0)" }.joined() }
            guard h.count == 6 || h.count == 8, let n = UInt64(h, radix: 16) else { return nil }
            let a = h.count == 8 ? CGFloat(n & 0xff) / 255 : 1
            let rgb = h.count == 8 ? n >> 8 : n
            return NSColor(srgbRed: CGFloat((rgb >> 16) & 0xff) / 255, green: CGFloat((rgb >> 8) & 0xff) / 255, blue: CGFloat(rgb & 0xff) / 255, alpha: a)
        }
        if v.hasPrefix("rgb") {
            let nums = v.replacingOccurrences(of: "rgba", with: "").replacingOccurrences(of: "rgb", with: "")
                .components(separatedBy: CharacterSet(charactersIn: "(), /")).filter { !$0.isEmpty }
            guard nums.count >= 3 else { return nil }
            func comp(_ s: String) -> CGFloat? { s.hasSuffix("%") ? Double(s.dropLast()).map { CGFloat($0) / 100 * 255 } : Double(s).map { CGFloat($0) } }
            guard let r = comp(nums[0]), let g = comp(nums[1]), let b = comp(nums[2]) else { return nil }
            var a: CGFloat = 1
            if nums.count > 3 { a = nums[3].hasSuffix("%") ? CGFloat(Double(nums[3].dropLast()) ?? 100) / 100 : CGFloat(Double(nums[3]) ?? 1) }
            return NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a)
        }
        let named: [String: String] = ["white": "#ffffff", "black": "#000000", "transparent": "#00000000"]
        if let h = named[v] { return parse(h) }
        return nil
    }

    static func hex(_ c: NSColor) -> String {
        guard let s = c.usingColorSpace(.sRGB) else { return "#000000" }
        let r = Int((s.redComponent * 255).rounded()), g = Int((s.greenComponent * 255).rounded()), b = Int((s.blueComponent * 255).rounded())
        let a = Int((s.alphaComponent * 255).rounded())
        return a >= 255 ? String(format: "#%02x%02x%02x", r, g, b) : String(format: "#%02x%02x%02x%02x", r, g, b, a)
    }
}

// MARK: - Style guide (Preview tab)

@MainActor
enum StyleGuide {
    static func html(_ d: DesignSystemDoc, tokens: [CSSToken], store: DSStore) -> String {
        let byCat = Dictionary(grouping: tokens, by: \.category)
        func esc(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;") }
        var body = ""

        if let colors = byCat[.colors], !colors.isEmpty {
            body += "<section><h2 class=\"sg-h\">Colors</h2><div class=\"sg-swatches\">"
            for t in colors {
                body += "<div class=\"sg-swatch\"><div class=\"sg-chip\" style=\"background:var(--\(t.name))\"></div><div class=\"sg-meta\"><b>--\(t.name)</b><span>\(esc(t.light ?? t.dark ?? ""))</span></div></div>"
            }
            body += "</div></section>"
        }
        if let type = byCat[.typography], !type.isEmpty {
            body += "<section><h2 class=\"sg-h\">Typography</h2>"
            for t in type where t.isFontFamily {
                body += "<div class=\"sg-row\"><code>--\(t.name)</code><div style=\"font-family:var(--\(t.name));font-size:28px\">Aa Bb Cc Dd Ee 0123 — The quick brown fox</div></div>"
            }
            for t in type where !t.isFontFamily {
                let v = (t.light ?? "").lowercased()
                if v.hasSuffix("px") || v.hasSuffix("rem") || v.hasSuffix("em") || v.hasPrefix("clamp") {
                    body += "<div class=\"sg-row\"><code>--\(t.name) · \(esc(t.light ?? ""))</code><div style=\"font-size:var(--\(t.name));line-height:1.2\">Design is how it works</div></div>"
                } else if t.name.contains("weight"), let _ = Int(v) {
                    body += "<div class=\"sg-row\"><code>--\(t.name) · \(esc(v))</code><div style=\"font-weight:var(--\(t.name));font-size:20px\">Design is how it works</div></div>"
                } else {
                    body += "<div class=\"sg-row\"><code>--\(t.name)</code><span class=\"sg-val\">\(esc(t.light ?? ""))</span></div>"
                }
            }
            body += "</section>"
        }
        if let sp = byCat[.spacing], !sp.isEmpty {
            body += "<section><h2 class=\"sg-h\">Spacing</h2>"
            for t in sp { body += "<div class=\"sg-row\"><code>--\(t.name) · \(esc(t.light ?? ""))</code><div class=\"sg-bar\" style=\"width:var(--\(t.name))\"></div></div>" }
            body += "</section>"
        }
        if let r = byCat[.radius], !r.isEmpty {
            body += "<section><h2 class=\"sg-h\">Radius</h2><div class=\"sg-tiles\">"
            for t in r { body += "<div class=\"sg-tile\" style=\"border-radius:var(--\(t.name))\"><code>--\(t.name)</code></div>" }
            body += "</div></section>"
        }
        if let sh = byCat[.shadows], !sh.isEmpty {
            body += "<section><h2 class=\"sg-h\">Shadows</h2><div class=\"sg-tiles\">"
            for t in sh { body += "<div class=\"sg-tile sg-shadow\" style=\"box-shadow:var(--\(t.name))\"><code>--\(t.name)</code></div>" }
            body += "</div></section>"
        }
        let images = d.meta.assets.filter(\.isImage)
        if !images.isEmpty {
            body += "<section><h2 class=\"sg-h\">Assets</h2><div class=\"sg-tiles\">"
            for a in images { body += "<div class=\"sg-asset\"><img src=\"assets/\(a.file)\"><code>\(esc(a.file))</code></div>" }
            body += "</div></section>"
        }
        if !d.components.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            body += "<section><h2 class=\"sg-h\">Components</h2><div class=\"sg-components\">\(d.components)</div></section>"
        }
        if body.isEmpty {
            body = "<p class=\"sg-empty\">This design system is empty. Add tokens, or ask Claude to generate one.</p>"
        }

        let chrome = """
        <style>
          .sg { padding: 40px 48px 80px; max-width: 1100px; margin: 0 auto; }
          .sg section { margin-bottom: 56px; }
          .sg-h { font-size: 13px !important; text-transform: uppercase; letter-spacing: .08em; opacity: .55; margin: 0 0 18px !important; font-weight: 600 !important; }
          .sg code { font: 11.5px ui-monospace, Menlo, monospace; opacity: .7; }
          .sg-swatches { display: grid; grid-template-columns: repeat(auto-fill, minmax(150px, 1fr)); gap: 14px; }
          .sg-chip { height: 72px; border-radius: 10px; border: 1px solid rgba(127,127,127,.25); }
          .sg-meta { padding: 8px 2px 0; display: flex; flex-direction: column; gap: 2px; font: 11.5px ui-monospace, Menlo, monospace; }
          .sg-meta span { opacity: .6; }
          .sg-row { display: grid; grid-template-columns: 220px 1fr; align-items: center; gap: 20px; padding: 10px 0; border-bottom: 1px solid rgba(127,127,127,.15); }
          .sg-val { font: 12px ui-monospace, Menlo, monospace; opacity: .7; }
          .sg-bar { height: 14px; border-radius: 3px; background: rgba(127,127,127,.45); }
          .sg-tiles { display: flex; flex-wrap: wrap; gap: 18px; }
          .sg-tile { width: 150px; height: 96px; display: grid; place-items: end start; padding: 10px; border: 1px solid rgba(127,127,127,.3); background: rgba(127,127,127,.06); }
          .sg-shadow { border-color: transparent; background: Canvas; border-radius: 12px; }
          .sg-asset { width: 170px; display: flex; flex-direction: column; gap: 8px; }
          .sg-asset img { width: 170px; height: 110px; object-fit: contain; border-radius: 10px; border: 1px solid rgba(127,127,127,.25); background: rgba(127,127,127,.06); padding: 10px; }
          .sg-components > section { margin-bottom: 40px; }
          .sg-empty { opacity: .6; text-align: center; margin-top: 120px; }
        </style>
        """
        let page = "<!doctype html><html><head><meta charset=\"utf-8\">\(chrome)</head><body><div class=\"sg\">\(body)</div></body></html>"
        return store.render(page, systemID: d.id)
    }
}

// MARK: - Prompts for design-system work

enum DSPrompts {
    /// Added to the design prompt when a design uses a system.
    static func designSection(_ d: DesignSystemDoc) -> String {
        var s = """


        DESIGN SYSTEM: MANDATORY (“\(d.name)”)
        This project has its own design system. Follow it exactly instead of inventing a visual style.
        - Its stylesheet (below) is inserted into the page automatically by the app before your own <style>. Do NOT copy or re-declare it, and do NOT redefine its CSS variables.
        - Use ONLY its CSS variables for colour, typography, spacing, radii, shadows and motion. Never hard-code hex/rgb colours, font families, font sizes or arbitrary spacing; always write var(--token).
        - Build UI from its components using the exact markup patterns in the component reference. Do not restyle them; only add layout CSS around them.
        - If something is not covered, compose it from the existing tokens and classes and name it in your summary ("Not in the design system: …").
        - Follow the guidelines. They override your own taste.
        """
        if !d.meta.assets.isEmpty {
            s += "\n- Brand assets are available. Reference them with relative paths exactly as listed (the app resolves them):\n"
            s += assetList(d)
        }
        if !d.guidelines.isEmpty { s += "\n\n<design_system_guidelines>\n\(d.guidelines)\n</design_system_guidelines>" }
        if !d.css.isEmpty { s += "\n\n<design_system_stylesheet>\n\(d.css)\n</design_system_stylesheet>" }
        if !d.components.isEmpty { s += "\n\n<component_reference>\n\(d.components)\n</component_reference>" }
        return s
    }

    static func assetList(_ d: DesignSystemDoc) -> String {
        d.meta.assets.map { "  • assets/\($0.file)" + ($0.description.isEmpty ? "" : ": \($0.description)") }.joined(separator: "\n")
    }

    static let system = """
    You are a senior design-systems engineer working inside a design tool. You create and maintain design systems that designers (and an AI designer) build every screen from.

    A design system is these files:
    • tokens.css: the single stylesheet. It contains:
      – Fonts: @import for Google Fonts, or @font-face rules whose src points to assets/<file> for font files the user supplied.
      – :root CSS variables covering EVERYTHING: colour (backgrounds, surfaces, borders, text, muted text, primary/secondary/accent + hover/active + on-colour, success/warning/danger/info + subtle variants, focus ring), typography (font families, a full type scale, weights, line-heights, letter-spacing), spacing scale, sizes (control heights, icon sizes, container widths), radii, borders, shadows/elevation, motion (durations, easings), z-index layers.
      – Dark mode as @media (prefers-color-scheme: dark) { :root { … } } overriding colour tokens.
      – Base element styles (box-sizing, body, headings, links, focus-visible, selection).
      – Component classes for: buttons (variants, sizes, icon-only, loading/disabled states), inputs, textarea, select, checkbox, radio, switch, field label/help/error, cards, badges/tags, alerts/callouts, toasts, avatars, tabs, segmented control, navigation bar, sidebar nav items, breadcrumbs, pagination, tables, lists, modal/dialog, tooltip, dropdown menu, progress bar, spinner, skeleton, divider, empty state, plus layout helpers (container, stack, cluster, grid).
      – Every value inside component classes uses var(--token). Consistent, readable class names.
    • components.html: an HTML fragment (no <html>, <head> or <style>) that showcases EVERY component with its variants and states, grouped as <section><h3>Buttons</h3>…</section>. It is both the visual preview and the canonical markup reference designers copy, so the markup must be exactly how components should be built.
    • guidelines.md: principles, colour usage, typography usage, spacing & layout rules, when to use which component, content/voice, accessibility, do & don't.
    • Assets live in assets/ and are referenced as assets/<file> (in CSS url() and HTML src). Use the provided logos and fonts where appropriate.

    Output format: follow it exactly.
    1. One to three short sentences summarising what you created or changed (plain text).
    2. Then the changes, in ONE of two forms per file:

    a) Targeted edits: PREFERRED for small or local changes (a few tokens, one component, a rule or two). Each edit replaces one exact snippet:
    <edit file="tokens.css">
    <find>
    exact existing text, copied character-for-character, long enough to be unique
    </find>
    <replace>
    the new text
    </replace>
    </edit>
    Use as many <edit> blocks as needed. To add something new, find a nearby unique line and replace it with that line plus the addition.

    b) Full file: for new systems, big restructures, or when most of a file changes:
    <file name="tokens.css">
    …complete file content…
    </file>

    Only these file names are allowed: tokens.css, components.html, guidelines.md (and import-assets.txt when asked). Never combine a full <file> and <edit>s for the same file. Omit files you did not change. Never use markdown code fences, never truncate, never write “…rest unchanged”.
    """

    static let repoAddendum = """

    The user gave you code repositories (in your readable directories). Use your Read, Glob and Grep tools to study how they style their UI before writing anything: look for tailwind.config.*, CSS/SCSS variables, theme files (theme.ts, tokens.json, styles.css, globals.css), component libraries (Button, Input, Card…), font loading, and brand assets (logo*.svg, favicon, /public, /assets, font files). Reproduce the REAL values faithfully; do not invent what the repos define. Match component naming and states where sensible.

    Also output <file name="import-assets.txt"> listing absolute paths (one per line) of up to 15 brand asset files worth importing (logos, wordmarks, icons, font files: .svg .png .jpg .webp .woff2 .woff .ttf .otf). The app copies them into assets/ under their file names, so reference them in tokens.css/components.html as assets/<filename>.
    """

    static func content(for d: DesignSystemDoc, request: String, isNew: Bool, sources: [String], images: [Attachment], svgSources: [(String, String)], marks: [ElementSelection] = []) -> [[String: Any]] {
        var blocks: [[String: Any]] = images.map(\.contentBlock)
        var t = ""
        if isNew {
            t += "Create a complete new design system called “\(d.name)”.\n"
            if !d.meta.notes.isEmpty { t += "\nDescription from the user:\n\(d.meta.notes)\n" }
        } else {
            t += "Current design system “\(d.name)”:\n"
            t += "<file name=\"tokens.css\">\n\(d.css)\n</file>\n<file name=\"components.html\">\n\(d.components)\n</file>\n<file name=\"guidelines.md\">\n\(d.guidelines)\n</file>\n"
        }
        if !sources.isEmpty { t += "\nRepositories to base it on (readable at these paths):\n" + sources.map { "  • \($0)" }.joined(separator: "\n") + "\n" }
        if !d.meta.assets.isEmpty { t += "\nAssets available:\n\(assetList(d))\n" }
        for (name, svg) in svgSources { t += "\n<svg_asset file=\"assets/\(name)\">\n\(svg)\n</svg_asset>\n" }
        if !images.isEmpty { t += "\nThe attached images are references (logos, screenshots, brand material). Match their colours, typography and feel.\n" }
        if !marks.isEmpty {
            t += "\nThe user marked these elements in the components preview. Apply the request to THESE components (their classes in tokens.css and their markup in components.html); leave other components unchanged unless the request says otherwise:\n"
            for (i, m) in marks.enumerated() {
                t += "<marked_element number=\"\(i + 1)\" selector=\"\(m.selector)\">\n\(m.html)\n</marked_element>\n"
            }
        }
        if !request.isEmpty { t += "\n<request>\n\(request)\n</request>\n" }
        if isNew && request.isEmpty && d.meta.notes.isEmpty && sources.isEmpty && images.isEmpty {
            t += "\nNo direction given: create a refined, versatile, modern system.\n"
        }
        blocks.append(["type": "text", "text": t])
        return blocks
    }

    struct Edit { var file: String; var find: String; var replace: String }

    /// Parses <file name="…">…</file> blocks.
    static func parseFiles(_ text: String) -> (summary: String, files: [String: String]) {
        let re = try! NSRegularExpression(pattern: #"<file name="([^"]+)">\n?([\s\S]*?)\n?</file>"#)
        let ns = text as NSString
        var files: [String: String] = [:]
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            files[ns.substring(with: m.range(at: 1))] = ns.substring(with: m.range(at: 2))
        }
        let first = [text.range(of: "<file name="), text.range(of: "<edit file=")].compactMap { $0 }.min { $0.lowerBound < $1.lowerBound }
        let summary = (first.map { String(text[..<$0.lowerBound]) } ?? text).trimmingCharacters(in: .whitespacesAndNewlines)
        return (summary, files)
    }

    /// Parses <edit file="…"><find>…</find><replace>…</replace></edit> blocks, in order.
    static func parseEdits(_ text: String) -> [Edit] {
        let re = try! NSRegularExpression(pattern: #"<edit file="([^"]+)">\s*<find>\n?([\s\S]*?)\n?</find>\s*<replace>\n?([\s\S]*?)\n?</replace>\s*</edit>"#)
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length)).map {
            Edit(file: ns.substring(with: $0.range(at: 1)), find: ns.substring(with: $0.range(at: 2)), replace: ns.substring(with: $0.range(at: 3)))
        }
    }

    /// Applies edits to the given files. All-or-nothing: returns an error naming the first edit that doesn't match.
    static func apply(_ edits: [Edit], to files: [String: String]) -> Result<[String: String], ClaudeError> {
        var out = files
        for (i, e) in edits.enumerated() {
            guard var text = out[e.file] else {
                return .failure(ClaudeError(message: "Edit \(i + 1) targets an unknown file (\(e.file)). Nothing was changed."))
            }
            if let r = text.range(of: e.find) {
                text.replaceSubrange(r, with: e.replace)
            } else {
                // Tolerate differences in leading/trailing whitespace of the snippet.
                let trimmed = e.find.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, let r = text.range(of: trimmed) else {
                    return .failure(ClaudeError(message: "Couldn't apply edit \(i + 1) to \(e.file): the text to replace wasn't found. Nothing was changed, so try again or ask for a full rewrite."))
                }
                text.replaceSubrange(r, with: e.replace.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            out[e.file] = text
        }
        return .success(out)
    }
}

// MARK: - Repos

enum RepoFetcher {
    /// Accepts "owner/repo", GitHub URLs, any git URL, or a local folder path. Returns the local folder to read.
    static func fetch(_ source: String, into dir: URL, timeout: TimeInterval = 300) throws -> URL {
        let s = source.trimmingCharacters(in: .whitespacesAndNewlines)
        let expanded = (s as NSString).expandingTildeInPath
        if expanded.hasPrefix("/") {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: expanded, isDirectory: &isDir), isDir.boolValue else {
                throw ClaudeError(message: "Folder not found: \(s)")
            }
            return URL(fileURLWithPath: expanded)
        }
        var url = s
        if !s.contains("://") && !s.hasPrefix("git@") {
            url = "https://github.com/" + s.replacingOccurrences(of: "github.com/", with: "")
        }
        let name = (url as NSString).lastPathComponent.replacingOccurrences(of: ".git", with: "")
        let dest = dir.appendingPathComponent(name.isEmpty ? "repo" : name)
        try? FileManager.default.removeItem(at: dest)
        let git = ["/opt/homebrew/bin/git", "/usr/local/bin/git", "/usr/bin/git"].first { FileManager.default.isExecutableFile(atPath: $0) } ?? "/usr/bin/git"
        let p = Process()
        p.executableURL = URL(fileURLWithPath: git)
        p.arguments = GitHubAuth.gitAuthArgs(for: url) + ["clone", "--quiet", "--depth", "1", "--single-branch", url, dest.path]
        var env = ProcessInfo.processInfo.environment
        env["GIT_TERMINAL_PROMPT"] = "0"     // never hang on a password prompt
        p.environment = env
        // stderr goes to a file so a chatty git can never fill a pipe and stall.
        let errURL = FileManager.default.temporaryDirectory.appendingPathComponent("ds-git-\(UUID().uuidString).log")
        FileManager.default.createFile(atPath: errURL.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: errURL) }
        let errFile = try FileHandle(forWritingTo: errURL)
        defer { try? errFile.close() }
        p.standardError = errFile; p.standardOutput = FileHandle.nullDevice
        try p.run()
        // Wait, but give up on Stop (task cancelled) or after the timeout.
        let deadline = Date().addingTimeInterval(timeout)
        while p.isRunning {
            if Task.isCancelled || Date() > deadline {
                p.terminate(); p.waitUntilExit()
                try? FileManager.default.removeItem(at: dest)
                if Task.isCancelled { throw CancellationError() }
                throw ClaudeError(message: "Cloning \(s) took longer than \(Int(timeout / 60)) minutes and was stopped. Try a smaller repository or a local folder.")
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        guard p.terminationStatus == 0 else {
            let msg = (try? String(contentsOf: errURL, encoding: .utf8)) ?? ""
            throw ClaudeError(message: "Couldn't clone \(s). Check the URL and that you have access (private repos need GitHub connected via + → GitHub repository).\n\(msg.suffix(300))")
        }
        return dest
    }
}

// MARK: - Starter

enum DSStarter {
    static let css = """
    @import url("https://fonts.googleapis.com/css2?family=Inter:wght@400;500;600;700&display=swap");

    :root {
      --color-bg: #ffffff;
      --color-surface: #f7f7f8;
      --color-surface-raised: #ffffff;
      --color-border: #e4e4e7;
      --color-text: #18181b;
      --color-text-muted: #71717a;
      --color-primary: #4f46e5;
      --color-primary-hover: #4338ca;
      --color-on-primary: #ffffff;
      --color-success: #16a34a;
      --color-warning: #d97706;
      --color-danger: #dc2626;

      --font-sans: "Inter", -apple-system, system-ui, sans-serif;
      --font-mono: ui-monospace, "SF Mono", Menlo, monospace;
      --text-xs: 12px;
      --text-sm: 14px;
      --text-base: 16px;
      --text-lg: 18px;
      --text-xl: 22px;
      --text-2xl: 28px;
      --text-3xl: 36px;
      --text-4xl: 48px;
      --weight-regular: 400;
      --weight-medium: 500;
      --weight-semibold: 600;
      --leading-tight: 1.2;
      --leading-normal: 1.55;

      --space-1: 4px;
      --space-2: 8px;
      --space-3: 12px;
      --space-4: 16px;
      --space-5: 24px;
      --space-6: 32px;
      --space-7: 48px;
      --space-8: 64px;

      --radius-sm: 6px;
      --radius-md: 10px;
      --radius-lg: 16px;
      --radius-full: 999px;

      --shadow-sm: 0 1px 2px rgb(0 0 0 / .06);
      --shadow-md: 0 4px 16px rgb(0 0 0 / .08);
      --shadow-lg: 0 12px 40px rgb(0 0 0 / .12);

      --ease: cubic-bezier(.2, .8, .2, 1);
      --duration: 160ms;
      --container: 1120px;
    }

    @media (prefers-color-scheme: dark) {
      :root {
        --color-bg: #0f0f11;
        --color-surface: #18181b;
        --color-surface-raised: #1f1f23;
        --color-border: #2e2e33;
        --color-text: #f4f4f5;
        --color-text-muted: #a1a1aa;
        --color-primary: #818cf8;
        --color-primary-hover: #a5b4fc;
        --color-on-primary: #0f0f11;
      }
    }

    *, *::before, *::after { box-sizing: border-box; }
    body { margin: 0; font-family: var(--font-sans); font-size: var(--text-base); line-height: var(--leading-normal);
           color: var(--color-text); background: var(--color-bg); -webkit-font-smoothing: antialiased; }
    h1, h2, h3, h4 { line-height: var(--leading-tight); font-weight: var(--weight-semibold); margin: 0; letter-spacing: -0.01em; }
    h1 { font-size: var(--text-4xl); } h2 { font-size: var(--text-3xl); } h3 { font-size: var(--text-xl); } h4 { font-size: var(--text-lg); }
    p { margin: 0; } a { color: var(--color-primary); }

    .container { max-width: var(--container); margin-inline: auto; padding-inline: var(--space-5); }
    .stack { display: flex; flex-direction: column; gap: var(--space-4); }
    .cluster { display: flex; flex-wrap: wrap; align-items: center; gap: var(--space-3); }
    .grid { display: grid; gap: var(--space-5); grid-template-columns: repeat(auto-fit, minmax(260px, 1fr)); }
    .muted { color: var(--color-text-muted); }

    .btn { display: inline-flex; align-items: center; justify-content: center; gap: var(--space-2);
           height: 40px; padding: 0 var(--space-4); border-radius: var(--radius-md); border: 1px solid transparent;
           font: var(--weight-medium) var(--text-sm)/1 var(--font-sans); cursor: pointer; text-decoration: none;
           transition: background var(--duration) var(--ease), transform var(--duration) var(--ease); }
    .btn:active { transform: translateY(1px); }
    .btn:focus-visible { outline: 2px solid var(--color-primary); outline-offset: 2px; }
    .btn-primary { background: var(--color-primary); color: var(--color-on-primary); }
    .btn-primary:hover { background: var(--color-primary-hover); }
    .btn-secondary { background: var(--color-surface-raised); color: var(--color-text); border-color: var(--color-border); }
    .btn-secondary:hover { background: var(--color-surface); }
    .btn-ghost { background: transparent; color: var(--color-text); }
    .btn-ghost:hover { background: var(--color-surface); }
    .btn-sm { height: 32px; padding: 0 var(--space-3); font-size: var(--text-xs); }
    .btn-lg { height: 48px; padding: 0 var(--space-5); font-size: var(--text-base); }

    .card { background: var(--color-surface-raised); border: 1px solid var(--color-border); border-radius: var(--radius-lg);
            padding: var(--space-5); box-shadow: var(--shadow-sm); }

    .field { display: flex; flex-direction: column; gap: var(--space-2); }
    .label { font-size: var(--text-sm); font-weight: var(--weight-medium); }
    .input { height: 40px; padding: 0 var(--space-3); border-radius: var(--radius-md); border: 1px solid var(--color-border);
             background: var(--color-bg); color: var(--color-text); font: inherit; font-size: var(--text-sm); }
    .input:focus { outline: none; border-color: var(--color-primary); box-shadow: 0 0 0 3px color-mix(in srgb, var(--color-primary) 20%, transparent); }

    .badge { display: inline-flex; align-items: center; height: 22px; padding: 0 var(--space-2); border-radius: var(--radius-full);
             font-size: var(--text-xs); font-weight: var(--weight-medium); background: var(--color-surface); color: var(--color-text-muted);
             border: 1px solid var(--color-border); }
    """

    static let guidelines = """
    # Design guidelines

    ## Principles
    - Calm and focused: generous whitespace, one clear primary action per screen.
    - Content first: real, specific copy; no decorative filler.

    ## Rules
    - Use `.btn-primary` at most once per view; everything else is `.btn-secondary` or `.btn-ghost`.
    - Spacing comes only from the `--space-*` scale; sections use `--space-8`.
    - Headlines in sentence case. Body text never below `--text-sm`.
    - Corners: controls `--radius-md`, cards `--radius-lg`, pills `--radius-full`.
    - Colour: neutral surfaces; `--color-primary` only for actions and key highlights.

    ## Voice
    - Friendly and direct. Short sentences. No exclamation marks.
    """

    static let components = """
    <section class="stack">
      <h3>Buttons</h3>
      <div class="cluster">
        <button class="btn btn-primary">Primary</button>
        <button class="btn btn-secondary">Secondary</button>
        <button class="btn btn-ghost">Ghost</button>
        <button class="btn btn-primary btn-sm">Small</button>
        <button class="btn btn-primary btn-lg">Large</button>
        <button class="btn btn-secondary" disabled>Disabled</button>
      </div>
    </section>

    <section class="stack">
      <h3>Form</h3>
      <div class="grid">
        <label class="field"><span class="label">Email</span><input class="input" placeholder="you@example.com"></label>
        <label class="field"><span class="label">Name</span><input class="input" value="Ada Lovelace"></label>
      </div>
    </section>

    <section class="stack">
      <h3>Cards</h3>
      <div class="grid">
        <div class="card stack"><h4>Card title</h4><p class="muted">Supporting text that explains what this card is about.</p><div class="cluster"><button class="btn btn-secondary btn-sm">Action</button></div></div>
        <div class="card stack"><div class="cluster"><span class="badge">New</span><span class="badge">Beta</span></div><h4>With badges</h4><p class="muted">Badges label status or category.</p></div>
      </div>
    </section>
    """
}
