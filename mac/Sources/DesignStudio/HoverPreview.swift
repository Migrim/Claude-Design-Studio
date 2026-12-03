import SwiftUI
import AppKit
import WebKit

// MARK: - Library hover previews
//
// Library cards show a still image. While the pointer rests on a card, the design itself is loaded in ONE shared web view
// and faded in over the still once it has rendered (so animations, shaders and motion pieces play). When the pointer
// leaves, it fades out and the page is unloaded. Only the card under the pointer ever runs a live page.

@MainActor
final class HoverPreviewHost: NSObject, WKNavigationDelegate {
    static let shared = HoverPreviewHost()

    /// The one web view, kept warm and moved into whichever card is being hovered.
    let web: WKWebView
    private var loadDone: (() -> Void)?
    private var generation = 0

    override init() {
        let cfg = WKWebViewConfiguration()
        cfg.mediaTypesRequiringUserActionForPlayback = .all   // never any sound from a preview
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: 1280, height: 800), configuration: cfg)
        super.init()
        web.navigationDelegate = self
        web.setValue(false, forKey: "drawsBackground")
    }

    /// Loads the page; `ready` is called once it has rendered (fonts loaded, a beat for images and entrance animations).
    /// A newer `load` or `unload` cancels it.
    func load(_ html: String, dark: Bool, ready: @escaping () -> Void) {
        generation += 1
        let mine = generation
        web.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        Task { @MainActor in
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                var resumed = false
                let finish = { if !resumed { resumed = true; c.resume() } }
                loadDone = finish
                web.loadHTMLString(html, baseURL: URL(string: "https://preview.local/"))
                Task { @MainActor in try? await Task.sleep(for: .seconds(6)); finish() }
            }
            guard mine == generation else { return }
            _ = try? await web.callAsyncJavaScript("document.fonts ? await document.fonts.ready : null", contentWorld: .page)
            try? await Task.sleep(for: .milliseconds(250))
            guard mine == generation else { return }
            ready()
        }
    }

    /// Stops the page (scripts, animations, WebGL) and forgets any pending `ready`.
    func unload() {
        generation += 1
        loadDone = nil
        web.loadHTMLString("", baseURL: nil)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loadDone?() }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { loadDone?() }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { loadDone?() }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.navigationType == .other ? .allow : .cancel)   // a preview never follows links
    }
}

/// Hosts the shared web view at the design's viewport size (scaled down by the caller).
private struct HoverWebContainer: NSViewRepresentable {
    var size: CGSize

    func makeNSView(context: Context) -> NSView {
        let box = NSView(frame: NSRect(origin: .zero, size: size))
        let web = HoverPreviewHost.shared.web
        web.removeFromSuperview()
        web.frame = box.bounds
        web.autoresizingMask = [.width, .height]
        box.addSubview(web)
        return box
    }
    func updateNSView(_ nsView: NSView, context: Context) {
        if nsView.frame.size != size { nsView.setFrameSize(size) }
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: ()) {
        let host = HoverPreviewHost.shared
        guard host.web.superview === nsView else { return }   // already moved to the next card
        host.web.removeFromSuperview()
        host.unload()
    }
}

/// The live page at its own viewport size, scaled into the card and faded in when it is ready. Not interactive: a click
/// still opens the design.
/// `cover`: fill the card (crops what doesn't fit); otherwise the whole page is shown on `backdrop`.
struct HoverLivePreview: View {
    let html: String
    var viewport = CGSize(width: 1280, height: 800)
    var cover = true
    var centered = false
    var backdrop: Color? = nil
    @State private var shown = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GeometryReader { g in
            let sx = g.size.width / viewport.width, sy = g.size.height / viewport.height
            let s = cover ? max(sx, sy) : min(sx, sy)
            ZStack(alignment: centered ? .center : .topLeading) {
                if let backdrop { backdrop }
                HoverWebContainer(size: viewport)
                    .frame(width: viewport.width, height: viewport.height)
                    .scaleEffect(s, anchor: .topLeading)
                    .frame(width: viewport.width * s, height: viewport.height * s, alignment: .topLeading)
            }
            .frame(width: g.size.width, height: g.size.height, alignment: centered ? .center : .topLeading)
            .clipped()
            .opacity(shown ? 1 : 0)
            .animation(.easeInOut(duration: 0.4), value: shown)
            .allowsHitTesting(false)
        }
        .task {
            HoverPreviewHost.shared.load(html, dark: scheme == .dark) { shown = true }
        }
    }
}
