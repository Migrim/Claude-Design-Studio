import SwiftUI
import UniformTypeIdentifiers

// MARK: - Root

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @State private var columns: NavigationSplitViewVisibility = .all

    var body: some View {
        Group {
            if model.project != nil {
                // Chat is its own column, so the toolbar gets a section (and separator) per column.
                NavigationSplitView(columnVisibility: $columns) {
                    sidebar
                } content: {
                    ChatColumn()
                        .navigationSplitViewColumnWidth(min: 300, ideal: 360, max: 560)
                } detail: {
                    CanvasColumn().overlay { remoteCover }
                }
            } else {
                NavigationSplitView(columnVisibility: $columns) {
                    sidebar
                } detail: {
                    detail.overlay { remoteCover }
                }
            }
        }
        .frame(minWidth: 980, minHeight: 620)
        // The animation lives inside the overlay so it only animates the toast. On the root it also animated the
        // split-view swap (3 → 2 columns) when the open design was deleted, which broke the sidebar's titlebar inset.
        .overlay(alignment: .bottom) {
          ZStack {
            if let d = model.lastDeleted {
                HStack(spacing: 12) {
                    Image(systemName: "trash").foregroundStyle(.secondary)
                    Text("Moved “\(d.project.name)” to the Trash").lineLimit(1)
                    Button("Undo") { model.restore(d) }
                        .buttonStyle(.borderless).fontWeight(.semibold).foregroundStyle(Color.appAccent)
                }
                .font(.system(size: 12.5))
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08)))
                .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
                .padding(.bottom, 22)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
          }
          .animation(.snappy(duration: 0.25), value: model.lastDeleted)
        }
    }

    /// Laid over the right side, so the split view (and with it the titlebar) stays as it is.
    private var remoteCover: some View {
        let shown = model.remotePID != nil && !model.remoteHidden
        return ZStack {
            if shown, let pid = model.remotePID {
                Color(nsColor: .windowBackgroundColor).transition(.opacity)
                RemoteControlScreen(name: model.projects.first { $0.id == pid }?.name ?? "Design",
                                    show: { model.select(pid) }, stop: { model.stopRemote() })
                    .transition(.blurReplace)
            }
        }
        .animation(.smooth(duration: 0.5), value: shown)
    }

    private var sidebar: some View {
        SidebarView()
            .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 320)
    }

    @ViewBuilder private var detail: some View {
        if model.page == .gallery || model.page == .systems {
            LibraryView()
        } else if case .system(let id) = model.page, model.systems.doc(id) != nil {
            SystemEditorView(systemID: id)
        } else {
            HomeView()
        }
    }
}

// MARK: - Sidebar

/// Makes a sidebar row accept designs dropped on it (into a project, or out of one for "none"), tinting it while one
/// hovers over it. The nearly invisible background gives the drop a hit area over the row's whole width: SwiftUI only
/// targets what is drawn, so without it only the text counted.
private struct DropZoneRow: ViewModifier {
    var zone: String
    var zeroInsets = false
    @Binding var target: String?
    var drop: ([DraggedDesign]) -> Bool

    func body(content: Content) -> some View {
        content
            .background(Color.primary.opacity(0.001))
            .modifier(Insets(zero: zeroInsets))
            .listRowBackground(target == zone ? Color.appAccent.opacity(0.14) : Color.clear)
            .dropDestination(for: DraggedDesign.self, action: { items, _ in drop(items) },
                             isTargeted: { over in
                                 if over { target = zone } else if target == zone { target = nil }
                             })
    }

    private struct Insets: ViewModifier {
        var zero: Bool
        func body(content: Content) -> some View { if zero { content.listRowInsets(EdgeInsets()) } else { content } }
    }
}

/// The guide line of a project's tree: a vertical line under the chevron with a short branch to each design.
private struct TreeLine: View {
    var last: Bool
    var body: some View {
        Canvas { ctx, size in
            let x = 16.5, mid = size.height / 2
            var path = Path()
            path.move(to: CGPoint(x: x, y: 0))
            path.addLine(to: CGPoint(x: x, y: last ? mid : size.height))
            path.move(to: CGPoint(x: x, y: mid))
            path.addLine(to: CGPoint(x: 24, y: mid))
            ctx.stroke(path, with: .color(.primary.opacity(0.2)), lineWidth: 1)
        }
        .allowsHitTesting(false)
    }
}

struct SidebarView: View {
    @Environment(AppModel.self) private var model
    @State private var renamingID: String?
    @State private var newName = ""
    @FocusState private var renameFocused: Bool
    @State private var deleting: Project?
    @Environment(\.undoManager) private var undoManager
    @Environment(\.colorScheme) private var scheme
    @AppStorage("sidebarArchiveExpanded") private var archiveExpanded = false
    @AppStorage("collapsedFolders") private var collapsedFolders = ""
    @State private var renamingFolder: String?
    @State private var folderName = ""
    @FocusState private var folderFocused: Bool
    @State private var deletingFolder: DesignFolder?
    @State private var newFolder = false            // the "New Project" prompt is open
    @State private var newFolderTitle = ""
    @State private var newFolderFor: String?        // a design to put into the project being created
    @State private var dropTarget: String?          // project (or "none") a design is being dragged over
    @State private var query = ""
    @FocusState private var searchFocused: Bool
    private var searching: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    /// Designs (active and archived) whose name, or whose project's name, contains the search text.
    private func matches(_ p: Project) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if p.name.localizedCaseInsensitiveContains(q) { return true }
        return model.folders.contains { $0.id == p.folderID && $0.name.localizedCaseInsensitiveContains(q) }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 11.5)).foregroundStyle(.tertiary)
            TextField("Search designs", text: $query)
                .textFieldStyle(.plain).font(.system(size: 12.5)).focused($searchFocused)
                .onExitCommand { query = ""; searchFocused = false }
            if searching {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                    .buttonStyle(.plain).help("Clear search")
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 7))
        .padding(.horizontal, 10).padding(.bottom, 6)
    }

    private func isOpen(_ f: DesignFolder) -> Binding<Bool> {
        Binding(get: { !collapsedFolders.split(separator: ",").contains(Substring(f.id)) },
                set: { open in
                    var set = Set(collapsedFolders.split(separator: ",").map(String.init))
                    if open { set.remove(f.id) } else { set.insert(f.id) }
                    collapsedFolders = set.sorted().joined(separator: ",")
                })
    }
    private func promptNewFolder(for designID: String? = nil) {
        newFolderFor = designID; newFolderTitle = ""; newFolder = true
    }
    private func startRenameFolder(_ f: DesignFolder) {
        folderName = f.name; renamingFolder = f.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { folderFocused = true }
    }
    private func commitRenameFolder() {
        guard let id = renamingFolder else { return }
        model.renameFolder(id, to: folderName)
        renamingFolder = nil
    }
    private func drop(_ items: [DraggedDesign], onto folderID: String?) -> Bool {
        var moved = false
        for d in items where model.projects.contains(where: { $0.id == d.id }) { model.move(d.id, to: folderID); moved = true }
        if let folderID, moved { collapsedFolders = collapsedFolders.split(separator: ",").filter { $0 != Substring(folderID) }.joined(separator: ",") }
        return moved
    }

    private func startRename(_ p: Project) {
        newName = p.name
        renamingID = p.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { renameFocused = true }
    }
    private func commitRename() {
        guard let id = renamingID else { return }
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { model.rename(id, to: name) }
        renamingID = nil
    }

    /// The list ends where the footer begins, so nothing scrolls underneath it and both sit on the same sidebar background.
    var body: some View {
        VStack(spacing: 0) {
            searchField
            sidebarList
                .mask {   // rows fade out at the bottom instead of being cut off hard
                    VStack(spacing: 0) {
                        Rectangle()
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 14)
                    }
                }
            SyncStatusLine()
            SidebarFooter()
        }
    }

    @ViewBuilder private var sidebarList: some View {
        let selection = Binding<String?>(
            get: { model.selectedID },
            set: { model.select($0) }
        )
        List(selection: selection) {
            if searching {
                let live = model.activeProjects.filter(matches), old = model.archivedProjects.filter(matches)
                if !live.isEmpty { Section("Designs") { ForEach(live) { p in row(p) } } }
                if !old.isEmpty { Section("Archive") { ForEach(old) { p in row(p) } } }
            } else if !model.folders.isEmpty {
                Section("Projects") {
                    ForEach(model.folders) { f in folderRows(f) }
                }
            }
            if !searching { Section {
                ForEach(model.ungroupedProjects) { p in
                    row(p).modifier(DropZoneRow(zone: "none", target: $dropTarget, drop: { drop($0, onto: nil) }))
                }
            } header: {
                Text("Designs")
                    .padding(.vertical, 2)
                    .background(dropTarget == "none" ? Color.appAccent.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 4))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .modifier(DropZoneRow(zone: "none", target: $dropTarget, drop: { drop($0, onto: nil) }))
                    .contextMenu { Button("New Project…") { promptNewFolder() } }
            } }
            if !searching, !model.archivedProjects.isEmpty {
                Section(isExpanded: $archiveExpanded) {
                    ForEach(model.archivedProjects) { p in row(p) }
                } header: {
                    Text("Archive \(Text("\(model.archivedProjects.count)").foregroundStyle(.tertiary))")
                }
            }
        }
        .listStyle(.sidebar)
        .contextMenu { Button("New Project…") { promptNewFolder() } }   // right-click on empty space
        .overlay {
            if searching && !model.projects.contains(where: matches) {
                Text("No matches").font(.callout).foregroundStyle(.tertiary)
            } else if !searching && model.activeProjects.isEmpty && model.folders.isEmpty && !archiveExpanded {
                Text(model.projects.isEmpty ? "No designs yet" : "All designs are archived").font(.callout).foregroundStyle(.tertiary)
            }
        }
        .toolbar {
            ToolbarItemGroup {
                Button { model.openGallery() } label: { Label("Library", systemImage: "square.grid.2x2") }
                    .help("Designs & design systems (⇧⌘D)")
                Button { model.homeDraft = ""; model.goHome() } label: { Label("New Design", systemImage: "square.and.pencil") }
                    .help("New design (⌘N)")
            }
        }
        .alert("New Project", isPresented: $newFolder) {
            TextField("Name", text: $newFolderTitle)
            Button("Create") { model.createFolder(named: newFolderTitle, adding: newFolderFor) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(newFolderFor == nil ? "A project groups designs, like an app with its landing page, flyer and deck."
                                     : "The design moves into the new project.")
        }
        .confirmationDialog("Delete project “\(deletingFolder?.name ?? "")”?",
                            isPresented: Binding(get: { deletingFolder != nil }, set: { if !$0 { deletingFolder = nil } })) {
            Button("Delete Project", role: .destructive) { if let f = deletingFolder { model.deleteFolder(f.id) } }
        } message: {
            Text("Only the project goes. Its designs stay in your library.")
        }
        .confirmationDialog("Delete “\(deleting?.name ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Move to Trash", role: .destructive) { if let d = deleting { model.delete(d.id, undoManager: undoManager) } }
        } message: {
            Text("The design and all its versions go to the Trash. Undo with ⌘Z.")
        }
    }

    /// A project as flat, full-width rows (header, its designs, an empty hint), so a drop anywhere on them,
    /// margins included, lands in the project.
    @ViewBuilder private func folderRows(_ f: DesignFolder) -> some View {
        let designs = model.designs(in: f)
        let open = isOpen(f)
        HStack(spacing: 6) {
            Button { withAnimation(.easeOut(duration: 0.15)) { open.wrappedValue.toggle() } } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                    .rotationEffect(.degrees(open.wrappedValue ? 90 : 0))
                    .frame(width: 18, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, -3)
            .help(open.wrappedValue ? "Collapse" : "Expand")
            Image(systemName: dropTarget == f.id ? "folder.fill.badge.plus" : "folder.fill")
                .foregroundStyle(Color.appAccent).font(.system(size: 12)).frame(width: 18)
            if renamingFolder == f.id {
                TextField("Name", text: $folderName)
                    .textFieldStyle(.plain)
                    .focused($folderFocused)
                    .onSubmit(commitRenameFolder)
                    .onExitCommand { renamingFolder = nil }
                    .onChange(of: folderFocused) { _, focused in if !focused && renamingFolder == f.id { commitRenameFolder() } }
                    .padding(.horizontal, 4).padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Color(nsColor: .textBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.appAccent, lineWidth: 1.5))
            } else {
                Text(f.name).lineLimit(1).fontWeight(.medium)
            }
            Spacer(minLength: 0)
            if !designs.isEmpty { Text("\(designs.count)").font(.caption).foregroundStyle(.tertiary) }
        }
        .padding(.leading, 10).padding(.trailing, 12).padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .selectionDisabled()   // a project is a container, not something to select (the highlight hid its accent-coloured icon)
        .modifier(DropZoneRow(zone: f.id, zeroInsets: true, target: $dropTarget, drop: { drop($0, onto: f.id) }))
        .contextMenu {
            Button("Rename") { startRenameFolder(f) }
            Button("New Project…") { promptNewFolder() }
            Divider()
            Button("Delete Project…", role: .destructive) { deletingFolder = f }
        }
        if open.wrappedValue {
            ForEach(designs) { p in
                row(p, indent: true, last: p.id == designs.last?.id).modifier(DropZoneRow(zone: f.id, zeroInsets: true, target: $dropTarget, drop: { drop($0, onto: f.id) }))
            }
            if designs.isEmpty {
                Text("Drop designs here").font(.callout).foregroundStyle(.tertiary)
                    .padding(.leading, 40).padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .modifier(DropZoneRow(zone: f.id, zeroInsets: true, target: $dropTarget, drop: { drop($0, onto: f.id) }))
            }
        }
    }

    @ViewBuilder private func row(_ p: Project, indent: Bool = false, last: Bool = false) -> some View {
                    HStack(spacing: 8) {
                        ProjectIcon(project: p, size: 15)
                            .foregroundStyle(.secondary)
                            .frame(width: 18)
                            .help(p.typeTitle)
                        if renamingID == p.id {
                            TextField("Name", text: $newName)
                                .textFieldStyle(.plain)
                                .focused($renameFocused)
                                .onSubmit(commitRename)
                                .onExitCommand { renamingID = nil }
                                .onChange(of: renameFocused) { _, focused in if !focused && renamingID == p.id { commitRename() } }
                                .padding(.horizontal, 4).padding(.vertical, 1)
                                .background(RoundedRectangle(cornerRadius: 4).fill(Color(nsColor: .textBackgroundColor)))
                                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.appAccent, lineWidth: 1.5))
                        } else {
                            Text(p.name).lineLimit(1)
                            // Hangs just under the name, so the row doesn't change height.
                            .overlay(alignment: .bottom) {
                                if model.exports[p.id] != nil { ExportBar(fraction: model.exportFractions[p.id]).offset(y: 4) }
                            }
                            .help(p.summary.flatMap { $0.isEmpty ? nil : $0 } ?? p.name)
                            .simultaneousGesture(TapGesture(count: 2).onEnded { startRename(p) })
                        }
                        Spacer(minLength: 0)
                        if model.needsInput(p.id) {
                            Image(systemName: "questionmark.bubble.fill").foregroundStyle(Color.appAccent)
                                .frame(width: 16, height: 16)
                                .help("Claude is waiting for your answer")
                        } else if model.isRunning(p.id) {
                            ProgressView().controlSize(.small).scaleEffect(0.8)
                                .frame(width: 16, height: 16)
                                .help("Designing…")
                        } else if let e = model.exports[p.id] {
                            ExportSpinner(text: e) { model.cancelExport(p.id) }
                        }
                    }
                    .padding(.leading, indent ? 28 : 0).padding(.trailing, indent ? 12 : 0).padding(.vertical, indent ? 4 : 0)
                    .frame(maxWidth: indent ? .infinity : nil, alignment: .leading)
                    .contentShape(Rectangle())
                    .overlay(alignment: .leading) { if indent { TreeLine(last: last) } }
                    .tag(p.id)
                    .draggable(DraggedDesign(id: p.id)) {
                        HStack(spacing: 7) {
                            ProjectIcon(project: p, size: 15).foregroundStyle(Color.appAccent)
                            Text(p.name).lineLimit(1).foregroundStyle(.primary)
                        }
                        .font(.system(size: 13))
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
                        .environment(\.colorScheme, scheme)
                    }
                    .contextMenu {
                        Button("Rename") { startRename(p) }
                        Button("Duplicate") { model.duplicate(p.id) }
                        Menu("Move to Project") {
                            ForEach(model.folders) { f in
                                Button { model.move(p.id, to: f.id) } label: {
                                    if p.folderID == f.id { Label(f.name, systemImage: "checkmark") } else { Text(f.name) }
                                }
                            }
                            if !model.folders.isEmpty { Divider() }
                            Button("New Project…") { promptNewFolder(for: p.id) }
                            if model.folder(of: p) != nil {
                                Button("Remove from Project") { model.move(p.id, to: nil) }
                            }
                        }
                        if p.isArchived {
                            Button("Move Out of Archive") { model.setArchived(p.id, false) }
                        } else {
                            Button("Archive") { model.setArchived(p.id, true) }
                        }
                        Divider()
                        Button("Delete…", role: .destructive) { deleting = p }
                    }
    }
}

// MARK: - Home

let brandBanner = #"""
░███████                         ░██                           ░██████      ░██                      ░██ ░██           
░██   ░██                                                     ░██   ░██     ░██                      ░██               
░██    ░██  ░███████   ░███████  ░██ ░████████ ░████████     ░██         ░████████ ░██    ░██  ░████████ ░██ ░███████  
░██    ░██ ░██    ░██ ░██        ░██░██    ░██ ░██    ░██     ░████████     ░██    ░██    ░██ ░██    ░██ ░██░██    ░██ 
░██    ░██ ░█████████  ░███████  ░██░██    ░██ ░██    ░██            ░██    ░██    ░██    ░██ ░██    ░██ ░██░██    ░██ 
░██   ░██  ░██               ░██ ░██░██   ░███ ░██    ░██     ░██   ░██     ░██    ░██   ░███ ░██   ░███ ░██░██    ░██ 
░███████    ░███████   ░███████  ░██ ░█████░██ ░██    ░██      ░██████       ░████  ░█████░██  ░█████░██ ░██ ░███████  
                                           ░██                                                                         
                                     ░███████                                                                          
"""#

/// The banner drawn as solid blocks, as on one-auth.net/design-studio: █ is the letter, ░ its shadow.
struct BrandLogo: View {
    var cell: CGFloat               // width of one character; a row is 1.9 times as tall
    var row: Int? = nil             // one row only (the welcome screen brings them in one by one)

    static let rows = brandBanner.components(separatedBy: "\n").map(Array.init)
    private static let columns = 118

    var body: some View {
        let shown = row.map { [Self.rows[$0]] } ?? Self.rows
        let height = cell * 1.9
        Canvas { g, _ in
            // One path per shade, so touching blocks never add up to a darker seam.
            for (mark, opacity) in [(Character("░"), 0.38), (Character("█"), 1.0)] {
                var path = Path()
                for (y, line) in shown.enumerated() {
                    for (x, c) in line.enumerated() where c == mark {
                        path.addRect(CGRect(x: CGFloat(x) * cell, y: CGFloat(y) * height, width: cell + 0.1, height: height + 0.4))
                    }
                }
                g.fill(path, with: .color(.primary.opacity(opacity)))
            }
        }
        .frame(width: cell * CGFloat(Self.columns), height: height * CGFloat(shown.count))
    }
}

struct HomeView: View {
    @Environment(AppModel.self) var model
    @AppStorage("usageSidebar") private var usageSidebar = false
    /// The example the prompt box is typing out right now, and its opacity (it fades out before the next one).
    @State private var typedPlaceholder = ""
    @State private var placeholderOpacity = 1.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        @Bindable var model = model
        // Not scrollable: centred in the window. If the window is too short, the logo steps aside so everything else still fits.
        ViewThatFits(in: .vertical) {
            content(banner: true)
            content(banner: false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle("Home")
        .checksClaudeSignIn()
        .task(id: model.newType.rawValue + (model.newPreset?.rawValue ?? "")) {
            await typeExamples(model.newPreset?.examples ?? model.newType.examples, placeholder: model.newPreset?.placeholder ?? model.newType.placeholder)
        }
        .inspector(isPresented: $usageSidebar) {
            UsageSidebar()
                .inspectorColumnWidth(min: 260, ideal: 300, max: 400)
        }
    }
}

extension HomeView {
    /// Shows example requests in the prompt box: types one out quickly, holds it, fades it out, types the next.
    /// Pauses while the person is typing. With Reduce Motion, examples just cross-fade.
    func typeExamples(_ examples: [String], placeholder: String) async {
        var order = examples.shuffled()
        if let i = order.firstIndex(of: placeholder) { order.swapAt(0, i) }   // start with the familiar one
        typedPlaceholder = order.first ?? ""
        placeholderOpacity = 1
        var k = 0
        func sleep(_ ms: Int) async -> Bool { (try? await Task.sleep(for: .milliseconds(ms))) != nil }
        while !Task.isCancelled {
            guard await sleep(4500) else { return }                 // let the full example sit
            while !model.homeDraft.isEmpty { guard await sleep(400) else { return } }
            k = (k + 1) % max(order.count, 1)
            let next = order[k]
            withAnimation(.easeOut(duration: 0.2)) { placeholderOpacity = 0 }
            guard await sleep(250) else { return }
            if reduceMotion {
                typedPlaceholder = next
                withAnimation(.easeIn(duration: 0.2)) { placeholderOpacity = 1 }
                continue
            }
            typedPlaceholder = ""
            placeholderOpacity = 1
            for ch in next {                                        // even, quick rhythm
                typedPlaceholder.append(ch)
                guard await sleep(24) else { return }
            }
        }
    }

    @ViewBuilder
    func content(banner: Bool) -> some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 36) {
            if banner {
                BrandLogo(cell: 5.2)
                    .accessibilityElement()
                    .accessibilityLabel("Design Studio")
            }
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("What do you want to design?")
                        .font(.system(size: 28, weight: .semibold))
                        .tracking(-0.4)
                    Text("Describe a screen, page, deck or component. Add screenshots as references.")
                        .font(.system(size: 13.5))
                        .foregroundStyle(.secondary)
                }
                ComposerView(text: $model.homeDraft,
                             placeholder: model.newPreset?.placeholder ?? model.newType.placeholder,
                             minLines: 3, onSend: model.createFromHome,
                             animatedPlaceholder: typedPlaceholder, animatedPlaceholderOpacity: placeholderOpacity)
            }
            VStack(spacing: 12) {
                UsageSection()
                ClaudeSignInWarning()
            }
        }
        .frame(maxWidth: 760, alignment: .leading)
        .padding(.horizontal, 40)
        .padding(.vertical, 32)
        .frame(maxWidth: .infinity)
    }
}

struct SectionHeader: View {
    var title: String
    var trailing: AnyView? = nil
    var body: some View {
        HStack {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
            Spacer()
            trailing
        }
    }
}

// MARK: - Usage

/// Usage details, shown in a sidebar on the right of the home page: flat sections, no cards.
struct UsageSidebar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let cal = Calendar.current
        let today = model.tokens(since: cal.startOfDay(for: .now))
        let week = model.tokens(since: cal.date(byAdding: .day, value: -7, to: .now)!)
        let all = model.tokens(since: .distantPast)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // Plan
                HStack(alignment: .firstTextBaseline) {
                    Text("Plan limits").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).textCase(.uppercase)
                    Spacer()
                    UpdatedAgoButton().frame(height: 18)
                }
                .padding(.bottom, 14)
                if let l = model.limits {
                    VStack(alignment: .leading, spacing: 18) {
                        LimitBar(title: "Current session", window: l.session, resetStyle: .time)
                        LimitBar(title: "This week", window: l.week, resetStyle: .day)
                    }
                } else {
                    Text(model.refreshingLimits ? "Checking your plan…" : "No data yet.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }

                Divider().padding(.vertical, 22)

                // Tokens
                Text("Tokens used here").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).textCase(.uppercase)
                    .padding(.bottom, 10)
                Text(today.total.compact)
                    .font(.system(size: 30, weight: .semibold).monospacedDigit())
                Text("today · \(today.requests) request\(today.requests == 1 ? "" : "s") · \(today.output.compact) output")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary)
                    .padding(.bottom, 16)
                UsageWeekChart(records: model.usage)
                    .padding(.bottom, 14)
                let avg = model.averagePerRequest(since: cal.date(byAdding: .day, value: -7, to: .now)!)
                statRow("Avg per request", avg.tokens.compact,
                        detail: avg.seconds.map { "≈ \(Int($0.rounded())) s" } ?? "7 days")
                Divider()
                statRow("Last 7 days", week.total.compact, detail: "\(week.requests) requests")
                Divider()
                statRow("All time", all.total.compact, detail: "\(all.requests) requests")
            }
            .padding(.horizontal, 18).padding(.vertical, 20)
        }
        .background(.bar)
    }

    private func statRow(_ label: String, _ value: String, detail: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(.system(size: 12.5))
            Spacer()
            Text(detail).font(.system(size: 11)).foregroundStyle(.tertiary)
            Text(value).font(.system(size: 12.5, weight: .semibold).monospacedDigit()).frame(minWidth: 44, alignment: .trailing)
        }
        .padding(.vertical, 9)
    }
}

struct UsageSection: View {
    @Environment(AppModel.self) private var model
    @AppStorage("usageSidebar") private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Compact row: session + week at a glance. Click the row to open details in the sidebar; click "… ago" to refresh.
            let toggle = { withAnimation(.snappy(duration: 0.25)) { expanded.toggle() } }
            HStack(spacing: 10) {
                Button(action: toggle) {
                    HStack(spacing: 14) {
                        Image(systemName: "gauge.with.dots.needle.33percent")
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                        MiniLimit(title: "Session", window: model.limits?.session)
                        MiniLimit(title: "Week", window: model.limits?.week)
                        Spacer(minLength: 0)
                    }
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(expanded ? "Hide usage" : "Show usage")

                UpdatedAgoButton()

                Button(action: toggle) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                        .frame(width: 16, height: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(expanded ? "Hide usage" : "Show usage")
                .accessibilityLabel(expanded ? "Hide usage" : "Show usage")
            }
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(.background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.1)))
            .shadow(color: .black.opacity(0.04), radius: 6, y: 2)

        }
        .task {
            // Refresh plan limits on open if they're missing or older than 10 minutes.
            if Prefs.autoRefreshLimits, (model.limits?.updatedAt ?? 0) < Date().timeIntervalSince1970 - 600 { model.refreshLimits() }
        }
    }

    private var refreshButton: some View {
        Button { model.refreshLimits() } label: {
            HStack(spacing: 4) {
                Image(systemName: "arrow.clockwise")
                Text("Refresh")
            }
            .font(.system(size: 11.5))
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .disabled(model.refreshingLimits)
        .help("Check plan limits")
    }
}

/// Muted "12 seconds ago" that refreshes the plan limits when clicked.
struct UpdatedAgoButton: View {
    @Environment(AppModel.self) private var model
    @State private var hover = false

    var body: some View {
        Button { model.refreshLimits() } label: {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                HStack(spacing: 4) {
                    if model.refreshingLimits {
                        ProgressView().controlSize(.mini)
                        Text("Refreshing…")
                    } else if let t = model.limits?.updatedAt {
                        if hover { Image(systemName: "arrow.clockwise").font(.system(size: 9.5, weight: .semibold)) }
                        Text(Self.ago(ctx.date.timeIntervalSince1970 - t))
                    } else {
                        Image(systemName: "arrow.clockwise").font(.system(size: 9.5, weight: .semibold))
                        Text("Refresh")
                    }
                }
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(hover ? .secondary : .tertiary)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.refreshingLimits)
        .onHover { hover = $0 }
        .help("Refresh")
    }

    static func ago(_ s: Double) -> String {
        let s = max(0, Int(s))
        switch s {
        case ..<5: return "just now"
        case ..<60: return "\(s) seconds ago"
        case ..<120: return "1 min ago"
        case ..<3600: return "\(s / 60) min ago"
        case ..<7200: return "1 hour ago"
        case ..<86400: return "\(s / 3600) hours ago"
        default: return "\(s / 86400) day\(s / 86400 == 1 ? "" : "s") ago"
        }
    }
}

/// "Session 52% ▬▬▬" — label, percentage and a tiny bar.
struct MiniLimit: View {
    var title: String
    var window: LimitWindow?

    var body: some View {
        let u = min(1, max(0, window?.utilization ?? 0))
        let color: Color = u >= 0.9 ? .red : (u >= 0.7 ? .orange : .accentColor)
        HStack(spacing: 6) {
            Text(title).font(.system(size: 11.5)).foregroundStyle(.secondary)
            Text(window == nil ? "–" : "\(Int((u * 100).rounded()))%")
                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(u >= 0.7 ? color : .primary)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                Capsule().fill(color).frame(width: max(3, 48 * u))
            }
            .frame(width: 48, height: 4)
        }
    }
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 14) { content }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.1)))
            .shadow(color: .black.opacity(0.04), radius: 6, y: 2)
    }
}

struct PlanCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Card {
            Label("Plan limits", systemImage: "gauge.with.dots.needle.33percent")
                .font(.system(size: 13, weight: .semibold))
            if let l = model.limits {
                LimitBar(title: "Current session", window: l.session, resetStyle: .time)
                LimitBar(title: "This week", window: l.week, resetStyle: .day)
                Text("Updated \(Date(timeIntervalSince1970: l.updatedAt).formatted(.relative(presentation: .named)))")
                    .font(.system(size: 11)).foregroundStyle(.tertiary)
            } else {
                Text(model.refreshingLimits ? "Checking your plan…" : "No data yet. Click Refresh.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
        }
    }
}

struct LimitBar: View {
    enum ResetStyle { case time, day }
    var title: String
    var window: LimitWindow?
    var resetStyle: ResetStyle

    var body: some View {
        let u = min(1, max(0, window?.utilization ?? 0))
        let color: Color = u >= 0.9 ? .red : (u >= 0.7 ? .orange : .accentColor)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(size: 12, weight: .medium))
                Spacer()
                Text(window == nil ? "n/a" : "\(Int((u * 100).rounded()))%")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(u >= 0.7 ? color : .primary)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule().fill(color).frame(width: max(4, g.size.width * u))
                }
            }
            .frame(height: 6)
            if let w = window, w.resetsAt > 0 {
                let d = Date(timeIntervalSince1970: w.resetsAt)
                Text("Resets \(resetStyle == .time ? d.formatted(date: .omitted, time: .shortened) : d.formatted(.dateTime.weekday(.wide).hour().minute()))")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
    }
}

struct TokensCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let cal = Calendar.current
        let today = model.tokens(since: cal.startOfDay(for: .now))
        let week = model.tokens(since: cal.date(byAdding: .day, value: -7, to: .now)!)
        let all = model.tokens(since: .distantPast)
        Card {
            Label("Tokens used here", systemImage: "number")
                .font(.system(size: 13, weight: .semibold))
            VStack(alignment: .leading, spacing: 2) {
                Text(today.total.compact)
                    .font(.system(size: 26, weight: .semibold).monospacedDigit())
                Text("today · \(today.requests) request\(today.requests == 1 ? "" : "s") · \(today.output.compact) output")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Divider()
            HStack(spacing: 0) {
                Stat(label: "Last 7 days", value: week.total.compact)
                Stat(label: "All time", value: all.total.compact)
                Stat(label: "Requests", value: "\(all.requests)")
            }
        }
    }

    struct Stat: View {
        var label: String, value: String
        var body: some View {
            VStack(alignment: .leading, spacing: 2) {
                Text(value).font(.system(size: 14, weight: .semibold).monospacedDigit())
                Text(label).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Designs gallery

struct GalleryView: View {
    @Environment(AppModel.self) private var model
    var query: String
    @State private var deleting: Project?
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        let items = model.projects.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)
            || ($0.summary?.localizedCaseInsensitiveContains(query) ?? false) }
        VStack(spacing: 0) {
            ScrollView {
                if items.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "square.grid.2x2").font(.system(size: 30)).foregroundStyle(.quaternary)
                        Text(model.projects.isEmpty ? "No designs yet" : "No designs match “\(query)”")
                            .foregroundStyle(.secondary)
                        if model.projects.isEmpty {
                            Button("New Design") { model.goHome() }.buttonStyle(.borderedProminent)
                        }
                    }
                    .frame(maxWidth: .infinity).padding(.top, 100)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 320), spacing: 18, alignment: .top)],
                              alignment: .leading, spacing: 18) {
                        ForEach(items) { p in
                            RecentCard(project: p)
                                .contextMenu {
                                    Button("Open") { model.select(p.id) }
                                    Button("Duplicate") { model.duplicate(p.id) }
                                    Divider()
                                    Button("Delete…", role: .destructive) { deleting = p }
                                }
                        }
                    }
                    .padding(24)
                    .frame(maxWidth: 1200)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .confirmationDialog("Delete “\(deleting?.name ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Move to Trash", role: .destructive) { if let d = deleting { model.delete(d.id, undoManager: undoManager) } }
        } message: {
            Text("The design and all its versions go to the Trash. Undo with ⌘Z.")
        }
    }
}

// MARK: - Design card

struct RecentCard: View {
    @Environment(AppModel.self) private var model
    let project: Project
    @State private var hover = false

    var body: some View {
        Button { model.select(project.id) } label: {
            VStack(alignment: .leading, spacing: 0) {
                // Render the design at 1280×800 and scale it down to fit the card exactly.
                GeometryReader { g in
                    ZStack(alignment: .topLeading) {
                        if project.versions.isEmpty { DotGrid() } else { Color.white }
                        if let v = project.versions.last {
                            ThumbnailView(html: model.thumbnailHTML(v, for: project), deck: project.isDeck)
                                .frame(width: g.size.width, height: g.size.height)
                                .allowsHitTesting(false)
                        } else {
                            let generating = model.isRunning(project.id)
                            VStack(spacing: 6) {
                                Image(systemName: "sparkles").font(.system(size: 18)).foregroundStyle(.secondary)
                                Text(generating ? "Designing…" : "No design yet")
                                    .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                                    .shimmer(generating)
                            }
                            .frame(width: g.size.width, height: g.size.height)
                        }
                    }
                }
                .aspectRatio(1280 / 800, contentMode: .fit)
                .clipped()
                Divider()
                VStack(alignment: .leading, spacing: 2) {
                    Text(project.name).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                    Text("\(project.versions.count) version\(project.versions.count == 1 ? "" : "s") · \(Date(timeIntervalSince1970: project.updatedAt / 1000).formatted(.relative(presentation: .named)))")
                        .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(.background)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(hover ? 0.18 : 0.08)))
            .shadow(color: .black.opacity(hover ? 0.10 : 0.03), radius: hover ? 8 : 2, y: hover ? 3 : 1)
            .animation(.easeOut(duration: 0.15), value: hover)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

// MARK: - Workspace (chat + canvas)

/// Middle column while a design is open: the chat or the design's files.
struct ChatColumn: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            Divider()
            switch model.leftPanel {
            case .chat: ChatView()
            case .edit: EditPanel()
            case .comments: CommentsPanel()
            case .files: FilesView()
            }
        }
        .toolbar {
            if #available(macOS 26.0, *) { ToolbarSpacer(.flexible) }
            ToolbarItem {
                AccentSegmented(selection: $model.leftPanel, items: [
                    (.chat, "bubble.left.and.bubble.right", "Chat"),
                    (.edit, "pencil", "Edit: click elements in the preview to change them (⌘E)"),
                    (.comments, model.openComments.isEmpty ? "plus.bubble" : "plus.bubble.fill",
                     model.openComments.isEmpty ? "Comments (⌥⌘C to add)" : "Comments: \(model.openComments.count) open"),
                    (.files, "folder", "Files"),
                ])
            }
            .ownBackground()
        }
        .toolbar(removing: .title)
    }
}

/// Right column while a design is open: the canvas (and the tweak panel).
struct CanvasColumn: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            Divider()   // a clear line under the toolbar
            CanvasView()
        }
        .frame(minWidth: 420)
        // The name stays the window's title (Window menu, Mission Control) but isn't shown in the toolbar:
        // the design is already highlighted in the sidebar.
        .navigationTitle(model.project?.name ?? "")
        .toolbar(removing: .title)
        .toolbar { DesignToolbar(model: model) }
    }
}

/// Icon segmented control drawn as one pill: the selected segment is filled edge to edge in the app's
/// accent colour and slides between segments. Used with the toolbar's own item background turned off
/// (see `ownBackground()`), since that background's padding would keep the fill away from the edges.
struct AccentSegmented<Value: Hashable>: View {
    @Binding var selection: Value
    var items: [(value: Value, symbol: String, help: String)]
    var titled = false   // show each item's name beside its icon
    @Namespace private var ns
    static var height: CGFloat { 34 }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items.indices, id: \.self) { i in
                let item = items[i]
                let on = item.value == selection
                Button {
                    withAnimation(.snappy(duration: 0.22)) { selection = item.value }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: item.symbol)
                        if titled { Text(item.help).font(.system(size: 13, weight: .medium)) }
                    }
                        .font(.system(size: 14))
                        .foregroundStyle(on ? Color.white : Color.secondary)
                        .padding(.horizontal, titled ? 14 : 0)
                        .frame(minWidth: 42, minHeight: Self.height, maxHeight: Self.height)
                        .background {
                            if on {
                                Capsule().fill(Color.appAccent)
                                    .matchedGeometryEffect(id: "highlight", in: ns)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(item.help)
                .accessibilityLabel(item.help)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .background { pillBackground }
        .clipShape(Capsule())
    }

    @ViewBuilder private var pillBackground: some View {
        if #available(macOS 26.0, *) {
            Color.clear.glassEffect(.regular, in: Capsule())
        } else {
            Capsule().fill(Color.primary.opacity(0.08))
        }
    }
}

extension ToolbarContent {
    /// Hides the toolbar's shared item background (macOS 26+) for controls that draw their own.
    @ToolbarContentBuilder
    func ownBackground() -> some ToolbarContent {
        if #available(macOS 26.0, *) {
            self.sharedBackgroundVisibility(.hidden)
        } else {
            self
        }
    }
}

/// An SF Symbol pre-coloured with the accent: toolbar menus render their label icons as grey templates otherwise.
func accentSymbol(_ name: String) -> Image {
    let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
        .applying(.init(paletteColors: [AccentStore.shared.hex == "system" ? .controlAccentColor
                                       : (CSSColor.parse(Prefs.accentHex) ?? .controlAccentColor)]))
    guard let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) else {
        return Image(systemName: name)
    }
    img.isTemplate = false
    return Image(nsImage: img)
}

/// The window toolbar while a design is open: panels and versions · device sizes · tools.
struct DesignToolbar: ToolbarContent {
    @Bindable var model: AppModel
    @AppStorage("showDeviceSwitch") private var showDeviceSwitch = true
    @AppStorage("codeWrapLines") private var wrapCode = false
    @AppStorage("editLayersOpen") private var showLayers = false

    private var hasDesign: Bool { model.currentHTML != nil }

    /// A toolbar toggle bound to one of the model's modes.
    private func mode(_ title: String, _ symbol: String, _ help: String, isOn: Bool, set: @escaping (Bool) -> Void) -> some View {
        Toggle(isOn: Binding(get: { isOn }, set: set)) { Label(title, systemImage: symbol) }
            .help(help)
    }

    var body: some ToolbarContent {
        // Version · pages · variations on the left, device sizes centred, tools on the right of the canvas section.
        ToolbarItemGroup {
            VersionsButton()
                .disabled((model.project?.versions.isEmpty ?? true) || model.isGeneratingHere)

            if let pages = model.currentVersion?.pages, pages.count > 1, !model.showVariations {
                let cur = pages.first { $0.name == model.currentPage } ?? pages[0]
                Menu {
                    ForEach(pages, id: \.name) { pg in
                        Button { model.openPage(pg.name) } label: {
                            Text("\(pg.name == cur.name ? "✓ " : "")\(pg.name)")
                        }
                    }
                } label: {
                    Label(cur.name, systemImage: "doc.on.doc")
                        .labelStyle(.titleAndIcon)
                }
                .help("Pages")
            }

            if (model.project?.variations?.count ?? 0) > 1 || !model.variationJobs.isEmpty {
                mode("Variations", "square.grid.2x2", "Variations", isOn: model.showVariations) { model.showVariations = $0 }
            }
        }

        if model.showCode { codeItems } else { canvasItems }
    }

    /// While a file is open in the code editor, its controls replace the canvas ones.
    @ToolbarContentBuilder private var codeItems: some ToolbarContent {
        if #available(macOS 26.0, *) { ToolbarSpacer(.flexible) }
        ToolbarItem {
            AccentSegmented(selection: $model.codeShowsDiff,
                            items: [(false, "chevron.left.forwardslash.chevron.right", "Code"), (true, "plus.forwardslash.minus", "Diff")], titled: true)
        }
        .ownBackground()
        if #available(macOS 26.0, *) { ToolbarSpacer(.flexible) }
        ToolbarItemGroup {
            mode("Wrap", "arrow.turn.down.left", "Line wrapping", isOn: wrapCode) { wrapCode = $0 }
                .labelStyle(.titleAndIcon)
                .disabled(model.codeShowsDiff)
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(model.codeDraft, forType: .string)
            } label: { Label("Copy", systemImage: "doc.on.doc").labelStyle(.titleAndIcon) }
                .help("Copy file")
        }
        if #available(macOS 26.0, *) { ToolbarSpacer(.fixed) }
        ToolbarItem { CloseSaveGroup() }
            .ownBackground()
    }

    @ToolbarContentBuilder private var canvasItems: some ToolbarContent {
        if #available(macOS 26.0, *) { ToolbarSpacer(.flexible) }
        if model.isPrint {
            ToolbarItem { PrintZoomBar().disabled(!hasDesign) }
        } else if model.shows3D || (showDeviceSwitch && !model.isDeck && !model.isMotion) {
            ToolbarItem { ViewSwitch() }
            .ownBackground()
        }
        if #available(macOS 26.0, *) { ToolbarSpacer(.flexible) }

        // A fixed spacer splits the toolbar's shared background, so the tools get a pill of their own.
        if #available(macOS 26.0, *) { ToolbarSpacer(.fixed) }

        // Presentations: slide controls in a group of their own.
        if model.isDeck {
            ToolbarItemGroup {
                Button { model.goToSlide(model.deckSlide - 1) } label: { Label("Previous Slide", systemImage: "chevron.left") }
                    .help("Previous slide (←)")
                    .disabled(!hasDesign || model.deckSlide <= 0)
                Button { model.goToSlide(model.deckSlide + 1) } label: { Label("Next Slide", systemImage: "chevron.right") }
                    .help("Next slide (→)")
                    .disabled(!hasDesign || model.deckSlide >= model.deckSlides.count - 1)
                mode("Notes", "note.text", "Speaker notes", isOn: model.showSlideNotes) { model.showSlideNotes = $0 }
                    .disabled(!hasDesign)
            }
            if #available(macOS 26.0, *) { ToolbarSpacer(.fixed) }
        }

        // Edit mode: layers, undo and redo.
        if model.isEditMode && hasDesign {
            ToolbarItemGroup {
                mode("Layers", "square.3.layers.3d", "The page's elements as a list", isOn: showLayers) { showLayers = $0 }
                    .labelStyle(.titleAndIcon)
                Button { model.undoEdit() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                    .disabled(!model.canUndoEdit || model.isGeneratingHere).help("Undo (⌘Z)")
                Button { model.redoEdit() } label: { Label("Redo", systemImage: "arrow.uturn.forward") }
                    .disabled(!model.canRedoEdit || model.isGeneratingHere).help("Redo (⇧⌘Z)")
            }
            if #available(macOS 26.0, *) { ToolbarSpacer(.fixed) }
        }

        // Everything that works on the preview behind one wrench; it turns accent while a tool is on.
        ToolbarItem {
            Menu {
                Section("Review") {
                    Toggle(isOn: Binding(get: { model.commenting }, set: { model.commenting = $0 })) { Label("Comment  ⌥⌘C", systemImage: "plus.bubble") }
                        .disabled(model.isGeneratingHere || model.showVariations)
                    Toggle(isOn: Binding(get: { model.measuring }, set: { model.measuring = $0 })) { Label("Measure  ⌥⌘M", systemImage: "ruler") }
                        .disabled(model.isGeneratingHere)
                }
                Section("Improve") {
                    Button { model.polish() } label: { Label("Polish  ⌥⌘P", systemImage: "sparkles") }
                        .disabled(model.isGenerating || model.showVariations)
                }
                Section("Preview") {
                    Picker(selection: Binding(get: { model.previewScheme }, set: { model.previewScheme = $0 })) {
                        Label("Automatic", systemImage: "circle.lefthalf.filled").tag("auto")
                        Label("Light", systemImage: "sun.max").tag("light")
                        Label("Dark", systemImage: "moon").tag("dark")
                    } label: { Label("Appearance", systemImage: "circle.lefthalf.filled") }
                    .pickerStyle(.menu)
                    if model.canRotate && !model.shows3D && !model.isDeck && !model.isPrint && !model.isMotion {
                        Button { withAnimation(.spring(duration: 0.35)) { model.landscape.toggle() } } label: {
                            Label(model.landscape ? "Portrait" : "Landscape",
                                  systemImage: model.landscape ? "rectangle.portrait.rotate" : "rectangle.landscape.rotate")
                        }
                    }
                    Button { model.reloadToken += 1 } label: { Label("Reload  ⌘R", systemImage: "arrow.clockwise") }
                }
            } label: {
                Label {
                    Text("Tools")
                } icon: {
                    if model.commenting || model.measuring { accentSymbol("wrench.fill") } else { Image(systemName: "wrench") }
                }
                .labelStyle(.titleAndIcon)
            }
            .menuIndicator(.hidden)
            .help("Tools")
            .accessibilityLabel("Tools")
            .disabled(!hasDesign)
        }

        // Output (present, export) in a pill of its own, apart from the design tools.
        if #available(macOS 26.0, *) { ToolbarSpacer(.fixed) }
        ToolbarItem {
          HStack(spacing: 12) {
            PresentButton().disabled(!hasDesign)
            ExportButton()
                .disabled(!hasDesign || model.exporting != nil)
          }
          .padding(.horizontal, 8)
          .buttonStyle(.borderless)
          .menuStyle(.borderlessButton).menuIndicator(.hidden)
          .tint(.primary).foregroundStyle(.primary)
        }
    }
}

/// A hairline progress bar. It glides between updates; while the length is unknown, a short piece slides across.
struct ExportBar: View {
    var fraction: Double?
    @Environment(\.backgroundProminence) private var prominence
    private var tint: Color { prominence == .increased ? .white : .appAccent }
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.12))
                if let fraction {
                    Capsule().fill(tint)
                        .frame(width: g.size.width * fraction)
                        .animation(.smooth(duration: 0.6), value: fraction)
                } else {
                    TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
                        let p = ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.4) / 1.4
                        let w = g.size.width * 0.35
                        Capsule().fill(tint).frame(width: w)
                            .offset(x: -w + (g.size.width + w) * (0.5 - cos(p * .pi) / 2))
                    }
                }
            }
            .clipShape(Capsule())
        }
        .frame(height: 2)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The sidebar's spinner for a running export; on hover it turns into a stop button.
struct ExportSpinner: View {
    var text: String
    var stop: () -> Void
    @State private var hover = false
    @Environment(\.backgroundProminence) private var prominence   // increased on a selected, accent-filled row
    var body: some View {
        Button(action: stop) {
            ZStack {
                if hover {
                    Image(systemName: "stop.circle.fill").font(.system(size: 14))
                        .foregroundStyle(prominence == .increased ? Color.white : Color.appAccent)
                } else {
                    ProgressView().controlSize(.small).scaleEffect(0.8)
                }
            }
            .frame(width: 16, height: 16).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(hover ? "Stop exporting" : text)
        .accessibilityLabel(hover ? "Stop exporting" : text)
    }
}

/// "Copy prompt" under a command's output; says "Copied" for a moment.
struct CopyPromptButton: View {
    var text: String
    @State private var copied = false
    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copied = true
            Task { try? await Task.sleep(for: .seconds(1.6)); copied = false }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                Text(copied ? "Copied" : "Copy prompt")
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Color.primary.opacity(0.07), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("Copy the Claude Code prompt again")
    }
}

struct HeaderButton: View {
    var symbol: String
    var label: String? = nil
    var on: Bool = false
    var help: String
    var action: () -> Void
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 13))
                if let label { Text(label).font(.system(size: 12, weight: .medium)) }
            }
            .padding(.horizontal, label == nil ? 7 : 9)
            .frame(height: 26)
            .foregroundStyle(on ? Color.appAccent : (enabled ? Color.primary.opacity(0.8) : Color.secondary.opacity(0.5)))
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(on ? Color.appAccent.opacity(0.14) : Color.primary.opacity(hover && enabled ? 0.07 : 0))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
    }
}

// MARK: - Chat

/// The chat's content height and how far its bottom is below the visible area.
private struct ChatScroll: Equatable { var height: CGFloat; var gap: CGFloat }

struct ChatView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if let p = model.project {
                            ForEach(p.messages) { m in MessageRow(message: m) }
                            if let plan = model.directionPlan, plan.projectID == p.id { DirectionsCard(plan: plan) }
                        }
                        if model.isGeneratingHere { if model.variationJobs.isEmpty { StreamingRow() } else { VariationsProgress(); SteerPendingList() } }
                        if let err = model.error {
                            VStack(alignment: .leading, spacing: 8) {
                                Label(err, systemImage: "exclamationmark.triangle.fill")
                                    .font(.callout)
                                    .foregroundStyle(.red)
                                    .textSelection(.enabled)
                                HStack(spacing: 6) {
                                    Button("Ignore") { model.error = nil; model.errorFix = nil }
                                        .buttonStyle(.bordered)
                                    if model.fixPrompt != nil {
                                        Button { model.fixError() } label: { Label("Fix", systemImage: "sparkles") }
                                            .buttonStyle(.borderedProminent)
                                            .disabled(model.isGenerating)
                                            .help("Ask Claude to fix this")
                                    }
                                }
                                .tint(.red).controlSize(.small)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                                if err.contains(ClaudeAuth.errorPrefix) {
                                    ClaudeSignInRetry(resend: model.draft.isEmpty ? nil : { model.error = nil; model.sendDraft() })
                                }
                            }
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding([.horizontal, .top], 16)   // below, the spacing before "bottom" is enough
                }
                // A switched-to chat is laid out at its end from the first frame, not scrolled there afterwards.
                .defaultScrollAnchor(.bottom, for: .initialOffset)
                .overlay(alignment: .bottom) { ChatBottomFade() }
                .overlay {
                    if let p = model.project, p.messages.isEmpty, !model.isGeneratingHere, model.error == nil,
                       model.directionPlan?.projectID != p.id {
                        VStack(spacing: 10) {
                            Image(systemName: "sparkles").font(.system(size: 26)).foregroundStyle(.tertiary)
                            Text("Start designing").font(.system(size: 13, weight: .semibold))
                            Text("Describe what you'd like to design.").font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                        .allowsHitTesting(false)
                    }
                }
                // Follow the chat as it grows (thinking, tool steps, diffs, the reply) while it is scrolled to the
                // bottom, like a terminal. Scrolling up to read stops following until you're back at the bottom.
                .onScrollGeometryChange(for: ChatScroll.self) { g in
                    ChatScroll(height: g.contentSize.height,
                               gap: g.contentSize.height - (g.contentOffset.y + g.containerSize.height))
                } action: { old, new in
                    if new.height > old.height + 0.5, old.gap < 60 { proxy.scrollTo("bottom", anchor: .bottom) }
                }
                .onChange(of: model.project?.messages.count) { withAnimation { proxy.scrollTo("bottom") } }
                .onChange(of: model.prompts.count) { withAnimation { proxy.scrollTo("bottom") } }
            }
            .id(model.selectedID)
            ChatNotices().padding(.horizontal, 12)
            ComposerView(text: $model.draft,
                         placeholder: model.canSteer ? "Add something while Claude works…" : model.selection != nil ? "What should change about this \(model.selection!.tag)?" : "Describe a change…",
                         minLines: 1, onSend: model.sendDraft)
                .padding([.horizontal, .bottom], 12)
                .padding(.top, 8)
        }
        .background(Color(nsColor: .controlBackgroundColor))
        .sheet(isPresented: $model.showTerminal) { TerminalSheet() }
    }
}

/// Where the transcript runs into the composer: a short fade instead of a hard cut.
private struct ChatBottomFade: View {
    static let height: CGFloat = 16

    var body: some View {
        LinearGradient(colors: [Color(nsColor: .controlBackgroundColor).opacity(0), Color(nsColor: .controlBackgroundColor)],
                       startPoint: .top, endPoint: .bottom)
            .frame(height: Self.height)
            .padding(.trailing, 12)        // leaves the scroll bar clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Above the composer: "the conversation is almost full" (with Compact / New conversation) and the Terminal log.
struct ChatNotices: View {
    @Environment(AppModel.self) private var model

    /// From this fill level on the notice shows (auto-compact, when on, acts later).
    static let warnAt = 0.75

    var body: some View {
        let ctx = model.currentContext
        let use = ctx?.use
        let commands = model.terminalRuns.count
        let full = use.map { $0.window > 0 && $0.fraction >= Self.warnAt } ?? false
        let show = full && !(ctx.map { model.dismissedContextWarnings.contains($0.session) } ?? true)
        if show || commands > 0 {
            VStack(alignment: .leading, spacing: 6) {
                if show, let use, let sid = ctx?.session {
                    let pct = Int((use.fraction * 100).rounded())
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("This conversation is \(pct)% full").font(.system(size: 12, weight: .semibold))
                            Text(Prefs.autoCompact && use.fraction < Prefs.autoCompactAt
                                 ? "Claude will summarise it before your next request at \(Int(Prefs.autoCompactAt * 100))%, or do it now."
                                 : "Summarise it so Claude keeps what matters and has room to work, or start fresh.")
                                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 6)
                        Button("Compact") { model.compactConversation() }
                            .disabled(model.isGenerating)
                        Button("New") { model.startNewConversation() }
                            .disabled(model.isGenerating)
                            .help("New conversation")
                        Button { model.dismissedContextWarnings.insert(sid) } label: { Image(systemName: "xmark") }
                            .buttonStyle(.plain).foregroundStyle(.secondary).help("Dismiss")
                    }
                    .controlSize(.small)
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.orange.opacity(0.3)))
                }
                if commands > 0 {
                    Button { model.showTerminal = true } label: {
                        Label("Terminal · \(commands) command\(commands == 1 ? "" : "s")", systemImage: "terminal")
                            .font(.system(size: 11.5)).foregroundStyle(.secondary)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Terminal (/terminal)")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
        }
    }
}

struct MessageRow: View {
    @Environment(AppModel.self) private var model
    let message: ChatMessage

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var content: some View {
        switch message.role {
        case "user":
            HStack {
                Spacer(minLength: 40)
                VStack(alignment: .trailing, spacing: 4) {
                    if let el = message.element {
                        HStack(spacing: 5) {
                            Image(systemName: "cursorarrow.and.square.on.square.dashed").foregroundStyle(Color.appAccent)
                            Text(el).font(.system(size: 11, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                        }
                        .font(.system(size: 11))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Color.appAccent.opacity(0.08), in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.appAccent.opacity(0.25)))
                        .help("This request was about the selected \(el)")
                    }
                    Text(message.text)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(Color.appAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    if let names = message.attached, !names.isEmpty {
                        ForEach(Array(names.enumerated()), id: \.offset) { _, name in
                            let ext = (name as NSString).pathExtension.lowercased()
                            Label(name, systemImage: ModelImport.extensions.contains(ext) ? "cube"
                                  : ["png", "jpg", "jpeg", "gif", "webp", "heic", "tiff"].contains(ext) || ext.isEmpty ? "photo" : "doc")
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                    } else if let n = message.attachments, n > 0 {   // older messages kept only the count
                        Label("\(n) attachment\(n == 1 ? "" : "s")", systemImage: "paperclip").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        case "command":
            VStack(alignment: .leading, spacing: 8) {
                MarkdownText(text: message.text, size: 12)
                if let c = message.copyText { CopyPromptButton(text: c) }
            }
                .padding(.horizontal, 10).padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.07)))
        case "note":
            VStack(alignment: .leading, spacing: 6) {
                Text(message.text).font(.caption).foregroundStyle(.tertiary)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                // A request that failed for the sign-in while this design wasn't on screen.
                if message.text.contains(ClaudeAuth.errorPrefix), ClaudeAuth.shared.warning == .signedOut { ClaudeSignInRetry() }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        default:
            VStack(alignment: .leading, spacing: 8) {
                if !(message.steps ?? []).isEmpty || message.duration != nil { WorkSummary(message: message) }
                MarkdownText(text: message.text)
                if message.truncated == true {
                    Label("Hit the length limit, so the design may be incomplete.", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange)
                }
                if let v = message.version, let idx = model.project?.index(ofNumber: v) {
                    let current = model.viewing == idx
                    Button { model.show(version: idx) } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "rectangle.portrait.on.rectangle.portrait")
                            Text("Version \(v)")
                        }
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .foregroundStyle(current ? Color.appAccent : .primary)
                        .background(current ? Color.appAccent.opacity(0.12) : Color.primary.opacity(0.05), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                ChangesButton(message: message)
            }
        }
    }
}

/// "3 files changed  +24 −9" under a reply; opens the full diff against the version it started from.
struct ChangesButton: View {
    @Environment(AppModel.self) private var model
    let message: ChatMessage
    @State private var showing = false

    var body: some View {
        if let p = model.project, let no = message.version, let i = p.index(ofNumber: no) {
            let new = p.versions[i]
            let old = message.baseVersion.flatMap { p.index(ofNumber: $0) }.map { p.versions[$0] }
            // The version it started from is still there (or it was the first): the diff can be shown.
            if message.baseVersion == nil || old != nil {
                let files = message.files ?? Workspace.changedPages(from: old, to: new)
                let st = stats(old: old, new: new, files: files)
                Button { showing = true } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus.forwardslash.minus")
                        Text(files.count == 1 ? files[0] : "\(files.count) files")
                        if st.added > 0 { Text("+\(st.added)").foregroundStyle(.green) }
                        if st.removed > 0 { Text("−\(st.removed)").foregroundStyle(.red) }
                    }
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Changes")
                .sheet(isPresented: $showing) {
                    VersionDiffSheet(title: old.map { _ in "Version \(message.baseVersion ?? 0) → \(no)" } ?? "Version \(no)", old: old, new: new, versionIndex: i)
                }
            }
        }
    }

    private func stats(old: DesignVersion?, new: DesignVersion, files: [String]) -> (added: Int, removed: Int) {
        var a = 0, r = 0
        for f in files {
            let before = Workspace.text(of: old, f)
            let after = Workspace.text(of: new, f)
            let s = LineDiff.stats(LineDiff.hunks(old: before, new: after, context: 0))
            a += s.added; r += s.removed
        }
        return (a, r)
    }
}

struct StreamingRow: View {
    @Environment(AppModel.self) private var model
    @AppStorage("liveOutputOpen") private var liveOpen = false

    var body: some View {
        let summary = model.replyText.trimmingCharacters(in: .whitespacesAndNewlines)
        let action = model.agentAction
        let writingCode = action.map { $0.hasPrefix("Writing ") || $0.hasPrefix("Editing ") } ?? false
        VStack(alignment: .leading, spacing: 10) {
            if !model.liveTranscript.plan.isEmpty { TodoCard(items: model.liveTranscript.plan, live: true) }
            if !model.liveTranscript.steps.isEmpty {
                LiveTranscript(steps: model.liveTranscript.steps)
            } else if !summary.isEmpty {
                Text(summary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            SteerPendingList()
            ForEach(model.prompts.filter { !$0.isQuestions }) { PermissionCard(request: $0) }
            // Live status card: phase, elapsed time and progress, ticking every second.
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                let elapsed = Int(ctx.date.timeIntervalSince(model.startedAt))
                let (icon, title, detail): (String, String, String) = {
                    if let note = model.codebaseNote { return ("chevron.left.forwardslash.chevron.right", note + "…", "Importing the codebase") }
                    let kb = String(format: "%.1f KB", Double(model.codeChars + model.liveCode.count) / 1024)
                    let touched = model.filesTouched.count
                    let done = touched > 0 ? "\(touched) file\(touched == 1 ? "" : "s") changed" : ""
                    if let a = action {
                        if a == "Planning" || a == "Updating the plan" {
                            let plan = model.liveTranscript.plan
                            return ("checklist", a + "…", plan.isEmpty ? "" : "\(plan.filter(\.done).count) of \(plan.count) done")
                        }
                        if a.hasPrefix("Writing ") {
                            return ("hammer", model.currentVersion == nil && touched == 0 ? "Building the design" : a,
                                    "\(String(format: "%.1f KB", Double(model.liveCode.count) / 1024)) written")
                        }
                        if a.hasPrefix("Editing ") {
                            return ("hammer", "Editing the design", "\(model.editCount) edit\(model.editCount == 1 ? "" : "s") so far")
                        }
                        let fromCodebase = model.project?.codebaseDir.map { a.contains(URL(fileURLWithPath: $0).lastPathComponent) } ?? false
                        return ("doc.text.magnifyingglass", a + "…", fromCodebase ? "Studying the codebase" : done)
                    }
                    switch model.phase {
                    case .starting: return ("bolt.horizontal", "Starting Claude…", "")
                    case .thinking: return ("brain", touched > 0 ? "Thinking" : "Thinking about the design",
                                            touched > 0 ? done : "This can take a minute")
                    case .writing: return ("text.bubble", touched > 0 ? "Wrapping up" : "Writing", touched > 0 ? "\(done) · \(kb)" : "")
                    }
                }()
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).font(.system(size: 13, weight: .medium))
                            .lineLimit(1).truncationMode(.tail)
                            .shimmer(model.phase != .writing || writingCode, style: model.phase == .writing ? .ai : .subtle)
                        let tokens = model.liveInputTokens + model.liveOutputTokens
                        let sub = [detail, tokens > 0 ? "\(LiveOutputPanel.short(tokens)) tokens" : ""].filter { !$0.isEmpty }
                        if !sub.isEmpty {
                            Text(sub.joined(separator: " · ")).font(.system(size: 11.5).monospacedDigit()).foregroundStyle(.secondary)
                                .lineLimit(1).truncationMode(.tail)
                                .help(tokens > 0 ? "Tokens so far: \(model.liveInputTokens) in, \(model.liveOutputTokens) out" : detail)
                        }
                    }
                    Spacer(minLength: 8)
                    Label(String(format: "%d:%02d", elapsed / 60, elapsed % 60), systemImage: icon)
                        .labelStyle(.titleAndIcon)
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(liveOpen ? 180 : 0))
                }
                .padding(10)
                .contentShape(Rectangle())
                .onTapGesture { withAnimation(.snappy(duration: 0.2)) { liveOpen.toggle() } }
                .help(liveOpen ? "Hide live output" : "Live output")
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            if liveOpen {
                LiveOutputPanel()
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }
}

/// Messages sent while Claude works, until it picks them up (at its next step).
struct SteerPendingList: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let waiting = model.steerPending.map { ($0.text, $0.detail, true) } + [model.queuedPrompt].compactMap { $0 }.map { ($0, String?.none, false) }
        ForEach(Array(waiting.enumerated()), id: \.offset) { _, item in
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Image(systemName: "clock").font(.system(size: 10)).foregroundStyle(.secondary).frame(width: 16)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.0).font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true)
                    Text(([item.1].compactMap { $0 } + [item.2 ? (model.variationJobs.isEmpty ? "Claude reads this at its next step" : "Each direction reads this at its next step") : "Runs when this request finishes"]).joined(separator: " · "))
                        .font(.system(size: 10.5)).foregroundStyle(.tertiary)
                }
            }
            .padding(.vertical, 5).padding(.horizontal, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
    }
}

/// Live view of a running generation: Claude's thinking and the raw output, following the newest text.
struct LiveOutputPanel: View {
    @Environment(AppModel.self) private var model
    @State private var tab = "output"

    var body: some View {
        let hasThinking = !model.thinkingText.isEmpty
        let hasActivity = !model.activityLog.isEmpty
        let shown: String = {
            switch tab {
            case "activity" where hasActivity: return "activity"
            case "thinking" where hasThinking: return "thinking"
            case "output" where !model.streamText.isEmpty || !model.liveCode.isEmpty: return "output"
            default:
                // Follow whatever is happening right now.
                if !model.streamText.isEmpty || !model.liveCode.isEmpty { return "output" }
                if model.phase == .thinking && hasThinking { return "thinking" }
                if hasActivity { return "activity" }
                return hasThinking ? "thinking" : "output"
            }
        }()
        let text = shown == "thinking" ? model.thinkingText
                 : shown == "activity" ? model.activityLog.map { $0.hasPrefix("⚠︎") ? $0 : "› " + $0 }.joined(separator: "\n")
                 : model.streamText + (model.liveCode.isEmpty ? "" : (model.streamText.isEmpty ? "" : "\n") + model.liveCode)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if hasThinking || hasActivity {
                    Picker("", selection: Binding(get: { shown }, set: { tab = $0 })) {
                        if hasActivity { Text("Activity").tag("activity") }
                        if hasThinking { Text("Thinking").tag("thinking") }
                        Text("Output").tag("output")
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize().controlSize(.small)
                } else {
                    Text("Output").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Text(stats).font(.system(size: 10.5).monospacedDigit()).foregroundStyle(.tertiary).lineLimit(1)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(text.isEmpty ? (model.phase == .starting ? "Starting Claude…" : "Claude is working…") : String(text.suffix(8000)))
                            .font(.system(size: 11, design: shown == "thinking" ? .default : .monospaced))
                            .foregroundStyle(text.isEmpty ? .tertiary : .secondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Color.clear.frame(height: 1).id("end")
                    }
                    .padding(10)
                }
                .frame(height: 240)
                .background(Color.black.opacity(0.18), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .onChange(of: text.count / 120) { proxy.scrollTo("end", anchor: .bottom) }
                .onAppear { proxy.scrollTo("end", anchor: .bottom) }
            }
        }
    }

    static func short(_ n: Int) -> String {
        n >= 1_000_000 ? String(format: "%.1fM", Double(n) / 1e6) : n >= 1000 ? String(format: "%.1fK", Double(n) / 1000) : "\(n)"
    }

    private var stats: String {
        let kb = String(format: "%.1f KB", Double(model.codeChars + model.liveCode.count) / 1024)
        let edits = model.editCount
        let pages = model.filesTouched.count
        var parts = [modelOptions.first { $0.id == model.model }?.label ?? model.model]
        if model.liveInputTokens + model.liveOutputTokens > 0 {
            parts.append("↑\(Self.short(model.liveInputTokens)) ↓\(Self.short(model.liveOutputTokens)) tokens")
        }
        parts.append(kb)
        if edits > 0 { parts.append("\(edits) edit\(edits == 1 ? "" : "s")") }
        if pages > 0 { parts.append("\(pages) file\(pages == 1 ? "" : "s")") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Composer

struct ComposerView: View {
    @Environment(AppModel.self) private var model
    @Binding var text: String
    var placeholder: String
    var minLines: Int
    var onSend: () -> Void
    /// Home: an example typed out by the caller, drawn over the empty field so it can fade (nil = plain placeholder).
    var animatedPlaceholder: String? = nil
    var animatedPlaceholderOpacity: Double = 1
    @FocusState private var focused: Bool
    @State private var dropping = false
    @State private var hoverSend = false
    @State private var slashIndex = 0

    /// Commands matching what's typed (shown above the field while typing "/…").
    private var slashMatches: [SlashCommand] { SlashCommand.matching(text) }

    /// Picks a suggested command: one that takes nothing runs at once, one with an argument waits for it.
    private func pickSlash(_ c: SlashCommand) {
        if c.argument.isEmpty { text = c.name; onSend() } else { text = c.name + " " }
        slashIndex = 0
    }

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 8) {
            if !slashMatches.isEmpty {
                SlashSuggestions(commands: slashMatches, selected: min(slashIndex, slashMatches.count - 1), pick: pickSlash)
            }
            if model.selection != nil || model.changeQuote != nil || !model.attachments.isEmpty || model.pendingCodebase != nil || !model.composerReferences.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        if let s = model.selection {
                            Chip(onRemove: { model.selection = nil }) {
                                Image(systemName: "cursorarrow.and.square.on.square.dashed").foregroundStyle(Color.appAccent)
                                Text(s.selector).font(.system(size: 11, design: .monospaced)).lineLimit(1).truncationMode(.head)
                            }
                            .frame(maxWidth: 260)
                        }
                        if let q = model.changeQuote {
                            Chip(onRemove: { model.changeQuote = nil }) {
                                Image(systemName: "plus.forwardslash.minus").foregroundStyle(Color.appAccent)
                                Text("\(q.file) · line \(q.hunk.newStart)").font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                            }
                            .frame(maxWidth: 260)
                            .help("Change in \(q.file)")
                        }
                        if let c = model.pendingCodebase {
                            Chip(onRemove: { model.pendingCodebase = nil }) {
                                Image(systemName: c.hasPrefix("/") ? "folder.fill" : "chevron.left.forwardslash.chevron.right")
                                    .foregroundStyle(Color.appAccent)
                                Text(CodebaseImporter.label(c)).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                            }
                            .frame(maxWidth: 260)
                            .help("Codebase")
                        }
                        ForEach(model.composerReferences) { r in
                            Chip(onRemove: { model.removeReference(r.id) }) {
                                Image(systemName: "link").foregroundStyle(Color.appAccent)
                                ProjectIcon(project: r, size: 14).foregroundStyle(.secondary)
                                Text(r.name).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                            }
                            .frame(maxWidth: 220)
                            .help(r.name)
                        }
                        ForEach(model.attachments) { a in
                            Chip(onRemove: { model.attachments.removeAll { $0.id == a.id } }) {
                                if a.isImage, let img = a.thumbnail {
                                    Image(nsImage: img).resizable().scaledToFill().frame(width: 20, height: 20)
                                        .clipShape(RoundedRectangle(cornerRadius: 4))
                                } else if a.loading {
                                    ProgressView().controlSize(.small).scaleEffect(0.7).frame(width: 16, height: 16)
                                } else {
                                    Image(systemName: a.isModel ? "cube" : a.mediaType == "application/pdf" ? "doc.richtext" : "doc.text").foregroundStyle(.secondary)
                                }
                                Text(a.name).lineLimit(1).frame(maxWidth: 120)
                            }
                        }
                    }
                }
            }

            if let e = model.attachError {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(e).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button { model.attachError = nil } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                        .buttonStyle(.borderless).foregroundStyle(.secondary).accessibilityLabel("Dismiss")
                }
                .font(.system(size: 12))
            }

            let animated = model.pendingCodebase == nil ? animatedPlaceholder : nil
            TextField(model.pendingCodebase != nil ? "What should it build from this codebase? (leave empty to rebuild the main screens)"
                      : animated != nil ? "" : placeholder,
                      text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .lineLimit(minLines...10)
                .focused($focused)
                .shiftReturnNewline()
                .onSubmit {
                    // Enter on a partly typed command picks the highlighted suggestion.
                    let m = slashMatches
                    if !m.isEmpty, SlashCommand.parse(text) == nil { pickSlash(m[min(slashIndex, m.count - 1)]) } else { onSend() }
                }
                .onKeyPress(.tab) {
                    let m = slashMatches
                    guard !m.isEmpty else { return .ignored }
                    let c = m[min(slashIndex, m.count - 1)]
                    text = c.name + (c.argument.isEmpty ? "" : " "); slashIndex = 0
                    return .handled
                }
                .onKeyPress(.downArrow) {
                    guard !slashMatches.isEmpty else { return .ignored }
                    slashIndex = (min(slashIndex, slashMatches.count - 1) + 1) % slashMatches.count; return .handled
                }
                .onKeyPress(.upArrow) {
                    guard !slashMatches.isEmpty else { return .ignored }
                    slashIndex = (min(slashIndex, slashMatches.count - 1) + slashMatches.count - 1) % slashMatches.count; return .handled
                }
                .onChange(of: text) { slashIndex = 0 }
                .overlay(alignment: .topLeading) {
                    if let animated, text.isEmpty {
                        Text(animated)
                            .font(.system(size: 14))
                            .foregroundStyle(Color(nsColor: .placeholderTextColor))
                            .opacity(animatedPlaceholderOpacity)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }

            // Shrinks gracefully: full labels → shorter labels → icons only, so it always fits the column.
            ViewThatFits(in: .horizontal) {
                bottomRow(pill: .full, model: .full)
                bottomRow(pill: .full, model: .short)
                bottomRow(pill: .icon, model: .short)
                bottomRow(pill: .icon, model: .icon)
            }
        }
        .promptBox(focused: focused, dropping: dropping)
        .onDrop(of: [.image, .fileURL], isTargeted: $dropping) { model.handleImageDrop($0) }
        .onAppear { focused = true }
    }

    enum LabelSize { case full, short, icon }

    @ViewBuilder
    private func bottomRow(pill: LabelSize, model size: LabelSize) -> some View {
        @Bindable var model = model
        HStack(spacing: 8) {
            AddMenuButton()
            DesignSystemPill(compact: pill == .icon)
            PlanFirstToggle(compact: pill == .icon)
            if model.project == nil {
                DesignTypePill(compact: pill == .icon)
                VariationsPill(compact: pill == .icon)
            }
            Spacer(minLength: 4)
            if model.project != nil { ContextMeter(compact: size != .full) }
            Menu {
                Picker("Model", selection: $model.model) {
                    ForEach(modelOptions, id: \.id) { Text($0.label).tag($0.id) }
                }
                Picker("Effort", selection: $model.effort) {
                    ForEach(effortOptions, id: \.id) { Text($0.label).tag($0.id) }
                }
            } label: {
                let m = modelOptions.first { $0.id == model.model }?.label ?? ""
                let e = effortOptions.first { $0.id == model.effort }?.label ?? ""
                switch size {
                case .full: Text("\(m) · \(e)").font(.system(size: 12))
                case .short: Text(m).font(.system(size: 12))
                case .icon: Image(systemName: "cpu")
                }
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(size == .icon ? .hidden : .visible)
            .fixedSize()
            .foregroundStyle(.secondary)
            .help("Model & effort")

            if model.isGenerating && model.canSteer && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button { onSend() } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Color.appAccent))
                }
                .buttonStyle(.plain)
                .help("Send now (↩)")
            }
            Button { if model.isGenerating { model.stop() } else { onSend() } } label: {
                    if model.isGenerating {
                        GeneratingOrb(hovering: hoverSend)
                    } else {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(sendEnabled ? Color.appAccent : Color.secondary.opacity(0.35)))
                    }
                }
                .buttonStyle(.plain)
                .onHover { hoverSend = $0 }
                .disabled(!sendEnabled)
                .keyboardShortcut(.return, modifiers: .command)
                .help(model.isGenerating ? "Stop" : "Send (⌘↩)")
                .accessibilityLabel(model.isGenerating ? "Stop" : "Send")
        }
    }

    private var sendEnabled: Bool {
        model.isGenerating || model.pendingCodebase != nil || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// How full the design's Claude conversation is, with Compact and Start New Conversation.
struct ContextMeter: View {
    @Environment(AppModel.self) private var model
    var compact = false

    var body: some View {
        let ctx = model.currentContext
        let use = ctx?.use
        let f = use?.fraction ?? 0
        let tint: Color = f >= 0.8 ? .orange : .secondary
        Menu {
            if let use {
                Text("\(Int((f * 100).rounded()))% of the context used (\(Transcript.k(use.used)) of \(Transcript.k(use.window)) tokens)")
            } else if ctx == nil {
                Text(model.project?.freshSession == true ? "The next request starts a new conversation" : "No conversation yet")
            } else {
                Text("Context size shows after the next request")
            }
            Divider()
            Button("Compact Conversation") { model.compactConversation() }
                .disabled(model.isGenerating || ctx == nil)
            Button("Start New Conversation") { model.startNewConversation() }
                .disabled(model.isGenerating || ctx == nil)
        } label: {
            HStack(spacing: 4) {
                ZStack {
                    Circle().stroke(Color.secondary.opacity(0.25), lineWidth: 2)
                    Circle().trim(from: 0, to: max(0.02, f)).stroke(tint, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .frame(width: 12, height: 12)
                if !compact, use != nil { Text("\(Int((f * 100).rounded()))%").font(.system(size: 11).monospacedDigit()) }
            }
            .foregroundStyle(tint)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(use.map { _ in "Context: \(Int((f * 100).rounded()))% used" } ?? "Conversation")
    }
}

/// Composer menu: which design system the next request uses (per design; on Home it sets the default).
struct DesignSystemPill: View {
    @Environment(AppModel.self) private var model
    var compact = false

    var body: some View {
        let current = model.systems.doc(model.composerSystemID)
        Menu {
            Picker("Design system", selection: Binding(get: { model.composerSystemID }, set: { model.composerSystemID = $0 })) {
                Text("None").tag("none")
                ForEach(model.systems.systems) { d in Text(d.name).tag(d.id) }
            }
            .pickerStyle(.inline)
            Divider()
            Button("Manage Design Systems…") { model.openSystems() }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: current != nil ? "swatchpalette.fill" : "swatchpalette").font(.system(size: 11))
                if !compact {
                    Text(current?.name ?? "No design system").font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                        .frame(maxWidth: 140, alignment: .leading)
                }
            }
            .foregroundStyle(current != nil ? Color.appAccent : Color.secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .padding(.horizontal, 8).frame(height: 22)
        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(current != nil ? Color.appAccent.opacity(0.13) : Color.primary.opacity(0.05)))
        .help((model.project == nil ? "Design system for new designs" : "Design system for this design") + ": " + (current?.name ?? "none"))
    }
}

/// Toolbar button showing the version being viewed; opens the version list.
struct VersionsButton: View {
    @Environment(AppModel.self) private var model
    @State private var open = false

    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 8) {
                accentSymbol("clock.arrow.circlepath")
                Text(model.viewing != nil ? "Version \(model.currentVersionNumber)" : "No versions")
            }
            .padding(.horizontal, 10).padding(.vertical, 2)
        }
        .help("Versions (⌘[ ⌘])")
        .popover(isPresented: $open, arrowEdge: .bottom) { VersionsList { open = false } }
    }
}

/// Every version of the design, newest first: click to view, hover to delete (with undo).
struct VersionsList: View {
    @Environment(AppModel.self) private var model
    var close: () -> Void
    @State private var hovered: Int?

    var body: some View {
        let versions = model.project?.versions ?? []
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Versions").font(.system(size: 13, weight: .semibold))
                Text("\(versions.count)").font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 8)

            if let d = model.lastDeletedVersion, d.projectID == model.selectedID {
                HStack(spacing: 8) {
                    Image(systemName: "trash").foregroundStyle(.secondary)
                    Text("Version \(d.version.number ?? d.index + 1) deleted").font(.system(size: 12))
                    Spacer()
                    Button("Undo") { model.undoDeleteVersion() }
                        .buttonStyle(.borderless).fontWeight(.semibold).foregroundStyle(Color.appAccent)
                }
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .padding(.horizontal, 8).padding(.bottom, 6)
            }

            Divider()
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(Array(versions.enumerated()).reversed(), id: \.offset) { i, v in
                        row(i, v, canDelete: versions.count > 1)
                    }
                }
                .padding(6)
            }
            .frame(maxHeight: 380)
        }
        .frame(width: 330)
    }

    private func row(_ i: Int, _ v: DesignVersion, canDelete: Bool) -> some View {
        let current = model.viewing == i
        let no = model.project?.number(at: i) ?? i + 1
        let modelName = v.model.flatMap { id in modelOptions.first { $0.id == id }?.label } ?? "By hand"
        return HStack(alignment: .top, spacing: 10) {
            Text("\(no)")
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(current ? Color.white : Color.secondary)
                .frame(width: 24, height: 24)
                .background(Circle().fill(current ? Color.appAccent : Color.primary.opacity(0.07)))
            VStack(alignment: .leading, spacing: 2) {
                Text(v.prompt.isEmpty ? "Version \(no)" : v.prompt)
                    .font(.system(size: 12.5, weight: current ? .semibold : .regular))
                    .lineLimit(2).truncationMode(.tail)
                Text("\(Date(timeIntervalSince1970: v.at / 1000).formatted(.relative(presentation: .named))) · \(modelName)\(v.isMultiPage ? " · \(v.pages?.count ?? 0) pages" : "")")
                    .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            if canDelete && hovered == i {
                Button { model.deleteVersion(i) } label: { Image(systemName: "trash").font(.system(size: 12)) }
                    .buttonStyle(.borderless).foregroundStyle(.red.opacity(0.85))
                    .help("Delete version \(no)")
            } else if current {
                Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.appAccent)
                    .padding(.top, 5)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(current ? Color.appAccent.opacity(0.10) : hovered == i ? Color.primary.opacity(0.05) : .clear))
        .contentShape(Rectangle())
        .onHover { hovered = $0 ? i : (hovered == i ? nil : hovered) }
        .onTapGesture { model.show(version: i); close() }
    }
}

/// The pending image attachments as removable chips (composer and Edit tab).
struct AttachmentChips: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(model.attachments) { a in
                    Chip(onRemove: { model.attachments.removeAll { $0.id == a.id } }) {
                        if a.loading {
                            ProgressView().controlSize(.small).scaleEffect(0.7).frame(width: 16, height: 16)
                        } else if a.isModel {
                            Image(systemName: "cube").foregroundStyle(.secondary)
                        } else if let img = a.thumbnail {
                            Image(nsImage: img).resizable().scaledToFill().frame(width: 20, height: 20)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                        }
                        Text(a.name).lineLimit(1).frame(maxWidth: 120)
                    }
                }
            }
        }
    }
}

struct Chip<Content: View>: View {
    var onRemove: () -> Void
    @ViewBuilder var content: Content
    var body: some View {
        HStack(spacing: 6) {
            content
            Button(action: onRemove) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                .buttonStyle(.borderless).foregroundStyle(.secondary)
                .help("Remove").accessibilityLabel("Remove")
        }
        .font(.system(size: 12))
        .padding(.leading, 7).padding(.trailing, 6).padding(.vertical, 4)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

/// The code editor's Close and Save in one pill, like the segmented one beside it.
/// Save, the main action, is filled once there is something to save.
struct CloseSaveGroup: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let on = model.codeIsDirty && !model.isGeneratingHere
        HStack(spacing: 0) {
            Button { if model.confirmLeaveCode() { model.openFile = nil } } label: { segment("Close", "xmark", .primary) }
                .help("Show design (⌥⌘U)")
            Button { model.saveCode() } label: {
                segment("Save", "square.and.arrow.down", on ? .white : .secondary)
                    .background { if on { Capsule().fill(Color.appAccent) } }
            }
            .disabled(!on)
            .help("Save as a new version (⌘S)")
        }
        .buttonStyle(.plain)
        .background {
            if #available(macOS 26.0, *) { Color.clear.glassEffect(.regular, in: Capsule()) }
            else { Capsule().fill(Color.primary.opacity(0.08)) }
        }
        .clipShape(Capsule())
    }

    private func segment(_ title: String, _ symbol: String, _ color: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
            Text(title).font(.system(size: 13, weight: .medium))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 14)
        .frame(height: 34)
        .contentShape(Capsule())
    }
}

/// The toolbar's middle switch: devices, or how to draw the object when a real 3D one is on the canvas.
struct ViewSwitch: View {
    @Environment(AppModel.self) private var model
    @AppStorage("defaultDevice") private var defaultDevice = "fill"
    @AppStorage("hiddenDevices") private var hiddenDevices = ""

    var body: some View {
        @Bindable var model = model
        if model.shows3D {
            ThreeMenu()
        } else {
            AccentSegmented(selection: $model.device,
                            items: Device.visible(hidden: hiddenDevices, defaultID: defaultDevice).map { ($0, $0.symbol, $0.label) })
        }
    }
}

// MARK: - Canvas

/// A short note on what the active mode does; it fades after a moment.
struct ModeHint: View {
    let text: String
    let symbol: String
    var tint = Color.secondary
    @State private var gone = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(text).lineLimit(1)
        }
        .font(.system(size: 12, weight: .medium))
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(.regularMaterial, in: Capsule())
        .padding(.horizontal, 20).padding(.top, 26)
        .opacity(gone ? 0 : 1)
        .allowsHitTesting(false)
        .task {
            try? await Task.sleep(for: .seconds(3))
            withAnimation(.easeOut(duration: 0.6)) { gone = true }
        }
    }
}

struct CanvasView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        ZStack(alignment: .top) {
            if let file = model.openFile {
                FileViewer(file: file)
            } else if model.showVariations && (!model.variationJobs.isEmpty || (model.project?.variations?.count ?? 0) > 1) {
                VariationsGrid()
            } else if model.currentHTML == nil {
                // Empty design: say what to do instead of a blank white page.
                VStack(spacing: 10) {
                    Image(systemName: "sparkles").font(.system(size: 28)).foregroundStyle(.tertiary)
                    Text(model.isGeneratingHere ? "Designing…" : model.directionPlan?.projectID == model.selectedID ? "Choose directions" : "No design yet")
                        .font(.system(size: 15, weight: .semibold))
                        .shimmer(model.isGeneratingHere)
                    Text(model.isGeneratingHere ? "Your design appears here as soon as Claude starts building it."
                         : model.directionPlan?.projectID == model.selectedID ? "Review the directions in the chat, then build them side by side."
                         : "Describe what you want in the chat and it will appear here.")
                        .font(.system(size: 12.5)).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(40)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(DotGrid())
            } else if model.isDeck {
                deckCanvas
            } else if model.isMotion {
                // Motion: the player fills the canvas (stage scaled to fit, controls along the bottom).
                VStack(spacing: 0) {
                    designPreview(zoom: 1)
                        .background(Color(red: 0.055, green: 0.055, blue: 0.063))
                    MotionBar()
                }
            } else if model.isPrint {
                // Documents and flyers: the pages at a zoom that fits them (or the user's own), scrolling vertically.
                GeometryReader { geo in
                    // The page always lays out at the same width (page + its margin). Zoomed in past the canvas width, the
                    // canvas scrolls sideways from the left edge; otherwise the pages sit centred.
                    let fullW = ((model.printPageSize?.width ?? 794) + 64) * model.printZoomValue
                    ScrollView(.horizontal, showsIndicators: false) {
                        let z = model.printZoomValue
                        // Zoomed out, the page is laid out at its full size in a view 1/zoom times as big, and only the
                        // picture is scaled down into the visible frame, so the layout can't change with the zoom.
                        let layoutW = (model.printPageSize?.width ?? 794) + 64
                        designPreview(zoom: z)
                            .frame(width: z < 1 ? layoutW : fullW, height: z < 1 ? geo.size.height / z : geo.size.height)
                            .frame(width: fullW, height: geo.size.height, alignment: .topLeading)
                            .clipped()
                            .frame(minWidth: geo.size.width)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .onAppear { model.printCanvasSize = CGSize(width: geo.size.width - 32, height: geo.size.height - 32) }
                    .onChange(of: geo.size) { _, s in model.printCanvasSize = CGSize(width: s.width - 32, height: s.height - 32) }
                    .overlay(alignment: .bottom) { if model.printPageCount > 1 { PagePager().padding(.bottom, 16) } }
                }
                .background(DotGrid())
            } else {
                GeometryReader { geo in
                    let device: Device = model.has3D ? .fill : model.device
                    let responsive = device == .responsive
                    // Responsive: the user's size, limited to the canvas (room left for the handles).
                    let maxSize = CGSize(width: geo.size.width - 56, height: geo.size.height - 64)
                    // Fixed devices render their real viewport width and scale down (page zoom) to fit.
                    // Tablet and mobile can be turned sideways (mobile 844×390, tablet 1180×820).
                    let land = model.landscape && (device == .tablet || device == .mobile)
                    let vw: CGFloat? = land ? (device == .mobile ? 844 : 1180) : device.width
                    let vh: CGFloat? = device == .mobile ? (land ? 390 : 844) : (land ? 820 : nil)
                    let zoom: CGFloat = vw.map { w in
                        min(1, (geo.size.width - 48) / w, vh.map { (geo.size.height - 48) / $0 } ?? 1)
                    } ?? 1
                    let w = responsive ? min(model.responsiveSize.width, maxSize.width)
                        : vw.map { $0 * zoom } ?? (geo.size.width - 32)
                    let h = responsive ? min(model.responsiveSize.height, maxSize.height)
                        : vh.map { $0 * zoom } ?? geo.size.height - (vw == nil ? 32 : 48)
                    designPreview(zoom: zoom)
                    .frame(width: max(w, 200), height: max(h, 200))
                    .clipShape(RoundedRectangle(cornerRadius: device == .mobile ? 36 : 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: device == .mobile ? 36 : 10, style: .continuous)
                            .strokeBorder(Color.black.opacity(0.08), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.08), radius: 16, y: 6)
                    .overlay {
                        if responsive {
                            ResizeHandles(size: CGSize(width: max(w, 200), height: max(h, 200)), maxSize: maxSize)
                        }
                    }
                    // Responsive previews hang from the top so the bottom handle follows the pointer 1:1.
                    .padding(.top, responsive ? 20 : 0)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: responsive ? .top : .center)
                    .animation(.spring(duration: 0.35), value: device)
                    .animation(.spring(duration: 0.35), value: model.landscape)
                }
                .background(DotGrid())
            }

            // Questions from Claude take over the canvas until they are answered.
            if let q = model.prompts.first(where: \.isQuestions) {
                QuestionsPanel(request: q).id(q.id).transition(.opacity)
            }

            // The empty state already says "Designing…", so the pill only shows over an existing design.
            if model.isGeneratingHere && !model.showCode && model.currentHTML != nil && !model.prompts.contains(where: \.isQuestions) {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(model.livePreview == nil ? "Designing…" : "Live preview, still writing…")
                        .font(.system(size: 12, weight: .medium))
                }
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.separator))
                .padding(.top, 26)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
            if !model.isGenerating && !model.showCode && !model.showVariations && model.openFile == nil
                && (!model.previewIssues.isEmpty || model.hasDirectEdits) {
                VStack(spacing: 10) {
                    Spacer()
                    if model.hasDirectEdits { DirectEditsPill() }
                    if !model.previewIssues.isEmpty { PreviewIssuesPill() }
                }
                .padding(.bottom, 22)
            }
            if model.editingText {
                ModeHint(text: "Click any text to edit it", symbol: "character.cursor.ibeam")
            }
            if model.commenting && !model.isGeneratingHere {
                ModeHint(text: "Click any element to comment on it", symbol: "plus.bubble", tint: .commentColor)
            }
            if let e = model.exporting, let id = model.selectedID, !model.hiddenExports.contains(id) {
                VStack {
                    Spacer()
                    ExportProgressPill(text: e, onHide: { withAnimation(.easeOut(duration: 0.2)) { _ = model.hiddenExports.insert(id) } },
                                       onCancel: { model.cancelExport() })
                }
                .padding(.bottom, model.isDeck ? 120 : 22)
                .transition(.opacity.combined(with: .offset(y: 8)))
            }
            if model.inspecting && model.pickingExport {
                ExportPickBanner()
            } else if model.inspecting {
                ModeHint(text: "Click any element to edit it", symbol: "cursorarrow")
            }
            if model.measuring {
                ModeHint(text: "Point anywhere to measure distances", symbol: "ruler")
            }
        }
        .animation(.easeOut(duration: 0.2), value: model.isGeneratingHere)
    }
}

extension CanvasView {
    /// The live preview of the design, wired to every mode (inspect, edit, comment, measure, deck).
    func designPreview(zoom: CGFloat) -> some View {
        WebPreview(html: model.currentHTML ?? "", inspecting: model.inspecting, measuring: model.measuring,
                   onNavigate: { model.openPage($0) }, reloadToken: model.reloadToken,
                   appearance: model.previewAppearance,
                   onIssues: { list in if !model.isGeneratingHere { model.previewIssues = list } },
                   editingText: model.editingText && !model.isGeneratingHere,
                   tweaks: model.isGeneratingHere ? [:] : model.tweakValues,
                   fonts: model.isGeneratingHere ? [] : Array(model.tweakFonts.values),
                   domSynced: model.domSyncedHTML,
                   onTextEdit: { model.applyTextEdit(old: $0, new: $1) },
                   editMode: model.isEditMode && !model.isGeneratingHere && !model.showVariations,
                   editState: model.editState, editScope: model.isEditMode ? model.editScope : nil,
                   onEdit: { if model.isEditMode { model.handleEditMessage($0) } },
                   selectedSelector: model.isEditMode ? model.editSelection?.selector : nil,
                   elementCSS: model.isGeneratingHere ? nil : model.liveElementCSS,
                   commands: model.previewCommands,
                   zoom: zoom, scaleOnly: model.isPrint,
                   scrollKey: "\(model.selectedID ?? "")|\(model.currentPage ?? "")",
                   scheme: model.previewScheme,
                   commenting: model.commenting && !model.isGeneratingHere,
                   pins: model.commentPins,
                   onComment: { ev in
                       switch ev {
                       case .add(let sel, let text, let send): model.addComment(sel, text: text, send: send)
                       case .focus(let id): if model.focusedComment == id { model.focusedComment = nil } else { model.focusComment(id) }
                       case .pick(let sel, let pt): model.commentDraft = CommentDraft(selection: sel, point: pt)
                       case .cancel: model.commentDraft = nil
                       }
                   },
                   deckSlide: model.isDeck ? model.deckSlide : nil,
                   onDeck: { ev in
                       switch ev {
                       case .index(let i): if model.deckSlide != i { model.deckSlide = i }
                       case .slides(let list): if model.deckSlides != list { model.deckSlides = list }
                       }
                   },
                   onMotion: model.isMotion ? { model.handleMotion($0) } : nil,
                   onPageSize: model.isPrint ? { size, count in
                       if model.printPageSize != size { model.printPageSize = size }
                       if model.printPageCount != count { model.printPageCount = count }
                   } : nil,
                   onlyPage: model.isPrint && model.printPageCount > 1 ? min(model.printPage, model.printPageCount - 1) : nil,
                   threeView: model.threeView,
                   on3D: { if model.has3D != $0 { model.has3D = $0 }; if !$0 { model.three = ThreeScene() } },
                   on3DEvent: { model.handle3D($0) },
                   threeSpin: model.threeSpin,
                   threeAnimate: model.threeAnimate,
                   threeStage: model.threeStage,
                   threeScript: model.shows3D ? model.threeScript : "",
                   onPageArrow: { model.stepPrintPage($0) },
                   clearBackdrop: model.isPrint) { sel in
            if model.pickingExport && model.inspecting {
                model.inspecting = false
                model.exportElement(sel)
            } else if model.isEditMode {
                model.editSelection = sel
            } else {
                model.selection = sel
                model.inspecting = false
            }
        }
        .overlay(alignment: .bottom) {
            if model.shows3D && model.three.animated { ThreeTimeline().padding(.bottom, 16) }
        }
        .overlay(alignment: .topLeading) {
            // Native comment box anchored at the click point (CSS px × page zoom = points).
            if let d = model.commentDraft {
                Color.clear.frame(width: 1, height: 1)
                    .popover(isPresented: Binding(get: { model.commentDraft != nil },
                                                  set: { if !$0, model.commentDraft != nil { model.closeCommentDraft() } }),
                             arrowEdge: .bottom) {
                        CommentComposer(draft: d).environment(model)
                    }
                    .padding(.leading, max(0, d.point.x * zoom))
                    .padding(.top, max(0, d.point.y * zoom))
                    .id("\(d.point.x),\(d.point.y)")
            }
        }
    }

    /// Decks: the slide on screen at 16:9, speaker notes and the filmstrip.
    var deckCanvas: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                let w = max(200, min(geo.size.width - 48, (geo.size.height - 40) * 16 / 9))
                designPreview(zoom: 1)
                    .frame(width: w, height: w * 9 / 16)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.black.opacity(0.08), lineWidth: 1))
                    .shadow(color: .black.opacity(0.10), radius: 16, y: 6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(DotGrid())
            if model.showSlideNotes && !model.isGeneratingHere { DeckNotesBar() }
            DeckThumbnailStrip()
        }
    }
}

/// Renders slide thumbnails in the background whenever the deck changes (debounced, skipped while generating).
struct DeckThumbnailStrip: View {
    @Environment(AppModel.self) private var model
    @State private var thumbs: [NSImage] = []
    @State private var rendering = false

    var body: some View {
        let source = model.isGeneratingHere ? nil : model.currentRenderedHTML
        DeckStrip(thumbs: thumbs, rendering: rendering)
            .task(id: source) {
                guard let source else { return }
                try? await Task.sleep(for: .milliseconds(thumbs.isEmpty ? 150 : 700))
                guard !Task.isCancelled else { return }
                rendering = true
                let imgs = await DeckRenderer.thumbnails(source, width: 240)
                if !Task.isCancelled { thumbs = imgs }
                rendering = false
            }
    }
}

/// Drag handles on the right edge, bottom edge and bottom-right corner of a Responsive preview,
/// with a "W × H px" readout while dragging.
struct ResizeHandles: View {
    @Environment(AppModel.self) private var model
    var size: CGSize        // the preview's displayed size
    var maxSize: CGSize     // the most the canvas can show
    @State private var start: CGSize?
    @State private var hover = false

    private enum Edge { case right, bottom, corner }
    private static let minSize = CGSize(width: 240, height: 240)

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false)
            // Right edge: the preview is centred horizontally, so it grows on both sides (2× the drag).
            grip(width: 6, height: 44)
                .frame(width: 18, height: max(size.height - 24, 40))
                .contentShape(Rectangle())
                .position(x: size.width + 11, y: size.height / 2)
                .pointerStyle(.frameResize(position: .trailing))
                .gesture(drag(.right))
            grip(width: 44, height: 6)
                .frame(width: max(size.width - 24, 40), height: 18)
                .contentShape(Rectangle())
                .position(x: size.width / 2, y: size.height + 11)
                .pointerStyle(.frameResize(position: .bottom))
                .gesture(drag(.bottom))
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(start != nil ? Color.white : Color.secondary)
                .frame(width: 20, height: 20)
                .background(Circle().fill(start != nil ? Color.appAccent : Color(nsColor: .controlBackgroundColor)))
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.12)))
                .contentShape(Circle())
                .position(x: size.width + 11, y: size.height + 11)
                .pointerStyle(.frameResize(position: .bottomTrailing))
                .gesture(drag(.corner))
        }
        .frame(width: size.width, height: size.height)
        .overlay(alignment: .top) {
            if start != nil {
                Text("\(Int(size.width)) × \(Int(size.height)) px")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Capsule().fill(Color.black.opacity(0.75)))
                    .padding(.top, 10)
                    .allowsHitTesting(false)
            }
        }
    }

    private func grip(width: CGFloat, height: CGFloat) -> some View {
        Capsule()
            .fill(start != nil ? Color.appAccent : Color.secondary.opacity(0.45))
            .frame(width: width, height: height)
    }

    private func drag(_ edge: Edge) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { v in
                let s = start ?? size
                if start == nil { start = size }
                var w = s.width, h = s.height
                if edge != .bottom { w = s.width + 2 * v.translation.width }
                if edge != .right { h = s.height + v.translation.height }
                model.responsiveSize = CGSize(
                    width: min(max(w, Self.minSize.width), maxSize.width).rounded(),
                    height: min(max(h, Self.minSize.height), maxSize.height).rounded())
            }
            .onEnded { _ in start = nil }
    }
}

struct DotGrid: View {
    var body: some View {
        Canvas { ctx, size in
            let step: CGFloat = 18
            var y: CGFloat = step / 2
            while y < size.height {
                var x: CGFloat = step / 2
                while x < size.width {
                    ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 1.4, height: 1.4)), with: .color(.primary.opacity(0.12)))
                    x += step
                }
                y += step
            }
        }
        .background(Color(nsColor: .underPageBackgroundColor))
    }
}

// MARK: - Small pieces

struct PillButtonStyle: ButtonStyle {
    @State private var hover = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5))
            .padding(.horizontal, 12).padding(.vertical, 6)
            .foregroundStyle(hover ? .primary : .secondary)
            .background(Color.primary.opacity(configuration.isPressed ? 0.10 : (hover ? 0.07 : 0.04)), in: Capsule())
            .onHover { hover = $0 }
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x + s.width > maxW, x > 0 { x = 0; y += rowH + spacing; rowH = 0 }
            x += s.width + spacing; rowH = max(rowH, s.height); widest = max(widest, x)
        }
        return CGSize(width: min(widest, maxW), height: y + rowH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x + s.width > bounds.maxX, x > bounds.minX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing; rowH = max(rowH, s.height)
        }
    }
}

// MARK: - Shimmer

enum ShimmerStyle { case subtle, ai, verify }

/// Sweeps a glint across text every few seconds.
/// • .subtle: muted text with a soft primary-colour glint (thinking).
/// • .ai: an AI-style spectrum (cyan → blue → violet → rose → amber) with a bright core (building).
struct Shimmer: ViewModifier {
    var active: Bool
    var style: ShimmerStyle = .subtle

    private var period: Double { style == .subtle ? 2.4 : style == .verify ? 1.9 : 2.2 }
    private var sweep: Double { style == .subtle ? 1.1 : 1.3 }

    private var stops: [Gradient.Stop] {
        switch style {
        case .subtle:
            return [.init(color: .clear, location: 0), .init(color: Color.primary, location: 0.5), .init(color: .clear, location: 1)]
        case .ai:
            let cyan = Color(red: 0.13, green: 0.83, blue: 0.93)
            let blue = Color(red: 0.25, green: 0.52, blue: 1.0)
            let violet = Color(red: 0.55, green: 0.36, blue: 0.97)
            let rose = Color(red: 0.96, green: 0.36, blue: 0.62)
            let amber = Color(red: 0.99, green: 0.66, blue: 0.24)
            return [
                .init(color: .clear, location: 0),
                .init(color: cyan, location: 0.12),
                .init(color: blue, location: 0.28),
                .init(color: violet, location: 0.44),
                .init(color: Color.white, location: 0.52),     // bright core
                .init(color: rose, location: 0.62),
                .init(color: amber, location: 0.80),
                .init(color: .clear, location: 1),
            ]
        case .verify:
            // A cool green glint: checking, not creating.
            let mint = Color(red: 0.20, green: 0.84, blue: 0.62)
            let green = Color(red: 0.19, green: 0.78, blue: 0.35)
            let teal = Color(red: 0.12, green: 0.70, blue: 0.78)
            return [
                .init(color: .clear, location: 0),
                .init(color: teal, location: 0.2),
                .init(color: mint, location: 0.42),
                .init(color: Color.white, location: 0.52),
                .init(color: green, location: 0.64),
                .init(color: .clear, location: 1),
            ]
        }
    }

    func body(content: Content) -> some View {
        if active {
            content
                .foregroundStyle(style == .subtle ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.primary.opacity(0.55)))
                .overlay {
                    TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
                        let t = ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period)
                        let p = min(1, t / sweep)                       // 0…1 during the sweep, then rests
                        let eased = p < 1 ? 0.5 - cos(p * .pi) / 2 : 1  // ease in-out
                        GeometryReader { g in
                            let band = style == .subtle ? max(40, g.size.width * 0.45) : max(60, g.size.width * 0.6)
                            LinearGradient(stops: stops, startPoint: .leading, endPoint: .trailing)
                                .frame(width: band)
                                .offset(x: -band + (g.size.width + band) * eased)
                                .opacity(p < 1 ? 1 : 0)
                        }
                        .mask(content)
                        .allowsHitTesting(false)
                    }
                }
        } else {
            content
        }
    }
}

extension View {
    func shimmer(_ active: Bool = true, style: ShimmerStyle = .subtle) -> some View { modifier(Shimmer(active: active, style: style)) }
}

/// Bottom-of-canvas notice when the preview reports errors, with a one-click fix.
struct PreviewIssuesPill: View {
    @Environment(AppModel.self) private var model
    @State private var showList = false

    var body: some View {
        let n = model.previewIssues.count
        HStack(spacing: 10) {
            Button { showList.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text("\(n) problem\(n == 1 ? "" : "s") in the preview").font(.system(size: 12, weight: .medium))
                }
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showList, arrowEdge: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(model.previewIssues, id: \.self) { Text($0).font(.system(size: 11.5, design: .monospaced)).textSelection(.enabled) }
                }
                .padding(12).frame(maxWidth: 460, alignment: .leading)
            }
            Button("Fix") { model.fixIssues() }
                .buttonStyle(.borderedProminent).controlSize(.small)
            Button { model.previewIssues = [] } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)) }
                .buttonStyle(.plain).foregroundStyle(.secondary).help("Dismiss")
        }
        .padding(.leading, 12).padding(.trailing, 10).padding(.vertical, 6)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.separator))
        .shadow(color: .black.opacity(0.08), radius: 8, y: 2)
    }
}


/// The command list shown while typing "/" in the composer (↑↓ to move, Tab to complete, Enter to run).
struct SlashSuggestions: View {
    let commands: [SlashCommand]
    let selected: Int
    let pick: (SlashCommand) -> Void
    @State private var hovered: SlashCommand?

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(Array(commands.enumerated()), id: \.element) { i, c in
                Button { pick(c) } label: {
                    HStack(spacing: 8) {
                        Text(c.name).font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                        if !c.argument.isEmpty {
                            Text(c.argument).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(.tertiary)
                        }
                        Text(c.summary).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(i == selected ? Color.appAccent.opacity(0.14) : hovered == c ? Color.primary.opacity(0.05) : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovered = $0 ? c : (hovered == c ? nil : hovered) }
            }
        }
        .padding(.bottom, 4)
        .overlay(alignment: .bottom) { Divider() }
    }
}


/// The same translucent material the native sidebar uses.
struct SidebarMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .sidebar
        v.blendingMode = .behindWindow
        v.state = .followsWindowActiveState
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}
