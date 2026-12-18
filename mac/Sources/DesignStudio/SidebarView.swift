import SwiftUI
import UniformTypeIdentifiers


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
                    .buttonStyle(.plain).help("Clear search").accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 7))
        .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 6)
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
            sidebarList
                .safeAreaInset(edge: .top, spacing: 0) { searchField }   // inside the list's column, so the sidebar background runs up behind the toolbar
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
          if !model.sidebarHidden {
            ToolbarItem { SidebarToggleButton() }
            if #available(macOS 26.0, *) { ToolbarSpacer(.fixed) }   // splits the glass pill in two
            ToolbarItemGroup {
                Button { model.openGallery() } label: { Label("Library", systemImage: "square.grid.2x2") }
                    .help("Designs & design systems (⇧⌘D)")
                Button { model.homeDraft = ""; model.goHome() } label: { Label("New Design", systemImage: "square.and.pencil") }
                    .help("New design (⌘N)")
            }
          }
        }
        .toolbar(removing: .sidebarToggle)   // replaced by SidebarToggleButton, so it can sit in the same group
        .alert("New Project", isPresented: $newFolder) {
            TextField("Name", text: $newFolderTitle)
            Button("Create") { model.createFolder(named: newFolderTitle, adding: newFolderFor) }
            Button("Cancel", role: .cancel) {}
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
            Button { withMotion(.easeOut(duration: 0.15)) { open.wrappedValue.toggle() } } label: {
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
                .foregroundStyle(f.tint).font(.system(size: 12)).frame(width: 18)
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
            Menu("Color") {
                Button { model.setFolderColor(f.id, nil) } label: {
                    Label { Text("Default") } icon: { Image(nsImage: swatchImage(NSColor(Color.appAccent))) }
                }
                ForEach(FolderColor.allCases, id: \.self) { c in
                    Button { model.setFolderColor(f.id, c) } label: {
                        Label { Text(c.label) } icon: { Image(nsImage: swatchImage(c.nsColor)) }
                    }
                }
            }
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
                            VStack(alignment: .leading, spacing: 1) {
                                Text(p.name).lineLimit(1)
                                if model.exports[p.id] != nil, let eta = model.exportETAs[p.id] {
                                    Text(eta).font(.system(size: 10)).opacity(0.6).lineLimit(1)
                                }
                            }
                            // Hangs just under the name.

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
                        } else if SyncEngine.shared.enabled, SyncEngine.shared.collaborates(p) {
                            Image(systemName: "person.2.fill").font(.system(size: 10)).foregroundStyle(.tertiary)
                                .frame(width: 16, height: 16)
                                .help("Collaborating: readable on one-auth.net")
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
                        Divider()
                        Button("Share on One-Auth…") { model.shareOnWeb(p.id) }
                            .disabled(!SyncEngine.shared.enabled)
                        Menu("Privacy in the Cloud") {
                            Button { model.setCollab(p.id, false) } label: {
                                if SyncEngine.shared.collaborates(p) { Text("Private: encrypted") } else { Label("Private: encrypted", systemImage: "checkmark") }
                            }
                            Button { model.setCollab(p.id, true) } label: {
                                if SyncEngine.shared.collaborates(p) { Label("Collaborate: readable on One-Auth", systemImage: "checkmark") } else { Text("Collaborate: readable on One-Auth") }
                            }
                        }
                        .disabled(!SyncEngine.shared.enabled)
                        Divider()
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



/// A coloured dot that keeps its colour in a menu (menus tint plain symbols).
func swatchImage(_ color: NSColor) -> NSImage {
    let img = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { r in
        color.setFill(); NSBezierPath(ovalIn: r.insetBy(dx: 0.5, dy: 0.5)).fill(); return true
    }
    img.isTemplate = false
    return img
}
