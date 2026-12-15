import SwiftUI

// MARK: - Putting components into designs without Claude
//
// Saving marks the element in its design, "Insert" writes a component into a page, and "Update" swaps marked copies
// for the library's version. All three edit the design's HTML directly; only a copy that was built differently from
// the component is left to Claude.

/// Just enough HTML reading to find an element in a page's source.
enum HTMLSource {
    struct Tag { var name: String; var range: Range<String.Index>; var closing: Bool; var whole: Bool }
    private static let voids: Set = ["area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track", "wbr"]
    private static let pattern = try! NSRegularExpression(
        pattern: #"<!--[\s\S]*?-->|<(script|style|textarea|template)\b(?:[^>"']|"[^"]*"|'[^']*')*>[\s\S]*?</\1\s*>|</?[a-zA-Z][\w:-]*(?:[^>"']|"[^"]*"|'[^']*')*>"#,
        options: .caseInsensitive)

    /// Every tag in order. Scripts, styles and templates count as one tag each; comments are skipped.
    static func tags(_ s: String) -> [Tag] {
        pattern.matches(in: s, range: NSRange(s.startIndex..., in: s)).compactMap { m in
            guard let r = Range(m.range, in: s), !s[r].hasPrefix("<!--") else { return nil }
            let closing = s[r].hasPrefix("</")
            let name = s[r].dropFirst(closing ? 2 : 1).prefix { $0.isLetter || $0.isNumber || $0 == "-" || $0 == ":" }.lowercased()
            let whole = m.range(at: 1).location != NSNotFound || voids.contains(name) || s[r].hasSuffix("/>")
            return Tag(name: name, range: r, closing: closing, whole: whole && !closing)
        }
    }

    /// The source of the element that starts at tag `i`, up to its closing tag.
    static func element(_ i: Int, in tags: [Tag]) -> Range<String.Index>? {
        let t = tags[i]
        if t.whole { return t.range }
        var depth = 1
        for u in tags.dropFirst(i + 1) where u.name == t.name && !u.whole {
            depth += u.closing ? -1 : 1
            if depth == 0 { return t.range.lowerBound..<u.range.upperBound }
        }
        return nil
    }

    static func attribute(_ name: String, of tag: Substring) -> String? {
        let t = String(tag)
        let p = "\\s\(name)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]+))"
        guard let m = (try? NSRegularExpression(pattern: p, options: .caseInsensitive))?.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) else { return nil }
        for g in 1...3 { if let r = Range(m.range(at: g), in: t) { return String(t[r]) } }
        return nil
    }

    /// Where an element of the page starts, given its place among the elements of its kind.
    static func find(_ tag: String, at n: Int, classes: String, id: String, in s: String) -> (tags: [Tag], index: Int)? {
        let all = tags(s)
        let same = all.indices.filter { all[$0].name == tag && !all[$0].closing }
        guard same.indices.contains(n) else { return nil }
        let open = s[all[same[n]].range].prefix(4000)
        // Scripts may add classes, never the other way round.
        let written = Set((attribute("class", of: open) ?? "").split(separator: " "))
        guard written.isSubset(of: Set(classes.split(separator: " "))), (attribute("id", of: open) ?? "") == id else { return nil }
        return (all, same[n])
    }

    static func adding(_ attribute: String, to s: String, tag r: Range<String.Index>) -> String {
        var out = s
        let end = s[r].hasSuffix("/>") ? s.index(r.upperBound, offsetBy: -2) : s.index(before: r.upperBound)
        out.insert(contentsOf: " " + attribute, at: end)
        return out
    }
}

/// A component's file, split and made safe to drop into any page.
enum ComponentCode {
    static func parts(_ file: String) -> (css: String, markup: String) {
        var css = "", markup = file
        while let a = markup.range(of: "<style"), let open = markup.range(of: ">", range: a.upperBound..<markup.endIndex),
              let close = markup.range(of: "</style>", range: open.upperBound..<markup.endIndex) {
            css += markup[open.upperBound..<close.lowerBound] + "\n"
            markup.removeSubrange(a.lowerBound..<close.upperBound)
        }
        return (css, markup.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// The component's rules, limited to the component: its page-wide rules (colours, fonts) apply to its root only.
    static func style(_ css: String, id: String) -> String {
        var outside = "", inside = ""
        var rule = "", depth = 0
        var quote: Character?
        for ch in css {
            rule.append(ch)
            if let q = quote { if ch == q { quote = nil }; continue }
            if ch == "\"" || ch == "'" { quote = ch; continue }
            if ch == "{" { depth += 1 }
            if ch == "}" { depth -= 1 }
            guard depth == 0, ch == "}" || ch == ";" else { continue }
            let r = rule.trimmingCharacters(in: .whitespacesAndNewlines)
            if ["@keyframes", "@-webkit-keyframes", "@font-face", "@import", "@property"].contains(where: r.hasPrefix) { outside += r + "\n" }
            else { inside += r.replacingOccurrences(of: #"(^|[{},]\s*)(:root|html|body)(?=[\s,{:.\[>])"#, with: "$1:scope", options: .regularExpression) + "\n" }
            rule = ""
        }
        return "<style data-component-css=\"\(id)\">\n\(outside)@scope ([data-component=\"\(id)\"]) {\n\(inside)}\n</style>\n"
    }

    static func page(_ page: String, with style: String, id: String) -> String {
        var out = page
        if let a = out.range(of: "<style data-component-css=\"\(id)\">"), let b = out.range(of: "</style>\n", range: a.upperBound..<out.endIndex) ?? out.range(of: "</style>", range: a.upperBound..<out.endIndex) {
            out.replaceSubrange(a.lowerBound..<b.upperBound, with: style)
        } else if let head = out.range(of: "</head>", options: .caseInsensitive) {
            out.insert(contentsOf: style, at: head.lowerBound)
        } else { out = style + out }
        return out
    }

    /// The new markup with what was changed in this copy (texts, images, links, classes) kept. `base` is the component
    /// the copy was made from. nil when the three aren't built the same way.
    static func carryOver(copy: String, base: String, new: String) -> String? {
        let docs = [copy, base, new].map { (text: $0, tags: HTMLSource.tags($0)) }
        let shape = docs.map { d in d.tags.map { ($0.closing ? "/" : "") + $0.name } }
        guard shape[0] == shape[1], shape[1] == shape[2], !shape[0].isEmpty else { return nil }
        func between(_ d: Int, _ i: Int) -> Substring {
            docs[d].text[docs[d].tags[i].range.upperBound..<(i + 1 < docs[d].tags.count ? docs[d].tags[i + 1].range.lowerBound : docs[d].text.endIndex)]
        }
        func trimmed(_ s: Substring) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
        var out = ""
        for i in docs[2].tags.indices {
            var tag = String(docs[2].text[docs[2].tags[i].range])
            if !docs[2].tags[i].closing {
                for name in ["src", "href", "alt", "class", "style"] {
                    let old = HTMLSource.attribute(name, of: docs[0].text[docs[0].tags[i].range])
                    guard old != HTMLSource.attribute(name, of: docs[1].text[docs[1].tags[i].range]), let old else { continue }
                    let pattern = "(\\s\(name)\\s*=\\s*)(\"[^\"]*\"|'[^']*'|[^\\s>]+)"
                    let value = "\"" + old.replacingOccurrences(of: "\"", with: "&quot;") + "\""
                    if let r = tag.range(of: pattern, options: [.regularExpression, .caseInsensitive]) {
                        tag.replaceSubrange(r, with: " \(name)=" + value)
                    } else { tag = HTMLSource.adding("\(name)=\(value)", to: tag, tag: tag.startIndex..<tag.endIndex) }
                }
            }
            out += tag
            out += trimmed(between(0, i)) != trimmed(between(1, i)) ? between(0, i) : between(2, i)
        }
        return out
    }
}

extension AppModel {
    /// Saves the latest version's pages as a new version of a design (which needn't be the one on screen).
    private func commit(_ p: Project, pages: [DesignPage], single: Bool, note: String) {
        var p = p
        guard let base = p.versions.last else { return }
        let now = Date().timeIntervalSince1970 * 1000
        let no = p.addVersion(DesignVersion(html: pages[0].html, pages: single ? nil : pages, files: base.files, prompt: note, model: nil, at: now,
                                            designSystem: base.designSystem, designSystemID: base.designSystemID,
                                            session: base.session, lane: base.lane))
        p.messages.append(ChatMessage(role: "note", text: "\(note), saved as version \(no)", version: no, at: now))
        Self.pruneVersions(&p)
        p.ensureVersionNumbers()
        p.updatedAt = now
        if let i = projects.firstIndex(where: { $0.id == p.id }) { projects[i] = p }
        Store.save(p)
        if p.id == selectedID { show(version: p.versions.count - 1) }
    }

    private func pages(of v: DesignVersion) -> [DesignPage] { v.pages ?? [DesignPage(name: "index.html", title: "Home", html: v.html)] }

    private func componentFile(_ a: LibraryAsset) -> String? { try? String(contentsOf: assets.fileURL(a), encoding: .utf8) }

    /// Puts a component (or picture) into the open page: after the selected element, else at the end.
    func insertAsset(_ a: LibraryAsset) {
        saveDirectEdits()
        guard let p = project, let v = p.versions.last else { error = "Create the design first."; return }
        guard !isRunning(p.id) else { error = "Wait until Claude is done, then insert."; return }
        guard viewing == p.versions.count - 1 else { error = "Go to the latest version to insert something."; return }
        var markup: String, style = ""
        if a.kind == .image {
            guard a.size < 2_000_000, let data = try? Data(contentsOf: assets.fileURL(a)) else { error = "That picture is too large to insert (2 MB at most)."; return }
            let mime = a.ext == "svg" ? "svg+xml" : a.ext == "jpg" ? "jpeg" : a.ext
            markup = "<img src=\"data:image/\(mime);base64,\(data.base64EncodedString())\" alt=\"\(a.name.replacingOccurrences(of: "\"", with: ""))\" style=\"max-width:100%\">"
        } else {
            guard let file = componentFile(a) else { return }
            let parts = ComponentCode.parts(file)
            markup = parts.markup; style = ComponentCode.style(parts.css, id: a.id)
        }
        var all = pages(of: v)
        let k = all.firstIndex { $0.name == currentPage } ?? 0
        var html = all[k].html
        var after: String.Index?
        if let sel = editSelection, let at = sel.place, let found = HTMLSource.find(at.tag, at: at.index, classes: at.classes, id: at.id, in: html) {
            after = HTMLSource.element(found.index, in: found.tags)?.upperBound
        }
        if editSelection != nil && after == nil { error = "Couldn't place it next to that element (a script may draw it). Deselect to add it at the end."; return }
        let at = after ?? html.range(of: "</body>", options: [.caseInsensitive, .backwards])?.lowerBound ?? html.endIndex
        html.insert(contentsOf: "\n" + markup + "\n", at: at)
        if !style.isEmpty { html = ComponentCode.page(html, with: style, id: a.id); setStamp(p.id, a.id, a.revision) }
        all[k].html = html
        commit(p, pages: all, single: v.pages == nil, note: "Inserted “\(a.name)”")
        // It may be far down the page: bring it into view.
        let what = a.kind == .image ? "img[alt=\(jsString(a.name))]" : "[data-component=\"\(a.id)\"]"
        runInPreview("setTimeout(()=>{const l=document.querySelectorAll(\(jsString(what)));l[l.length-1]?.scrollIntoView({block:'center',behavior:'smooth'})},300)")
    }

    /// Marks the element a component was just saved from, so the design counts as using it.
    func markComponent(_ a: LibraryAsset, at info: [String: Any]) {
        guard var p = project, let i = viewing, p.versions.indices.contains(i), i == p.versions.count - 1,
              let tag = info["tag"] as? String, let n = (info["at"] as? NSNumber)?.intValue else { return }
        var v = p.versions[i]
        var all = pages(of: v)
        let k = all.firstIndex { $0.name == currentPage } ?? 0
        guard let found = HTMLSource.find(tag, at: n, classes: info["cls"] as? String ?? "", id: info["id"] as? String ?? "", in: all[k].html) else { return }
        let r = found.tags[found.index].range
        guard HTMLSource.attribute("data-component", of: all[k].html[r]) == nil else { return }
        all[k].html = HTMLSource.adding("data-component=\"\(a.id)\"", to: all[k].html, tag: r)
        if v.pages != nil { v.pages = all }
        if k == 0 { v.html = all[0].html }
        p.versions[i] = v
        domSyncedHTML = v.html(page: currentPage)   // the page on screen is already right: don't reload
        persist(p)
        setStamp(p.id, a.id, a.revision)
    }

    /// Swaps every marked copy in a design for the library's version. False: something needs Claude.
    func directUpdate(_ pid: String, _ a: LibraryAsset) -> Bool {
        guard !isRunning(pid), let p = projects.first(where: { $0.id == pid }), let v = p.versions.last,
              let file = componentFile(a), let stamp = stamp(pid, a.id) else { return false }
        // What the copies were made from: the file as it was before its first change since then.
        let earlier = assets.versions(of: a).reversed().first { $0.date.timeIntervalSince1970 * 1000 > stamp }
        guard let baseFile = earlier.flatMap({ try? String(contentsOf: $0.url, encoding: .utf8) }) else { return false }
        let new = ComponentCode.parts(file), base = ComponentCode.parts(baseFile)
        let style = ComponentCode.style(new.css, id: a.id)
        var all = pages(of: v), count = 0
        for k in all.indices {
            var html = all[k].html
            let tags = HTMLSource.tags(html)
            let copies = tags.indices.filter { !tags[$0].closing && HTMLSource.attribute("data-component", of: html[tags[$0].range]) == a.id }
            guard !copies.isEmpty else { continue }
            var ranges: [Range<String.Index>] = []
            for i in copies { guard let r = HTMLSource.element(i, in: tags) else { return false }; ranges.append(r) }
            var out = "", done = html.startIndex
            for r in ranges {
                guard r.lowerBound >= done,
                      let merged = ComponentCode.carryOver(copy: String(html[r]), base: base.markup, new: new.markup) else { return false }
                out += html[done..<r.lowerBound]; out += merged; done = r.upperBound
                count += 1
            }
            out += html[done...]
            html = ComponentCode.page(out, with: style, id: a.id)
            all[k].html = html
        }
        guard count > 0 else { return false }
        setStamp(pid, a.id, a.revision)
        commit(p, pages: all, single: v.pages == nil, note: "Updated “\(a.name)” from the library")
        return true
    }
}

/// "Insert": the library's components and pictures, to put into the open design.
struct InsertAssetButton: View {
    @Environment(AppModel.self) private var model
    var title = "Insert Component"
    @State private var open = false

    var body: some View {
        let items = model.assets.items.filter { $0.kind == .component || $0.kind == .image }
        Button { open.toggle() } label: { Label(title, systemImage: "plus.square.on.square").frame(maxWidth: .infinity) }
            .disabled(items.isEmpty || model.currentVersion == nil || model.isGeneratingHere)
            .help(model.editSelection == nil ? "Add something from your library at the end of the page" : "Add something from your library after this element")
            .popover(isPresented: $open, arrowEdge: .trailing) {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 10)], spacing: 10) {
                        ForEach(items) { a in
                            Button { open = false; model.insertAsset(a) } label: {
                                VStack(spacing: 4) {
                                    AssetPreview(asset: a, url: model.assets.fileURL(a))
                                        .frame(maxWidth: .infinity).frame(height: 84).clipped()
                                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                                    Text(a.name).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(12)
                }
                .frame(width: 400, height: 320)
            }
    }
}
