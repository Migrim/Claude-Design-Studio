import SwiftUI
import AppKit

/// What a click on the design does: use it as normal, leave a comment on an element, or edit an element.
enum CanvasTool: Hashable { case cursor, comment, edit }

extension AppModel {
    /// The mode the selector shows. Choosing one never swaps the left column, except to leave the Edit or
    /// Comments panel when going back to Cursor; Edit opens its panel only after an element is clicked.
    var canvasTool: CanvasTool {
        get { isEditMode ? .edit : commenting ? .comment : .cursor }
        set {
            switch newValue {
            case .cursor:
                editArmed = false; commenting = false; editSelection = nil
                if selection?.tag == "part", project?.ownKind != .shader3D { selection = nil; three.picked = [] }
                if leftPanel == .edit || leftPanel == .comments { leftPanel = .chat }
            case .comment:
                if leftPanel == .edit { leftPanel = .chat }
                editArmed = false; editSelection = nil
                keepPanelForComments = true; commenting = true; keepPanelForComments = false
            case .edit:
                commenting = false; commentDraft = nil
                if showCode { openFile = nil }
                measuring = false
                if leftPanel != .edit { editArmed = true }
            }
        }
    }
}

/// Cursor · Comment · Edit as one pill in the toolbar while the window is full screen. Only the selected mode shows its name.
struct CanvasToolSelector: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        AccentSegmented(selection: $model.canvasTool, items: [
            (.cursor, "cursorarrow", "Cursor"),
            (.comment, "bubble.left", "Comment"),
            (.edit, "pencil", "Edit"),
        ], titled: true, titleSelectedOnly: true, selectedWidth: 128)
    }
}

/// Tells whether the window this view is in is in full screen.
struct FullScreenReader: NSViewRepresentable {
    @Binding var isFullScreen: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        context.coordinator.attach(to: v) { isFullScreen = $0 }
        return v
    }
    func updateNSView(_ v: NSView, context: Context) {}

    @MainActor final class Coordinator {
        private var tokens: [NSObjectProtocol] = []
        private weak var window: NSWindow?
        func attach(to view: NSView, set: @escaping (Bool) -> Void) {
            // The view has no window yet while it is being made; look again on the next turn.
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self, let w = view?.window else { return }
                self.window = w
                set(w.styleMask.contains(.fullScreen))
                let nc = NotificationCenter.default
                for (name, value) in [(NSWindow.didEnterFullScreenNotification, true), (NSWindow.didExitFullScreenNotification, false)] {
                    self.tokens.append(nc.addObserver(forName: name, object: w, queue: .main) { _ in set(value) })
                }
            }
        }
        deinit { tokens.forEach { NotificationCenter.default.removeObserver($0) } }
    }
}
