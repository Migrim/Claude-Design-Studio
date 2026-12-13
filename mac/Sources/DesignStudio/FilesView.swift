import SwiftUI
import AppKit

/// File tree for the open design: its files as Claude works on them (the pages of the version on screen),
/// its version history and the design system it uses.
struct FilesView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("filesVersionsOpen") private var versionsOpen = false
    @State private var filesOpen = true
    @State private var systemOpen = true
    @State private var assetsOpen = false
    @AppStorage("filesOfflineOpen") private var offlineOpen = false
    @State private var openFolders: Set<String> = []

    var body: some View {
        if let p = model.project {
            let ds = model.systems.doc(model.systemID(for: p))
            let i = model.viewing
            let v = model.currentVersion
            let pages = Workspace.pages(of: v)
            // What this version changed compared with the one before it (like git's A/M).
            let prev = i.flatMap { $0 > 0 ? p.versions[safe: $0 - 1] : nil }
            let changed = Set(v.map { Workspace.changedPages(from: prev, to: $0) } ?? [])
            let prevNames = Set(Workspace.pages(of: prev).map(\.name))
            let live = model.isGeneratingHere ? Set(model.filesTouched) : []
            let offlineSources = OfflineBundle.sources(in: v?.files ?? [])
            List {
                // Root
                Button { if model.confirmLeaveCode() { model.openFile = nil } } label: { FileRow(name: "\(p.name)", icon: "folder.fill", tint: .accentColor, bold: true) }
                    .buttonStyle(.plain)
                    .help("Design")
                    .contextMenu {
                        Button("Show Working Folder in Finder") { revealWorkspace(p, v) }.disabled(v == nil || model.isGeneratingHere)
                        Button("Show Design File in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Store.url(p.id)]) }
                    }

                DisclosureGroup(isExpanded: $filesOpen) {
                    if pages.isEmpty {
                        Text(model.isGeneratingHere ? "Claude is creating the files…" : "No files yet")
                            .font(.system(size: 12)).foregroundStyle(.tertiary)
                    }
                    ForEach(pages, id: \.name) { pg in
                        let current = model.openFile?.editPath == pg.name
                        let mark = model.hasDraft(pg.name) ? "✎" : live.contains(pg.name) ? "●" : !changed.contains(pg.name) || prev == nil ? nil : prevNames.contains(pg.name) ? "M" : "A"
                        Button { model.openCode(pg.name) } label: {
                            FileRow(name: pg.name, icon: "doc.text", tint: .orange,
                                    detail: "\(pg.title) · \(Self.size(pg.html))", selected: current, badge: mark)
                        }
                        .buttonStyle(.plain)
                        .help(mark == "✎" ? "Unsaved edits" : mark == "M" ? "Changed in this version" : mark == "A" ? "Added in this version" : mark == "●" ? "Claude is changing this file" : pg.name)
                        .contextMenu {
                            Button("Show Design") { if model.confirmLeaveCode() { model.openPage(pg.name) } }
                            Divider()
                            Button("Open in Browser") { if model.confirmLeaveCode() { model.openPage(pg.name); model.openInBrowser() } }
                            Button("Show in Finder") { revealWorkspace(p, v, file: pg.name) }.disabled(model.isGeneratingHere)
                        }
                    }
                    // Every other file of the version: stylesheets, scripts, assets, CLAUDE.md.
                    FolderTree(files: v?.files ?? [], prefix: "", open: $openFolders) { f in
                        let mark = model.hasDraft(f.path) ? "✎" : live.contains(f.path) ? "●" : !changed.contains(f.path) || prev == nil ? nil
                            : (prev?.files ?? []).contains(where: { $0.path == f.path }) ? "M" : "A"
                        let image = f.text == nil && NSImage(data: f.bytes) != nil
                        Button {
                            if f.text != nil { model.openCode(f.path) } else {
                                model.openFile = AppModel.OpenFile(name: f.path, text: image ? nil : "Binary file · \(Self.size(f.size))",
                                                                   imageURL: nil, imageData: image ? f.bytes : nil, systemID: nil, tab: nil)
                            }
                        } label: {
                            FileRow(name: (f.path as NSString).lastPathComponent, icon: Self.icon(f.path), tint: f.path == "CLAUDE.md" ? Color.appAccent : .secondary,
                                    detail: f.path == "CLAUDE.md" ? "memory · \(Self.size(f.size))" : Self.size(f.size),
                                    selected: model.openFile?.name == f.path, badge: mark)
                        }
                        .buttonStyle(.plain)
                        .help(f.path == "CLAUDE.md" ? "CLAUDE.md" : f.path)
                        .contextMenu {
                            Button("Show in Finder") { revealWorkspace(p, v, file: f.path) }.disabled(model.isGeneratingHere)
                            if let s = offlineSources.first(where: { $0.path == f.path }) {
                                Divider()
                                Button("Replace with File…") { model.offlineReplace(s) }.disabled(model.isGeneratingHere)
                                Button("Put Back Online") { model.offlinePutOnline(s) }.disabled(model.isGeneratingHere)
                                Button("Copy Address") { model.offlineCopyAddress(s) }
                            }
                        }
                    }
                } label: {
                    let count = pages.count + (v?.files?.count ?? 0)
                    FileRow(name: "files", icon: "folder", tint: .secondary,
                            detail: v.map { _ in "version \(model.currentVersionNumber) · \(count) file\(count == 1 ? "" : "s")" } ?? "")
                }

                if let v {
                    let online = OfflineBundle.online(pages: pages, files: v.files ?? []).count
                    let saved = offlineSources.count
                    DisclosureGroup(isExpanded: $offlineOpen) {
                        OfflineSection(version: v)
                    } label: {
                        HStack(spacing: 6) {
                            FileRow(name: online == 0 ? "Offline resources" : saved == 0 ? "Online resources" : "Online / offline resources",
                                    icon: online == 0 ? "wifi.slash" : "wifi", tint: online == 0 ? .green : .orange,
                                    detail: OfflineActivity.shared.text ?? [online > 0 ? "\(online) online" : nil, saved > 0 ? "\(saved) offline" : nil].compactMap { $0 }.joined(separator: " · "))
                            if OfflineActivity.shared.text != nil { ProgressView().controlSize(.small) }
                        }
                    }
                }

                DisclosureGroup(isExpanded: $versionsOpen) {
                    if p.versions.isEmpty {
                        Text("No versions yet").font(.system(size: 12)).foregroundStyle(.tertiary)
                    }
                    ForEach(Array(p.versions.enumerated()).reversed(), id: \.offset) { i, v in
                        let current = model.viewing == i && model.openFile == nil
                        Button { if model.confirmLeaveCode() { model.show(version: i) } } label: {
                            FileRow(name: "Version \(p.number(at: i))", icon: "clock.arrow.circlepath", tint: .secondary,
                                    detail: v.prompt, selected: current)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("Show") { if model.confirmLeaveCode() { model.show(version: i) } }
                            Divider()
                            Button("Open in Browser") { model.show(version: i); model.openInBrowser() }
                            Button("Export…") { model.show(version: i); model.exportHTML() }
                        }
                    }
                } label: {
                    FileRow(name: "versions", icon: "folder", tint: .secondary, detail: "\(p.versions.count)")
                }

                if let ds {
                    DisclosureGroup(isExpanded: $systemOpen) {
                        fileButton("tokens.css", icon: "paintbrush", tint: .blue, text: ds.css, ds: ds, tab: .css)
                        fileButton("components.html", icon: "square.grid.2x2", tint: .purple, text: ds.components, ds: ds, tab: .components)
                        fileButton("guidelines.md", icon: "text.alignleft", tint: .green, text: ds.guidelines, ds: ds, tab: .guidelines)
                        DisclosureGroup(isExpanded: $assetsOpen) {
                            if ds.meta.assets.isEmpty {
                                Text("No assets").font(.system(size: 12)).foregroundStyle(.tertiary)
                            }
                            ForEach(ds.meta.assets) { a in
                                let url = model.systems.assetURL(ds, a)
                                Button {
                                    model.openFile = AppModel.OpenFile(name: "assets/\(a.file)",
                                                                       text: a.isImage ? nil : "Font file · reference it as assets/\(a.file)",
                                                                       imageURL: a.isImage ? url : nil, systemID: ds.id, tab: .assets)
                                } label: {
                                    FileRow(name: a.file, icon: a.isFont ? "textformat" : "photo", tint: .pink,
                                            selected: model.openFile?.name == "assets/\(a.file)")
                                }
                                .buttonStyle(.plain)
                                .contextMenu { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) } }
                            }
                        } label: {
                            FileRow(name: "assets", icon: "folder", tint: .secondary, detail: "\(ds.meta.assets.count)")
                        }
                    } label: {
                        FileRow(name: "design-system", icon: "swatchpalette", tint: .secondary, detail: ds.name)
                    }
                    .contextMenu {
                        Button("Open in Design System Editor") { model.openSystem(ds.id) }
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([ds.folder]) }
                    }
                } else {
                    FileRow(name: "No design system", icon: "swatchpalette", tint: .secondary, dimmed: true)
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .background(Color(nsColor: .controlBackgroundColor))
        }
    }

    /// Puts the version on screen into its working folder (the files Claude edits) and reveals it.
    private func revealWorkspace(_ p: Project, _ v: DesignVersion?, file: String? = nil) {
        guard let v else { return }
        let dir = Workspace.dir(design: p.id, lane: v.lane ?? "main")
        try? Workspace.prepare(dir, for: v)
        let target = file.map { dir.appendingPathComponent($0) } ?? dir
        NSWorkspace.shared.activateFileViewerSelecting([target])
    }

    static func size(_ html: String) -> String { size(html.utf8.count) }
    static func size(_ b: Int) -> String {
        b >= 1_000_000 ? String(format: "%.1f MB", Double(b) / 1_000_000) : b >= 1024 ? String(format: "%.1f KB", Double(b) / 1024) : "\(b) B"
    }

    static func icon(_ path: String) -> String {
        switch (path as NSString).pathExtension.lowercased() {
        case "css", "scss": return "paintbrush"
        case "js", "mjs", "ts", "json": return "curlybraces"
        case "md", "txt": return "text.alignleft"
        case "png", "jpg", "jpeg", "gif", "webp", "svg", "avif": return "photo"
        case "woff", "woff2", "ttf", "otf": return "textformat"
        default: return "doc"
        }
    }

    private func fileButton(_ name: String, icon: String, tint: Color, text: String, ds: DesignSystemDoc, tab: SystemTab) -> some View {
        Button {
            model.openFile = AppModel.OpenFile(name: name, text: text, imageURL: nil, systemID: ds.id, tab: tab)
        } label: {
            FileRow(name: name, icon: icon, tint: tint, detail: "\(text.utf8.count / 1024) KB", selected: model.openFile?.name == name)
        }
        .buttonStyle(.plain)
    }
}

struct FileRow: View {
    var name: String
    var icon: String
    var tint: Color
    var detail: String? = nil
    var bold = false
    var selected = false
    var dimmed = false
    var badge: String? = nil   // "M" changed, "A" added, "●" being changed

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: icon).font(.system(size: 12)).foregroundStyle(tint).frame(width: 16)
            Text(name)
                .font(.system(size: 12.5, weight: bold || selected ? .semibold : .regular, design: name.contains(".") ? .monospaced : .default))
                .lineLimit(1).truncationMode(.middle)
            if let detail, !detail.isEmpty {
                Text(detail).font(.system(size: 11)).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.tail)
            }
            Spacer(minLength: 0)
            if let badge {
                Text(badge)
                    .font(.system(size: badge == "●" ? 8 : 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(badge == "A" ? Color.green : badge == "✎" ? Color.yellow : badge == "●" ? Color.appAccent : Color.orange)
            }
        }
        .foregroundStyle(dimmed ? .tertiary : .primary)
        .padding(.vertical, 2).padding(.horizontal, 4)
        .background(RoundedRectangle(cornerRadius: 5).fill(selected ? Color.appAccent.opacity(0.15) : .clear))
        .contentShape(Rectangle())
    }
}

/// Shows a non-design file (CSS, Markdown, component markup, image) in place of the canvas.
struct FileViewer: View {
    @Environment(AppModel.self) private var model
    let file: AppModel.OpenFile

    var body: some View {
        if file.editPath != nil { CodeEditorView(file: file) } else { plain }
    }

    private var plain: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "doc.text").foregroundStyle(.secondary)
                Text(file.name).font(.system(size: 12.5, weight: .medium, design: .monospaced)).lineLimit(1)
                Spacer()
                if let id = file.systemID {
                    Button("Edit in Design System") { model.openSystem(id) }.controlSize(.small)
                }
                Button { model.openFile = nil } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless).help("Show design").accessibilityLabel("Show design")
            }
            .padding(.horizontal, 14).frame(height: 38)
            Divider()
            if let img = file.imageData.flatMap(NSImage.init(data:)) ?? file.imageURL.flatMap(NSImage.init(contentsOf:)) {
                Image(nsImage: img).resizable().scaledToFit().padding(40)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(DotGrid())
            } else {
                ScrollView([.vertical, .horizontal]) {
                    Text(file.text ?? "")
                        .font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .padding(16)
                }
                .background(Color(nsColor: .textBackgroundColor))
            }
        }
    }
}


/// The files of a design as folders that open and close (a folder holding only one folder shows as "assets/offline").
struct FolderTree<Row: View>: View {
    let files: [DesignFile]
    let prefix: String
    @Binding var open: Set<String>
    @ViewBuilder let row: (DesignFile) -> Row

    private func rest(_ f: DesignFile) -> Substring { f.path.dropFirst(prefix.count) }

    var body: some View {
        let mine = files.filter { $0.path.hasPrefix(prefix) }
        ForEach(mine.filter { !rest($0).contains("/") }, id: \.path) { row($0) }
        ForEach(Set(mine.compactMap { f in rest(f).firstIndex(of: "/").map { String(rest(f)[..<$0]) } }).sorted(), id: \.self) { name in
            let path = folderPath(name, in: mine)
            let inside = mine.filter { $0.path.hasPrefix(path) }
            DisclosureGroup(isExpanded: Binding(get: { open.contains(path) }, set: { if $0 { open.insert(path) } else { open.remove(path) } })) {
                FolderTree(files: inside, prefix: path, open: $open, row: row)
            } label: {
                FileRow(name: String(path.dropFirst(prefix.count).dropLast()), icon: "folder", tint: .secondary,
                        detail: "\(inside.count) file\(inside.count == 1 ? "" : "s") · \(FilesView.size(inside.reduce(0) { $0 + $1.size }))")
            }
        }
    }

    /// "assets/" → "assets/offline/" while the folder holds nothing but one folder.
    private func folderPath(_ name: String, in mine: [DesignFile]) -> String {
        var path = prefix + name + "/"
        while true {
            let inside = mine.filter { $0.path.hasPrefix(path) }
            let next = Set(inside.compactMap { f -> String? in
                let r = f.path.dropFirst(path.count)
                return r.firstIndex(of: "/").map { String(r[..<$0]) }
            })
            if inside.contains(where: { !$0.path.dropFirst(path.count).contains("/") }) || next.count != 1 { return path }
            path += next.first! + "/"
        }
    }
}
