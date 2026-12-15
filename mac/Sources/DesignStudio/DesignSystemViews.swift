import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// One window for everything you've made: Designs and Design Systems as tabs.
struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @State private var query = ""
    @State private var showNewSystem = false
    @State private var tab: Tab = .recent
    @State private var typeFilter: Kind? = nil
    @AppStorage("librarySort") private var sort = "recent"
    @AppStorage("libraryThumb") private var thumb = 250.0
    @State private var selecting = false
    @State private var selected: Set<String> = []
    @State private var confirmDelete: [Item] = []
    @State private var assetFolder: String?
    @State private var assetEditing: AssetLibraryView.EditTarget?

    enum Tab: String, CaseIterable { case recent = "Recently viewed", designs = "Designs", systems = "Design Systems", assets = "Assets", archive = "Archive" }

    /// What a library entry is (shown as a chip on its card).
    enum Kind: String, CaseIterable {
        case prototype = "Prototype", presentation = "Presentation", wireframe = "Wireframe", document = "Document", flyer = "Flyer", motion = "Motion", object3D = "3D object", shader = "Shader", system = "Design System"
        var symbol: String {
            switch self {
            case .prototype: DesignType.prototype.symbol; case .presentation: DesignType.presentation.symbol; case .wireframe: DesignType.wireframe.symbol
            case .document: DesignType.document.symbol; case .flyer: DesignType.flyer.symbol; case .motion: DesignType.motion.symbol; case .system: "slider.horizontal.3"
            case .object3D: DesignPreset.shader3D.symbol; case .shader: DesignPreset.shader.symbol
            }
        }
        @ViewBuilder var icon: some View {
            switch self {
            case .prototype: TypeIcon(type: .prototype, size: 15)
            case .presentation: TypeIcon(type: .presentation, size: 15)
            case .wireframe: TypeIcon(type: .wireframe, size: 15)
            case .document: TypeIcon(type: .document, size: 15)
            case .flyer: TypeIcon(type: .flyer, size: 15)
            case .motion: TypeIcon(type: .motion, size: 15)
            case .system: Image(systemName: "slider.horizontal.3")
            case .object3D, .shader: Image(systemName: symbol)
            }
        }
        @ViewBuilder var menuIcon: some View {
            if let type = DesignType.allCases.first(where: { Kind($0) == self }) { Image(nsImage: TypeIcons.nsImage(type, size: 15, color: .labelColor)) }
            else { icon }
        }
        init(_ project: Project) {
            switch project.ownKind {
            case .shader3D: self = .object3D
            case .shader: self = .shader
            default: self.init(project.type)
            }
        }
        init(_ t: DesignType) {
            switch t {
            case .prototype: self = .prototype; case .presentation: self = .presentation; case .wireframe: self = .wireframe
            case .document: self = .document; case .flyer: self = .flyer; case .motion: self = .motion
            }
        }
    }

    /// One card: a design or a design system.
    struct Item: Identifiable, Hashable {
        var id: String
        var name: String
        var date: Double
        var created: Double
        var kind: Kind
        var project: Project?
        var system: DesignSystemDoc?
    }

    /// Design systems store seconds, designs milliseconds: bring both to milliseconds.
    static func ms(_ v: Double) -> Double { v < 1e11 ? v * 1000 : v }

    private var items: [Item] {
        var out: [Item] = []
        if tab == .assets { return out }
        if tab != .systems {
            // Archived designs only show in the Archive tab.
            out += (tab == .archive ? model.archivedProjects : model.activeProjects).map { p in
                Item(id: "d-" + p.id, name: p.name, date: p.updatedAt, created: p.createdAt,
                     kind: Kind(p), project: p)
            }
        }
        if tab != .designs && tab != .archive {
            out += model.systems.systems.map { d in
                Item(id: "s-" + d.id, name: d.name, date: Self.ms(d.meta.updatedAt), created: Self.ms(d.meta.createdAt), kind: .system, system: d)
            }
        }
        if let typeFilter { out = out.filter { $0.kind == typeFilter } }
        if !query.isEmpty {
            out = out.filter { $0.name.localizedCaseInsensitiveContains(query)
                || ($0.project?.summary?.localizedCaseInsensitiveContains(query) ?? false) }
        }
        switch sort {
        case "name": out.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case "created": out.sort { $0.created > $1.created }
        default: out.sort { $0.date > $1.date }
        }
        return out
    }

    var body: some View {
        let list = items
        VStack(spacing: 0) {
            if tab == .assets {
                AssetLibraryView(query: query, folder: $assetFolder, editing: $assetEditing, selecting: $selecting, selection: $selected)
            } else {
            ScrollView {
                if list.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "square.grid.2x2").font(.system(size: 30)).foregroundStyle(.quaternary)
                        Text(!query.isEmpty ? "Nothing matches “\(query)”"
                             : tab == .archive ? "No archived designs. Right-click a design and choose Archive to put it away."
                             : tab == .systems ? "No design systems yet"
                             : "No designs yet").foregroundStyle(.secondary)
                        if query.isEmpty && tab != .archive {
                            if tab == .systems {
                                Button("New Design System…") { showNewSystem = true }
                            } else {
                                Button("New Design") { model.homeDraft = ""; model.goHome() }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity).padding(.top, 120)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: thumb, maximum: thumb * 1.45), spacing: 22, alignment: .top)],
                              alignment: .leading, spacing: 26) {
                        ForEach(list) { item in
                            LibraryCard(item: item, selecting: selecting, isSelected: selected.contains(item.id)) {
                                if selecting { toggle(item) } else { open(item) }
                            }
                            .marqueeItem(item.id)
                            .contextMenu { contextMenu(for: item) }
                        }
                    }
                    .marqueeSelect(selecting: $selecting, selection: $selected)
                    .padding(.horizontal, 28).padding(.top, 22).padding(.bottom, selecting ? 96 : 28)
                }
            }
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(alignment: .bottom) { if selecting && tab != .assets { selectionBar.transition(.move(edge: .bottom).combined(with: .opacity)) } }
        .motion(.snappy(duration: 0.25), value: selecting)
        .navigationTitle("")
        .toolbar {
            if #available(macOS 26.0, *) { ToolbarSpacer(.fixed, placement: .navigation) }
            ToolbarItem(placement: .navigation) { tabBar }.ownBackground()
            ToolbarItemGroup(placement: .primaryAction) { controls }
        }
        .searchable(text: $query, placement: .toolbar, prompt: "Search")
        .onAppear { if model.page == .systems { tab = .systems } else if model.page == .assets { tab = .assets } }
        .onChange(of: tab) { _, _ in selected = []; selecting = false }
        .sheet(isPresented: $showNewSystem) { NewSystemSheet() }
        .confirmationDialog(confirmDelete.count == 1 ? "Delete “\(confirmDelete[0].name)”?" : "Delete \(confirmDelete.count) items?",
                            isPresented: Binding(get: { !confirmDelete.isEmpty }, set: { if !$0 { confirmDelete = [] } })) {
            Button("Move to Trash", role: .destructive) { deleteNow(confirmDelete) }
        } message: {
            Text("They go to the Trash. Designs that used a deleted design system show without its styles.")
        }
    }

    // MARK: Header

    private var tabBar: some View {
        AccentSegmented(selection: $tab, items: Tab.allCases.map { ($0, $0.symbol, $0.rawValue) }, titled: true, titleSelectedOnly: true, selectedWidth: 158)
    }

    @ViewBuilder private var controls: some View {
        do {
        Button { selecting.toggle(); if !selecting { selected = [] } } label: {
            Label("Select", systemImage: selecting ? "checkmark.circle.fill" : "checkmark.circle").labelStyle(.titleAndIcon)
        }
        .help("Select several items")
        ThumbSizeButton()
        if tab == .assets {
            AssetHeaderControls(folder: $assetFolder, editing: $assetEditing)
        } else {
            Menu {
                Button { typeFilter = nil } label: {
                    if typeFilter == nil { Label("Any type", systemImage: "checkmark") } else { Text("Any type") }
                }
                Divider()
                ForEach(Kind.allCases, id: \.self) { k in
                    Button { typeFilter = k } label: {
                        Label { Text(k.rawValue) } icon: { if typeFilter == k { Image(systemName: "checkmark") } else { k.menuIcon } }
                    }
                }
            } label: {
                Label(typeFilter?.rawValue ?? "Any type", systemImage: "line.3.horizontal.decrease").labelStyle(.titleAndIcon)
            }
            .menuIndicator(.hidden)
            .help("Filter by type")
            Menu {
                Button("New Design") { model.homeDraft = ""; model.goHome() }
                Button("New Design System…") { showNewSystem = true }
                Divider()
                Picker("Sort by", selection: $sort) {
                    Text("Recently viewed").tag("recent")
                    Text("Date created").tag("created")
                    Text("Name").tag("name")
                }
            } label: {
                Label("More", systemImage: "ellipsis")
            }
            .menuIndicator(.hidden)
        }
        }
    }

    /// Floating glass buttons at the bottom while several items are selected.
    private var selectionBar: some View {
        let designs = items.filter { selected.contains($0.id) }.compactMap(\.project)
        return HStack(spacing: 8) {
            Text(selected.isEmpty ? "Select items" : "\(selected.count) selected")
                .font(.system(size: 13, weight: .medium)).padding(.horizontal, 16).frame(height: 36).glassPill()
            GlassPillButton(title: "Select All", symbol: "checkmark.circle") { selected = Set(items.map(\.id)) }
            GlassPillButton(title: tab == .archive ? "Unarchive" : "Archive", symbol: "archivebox") {
                for p in designs { model.setArchived(p.id, tab != .archive) }
                selected = []; selecting = false
            }
            .disabled(designs.isEmpty)
            GlassPillButton(title: "Delete", symbol: "trash", destructive: true) { confirmDelete = items.filter { selected.contains($0.id) } }
                .disabled(selected.isEmpty)
            GlassPillButton(title: "Cancel", symbol: "xmark") { selecting = false; selected = [] }
        }
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity)
    }

    // MARK: Actions

    private func toggle(_ item: Item) {
        if selected.contains(item.id) { selected.remove(item.id) } else { selected.insert(item.id) }
    }

    private func open(_ item: Item) {
        if let p = item.project { model.select(p.id) } else if let d = item.system { model.openSystem(d.id) }
    }

    @ViewBuilder private func contextMenu(for item: Item) -> some View {
        Button("Open") { open(item) }
        if let p = item.project {
            Button("Duplicate") { model.duplicate(p.id) }
            if p.isArchived { Button("Move Out of Archive") { model.setArchived(p.id, false) } }
            else { Button("Archive") { model.setArchived(p.id, true) } }
        }
        if let d = item.system {
            Button("Use for New Designs") { model.systems.defaultID = d.id }
            Button("Duplicate") { _ = model.systems.duplicate(d.id) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([d.folder]) }
        }
        Divider()
        Button("Delete…", role: .destructive) { confirmDelete = [item] }
    }

    private func deleteNow(_ list: [Item]) {
        for item in list {
            if let p = item.project { model.delete(p.id, undoManager: undoManager) }
            if let d = item.system { model.systems.delete(d.id) }
        }
        selected.subtract(list.map(\.id))
        confirmDelete = []
        if selected.isEmpty { selecting = false }
    }
}

/// Rounded pill used in the Library header.
struct PillLabel<Content: View>: View {
    var on = false
    var round = false
    @ViewBuilder var content: Content

    var body: some View {
        content
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, round ? 0 : 14)
            .frame(width: round ? 32 : nil, height: 32)
            .background(Capsule().fill(on ? Color.appAccent.opacity(0.14) : .clear))
            .overlay(Capsule().strokeBorder(on ? Color.appAccent.opacity(0.5) : Color.primary.opacity(0.14)))
            .foregroundStyle(on ? Color.appAccent : Color.primary)
            .contentShape(Capsule())
    }
}

private struct PillButton<Label: View>: View {
    var on: Bool
    var action: () -> Void
    @ViewBuilder var label: Label

    var body: some View {
        Button(action: action) { PillLabel(on: on) { label } }.buttonStyle(.plain)
    }
}

/// A Library card: big rounded preview, then the name, who made it, when, and what it is.
struct LibraryCard: View {
    @Environment(AppModel.self) private var model
    @State private var account = OneAuthAccount.shared
    let item: LibraryView.Item
    var selecting: Bool
    var isSelected: Bool
    var action: () -> Void
    @State private var hover = false
    /// The pointer has rested on the card long enough to start its live preview.
    @State private var live = false

    private var creator: String {
        account.user?.displayName ?? UserProfile.name
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 9) {
                preview
                    .aspectRatio(16 / 10, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(isSelected ? Color.appAccent : Color.primary.opacity(hover ? 0.16 : 0.08), lineWidth: isSelected ? 2.5 : 1))
                    .overlay(alignment: .topLeading) {
                        if selecting {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 20))
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(isSelected ? Color.white : Color.white, isSelected ? Color.appAccent : Color.black.opacity(0.35))
                                .shadow(color: .black.opacity(0.25), radius: 2)
                                .padding(10)
                        }
                    }
                    .overlay(alignment: .bottomTrailing) { chip.padding(10) }
                    .shadow(color: .black.opacity(hover ? 0.10 : 0), radius: 10, y: 4)
                    .offset(y: hover && !selecting ? -2 : 0)

                Text(item.name)
                    .font(.system(size: 14.5, weight: .medium))
                    .lineLimit(1).truncationMode(.tail)
                    .padding(.horizontal, 2)

                byline(truncate: true)
                    .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 2)
            }
            .contentShape(Rectangle())
            .motion(.easeOut(duration: 0.15), value: hover)
            .motion(.easeOut(duration: 0.25), value: live)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .task(id: hover) {   // rest on a card for a moment before its live preview starts (cancelled when the pointer leaves)
            if hover, !selecting {
                try? await Task.sleep(for: .milliseconds(350))
                if !Task.isCancelled { live = true }
            } else { live = false }
        }
    }

    private func byline(truncate: Bool) -> some View {
        HStack(spacing: 6) {
            AccountAvatar(user: account.user, size: 18)
            Group {
                if truncate { Text("Created by \(creator)").lineLimit(1).truncationMode(.tail) }
                else { Text("Created by \(creator)").fixedSize() }
            }
            Text("·")
            Text(Date(timeIntervalSince1970: item.date / 1000).formatted(.relative(presentation: .named)))
                .lineLimit(1).fixedSize()
        }
    }

    /// The type pill over the thumbnail: Liquid Glass on macOS 26, a frosted capsule before that.
    @ViewBuilder private var chip: some View {
        let label = Label { Text(item.kind.rawValue) } icon: { item.kind.icon }
            .font(.system(size: 11.5, weight: .medium))
            .labelStyle(.titleAndIcon)
            .lineLimit(1).fixedSize()
            .padding(.horizontal, 10).padding(.vertical, 5)
            .foregroundStyle(.primary)
        if #available(macOS 26.0, *) {
            label.glassEffect(.regular, in: Capsule())
        } else {
            label
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.1)))
                .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
        }
    }

    @ViewBuilder private var preview: some View {
        if let p = item.project {
            GeometryReader { g in
                ZStack(alignment: .topLeading) {
                    if let v = p.versions.last {
                        // A still image of the design (rendered in the background, placeholder until then).
                        // A motion piece is shown at its own stage shape: filling the card when that is close to the card's
                        // shape (16:9), otherwise whole on a dark backdrop, so it is always easy to see.
                        let stage = p.isMotion ? Motion.stageSize(of: v.html) : CGSize(width: 1280, height: 800)
                        let cover = !p.isMotion || abs((stage.width / stage.height) / (16.0 / 10.0) - 1) < 0.25
                        let backdrop: Color? = p.isMotion ? Color(red: 0.055, green: 0.055, blue: 0.063) : nil
                        ThumbnailView(html: model.thumbnailHTML(v, for: p), identity: model.thumbnailIdentity(v, for: p), viewport: stage, alignment: p.isMotion ? .center : .top,
                                      deck: p.isDeck, fill: cover, backdrop: backdrop)
                            .frame(width: g.size.width, height: g.size.height)
                            .allowsHitTesting(false)
                        // While hovered: the real page, faded in over the still once it has rendered (not for decks).
                        if live && !p.isDeck {
                            HoverLivePreview(html: p.isMotion ? Motion.wrap(model.render(v), mode: .player(native: true)) : model.render(v),
                                             viewport: stage, cover: cover, centered: p.isMotion, backdrop: backdrop)
                                .transition(.opacity)
                        }
                    } else {
                        let generating = model.isRunning(p.id)
                        LinearGradient(colors: [Color.appAccent.opacity(0.10), Color.appAccent.opacity(0.03)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                        VStack(spacing: 6) {
                            Image(systemName: "sparkles").font(.system(size: 20)).foregroundStyle(Color.appAccent.opacity(0.7))
                            Text(generating ? "Designing…" : "No design yet")
                                .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                                .shimmer(generating)
                        }
                        .frame(width: g.size.width, height: g.size.height)
                    }
                }
            }
        } else if let d = item.system {
            SystemThumbnail(doc: d, tokens: CSSTokens.parse(d.css))
        }
    }
}

/// A button the same height and style as the search field next to it.
struct FieldButton: View {
    var title: String
    var symbol: String
    var action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
                Text(title).font(.system(size: 12.5, weight: .medium))
            }
            .padding(.horizontal, 11)
            .frame(height: 28)
            .background(.background, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.primary.opacity(hover ? 0.2 : 0.1)))
            .contentShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

struct SystemsGalleryView: View {
    @Environment(AppModel.self) private var model
    var query: String
    @Binding var showNew: Bool
    @State private var deleting: DesignSystemDoc?

    var body: some View {
        let items = model.systems.systems.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
        VStack(spacing: 0) {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 230, maximum: 320), spacing: 18, alignment: .top)], alignment: .leading, spacing: 18) {
                    ForEach(items) { d in
                        SystemCard(doc: d)
                            .contextMenu {
                                Button("Open") { model.openSystem(d.id) }
                                Button("Use for New Designs") { model.systems.defaultID = d.id }
                                Button("Duplicate") { _ = model.systems.duplicate(d.id) }
                                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([d.folder]) }
                                Divider()
                                Button("Delete…", role: .destructive) { deleting = d }
                            }
                    }
                }
                .padding(24)
                .frame(maxWidth: 1200)
                .frame(maxWidth: .infinity)
            }
        }
        .confirmationDialog("Delete “\(deleting?.name ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Move to Trash", role: .destructive) { if let d = deleting { model.systems.delete(d.id) } }
        } message: {
            Text("The design system folder is moved to the Trash. Designs that used it will show without its styles.")
        }
    }
}

struct SystemCard: View {
    @Environment(AppModel.self) private var model
    let doc: DesignSystemDoc
    @State private var hover = false

    var body: some View {
        let tokens = CSSTokens.parse(doc.css)
        let font = tokens.first(where: \.isFontFamily)?.light?
            .split(separator: ",").first.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\"' ")) }
        let isDefault = model.systems.defaultID == doc.id
        Button { model.openSystem(doc.id) } label: {
            VStack(alignment: .leading, spacing: 0) {
                SystemThumbnail(doc: doc, tokens: tokens)
                    .frame(height: 140)
                    .clipped()
                Divider()
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(doc.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                        Spacer(minLength: 4)
                        if isDefault {
                            Image(systemName: "star.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(Color.appAccent)
                                .help("Default for new designs")
                        }
                    }
                    Text("\(tokens.count) tokens · \(doc.meta.assets.count) assets\(font.map { " · \($0)" } ?? "")")
                        .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(.background)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(hover ? 0.2 : 0.1)))
            .shadow(color: .black.opacity(hover ? 0.1 : 0.04), radius: hover ? 8 : 4, y: 2)
            .motion(.easeOut(duration: 0.15), value: hover)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// Brand card rendered *with* the design system: its colours as the background and its name in its default font.
struct SystemThumbnail: View {
    @Environment(AppModel.self) private var model
    let doc: DesignSystemDoc
    let tokens: [CSSToken]
    private let renderWidth: CGFloat = 420

    private static let variantWords = ["hover", "active", "pressed", "focus", "disabled", "subtle", "muted", "on-", "text", "bg",
                                       "background", "surface", "border", "shadow", "overlay", "ring"]

    /// Up to three brand colours (as var() references), most important first.
    private var brand: [CSSToken] {
        let colors = tokens.filter { $0.category == .colors && $0.light.flatMap(CSSColor.parse) != nil }
        let plain = colors.filter { t in !Self.variantWords.contains { t.name.lowercased().contains($0) } }
        var picked: [CSSToken] = []
        for key in ["primary", "brand", "accent", "secondary", "tertiary"] {
            for t in plain where t.name.lowercased().contains(key) && !picked.contains(t) { picked.append(t); break }
        }
        if picked.count < 3 {
            // Fill with the most saturated remaining colours.
            let rest = plain.filter { !picked.contains($0) }.sorted { sat($0) > sat($1) }
            picked += rest.filter { sat($0) > 0.25 }.prefix(3 - picked.count)
        }
        return Array(picked.prefix(3))
    }

    private func sat(_ t: CSSToken) -> CGFloat { t.light.flatMap(CSSColor.parse)?.usingColorSpace(.sRGB)?.saturationComponent ?? 0 }

    private var fontVar: String {
        let fams = tokens.filter(\.isFontFamily)
        let pick = fams.first { ["sans", "body", "base", "default", "ui"].contains(where: $0.name.lowercased().contains) }
            ?? fams.first { !$0.name.lowercased().contains("mono") } ?? fams.first
        return pick.map { "var(--\($0.name)), system-ui, sans-serif" } ?? "inherit"
    }


    /// The system's page background token (e.g. --color-bg / --background), if it has one.
    private var bgVar: String? {
        let colors = tokens.filter { $0.category == .colors }
        let isBg: (CSSToken) -> Bool = { t in
            let n = t.name.lowercased()
            return (n.hasSuffix("bg") || n.hasSuffix("background") || n.contains("bg-default") || n.contains("background-default"))
                && !["hover", "active", "muted", "subtle", "inverse", "overlay", "surface"].contains(where: n.contains)
        }
        return (colors.first(where: isBg) ?? colors.first { $0.name.lowercased().contains("surface") }).map { "var(--\($0.name))" }
    }

    /// The system's main text token (e.g. --color-text / --foreground), if it has one.
    private var fgVar: String? {
        tokens.first { t in
            let n = t.name.lowercased()
            return t.category == .colors && (n.hasSuffix("text") || n.hasSuffix("foreground") || n.hasSuffix("fg"))
                && !["muted", "subtle", "on-", "inverse", "disabled", "secondary"].contains(where: n.contains)
        }.map { "var(--\($0.name))" }
    }

    var body: some View {
        let swatches = (brand + tokens.filter { t in t.category == .colors && !brand.contains(t)
                && !["hover", "active", "pressed", "focus", "bg", "background", "surface", "border"].contains(where: t.name.lowercased().contains) })
            .prefix(7).map { "<i style=\"background:var(--\($0.name))\"></i>" }.joined()
        let name = doc.name.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
        let page = """
        <!doctype html><html><head><meta charset="utf-8"><style>
        html,body{margin:0;height:100%;overflow:hidden}
        .t{position:fixed;inset:0;\(bgVar.map { "background:\($0);" } ?? "")display:flex;align-items:flex-end;padding:22px 24px;box-sizing:border-box}
        .n{font-family:\(fontVar);font-size:40px;font-weight:600;letter-spacing:-.02em;line-height:1.05;\(fgVar.map { "color:\($0);" } ?? "")
           overflow:hidden;display:-webkit-box;-webkit-line-clamp:2;-webkit-box-orient:vertical}
        .sw{position:fixed;top:0;left:0;right:0;display:grid;grid-auto-flow:column;grid-auto-columns:1fr}
        .sw i{display:block;aspect-ratio:1/1}
        </style></head><body><div class="t"><div class="n">\(name)</div><div class="sw">\(swatches)</div></div></body></html>
        """
        GeometryReader { g in
            // Rendered at 420pt wide with the card's proportions (height rounded so resizing doesn't re-render constantly).
            let ratio = g.size.width > 0 ? g.size.height / g.size.width : 0.6
            let h = max(120, (renderWidth * ratio / 20).rounded() * 20)
            ThumbnailView(html: model.systems.render(page, systemID: doc.id),
                          viewport: CGSize(width: renderWidth, height: h), alignment: .center)
                .frame(width: g.size.width, height: g.size.height)
                .allowsHitTesting(false)
        }
    }
}


extension LibraryView.Tab {
    var symbol: String {
        switch self {
        case .recent: "clock"; case .designs: "square.grid.2x2"; case .systems: "swatchpalette"; case .assets: "photo.stack"; case .archive: "archivebox"
        }
    }
}

/// Liquid Glass capsule on macOS 26+, a frosted one before that: the look of every floating control.
struct GlassPill: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffect(.regular.interactive(), in: Capsule())
        } else {
            content.background(.regularMaterial, in: Capsule()).overlay(Capsule().strokeBorder(Color.primary.opacity(0.1)))
        }
    }
}

extension View { func glassPill() -> some View { modifier(GlassPill()) } }

struct GlassPillButton: View {
    var title: String
    var symbol: String
    var destructive = false
    var action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol).labelStyle(.titleAndIcon)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(destructive ? Color.red : Color.primary)
                .padding(.horizontal, 16).frame(height: 36)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassPill()
        .opacity(enabled ? 1 : 0.45)
    }
}

// MARK: - Drag-to-select and thumbnail size

private struct MarqueeFramesKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) { value.merge(nextValue()) { $1 } }
}

extension View {
    /// Registers this card's frame so a drag-selection can hit it.
    func marqueeItem(_ id: String) -> some View {
        background(GeometryReader { g in Color.clear.preference(key: MarqueeFramesKey.self, value: [id: g.frame(in: .named("marquee"))]) })
    }
    /// Hold and drag on the grid to rubber-band select cards (turns selection mode on).
    func marqueeSelect(selecting: Binding<Bool>, selection: Binding<Set<String>>) -> some View {
        modifier(MarqueeSelect(selecting: selecting, selection: selection))
    }
}

/// Finds the content's own spot in AppKit, to scroll the enclosing scroll view while a drag-selection reaches its edge.
private struct MarqueeAnchor: NSViewRepresentable {
    @Binding var view: NSView?
    func makeNSView(context: Context) -> NSView { let v = NSView(); DispatchQueue.main.async { view = v }; return v }
    func updateNSView(_ v: NSView, context: Context) {}
}

private struct MarqueeSelect: ViewModifier {
    @Binding var selecting: Bool
    @Binding var selection: Set<String>
    @State private var frames: [String: CGRect] = [:]
    @State private var rect: CGRect?
    @State private var base: Set<String> = []
    @State private var start: CGPoint?
    @State private var anchor: NSView?
    @State private var ticker: Timer?

    func body(content: Content) -> some View {
        content
            .coordinateSpace(name: "marquee")
            .background { MarqueeAnchor(view: $anchor) }
            .onPreferenceChange(MarqueeFramesKey.self) { frames = $0 }
            .overlay {
                if let r = rect {
                    RoundedRectangle(cornerRadius: 4).fill(Color.appAccent.opacity(0.12))
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.appAccent.opacity(0.7), lineWidth: 1))
                        .frame(width: r.width, height: r.height).position(x: r.midX, y: r.midY)
                        .allowsHitTesting(false)
                }
            }
            .simultaneousGesture(DragGesture(minimumDistance: 6, coordinateSpace: .named("marquee"))
                .onChanged { v in
                    if start == nil {
                        start = v.startLocation
                        base = NSEvent.modifierFlags.contains(.shift) ? selection : []
                        ticker = Timer.scheduledTimer(withTimeInterval: 1 / 60, repeats: true) { _ in MainActor.assumeIsolated { tick() } }
                    }
                    update(to: v.location)
                }
                .onEnded { _ in
                    ticker?.invalidate(); ticker = nil
                    start = nil; rect = nil
                })
            .onDisappear { ticker?.invalidate(); ticker = nil }
    }

    private func update(to p: CGPoint) {
        guard let s = start else { return }
        let r = CGRect(x: min(s.x, p.x), y: min(s.y, p.y), width: abs(p.x - s.x), height: abs(p.y - s.y))
        rect = r
        if !selecting { selecting = true }
        selection = base.union(frames.filter { $0.value.intersects(r) }.keys)
    }

    /// While the pointer is held near the top or bottom edge, scrolls that way and grows the box with it.
    private func tick() {
        guard start != nil, let anchor, let window = anchor.window, let clip = anchor.enclosingScrollView?.contentView,
              let doc = clip.documentView else { return }
        let inClip = clip.convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
        let h = clip.bounds.height, edge: CGFloat = 48
        let top = clip.isFlipped ? inClip.y - clip.bounds.minY : clip.bounds.maxY - inClip.y   // distance below the visible top
        var dy: CGFloat = 0
        if top < edge { dy = -(edge - top) / edge * 18 } else if top > h - edge { dy = (top - (h - edge)) / edge * 18 }
        if dy != 0 {
            let maxY = max(0, doc.bounds.height - h)
            let step = clip.isFlipped ? dy : -dy
            let y = min(max(clip.bounds.origin.y + step, 0), maxY)
            clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: y))
            anchor.enclosingScrollView?.reflectScrolledClipView(clip)
        }
        let local = anchor.convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
        update(to: CGPoint(x: local.x, y: anchor.isFlipped ? local.y : anchor.bounds.height - local.y))
    }
}

/// Toolbar button with a slider for the thumbnail size.
struct ThumbSizeButton: View {
    @AppStorage("libraryThumb") private var thumb = 250.0
    @State private var open = false
    var body: some View {
        Button { open.toggle() } label: { Label("Size", systemImage: "square.grid.2x2") }
            .help("Thumbnail size")
            .popover(isPresented: $open) {
                HStack(spacing: 8) {
                    Image(systemName: "square.grid.3x3").foregroundStyle(.secondary)
                    Slider(value: $thumb, in: 140...480).frame(width: 160)
                    Image(systemName: "square.grid.2x2").foregroundStyle(.secondary)
                }.padding(14)
            }
    }
}
