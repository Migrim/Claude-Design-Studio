import SwiftUI

// MARK: - Referenced designs
//
// A design can build on other designs of the library (e.g. a flyer for an app design). Before every request the
// latest version of each referenced design is written, rendered with its design system, into a read-only folder
// next to the design's working folders, and Claude gets it as an extra directory with a prompt section about it.

/// A referenced design as Claude sees it in a request.
struct ReferenceFolder {
    var project: Project
    var dir: URL
    var pages: [String]
    var files: Int
    var systemName: String?
}

extension AppModel {
    /// The designs the composer's next request references: the open design's, or the ones picked on Home.
    var composerReferences: [Project] {
        let ids = project.map { $0.references ?? [] } ?? pendingReferences
        return ids.compactMap { id in projects.first { $0.id == id } }
    }

    func addReference(_ id: String) {
        guard id != project?.id, projects.contains(where: { $0.id == id }) else { return }
        guard var p = project else {
            if !pendingReferences.contains(id) { pendingReferences.append(id) }
            return
        }
        var refs = p.references ?? []
        guard !refs.contains(id) else { return }
        refs.append(id)
        p.references = refs
        let name = projects.first { $0.id == id }?.name ?? "a design"
        p.messages.append(ChatMessage(role: "note", text: "Referencing “\(name)”: Claude reads its latest version with every request.",
                                      at: Date().timeIntervalSince1970 * 1000))
        project = p
        if let i = projects.firstIndex(where: { $0.id == p.id }) { projects[i] = p; Store.save(p) }
    }

    func removeReference(_ id: String) {
        guard var p = project else { pendingReferences.removeAll { $0 == id }; return }
        p.references?.removeAll { $0 == id }
        if p.references?.isEmpty == true { p.references = nil }
        project = p
        if let i = projects.firstIndex(where: { $0.id == p.id }) { projects[i] = p; Store.save(p) }
    }

    /// Writes the latest version of each design `p` references into its own folder (refreshed every request).
    func referenceFolders(_ p: Project) -> [ReferenceFolder] {
        let fm = FileManager.default
        let root = Workspace.root.appendingPathComponent(p.id, isDirectory: true).appendingPathComponent("references", isDirectory: true)
        try? fm.removeItem(at: root)
        var out: [ReferenceFolder] = []
        for id in p.references ?? [] where id != p.id {
            guard let ref = projects.first(where: { $0.id == id }), let v = ref.versions.last else { continue }
            let slug = ref.name.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }
                .reduce(into: "") { s, c in if !(c == "-" && s.hasSuffix("-")) { s.append(c) } }
                .trimmingCharacters(in: CharacterSet(charactersIn: "-")).prefix(40)
            let dir = root.appendingPathComponent((slug.isEmpty ? "design" : String(slug)) + "-" + id.prefix(6), isDirectory: true)
            Workspace.export(v, to: dir) { systems.render($0, systemID: v.renderSystemID) }
            out.append(ReferenceFolder(project: ref, dir: dir, pages: Workspace.pages(of: v).map(\.name),
                                       files: v.files?.count ?? 0, systemName: systems.doc(v.renderSystemID)?.name))
        }
        return out
    }
}

extension Prompting {
    /// Tells Claude about the designs this one references and how to use them.
    static func referencesPrompt(_ refs: [ReferenceFolder]) -> String {
        var s = """
        ## Referenced designs
        The user linked other designs from their Design Studio library to this one. They are the source of truth for the brand and the content: this design is made for them (e.g. a flyer, document or deck about the product they show). Each folder holds the referenced design's latest version, read-only.
        """
        for r in refs {
            var line = "\n- “\(r.project.name)” (\(r.project.typeTitle.lowercased())) in \(r.dir.path)"
            if let sum = r.project.summary, !sum.isEmpty { line += ": \(sum)" }
            line += "\n  Pages: " + r.pages.joined(separator: ", ")
            if r.files > 0 { line += "; plus \(r.files) other file\(r.files == 1 ? "" : "s") (styles, images, CLAUDE.md)" }
            if let ds = r.systemName { line += "\n  Design system: \(ds) (its tokens are included in the pages' CSS)" }
            s += line
        }
        s += """

        How to use them:
        - Before designing, Read the referenced pages (and their CLAUDE.md if there is one) to learn the product: its name, what it does, its real copy, features, facts and tone.
        - Carry over its visual identity: the logo (copy the SVG markup), exact colours, fonts, type style, imagery and icon style, adapted to this design's format. Only diverge where the user asks you to.
        - Copy any image or asset you need into your working folder (Read + Write, or cp in the shell) and reference it with a relative path. Never link to the referenced folder, and never change it.
        - Use only facts the referenced design or the user gives you; mark anything else as a placeholder.
        """
        return s
    }
}

/// Picks another design from the library for the composer to reference.
struct ReferencePickerSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var candidates: [Project] {
        let taken = Set(model.composerReferences.map(\.id))
        let mine = model.project?.folderID
        return model.activeProjects.sorted { ($0.folderID == mine && mine != nil ? 0 : 1) < ($1.folderID == mine && mine != nil ? 0 : 1) }.filter { p in
            p.id != model.project?.id && !taken.contains(p.id) && !p.versions.isEmpty &&
            (query.isEmpty || p.name.localizedCaseInsensitiveContains(query) || (p.summary ?? "").localizedCaseInsensitiveContains(query))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Reference a design").font(.system(size: 15, weight: .semibold))
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(.tertiary)
                TextField("Search designs", text: $query).textFieldStyle(.plain).font(.system(size: 12.5))
            }
            .modifier(SheetField())
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                    ForEach(candidates) { p in
                        Button { model.addReference(p.id); dismiss() } label: { card(p) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(2)
                if candidates.isEmpty {
                    Text(query.isEmpty ? "No other designs yet." : "No design matches “\(query)”.")
                        .foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.top, 40)
                }
            }
            .frame(minHeight: 280)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 560, height: 520)
    }

    private func card(_ p: Project) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Group {
                if let v = p.versions.last {
                    ThumbnailView(html: model.thumbnailHTML(v, for: p), identity: model.thumbnailIdentity(v, for: p), deck: p.isDeck)
                } else {
                    ThumbnailPlaceholder()
                }
            }
            .aspectRatio(16 / 10, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(0.1)))
            HStack(spacing: 5) {
                ProjectIcon(project: p, size: 13).foregroundStyle(.secondary)
                Text(p.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
            }
        }
        .contentShape(Rectangle())
    }
}
