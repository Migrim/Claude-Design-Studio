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
    @State private var selecting = false
    @State private var selected: Set<String> = []
    @State private var confirmDelete: [Item] = []

    enum Tab: String, CaseIterable { case recent = "Recently viewed", designs = "Designs", systems = "Design Systems", archive = "Archive" }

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
            header
            ScrollView {
                if list.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "square.grid.2x2").font(.system(size: 30)).foregroundStyle(.quaternary)
                        Text(!query.isEmpty ? "Nothing matches “\(query)”"
                             : tab == .archive ? "No archived designs. Right-click a design and choose Archive to put it away."
                             : "Nothing here yet").foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity).padding(.top, 100)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 250, maximum: 360), spacing: 22, alignment: .top)],
                              alignment: .leading, spacing: 26) {
                        ForEach(list) { item in
                            LibraryCard(item: item, selecting: selecting, isSelected: selected.contains(item.id)) {
                                if selecting { toggle(item) } else { open(item) }
                            }
                            .contextMenu { contextMenu(for: item) }
                        }
                    }
                    .padding(.horizontal, 28).padding(.top, 6).padding(.bottom, 28)
                }
            }
            if selecting { selectionBar }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle("Library")
        .searchable(text: $query, placement: .toolbar, prompt: "Search")
        .onAppear { if model.page == .systems { tab = .systems } }
        .onChange(of: tab) { _, _ in selected = [] }
        .sheet(isPresented: $showNewSystem) { NewSystemSheet() }
        .confirmationDialog(confirmDelete.count == 1 ? "Delete “\(confirmDelete[0].name)”?" : "Delete \(confirmDelete.count) items?",
                            isPresented: Binding(get: { !confirmDelete.isEmpty }, set: { if !$0 { confirmDelete = [] } })) {
            Button("Move to Trash", role: .destructive) { deleteNow(confirmDelete) }
        } message: {
            Text("They go to the Trash. Designs that used a deleted design system show without its styles.")
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            HStack(spacing: 4) {
                ForEach(Tab.allCases, id: \.self) { t in
                    Button { tab = t } label: {
                        Text(t.rawValue)
                            .font(.system(size: 13, weight: tab == t ? .semibold : .medium))
                            .foregroundStyle(tab == t ? Color.primary : Color.secondary)
                            .padding(.horizontal, 14).padding(.vertical, 7)
                            .background(Capsule().fill(tab == t ? Color.primary.opacity(0.08) : .clear))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            Spacer(minLength: 12)
            PillButton(on: selecting) {
                selecting.toggle(); if !selecting { selected = [] }
            } label: { Text("Multi-select") }
            Menu {
                Picker("Type", selection: $typeFilter) {
                    Text("Any type").tag(Kind?.none)
                    Divider()
                    ForEach(Kind.allCases, id: \.self) { k in Label { Text(k.rawValue) } icon: { k.icon }.tag(Kind?.some(k)) }
                }
                .pickerStyle(.inline)
            } label: {
                PillLabel { HStack(spacing: 6) { Text(typeFilter?.rawValue ?? "Any type"); Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)) } }
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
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
                PillLabel(round: true) { Image(systemName: "ellipsis").rotationEffect(.degrees(90)) }
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        }
        .padding(.horizontal, 28).padding(.top, 18).padding(.bottom, 14)
    }

    private var selectionBar: some View {
        HStack(spacing: 12) {
            Text(selected.isEmpty ? "Select items" : "\(selected.count) selected").font(.system(size: 13, weight: .medium))
            Spacer()
            Button("Select All") { selected = Set(items.map(\.id)) }
            Button("Cancel") { selecting = false; selected = [] }
            let designs = items.filter { selected.contains($0.id) }.compactMap(\.project)
            Button(tab == .archive ? "Move Out of Archive" : "Archive") {
                for p in designs { model.setArchived(p.id, tab != .archive) }
                selected = []; selecting = false
            }
            .disabled(designs.isEmpty)
            Button("Delete…", role: .destructive) { confirmDelete = items.filter { selected.contains($0.id) } }
                .disabled(selected.isEmpty)
        }
        .controlSize(.regular)
        .padding(.horizontal, 28).padding(.vertical, 12)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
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
private struct PillLabel<Content: View>: View {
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
            .animation(.easeOut(duration: 0.15), value: hover)
            .animation(.easeOut(duration: 0.25), value: live)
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
                        ThumbnailView(html: model.thumbnailHTML(v, for: p), viewport: stage, alignment: p.isMotion ? .center : .top,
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
            .animation(.easeOut(duration: 0.15), value: hover)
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

// MARK: - New design system

struct NewSystemSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// Generate: Claude builds it from what you give it. Starter: a neutral, ready set of tokens, components and
    /// guidelines to edit by hand.
    enum Mode: String, CaseIterable { case generate = "Generate with Claude", starter = "Start from a template" }
    private enum Focus { case name, notes }

    @State private var name = ""
    @State private var notes = ""
    @State private var mode: Mode = .generate
    @State private var sources: [String] = []
    @State private var images: [URL] = []
    @FocusState private var focus: Focus?

    private var busy: Bool { mode == .generate && model.systemJob?.running == true }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 22) {
                Text("New Design System").font(.system(size: 15, weight: .semibold))

                HStack(spacing: 4) {
                    ForEach(Mode.allCases, id: \.self) { m in
                        ModeTab(title: m.rawValue, selected: mode == m) { mode = m }
                    }
                }
                .padding(3)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)))

                Field("Name") {
                    TextField("e.g. Acme Product UI", text: $name)
                        .textFieldStyle(.plain).font(.system(size: 12.5))
                        .focused($focus, equals: .name)
                        .modifier(SheetField(focused: focus == .name))
                        .onSubmit { if mode == .generate { focus = .notes } else { create() } }
                }

                // Both modes share one fixed-size area, so the sheet never resizes: only the contents cross-fade.
                ZStack(alignment: .topLeading) {
                    VStack(alignment: .leading, spacing: 22) {
                        Field("Describe it", optional: true) {
                        ZStack(alignment: .topLeading) {
                            TextEditor(text: $notes)
                                .font(.system(size: 12.5))
                                .scrollContentBackground(.hidden)
                                .focused($focus, equals: .notes)
                                .padding(.horizontal, 5).padding(.vertical, 6)
                            if notes.isEmpty {
                                Text("Brand, mood, fonts, colours…")
                                    .font(.system(size: 12.5)).foregroundStyle(.tertiary)
                                    .padding(.horizontal, 10).padding(.vertical, 7).allowsHitTesting(false)
                            }
                        }
                        .frame(height: 88)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.05)))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(focus == .notes ? Color.appAccent.opacity(0.7) : Color.primary.opacity(0.08), lineWidth: focus == .notes ? 1.5 : 1))
                    }
                    Field("Learn from", optional: true) {
                        SourcesEditor(sources: $sources)
                    }
                    Field("Logos & images", optional: true) {
                        ImageURLPicker(urls: $images)
                    }
                    }
                    .opacity(mode == .generate ? 1 : 0)
                    .allowsHitTesting(mode == .generate)

                    Text("Neutral tokens, components and guidelines, ready to edit.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                        .opacity(mode == .starter ? 1 : 0)
                }
                .animation(.easeInOut(duration: 0.18), value: mode)
            }
            .padding(24)

            Divider().opacity(0.5)

            HStack(spacing: 8) {
                if busy {
                    Label("Another design system is being generated.", systemImage: "hourglass")
                        .font(.system(size: 11.5)).foregroundStyle(.secondary)
                } else {
                    Text("* optional").font(.system(size: 11.5)).foregroundStyle(.tertiary)
                        .opacity(mode == .generate ? 1 : 0)
                        .animation(.easeInOut(duration: 0.18), value: mode)
                }
                Spacer()
                Button("Cancel") { dismiss() }
                    .buttonStyle(SheetButton(prominent: false)).keyboardShortcut(.cancelAction)
                Button { create() } label: {
                    if mode == .generate { Label("Generate", systemImage: "sparkles") } else { Text("Create") }
                }
                .buttonStyle(SheetButton(prominent: true)).keyboardShortcut(.defaultAction).disabled(busy)
            }
            .padding(.horizontal, 24).padding(.vertical, 16)
        }
        .frame(width: 500)
        .onAppear { focus = .name }
    }

    private func create() {
        let title = name.trimmingCharacters(in: .whitespaces).isEmpty ? "Untitled system" : name.trimmingCharacters(in: .whitespaces)
        let s = model.systems
        let id: String
        switch mode {
        case .starter: id = s.createStarter(name: title)
        case .generate:
            guard !busy else { return }
            id = s.create(name: title, notes: notes)
            for u in images { s.addAsset(id, from: u, description: "Brand image supplied by the user") }
            let refs = images.filter { $0.pathExtension.lowercased() != "svg" }
                .compactMap { u in (try? Data(contentsOf: u)).flatMap { AppModel.makeAttachment(data: $0, name: u.lastPathComponent) } }
            model.runSystemJob(systemID: id, request: "", isNew: true, sources: sources, images: refs)
        }
        model.openSystem(id)
        dismiss()
    }

    private struct ModeTab: View {
        var title: String
        var selected: Bool
        var action: () -> Void
        var body: some View {
            Button(action: action) {
                Text(title).font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? Color.primary : .secondary)
                    .frame(maxWidth: .infinity).frame(height: 28)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(selected ? Color.primary.opacity(0.10) : .clear))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

struct Field<Content: View>: View {
    var title: String
    var hint: String? = nil
    var optional = false
    @ViewBuilder var content: Content
    init(_ title: String, hint: String? = nil, optional: Bool = false, @ViewBuilder content: () -> Content) {
        self.title = title; self.hint = hint; self.optional = optional; self.content = content()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 12, weight: .semibold))
                if optional { Text("*").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary) }
            }
            content
            if let hint { Text(hint).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
    }
}

struct SourcesEditor: View {
    @Binding var sources: [String]
    @State private var entry = ""
    @State private var browsing = false
    @FocusState private var focused: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button { browsing = true } label: { GitHubLogo(size: 16).frame(width: 18) }
                    .buttonStyle(SheetButton(prominent: false))
                    .help("Browse your GitHub repositories")
                    .accessibilityLabel("Browse GitHub repositories")
                HStack(spacing: 7) {
                    Image(systemName: "link").font(.system(size: 11)).foregroundStyle(.tertiary)
                    TextField("Website, GitHub repo or folder", text: $entry)
                        .textFieldStyle(.plain).font(.system(size: 12.5))
                        .focused($focused)
                        .onSubmit(add)
                }
                .modifier(SheetField(focused: focused))
                Button("Add", action: add).buttonStyle(SheetButton(prominent: false))
                    .disabled(entry.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("Folder…") {
                    let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.allowsMultipleSelection = true
                    if p.runModal() == .OK { sources += p.urls.map(\.path) }
                }
                .buttonStyle(SheetButton(prominent: false))
            }
            .sheet(isPresented: $browsing) {
                GitHubImportSheet { repo in if !sources.contains(repo) { sources.append(repo) } }
            }
            ForEach(sources, id: \.self) { s in
                HStack(spacing: 8) {
                    Image(systemName: s.hasPrefix("/") ? "folder" : SiteCapture.isSite(s) ? "globe" : "chevron.left.forwardslash.chevron.right")
                        .font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 14)
                    Text(s).font(.system(size: 12, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button { sources.removeAll { $0 == s } } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.tertiary)
                        .help("Remove source").accessibilityLabel("Remove source")
                }
                .padding(.horizontal, 10).frame(height: 30)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
            }
        }
    }
    private func add() {
        let s = entry.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty, !sources.contains(s) else { return }
        sources.append(s); entry = ""
    }
}

struct ImageURLPicker: View {
    @Binding var urls: [URL]
    @State private var dropping = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !urls.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(urls, id: \.self) { u in
                            ZStack(alignment: .topTrailing) {
                                AssetThumb(url: u).frame(width: 64, height: 64)
                                Button { urls.removeAll { $0 == u } } label: { Image(systemName: "xmark.circle.fill") }
                                    .buttonStyle(.plain).foregroundStyle(.secondary).offset(x: 5, y: -5)
                            }
                        }
                    }.padding(.top, 6)
                }
            }
            Button { pick() } label: {
                Label("Add logos or images (or drop them here)", systemImage: "photo.badge.plus")
                    .font(.system(size: 12.5))
                    .frame(maxWidth: .infinity).frame(height: 40)
            }
            .buttonStyle(.plain)
            .foregroundStyle(dropping ? Color.appAccent : .secondary)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(dropping ? Color.appAccent.opacity(0.08) : Color.primary.opacity(0.03)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(dropping ? Color.appAccent : Color.primary.opacity(0.15), style: StrokeStyle(lineWidth: 1, dash: [4])))
            .onDrop(of: [.fileURL], isTargeted: $dropping) { providers in
                for p in providers {
                    _ = p.loadObject(ofClass: URL.self) { url, _ in if let url { Task { @MainActor in urls.append(url) } } }
                }
                return true
            }
        }
    }
    private func pick() {
        let p = NSOpenPanel(); p.allowsMultipleSelection = true
        p.allowedContentTypes = [.png, .jpeg, .gif, .webP, .svg]
        if p.runModal() == .OK { urls += p.urls }
    }
}

struct AssetThumb: View {
    var url: URL
    var body: some View {
        Group {
            if let img = NSImage(contentsOf: url) {
                Image(nsImage: img).resizable().scaledToFit().padding(6)
            } else {
                Image(systemName: ["woff2", "woff", "ttf", "otf"].contains(url.pathExtension.lowercased()) ? "textformat" : "doc")
                    .font(.system(size: 20)).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.1)))
    }
}

// MARK: - Editor

enum SystemTab: String, CaseIterable, Identifiable {
    case preview = "Preview", tokens = "Tokens", components = "Components", guidelines = "Guidelines", assets = "Assets", css = "CSS"
    var id: String { rawValue }
}

struct SystemEditorView: View {
    @Environment(AppModel.self) var model
    let systemID: String
    @State var tab: SystemTab = .preview
    @AppStorage("systemClaudePanel") var showClaude = true
    @State var confirmDelete = false

    var body: some View {
        let s = model.systems
        if let doc = s.doc(systemID) {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    Group {
                        switch tab {
                        case .preview: SystemPreviewTab(doc: doc)
                        case .tokens: TokensTab(systemID: systemID)
                        case .components: ComponentsTab(systemID: systemID)
                        case .guidelines: TextTab(systemID: systemID, keyPath: \.guidelines, mono: false,
                                                  placeholder: "Principles, rules, voice… Claude follows these for every design.")
                        case .assets: AssetsTab(systemID: systemID)
                        case .css: TextTab(systemID: systemID, keyPath: \.css, mono: true, placeholder: "tokens.css")
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if showClaude {
                        Divider()
                        ClaudeSystemPanel(systemID: systemID, open: { tab = $0 }).frame(width: 320)
                    }
                }
            }
            // The system's name is the window title; double-click it to rename.
            .navigationTitle(Binding(get: { doc.name }, set: { v in
                let name = v.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty { s.update(systemID) { $0.meta.name = name } }
            }))
            .toolbar { editorToolbar(doc: doc) }
            .confirmationDialog("Delete “\(doc.name)”?", isPresented: $confirmDelete) {
                Button("Move to Trash", role: .destructive) { s.delete(systemID); model.openSystems() }
            }
        }
    }
}

extension SystemEditorView {
    @ToolbarContentBuilder
    func editorToolbar(doc: DesignSystemDoc) -> some ToolbarContent {
        let s = model.systems
        let isDefault = s.defaultID == systemID
        ToolbarItem(placement: .navigation) {
            Button { model.openSystems() } label: { Label("All Design Systems", systemImage: "chevron.left") }
                .help("All design systems")
        }
        ToolbarItem(placement: .principal) {
            Picker("Section", selection: $tab) { ForEach(SystemTab.allCases) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented)
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Toggle(isOn: Binding(get: { isDefault }, set: { _ in s.defaultID = systemID })) {
                Label(isDefault ? "Default" : "Make Default", systemImage: isDefault ? "star.fill" : "star")
            }
            .help(isDefault ? "Used for new designs" : "Use this system for new designs")
            Menu {
                Menu("History") {
                    let h = s.history(systemID)
                    if h.isEmpty { Text("No earlier versions yet") }
                    ForEach(h) { e in
                        Button("\(e.date.formatted(date: .abbreviated, time: .shortened)): \(e.label)") { s.restore(systemID, entry: e) }
                    }
                }
                Button("Duplicate") { if let id = s.duplicate(systemID) { model.openSystem(id) } }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([doc.folder]) }
                Divider()
                Button("Delete…", role: .destructive) { confirmDelete = true }
            } label: { Label("More", systemImage: "ellipsis.circle") }
            .help("History, duplicate, delete")
            Toggle(isOn: $showClaude) { Label("Claude", systemImage: "sparkles") }
                .help("Edit with Claude")
        }
    }
}

// MARK: Preview tab

struct SystemPreviewTab: View {
    @Environment(AppModel.self) private var model
    let doc: DesignSystemDoc
    @State private var dark = false

    var body: some View {
        let html = StyleGuide.html(doc, tokens: CSSTokens.parse(doc.css), store: model.systems)
        ZStack(alignment: .topTrailing) {
            WebPreview(html: html, interactive: false, appearance: NSAppearance(named: dark ? .darkAqua : .aqua))
            Picker("", selection: $dark) {
                Image(systemName: "sun.max").tag(false)
                Image(systemName: "moon").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .padding(6)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
            .padding(14)
            .help("Preview light / dark mode")
        }
    }
}

// MARK: Tokens tab

struct TokensTab: View {
    @Environment(AppModel.self) private var model
    let systemID: String
    @State private var query = ""
    @State private var adding = false

    var body: some View {
        let css = model.systems.doc(systemID)?.css ?? ""
        let tokens = CSSTokens.parse(css).filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
        let hasDark = CSSTokens.hasDarkBlock(css)
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(.secondary)
                    TextField("Filter tokens", text: $query).textFieldStyle(.plain)
                }
                .font(.system(size: 12.5))
                .padding(.horizontal, 9).frame(width: 220, height: 28)
                .background(.background, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.primary.opacity(0.1)))
                Spacer()
                Text(hasDark ? "Light · Dark" : "Light only").font(.system(size: 11)).foregroundStyle(.secondary)
                Button { adding = true } label: { Label("Add Token", systemImage: "plus") }.controlSize(.small)
            }
            .padding(.horizontal, 20).padding(.vertical, 10)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 26, pinnedViews: []) {
                    if tokens.isEmpty {
                        Text(query.isEmpty ? "No tokens yet. Add one, or ask Claude to generate the system." : "No tokens match “\(query)”.")
                            .foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.top, 60)
                    }
                    ForEach(TokenCategory.allCases) { cat in
                        let items = tokens.filter { $0.category == cat }
                        if !items.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                Label(cat.rawValue, systemImage: cat.symbol)
                                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                                    .padding(.bottom, 6)
                                ForEach(items) { t in TokenRow(systemID: systemID, token: t, hasDark: hasDark) }
                            }
                        }
                    }
                }
                .padding(20)
                .frame(maxWidth: 900, alignment: .leading)
            }
        }
        .sheet(isPresented: $adding) { AddTokenSheet(systemID: systemID) }
    }
}

struct TokenRow: View {
    @Environment(AppModel.self) private var model
    let systemID: String
    let token: CSSToken
    let hasDark: Bool
    @State private var hover = false

    var body: some View {
        HStack(spacing: 12) {
            Text("--\(token.name)")
                .font(.system(size: 12, design: .monospaced))
                .lineLimit(1).truncationMode(.middle)
                .frame(width: 210, alignment: .leading)
                .textSelection(.enabled)
            TokenValueEditor(systemID: systemID, token: token, dark: false)
            if hasDark {
                TokenValueEditor(systemID: systemID, token: token, dark: true)
            }
            Button {
                model.systems.update(systemID) { $0.css = CSSTokens.remove($0.css, name: token.name) }
            } label: { Image(systemName: "minus.circle") }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .opacity(hover ? 1 : 0)
                .help("Delete token")
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(hover ? 0.04 : 0)))
        .onHover { hover = $0 }
    }
}

struct TokenValueEditor: View {
    @Environment(AppModel.self) private var model
    let systemID: String
    let token: CSSToken
    let dark: Bool

    static let googleFonts = ["Inter", "Geist", "Manrope", "DM Sans", "Plus Jakarta Sans", "Outfit", "Space Grotesk", "Sora",
                              "IBM Plex Sans", "Work Sans", "Poppins", "Montserrat", "Nunito", "Roboto", "Open Sans", "Lato",
                              "Source Sans 3", "Figtree", "Onest", "Instrument Sans", "Playfair Display", "Fraunces", "DM Serif Display",
                              "Lora", "Newsreader", "JetBrains Mono", "IBM Plex Mono", "Space Mono"]

    var body: some View {
        let value = (dark ? token.dark : token.light) ?? ""
        let binding = Binding<String>(get: { value }, set: { write($0) })
        HStack(spacing: 6) {
            if token.category == .colors {
                let color = CSSColor.parse(value)
                ColorPicker("", selection: Binding(
                    get: { Color(nsColor: color ?? .clear) },
                    set: { write(CSSColor.hex(NSColor($0))) }
                ), supportsOpacity: true)
                .labelsHidden()
                .frame(width: 34)
                .opacity(value.isEmpty && dark ? 0.35 : 1)
            }
            TextField(dark ? "same as light" : "value", text: binding)
                .textFieldStyle(.plain)
                .font(.system(size: 12, design: .monospaced))
                .padding(.horizontal, 7).frame(height: 24)
                .background(.background, in: RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.primary.opacity(0.1)))
            if token.isFontFamily && !dark {
                Menu {
                    ForEach(Self.googleFonts, id: \.self) { f in
                        Button(f) {
                            let fallback = f.contains("Mono") ? "ui-monospace, monospace" : (["Playfair Display", "Fraunces", "DM Serif Display", "Lora", "Newsreader"].contains(f) ? "Georgia, serif" : "system-ui, sans-serif")
                            model.systems.update(systemID) {
                                $0.css = CSSTokens.ensureGoogleFont($0.css, family: f)
                                $0.css = CSSTokens.set($0.css, name: token.name, value: "\"\(f)\", \(fallback)", dark: false)
                            }
                        }
                    }
                } label: { Image(systemName: "textformat") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help("Choose a Google Font")
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func write(_ v: String) {
        let clean = v.replacingOccurrences(of: ";", with: "").replacingOccurrences(of: "{", with: "").replacingOccurrences(of: "}", with: "")
        guard !clean.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        model.systems.update(systemID) { $0.css = CSSTokens.set($0.css, name: token.name, value: clean, dark: dark) }
    }
}

struct AddTokenSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let systemID: String
    @State private var name = ""
    @State private var value = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add Token").font(.system(size: 15, weight: .semibold))
            Field("Name", hint: "Without the leading --, e.g. color-accent or space-10") {
                TextField("color-accent", text: $name).textFieldStyle(.roundedBorder)
            }
            Field("Value") {
                TextField("#ff6a3d", text: $value).textFieldStyle(.roundedBorder)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add") {
                    let n = name.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "--", with: "").replacingOccurrences(of: " ", with: "-")
                    model.systems.update(systemID) { $0.css = CSSTokens.set($0.css, name: n, value: value, dark: false) }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || value.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20).frame(width: 380)
    }
}

// MARK: Components tab (markup + live preview)

struct ComponentsTab: View {
    @Environment(AppModel.self) private var model
    let systemID: String
    @State private var dark = false
    @AppStorage("componentsShowCode") private var showCode = false

    var body: some View {
        if let doc = model.systems.doc(systemID) {
            HStack(spacing: 0) {
                if showCode {
                    CodeEditor(text: Binding(get: { doc.components }, set: { v in model.systems.update(systemID) { $0.components = v } }))
                        .frame(minWidth: 320, maxWidth: .infinity)
                    Divider()
                }
                let page = "<!doctype html><html><head><meta charset=\"utf-8\"><style>body{padding:28px} section{margin-bottom:36px}</style></head><body>\(doc.components)</body></html>"
                let marks = model.systemMarks[systemID] ?? []
                ZStack(alignment: .topTrailing) {
                    WebPreview(html: model.systems.render(page, systemID: systemID), inspecting: model.markingComponents,
                               marks: marks.map(\.selector),
                               appearance: NSAppearance(named: dark ? .darkAqua : .aqua),
                               onPick: { sel in model.toggleMark(sel, systemID: systemID) })
                    HStack(spacing: 6) {
                        HeaderButton(symbol: "chevron.left.forwardslash.chevron.right", label: "Code", on: showCode,
                                     help: "Code") { showCode.toggle() }
                        HeaderButton(symbol: "cursorarrow.and.square.on.square.dashed", label: marks.isEmpty ? "Mark" : "Mark · \(marks.count)",
                                     on: model.markingComponents,
                                     help: "Select components") {
                            model.markingComponents.toggle()
                        }
                        Picker("", selection: $dark) { Image(systemName: "sun.max").tag(false); Image(systemName: "moon").tag(true) }
                            .pickerStyle(.segmented).labelsHidden().fixedSize()
                    }
                    .padding(6).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8)).padding(12)
                }
                .overlay(alignment: .bottom) {
                    if model.markingComponents {
                        Text(marks.isEmpty ? "Click components to mark them for Claude" : "\(marks.count) marked · describe the change in the Claude panel")
                            .font(.system(size: 12, weight: .medium))
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(.regularMaterial, in: Capsule())
                            .padding(.bottom, 16)
                    }
                }
                .frame(minWidth: 320, maxWidth: .infinity)
            }
        }
    }
}

// MARK: Text tabs (guidelines / CSS)

struct TextTab: View {
    @Environment(AppModel.self) private var model
    let systemID: String
    let keyPath: WritableKeyPath<DesignSystemDoc, String>
    let mono: Bool
    let placeholder: String

    var body: some View {
        if let doc = model.systems.doc(systemID) {
            let binding = Binding<String>(get: { doc[keyPath: keyPath] }, set: { v in model.systems.update(systemID) { $0[keyPath: keyPath] = v } })
            ZStack(alignment: .topLeading) {
                if mono {
                    CodeEditor(text: binding)
                } else {
                    TextEditor(text: binding)
                        .font(.system(size: 14))
                        .lineSpacing(3)
                        .scrollContentBackground(.hidden)
                        .padding(.horizontal, 28).padding(.vertical, 20)
                        .frame(maxWidth: 860, maxHeight: .infinity)
                        .frame(maxWidth: .infinity)
                }
                if doc[keyPath: keyPath].isEmpty {
                    Text(placeholder).foregroundStyle(.tertiary).padding(.horizontal, mono ? 18 : 34).padding(.vertical, 20).allowsHitTesting(false)
                }
            }
            .background(Color(nsColor: .textBackgroundColor))
        }
    }
}

struct CodeEditor: View {
    @Binding var text: String
    var body: some View {
        TextEditor(text: $text)
            .font(.system(size: 12, design: .monospaced))
            .autocorrectionDisabled()
            .scrollContentBackground(.hidden)
            .padding(12)
            .background(Color(nsColor: .textBackgroundColor))
    }
}

// MARK: Assets tab

struct AssetsTab: View {
    @Environment(AppModel.self) private var model
    let systemID: String
    @State private var dropping = false

    var body: some View {
        if let doc = model.systems.doc(systemID) {
            VStack(spacing: 0) {
                HStack {
                    Spacer()
                    Button { pick() } label: { Label("Add Files", systemImage: "plus") }.controlSize(.small)
                }
                .padding(.horizontal, 20).padding(.vertical, 10)
                Divider()
                ScrollView {
                    if doc.meta.assets.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "photo.on.rectangle.angled").font(.system(size: 30)).foregroundStyle(.quaternary)
                            Text("Drop logos, images or fonts here").foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity).padding(.top, 90)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 200, maximum: 260), spacing: 16, alignment: .top)], alignment: .leading, spacing: 16) {
                            ForEach(doc.meta.assets) { a in AssetCard(systemID: systemID, doc: doc, asset: a) }
                        }
                        .padding(20)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.appAccent, lineWidth: dropping ? 2 : 0).padding(6))
                .onDrop(of: [.fileURL], isTargeted: $dropping) { providers in
                    for p in providers {
                        _ = p.loadObject(ofClass: URL.self) { url, _ in
                            if let url { Task { @MainActor in model.systems.addAsset(systemID, from: url) } }
                        }
                    }
                    return true
                }
            }
        }
    }

    private func pick() {
        let p = NSOpenPanel(); p.allowsMultipleSelection = true
        p.allowedContentTypes = [.png, .jpeg, .gif, .webP, .svg, .font, UTType(filenameExtension: "woff2") ?? .data, UTType(filenameExtension: "woff") ?? .data]
        if p.runModal() == .OK { for u in p.urls { model.systems.addAsset(systemID, from: u) } }
    }
}

struct AssetCard: View {
    @Environment(AppModel.self) private var model
    let systemID: String
    let doc: DesignSystemDoc
    let asset: DSAsset
    @State private var hover = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topTrailing) {
                AssetThumb(url: model.systems.assetURL(doc, asset)).frame(height: 110)
                if hover {
                    Button { model.systems.removeAsset(systemID, file: asset.file) } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless).padding(6)
                        .background(.regularMaterial, in: Circle()).padding(6)
                        .help("Move to Trash")
                }
            }
            HStack(spacing: 4) {
                Text("assets/\(asset.file)").font(.system(size: 11, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                Button {
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString("assets/\(asset.file)", forType: .string)
                } label: { Image(systemName: "doc.on.doc").font(.system(size: 10)) }
                    .buttonStyle(.borderless).foregroundStyle(.secondary).help("Copy path")
            }
            TextField("Describe it (e.g. primary logo, light backgrounds)", text: Binding(
                get: { asset.description },
                set: { v in model.systems.update(systemID) { d in
                    if let i = d.meta.assets.firstIndex(where: { $0.file == asset.file }) { d.meta.assets[i].description = v }
                } }
            ), axis: .vertical)
            .textFieldStyle(.plain).font(.system(size: 11.5)).lineLimit(1...3)
            .foregroundStyle(.secondary)
        }
        .padding(10)
        .background(.background, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.1)))
        .onHover { hover = $0 }
    }
}

// MARK: - Edit with Claude panel

struct ClaudeSystemPanel: View {
    @Environment(AppModel.self) private var model
    let systemID: String
    var open: (SystemTab) -> Void = { _ in }
    @State private var request = ""
    @State private var sources: [String] = []
    @State private var images: [Attachment] = []
    @State private var showSources = false

    @FocusState private var requestFocused: Bool

    var body: some View {
        let job = model.systemJob?.systemID == systemID ? model.systemJob : nil
        let busyElsewhere = model.systemJob?.running == true && job == nil
        VStack(alignment: .leading, spacing: 0) {
            let chat = model.systems.doc(systemID)?.meta.chat ?? []
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        if chat.isEmpty && job == nil {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(["Make it warmer and more rounded", "Add tabs, toggle and modal components",
                                         "Use a serif display font for headings", "Tighten the spacing scale"], id: \.self) { s in
                                    Button(s) { request = s }.buttonStyle(PillButtonStyle())
                                }
                            }
                            .padding(.top, 4)
                        }
                        if !chat.isEmpty && job?.running != true {
                            HStack {
                                Spacer()
                                Button {
                                    model.systems.update(systemID) { $0.meta.chat = [] }
                                    if model.systemJob?.systemID == systemID { model.systemJob = nil }
                                } label: { Label("Clear chat", systemImage: "trash").font(.system(size: 11)) }
                                    .buttonStyle(.borderless).foregroundStyle(.tertiary)
                                    .help("Remove conversation")
                            }
                        }
                        ForEach(chat) { m in SystemChatRow(message: m, open: open) }
                        if let job { SystemJobProgress(job: job) }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: chat.count) { withAnimation { proxy.scrollTo("bottom") } }
                .onChange(of: (job?.text.count ?? 0) / 300 + (job?.activity.count ?? 0)) { proxy.scrollTo("bottom") }
                .onAppear { proxy.scrollTo("bottom") }
            }

            VStack(alignment: .leading, spacing: 8) {
                if showSources || !sources.isEmpty {
                    SourcesEditor(sources: $sources)
                }
                if let marks = model.systemMarks[systemID], !marks.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(Array(marks.enumerated()), id: \.element.selector) { i, m in
                                Chip(onRemove: { model.toggleMark(m, systemID: systemID) }) {
                                    Text("\(i + 1)").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                                        .frame(width: 16, height: 16).background(Circle().fill(Color.orange))
                                    Text(m.selector.split(separator: ">").last.map { $0.trimmingCharacters(in: .whitespaces) } ?? m.tag)
                                        .font(.system(size: 11, design: .monospaced)).lineLimit(1).frame(maxWidth: 120)
                                }
                                .help(m.selector)
                            }
                            Button("Clear") { model.systemMarks[systemID] = [] }
                                .buttonStyle(.borderless).font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                    }
                }
                if !images.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(images) { a in
                            Chip(onRemove: { images.removeAll { $0.id == a.id } }) {
                                if let img = a.thumbnail { Image(nsImage: img).resizable().scaledToFill().frame(width: 18, height: 18).clipShape(RoundedRectangle(cornerRadius: 3)) }
                                Text(a.name).lineLimit(1).frame(maxWidth: 80)
                            }
                        }
                    }
                }
                TextField((model.systemMarks[systemID] ?? []).isEmpty ? "Ask for a change…" : "What should change about the marked components?",
                          text: $request, axis: .vertical)
                    .textFieldStyle(.plain).font(.system(size: 14)).lineLimit(2...8)
                    .focused($requestFocused)
                    .shiftReturnNewline()
                    .onSubmit(send)
                HStack(spacing: 8) {
                    Button { pickImages() } label: { Image(systemName: "photo") }.buttonStyle(.borderless).help("Reference images")
                    Button { showSources.toggle() } label: { Image(systemName: "chevron.left.forwardslash.chevron.right") }
                        .buttonStyle(.borderless).foregroundStyle(showSources ? Color.appAccent : .secondary)
                        .help("Add repo or folder")
                    Spacer()
                    Menu {
                        Picker("Model", selection: Binding(get: { model.systemModel }, set: { model.systemModel = $0 })) { ForEach(modelOptions, id: \.id) { Text($0.label).tag($0.id) } }
                        Picker("Effort", selection: Binding(get: { model.systemEffort }, set: { model.systemEffort = $0 })) { ForEach(effortOptions, id: \.id) { Text($0.label).tag($0.id) } }
                    } label: {
                        Text(modelOptions.first { $0.id == model.systemModel }?.label ?? "").font(.system(size: 11.5))
                    }
                    .menuStyle(.borderlessButton).fixedSize().foregroundStyle(.secondary)
                    Button {
                        if job?.running == true { model.stopSystemJob() } else { send() }
                    } label: {
                        Image(systemName: job?.running == true ? "stop.fill" : "arrow.up")
                            .font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(canSend || job?.running == true ? Color.appAccent : Color.secondary.opacity(0.35)))
                    }
                    .buttonStyle(.plain)
                    .disabled(!(canSend || job?.running == true) || busyElsewhere)
                    .keyboardShortcut(.return, modifiers: .command)
                    .help(job?.running == true ? "Stop" : "Send (⌘↩)")
                    .accessibilityLabel(job?.running == true ? "Stop" : "Send")
                }
            }
            .promptBox(focused: requestFocused)
            .padding(10)
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var canSend: Bool {
        model.systemJob?.running != true && (!request.trimmingCharacters(in: .whitespaces).isEmpty || !sources.isEmpty || !images.isEmpty)
    }

    private func send() {
        guard canSend else { return }
        model.runSystemJob(systemID: systemID, request: request.trimmingCharacters(in: .whitespacesAndNewlines),
                           isNew: false, sources: sources, images: images, marks: model.systemMarks[systemID] ?? [])
        request = ""; sources = []; images = []; showSources = false
        model.systemMarks[systemID] = []; model.markingComponents = false
    }

    private func pickImages() {
        let p = NSOpenPanel(); p.allowsMultipleSelection = true; p.allowedContentTypes = [.png, .jpeg, .gif, .webP, .heic]
        if p.runModal() == .OK {
            for u in p.urls { if let d = try? Data(contentsOf: u), let a = AppModel.makeAttachment(data: d, name: u.lastPathComponent) { images.append(a) } }
        }
    }
}

/// One message in a design system's Claude chat.
struct SystemChatRow: View {
    let message: ChatMessage
    var open: (SystemTab) -> Void = { _ in }

    /// "tokens.css · 6 changes" → (Tokens tab, "Tokens", "6 changes"); a full rewrite says "rewritten".
    private func change(_ entry: String) -> (tab: SystemTab, name: String, detail: String)? {
        let parts = entry.components(separatedBy: " · ")
        let tab: SystemTab
        switch parts[0] {
        case "tokens.css": tab = .tokens
        case "components.html": tab = .components
        case "guidelines.md": tab = .guidelines
        default: return nil
        }
        return (tab, tab.rawValue, parts.count > 1 ? parts[1] : "rewritten")
    }

    var body: some View {
        if message.role == "user" {
            HStack {
                Spacer(minLength: 30)
                VStack(alignment: .trailing, spacing: 5) {
                    Text(message.text)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 11).padding(.vertical, 7)
                        .background(Color.appAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    ForEach(message.sources ?? [], id: \.self) { src in
                        Label(src, systemImage: src.hasPrefix("/") ? "folder" : "chevron.left.forwardslash.chevron.right")
                            .font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    if let n = message.attachments, n > 0 {
                        Label("\(n) image\(n == 1 ? "" : "s")", systemImage: "photo").font(.system(size: 10.5)).foregroundStyle(.secondary)
                    }
                }
            }
            .font(.system(size: 12.5))
        } else {
            VStack(alignment: .leading, spacing: 7) {
                Text(message.text)
                    .font(.system(size: 12.5))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                let changes = (message.files ?? []).compactMap(change)
                if !changes.isEmpty {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark").foregroundStyle(.green)
                        ForEach(Array(changes.enumerated()), id: \.offset) { i, c in
                            if i > 0 { Text("·").foregroundStyle(.tertiary) }
                            Button { open(c.tab) } label: {
                                (Text(c.name).foregroundStyle(Color.appAccent) + Text(" \(c.detail)").foregroundStyle(.secondary))
                            }
                            .buttonStyle(.plain).onHover { $0 ? NSCursor.pointingHand.push() : NSCursor.pop() }
                            .help("Open \(c.name)")
                        }
                    }
                    .font(.system(size: 11)).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Live, step-by-step view of what Claude is doing to a design system.
struct SystemJobProgress: View {
    @Environment(AppModel.self) private var model
    let job: AppModel.SystemJob

    enum StepState { case pending, active, done }

    /// Files being streamed: full rewrites show KB, targeted edits show a change count.
    private var fileProgress: [(name: String, detail: String, started: Bool, done: Bool)] {
        let order = ["tokens.css", "components.html", "guidelines.md"]
        var out: [(String, String, Bool, Bool)] = []
        for name in order {
            if let start = job.text.range(of: "<file name=\"\(name)\">") {
                let rest = job.text[start.upperBound...]
                let end = rest.range(of: "</file>")
                let kb = Double((end.map { rest[..<$0.lowerBound] } ?? rest).utf8.count) / 1024
                out.append((name, String(format: "%.1f KB", kb), true, end != nil))
                continue
            }
            let opened = job.text.components(separatedBy: "<edit file=\"\(name)\">").count - 1
            if opened > 0 {
                // Count edits for this file that have closed.
                var closed = 0
                for part in job.text.components(separatedBy: "<edit file=\"\(name)\">").dropFirst() where part.contains("</edit>") { closed += 1 }
                out.append((name, "\(opened) change\(opened == 1 ? "" : "s")", true, closed == opened))
                continue
            }
            out.append((name, "", false, false))
        }
        return out
    }

    var body: some View {
        if let err = job.error {
            VStack(alignment: .leading, spacing: 6) {
                Label(err, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12)).foregroundStyle(.red).textSelection(.enabled)
                if err.contains(ClaudeAuth.errorPrefix) {
                    ClaudeSignInRetry().padding(.leading, 22)
                } else {
                    Button { model.fixSystemJobError() } label: {
                        Label("Fix with Claude", systemImage: "sparkles").font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(.plain).foregroundStyle(Color.appAccent).padding(.leading, 22)
                    .onHover { $0 ? NSCursor.pointingHand.push() : NSCursor.pop() }
                    .disabled(model.systemJob?.running == true)
                }
            }
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        } else {
            let hasRepos = !job.sources.isEmpty
            let fetching = job.fetching != nil || (hasRepos && job.fetched.count < job.sources.count)
            let writing = job.phase == .writing
            let summary = DSPrompts.parseFiles(job.text).summary
            VStack(alignment: .leading, spacing: 10) {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    let s = Int(ctx.date.timeIntervalSince(job.startedAt))
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(job.isNew ? "Creating the design system" : "Updating the design system")
                            .font(.system(size: 12.5, weight: .semibold))
                            .lineLimit(1).truncationMode(.tail)
                        Spacer()
                        Text(String(format: "%d:%02d", s / 60, s % 60)).font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                        Button { model.stopSystemJob() } label: { Image(systemName: "stop.circle.fill").font(.system(size: 15)) }
                            .buttonStyle(.plain).foregroundStyle(.secondary).help("Stop")
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    if hasRepos {
                        ForEach(job.sources, id: \.self) { src in
                            let st: StepState = job.fetched.contains(src) ? .done : (job.fetching == src ? .active : .pending)
                            step(st, title: st == .done ? "Fetched \(src)" : "Fetching \(src)")
                        }
                        let studyState: StepState = writing ? .done : (fetching ? .pending : .active)
                        step(studyState, title: "Studying the code",
                             detail: job.filesRead > 0 ? "\(job.filesRead) file\(job.filesRead == 1 ? "" : "s") read" : nil)
                        if studyState == .active && !job.activity.isEmpty {
                            VStack(alignment: .leading, spacing: 2) {
                                ForEach(Array(job.activity.suffix(4).enumerated()), id: \.offset) { i, a in
                                    Text(a).font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(i == min(3, job.activity.count - 1) ? .secondary : .tertiary)
                                        .lineLimit(1).truncationMode(.middle)
                                }
                            }
                            .padding(.leading, 24)
                        }
                    } else {
                        step(writing ? .done : .active, title: "Thinking")
                    }
                    step(writing ? .active : .pending, title: "Writing the files")
                    if writing {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(fileProgress, id: \.name) { f in
                                let started = f.started
                                HStack(spacing: 6) {
                                    Image(systemName: f.done ? "checkmark.circle.fill" : (started ? "pencil.circle" : "circle.dotted"))
                                        .foregroundStyle(f.done ? Color.green : (started ? Color.appAccent : Color.secondary.opacity(0.5)))
                                        .font(.system(size: 11))
                                    Text(f.name).font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(started ? .primary : .tertiary)
                                        .lineLimit(1).truncationMode(.middle)
                                        .shimmer(started && !f.done, style: .ai)
                                    Spacer()
                                    if started { Text(f.detail).font(.system(size: 10.5).monospacedDigit()).foregroundStyle(.secondary).lineLimit(1).fixedSize() }
                                }
                            }
                        }
                        .padding(.leading, 24)
                    }
                }

                if writing && !summary.isEmpty {
                    Text(summary).font(.system(size: 12.5)).lineLimit(1).truncationMode(.tail)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.08)))
        }
    }

    @ViewBuilder
    private func step(_ state: StepState, title: String, detail: String? = nil) -> some View {
        HStack(spacing: 8) {
            Group {
                switch state {
                case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                case .active: ProgressView().controlSize(.mini)
                case .pending: Image(systemName: "circle").foregroundStyle(.tertiary)
                }
            }
            .font(.system(size: 12)).frame(width: 16)
            Text(title).font(.system(size: 12, weight: state == .active ? .medium : .regular))
                .foregroundStyle(state == .pending ? .tertiary : .primary)
                .lineLimit(1).truncationMode(.middle)
                .shimmer(state == .active)
            if let detail { Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).fixedSize() }
            Spacer(minLength: 0)
        }
    }
}
