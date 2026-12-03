import SwiftUI
import AppKit

/// Asks before the *last* window closes while work is running or code edits are unsaved. Closing that window quits the
/// app, and asking only afterwards left "Keep Working" with no window to come back to. Everything else the window's
/// original delegate (SwiftUI's) handles is passed through untouched.
final class CloseGuard: NSObject, NSWindowDelegate {
    weak var original: NSWindowDelegate?

    @discardableResult
    static func install(on window: NSWindow) -> CloseGuard? {
        guard !(window.delegate is CloseGuard) else { return nil }
        let g = CloseGuard()
        g.original = window.delegate
        window.delegate = g
        return g
    }

    override func responds(to aSelector: Selector!) -> Bool { super.responds(to: aSelector) || (original?.responds(to: aSelector) ?? false) }
    override func forwardingTarget(for aSelector: Selector!) -> Any? { original?.responds(to: aSelector) == true ? original : nil }

    /// Another real window is open (the Settings window, say), so closing this one doesn't quit the app.
    private func otherWindowOpen(besides window: NSWindow) -> Bool {
        NSApp.windows.contains { w in
            w !== window && w.isVisible && w.canBecomeMain && w.styleMask.contains(.titled)
                && NSScreen.screens.contains { $0.frame.intersects(w.frame) }   // not an offscreen render window
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if let o = original, o.responds(to: #selector(NSWindowDelegate.windowShouldClose(_:))), o.windowShouldClose?(sender) == false { return false }
        guard !otherWindowOpen(besides: sender), !CommandLine.arguments.contains(where: { $0.hasPrefix("--") && $0.hasSuffix("test") && $0 != "--closetest" && $0 != "--windowtest" })
        else { return true }
        return MainActor.assumeIsolated {
            guard let m = AppModel.shared else { return true }
            return m.confirmLeaveCode() && m.confirmQuitWhileBusy()
        }
    }
}

/// Put in a window's content (`.background(WindowCloseGuard())`) to guard that window's close button.
struct WindowCloseGuard: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { GuardView() }
    func updateNSView(_ view: NSView, context: Context) {}

    final class GuardView: NSView {
        var guardRef: CloseGuard?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let w = window, guardRef == nil { guardRef = CloseGuard.install(on: w) }
        }
    }
}

/// Saves SwiftUI's openWindow action for AppDelegate.reopenWindowIfNone.
struct OpenWindowCapture: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Color.clear.onAppear { AppDelegate.openMainWindow = { openWindow(id: "main") } }
    }
}
