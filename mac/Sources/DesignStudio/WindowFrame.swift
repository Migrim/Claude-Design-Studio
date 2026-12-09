import SwiftUI
import AppKit
import WebKit

/// Saves and restores the main window's size and position under a fixed name,
/// so it survives app updates (SwiftUI's own key changes whenever the view structure changes).
struct WindowFrameAutosave: NSViewRepresentable {
    var name: String

    func makeNSView(context: Context) -> NSView { Tracker(name: name) }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class Tracker: NSView {
        let name: String
        init(name: String) { self.name = name; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError() }

        private var toolbarWatch: NSKeyValueObservation?
        private var modeWatch: NSKeyValueObservation?

        /// Keeps the toolbar icon-only and hides "Icon and Text" from its context menu:
        /// with labels, the sidebar's buttons don't fit beside the window controls and AppKit
        /// moves them into the overflow menu, sometimes for good.
        private func lockIconOnly(_ w: NSWindow) {
            toolbarWatch = w.observe(\.toolbar, options: [.initial, .new]) { [weak self] w, _ in
                MainActor.assumeIsolated {
                    guard let tb = w.toolbar else { self?.modeWatch = nil; return }
                    tb.allowsDisplayModeCustomization = false
                    self?.modeWatch = tb.observe(\.displayMode, options: [.initial, .new]) { tb, _ in
                        MainActor.assumeIsolated {
                            if tb.displayMode != .iconOnly { tb.displayMode = .iconOnly }
                        }
                    }
                }
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let w = window, w.frameAutosaveName != name else { return }
            lockIconOnly(w)
            w.setFrameUsingName(name)          // restore if we saved one before (no-op otherwise)
            w.setFrameAutosaveName(name)       // keep saving under the stable name from now on
        }
    }
}

/// A hidden window that hosts a web view for rendering (thumbnails, PDF, deck export).
/// It lives far off-screen. AppKit normally drags any window back onto a screen when it is ordered
/// or resized, which showed up as a blank white window over the app, so refuse that here. In full screen macOS can
/// still bring it into view by other routes, so the window is also fully transparent: snapshots and PDFs are taken
/// from the web view itself and don't need the window to be visible.
final class OffscreenWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override var alphaValue: CGFloat { get { super.alphaValue } set { super.alphaValue = 0 } }
    override init(contentRect: NSRect, styleMask style: NSWindow.StyleMask, backing: NSWindow.BackingStoreType, defer flag: Bool) {
        super.init(contentRect: contentRect, styleMask: style, backing: backing, defer: flag)
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        collectionBehavior = [.transient, .ignoresCycle, .fullScreenNone]
        tabbingMode = .disallowed            // "prefer tabs in full screen" must not pull it into the app's window
        isExcludedFromWindowsMenu = true
        hasShadow = false
        alphaValue = 0
    }
}

/// A hidden window counts as not visible to WebKit: the page reports `document.hidden`, and `requestAnimationFrame`
/// never fires, so WebGL, canvas and script-driven animations stay blank in screenshots. Renderers that should
/// show such pages add this at document start: the page sees itself as visible and its frames run on a timer.
enum OffscreenShim {
    static let liveFramesJS = """
    (() => {
      try {
        Object.defineProperty(document, 'hidden', { get: () => false, configurable: true });
        Object.defineProperty(document, 'visibilityState', { get: () => 'visible', configurable: true });
      } catch (e) {}
      let id = 0; const timers = new Map();
      window.requestAnimationFrame = (cb) => { const h = ++id; timers.set(h, setTimeout(() => { timers.delete(h); try { cb(performance.now()); } catch (e) { setTimeout(() => { throw e; }); } }, 16)); return h; };
      window.cancelAnimationFrame = (h) => { clearTimeout(timers.get(h)); timers.delete(h); };
    })();
    """
    static var script: WKUserScript { WKUserScript(source: liveFramesJS, injectionTime: .atDocumentStart, forMainFrameOnly: true) }
}
