import SwiftUI
import AppKit
import WebKit
import PDFKit

// MARK: - Documents and flyers
//
// Both are fixed-size printed pages: every page is a <section class="page"> sized in mm. The canvas shows them like a
// page viewer (the design's own screen styles), and the PDF export cuts out each page at its real paper size.

enum PrintDesign {
    static let documentPrompt = """
    ## This design is a printed DOCUMENT
    It is a multi-page document for print and PDF (a report, proposal, one-pager, CV, menu, booklet), not a website. These rules override the responsive, multi-page and interactivity guidance above.
    - The document is ONE file, index.html. Every page is a <section class="page" data-title="Short page title"> directly inside <body>, in order.
    - Paper size: A4 (210mm × 297mm) unless the user asks for another (US Letter 8.5in × 11in, A5, …). Size every .page exactly with width/height in mm or in, `overflow: hidden`, and `position: relative`. Use the same size for every page.
    - Content must fit inside its page: nothing may overflow or be cut off. When text gets long, continue on a new page; never rely on automatic page breaks. Keep generous margins (≥ 15mm; ≥ 10mm safe area from every edge).
    - Screen view: show the pages centred in a column with a 24px gap, 24px padding around them and a soft shadow, like a PDF viewer. Do NOT paint a background on <html> or <body>: the app draws its own canvas behind the pages. No transforms or scaling of the pages.
    - Print: add `@page { size: <width> <height>; margin: 0 }` and `@media print { .page { box-shadow: none; margin: 0; break-after: page; } }`.
    - Typography for reading on paper: body 9.5–11pt (units: pt), line-height 1.4–1.5, measure 60–75 characters. Clear heading hierarchy, running header or footer with page numbers on every page except the cover.
    - Use print-friendly structure: cover page, contents (for 5+ pages), sections, tables, pull quotes, charts as inline SVG, footnotes. Colour for hierarchy, not decoration; everything must still read in greyscale.
    - No interactive UI (no navigation, buttons or JS-driven views). Small scripts are fine only for generating content (e.g. a chart) and must not change layout after load.
    - "This page" / "the current page" means the page the user mentions or has selected.
    - Default to the length the content needs; for a vague request about 4–8 pages.
    """

    static let flyerPrompt = """
    ## This design is a printed FLYER
    It is a single printed piece (flyer, poster, postcard, handout, invitation), not a website. These rules override the responsive, multi-page and interactivity guidance above.
    - The flyer is ONE file, index.html: one <section class="page" data-title="Front"> directly inside <body>, plus an optional second page (data-title="Back") when the user asks for a back side or a postcard.
    - Paper size: A5 portrait (148mm × 210mm) unless the user asks for another (A4, A3 poster, A6 postcard, US Letter, square 210mm, …). Size every .page exactly with width/height in mm or in, `overflow: hidden`, `position: relative`.
    - Everything must fit inside the page, with a ≥ 8mm safe area from every edge for text and logos. Backgrounds and full-bleed images may run to the edge.
    - Screen view: show the page(s) centred with a 24px gap, 24px padding around them and a soft shadow. Do NOT paint a background on <html> or <body>: the app draws its own canvas behind the pages. No transforms or scaling of the page.
    - Print: add `@page { size: <width> <height>; margin: 0 }` and `@media print { .page { box-shadow: none; margin: 0; break-after: page; } }`.
    - Design for reading at arm's length or from a distance: one dominant message, a headline that reads in two seconds, the key facts (what, when, where, price) impossible to miss, one clear call to action (a URL, a phone number or a QR code as inline SVG).
    - Bold composition: big type, strong contrast, a clear visual hierarchy of three levels at most. Sizes in pt or mm. No interactive UI.
    - Don't invent facts the user didn't give (dates, prices, addresses): use clearly labelled placeholders like [Date] instead.
    """
}

/// Renders a document or flyer offscreen and cuts each .page out as a vector PDF page.
@MainActor
final class PrintRenderer: NSObject, WKNavigationDelegate {
    private let window: NSWindow
    private let web: WKWebView
    private var loadDone: (() -> Void)?
    private static let width: CGFloat = 1800   // wide enough for an A2 poster (1587px)

    private override init() {
        let size = NSSize(width: Self.width, height: 1200)
        web = WKWebView(frame: NSRect(origin: .zero, size: size), configuration: WKWebViewConfiguration())
        window = OffscreenWindow(contentRect: NSRect(x: -30000, y: -30000, width: size.width, height: size.height),
                          styleMask: .borderless, backing: .buffered, defer: false)
        super.init()
        web.navigationDelegate = self
        web.appearance = NSAppearance(named: .aqua)
        window.isReleasedWhenClosed = false
        window.isExcludedFromWindowsMenu = true
        window.contentView = web
        window.orderBack(nil)
    }

    private func close() {
        web.navigationDelegate = nil
        window.orderOut(nil)
        window.contentView = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loadDone?() }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { loadDone?() }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { loadDone?() }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.navigationType == .other ? .allow : .cancel)
    }

    private func load(_ html: String) async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            var resumed = false
            let finish = { if !resumed { resumed = true; c.resume() } }
            loadDone = finish
            web.loadHTMLString(html, baseURL: URL(string: "https://preview.local/"))
            Task { @MainActor in try? await Task.sleep(for: .seconds(12)); finish() }
        }
        loadDone = nil
        _ = await js("document.fonts ? document.fonts.ready.then(() => 1) : 1")
        try? await Task.sleep(for: .milliseconds(500))
    }

    @discardableResult
    private func js(_ script: String, timeout: Double = 8) async -> Any? {
        await withCheckedContinuation { (c: CheckedContinuation<Any?, Never>) in
            var done = false
            let finish: (Any?) -> Void = { v in if !done { done = true; c.resume(returning: v) } }
            web.callAsyncJavaScript("return await (async () => { return \(script); })()", arguments: [:], in: nil, in: .page) { r in
                finish(try? r.get())
            }
            Task { @MainActor in try? await Task.sleep(for: .seconds(timeout)); finish(nil) }
        }
    }

    /// Each page's rectangle in the document, in CSS px. Without .page sections the whole body is one page.
    private func pageRects() async -> [(capture: CGRect, size: CGSize)] {
        let script = """
        (() => {
          const s = document.createElement('style');
          s.textContent = '.page{box-shadow:none!important;border-radius:0!important;transform:none!important}';
          document.head.appendChild(s);
          let els = [...document.querySelectorAll('section.page, .page')].filter(e => !e.parentElement.closest('.page'));
          if (!els.length) els = [document.body];
          return els.map(e => { const r = e.getBoundingClientRect();
            return [r.left + scrollX, r.top + scrollY, r.width, r.height]; });
        })()
        """
        let list = await js(script) as? [[NSNumber]] ?? []
        return list.compactMap { a -> (capture: CGRect, size: CGSize)? in
            guard a.count == 4 else { return nil }
            // Snap inward to whole pixels so no sliver of the grey backdrop shows at a centred page's edge.
            let x0 = ceil(a[0].doubleValue), y0 = ceil(a[1].doubleValue)
            let x1 = floor(a[0].doubleValue + a[2].doubleValue), y1 = floor(a[1].doubleValue + a[3].doubleValue)
            guard x1 - x0 > 1, y1 - y0 > 1 else { return nil }
            return (CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0), CGSize(width: a[2].doubleValue, height: a[3].doubleValue))
        }
    }

    private func pdf(_ rect: CGRect) async -> Data? {
        let cfg = WKPDFConfiguration()
        cfg.rect = rect
        return await withCheckedContinuation { c in
            web.createPDF(configuration: cfg) { r in c.resume(returning: try? r.get()) }
        }
    }

    static func exportPDF(_ html: String, title: String, to url: URL, progress: @escaping (Int, Int) -> Void) async throws {
        let r = PrintRenderer()
        defer { r.close() }
        await r.load(html)
        // Make the view as tall as the document so every page is laid out and can be captured.
        let height = (await r.js("document.documentElement.scrollHeight") as? NSNumber)?.doubleValue ?? 1200
        r.web.setFrameSize(NSSize(width: width, height: min(max(height, 400), 60000)))
        try? await Task.sleep(for: .milliseconds(200))
        let rects = await r.pageRects()
        guard !rects.isEmpty else { throw ClaudeError(message: "The design has no pages to export.") }

        // CSS px → pt (96 px = 72 pt), so an A4 page comes out at 595 × 842 pt.
        let scale: CGFloat = 0.75
        let out = NSMutableData()
        guard let consumer = CGDataConsumer(data: out as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: nil,
                                  [kCGPDFContextTitle: title, kCGPDFContextCreator: "Design Studio"] as CFDictionary)
        else { throw ClaudeError(message: "Couldn't create the PDF.") }
        var pages = 0
        for (i, page) in rects.enumerated() {
            try Task.checkCancellation()
            progress(i, rects.count)
            guard let d = await r.pdf(page.capture), let provider = CGDataProvider(data: d as CFData),
                  let doc = CGPDFDocument(provider), let pdfPage = doc.page(at: 1) else { continue }
            let src = pdfPage.getBoxRect(.mediaBox)
            var box = CGRect(x: 0, y: 0, width: (page.size.width * scale).rounded(), height: (page.size.height * scale).rounded())
            ctx.beginPage(mediaBox: &box)
            ctx.scaleBy(x: box.width / max(src.width, 1), y: box.height / max(src.height, 1))
            ctx.translateBy(x: -src.minX, y: -src.minY)
            ctx.drawPDFPage(pdfPage)
            ctx.endPage()
            pages += 1
        }
        ctx.closePDF()
        guard pages > 0 else { throw ClaudeError(message: "Couldn't render the pages to PDF.") }
        progress(rects.count, rects.count)
        guard out.write(to: url, atomically: true) else { throw ClaudeError(message: "Couldn't write the PDF.") }
    }
}

// MARK: - Zoom (documents and flyers replace the device switch with a zoom bar)

enum PrintZoom: Hashable {
    case fitWidth, fitPage, percent(Int)
}

extension AppModel {
    static let printZoomSteps = [25, 33, 50, 67, 75, 90, 100, 110, 125, 150, 175, 200, 250, 300, 400]

    /// Room around the pages at 100%: the document's own grey margin (24px each side) plus a little air.
    private static let printMargin: CGFloat = 64

    /// The page zoom the canvas shows documents and flyers at.
    var printZoomValue: CGFloat {
        let page = printPageSize ?? CGSize(width: 794, height: 1123)   // A4 until the page reports its size
        let canvas = printCanvasSize
        guard canvas.width > 50, canvas.height > 50 else { return 1 }
        let fitW = canvas.width / (page.width + Self.printMargin)
        let value: CGFloat
        switch printZoom {
        case .fitWidth: value = fitW
        case .fitPage: value = min(fitW, canvas.height / (page.height + Self.printMargin))
        case .percent(let p): value = CGFloat(p) / 100
        }
        return min(max(value, 0.1), 4)
    }

    var printZoomLabel: String {
        switch printZoom {
        case .fitWidth: "Fit Width"
        case .fitPage: "Fit Page"
        case .percent(let p): "\(p)%"
        }
    }

    func zoomIn() {
        let now = Int((printZoomValue * 100).rounded())
        printZoom = .percent(Self.printZoomSteps.first { $0 > now } ?? Self.printZoomSteps.last!)
    }

    func zoomOut() {
        let now = Int((printZoomValue * 100).rounded())
        printZoom = .percent(Self.printZoomSteps.last { $0 < now } ?? Self.printZoomSteps.first!)
    }
}

/// Toolbar zoom control for documents and flyers: − · Fit Width / Fit Page / percentages · +.
struct PrintZoomBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 6) {
            Button { model.zoomOut() } label: { Image(systemName: "minus").frame(width: 22, height: 22).contentShape(Rectangle()) }
                .buttonStyle(.borderless)
                .keyboardShortcut("-", modifiers: .command)
                .help("Zoom out (⌘−)").accessibilityLabel("Zoom out")
                .disabled(model.printZoomValue <= 0.26)
            Menu {
                Button("Fit Width") { model.printZoom = .fitWidth }.keyboardShortcut("0", modifiers: .command)
                Button("Fit Page") { model.printZoom = .fitPage }
                Divider()
                ForEach([50, 75, 100, 125, 150, 200, 300], id: \.self) { p in
                    Button("\(p)%") { model.printZoom = .percent(p) }
                }
            } label: {
                Text("\(Int((model.printZoomValue * 100).rounded()))%")
                    .font(.system(size: 12).monospacedDigit())
                    .frame(minWidth: 38)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(model.printZoomLabel + " (⌘0 fits the width)")
            Button { model.zoomIn() } label: { Image(systemName: "plus").frame(width: 22, height: 22).contentShape(Rectangle()) }
                .buttonStyle(.borderless)
                .keyboardShortcut("=", modifiers: .command)
                .help("Zoom in (⌘+)").accessibilityLabel("Zoom in")
                .disabled(model.printZoomValue >= 3.99)
        }
        .padding(.horizontal, 8)
        .tint(.primary)
        .foregroundStyle(.primary)
    }
}

/// Floating "‹ 2 / 5 ›" control for multi-page documents (one page is shown at a time; ← and → on the page work too).
struct PagePager: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let n = model.printPageCount, i = min(model.printPage, n - 1)
        HStack(spacing: 4) {
            Button { model.stepPrintPage(-1) } label: { Image(systemName: "chevron.left").frame(width: 26, height: 26).contentShape(Rectangle()) }
                .disabled(i <= 0).help("Previous page (←)").accessibilityLabel("Previous page")
            Text("\(i + 1) / \(n)").font(.system(size: 12, weight: .medium).monospacedDigit()).frame(minWidth: 44)
            Button { model.stepPrintPage(1) } label: { Image(systemName: "chevron.right").frame(width: 26, height: 26).contentShape(Rectangle()) }
                .disabled(i >= n - 1).help("Next page (→)").accessibilityLabel("Next page")
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.primary)
        .padding(.horizontal, 6)
        .modifier(PagerGlass())
    }
}

/// Liquid Glass capsule on macOS 26+, the old material pill before that.
private struct PagerGlass: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffect(.regular.interactive(), in: Capsule())
        } else {
            content
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.separator))
        }
    }
}
