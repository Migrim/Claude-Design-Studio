import SwiftUI
import AppKit
import CoreText
import UniformTypeIdentifiers

// MARK: - The asset library
//
// Things you keep for every design: your ASCII-art font, placeholder images, buttons that aren't part of a design
// system, snippets. They live on this Mac (Application Support/Design Studio/Assets) and sync through One-Auth like
// designs do (see `SyncEngine.syncAssets`). A design can use the whole library, some folders or single assets;
// before each request those are written into a read-only folder Claude gets, like referenced designs.

enum AssetKind: String, Codable, CaseIterable, Identifiable {
    case image, font, snippet, component, file
    var id: String { rawValue }
    var title: String {
        switch self {
        case .image: "Image"; case .font: "Font"; case .snippet: "Snippet"; case .component: "Component"; case .file: "File"
        }
    }
    var symbol: String {
        switch self {
        case .image: "photo"; case .font: "textformat"; case .snippet: "text.alignleft"; case .component: "rectangle.on.rectangle.angled"; case .file: "doc"
        }
    }
    static func guess(ext: String) -> AssetKind {
        switch ext.lowercased() {
        case "png", "jpg", "jpeg", "gif", "webp", "svg", "heic", "avif", "ico": .image
        case "ttf", "otf", "woff", "woff2": .font
        case "txt", "md", "flf", "tlf": .snippet
        case "html", "htm", "css", "js", "jsx", "tsx", "vue": .component
        default: .file
        }
    }
}

struct LibraryAsset: Identifiable, Codable, Equatable, Hashable {
    var id: String
    var name: String
    var kind: AssetKind
    var folder: String = ""        // "" = not in a folder
    var note: String = ""          // what it is / when to use it: Claude reads this
    var filename: String           // the stored file's name, with extension
    var createdAt: Double
    var updatedAt: Double          // ms since 1970
    var size: Int = 0
    /// When the file itself last changed (renaming or moving doesn't count): placed copies older than this are out of date.
    var contentAt: Double? = nil
    var revision: Double { contentAt ?? createdAt }
    /// Bigger than `syncLimit`: nil = stays on this Mac, true = the user chose to sync it, false = not synced.
    var syncs: Bool? = nil

    static let syncLimit = 6_000_000
    /// Small assets sync on their own; large ones only when asked to.
    var willSync: Bool { syncs ?? (size <= Self.syncLimit) }
    var isLarge: Bool { size > Self.syncLimit }
    var ext: String { (filename as NSString).pathExtension.lowercased() }
    var isGlyphFont: Bool { filename.hasSuffix(".glyphs.json") }
    var isText: Bool { ["txt", "md", "flf", "tlf", "html", "htm", "css", "js", "jsx", "tsx", "vue", "svg", "json", "xml", "csv"].contains(ext) }
    var remoteID: String { "asset-" + id }
}

/// Which assets a design uses. Several can be combined.
struct AssetUse: Codable, Equatable, Hashable {
    var all = false
    var folders: [String] = []
    var ids: [String] = []
    var isEmpty: Bool { !all && folders.isEmpty && ids.isEmpty }
}

/// An asset as it is sent to the cloud: its details and its file in one piece.
struct AssetWire: Codable {
    var id: String, name: String, kind: AssetKind, folder: String, note: String, filename: String
    var createdAt: Double, updatedAt: Double
    var contentAt: Double? = nil
    var data: Data
}

@MainActor
@Observable
final class AssetStore {
    nonisolated static let root: URL = Store.folder.appendingPathComponent("Assets", isDirectory: true)

    struct Failure: LocalizedError { var errorDescription: String? }

    private(set) var items: [LibraryAsset] = []
    /// The asset whose name is being edited in place.
    var renamingID: String?
    /// Why an asset couldn't be synced (this session only).
    var syncIssues: [String: String] = [:]
    /// What went wrong adding files (shown in the Assets tab).
    var problem: String?

    init() { reload() }

    func dir(_ id: String) -> URL { Self.root.appendingPathComponent(id, isDirectory: true) }
    func fileURL(_ a: LibraryAsset) -> URL { dir(a.id).appendingPathComponent(a.filename) }
    func asset(_ id: String) -> LibraryAsset? { items.first { $0.id == id } }
    func asset(remoteID rid: String) -> LibraryAsset? { items.first { $0.remoteID == rid } }
    var folders: [String] { Array(Set(items.map(\.folder).filter { !$0.isEmpty })).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending } }

    func reload() {
        let fm = FileManager.default
        let dirs = (try? fm.contentsOfDirectory(at: Self.root, includingPropertiesForKeys: nil)) ?? []
        items = dirs.compactMap { d in
            (try? Data(contentsOf: d.appendingPathComponent("meta.json"))).flatMap { try? JSONDecoder().decode(LibraryAsset.self, from: $0) }
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        // Components restored to their first version were left with the placeholder instead of their id.
        for a in items where a.kind == .component {
            if let d = try? Data(contentsOf: fileURL(a)), case let fixed = linked(d, a), fixed != d { try? fixed.write(to: fileURL(a), options: .atomic) }
        }
    }

    private func linked(_ data: Data, _ a: LibraryAsset) -> Data {
        guard a.kind == .component, let t = String(data: data, encoding: .utf8), t.contains(#"data-component="__ID__""#) else { return data }
        return Data(t.replacingOccurrences(of: #"data-component="__ID__""#, with: "data-component=\"\(a.id)\"").utf8)
    }

    private func writeMeta(_ a: LibraryAsset) {
        try? FileManager.default.createDirectory(at: dir(a.id), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(a) { try? d.write(to: dir(a.id).appendingPathComponent("meta.json"), options: .atomic) }
    }

    private func put(_ a: LibraryAsset) {
        if let i = items.firstIndex(where: { $0.id == a.id }) { items[i] = a } else { items.append(a) }
        items.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func safeFilename(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:\0").union(.controlCharacters)
        let clean = s.components(separatedBy: bad).joined(separator: "-").trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return String(clean.prefix(100))
    }

    // MARK: Adding and changing

    @discardableResult
    func add(data: Data, filename: String, name: String? = nil, kind: AssetKind? = nil, folder: String = "", note: String = "") throws -> LibraryAsset {
        var file = Self.safeFilename(filename)
        if file.isEmpty { file = "asset" }
        let now = Date().timeIntervalSince1970 * 1000
        let ext = (file as NSString).pathExtension
        let a = LibraryAsset(id: UUID().uuidString.lowercased(), name: name ?? (file as NSString).deletingPathExtension,
                             kind: kind ?? .guess(ext: ext), folder: folder, note: note, filename: file,
                             createdAt: now, updatedAt: now, size: data.count)
        try FileManager.default.createDirectory(at: dir(a.id), withIntermediateDirectories: true)
        try linked(data, a).write(to: fileURL(a), options: .atomic)   // a saved component gets its own id at once
        writeMeta(a); put(a)
        SyncEngine.shared.noteChanged()
        return a
    }

    @discardableResult
    func add(file url: URL, folder: String = "") throws -> LibraryAsset {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try add(data: try Data(contentsOf: url), filename: url.lastPathComponent, folder: folder)
    }

    func importFiles(_ urls: [URL], folder: String) {
        problem = nil
        for u in urls { do { try add(file: u, folder: folder) } catch { problem = error.localizedDescription } }
    }

    func pickFiles(folder: String) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true; panel.canChooseDirectories = false
        panel.message = "Choose images, fonts, text files or components"
        if panel.runModal() == .OK { importFiles(panel.urls, folder: folder) }
    }

    func update(_ id: String, content: Data? = nil, _ change: (inout LibraryAsset) -> Void) {
        guard var a = asset(id) else { return }
        change(&a)
        if var content {
            content = linked(content, a)
            if content != (try? Data(contentsOf: fileURL(a))) {
                snapshot(a)
                try? content.write(to: fileURL(a), options: .atomic); a.size = content.count
                a.contentAt = Date().timeIntervalSince1970 * 1000
            }
        }
        a.updatedAt = Date().timeIntervalSince1970 * 1000
        writeMeta(a); put(a)
        SyncEngine.shared.noteChanged()
    }

    // MARK: Versions of a text asset
    private func historyDir(_ a: LibraryAsset) -> URL { dir(a.id).appendingPathComponent("history", isDirectory: true) }

    /// Keeps the file as it is before it is replaced (the last 20).
    private func snapshot(_ a: LibraryAsset) {
        guard a.isText, a.size < 2_000_000, let old = try? Data(contentsOf: fileURL(a)) else { return }
        let h = historyDir(a)
        try? FileManager.default.createDirectory(at: h, withIntermediateDirectories: true)
        try? old.write(to: h.appendingPathComponent("\(Int(Date().timeIntervalSince1970 * 1000)).\(a.ext)"))
        let all = versions(of: a)
        for v in all.dropFirst(20) { try? FileManager.default.removeItem(at: v.url) }
    }

    struct Version: Identifiable { var url: URL; var date: Date; var id: String { url.lastPathComponent } }
    /// Earlier versions of the asset's file, newest first.
    func versions(of a: LibraryAsset) -> [Version] {
        let files = (try? FileManager.default.contentsOfDirectory(at: historyDir(a), includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { u in Double(u.deletingPathExtension().lastPathComponent).map { Version(url: u, date: Date(timeIntervalSince1970: $0 / 1000)) } }
            .sorted { $0.date > $1.date }
    }
    func restore(_ v: Version, of id: String) {
        guard let data = try? Data(contentsOf: v.url) else { return }
        update(id, content: data) { _ in }
    }

    /// Turns cloud sync on or off for one (large) asset.
    func setSync(_ id: String, _ on: Bool) {
        syncIssues[id] = nil
        update(id) { $0.syncs = on }
    }

    func delete(_ id: String) {
        try? FileManager.default.trashItem(at: dir(id), resultingItemURL: nil)
        items.removeAll { $0.id == id }
        SyncEngine.shared.noteChanged()
    }

    // MARK: Sync

    func wire(_ a: LibraryAsset) -> Data? {
        guard let data = try? Data(contentsOf: fileURL(a)) else { return nil }
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
        return try? e.encode(AssetWire(id: a.id, name: a.name, kind: a.kind, folder: a.folder, note: a.note, filename: a.filename,
                                       createdAt: a.createdAt, updatedAt: a.updatedAt, contentAt: a.contentAt, data: data))
    }

    /// Writes an asset received from the cloud.
    func apply(_ w: AssetWire) throws {
        guard UUID(uuidString: w.id) != nil else { throw Failure(errorDescription: "An asset in the cloud isn't valid.") }
        let id = w.id.lowercased()
        let file = Self.safeFilename(w.filename).isEmpty ? "asset" : Self.safeFilename(w.filename)
        var a = LibraryAsset(id: id, name: w.name, kind: w.kind, folder: w.folder, note: w.note, filename: file,
                             createdAt: w.createdAt, updatedAt: w.updatedAt, size: w.data.count, contentAt: w.contentAt)
        a.syncs = asset(id)?.syncs ?? (a.isLarge ? true : nil)   // it came from the cloud, so it is synced
        if let old = asset(id), old.filename != file { try? FileManager.default.removeItem(at: fileURL(old)) }
        try FileManager.default.createDirectory(at: dir(id), withIntermediateDirectories: true)
        try w.data.write(to: fileURL(a), options: .atomic)
        writeMeta(a); put(a)
    }

    /// Removes an asset the cloud no longer has (no sync is triggered).
    func drop(_ id: String) {
        try? FileManager.default.trashItem(at: dir(id), resultingItemURL: nil)
        items.removeAll { $0.id == id }
    }

    // MARK: Using assets in a design

    func resolve(_ use: AssetUse?) -> [LibraryAsset] {
        guard let use, !use.isEmpty else { return [] }
        if use.all { return items }
        return items.filter { use.ids.contains($0.id) || (!$0.folder.isEmpty && use.folders.contains($0.folder)) }
    }

    struct Staged { var dir: URL; var entries: [(asset: LibraryAsset, path: String)] }

    /// Copies the assets into a folder of their own for this design, with an INDEX.md that says what each one is.
    func stage(_ list: [LibraryAsset], for pid: String) -> Staged {
        let fm = FileManager.default
        let root = Workspace.root.appendingPathComponent(pid, isDirectory: true).appendingPathComponent("asset-library", isDirectory: true)
        try? fm.removeItem(at: root)
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        var used: Set<String> = []
        var entries: [(LibraryAsset, String)] = []
        for a in list {
            var name = a.filename
            var n = 2
            while used.contains(name.lowercased()) {
                name = ((a.filename as NSString).deletingPathExtension) + "-\(n)." + a.ext; n += 1
            }
            used.insert(name.lowercased())
            if a.kind == .component, let text = try? String(contentsOf: fileURL(a), encoding: .utf8), text.contains(";base64,") {
                // Embedded images go beside the component as files: Claude can copy a file, but can't retype one.
                Self.unpack(text, named: (name as NSString).deletingPathExtension, to: root, as: name)
            } else if a.size > 5_000_000 { try? fm.createSymbolicLink(at: root.appendingPathComponent(name), withDestinationURL: fileURL(a)) }
            else { try? fm.copyItem(at: fileURL(a), to: root.appendingPathComponent(name)) }
            entries.append((a, name))
        }
        var index = "# Asset library\n\n"
        for (a, path) in entries {
            index += "- `\(path)` — \(a.name) (\(a.kind.title.lowercased())\(a.folder.isEmpty ? "" : ", folder “\(a.folder)”"))"
            if !a.note.isEmpty { index += ": \(a.note.replacingOccurrences(of: "\n", with: " "))" }
            index += "\n"
        }
        try? index.write(to: root.appendingPathComponent("INDEX.md"), atomically: true, encoding: .utf8)
        return Staged(dir: root, entries: entries)
    }

    private static func unpack(_ source: String, named base: String, to root: URL, as name: String) {
        var text = source, n = 0
        while let r = text.range(of: #"data:image/[\w+.-]+;base64,[A-Za-z0-9+/=]{2000,}"#, options: .regularExpression) {
            let uri = text[r]
            guard let comma = uri.firstIndex(of: ","), let data = Data(base64Encoded: String(uri[uri.index(after: comma)...])) else { break }
            n += 1
            let kind = String(uri.dropFirst("data:image/".count).prefix { $0 != ";" && $0 != "+" })
            let file = "\(base.replacingOccurrences(of: " ", with: "-"))-image\(n).\(kind == "jpeg" ? "jpg" : kind)"
            try? data.write(to: root.appendingPathComponent(file))
            text.replaceSubrange(r, with: file)
        }
        try? text.write(to: root.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }
}

extension Prompting {
    static func assetsPrompt(_ s: AssetStore.Staged) -> String {
        var out = """
        ## Asset library
        The user keeps assets they want in their designs: their own fonts, images, placeholder pictures, snippets and components that are not part of the design system. The ones chosen for this design are in \(s.dir.path) (read-only). INDEX.md there lists them with notes on what each is for.
        """
        for (a, path) in s.entries {
            out += "\n- \(path): \(a.name) (\(a.kind.title.lowercased()))" + (a.note.isEmpty ? "" : ", \(a.note.replacingOccurrences(of: "\n", with: " "))")
        }
        out += """


        How to use them:
        - Use these assets wherever they fit instead of inventing your own: their fonts for the text they are meant for, their images where the design needs pictures or placeholders, their snippets and components as written.
        - Copy what you use into your working folder (Read + Write, or cp in the shell) and reference it with a relative path, for example assets/\(s.entries.first?.path ?? "file"). Never link to the asset folder and never change it. Files over 2 MB are not saved with the design, so don't copy larger ones unless needed.
        - Large images (several MB, or far bigger than the design shows them): never put the original into the design. Make a smaller copy for it, e.g. with `sips -Z 1600 in.png --out assets/name.png` in the shell.
        - Fonts: copy the file and load it with @font-face and a relative url().
        - Components saved from designs carry data-component="<asset id>" on their root. When you place one, keep that attribute exactly as it is and merge its <style> rules into the page's stylesheet. Image files a component names sit beside it: copy them too and point to the copies.
        - Text assets (ASCII art, snippets, components): read the file and put its content in the page; keep it exactly as it is, spacing included.
        - Letter fonts (files ending in .glyphs.json) are ASCII-art fonts: "glyphs" maps each character to its lines, all as tall as "height". To set a word, put the letters side by side, row by row, with "spacing" spaces between them, in a <pre> with a monospace font and no extra line spacing. Keep their characters exactly. Use only characters the font has.
        - Don't use assets that aren't listed here.
        """
        return out
    }
}

// MARK: - ASCII-art fonts
//
// A pasted sheet of letters is cut into single letters and stored as one asset ("<name>.glyphs.json"): every
// character with its lines, so letters can be looked at and changed one by one, and Claude can set any text with it.

struct GlyphFont: Codable {
    var height: Int
    var spacing: Int = 1
    var glyphs: [String: [String]]

    func compose(_ text: String) -> String {
        var rows = Array(repeating: "", count: max(height, 1))
        for (n, ch) in text.enumerated() {
            let key = String(ch)
            let g = glyphs[key] ?? glyphs[key.uppercased()]
            let w = g?.map(\.count).max() ?? 3
            for r in rows.indices {
                var line = g.flatMap { r < $0.count ? $0[r] : nil } ?? ""
                line += String(repeating: " ", count: max(0, w - line.count))
                rows[r] += (n > 0 ? String(repeating: " ", count: spacing) : "") + line
            }
        }
        return rows.joined(separator: "\n")
    }

    /// The letters of a pasted sheet, in reading order. `rows` = lines per row of letters (0: rows are split by empty
    /// lines); `gap` = how many empty columns separate two letters.
    static func detect(_ text: String, rows h: Int, gap: Int) -> [[String]] { bands(text, rows: h, gap: gap).flatMap { $0 } }

    /// The same, grouped by row of letters.
    static func bands(_ text: String, rows h: Int, gap: Int) -> [[[String]]] {
        var lines = text.replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\t", with: "    ")
            .components(separatedBy: "\n").map { Array($0) }
        let width = lines.map(\.count).max() ?? 0
        guard width > 0 else { return [] }
        lines = lines.map { $0 + Array(repeating: " ", count: width - $0.count) }
        func inked(_ l: [Character]) -> Bool { l.contains { !$0.isWhitespace } }
        var bands: [[[Character]]] = []
        if h > 0 {
            for start in stride(from: 0, to: lines.count, by: h) { bands.append(Array(lines[start..<min(start + h, lines.count)])) }
        } else {
            var cur: [[Character]] = []
            for l in lines { if inked(l) { cur.append(l) } else if !cur.isEmpty { bands.append(cur); cur = [] } }
            if !cur.isEmpty { bands.append(cur) }
        }
        var out: [[[String]]] = []
        for band in bands where band.contains(where: inked) {
            var row: [[String]] = []
            let ink = (0..<width).map { c in band.contains { !$0[c].isWhitespace } }
            var c = 0
            while c < width {
                if !ink[c] { c += 1; continue }
                var end = c, blank = 0, j = c
                while j < width {
                    if ink[j] { end = j; blank = 0 } else { blank += 1; if blank >= gap { break } }
                    j += 1
                }
                row.append(band.map { String($0[c...end]) })
                c = end + 1
            }
            out.append(row)
        }
        return out
    }

    /// The row height and gap that give the number of letters expected.
    static func guess(_ text: String, expecting target: Int) -> (rows: Int, gap: Int) {
        var best = (rows: 0, gap: 2), score = Int.max
        for r in [0] + Array(3...14) {
            for g in 1...6 {
                let rows = bands(text, rows: r, gap: g)
                let counts = rows.map(\.count), n = counts.reduce(0, +)
                guard n > 0 else { continue }
                // Rows of letters hold the same number of letters (the last may be short), and no letter is far wider than the rest.
                let mode = Dictionary(grouping: counts.dropLast(), by: { $0 }).max { $0.value.count < $1.value.count }?.key ?? counts[0]
                let uneven = counts.dropLast().filter { $0 != mode }.count
                let widths = rows.flatMap { $0 }.map { $0.map(\.count).max() ?? 0 }.sorted()
                let spread = Double(widths.last ?? 1) / Double(max(widths[widths.count / 2], 1))
                let s = abs(n - target) * 100 + uneven * 40 + Int(max(0, spread - 2.5) * 60) - g + (r == 0 ? 0 : 5)
                if s < score { score = s; best = (r, g) }
            }
        }
        return best
    }

    static let defaultCharacters = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"

    /// Has the fast model cut the sheet into single letters. Nil = no usable answer (then the cutting done here stays).
    static func splitWithClaude(_ text: String, characters: String) async -> [(char: String, lines: [String])]? {
        let chars = characters.filter { !$0.isWhitespace }.map(String.init)
        guard !chars.isEmpty else { return nil }
        let numbered = text.components(separatedBy: "\n").enumerated()
            .map { String(format: "%02d|", $0.offset + 1) + $0.element }.joined(separator: "\n")
        let ask = """
        Below is a pasted ASCII-art alphabet: the letters and digits \(chars.joined()) drawn side by side with block characters, in that reading order, in one or more rows. Each line starts with its line number and "|", which is not part of the art.
        Cut it into single letters. For each one give its lines:
        - Copy the art exactly: every block character and every space inside the letter, nothing added, nothing changed.
        - All lines of one letter are equally long (pad with spaces on the right), and all letters of one row are equally tall.
        - Leave out the empty columns between letters, and never cut a letter in two (e.g. between the legs of an "H").
        Reply with ONLY JSON like {"A": ["line 1", "line 2"], "B": ["line 1", "line 2"]} with one key per character: \(chars.joined(separator: " ")).

        \(numbered.prefix(16000))
        """
        let stream = ClaudeRunner().runBackground(system: "You cut ASCII-art sheets into letters. Reply with JSON only.", model: BackgroundModel.fast,
                                                  effort: "low", content: [["type": "text", "text": ask]])
        var raw = ""
        do { for try await ev in stream { if case .text(let t) = ev { raw += t } } } catch { return nil }
        guard let a = raw.firstIndex(of: "{"), let b = raw.lastIndex(of: "}"), a < b,
              let obj = try? JSONSerialization.jsonObject(with: Data(raw[a...b].utf8)) as? [String: Any] else { return nil }
        let map = (obj["glyphs"] as? [String: Any]) ?? obj
        var out: [(String, [String])] = []
        for c in chars {
            guard let lines = map[c] as? [String], !lines.isEmpty, lines.contains(where: { $0.contains { !$0.isWhitespace } }) else { return nil }
            let w = lines.map(\.count).max() ?? 0
            out.append((c, lines.map { $0 + String(repeating: " ", count: w - $0.count) }))
        }
        return out
    }
}

/// A letter drawn as the shapes its characters stand for (blocks as blocks), so it can be read at any size.
struct GlyphArt: View {
    var lines: [String]
    var color: Color = .primary

    var body: some View {
        let rows = max(lines.count, 1), cols = max(lines.map(\.count).max() ?? 1, 1)
        Canvas { ctx, size in
            let cw = min(size.width / CGFloat(cols), size.height / CGFloat(rows) / 2)
            let ch = cw * 2
            let ox = (size.width - cw * CGFloat(cols)) / 2, oy = (size.height - ch * CGFloat(rows)) / 2
            for (r, line) in lines.enumerated() {
                for (c, g) in line.enumerated() where g != " " {
                    let x = ox + CGFloat(c) * cw, y = oy + CGFloat(r) * ch
                    func fill(_ rect: CGRect, _ a: Double) { ctx.fill(Path(rect.insetBy(dx: -0.3, dy: -0.3)), with: .color(color.opacity(a))) }
                    switch g {
                    case "█": fill(CGRect(x: x, y: y, width: cw, height: ch), 1)
                    case "▓": fill(CGRect(x: x, y: y, width: cw, height: ch), 0.75)
                    case "▒": fill(CGRect(x: x, y: y, width: cw, height: ch), 0.5)
                    case "░": fill(CGRect(x: x, y: y, width: cw, height: ch), 0.25)
                    case "▀": fill(CGRect(x: x, y: y, width: cw, height: ch / 2), 1)
                    case "▄": fill(CGRect(x: x, y: y + ch / 2, width: cw, height: ch / 2), 1)
                    case "▌": fill(CGRect(x: x, y: y, width: cw / 2, height: ch), 1)
                    case "▐": fill(CGRect(x: x + cw / 2, y: y, width: cw / 2, height: ch), 1)
                    default:
                        ctx.draw(Text(String(g)).font(.system(size: ch * 0.8, design: .monospaced)).foregroundColor(color),
                                 at: CGPoint(x: x + cw / 2, y: y + ch / 2))
                    }
                }
            }
        }
        .aspectRatio(CGFloat(cols) / (CGFloat(rows) * 2), contentMode: .fit)
    }
}

struct GlyphPrefill: Equatable {
    var name = "", folder = "", note = "", text = ""
}

// MARK: - Choosing assets for a design

extension AppModel {
    /// The assets the composer's next request uses: the open design's, or the ones picked on Home.
    var composerAssetUse: AssetUse {
        get { (project?.assetUse ?? (project == nil ? pendingAssetUse : nil)) ?? AssetUse() }
        set {
            let v = newValue.isEmpty ? nil : newValue
            guard var p = project else { pendingAssetUse = v; return }
            p.assetUse = v
            project = p
            if let i = projects.firstIndex(where: { $0.id == p.id }) { projects[i] = p; Store.save(p) }
        }
    }

    func openAssets() { select(nil); openComponentID = nil; page = .assets }
    func openComponent(_ id: String) { select(nil); openComponentID = id; page = .component(id) }
}

/// Composer button: the assets the next requests use, picked by looking at them.
struct AssetsPill: View {
    @Environment(AppModel.self) private var model
    var compact = false
    @State private var open = false

    var body: some View {
        let count = model.assets.resolve(model.composerAssetUse).count
        let on = count > 0
        Button { open.toggle() } label: {
            HStack(spacing: 5) {
                Image(systemName: on ? "photo.stack.fill" : "photo.stack").font(.system(size: 11))
                if !compact {
                    Text(on ? "\(count) asset\(count == 1 ? "" : "s")" : "Assets").font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                }
            }
            .foregroundStyle(on ? Color.appAccent : Color.secondary)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .padding(.horizontal, 8).frame(height: 22)
        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(on ? Color.appAccent.opacity(0.13) : Color.primary.opacity(0.05)))
        // Hung on the icon, which stays put while the label next to it changes with each pick.
        .popover(isPresented: $open, attachmentAnchor: .rect(.rect(CGRect(x: 0, y: 0, width: 30, height: 22))), arrowEdge: .top) { AssetPicker(open: $open) }
        .help(on ? "Claude uses \(count) asset\(count == 1 ? "" : "s") from your library" : "Fonts, images and snippets from your library")
    }
}

// MARK: - The library tab

/// The folder filter and Add button of the Assets tab, shown in the Library's toolbar.
struct AssetHeaderControls: View {
    @Environment(AppModel.self) private var model
    @Binding var folder: String?
    @Binding var editing: AssetLibraryView.EditTarget?

    var body: some View {
        let store = model.assets
        Menu {
            Picker("Folder", selection: $folder) {
                Text("All folders").tag(String?.none)
                if !store.folders.isEmpty { Divider() }
                ForEach(store.folders, id: \.self) { Text($0).tag(String?.some($0)) }
            }.pickerStyle(.inline)
        } label: {
            Label(folder ?? "All folders", systemImage: "folder").labelStyle(.titleAndIcon)
        }
        .help(SyncEngine.shared.enabled ? "Synced to your One-Auth account" : "On this Mac only. Turn on Sync in Settings to use assets everywhere.")
        Menu {
            Button("Files…") { store.pickFiles(folder: folder ?? "") }
            Button("Text, ASCII art or code…") { editing = .newText }
            Button("ASCII-art font from a pasted sheet…") { editing = .glyphs(GlyphPrefill(folder: folder ?? ""), nil) }
        } label: {
            Label("Add", systemImage: "plus").labelStyle(.titleAndIcon)
        }
    }
}

struct AssetLibraryView: View {
    @AppStorage("libraryThumb") private var thumb = 250.0
    @Environment(AppModel.self) private var model
    var query: String
    @Binding var folder: String?
    @Binding var editing: EditTarget?
    @State private var dropping = false
    @Binding var selecting: Bool
    @Binding var selection: Set<String>
    @State private var newFolderName = ""
    @State private var askingNewFolder = false

    enum EditTarget: Identifiable {
        case existing(String), newText, glyphs(GlyphPrefill, String?), detail(String)
        var id: String {
            switch self { case .existing(let i): i; case .newText: "new"; case .glyphs(_, let i): "glyphs-" + (i ?? "new"); case .detail(let i): "detail-" + i }
        }
    }

    private var shown: [LibraryAsset] {
        model.assets.items.filter { a in
            (folder == nil || a.folder == folder) && (query.isEmpty || a.name.localizedCaseInsensitiveContains(query)
                || a.note.localizedCaseInsensitiveContains(query) || a.folder.localizedCaseInsensitiveContains(query))
        }
    }

    @State private var collapsed: Set<String> = []

    private func toggle(_ key: String) {
        withMotion(.snappy(duration: 0.22)) { if collapsed.contains(key) { collapsed.remove(key) } else { collapsed.insert(key) } }
    }

    private func plural(_ k: AssetKind) -> String {
        switch k { case .image: "Images"; case .font: "Fonts"; case .snippet: "Snippets"; case .component: "Components"; case .file: "Files" }
    }

    private func header(_ title: String, symbol: String, count: Int, key: String, big: Bool) -> some View {
        Button { toggle(key) } label: {
            HStack(spacing: 8) {
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(collapsed.contains(key) ? 0 : 90)).frame(width: 12)
                Image(systemName: symbol).font(.system(size: big ? 14 : 13)).foregroundStyle(big ? Color.appAccent : Color.secondary)
                Text(title).font(.system(size: big ? 16 : 13.5, weight: big ? .semibold : .medium))
                Text("\(count)").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    .padding(.horizontal, 7).padding(.vertical, 2).background(Color.primary.opacity(0.07), in: Capsule())
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// One type of asset (Images, Fonts…): the loose ones first, then a branch for each folder.
    @ViewBuilder private func group(_ kind: AssetKind, _ list: [LibraryAsset]) -> some View {
        let key = kind.rawValue
        VStack(alignment: .leading, spacing: 14) {
            header(plural(kind), symbol: kind.symbol, count: list.count, key: key, big: true)
            if !collapsed.contains(key) {
                let loose = list.filter { $0.folder.isEmpty }
                if !loose.isEmpty { cards(loose) }
                let folders = Array(Set(list.map(\.folder).filter { !$0.isEmpty })).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
                ForEach(folders, id: \.self) { f in
                    let fkey = key + "/" + f
                    let inFolder = list.filter { $0.folder == f }
                    HStack(alignment: .top, spacing: 0) {
                        Rectangle().fill(Color.primary.opacity(0.1)).frame(width: 1).padding(.leading, 5).padding(.trailing, 14)
                        VStack(alignment: .leading, spacing: 12) {
                            header(f, symbol: "folder", count: inFolder.count, key: fkey, big: false)
                            if !collapsed.contains(fkey) { cards(inFolder) }
                        }
                    }
                }
            }
        }
    }

    private func openAsset(_ a: LibraryAsset) {
        if a.kind == .component && a.ext == "html" { model.openComponent(a.id) } else { editing = .detail(a.id) }
    }

    private func cards(_ list: [LibraryAsset]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: thumb * 0.8, maximum: thumb * 1.12), spacing: 22, alignment: .top)], alignment: .leading, spacing: 28) {
            ForEach(list) { a in
                AssetLibraryCard(asset: a, selected: selection.contains(a.id), selecting: selecting,
                                 open: { if selecting { toggleSelect(a.id) } else { openAsset(a) } })
                    .marqueeItem(a.id)
                    .contextMenu {
                        Button("Open") { openAsset(a) }
                        moveMenu(selecting && selection.contains(a.id) ? selection : [a.id])
                        Button("Rename") { model.assets.renamingID = a.id }
                        Button("Edit…") { edit(a) }
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([model.assets.fileURL(a)]) }
                        if a.isLarge {
                            Button(a.willSync ? "Keep on This Mac Only" : "Sync to Cloud") { model.assets.setSync(a.id, !a.willSync) }
                        }
                        Divider()
                        Button("Delete", role: .destructive) { model.assets.delete(a.id) }
                    }
            }
        }
    }

    private func toggleSelect(_ id: String) {
        withMotion(.snappy(duration: 0.18)) { if selection.contains(id) { selection.remove(id) } else { selection.insert(id) } }
    }

    private func move(_ ids: Set<String>, to folder: String) {
        for id in ids { model.assets.update(id) { $0.folder = folder } }
        selection = []; selecting = false
    }

    @ViewBuilder private func moveMenu(_ ids: Set<String>) -> some View {
        Menu {
            ForEach(model.assets.folders, id: \.self) { f in Button(f) { move(ids, to: f) } }
            if !model.assets.folders.isEmpty { Divider() }
            Button("New Folder…") { selection = ids; newFolderName = ""; askingNewFolder = true }
            Button("No Folder") { move(ids, to: "") }
        } label: { Label("Move to Folder", systemImage: "folder").labelStyle(.titleAndIcon) }
    }

    /// Same floating glass buttons as the other Library tabs.
    private var selectionBar: some View {
        HStack(spacing: 8) {
            Text(selection.isEmpty ? "Select items" : "\(selection.count) selected")
                .font(.system(size: 13, weight: .medium)).padding(.horizontal, 16).frame(height: 36).glassPill()
            GlassPillButton(title: "Select All", symbol: "checkmark.circle") { selection = Set(shown.map(\.id)) }
            moveMenu(selection)
                .menuStyle(.borderlessButton).menuIndicator(.hidden)
                .font(.system(size: 13, weight: .medium)).foregroundStyle(Color.primary).tint(.primary)
                .padding(.horizontal, 16).frame(height: 36).fixedSize().glassPill()
                .disabled(selection.isEmpty).opacity(selection.isEmpty ? 0.45 : 1)
            GlassPillButton(title: "Delete", symbol: "trash", destructive: true) {
                for id in selection { model.assets.delete(id) }; selection = []; selecting = false
            }.disabled(selection.isEmpty)
            GlassPillButton(title: "Cancel", symbol: "xmark") { selecting = false; selection = [] }
        }
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity)
    }

    private func edit(_ a: LibraryAsset) {
        editing = a.isGlyphFont ? .glyphs(GlyphPrefill(name: a.name, folder: a.folder, note: a.note), a.id) : .existing(a.id)
    }

    var body: some View {
        let store = model.assets
        VStack(spacing: 0) {
            Color.clear.frame(height: 22)
            if let problem = store.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill").font(.system(size: 12)).foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 28).padding(.bottom, 8)
            }
            if shown.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: store.items.isEmpty ? "arrow.down.doc" : "magnifyingglass").font(.system(size: 28, weight: .light)).foregroundStyle(.tertiary)
                    Text(store.items.isEmpty ? "Drop fonts, images or text here" : "Nothing matches")
                        .font(.system(size: 14)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.primary.opacity(0.1), style: StrokeStyle(lineWidth: 1.5, dash: [7, 6])))
                .padding(.horizontal, 28).padding(.bottom, 28)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 26) {
                        ForEach(AssetKind.allCases) { kind in
                            let inKind = shown.filter { $0.kind == kind }
                            if !inKind.isEmpty { group(kind, inKind) }
                        }
                    }
                    .padding(.horizontal, 28).padding(.bottom, selecting ? 96 : 28)
                    .marqueeSelect(selecting: $selecting, selection: $selection)
                }
            }
        }
        .overlay(alignment: .bottom) { if selecting { selectionBar.transition(.move(edge: .bottom).combined(with: .opacity)) } }
        .motion(.snappy(duration: 0.25), value: selecting)
        .alert("New Folder", isPresented: $askingNewFolder) {
            TextField("Folder name", text: $newFolderName)
            Button("Move") {
                let n = newFolderName.trimmingCharacters(in: .whitespaces)
                if !n.isEmpty { move(selection, to: n) }
            }
            Button("Cancel", role: .cancel) {}
        }
        .overlay { if dropping { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.appAccent, style: StrokeStyle(lineWidth: 2, dash: [6])).padding(10).allowsHitTesting(false) } }
        .onDrop(of: [.fileURL], isTargeted: $dropping) { providers in
            for p in providers {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in model.assets.importFiles([url], folder: folder ?? "") }
                }
            }
            return true
        }
        .sheet(item: $editing) { target in
            switch target {
            case .glyphs(let pre, let id): GlyphFontEditor(prefill: pre, existing: id)
            case .detail(let id): AssetDetail(id: id, edit: { edit($0) })
            default: AssetEditor(target: target, folder: folder ?? "", split: { editing = .glyphs($0, nil) })
            }
        }
    }
}

private struct AssetLibraryCard: View {
    @Environment(AppModel.self) private var model
    let asset: LibraryAsset
    var selected = false
    var selecting = false
    var open: () -> Void
    @State private var hover = false
    @State private var warning = false
    @State private var draft = ""
    @FocusState private var renameFocus: Bool
    private var renaming: Bool { model.assets.renamingID == asset.id }

    private func finishRename(save: Bool) {
        guard renaming else { return }
        model.assets.renamingID = nil
        let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if save, !name.isEmpty, name != asset.name { model.assets.update(asset.id) { $0.name = name } }
    }

    /// Large files that stay on this Mac, or that the cloud refused.
    private var warns: Bool { asset.isLarge && (!asset.willSync || model.assets.syncIssues[asset.id] != nil) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            AssetPreview(asset: asset, url: model.assets.fileURL(asset))
                .frame(height: 150).frame(maxWidth: .infinity)
                .background(Color.primary.opacity(hover ? 0.08 : 0.05))
                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .onTapGesture { open() }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(selected ? Color.appAccent : Color.primary.opacity(hover ? 0.2 : 0.08), lineWidth: selected ? 2.5 : 1))
                .overlay(alignment: .topLeading) {
                    HStack(spacing: 5) {
                        Image(systemName: asset.kind.symbol)
                        Text(asset.isGlyphFont ? "ASCII font" : asset.kind.title)
                    }
                    .font(.system(size: 11.5, weight: .medium)).foregroundStyle(.primary)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .glassBadge()
                    .padding(9)
                    .opacity(selecting ? 0 : 1)
                }
                .overlay(alignment: .topLeading) {
                    if selecting {
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 20)).symbolRenderingMode(.palette)
                            .foregroundStyle(Color.white, selected ? Color.appAccent : Color.black.opacity(0.35))
                            .shadow(color: .black.opacity(0.25), radius: 2).padding(10)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if warns {
                        Button { warning.toggle() } label: {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 12, weight: .semibold)).foregroundStyle(.orange)
                                .frame(width: 28, height: 28).contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .glassBadge(circle: true)
                        .padding(9)
                        .help("This file is large")
                        .popover(isPresented: $warning, arrowEdge: .bottom) { LargeAssetPopover(asset: asset) }
                    }
                }
            if renaming {
                TextField("Name", text: $draft)
                    .textFieldStyle(.plain).font(.system(size: 13.5, weight: .semibold))
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.appAccent.opacity(0.7)))
                    .focused($renameFocus)
                    .onSubmit { finishRename(save: true) }
                    .onExitCommand { finishRename(save: false) }
                    .onAppear { draft = asset.name; renameFocus = true }
                    .onChange(of: renameFocus) { _, f in if !f { finishRename(save: true) } }
            } else {
                Text(asset.name).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                    .padding(.horizontal, 2).frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { model.assets.renamingID = asset.id }
                    .onTapGesture { open() }
                    .help("Double-click to rename")
            }
        }
        .onChange(of: model.assets.renamingID) { _, id in if id == asset.id { draft = asset.name; renameFocus = true } }
        .scaleEffect(hover ? 1.012 : 1)
        .motion(.easeOut(duration: 0.15), value: hover)
        .onHover { hover = $0 }
        .contentShape(Rectangle())
    }
}

/// Why a large asset isn't in the cloud, and the switch to put it there.
private struct LargeAssetPopover: View {
    @Environment(AppModel.self) private var model
    let asset: LibraryAsset

    var body: some View {
        let a = model.assets.asset(asset.id) ?? asset
        VStack(alignment: .leading, spacing: 10) {
            Label("Large file", systemImage: "exclamationmark.triangle.fill").font(.system(size: 13, weight: .semibold)).foregroundStyle(.orange)
            Text("\(ByteCountFormatter.string(fromByteCount: Int64(a.size), countStyle: .file)) is over the \(LibraryAsset.syncLimit / 1_000_000) MB that sync on their own, so it stays on this Mac unless you choose to sync it.")
                .font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let issue = model.assets.syncIssues[a.id] {
                Text(issue).font(.system(size: 12.5)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            Toggle("Sync to your cloud", isOn: Binding(get: { a.willSync }, set: { model.assets.setSync(a.id, $0) }))
                .toggleStyle(.switch).font(.system(size: 12.5))
        }
        .padding(16).frame(width: 290)
    }
}

/// Every asset as a picture: click to use it, click again to drop it.
private struct AssetPicker: View {
    @Environment(AppModel.self) private var model
    @Binding var open: Bool
    @State private var search = ""
    @State private var folder: String?

    var body: some View {
        let store = model.assets
        let use = model.composerAssetUse
        let chosen = Set(store.resolve(use).map(\.id))
        let shown = store.items.filter {
            (folder == nil || $0.folder == folder) && (search.isEmpty || "\($0.name) \($0.note)".localizedCaseInsensitiveContains(search))
        }
        VStack(spacing: 10) {
            if !store.items.isEmpty {
                TextField("Search", text: $search).textFieldStyle(.roundedBorder)
                if !store.folders.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            chip("All", nil)
                            ForEach(store.folders, id: \.self) { chip($0, $0) }
                        }
                    }
                }
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 10)], spacing: 10) {
                        ForEach(shown) { a in
                            card(a, on: chosen.contains(a.id)) { toggle(a.id, chosen) }
                                .overlay(alignment: .topLeading) {
                                    // Straight into the open design, without asking Claude.
                                    if model.project?.versions.isEmpty == false, a.kind == .component || a.kind == .image {
                                        Button { open = false; model.insertAsset(a) } label: {
                                            Label("Insert", systemImage: "plus").font(.system(size: 10.5, weight: .semibold))
                                                .padding(.horizontal, 7).padding(.vertical, 3)
                                                .background(Color.appAccent, in: Capsule()).foregroundStyle(Color.onAccent)
                                        }
                                        .buttonStyle(.plain).padding(5)
                                        .help("Add to the page now")
                                    }
                                }
                        }
                    }
                    .padding(2)
                }
                .frame(height: 300)
            } else {
                Text("No assets yet").foregroundStyle(.secondary).padding(.vertical, 20)
            }
            HStack {
                if !chosen.isEmpty { Button("Clear") { model.composerAssetUse = AssetUse() } }
                if !shown.isEmpty, !shown.allSatisfy({ chosen.contains($0.id) }) {
                    Button("Select all") {
                        var u = use
                        u.ids = Array(Set(u.ids + shown.map(\.id)))
                        model.composerAssetUse = u
                    }
                }
                Spacer()
                Button("Manage…") { open = false; model.openAssets() }
            }
            .controlSize(.small)
            .buttonStyle(.plain)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Color.primary)
        }
        .padding(12)
        .frame(width: 410)
    }

    private func toggle(_ id: String, _ chosen: Set<String>) {
        var ids = chosen
        if ids.remove(id) == nil { ids.insert(id) }
        var u = AssetUse(); u.ids = Array(ids)
        model.composerAssetUse = u
    }

    private func chip(_ title: String, _ value: String?) -> some View {
        Button(title) { folder = value }
            .buttonStyle(.plain).font(.system(size: 11.5, weight: .medium))
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(Capsule().fill(folder == value ? Color.appAccent.opacity(0.2) : Color.primary.opacity(0.06)))
    }

    private func card(_ a: LibraryAsset, on: Bool, tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            VStack(spacing: 4) {
                AssetPreview(asset: a, url: model.assets.fileURL(a))
                    .frame(maxWidth: .infinity).frame(height: 84).clipped()
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(on ? Color.appAccent : .clear, lineWidth: 2))
                    .overlay(alignment: .topTrailing) {
                        if on { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.onAccent, Color.appAccent).padding(5) }
                    }
                Text(a.name).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(a.note.isEmpty ? a.name : "\(a.name): \(a.note)")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct AssetPreview: View {
    let asset: LibraryAsset
    let url: URL
    @State private var image: NSImage?
    @State private var text: String?
    @State private var fontName: String?
    @State private var glyphs: [String]?
    @State private var componentPage: String?
    private static let shotSize = CGSize(width: 520, height: 340)

    var body: some View {
        Group {
            if let glyphs { GlyphArt(lines: glyphs).padding(.horizontal, 22).padding(.vertical, 30) }
            else if asset.kind == .component, asset.ext == "html", let html = componentPage {
                let key = ThumbnailStore.key(html, size: Self.shotSize, dark: false, deck: false)
                if let shot = ThumbnailStore.shared.images[key] {
                    Image(nsImage: shot).resizable().scaledToFit().padding(10)
                } else {
                    ProgressView().controlSize(.small)
                        .onAppear { ThumbnailStore.shared.request(key: key, size: Self.shotSize, dark: false, deck: false, html: { html }) }
                }
            }
            else if let image { Image(nsImage: image).resizable().scaledToFit().padding(14) }
            else if let fontName {
                Text(String(asset.name.prefix(16))).font(.custom(fontName, size: 34)).lineLimit(1).minimumScaleFactor(0.4).padding(.horizontal, 16)
            }
            else if let text {
                Text(text).font(.system(size: 8.5, design: .monospaced)).lineLimit(11).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.horizontal, 14).padding(.top, 34).foregroundStyle(.secondary)
            } else { Image(systemName: asset.kind.symbol).font(.system(size: 28, weight: .light)).foregroundStyle(.tertiary) }
        }
        .task(id: asset.updatedAt) {
            image = nil; text = nil; fontName = nil; glyphs = nil; componentPage = nil
            if asset.kind == .component, asset.ext == "html", asset.size < 4_000_000, let t = try? String(contentsOf: url, encoding: .utf8) {
                componentPage = "<!doctype html><meta charset=utf-8><body style=\"margin:0;padding:24px;display:flex;align-items:center;justify-content:center;min-height:100vh;box-sizing:border-box;font-family:-apple-system,system-ui\">" + t
                return
            }
            switch asset.kind {
            case .font where !asset.isGlyphFont:
                fontName = AssetFonts.register(url)
            default:
                if asset.isGlyphFont, let d = try? Data(contentsOf: url), let g = try? JSONDecoder().decode(GlyphFont.self, from: d) {
                    glyphs = g.compose(g.sample(for: asset.name)).components(separatedBy: "\n")
                }
                else if asset.kind == .image || asset.ext == "svg" {
                    let u = url
                    image = await Task.detached(priority: .utility) { AssetFonts.thumbnail(u, maxPixel: 700) ?? NSImage(contentsOf: u) }.value
                }
                else if asset.isText, let t = try? String(contentsOf: url, encoding: .utf8) { text = String(t.prefix(600)) }
            }
        }
    }
}

enum AssetFonts {
    /// A downsized picture of an image file, so even a huge image costs little to show.
    nonisolated static func thumbnail(_ url: URL, maxPixel: Int) -> NSImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: maxPixel]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }

    /// Makes a font file usable in this app and returns its name.
    static func register(_ url: URL) -> String? {
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        guard let d = (CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor])?.first else { return nil }
        return CTFontDescriptorCopyAttribute(d, kCTFontNameAttribute) as? String
    }
}

extension GlyphFont {
    /// A few letters to show the font with: the start of its name where possible.
    func sample(for name: String) -> String {
        let fromName = name.uppercased().filter { glyphs[String($0)] != nil }.prefix(5)
        if fromName.count >= 2 { return String(fromName) }
        let first = Self.defaultCharacters.filter { glyphs[String($0)] != nil }.prefix(4)
        return first.isEmpty ? glyphs.keys.sorted().prefix(4).joined() : String(first)
    }

    /// The characters in a sensible order (A–Z, then 0–9, then the rest).
    var orderedKeys: [String] {
        let order = Array(Self.defaultCharacters).map(String.init)
        return glyphs.keys.sorted { (order.firstIndex(of: $0) ?? 999, $0) < (order.firstIndex(of: $1) ?? 999, $1) }
    }
}

/// The expanded view of one asset: every character of a font, a field to try your own text, the full image or text.
private struct AssetDetail: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let id: String
    var edit: (LibraryAsset) -> Void
    @State private var sample = ""
    @State private var glyph: GlyphFont?
    @State private var fontName: String?
    @State private var image: NSImage?
    @State private var text: String?

    private static let sheet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789&@#!?.,:;+-=/()%$").map(String.init)

    var body: some View {
        if let a = model.assets.asset(id) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(a.name).font(.system(size: 20, weight: .semibold))
                        if !a.note.isEmpty { Text(a.note).font(.system(size: 12.5)).foregroundStyle(.secondary).padding(.top, 2) }
                        if a.isLarge {
                            Toggle("Sync to your cloud", isOn: Binding(get: { a.willSync }, set: { model.assets.setSync(a.id, $0) }))
                                .toggleStyle(.switch).controlSize(.small).font(.system(size: 12.5)).padding(.top, 4)
                            Text("Large files stay on this Mac unless you turn this on.").font(.system(size: 11.5)).foregroundStyle(.tertiary)
                            if let issue = model.assets.syncIssues[a.id] { Text(issue).font(.system(size: 11.5)).foregroundStyle(.orange) }
                        }
                    }
                    Spacer()
                    Button("Edit…") { edit(a) }
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([model.assets.fileURL(a)]) }
                    Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                }
                content(a)
            }
            .padding(24).frame(width: 760, height: 620)
            .task(id: a.updatedAt) { load(a) }
        }
    }

    @ViewBuilder private func content(_ a: LibraryAsset) -> some View {
        if let g = glyph {
            TextField("Try your own text", text: $sample).textFieldStyle(.roundedBorder)
            ScrollView(.horizontal) {
                GlyphArt(lines: g.compose(sample.isEmpty ? g.sample(for: a.name) : sample).components(separatedBy: "\n")).frame(height: 84).padding(14)
            }
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
            Text("\(g.glyphs.count) characters").font(.system(size: 11.5)).foregroundStyle(.secondary)
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 84, maximum: 130), spacing: 10)], spacing: 10) {
                    ForEach(g.orderedKeys, id: \.self) { k in
                        VStack(spacing: 6) {
                            GlyphArt(lines: g.glyphs[k] ?? []).frame(maxWidth: .infinity).frame(height: 56)
                            Text(k).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                        }
                        .padding(8).background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                    }
                }
            }
        } else if let name = fontName {
            TextField("Try your own text", text: $sample).textFieldStyle(.roundedBorder)
            Text(sample.isEmpty ? "The quick brown fox" : sample).font(.custom(name, size: 44)).lineLimit(2).minimumScaleFactor(0.5)
                .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 58, maximum: 80), spacing: 8)], spacing: 8) {
                    ForEach(Self.sheet, id: \.self) { c in
                        Text(c).font(.custom(name, size: 28)).frame(maxWidth: .infinity).frame(height: 54)
                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                    }
                }
            }
        } else if let image {
            Image(nsImage: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
        } else if let text {
            ScrollView([.horizontal, .vertical]) {
                Text(text).font(.system(size: 12, design: .monospaced)).textSelection(.enabled).padding(14)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
        } else {
            Image(systemName: a.kind.symbol).font(.system(size: 40, weight: .light)).foregroundStyle(.tertiary).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func load(_ a: LibraryAsset) {
        let url = model.assets.fileURL(a)
        glyph = nil; fontName = nil; image = nil; text = nil
        if a.isGlyphFont { glyph = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(GlyphFont.self, from: $0) } }
        else if a.kind == .font { fontName = AssetFonts.register(url) }
        else if a.kind == .image || a.ext == "svg" { image = AssetFonts.thumbnail(url, maxPixel: 1800) ?? NSImage(contentsOf: url) }
        if glyph == nil && fontName == nil && image == nil, a.isText { text = try? String(contentsOf: url, encoding: .utf8) }
    }
}

private struct AssetEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let target: AssetLibraryView.EditTarget
    var folder: String
    var split: (GlyphPrefill) -> Void = { _ in }
    @State private var name = ""
    @State private var kind: AssetKind = .snippet
    @State private var folderName = ""
    @State private var note = ""
    @State private var content = ""
    @State private var editable = false
    @State private var loaded = false

    private var existing: LibraryAsset? { if case .existing(let id) = target { model.assets.asset(id) } else { nil } }
    private var isNew: Bool { existing == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(isNew ? "New text asset" : "Edit asset").font(.system(size: 16, weight: .semibold))
            TextField("Name", text: $name).textFieldStyle(.roundedBorder)
            HStack {
                Picker("Type", selection: $kind) { ForEach(AssetKind.allCases) { Text($0.title).tag($0) } }.frame(width: 190)
                TextField("Folder (optional)", text: $folderName).textFieldStyle(.roundedBorder)
            }
            TextField("When should Claude use it? (optional)", text: $note, axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(1...3)
            if isNew || editable {
                NoWrapTextEditor(text: $content, size: 12)
                    .frame(minHeight: 180)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.15)))
            }
            HStack {
                if isNew && content.split(separator: "\n").count >= 3 {
                    Button("Split into single letters…") { split(GlyphPrefill(name: name, folder: folderName, note: note, text: content)) }
                        .help("For a pasted ASCII-art alphabet: cuts it into letters you can see and change one by one")
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(isNew ? "Add" : "Save") { save() }
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || (isNew && content.isEmpty))
            }
        }
        .padding(22).frame(width: 520)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            if let a = existing {
                name = a.name; kind = a.kind; folderName = a.folder; note = a.note
                if a.isText && a.size < 300_000, let t = try? String(contentsOf: model.assets.fileURL(a), encoding: .utf8) { content = t; editable = true }
            } else { folderName = folder }
        }
    }

    private func save() {
        let folderName = folderName.trimmingCharacters(in: .whitespaces)
        let name = name.trimmingCharacters(in: .whitespaces)
        if let a = existing {
            model.assets.update(a.id, content: editable ? Data(content.utf8) : nil) { $0.name = name; $0.kind = kind; $0.folder = folderName; $0.note = note }
        } else {
            let ext = kind == .component ? "html" : "txt"
            _ = try? model.assets.add(data: Data(content.utf8), filename: AssetStore.safeFilename(name) + "." + ext, name: name, kind: kind, folder: folderName, note: note)
        }
        dismiss()
    }
}

// MARK: - Cutting a pasted alphabet into letters

private struct GlyphCell: Identifiable, Equatable {
    var id = UUID()
    var char: String
    var text: String
}

struct GlyphFontEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let prefill: GlyphPrefill
    let existing: String?

    @State private var name = ""
    @State private var folderName = ""
    @State private var note = ""
    @State private var raw = ""
    @State private var chars = GlyphFont.defaultCharacters
    @State private var rowsMode = -1       // -1 = find out, 0 = empty lines between rows, n = lines per row
    @State private var gapMode = 0         // 0 = find out
    @State private var spacing = 1
    @State private var cells: [GlyphCell] = []
    @State private var selected: UUID?
    @State private var found = 0
    @State private var loaded = false
    @State private var asking = false
    @State private var askFailed = false

    private var asset: LibraryAsset? { existing.flatMap { model.assets.asset($0) } }
    private var font: GlyphFont {
        var map: [String: [String]] = [:]
        var h = 1
        for c in cells where !c.char.isEmpty { let l = c.text.components(separatedBy: "\n"); map[c.char] = l; h = max(h, l.count) }
        return GlyphFont(height: h, spacing: spacing, glyphs: map)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(existing == nil ? "ASCII-art font" : "Edit font").font(.system(size: 16, weight: .semibold))
            TextField("Name", text: $name).textFieldStyle(.roundedBorder)
            HStack {
                TextField("Folder (optional)", text: $folderName).textFieldStyle(.roundedBorder)
                TextField("When should Claude use it? (optional)", text: $note).textFieldStyle(.roundedBorder)
            }
            if existing == nil {
                NoWrapTextEditor(text: $raw, size: 9).frame(height: 110)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.15)))
                    .overlay(alignment: .topLeading) { if raw.isEmpty { Text("Paste the whole alphabet here").foregroundStyle(.tertiary).padding(8).allowsHitTesting(false) } }
                HStack(spacing: 10) {
                    TextField("Characters in order", text: $chars).textFieldStyle(.roundedBorder).font(.system(size: 12, design: .monospaced))
                    Picker("Rows", selection: $rowsMode) {
                        Text("Rows: auto").tag(-1); Text("Rows: empty lines").tag(0)
                        ForEach(3...14, id: \.self) { Text("Rows: \($0) lines").tag($0) }
                    }.labelsHidden().fixedSize()
                    Picker("Gap", selection: $gapMode) {
                        Text("Gap: auto").tag(0)
                        ForEach(1...6, id: \.self) { Text("Gap: \($0)").tag($0) }
                    }.labelsHidden().fixedSize()
                    Button { askClaude() } label: {
                        if asking { ProgressView().controlSize(.small) } else { Label("Split with Claude", systemImage: "sparkles") }
                    }
                    .disabled(asking || raw.isEmpty)
                    .help("A fast, cheap Claude model cuts your sheet into single letters")
                }
                if askFailed {
                    Text("Claude couldn't cut out all \(chars.filter { !$0.isWhitespace }.count) letters. Check the characters, or set Rows and Gap yourself.")
                        .font(.system(size: 11.5)).foregroundStyle(.orange)
                }
                if found > 0 {
                    let want = chars.filter { !$0.isWhitespace }.count
                    Label(found == want ? "\(found) letters found" : "\(found) letters found, \(want) characters given. Change Rows or Gap, or fix the letters below.",
                          systemImage: found == want ? "checkmark.circle" : "exclamationmark.triangle")
                        .font(.system(size: 11.5)).foregroundStyle(found == want ? Color.secondary : Color.orange)
                }
            }
            if !cells.isEmpty {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 84, maximum: 130), spacing: 8)], spacing: 8) {
                        ForEach(cells) { c in
                            VStack(spacing: 4) {
                                GlyphArt(lines: c.text.components(separatedBy: "\n")).frame(maxWidth: .infinity).frame(height: 56)
                                Text(c.char.isEmpty ? "?" : c.char).font(.system(size: 11, weight: .semibold))
                            }
                            .frame(maxWidth: .infinity).padding(6)
                            .background(RoundedRectangle(cornerRadius: 8).fill(selected == c.id ? Color.appAccent.opacity(0.2) : Color.primary.opacity(0.05)))
                            .onTapGesture { selected = c.id }
                        }
                    }
                }
                .frame(height: 190)
                if let i = cells.firstIndex(where: { $0.id == selected }) {
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 6) {
                            TextField("Char", text: $cells[i].char).textFieldStyle(.roundedBorder).frame(width: 60)
                            Button("Remove", role: .destructive) { cells.remove(at: i); selected = nil }
                        }
                        NoWrapTextEditor(text: $cells[i].text, size: 11).frame(height: 110)
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.15)))
                        GlyphArt(lines: cells[i].text.components(separatedBy: "\n")).frame(width: 110, height: 110)
                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
                    }
                }
                GlyphArt(lines: font.compose(String(chars.filter { !$0.isWhitespace }.prefix(8))).components(separatedBy: "\n"))
                    .frame(maxWidth: .infinity).frame(height: 56).padding(8)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
            }
            HStack {
                Stepper("Letter spacing: \(spacing)", value: $spacing, in: 0...4).font(.system(size: 12))
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(existing == nil ? "Add" : "Save") { save() }
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || cells.isEmpty)
            }
        }
        .padding(22).frame(width: 640)
        .onAppear { load() }
        .onChange(of: raw) { _, _ in detect() }
        .onChange(of: chars) { _, _ in detect() }
        .onChange(of: rowsMode) { _, _ in detect() }
        .onChange(of: gapMode) { _, _ in detect() }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        name = prefill.name; folderName = prefill.folder; note = prefill.note; raw = prefill.text
        if let a = asset, let d = try? Data(contentsOf: model.assets.fileURL(a)), let g = try? JSONDecoder().decode(GlyphFont.self, from: d) {
            spacing = g.spacing
            let order = Array(GlyphFont.defaultCharacters).map(String.init)
            cells = g.glyphs.sorted { (order.firstIndex(of: $0.key) ?? 999, $0.key) < (order.firstIndex(of: $1.key) ?? 999, $1.key) }
                .map { GlyphCell(char: $0.key, text: $0.value.joined(separator: "\n")) }
            chars = cells.map(\.char).joined()
        } else {
            detect()
            if !raw.isEmpty { askClaude() }   // a sheet brought over from the text sheet: Claude cuts it right away
        }
    }

    private func askClaude() {
        asking = true; askFailed = false
        let text = raw, chars = chars
        Task {
            let result = await GlyphFont.splitWithClaude(text, characters: chars)
            asking = false
            guard let result, text == raw else { askFailed = result == nil; return }
            cells = result.map { GlyphCell(char: $0.char, text: $0.lines.joined(separator: "\n")) }
            found = cells.count; selected = nil
        }
    }

    private func detect() {
        guard existing == nil else { return }
        let want = chars.filter { !$0.isWhitespace }.map(String.init)
        guard raw.contains(where: { !$0.isWhitespace }) else { cells = []; found = 0; return }
        let g = (rowsMode < 0 || gapMode == 0) ? GlyphFont.guess(raw, expecting: want.count) : (rows: 0, gap: 0)
        let glyphs = GlyphFont.detect(raw, rows: rowsMode < 0 ? g.rows : rowsMode, gap: gapMode == 0 ? g.gap : gapMode)
        found = glyphs.count
        cells = glyphs.enumerated().map { GlyphCell(char: $0.offset < want.count ? want[$0.offset] : "", text: $0.element.joined(separator: "\n")) }
        selected = nil
    }

    private func save() {
        // Every letter as tall as the tallest, and as wide as its widest line.
        var f = font
        for (k, lines) in f.glyphs {
            let w = lines.map(\.count).max() ?? 0
            var padded = lines.map { $0 + String(repeating: " ", count: w - $0.count) }
            while padded.count < f.height { padded.append(String(repeating: " ", count: w)) }
            f.glyphs[k] = padded
        }
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys, .prettyPrinted]
        guard let data = try? e.encode(f) else { return }
        let name = name.trimmingCharacters(in: .whitespaces), folder = folderName.trimmingCharacters(in: .whitespaces)
        if let a = asset {
            model.assets.update(a.id, content: data) { $0.name = name; $0.folder = folder; $0.note = note }
        } else {
            do { try model.assets.add(data: data, filename: AssetStore.safeFilename(name) + ".glyphs.json", name: name, kind: .font, folder: folder, note: note) }
            catch { model.assets.problem = error.localizedDescription }
        }
        dismiss()
    }
}

/// A monospaced text box whose lines never wrap (it scrolls sideways), for ASCII art and code.
struct NoWrapTextEditor: NSViewRepresentable {
    @Binding var text: String
    var size: CGFloat = 12

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true; scroll.hasHorizontalScroller = true
        scroll.drawsBackground = false; scroll.borderType = .noBorder
        let tv = NSTextView()
        tv.isRichText = false; tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false; tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false; tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.drawsBackground = false
        tv.font = .monospacedSystemFont(ofSize: size, weight: .regular)
        tv.textColor = .labelColor; tv.insertionPointColor = .labelColor
        tv.textContainerInset = NSSize(width: 6, height: 6)
        tv.isVerticallyResizable = true; tv.isHorizontallyResizable = true
        tv.autoresizingMask = []
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.textContainer?.widthTracksTextView = false
        tv.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.delegate = context.coordinator
        tv.string = text
        scroll.documentView = tv
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let tv = scroll.documentView as? NSTextView, tv.string != text else { return }
        tv.string = text
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NoWrapTextEditor
        init(_ p: NoWrapTextEditor) { parent = p }
        func textDidChange(_ n: Notification) {
            if let tv = n.object as? NSTextView { parent.text = tv.string }
        }
    }
}

extension View {
    /// A small floating label or button in Liquid Glass (a frosted capsule or circle before macOS 26).
    @ViewBuilder func glassBadge(circle: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            if circle { self.glassEffect(.regular.interactive(), in: Circle()) } else { self.glassEffect(.regular, in: Capsule()) }
        } else if circle {
            self.background(.regularMaterial, in: Circle()).overlay(Circle().strokeBorder(Color.primary.opacity(0.1)))
        } else {
            self.background(.regularMaterial, in: Capsule()).overlay(Capsule().strokeBorder(Color.primary.opacity(0.1)))
        }
    }
}
