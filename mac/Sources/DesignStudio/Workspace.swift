import Foundation

// MARK: - Workspace
//
// Claude works on a design the way Claude Code works on a repo: the design is a real folder of files, and Claude
// changes it with Write, Edit and (sandboxed) Bash. Top-level .html files are the design's pages; every other file
// (stylesheets, scripts, images, CLAUDE.md, subfolders) is saved with the version too. Before every request the
// folder is set to the version the request is based on; afterwards its contents become the new version. The folder
// is only a working copy: versions in the design file stay the source of truth.
//
// Each design has a few "lanes" (subfolders) so runs that may overlap never share files: "main" for chat
// requests, "var-N" for variations built in parallel.

enum Workspace {
    static let root: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Design Studio/Workspaces", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }()

    /// Folders that are tooling, not design: left in place between runs (so installed packages stay), never saved.
    /// `.claude` is removed before every run so a design can't hand Claude its own settings.
    static let ignoredDirs: Set<String> = [".claude", "node_modules", ".git", ".cache", ".next", ".venv", "venv", "__pycache__", ".npm"]
    static let ignoredFiles: Set<String> = [".DS_Store", "package-lock.json", "yarn.lock", "pnpm-lock.yaml"]
    /// Files bigger than this aren't saved with a version (they would bloat the design file).
    static let maxFileSize = 2_000_000
    static let maxTotalSize = 8_000_000

    static func dir(design id: String, lane: String = "main") -> URL {
        root.appendingPathComponent(id, isDirectory: true).appendingPathComponent(lane, isDirectory: true)
    }

    /// Removes a design's working folders (when the design is deleted for good).
    static func remove(design id: String) {
        try? FileManager.default.removeItem(at: root.appendingPathComponent(id, isDirectory: true))
    }

    /// Removes working folders of designs that no longer exist (runs at launch, like the codebase cleanup).
    static func removeOrphans() {
        Task.detached(priority: .utility) {
            let ids = Store.allIDs()
            guard !ids.isEmpty else { return }
            let fm = FileManager.default
            for name in (try? fm.contentsOfDirectory(atPath: root.path)) ?? [] where !name.hasPrefix(".") && !ids.contains(name) {
                try? fm.removeItem(at: root.appendingPathComponent(name))
            }
        }
    }

    /// Pages of a version as files (single-page designs are index.html).
    static func pages(of v: DesignVersion?) -> [DesignPage] {
        guard let v else { return [] }
        if let p = v.pages, !p.isEmpty { return p }
        return [DesignPage(name: "index.html", title: "Home", html: v.html)]
    }

    /// A page of a design: a top-level .html file.
    static func isPage(_ path: String) -> Bool { !path.contains("/") && path.lowercased().hasSuffix(".html") }

    /// Every file of a version by path (pages first), as text when it is text.
    static func contents(of v: DesignVersion?) -> [String: String] {
        var out: [String: String] = [:]
        for pg in pages(of: v) { out[pg.name] = pg.html }
        for f in v?.files ?? [] { out[f.path] = f.text ?? "(binary file, \(ByteCountFormatter.string(fromByteCount: Int64(f.size), countStyle: .file)))" }
        return out
    }

    /// Text of one file of a version ("" if it isn't there).
    static func text(of v: DesignVersion?, _ path: String) -> String { contents(of: v)[path] ?? "" }

    /// Top-level .html files currently in a folder.
    static func htmlFiles(in dir: URL) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return names.filter { isPage($0) && !$0.hasPrefix(".") }.sorted()
    }

    /// Relative paths of every design file in a folder (tooling folders and ignored files left out).
    static func allFiles(in dir: URL) -> [String] {
        let fm = FileManager.default
        let base = dir.standardizedFileURL.resolvingSymlinksInPath().path
        guard let en = fm.enumerator(at: dir, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else { return [] }
        var out: [String] = []
        for case let url as URL in en {
            let name = url.lastPathComponent
            let vals = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if vals?.isDirectory == true {
                if ignoredDirs.contains(name) { en.skipDescendants() }
                continue
            }
            if vals?.isSymbolicLink == true || ignoredFiles.contains(name) { continue }
            let full = url.standardizedFileURL.resolvingSymlinksInPath().path
            guard full.hasPrefix(base + "/") else { continue }
            out.append(String(full.dropFirst(base.count + 1)))
        }
        return out.sorted()
    }

    /// Sets the folder to exactly this version's files. Files whose content is already right are left untouched
    /// (so Claude's knowledge of them stays valid); other files are removed, tooling folders (node_modules…) kept.
    static func prepare(_ dir: URL, for v: DesignVersion?) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try? fm.removeItem(at: dir.appendingPathComponent(".claude"))
        var want: [String: Data] = [:]
        for pg in pages(of: v) { want[pg.name] = Data(pg.html.utf8) }
        for f in v?.files ?? [] where safePath(f.path) { want[f.path] = f.bytes }
        for path in allFiles(in: dir) where want[path] == nil {
            try? fm.removeItem(at: dir.appendingPathComponent(path))
        }
        removeEmptyFolders(in: dir)
        for (path, data) in want {
            let url = dir.appendingPathComponent(path)
            if let now = try? Data(contentsOf: url), now == data { continue }
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        }
    }

    /// Inside the folder, and never into `.claude` (or other tooling): a design must not hand Claude its own settings.
    /// Compared in lower case, as the disk usually ignores case.
    private static func safePath(_ p: String) -> Bool {
        !p.isEmpty && !p.hasPrefix("/")
            && !p.split(separator: "/").contains { $0 == ".." || ignoredDirs.contains($0.lowercased()) }
    }

    private static func removeEmptyFolders(in dir: URL) {
        let fm = FileManager.default
        guard let en = fm.enumerator(at: dir, includingPropertiesForKeys: [.isDirectoryKey]) else { return }
        var dirs: [URL] = []
        for case let url as URL in en where (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
            if ignoredDirs.contains(url.lastPathComponent) { en.skipDescendants(); continue }
            dirs.append(url)
        }
        for d in dirs.sorted(by: { $0.path.count > $1.path.count }) {
            if ((try? fm.contentsOfDirectory(atPath: d.path)) ?? ["x"]).allSatisfy({ $0 == ".DS_Store" }) { try? fm.removeItem(at: d) }
        }
    }

    /// Reads a file back as text (nil if missing or not text).
    static func read(_ name: String, in dir: URL) -> String? {
        try? String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8)
    }

    /// What `collect` found.
    struct Collected {
        var html: String
        var pages: [DesignPage]?
        var files: [DesignFile]?
        var skipped: [String] = []   // files too big to keep
    }

    /// The folder as a design: index.html first, then the base version's pages in their order, then new pages,
    /// plus every other file. Empty pages are pages Claude removed. nil = no page left.
    static func collect(_ dir: URL, base: DesignVersion?) -> Collected? {
        let basePages = pages(of: base)
        var names = htmlFiles(in: dir)
        let order = basePages.map(\.name)
        names.sort { a, b in
            func rank(_ n: String) -> (Int, Int, String) {
                if n == "index.html" { return (0, 0, n) }
                if let i = order.firstIndex(of: n) { return (1, i, n) }
                return (2, 0, n)
            }
            return rank(a) < rank(b)
        }
        var out: [DesignPage] = []
        for n in names {
            guard let html = read(n, in: dir), html.trimmingCharacters(in: .whitespacesAndNewlines).count > 20 else { continue }
            let old = basePages.first { $0.name == n }
            out.append(DesignPage(name: n, title: old?.title ?? title(in: html) ?? defaultTitle(n), html: html))
        }
        guard let main = out.first else { return nil }
        var files: [DesignFile] = [], skipped: [String] = [], total = 0
        for path in allFiles(in: dir) where !isPage(path) {
            guard let data = try? Data(contentsOf: dir.appendingPathComponent(path)) else { continue }
            // 3D models are big by nature: they have their own limit.
            if ModelImport.isModel(path) {
                if data.count > ModelImport.maxSize { skipped.append(path); continue }
            } else if path.hasPrefix(OfflineBundle.dir + "/") {
                // Downloaded fonts, images and scripts (Offline tab) are always kept, whatever their size.
            } else {
                if data.count > maxFileSize || total + data.count > maxTotalSize { skipped.append(path); continue }
                total += data.count
            }
            if isText(path, data), let s = String(data: data, encoding: .utf8) { files.append(DesignFile(path: path, text: s)) }
            else { files.append(DesignFile(path: path, data: data)) }
        }
        return Collected(html: main.html, pages: out.count > 1 ? out : nil, files: files.isEmpty ? nil : files, skipped: skipped)
    }

    private static let textExtensions: Set<String> = ["css", "js", "mjs", "cjs", "ts", "tsx", "jsx", "json", "md", "txt", "svg", "html", "htm",
                                                      "xml", "yml", "yaml", "csv", "toml", "py", "sh", "scss", "less", "map", "vue", "svelte"]
    private static func isText(_ path: String, _ data: Data) -> Bool {
        let ext = (path as NSString).pathExtension.lowercased()
        if textExtensions.contains(ext) || ext.isEmpty { return !data.prefix(8000).contains(0) }
        return false
    }

    /// Names of the files that differ between two versions (changed, added or removed), pages first.
    static func changedPages(from a: DesignVersion?, to b: DesignVersion?) -> [String] {
        let ca = contents(of: a), cb = contents(of: b)
        let binA = Dictionary((a?.files ?? []).map { ($0.path, $0.data) }, uniquingKeysWith: { x, _ in x })
        let binB = Dictionary((b?.files ?? []).map { ($0.path, $0.data) }, uniquingKeysWith: { x, _ in x })
        return Set(ca.keys).union(cb.keys)
            .filter { ca[$0] != cb[$0] || binA[$0] != binB[$0] }
            .sorted { (isPage($0) ? 0 : 1, $0) < (isPage($1) ? 0 : 1, $1) }
    }

    static func title(in html: String) -> String? {
        guard let r = html.range(of: #"<title[^>]*>([^<]{1,80})</title>"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
        let inner = html[r].replacingOccurrences(of: #"</?title[^>]*>"#, with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // "Pricing — Acme" → "Pricing": the page part is what the page switcher needs.
        let first = inner.components(separatedBy: CharacterSet(charactersIn: "—–|·")).first?.trimmingCharacters(in: .whitespaces) ?? inner
        return first.isEmpty ? nil : String(first.prefix(40))
    }

    static func defaultTitle(_ name: String) -> String {
        name.replacingOccurrences(of: ".html", with: "").replacingOccurrences(of: "-", with: " ").capitalized
            .replacingOccurrences(of: "Index", with: "Home")
    }

    /// Writes a version as a folder (pages through `render`, every other file as it is): exports, Open in Browser.
    static func export(_ v: DesignVersion, to dir: URL, render: (String) -> String) {
        let fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        for pg in pages(of: v) { try? render(pg.html).write(to: dir.appendingPathComponent(pg.name), atomically: true, encoding: .utf8) }
        for f in v.files ?? [] where safePath(f.path) {
            let url = dir.appendingPathComponent(f.path)
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? f.bytes.write(to: url)
        }
    }

    // MARK: inlining (the preview loads a page as one string, so the files it uses go inside it)

    /// The page with the local stylesheets, scripts and images it references inlined, from a version's files.
    static func inline(_ html: String, files: [DesignFile]) -> String {
        let byPath = Dictionary(files.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        let key = InlineCache.key(html, files)
        if let hit = InlineCache.get(key) { return hit }
        let out = Inliner(lookup: { byPath[$0]?.bytes }).page(html)
        if out.utf8.count < 20_000_000 { InlineCache.set(key, out) }   // big 3D models: don't hold many copies
        return out
    }

    /// The same, reading the files from a working folder (live previews while Claude works).
    static func inline(_ html: String, dir: URL) -> String {
        Inliner(lookup: { p in
            guard safePath(p) else { return nil }
            return try? Data(contentsOf: dir.appendingPathComponent(p))
        }).page(html)
    }
}

private enum InlineCache {
    nonisolated(unsafe) static var store: [Int: String] = [:]
    static let lock = NSLock()
    static func key(_ html: String, _ files: [DesignFile]) -> Int {
        var h = Hasher(); h.combine(html); h.combine(files); return h.finalize()
    }
    static func get(_ k: Int) -> String? { lock.lock(); defer { lock.unlock() }; return store[k] }
    static func set(_ k: Int, _ v: String) {
        lock.lock(); defer { lock.unlock() }
        if store.count > 24 { store.removeAll() }
        store[k] = v
    }
}

/// Replaces references to local files with their contents: <link rel=stylesheet> → <style>, <script src> → inline
/// script, images/fonts/media in src, poster and CSS url() → data: URLs.
private struct Inliner {
    let lookup: (String) -> Data?

    private static let linkRe = try! NSRegularExpression(pattern: #"<link\b[^>]*>"#, options: .caseInsensitive)
    private static let scriptRe = try! NSRegularExpression(pattern: #"<script\b([^>]*?)\bsrc\s*=\s*["']([^"']+)["']([^>]*)>\s*</script>"#, options: .caseInsensitive)
    private static let attrRe = try! NSRegularExpression(pattern: #"\b(src|poster|href|data-src)\s*=\s*(["'])([^"']+)\2"#, options: .caseInsensitive)
    private static let urlRe = try! NSRegularExpression(pattern: #"url\(\s*(["']?)([^"')]+)\1\s*\)"#, options: .caseInsensitive)
    private static let styleBlockRe = try! NSRegularExpression(pattern: #"(<style\b[^>]*>)([\s\S]*?)(</style>)"#, options: .caseInsensitive)

    func page(_ html: String) -> String {
        var s = replace(Self.linkRe, in: html) { m, ns in
            let tag = ns.substring(with: m.range)
            guard let rel = attr("rel", in: tag)?.lowercased(), let href = attr("href", in: tag) else { return nil }
            if rel.contains("stylesheet"), let path = resolve(href, from: ""), let data = lookup(path), let css = String(data: data, encoding: .utf8) {
                let media = attr("media", in: tag).map { " media=\"\($0)\"" } ?? ""
                return "<style data-file=\"\(path)\"\(media)>\n\(urls(in: css, from: path))\n</style>"
            }
            if rel.contains("icon"), let u = dataURL(href, from: "") { return tag.replacingOccurrences(of: href, with: u) }
            return nil
        }
        s = replace(Self.scriptRe, in: s) { m, ns in
            let src = ns.substring(with: m.range(at: 2))
            guard let path = resolve(src, from: ""), let data = lookup(path), var js = String(data: data, encoding: .utf8) else { return nil }
            js = js.replacingOccurrences(of: "</script", with: "<\\/script", options: .caseInsensitive)
            return "<script\(ns.substring(with: m.range(at: 1)))\(ns.substring(with: m.range(at: 3))) data-file=\"\(path)\">\n\(js)\n</script>"
        }
        // Attributes pointing at media files (an <a href="about.html"> isn't media, so it stays).
        s = replace(Self.attrRe, in: s) { m, ns in
            let value = ns.substring(with: m.range(at: 3))
            guard let u = dataURL(value, from: "") else { return nil }
            return "\(ns.substring(with: m.range(at: 1)))=\(ns.substring(with: m.range(at: 2)))\(u)\(ns.substring(with: m.range(at: 2)))"
        }
        // url(...) inside <style> blocks and style attributes.
        s = replace(Self.styleBlockRe, in: s) { m, ns in
            ns.substring(with: m.range(at: 1)) + urls(in: ns.substring(with: m.range(at: 2)), from: "") + ns.substring(with: m.range(at: 3))
        }
        return s
    }

    private func urls(in css: String, from base: String) -> String {
        replace(Self.urlRe, in: css) { m, ns in
            dataURL(ns.substring(with: m.range(at: 2)), from: base).map { "url(\"\($0)\")" }
        }
    }

    private static let mime: [String: String] = [
        "png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif", "webp": "image/webp", "avif": "image/avif",
        "svg": "image/svg+xml", "ico": "image/x-icon", "bmp": "image/bmp",
        "woff": "font/woff", "woff2": "font/woff2", "ttf": "font/ttf", "otf": "font/otf",
        "mp4": "video/mp4", "webm": "video/webm", "mov": "video/quicktime", "mp3": "audio/mpeg", "wav": "audio/wav", "ogg": "audio/ogg",
        "glb": "model/gltf-binary", "gltf": "model/gltf+json", "obj": "model/obj", "stl": "model/stl", "usdz": "model/vnd.usdz+zip",
    ]

    private func dataURL(_ ref: String, from base: String) -> String? {
        guard let path = resolve(ref, from: base), let type = Self.mime[(path as NSString).pathExtension.lowercased()],
              let data = lookup(path) else { return nil }
        return "data:\(type);base64,\(data.base64EncodedString())"
    }

    /// A relative reference as a path in the folder (nil for web URLs, anchors, data: and absolute paths).
    private func resolve(_ ref: String, from base: String) -> String? {
        var r = ref.trimmingCharacters(in: .whitespaces)
        if r.isEmpty || r.hasPrefix("#") || r.hasPrefix("/") || r.contains(":") { return nil }
        if let q = r.firstIndex(where: { $0 == "?" || $0 == "#" }) { r = String(r[..<q]) }
        r = r.removingPercentEncoding ?? r
        var parts = (base as NSString).deletingLastPathComponent.split(separator: "/").map(String.init)
        for c in r.split(separator: "/").map(String.init) {
            if c == "." || c.isEmpty { continue }
            if c == ".." { if parts.isEmpty { return nil }; parts.removeLast() } else { parts.append(c) }
        }
        return parts.isEmpty ? nil : parts.joined(separator: "/")
    }

    private func attr(_ name: String, in tag: String) -> String? {
        guard let r = tag.range(of: #"\b\#(name)\s*=\s*(["'])([^"']*)\1"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
        let m = String(tag[r])
        guard let eq = m.firstIndex(of: "=") else { return nil }
        return m[m.index(after: eq)...].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
    }

    private func replace(_ re: NSRegularExpression, in s: String, _ f: (NSTextCheckingResult, NSString) -> String?) -> String {
        let ns = s as NSString
        let matches = re.matches(in: s, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return s }
        var out = "", last = 0
        for m in matches {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            out += f(m, ns) ?? ns.substring(with: m.range)
            last = m.range.location + m.range.length
        }
        return out + ns.substring(from: last)
    }
}
