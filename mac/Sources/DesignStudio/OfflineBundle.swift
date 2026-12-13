import SwiftUI
import AppKit
import Foundation

// MARK: - Offline
//
// Makes a design work without internet: every web font, image, script and stylesheet it loads from the web is
// downloaded into `assets/offline/` and the references are rewritten to the local copies. The result is a normal
// version, so the files can be seen and edited like any other. `assets/offline/sources.json` remembers where each
// file came from, so a file can be re-downloaded, replaced or put back online. "Offline site (.zip)" runs the same
// step on the fly and packs the result.

/// One downloaded file and the web address it came from.
struct OfflineSource: Codable, Hashable, Identifiable {
    var url: String
    var path: String
    var kind: String     // font, image, media, style, script, model, file
    var bytes: Int
    var id: String { path }
}

enum OfflineBundle {
    static let dir = "assets/offline"
    static let manifestPath = "assets/offline/sources.json"
    static let latinKey = "offlineLatinOnly"

    /// Google Fonts ships every language as its own file; most designs need Latin only.
    static var latinOnly: Bool { UserDefaults.standard.object(forKey: latinKey) as? Bool ?? true }

    /// A reference that still points at the web.
    struct Online: Hashable, Identifiable {
        var url: String
        var kind: String
        var usedIn: [String]
        var id: String { url }
    }

    struct Outcome {
        var pages: [DesignPage]
        var files: [DesignFile]
        var sources: [OfflineSource]
        var failed: [(url: String, reason: String)] = []
        var downloaded = 0
    }

    // MARK: kinds

    private static let fontExt: Set<String> = ["woff", "woff2", "ttf", "otf", "eot"]
    private static let imageExt: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "avif", "svg", "ico", "bmp"]
    private static let mediaExt: Set<String> = ["mp4", "webm", "mov", "mp3", "wav", "ogg", "m4a"]
    private static let modelExt: Set<String> = ["glb", "gltf", "hdr", "ktx2", "obj", "stl", "usdz"]
    private static let textExt: Set<String> = ["css", "js", "mjs", "json", "svg", "txt", "gltf", "html"]

    static func kindOf(_ e: String) -> String? {
        let e = e.lowercased()
        if fontExt.contains(e) { return "font" }
        if imageExt.contains(e) { return "image" }
        if mediaExt.contains(e) { return "media" }
        if modelExt.contains(e) { return "model" }
        if e == "css" { return "style" }
        if e == "js" || e == "mjs" { return "script" }
        if e == "json" { return "file" }
        return nil
    }

    private static func ext(ofRef ref: String) -> String {
        var r = ref
        if let q = r.firstIndex(where: { $0 == "?" || $0 == "#" }) { r = String(r[..<q]) }
        return (r as NSString).pathExtension
    }

    static func kindOrder(_ all: [String]) -> [String] {
        let order = ["font", "style", "script", "image", "media", "model", "file"]
        return order.filter(all.contains) + Set(all).subtracting(order).sorted()
    }

    static func icon(_ kind: String) -> String {
        switch kind {
        case "font": "textformat"
        case "image": "photo"
        case "media": "play.rectangle"
        case "style": "paintbrush"
        case "script": "chevron.left.forwardslash.chevron.right"
        case "model": "cube"
        default: "doc"
        }
    }

    // MARK: reading and rewriting references

    enum TextKind { case html, css, js }

    static func textKind(_ path: String) -> TextKind? {
        switch (path as NSString).pathExtension.lowercased() {
        case "html", "htm": .html
        case "css": .css
        case "js", "mjs": .js
        default: nil
        }
    }

    private static let tagRe = try! NSRegularExpression(pattern: #"<([a-zA-Z][a-zA-Z0-9-]*)\b([^<>]*)>"#)
    private static let attrRe = try! NSRegularExpression(pattern: #"([a-zA-Z][a-zA-Z0-9:_-]*)\s*=\s*(["'])([\s\S]*?)\2"#)
    private static let styleRe = try! NSRegularExpression(pattern: #"(<style\b[^>]*>)([\s\S]*?)(</style>)"#, options: .caseInsensitive)
    private static let scriptRe = try! NSRegularExpression(pattern: #"(<script\b[^>]*>)([\s\S]*?)(</script>)"#, options: .caseInsensitive)
    private static let urlRe = try! NSRegularExpression(pattern: #"url\(\s*(["']?)([^"')]+)\1\s*\)"#, options: .caseInsensitive)
    private static let importRe = try! NSRegularExpression(pattern: #"@import\s+(["'])([^"']+)\1"#, options: .caseInsensitive)
    private static let stringRe = try! NSRegularExpression(pattern: #"(["'`])([^"'`\s\\]{4,500})\1"#)

    private static func sub(_ re: NSRegularExpression, in s: String, _ f: (NSTextCheckingResult, NSString) -> String?) -> String {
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

    private static func skip(_ ref: String) -> Bool {
        let r = ref.trimmingCharacters(in: .whitespaces).lowercased()
        return r.isEmpty || r.hasPrefix("#") || r.hasPrefix("data:") || r.hasPrefix("blob:") || r.hasPrefix("javascript:")
            || r.hasPrefix("mailto:") || r.hasPrefix("tel:") || r.hasPrefix("about:")
    }

    /// Walks every asset reference of a page, stylesheet or script and lets `map(reference, kind)` replace it
    /// (nil keeps it). Links (`<a href>`) are not assets and are never touched.
    static func transform(_ text: String, as tk: TextKind, _ map: (String, String) -> String?) -> String {
        switch tk {
        case .css: return css(text, map)
        case .js: return js(text, map)
        case .html: return html(text, map)
        }
    }

    private static func css(_ s: String, _ map: (String, String) -> String?) -> String {
        var out = sub(importRe, in: s) { m, ns in
            let q = ns.substring(with: m.range(at: 1)), ref = ns.substring(with: m.range(at: 2))
            guard !skip(ref), let n = map(ref, "style") else { return nil }
            return "@import \(q)\(n)\(q)"
        }
        out = sub(urlRe, in: out) { m, ns in
            let ref = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
            guard !skip(ref), let n = map(ref, kindOf(ext(ofRef: ref)) ?? "image") else { return nil }
            return "url(\"\(n)\")"
        }
        return out
    }

    private static func js(_ s: String, _ map: (String, String) -> String?) -> String {
        sub(stringRe, in: s) { m, ns in
            let q = ns.substring(with: m.range(at: 1)), ref = ns.substring(with: m.range(at: 2))
            guard !skip(ref), let k = kindOf(ext(ofRef: ref)), ref.contains("/") else { return nil }
            guard let n = map(ref, k) else { return nil }
            return q + n + q
        }
    }

    private static func html(_ s: String, _ map: (String, String) -> String?) -> String {
        var out = sub(styleRe, in: s) { m, ns in
            ns.substring(with: m.range(at: 1)) + css(ns.substring(with: m.range(at: 2)), map) + ns.substring(with: m.range(at: 3))
        }
        out = sub(scriptRe, in: out) { m, ns in
            let open = ns.substring(with: m.range(at: 1)), body = ns.substring(with: m.range(at: 2))
            if body.isEmpty || open.lowercased().contains("ld+json") { return nil }
            return open + js(body, map) + ns.substring(with: m.range(at: 3))
        }
        return sub(tagRe, in: out) { m, ns in
            let name = ns.substring(with: m.range(at: 1)).lowercased()
            if ["iframe", "frame", "embed", "a", "form", "area", "base"].contains(name) { return nil }
            let attrs = ns.substring(with: m.range(at: 2))
            let rel = Self.value("rel", in: attrs)?.lowercased() ?? ""
            let linkKind: String? = name != "link" ? nil
                : rel.contains("stylesheet") ? "style"
                : rel.contains("icon") ? "image"
                : rel.contains("modulepreload") ? "script"
                : rel.contains("preload") ? (Self.value("as", in: attrs).flatMap { ["font": "font", "style": "style", "script": "script", "image": "image"][$0.lowercased()] } ?? "file")
                : rel.contains("manifest") ? "file" : "-"
            let newAttrs = sub(attrRe, in: attrs) { am, ans in
                let an = ans.substring(with: am.range(at: 1)).lowercased(), q = ans.substring(with: am.range(at: 2))
                let raw = ans.substring(with: am.range(at: 3))
                let val = raw.replacingOccurrences(of: "&amp;", with: "&")
                func put(_ v: String) -> String {
                    "\(ans.substring(with: am.range(at: 1)))=\(q)\(v.replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&", with: "&amp;"))\(q)"
                }
                switch an {
                case "src", "poster", "data-src", "data-poster":
                    guard !skip(val) else { return nil }
                    let k = name == "script" ? "script" : ["video", "audio"].contains(name) ? "media"
                        : kindOf(ext(ofRef: val)) ?? "image"
                    return map(val, k).map(put)
                case "href":
                    guard let lk = linkKind, lk != "-", !skip(val) else { return nil }
                    return map(val, lk).map(put)
                case "srcset", "data-srcset":
                    var changed = false
                    let parts = val.split(separator: ",").map { cand -> String in
                        let t = cand.trimmingCharacters(in: .whitespaces)
                        let bits = t.split(separator: " ", maxSplits: 1).map(String.init)
                        guard let u = bits.first, !skip(u), let n = map(u, "image") else { return t }
                        changed = true
                        return bits.count > 1 ? "\(n) \(bits[1])" : n
                    }
                    return changed ? put(parts.joined(separator: ", ")) : nil
                case "style":
                    let n = css(val, map)
                    return n == val ? nil : put(n)
                default: return nil
                }
            }
            if newAttrs == attrs { return nil }
            return "<\(ns.substring(with: m.range(at: 1)))\(newAttrs)>"
        }
    }

    private static func value(_ name: String, in attrs: String) -> String? {
        for m in attrRe.matches(in: attrs, range: NSRange(location: 0, length: (attrs as NSString).length)) {
            let ns = attrs as NSString
            if ns.substring(with: m.range(at: 1)).lowercased() == name { return ns.substring(with: m.range(at: 3)) }
        }
        return nil
    }

    // MARK: paths

    /// "https://…" for a reference that points at the web (nil for local references).
    static func remoteURL(_ ref: String) -> String? {
        let r = ref.trimmingCharacters(in: .whitespacesAndNewlines)
        if r.hasPrefix("//") { return "https:" + stripFragment(r) }
        if r.lowercased().hasPrefix("https://") || r.lowercased().hasPrefix("http://") { return stripFragment(r) }
        return nil
    }

    private static func stripFragment(_ s: String) -> String { s.firstIndex(of: "#").map { String(s[..<$0]) } ?? s }

    /// A relative reference from the file `from` as a path in the design (nil for the web, anchors and absolute paths).
    static func resolve(_ ref: String, from file: String) -> String? {
        var r = ref.trimmingCharacters(in: .whitespaces)
        if r.isEmpty || r.hasPrefix("#") || r.hasPrefix("/") || r.contains(":") { return nil }
        if let q = r.firstIndex(where: { $0 == "?" || $0 == "#" }) { r = String(r[..<q]) }
        r = r.removingPercentEncoding ?? r
        var parts = (file as NSString).deletingLastPathComponent.split(separator: "/").map(String.init)
        for c in r.split(separator: "/").map(String.init) {
            if c == "." || c.isEmpty { continue }
            if c == ".." { if parts.isEmpty { return nil }; parts.removeLast() } else { parts.append(c) }
        }
        return parts.isEmpty ? nil : parts.joined(separator: "/")
    }

    /// The reference to `path` as written in the file `file`.
    static func rel(_ path: String, from file: String) -> String {
        let base = (file as NSString).deletingLastPathComponent.split(separator: "/").map(String.init)
        let target = path.split(separator: "/").map(String.init)
        var i = 0
        while i < base.count, i < target.count - 1, base[i] == target[i] { i += 1 }
        let up = Array(repeating: "..", count: base.count - i)
        return (up + target[i...]).joined(separator: "/")
    }

    private static func slug(_ s: String, max: Int = 60) -> String {
        var out = ""
        for ch in s.lowercased() {
            if ch.isLetter || ch.isNumber || ch == "." || ch == "_" { out.append(ch) }
            else if out.last != "-" { out.append("-") }
        }
        return String(out.trimmingCharacters(in: CharacterSet(charactersIn: "-.")).prefix(max))
    }

    private static func fileExtension(mime: String?, url: URL, kind: String) -> String {
        let m = (mime ?? "").lowercased()
        let table: [(String, String)] = [("jpeg", "jpg"), ("png", "png"), ("webp", "webp"), ("gif", "gif"), ("svg", "svg"), ("avif", "avif"),
                                         ("woff2", "woff2"), ("woff", "woff"), ("ttf", "ttf"), ("opentype", "otf"), ("css", "css"),
                                         ("javascript", "js"), ("mp4", "mp4"), ("webm", "webm"), ("mpeg", "mp3"), ("json", "json")]
        let fromURL = url.pathExtension.lowercased()
        if kindOf(fromURL) != nil { return fromURL }
        for (k, v) in table where m.contains(k) { return v }
        switch kind {
        case "font": return "woff2"
        case "style": return "css"
        case "script": return "js"
        case "media": return "mp4"
        default: return "jpg"
        }
    }

    /// Where a downloaded file goes. Scripts keep their web path so the imports between them stay valid.
    private static func localPath(_ url: URL, kind: String, mime: String?, taken: inout Set<String>) -> String {
        let host = (url.host ?? "web").lowercased()
        let e = fileExtension(mime: mime, url: url, kind: kind)
        var path: String
        if kind == "script" {
            let comps = url.path.split(separator: "/").map { slug(String($0), max: 80) }.filter { !$0.isEmpty }
            var name = comps.joined(separator: "/")
            if name.isEmpty { name = "script" }
            if (name as NSString).pathExtension.isEmpty { name += "." + e }
            path = "\(dir)/js/\(slug(host))/\(name)"
        } else {
            let folder = ["font": "fonts", "image": "img", "media": "media", "style": "css"][kind] ?? "files"
            var stem: String
            let comps = url.path.split(separator: "/").map(String.init)
            if host == "fonts.googleapis.com" { stem = "google-fonts" }
            else if host == "fonts.gstatic.com", comps.count >= 3 {
                // /s/gloock/v8/Iurb6YFw….woff2 → gloock-rbjilj (two subsets of one family stay apart)
                stem = slug(comps[1]) + "-" + slug(String(((comps.last ?? "") as NSString).deletingPathExtension.suffix(6)))
            }
            else {
                let last = (url.lastPathComponent as NSString).deletingPathExtension
                let hasExt = kindOf(url.pathExtension) != nil
                stem = hasExt ? slug(last) : slug(url.path.split(separator: "/").joined(separator: "-"))
                if stem.isEmpty { stem = slug(host) }
            }
            path = "\(dir)/\(folder)/\(stem).\(e)"
        }
        if taken.contains(path) {
            let base = (path as NSString).deletingPathExtension, pe = (path as NSString).pathExtension
            var n = 2
            while taken.contains("\(base)-\(n).\(pe)") { n += 1 }
            path = "\(base)-\(n).\(pe)"
        }
        taken.insert(path)
        return path
    }

    // MARK: scanning

    /// Texts of a design that can hold references: pages and its own stylesheets and scripts (not downloaded libraries).
    private static func texts(_ pages: [DesignPage], _ files: [DesignFile]) -> [(path: String, text: String, kind: TextKind)] {
        var out: [(String, String, TextKind)] = pages.map { ($0.name, $0.html, .html) }
        for f in files {
            guard let t = f.text, let tk = textKind(f.path), tk != .html, !f.path.hasPrefix(dir + "/js/") else { continue }
            out.append((f.path, t, tk))
        }
        return out
    }

    /// Everything the design still loads from the web.
    static func online(pages: [DesignPage], files: [DesignFile]) -> [Online] {
        var order: [String] = [], kinds: [String: String] = [:], used: [String: [String]] = [:]
        for t in texts(pages, files) {
            _ = transform(t.text, as: t.kind) { ref, kind in
                guard let u = remoteURL(ref) else { return nil }
                if kinds[u] == nil { order.append(u); kinds[u] = kind }
                if used[u]?.contains(t.path) != true { used[u, default: []].append(t.path) }
                return nil
            }
        }
        return order.map { Online(url: $0, kind: kinds[$0] ?? "file", usedIn: used[$0] ?? []) }
    }

    static func sources(in files: [DesignFile]) -> [OfflineSource] {
        guard let t = files.first(where: { $0.path == manifestPath })?.text, let d = t.data(using: .utf8),
              let list = try? JSONDecoder().decode([OfflineSource].self, from: d) else { return [] }
        return list.filter { s in files.contains { $0.path == s.path } }
    }

    // MARK: localizing

    private static func isSafe(_ url: URL) async -> Bool {
        guard url.scheme == "https" || url.scheme == "http", let h = url.host?.lowercased() else { return false }
        if SiteCapture.allowLocal { return true }
        if SiteCapture.lexicalProblem(h) != nil { return false }
        let addrs = await Task.detached { SiteCapture.resolve(h) }.value
        return !addrs.contains(where: SiteCapture.isPrivate)
    }

    private struct Failure: Error { let reason: String }

    private static func fetch(_ url: URL, kind: String) async throws -> (Data, String?) {
        var req = URLRequest(url: url, timeoutInterval: 25)
        // A browser's User-Agent, so font services answer with WOFF2 files.
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
                     forHTTPHeaderField: "User-Agent")
        req.setValue(kind == "style" ? "text/css,*/*;q=0.1" : kind == "image" ? "image/*,*/*;q=0.5" : "*/*", forHTTPHeaderField: "Accept")
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse else { throw Failure(reason: "No answer") }
            guard (200..<300).contains(http.statusCode) else { throw Failure(reason: "HTTP \(http.statusCode)") }
            guard !data.isEmpty else { throw Failure(reason: "Empty") }
            return (data, http.value(forHTTPHeaderField: "Content-Type"))
        } catch let f as Failure { throw f }
        catch { throw Failure(reason: (error as? URLError).map { $0.code == .notConnectedToInternet ? "Offline" : $0.code == .timedOut ? "Timed out" : "Can't reach it" } ?? "Failed") }
    }

    private static let fontFaceRe = try! NSRegularExpression(pattern: #"/\*\s*([a-z0-9-]+)\s*\*/\s*@font-face\s*\{[^}]*\}\s*"#)

    /// Google's stylesheet, without the blocks for scripts other than Latin.
    static func latinBlocks(_ css: String) -> String {
        sub(fontFaceRe, in: css) { m, ns in
            ["latin", "latin-ext"].contains(ns.substring(with: m.range(at: 1))) ? nil : ""
        }
    }

    private static func relativeImports(_ js: String) -> [String] {
        let re = try! NSRegularExpression(pattern: #"(?:from|import)\s*\(?\s*["'](\.{1,2}/[^"']+)["']"#)
        let ns = js as NSString
        return re.matches(in: js, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range(at: 1)) }
    }

    static func file(_ path: String, _ data: Data) -> DesignFile {
        if textExt.contains((path as NSString).pathExtension.lowercased()), !data.prefix(8000).contains(0), let s = String(data: data, encoding: .utf8) {
            return DesignFile(path: path, text: s)
        }
        return DesignFile(path: path, data: data)
    }

    private static func set(_ files: inout [DesignFile], _ f: DesignFile) {
        if let i = files.firstIndex(where: { $0.path == f.path }) { files[i] = f } else { files.append(f) }
    }

    private static func manifest(_ sources: [OfflineSource]) -> DesignFile {
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = (try? enc.encode(sources.sorted { $0.path < $1.path })) ?? Data("[]".utf8)
        return DesignFile(path: manifestPath, text: String(data: data, encoding: .utf8) ?? "[]")
    }

    /// Downloads what the design loads from the web and rewrites the references. `only` limits it to some addresses.
    @MainActor
    static func localize(pages inPages: [DesignPage], files inFiles: [DesignFile], only: Set<String>? = nil, latinOnly: Bool,
                         progress: @escaping (String) -> Void) async -> Outcome {
        var pages = inPages, files = inFiles
        var sources = Self.sources(in: files)
        var taken = Set(files.map(\.path))
        var done: [String: String] = Dictionary(sources.map { ($0.url, $0.path) }, uniquingKeysWith: { a, _ in a })
        var errors: [String: String] = [:]
        var downloaded = 0

        // What to fetch, in order of appearance.
        var queue: [(url: String, kind: String)] = []
        for o in online(pages: pages, files: files) where only?.contains(o.url) ?? true { queue.append((o.url, o.kind)) }

        // The pictures and fonts come down several at a time; stylesheets and scripts then use what was fetched.
        var cache: [String: (Data, String?)] = [:]
        func prefetch(_ items: [(url: String, kind: String)]) async {
            let fresh = items.filter { cache[$0.url] == nil && errors[$0.url] == nil && done[$0.url] == nil }
            var i = 0
            while i < fresh.count {
                let batch = Array(fresh[i..<min(i + 6, fresh.count)])
                progress("Downloading \(min(i + 1, fresh.count)) of \(fresh.count)…")
                await withTaskGroup(of: (String, Result<(Data, String?), Failure>).self) { g in
                    for b in batch {
                        g.addTask {
                            guard let u = URL(string: b.url), await isSafe(u) else { return (b.url, .failure(Failure(reason: "Blocked address"))) }
                            do { return (b.url, .success(try await fetch(u, kind: b.kind))) }
                            catch let f as Failure { return (b.url, .failure(f)) }
                            catch { return (b.url, .failure(Failure(reason: "Failed"))) }
                        }
                    }
                    for await (u, r) in g {
                        switch r { case .success(let v): cache[u] = v; case .failure(let f): errors[u] = f.reason }
                    }
                }
                i += 6
            }
        }
        await prefetch(queue)

        func get(_ address: String, kind hint: String, depth: Int) async -> String? {
            if let p = done[address] { return p }
            guard depth <= 4, let url = URL(string: address) else { return nil }
            if cache[address] == nil, errors[address] == nil { await prefetch([(address, hint)]) }
            guard let (data, mime) = cache[address] else { return nil }
            downloaded += 1
            let m = (mime ?? "").lowercased()
            let kind = m.contains("css") ? "style" : m.contains("javascript") ? "script" : m.contains("font") ? "font"
                : m.hasPrefix("image/") ? "image" : m.hasPrefix("video/") || m.hasPrefix("audio/") ? "media" : hint
            let path = localPath(url, kind: kind, mime: mime, taken: &taken)
            done[address] = path
            var out = data
            if kind == "style", var css = String(data: data, encoding: .utf8) {
                if latinOnly, url.host == "fonts.googleapis.com" { css = latinBlocks(css) }
                var refs: [String] = []
                _ = transform(css, as: .css) { ref, _ in refs.append(ref); return nil }
                var local: [String: String] = [:]
                var batch: [(url: String, kind: String)] = []
                for r in refs { if let a = URL(string: r, relativeTo: url)?.absoluteURL.absoluteString { batch.append((stripFragment(a), "font")) } }
                await prefetch(batch)
                for r in refs where local[r] == nil {
                    guard let a = URL(string: r, relativeTo: url)?.absoluteURL.absoluteString else { continue }
                    if let p = await get(stripFragment(a), kind: kindOf(ext(ofRef: r)) ?? "font", depth: depth + 1) { local[r] = rel(p, from: path) }
                }
                css = transform(css, as: .css) { ref, _ in local[ref] }
                out = Data(css.utf8)
            } else if kind == "script", let js = String(data: data, encoding: .utf8) {
                for spec in relativeImports(js) {
                    if let a = URL(string: spec, relativeTo: url)?.absoluteURL.absoluteString { _ = await get(a, kind: "script", depth: depth + 1) }
                }
            }
            set(&files, file(path, out))
            sources.append(OfflineSource(url: address, path: path, kind: kind, bytes: out.count))
            return path
        }

        for (n, q) in queue.enumerated() {
            progress("Saving \(n + 1) of \(queue.count)…")
            _ = await get(q.url, kind: q.kind, depth: 0)
        }

        // Point the references at the local copies.
        func rewrite(_ path: String, _ text: String, _ tk: TextKind) -> String {
            transform(text, as: tk) { ref, _ in
                guard let u = remoteURL(ref), only?.contains(u) ?? true, let p = done[u] else { return nil }
                return rel(p, from: path)
            }
        }
        for i in pages.indices { pages[i].html = rewrite(pages[i].name, pages[i].html, .html) }
        for i in files.indices {
            guard let t = files[i].text, let tk = textKind(files[i].path), tk != .html,
                  !files[i].path.hasPrefix(dir + "/") else { continue }
            files[i].text = rewrite(files[i].path, t, tk)
        }

        let failed = queue.compactMap { q in done[q.url] == nil ? (q.url, errors[q.url] ?? "Skipped") : nil }
        if !sources.isEmpty { set(&files, manifest(sources)) }
        return Outcome(pages: pages, files: files, sources: sources, failed: failed, downloaded: downloaded)
    }

    // MARK: changing a source

    /// Puts a file back on the web: references go back to its address and the downloaded copy is removed.
    static func putOnline(_ s: OfflineSource, pages inPages: [DesignPage], files inFiles: [DesignFile]) -> Outcome {
        var pages = inPages, files = inFiles
        func back(_ file: String, _ text: String, _ tk: TextKind) -> String {
            transform(text, as: tk) { ref, _ in resolve(ref, from: file) == s.path ? s.url : nil }
        }
        let removed = files.first { $0.path == s.path }?.text ?? ""
        for i in pages.indices { pages[i].html = back(pages[i].name, pages[i].html, .html) }
        for i in files.indices where files[i].path != s.path {
            guard let t = files[i].text, let tk = textKind(files[i].path), tk != .html else { continue }
            files[i].text = back(files[i].path, t, tk)
        }
        files.removeAll { $0.path == s.path }
        var sources = Self.sources(in: inFiles).filter { $0.path != s.path }
        // Files only that stylesheet used (its fonts) go with it.
        if s.kind == "style" {
            let everything = pages.map(\.html) + files.compactMap(\.text)
            for other in sources where removed.contains((other.path as NSString).lastPathComponent) {
                let name = (other.path as NSString).lastPathComponent
                let stillUsed = everything.contains { $0.contains(name) }
                if !stillUsed { files.removeAll { $0.path == other.path }; sources.removeAll { $0.path == other.path } }
            }
        }
        set(&files, manifest(sources))
        return Outcome(pages: pages, files: files, sources: sources)
    }

    /// Swaps a downloaded file for one of your own. A different file type gets a matching name and the references follow.
    static func replace(_ s: OfflineSource, with data: Data, fileExtension e: String, pages inPages: [DesignPage], files inFiles: [DesignFile]) -> Outcome {
        var pages = inPages, files = inFiles
        let base = (s.path as NSString).deletingPathExtension
        let newPath = e.isEmpty || e.lowercased() == (s.path as NSString).pathExtension.lowercased() ? s.path : base + "." + e.lowercased()
        if newPath != s.path {
            func follow(_ file: String, _ text: String, _ tk: TextKind) -> String {
                transform(text, as: tk) { ref, _ in resolve(ref, from: file) == s.path ? rel(newPath, from: file) : nil }
            }
            for i in pages.indices { pages[i].html = follow(pages[i].name, pages[i].html, .html) }
            for i in files.indices {
                guard let t = files[i].text, let tk = textKind(files[i].path), tk != .html else { continue }
                files[i].text = follow(files[i].path, t, tk)
            }
            files.removeAll { $0.path == s.path }
        }
        set(&files, file(newPath, data))
        var sources = Self.sources(in: inFiles).filter { $0.path != s.path }
        sources.append(OfflineSource(url: s.url, path: newPath, kind: kindOf(e) ?? s.kind, bytes: data.count))
        set(&files, manifest(sources))
        return Outcome(pages: pages, files: files, sources: sources)
    }

    // MARK: export

    /// Writes an outcome as a folder that opens from disk (or any static server), with a few lines on how to show it on a screen.
    static func write(_ o: Outcome, to dir: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        for pg in o.pages { try pg.html.write(to: dir.appendingPathComponent(pg.name), atomically: true, encoding: .utf8) }
        for f in o.files where f.path != "CLAUDE.md" && !f.path.hasPrefix("/") && !f.path.split(separator: "/").contains("..") {
            let url = dir.appendingPathComponent(f.path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try f.bytes.write(to: url)
        }
        let first = o.pages.first?.name ?? "index.html"
        var readme = """
        Offline copy: everything this page needs is in this folder, no internet required.

        Open \(first) in a browser, or show it full screen (e.g. on a Raspberry Pi):

          chromium-browser --kiosk --allow-file-access-from-files file://$PWD/\(first)

        If a browser blocks local files, serve the folder instead:

          python3 -m http.server 8000   # then open http://localhost:8000/\(first)

        """
        if !o.failed.isEmpty {
            readme += "\nStill loaded from the web (couldn't be downloaded):\n" + o.failed.map { "  \($0.url)  (\($0.reason))" }.joined(separator: "\n") + "\n"
        }
        try readme.write(to: dir.appendingPathComponent("README-offline.txt"), atomically: true, encoding: .utf8)
    }
}

// MARK: - Version

extension AppModel {
    /// Saves the pages and files as a new version (like a code edit) and shows it.
    func commitOffline(pages: [DesignPage], files: [DesignFile], prompt: String) {
        saveDirectEdits()
        guard var p = project, let main = pages.first else { return }
        let base = viewing.flatMap { p.versions.indices.contains($0) ? p.versions[$0] : nil }
        let v = DesignVersion(html: main.html, pages: pages.count > 1 ? pages : nil, files: files.isEmpty ? nil : files,
                              prompt: prompt, model: nil, at: Date().timeIntervalSince1970 * 1000,
                              designSystem: base?.designSystem, designSystemID: base?.designSystemID,
                              session: base?.session, lane: base?.lane)
        let no = p.addVersion(v)
        p.messages.append(ChatMessage(role: "note", text: "\(prompt), saved as version \(no)", version: no, at: Date().timeIntervalSince1970 * 1000))
        Self.pruneVersions(&p)
        persist(p)
        let page = currentPage
        show(version: p.versions.count - 1)
        currentPage = page
    }
}

/// What the offline tools are doing right now (shown on the Files row too, so it's visible when the section is closed).
@Observable @MainActor
final class OfflineActivity {
    static let shared = OfflineActivity()
    var text: String?
}

// MARK: - Actions on a saved file

extension AppModel {
    func offlineSource(_ path: String) -> OfflineSource? {
        currentVersion.flatMap { v in OfflineBundle.sources(in: v.files ?? []).first { $0.path == path } }
    }

    func offlinePutOnline(_ s: OfflineSource) { offlinePutOnline([s], label: (s.path as NSString).lastPathComponent) }

    /// Several files back to their web addresses, as one new version.
    func offlinePutOnline(_ list: [OfflineSource], label: String) {
        guard let v = currentVersion, !list.isEmpty, OfflineActivity.shared.text == nil else { return }
        OfflineActivity.shared.text = "Putting \(label) back online…"
        let pages0 = Workspace.pages(of: v), files0 = v.files ?? []
        Task {
            let (pages, files) = await Task.detached { () -> ([DesignPage], [DesignFile]) in
                var pages = pages0, files = files0
                for s in list {
                    guard let current = OfflineBundle.sources(in: files).first(where: { $0.path == s.path }) else { continue }
                    let out = OfflineBundle.putOnline(current, pages: pages, files: files)
                    pages = out.pages; files = out.files
                }
                return (pages, files)
            }.value
            OfflineActivity.shared.text = nil
            commitOffline(pages: pages, files: files, prompt: "Put \(label) back online")
        }
    }

    func offlineReplace(_ s: OfflineSource) {
        guard let v = currentVersion else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false; panel.allowsMultipleSelection = false
        panel.message = "Choose the file to use instead of \((s.path as NSString).lastPathComponent)"
        guard panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) else { return }
        let out = OfflineBundle.replace(s, with: data, fileExtension: url.pathExtension, pages: Workspace.pages(of: v), files: v.files ?? [])
        commitOffline(pages: out.pages, files: out.files, prompt: "Replaced \((s.path as NSString).lastPathComponent)")
    }

    func offlineCopyAddress(_ s: OfflineSource) {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s.url, forType: .string)
    }
}

// MARK: - Files section

/// The "offline" part of the file list: what the design still loads from the web, with the buttons to save it into the design.
struct OfflineSection: View {
    @Environment(AppModel.self) private var model
    let version: DesignVersion
    @AppStorage(OfflineBundle.latinKey) private var latinOnly = true
    private var busy: String? {
        get { OfflineActivity.shared.text }
        nonmutating set { OfflineActivity.shared.text = newValue }
    }
    @State private var failed: [(url: String, reason: String)] = []
    @State private var opened: Set<String> = []

    private func open(_ key: String) -> Binding<Bool> {
        Binding(get: { opened.contains(key) }, set: { if $0 { opened.insert(key) } else { opened.remove(key) } })
    }

    private static let kindOrder = ["font", "style", "script", "image", "media", "model", "file"]
    static func title(_ k: String) -> String {
        ["font": "Fonts", "style": "Stylesheets", "script": "Scripts", "image": "Images", "media": "Video and audio", "model": "3D", "file": "Other"][k] ?? k.capitalized
    }

    var body: some View {
        let pages = Workspace.pages(of: version)
        let files = version.files ?? []
        let online = OfflineBundle.online(pages: pages, files: files)
        let saved = OfflineBundle.sources(in: files)
        let working = busy != nil || model.isGeneratingHere
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Button { confirmAndFetch(pages: pages, files: files) } label: {
                    Label("Make Offline", systemImage: "arrow.down.circle").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).tint(Color.appAccent)
                .disabled(working || online.isEmpty)
                Button { model.export(.offlineZip) } label: {
                    Label("Export Zip", systemImage: "doc.zipper").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(working)
                if !saved.isEmpty {
                    Menu {
                        Button("Put Everything Back Online") { model.offlinePutOnline(saved, label: "everything") }
                    } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().disabled(working)
                }
            }
            .controlSize(.small)
            HStack {
                Toggle("Latin fonts only", isOn: $latinOnly)
                    .toggleStyle(.switch).controlSize(.mini).font(.system(size: 12))
                    .help("Google Fonts: skip Cyrillic, Greek and other scripts to keep the design small")
                Spacer(minLength: 0)
                if let busy { Text(busy).font(.system(size: 11)).foregroundStyle(.secondary); ProgressView().controlSize(.small) }
            }
            Text(saved.isEmpty ? "Saved files are synced with the design and use storage."
                 : "\(FilesView.size(saved.map(\.bytes).reduce(0, +))) saved, synced with the design.")
                .font(.system(size: 11)).foregroundStyle(.tertiary)
            if !failed.isEmpty {
                Text("\(failed.count) couldn't be downloaded").font(.system(size: 11)).foregroundStyle(.red)
            }
        }
        .padding(.vertical, 4)
        ForEach(OfflineBundle.kindOrder(online.map(\.kind)), id: \.self) { k in
            let group = online.filter { $0.kind == k }
            DisclosureGroup(isExpanded: open(k)) {
                ForEach(group) { o in
                    HStack(spacing: 6) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(Self.short(o.url)).font(.system(size: 12, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                            Text(failed.first { $0.url == o.url }?.reason ?? o.usedIn.joined(separator: ", "))
                                .font(.system(size: 10.5)).foregroundStyle(failed.contains { $0.url == o.url } ? Color.red : Color.secondary.opacity(0.7)).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Button { fetch(only: [o.url], pages: pages, files: files) } label: { Image(systemName: "arrow.down.circle") }
                            .buttonStyle(.borderless).help("Download").accessibilityLabel("Download").disabled(working)
                    }
                    .padding(.horizontal, 4)
                    .contextMenu { Button("Copy Address") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(o.url, forType: .string) } }
                }
            } label: {
                HStack(spacing: 4) {
                    FileRow(name: Self.title(k), icon: OfflineBundle.icon(k), tint: .orange, detail: "\(group.count) online")
                    Button { fetch(only: Set(group.map(\.url)), pages: pages, files: files, label: Self.title(k).lowercased()) } label: { Image(systemName: "arrow.down.circle") }
                        .buttonStyle(.borderless).help("Download all \(Self.title(k).lowercased())").accessibilityLabel("Download all \(Self.title(k).lowercased())").disabled(working)
                }
            }
        }
        ForEach(OfflineBundle.kindOrder(saved.map(\.kind)), id: \.self) { k in
            let group = saved.filter { $0.kind == k }
            DisclosureGroup(isExpanded: open("off-" + k)) {
                ForEach(group) { s in
                    HStack(spacing: 6) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text((s.path as NSString).lastPathComponent).font(.system(size: 12, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                            Text("\(FilesView.size(s.bytes)) · \(URL(string: s.url)?.host ?? "web")")
                                .font(.system(size: 10.5)).foregroundStyle(Color.secondary.opacity(0.7)).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Menu {
                            Button("Open") { openSaved(s) }
                            Button("Replace with File…") { model.offlineReplace(s) }.disabled(working)
                            Button("Put Back Online") { model.offlinePutOnline(s) }.disabled(working)
                            Divider()
                            Button("Copy Address") { model.offlineCopyAddress(s) }
                        } label: { Image(systemName: "ellipsis.circle") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    }
                    .padding(.horizontal, 4)
                    .contextMenu { Button("Open") { openSaved(s) }; Button("Copy Address") { model.offlineCopyAddress(s) } }
                }
            } label: {
                HStack(spacing: 4) {
                    FileRow(name: Self.title(k), icon: OfflineBundle.icon(k), tint: .green,
                            detail: "\(group.count) offline · \(FilesView.size(group.map(\.bytes).reduce(0, +)))")
                    Button { model.offlinePutOnline(group, label: Self.title(k).lowercased()) } label: { Image(systemName: "icloud.and.arrow.up") }
                        .buttonStyle(.borderless).help("Put all \(Self.title(k).lowercased()) back online").accessibilityLabel("Put all \(Self.title(k).lowercased()) back online").disabled(working)
                }
            }
        }
    }

    private func openSaved(_ s: OfflineSource) {
        guard let f = version.files?.first(where: { $0.path == s.path }) else { return }
        if f.text != nil { model.openCode(f.path); return }
        let image = NSImage(data: f.bytes) != nil
        model.openFile = AppModel.OpenFile(name: f.path, text: image ? nil : "Binary file · \(FilesView.size(f.size))",
                                           imageURL: nil, imageData: image ? f.bytes : nil, systemID: nil, tab: nil)
    }

    private func confirmAndFetch(pages: [DesignPage], files: [DesignFile]) {
        let a = NSAlert()
        a.messageText = "Save everything offline?"
        a.informativeText = "Fonts, images and scripts are stored in the design and synced with it. This can use a lot of storage."
        a.addButton(withTitle: "Make Offline")
        a.addButton(withTitle: "Cancel")
        if a.runModal() == .alertFirstButtonReturn { fetch(only: nil, pages: pages, files: files) }
    }

    private func fetch(only: Set<String>?, pages: [DesignPage], files: [DesignFile], label: String? = nil) {
        busy = "Downloading…"; failed = []
        let latin = latinOnly
        Task {
            let out = await OfflineBundle.localize(pages: pages, files: files, only: only, latinOnly: latin) { busy = $0 }
            busy = nil
            failed = out.failed
            guard out.downloaded > 0 else { return }
            model.commitOffline(pages: out.pages, files: out.files,
                                prompt: only == nil ? "Made offline" : "Saved \(label ?? Self.short(only?.first ?? "")) offline")
        }
    }

    static func short(_ url: String) -> String {
        guard let u = URL(string: url), let h = u.host else { return url }
        let comps = u.path.split(separator: "/").map(String.init)
        if let last = comps.last, last.contains(".") { return last }
        let rest = comps.suffix(3).joined(separator: "/")
        return rest.isEmpty ? h : "\(h.replacingOccurrences(of: "www.", with: ""))/\(rest)"
    }
}
