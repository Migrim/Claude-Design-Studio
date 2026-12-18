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
                    detail
                        .toolbar { if model.sidebarHidden { ToolbarItem(placement: .navigation) { SidebarToggleButton() } } }
                        .overlay(alignment: .top) { Divider() }   // the line under the toolbar, also in full screen where the system draws none
                        .overlay { remoteCover }
                }
            }
        }
        .frame(minWidth: 980, minHeight: 620)
        .modifier(SidebarAutoHide(columns: $columns))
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
          .motion(.snappy(duration: 0.25), value: model.lastDeleted)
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
        .motion(.smooth(duration: 0.5), value: shown)
    }

    private var sidebar: some View {
        SidebarView()
            .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 320)
    }

    @ViewBuilder private var detail: some View {
        if model.page == .gallery || model.page == .systems || model.page == .assets {
            LibraryView()
        } else if case .component(let id) = model.page, model.assets.asset(id) != nil {
            ComponentScreen(id: id)
        } else if case .system(let id) = model.page, model.systems.doc(id) != nil {
            SystemEditorView(systemID: id)
        } else {
            HomeView()
        }
    }
}



/// Collapses the sidebar while a design is open (Settings → General) and brings it back on Start and Library.
private struct SidebarAutoHide: ViewModifier {
    @Environment(AppModel.self) private var model
    @AppStorage("autoHideSidebar") private var autoHide = false
    @Binding var columns: NavigationSplitViewVisibility

    func body(content: Content) -> some View {
        let open = model.project != nil
        content
            .onChange(of: open) { _, isOpen in
                if autoHide { columns = isOpen ? .doubleColumn : .all }
            }
            .background(SidebarWatcher { model.sidebarHidden = $0 })
    }
}


/// Reports whether the window's sidebar is collapsed, however that happened (the system toggle doesn't always
/// update the split view's visibility binding). The split view is rebuilt when a design opens, so it is looked up each time.
private struct SidebarWatcher: NSViewRepresentable {
    var changed: (Bool) -> Void

    func makeNSView(context: Context) -> NSView { Probe(changed: changed) }
    func updateNSView(_ nsView: NSView, context: Context) { (nsView as? Probe)?.changed = changed }

    private final class Probe: NSView {
        var changed: (Bool) -> Void
        private var timer: Timer?
        private var last: Bool?
        init(changed: @escaping (Bool) -> Void) { self.changed = changed; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            timer?.invalidate()
            guard window != nil else { return }
            timer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.check() }
            }
        }

        private func split(in v: NSView) -> NSSplitViewController? {
            if let sv = v as? NSSplitView, let c = sv.delegate as? NSSplitViewController { return c }
            for s in v.subviews { if let c = split(in: s) { return c } }
            return nil
        }

        private func check() {
            guard let root = window?.contentView, let item = split(in: root)?.splitViewItems.first else { return }
            let hidden = item.isCollapsed
            if hidden != last { last = hidden; changed(hidden) }
        }
    }
}
