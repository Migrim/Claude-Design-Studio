import SwiftUI
import AppKit
import WebKit
import CryptoKit

// MARK: - Thumbnails
//
// Library and Home cards used to each run a live web view, so opening the Library rendered every
// visible design at once and the window stalled. Cards now show a still image instead: rendered
// one at a time in a single off-screen web view, kept in memory and on disk (keyed by the HTML,
// so a changed design gets a new one), with a placeholder while it's being made.

@MainActor @Observable
final class ThumbnailStore {
    static let shared = ThumbnailStore()

    private(set) var images: [String: NSImage] = [:]
    /// What to render: a page at a viewport size in light or dark, or a deck's first slide.
    struct Job { var key: String; var html: String; var size: CGSize; var dark: Bool; var deck: Bool }
    @ObservationIgnored private var pending: [Job] = []
    @ObservationIgnored private var requested: Set<String> = []
    @ObservationIgnored private var running = false
    @ObservationIgnored private lazy var renderer = ThumbnailRenderer()
    @ObservationIgnored private lazy var live = ThumbnailRenderer(live: true)

    nonisolated static var cacheFolder: URL { dir }

    nonisolated private static let dir: URL = {
        let u = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("DesignStudio/Thumbnails")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()

    /// A stable key for this HTML, viewport size and appearance.
    static func key(_ html: String, size: CGSize, dark: Bool, deck: Bool) -> String {
        let tag = "\(Int(size.width))x\(Int(size.height))|\(dark ? "dark" : "light")|\(deck ? "deck" : isLive(html) ? "gl" : "page")|"
        let d = SHA256.hash(data: Data(tag.utf8) + Data(html.utf8))
        return d.prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    /// 3D and shader pages only draw while frames run.
    nonisolated static func isLive(_ html: String) -> Bool { html.contains("WebGLRenderer") || html.contains("webgl") }

    /// Makes sure an image for `key` exists: from disk if it was rendered before, else queued for rendering.
    /// `html` is only evaluated when the image has to be rendered, so cards that are already cached stay cheap.
    func request(key: String, size: CGSize, dark: Bool, deck: Bool, html: @escaping () -> String) {
        guard images[key] == nil, !requested.contains(key) else { return }
        requested.insert(key)
        let file = Self.dir.appendingPathComponent(key + ".jpg")
        Task {
            let data = await Task.detached(priority: .userInitiated) { try? Data(contentsOf: file) }.value
            if let data, let img = NSImage(data: data) {
                images[key] = img
            } else {
                let job = Job(key: key, html: html(), size: size, dark: dark, deck: deck)
                pending.append(job)
                drain()
            }
        }
    }

    /// Renders queued thumbnails one after another (newest request first, so what's on screen wins).
    private func drain() {
        guard !running else { return }
        running = true
        Task {
            while let job = pending.popLast() {
                let page = job.deck ? nil : Self.isLive(job.html) ? live : renderer
                let img = if let page { await page.render(job.html, size: job.size, dark: job.dark) } else { await Self.deckThumbnail(job.html) }
                if let img {
                    images[job.key] = img
                    let file = Self.dir.appendingPathComponent(job.key + ".jpg")
                    if let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                       let jpg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.82]) {
                        Task.detached(priority: .utility) { try? jpg.write(to: file, options: .atomic) }
                    }
                } else {
                    requested.remove(job.key)   // failed: try again next time the card appears
                }
            }
            running = false
        }
    }

    /// A deck's first slide, rendered the way exports are (fonts loaded, slide laid out at full size).
    private static func deckThumbnail(_ html: String) async -> NSImage? {
        await DeckRenderer.with(html) { r in
            await r.go(0)
            return await r.snapshot(width: 720)
        }
    }

    /// Drops cached images when there are too many (keeps the newest 400).
    nonisolated static func trimDiskCache() {
        Task.detached(priority: .background) {
            let fm = FileManager.default
            let files = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            guard files.count > 400 else { return }
            let sorted = files.sorted {
                let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return a > b
            }
            sorted.dropFirst(400).forEach { try? fm.removeItem(at: $0) }
        }
    }
}

/// One reusable off-screen web view that turns HTML into an image.
@MainActor
private final class ThumbnailRenderer: NSObject, WKNavigationDelegate {
    private let window: NSWindow
    private let web: WKWebView
    private var loadDone: (() -> Void)?
    private let live: Bool

    /// `live`: for WebGL pages, which need frames in the hidden window and time to load their scene.
    init(live: Bool = false) {
        self.live = live
        let config = WKWebViewConfiguration()
        if live {
            config.userContentController.addUserScript(OffscreenShim.script)
            config.userContentController.addUserScript(WKUserScript(source: ModelExport.hookJS, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: 1280, height: 800), configuration: config)
        window = OffscreenWindow(contentRect: NSRect(x: -30000, y: -30000, width: 1280, height: 800),
                          styleMask: .borderless, backing: .buffered, defer: false)
        super.init()
        web.navigationDelegate = self
        web.appearance = NSAppearance(named: .aqua)
        window.isReleasedWhenClosed = false
        window.isExcludedFromWindowsMenu = true
        window.contentView = web
        window.orderBack(nil)
    }

    func render(_ html: String, size: CGSize, dark: Bool) async -> NSImage? {
        web.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)   // prefers-color-scheme follows the app, as before
        window.setContentSize(size)
        web.frame = NSRect(origin: .zero, size: size)
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            var resumed = false
            let finish = { if !resumed { resumed = true; c.resume() } }
            loadDone = finish
            web.loadHTMLString(html, baseURL: URL(string: "https://preview.local/"))
            Task { @MainActor in try? await Task.sleep(for: .seconds(8)); finish() }
        }
        loadDone = nil
        _ = try? await web.callAsyncJavaScript("document.fonts ? await document.fonts.ready : null", contentWorld: .page)
        if live {
            // Three.js arrives from the network: wait until a scene has been drawn (plain shaders draw at once).
            for _ in 0..<24 {
                let ready = try? await web.callAsyncJavaScript("return window.__ds3d.size > 0 || (!!window.__dsGL && !window.__THREE__)", contentWorld: .page)
                if ready as? Bool == true { break }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
        try? await Task.sleep(for: .milliseconds(700))   // images, entrance animations
        let config = WKSnapshotConfiguration()
        config.afterScreenUpdates = true
        config.rect = CGRect(origin: .zero, size: size)
        config.snapshotWidth = NSNumber(value: Double(min(size.width, 720)))
        let img = try? await web.takeSnapshot(configuration: config)
        web.loadHTMLString("", baseURL: nil)   // stop scripts and animations of the last design
        return img
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loadDone?() }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { loadDone?() }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { loadDone?() }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.navigationType == .other ? .allow : .cancel)   // never follow links
    }
}

/// A design rendered as a still image, with a placeholder until the image is ready.
/// `viewport` is the page size it is rendered at; the image fills the view from the top.
struct ThumbnailView: View {
    let html: () -> String
    /// A cheap stand-in for the HTML in the cache key (e.g. the version's content hash), so the page isn't built or hashed on every redraw.
    var identity: String? = nil
    var viewport = CGSize(width: 1280, height: 800)
    var alignment: Alignment = .top
    /// `html` is a deck (the design's HTML without the deck runtime): show its first slide.
    var deck = false
    /// true: the image covers the view (may crop); false: the whole image is shown on `backdrop`.
    var fill = true
    var backdrop: Color? = nil
    @State private var store = ThumbnailStore.shared
    @Environment(\.colorScheme) private var scheme

    init(html: @autoclosure @escaping () -> String, identity: String? = nil, viewport: CGSize = CGSize(width: 1280, height: 800),
         alignment: Alignment = .top, deck: Bool = false, fill: Bool = true, backdrop: Color? = nil) {
        self.html = html; self.identity = identity; self.viewport = viewport
        self.alignment = alignment; self.deck = deck; self.fill = fill; self.backdrop = backdrop
    }

    var body: some View {
        let dark = scheme == .dark && !deck
        let key = ThumbnailStore.key(identity ?? html(), size: viewport, dark: dark, deck: deck)
        GeometryReader { g in
            ZStack {
                if let backdrop { backdrop }
                if let img = store.images[key] {
                    Group {
                        if fill { Image(nsImage: img).resizable().scaledToFill() }
                        else { Image(nsImage: img).resizable().scaledToFit() }
                    }
                    .frame(width: g.size.width, height: g.size.height, alignment: deck ? .center : alignment)
                    .clipped()
                    .transition(.opacity)
                } else {
                    ThumbnailPlaceholder()
                        .transition(.opacity)
                }
            }
            .motion(.easeOut(duration: 0.25), value: store.images[key] != nil)
        }
        .task(id: key) { store.request(key: key, size: viewport, dark: dark, deck: deck, html: html) }
    }
}

/// A calm, pulsing page skeleton shown while a thumbnail is rendered.
struct ThumbnailPlaceholder: View {
    @State private var pulse = false

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            let bar = Color.primary.opacity(0.07)
            ZStack(alignment: .topLeading) {
                Color.primary.opacity(0.025)
                VStack(alignment: .leading, spacing: h * 0.06) {
                    HStack {
                        RoundedRectangle(cornerRadius: 3).fill(bar).frame(width: w * 0.16, height: h * 0.05)
                        Spacer()
                        ForEach(0..<3, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 3).fill(bar).frame(width: w * 0.08, height: h * 0.035)
                        }
                    }
                    Spacer().frame(height: h * 0.04)
                    RoundedRectangle(cornerRadius: 4).fill(bar).frame(width: w * 0.62, height: h * 0.09)
                    RoundedRectangle(cornerRadius: 4).fill(bar).frame(width: w * 0.44, height: h * 0.09)
                    RoundedRectangle(cornerRadius: 3).fill(bar).frame(width: w * 0.5, height: h * 0.04)
                    HStack(spacing: w * 0.03) {
                        ForEach(0..<3, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 5).fill(bar).frame(height: h * 0.18)
                        }
                    }
                }
                .padding(.horizontal, w * 0.07).padding(.vertical, h * 0.08)
            }
            .opacity(pulse ? 0.55 : 1)
        }
        .onAppear { withMotion(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { pulse = true } }
        .accessibilityLabel("Loading preview")
    }
}
