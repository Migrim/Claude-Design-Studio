import SwiftUI
import WebKit

/// The design in an app window of its own (not the browser), optionally full screen.
enum PreviewSize { case standard, fill, desktop, phone }

/// Which designs are being presented in a window of their own. The canvas shows a placeholder for those instead of
/// a second live copy (two copies run animations, 3D and sound twice, and editing one while presenting the other is confusing).
@MainActor
@Observable
final class PresentingState {
    static let shared = PresentingState()
    struct Entry { var token: UUID; var front: () -> Void; var stop: () -> Void }
    private(set) var entries: [String: [Entry]] = [:]

    func isPresenting(_ id: String?) -> Bool { id.map { !(entries[$0]?.isEmpty ?? true) } ?? false }
    func begin(_ id: String, token: UUID, front: @escaping () -> Void, stop: @escaping () -> Void) {
        entries[id, default: []].append(Entry(token: token, front: front, stop: stop))
    }
    func end(_ id: String, token: UUID) {
        entries[id]?.removeAll { $0.token == token }
        if entries[id]?.isEmpty == true { entries[id] = nil }
    }
    func front(_ id: String) { entries[id]?.last?.front() }
    func stopAll(_ id: String) { for e in entries[id] ?? [] { e.stop() } }
}

/// Loads the design the way the canvas does (as a string on an https base, files inlined), so Three.js and models
/// work, and follows it while Claude is still designing.
@MainActor
final class PreviewWindow: NSObject, NSWindowDelegate, WKNavigationDelegate {
    private static var open: [PreviewWindow] = []
    private let window: NSWindow
    private let box: NSView
    private let source: (String?) -> String?   // the HTML now; nil = the page the canvas shows
    private var page: String?                  // a page reached by following a link
    private var shown: WKWebView?
    private var coming: WKWebView?
    private var html = ""
    private var stale = false
    private(set) var loads = 0
    private var design: String?
    private let token = UUID()

    @discardableResult
    static func open(title: String, fullscreen: Bool, size: PreviewSize = .standard, design: String? = nil, source: @escaping (String?) -> String?) -> PreviewWindow {
        let w = PreviewWindow(title: title, size: size, source: source)
        if let design {
            w.design = design
            PresentingState.shared.begin(design, token: w.token, front: { [weak w] in w?.window.makeKeyAndOrderFront(nil) }, stop: { [weak w] in w?.close() })
        }
        open.append(w)
        w.window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        if fullscreen { w.window.toggleFullScreen(nil) }
        return w
    }

    private init(title: String, size: PreviewSize, source: @escaping (String?) -> String?) {
        let screen = (NSApp.keyWindow?.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        // Content size: the page is laid out at exactly this width, so Phone really shows the mobile layout.
        let content: NSSize = switch size {
        case .standard: NSSize(width: 1280, height: 800)
        case .fill: NSSize(width: screen.width, height: screen.height - 28)
        case .desktop: NSSize(width: min(1440, screen.width), height: min(900, screen.height - 28))
        case .phone: NSSize(width: 390, height: min(844, screen.height - 28))
        }
        self.source = source
        box = NSView(frame: NSRect(origin: .zero, size: content))
        window = NSWindow(contentRect: NSRect(origin: .zero, size: content),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init()
        window.title = title
        window.isReleasedWhenClosed = false
        window.contentView = box
        window.delegate = self
        window.collectionBehavior = [.fullScreenPrimary]
        window.center()
        if size == .fill { window.setFrame(screen, display: false) }
        refresh()
    }

    /// Loads the current HTML behind the page on screen and swaps when it has drawn, so updates don't flash.
    private func refresh() {
        guard window.contentView != nil else { return }
        if coming != nil { stale = true; return }
        let next = withObservationTracking { source(page) } onChange: { [weak self] in
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(400))   // changes arrive in bursts
                self?.refresh()
            }
        }
        guard let next, next != html else { return }
        html = next
        let web = WKWebView(frame: box.bounds, configuration: WKWebViewConfiguration())
        web.autoresizingMask = [.width, .height]
        web.navigationDelegate = self
        coming = web
        box.addSubview(web, positioned: .below, relativeTo: shown)
        web.loadHTMLString(next, baseURL: URL(string: "https://preview.local/"))
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === coming else { return }
        Task {
            // Keep the place: scroll position and slide.
            let at = try? await shown?.callAsyncJavaScript("return [scrollY, window.__dsDeck ? window.__dsDeck.index() : 0]", contentWorld: .page) as? [Double]
            if let at, at.count == 2 {
                _ = try? await webView.callAsyncJavaScript("scrollTo(0, y); window.__dsDeck && window.__dsDeck.go(i)",
                                                           arguments: ["y": at[0], "i": at[1]], contentWorld: .page)
            }
            if shown != nil { try? await Task.sleep(for: .milliseconds(700)) }
            guard webView === coming else { return }
            shown?.removeFromSuperview()
            shown = webView; coming = nil; loads += 1
            window.makeFirstResponder(webView)
            if stale { stale = false; try? await Task.sleep(for: .seconds(1)); refresh() }
        }
    }

    /// Links between the design's pages work; links to the web open in the browser.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard action.navigationType == .linkActivated, let url = action.request.url else { decisionHandler(.allow); return }
        if url.host == "preview.local" {
            if url.pathExtension == "html" {
                decisionHandler(.cancel)
                page = url.lastPathComponent
                refresh()
            } else {
                decisionHandler(url.fragment != nil ? .allow : .cancel)
            }
        } else {
            decisionHandler(.cancel)
            if ["http", "https", "mailto"].contains(url.scheme ?? "") { NSWorkspace.shared.open(url) }
        }
    }

    func windowWillClose(_ notification: Notification) {
        if let design { PresentingState.shared.end(design, token: token); self.design = nil }
        window.contentView = nil
        Self.open.removeAll { $0 === self }
    }

    func close() { window.close() }
    func js(_ script: String) async -> Any? { try? await shown?.callAsyncJavaScript(script, contentWorld: .page) }
}

/// Toolbar "Present" button: a small popover with the ways to show the design.
struct PresentButton: View {
    @Environment(AppModel.self) private var model
    @State private var open = false

    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 4) {
                Text("Present")
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).opacity(0.6)
            }
        }
        .help("Present")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 0) {
                if model.supportsDeviceWindows {
                    Text("New Window").font(.system(size: 11, weight: .medium)).foregroundStyle(.tertiary)
                        .padding(.horizontal, 8).padding(.top, 4).padding(.bottom, 2)
                    row("macwindow", "Fill Screen", nil) { model.openInWindow(size: .fill) }
                    row("desktopcomputer", "Desktop", nil) { model.openInWindow(size: .desktop) }
                    row("iphone", "Phone", nil) { model.openInWindow(size: .phone) }
                    Divider().padding(.vertical, 4)
                } else {
                    row("macwindow", "Open in New Window", nil) { model.openInWindow() }
                }
                row("safari", "Present in Browser", "⇧⌘O") { model.openInBrowser() }
                row("arrow.up.left.and.arrow.down.right", "Fullscreen", model.isDeck ? "⌥⌘↩" : nil) { model.presentFullscreen() }
            }
            .padding(5)
            .frame(width: 230)
        }
    }

    private func row(_ icon: String, _ title: String, _ key: String?, _ action: @escaping () -> Void) -> some View {
        PresentRow(icon: icon, title: title, key: key) { open = false; action() }
    }

    private struct PresentRow: View {
        var icon: String, title: String, key: String?
        var action: () -> Void
        @State private var hover = false
        var body: some View {
            Button(action: action) {
                HStack(spacing: 9) {
                    Image(systemName: icon).font(.system(size: 12)).frame(width: 18).foregroundStyle(.secondary)
                    Text(title).font(.system(size: 13))
                    Spacer(minLength: 0)
                    if let key { Text(key).font(.system(size: 11)).foregroundStyle(.tertiary) }
                }
                .padding(.horizontal, 8).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 5).fill(hover ? Color.primary.opacity(0.07) : .clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hover = $0 }
        }
    }
}
