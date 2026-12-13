import SwiftUI
import AppKit
import WebKit
import AVFoundation
import CoreVideo
import PDFKit
import ImageIO
import UniformTypeIdentifiers

// MARK: - Formats

/// Everything a design can be exported as. The Export menu, File → Export As, `/export` and the tests all go through this.
enum ExportFormat: String, CaseIterable, Identifiable {
    case claudeCode, pdf, htmlZip, htmlStandalone, offlineZip, pptxEditable, pptxImages, png, jpg, webp, pngElement, jpgElement, webpElement, mp4, gif, glb, usdz, blender, cutout, turntable, share
    var id: String { rawValue }

    /// The picture format of the six picture cases, and whether it is the page or one picked element.
    var picture: PictureFormat? {
        switch self {
        case .png, .pngElement: .png
        case .jpg, .jpgElement: .jpg
        case .webp, .webpElement: .webp
        default: nil
        }
    }
    var isElement: Bool { self == .pngElement || self == .jpgElement || self == .webpElement }

    var title: String {
        switch self {
        case .claudeCode: "Handoff to Claude Code"
        case .pdf: "PDF"
        case .htmlZip: "Project HTML (.zip)"
        case .htmlStandalone: "Standalone HTML"
        case .offlineZip: "Offline site (.zip)"
        case .pptxEditable: "PowerPoint (editable)"
        case .pptxImages: "PowerPoint (slide images)"
        case .png: "Picture (PNG)"
        case .jpg: "Picture (JPG)"
        case .webp: "Picture (WEBP)"
        case .pngElement: "Element as PNG"
        case .jpgElement: "Element as JPG"
        case .webpElement: "Element as WEBP"
        case .mp4: "Video (MP4)"
        case .gif: "Animation (GIF)"
        case .glb: "3D model (GLB)"
        case .usdz: "3D for AR (USDZ)"
        case .blender: "Open in Blender"
        case .cutout: "Transparent picture (PNG)"
        case .turntable: "Turntable video (MP4)"
        case .share: "Share…"
        }
    }

    var icon: String {
        switch self {
        case .claudeCode: "claude"
        case .pdf: "doc.richtext"
        case .htmlZip: "doc.zipper"
        case .htmlStandalone: "chevron.left.forwardslash.chevron.right"
        case .offlineZip: "wifi.slash"
        case .pptxEditable, .pptxImages: "rectangle.on.rectangle"
        case .png, .jpg, .webp: "photo"
        case .pngElement, .jpgElement, .webpElement: "cursorarrow.click.2"
        case .mp4: "play.rectangle"
        case .gif: "square.stack.3d.forward.dottedline"
        case .glb: "cube"
        case .usdz: "arkit"
        case .blender: "blender"
        case .cutout: "cube.transparent"
        case .turntable: "rotate.3d"
        case .share: "square.and.arrow.up"
        }
    }

    func subtitle(_ t: DesignType) -> String {
        switch self {
        case .claudeCode: "Implement this design in code"
        case .pdf:
            switch t {
            case .presentation: "One page per slide, vector"
            case .document, .flyer: "At real paper size, vector"
            case .motion: "The frame on screen"
            default: "The whole page as one long page"
            }
        case .htmlZip: "Every page and file, links intact"
        case .htmlStandalone: "One self-contained file"
        case .offlineZip: "Fonts and images included, no internet needed"
        case .pptxEditable: "Text and shapes you can edit"
        case .pptxImages: t == .presentation ? "Each slide as a picture, with notes" : "Your pages as picture slides"
        case .png, .jpg, .webp:
            switch t {
            case .presentation: "A folder with one image per slide"
            case .document, .flyer: "One image per page"
            case .motion: "The frame on screen"
            default: "The whole page"
            }
        case .pngElement, .webpElement: "Isolated on a transparent canvas"
        case .jpgElement: "Isolated on white"
        case .mp4:
            switch t {
            case .motion: "The animation"
            case .presentation: "A slideshow of the deck"
            case .document, .flyer: "A slideshow of the pages"
            default: "Scrolls the page with its animations"
            }
        case .gif: "Also APNG and ProRes, with transparency"
        case .glb: "For Blender, game engines and the web"
        case .blender: "With its animation"
        case .cutout: "The model alone, 2048 px"
        case .turntable: "One full turn, 6 seconds"
        case .usdz: "Opens in Quick Look and on iPhone"
        case .share: "AirDrop, Mail, Messages…"
        }
    }

    func isAvailable(for t: DesignType) -> Bool {
        switch self {
        case .pptxEditable: t == .presentation
        case .pngElement, .jpgElement, .webpElement: t != .presentation
        case .glb, .usdz, .blender, .cutout, .turntable: t != .presentation && t != .wireframe && t != .motion
        default: true
        }
    }

    /// The menus' categories.
    static let groups: [(name: String, formats: [ExportFormat])] = [
        ("Code", [.claudeCode, .htmlStandalone, .htmlZip, .offlineZip]),
        ("Document", [.pdf, .pptxEditable, .pptxImages]),
        ("Image", [.png, .jpg, .webp, .pngElement, .jpgElement, .webpElement]),
        ("Video", [.mp4, .gif]),
        ("3D", [.glb, .usdz, .blender, .cutout, .turntable]),
    ]

    /// "/export pptx" → .pptxEditable …
    static func parse(_ word: String) -> ExportFormat? {
        switch word.lowercased() {
        case "code", "claude", "claudecode", "handoff": .claudeCode
        case "pdf": .pdf
        case "zip": .htmlZip
        case "html": .htmlStandalone
        case "offline": .offlineZip
        case "pptx", "powerpoint", "ppt": .pptxEditable
        case "pptx-images", "pptximages": .pptxImages
        case "png", "image", "images", "picture": .png
        case "jpg", "jpeg": .jpg
        case "webp": .webp
        case "element", "element-png": .pngElement
        case "element-jpg", "element-jpeg": .jpgElement
        case "element-webp": .webpElement
        case "mp4", "video": .mp4
        case "gif", "apng", "mov", "prores": .gif
        case "share": .share
        case "glb", "gltf", "3d": .glb
        case "usdz", "ar": .usdz
        case "blender": .blender
        case "cutout": .cutout
        case "turntable": .turntable
        default: nil
        }
    }
    static let slashChoices = "pdf|pptx|png|jpg|webp|element|element-jpg|element-webp|html|zip|offline|mp4|gif|apng|mov|glb|usdz|blender|cutout|turntable|code|share"
}

// MARK: - Picture formats

enum PictureFormat: String, CaseIterable, Identifiable {
    case png, jpg, webp
    var id: String { rawValue }
    var ext: String { rawValue }
    var label: String { rawValue.uppercased() }
    var utType: UTType { self == .png ? .png : self == .jpg ? .jpeg : (UTType("org.webmproject.webp") ?? UTType(filenameExtension: "webp") ?? .image) }
    var hasAlpha: Bool { self != .jpg }
    /// Menu subtitle for a picture of the whole design / of one element.
    var detail: String {
        switch self {
        case .png: "Lossless, keeps transparency"
        case .jpg: "Smallest for photos, no transparency"
        case .webp: "Small, keeps transparency"
        }
    }
}

extension Export {
    /// The `cwebp` encoder (Homebrew's `webp`): macOS can't write WebP itself.
    static func cwebp() -> String? { cwebpPath }
    /// Looked up once (the login-shell fallback is slow); `warmUp()` does it in the background at launch.
    private static let cwebpPath: String? = findCwebp()
    static func warmUp() { Task.detached(priority: .utility) { _ = cwebpPath } }
    private static func findCwebp() -> String? {
        for p in ["/opt/homebrew/bin/cwebp", "/usr/local/bin/cwebp", "/usr/bin/cwebp"] where FileManager.default.isExecutableFile(atPath: p) { return p }
        let sh = Process(); sh.executableURL = URL(fileURLWithPath: "/bin/zsh"); sh.arguments = ["-lc", "command -v cwebp"]
        let pipe = Pipe(); sh.standardOutput = pipe; sh.standardError = Pipe()
        guard (try? sh.run()) != nil else { return nil }
        let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        sh.waitUntilExit()
        return out.isEmpty || !FileManager.default.isExecutableFile(atPath: out) ? nil : out
    }

    static let webpMissing = "WEBP needs the cwebp tool. Install it with “brew install webp” in Terminal, or choose PNG or JPG."

    /// PNG data as another picture format (JPG is flattened onto white).
    static func convert(_ png: Data, to format: PictureFormat) throws -> Data {
        switch format {
        case .png: return png
        case .jpg:
            guard let src = NSBitmapImageRep(data: png), let cg = src.cgImage else { throw ClaudeError(message: "Couldn't read the image.") }
            let w = cg.width, h = cg.height
            guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
                                             hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
                  let ctx = NSGraphicsContext(bitmapImageRep: rep) else { throw ClaudeError(message: "Couldn't create the JPG.") }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = ctx
            NSColor.white.setFill()
            NSRect(x: 0, y: 0, width: w, height: h).fill()
            ctx.cgContext.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            NSGraphicsContext.restoreGraphicsState()
            guard let jpg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.92]) else { throw ClaudeError(message: "Couldn't create the JPG.") }
            return jpg
        case .webp:
            guard let tool = cwebp() else { throw ClaudeError(message: webpMissing) }
            let fm = FileManager.default
            let dir = fm.temporaryDirectory.appendingPathComponent("webp-\(UUID().uuidString)")
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: dir) }
            let inURL = dir.appendingPathComponent("in.png"), outURL = dir.appendingPathComponent("out.webp")
            try png.write(to: inURL)
            let p = Process(); p.executableURL = URL(fileURLWithPath: tool)
            p.arguments = ["-quiet", "-q", "92", "-alpha_q", "100", inURL.path, "-o", outURL.path]
            p.standardError = Pipe(); p.standardOutput = Pipe()
            try p.run(); p.waitUntilExit()
            guard p.terminationStatus == 0, let d = try? Data(contentsOf: outURL) else { throw ClaudeError(message: "cwebp couldn't create the WEBP.") }
            return d
        }
    }

    /// Re-encodes the PNG written at `url` (or every PNG in the folder at `url`) as `format`.
    static func convertInPlace(_ url: URL, to format: PictureFormat) throws {
        guard format != .png else { return }
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return }
        if isDir.boolValue {
            for f in try fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) where f.pathExtension.lowercased() == "png" {
                try convert(try Data(contentsOf: f), to: format).write(to: f.deletingPathExtension().appendingPathExtension(format.ext))
                try fm.removeItem(at: f)
            }
        } else {
            try convert(try Data(contentsOf: url), to: format).write(to: url)
        }
    }
}

// MARK: - Offscreen page renderer

/// A hidden web view at a chosen size, for exports that need a picture or PDF of a page (not a deck: DeckRenderer, and
/// documents: PrintRenderer, have their own).
@MainActor
final class PageRenderer: NSObject, WKNavigationDelegate {
    let window: NSWindow
    let web: WKWebView
    private var loadDone: (() -> Void)?
    static let maxHeight: CGFloat = 30000
    static let maxPixels: CGFloat = 16000

    init(width: CGFloat, height: CGFloat = 900, transparent: Bool = false, liveFrames: Bool = false, scripts: [WKUserScript] = []) {
        let size = NSSize(width: width, height: height)
        let config = WKWebViewConfiguration()
        if liveFrames { config.userContentController.addUserScript(OffscreenShim.script) }   // WebGL / canvas pages (not motion: it pauses its own timeline)
        scripts.forEach { config.userContentController.addUserScript($0) }
        web = WKWebView(frame: NSRect(origin: .zero, size: size), configuration: config)
        window = OffscreenWindow(contentRect: NSRect(x: -30000, y: -30000, width: size.width, height: size.height),
                                 styleMask: .borderless, backing: .buffered, defer: false)
        super.init()
        web.navigationDelegate = self
        web.appearance = NSAppearance(named: .aqua)
        if transparent {
            web.setValue(false, forKey: "drawsBackground")
            window.isOpaque = false
            window.backgroundColor = .clear
        }
        window.isReleasedWhenClosed = false
        window.isExcludedFromWindowsMenu = true
        window.contentView = web
        window.orderBack(nil)
    }

    func close() {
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

    func load(_ html: String) async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            var resumed = false
            let finish = { if !resumed { resumed = true; c.resume() } }
            loadDone = finish
            web.loadHTMLString(html, baseURL: URL(string: "https://preview.local/"))
            Task { @MainActor in try? await Task.sleep(for: .seconds(12)); finish() }
        }
        loadDone = nil
        _ = await js("document.fonts ? document.fonts.ready.then(() => 1) : 1")
        try? await Task.sleep(for: .milliseconds(600))   // images, late layout
    }

    @discardableResult
    func js(_ script: String, timeout: Double = 8) async -> Any? {
        await withCheckedContinuation { (c: CheckedContinuation<Any?, Never>) in
            var done = false
            let finish: (Any?) -> Void = { v in if !done { done = true; c.resume(returning: v) } }
            web.callAsyncJavaScript("return await (async () => { return \(script); })()", arguments: [:], in: nil, in: .page) { r in
                finish(try? r.get())
            }
            Task { @MainActor in try? await Task.sleep(for: .seconds(timeout)); finish(nil) }
        }
    }

    func setSize(_ size: NSSize) {
        window.setContentSize(size)
        web.setFrameSize(size)
    }

    /// Makes the view as tall as the document so all of it is laid out and can be captured. Returns the new size.
    func fitToContent() async -> CGSize {
        let h = (await js("Math.max(document.documentElement.scrollHeight, document.body ? document.body.scrollHeight : 0)") as? NSNumber)?.doubleValue ?? 900
        let size = NSSize(width: web.frame.width, height: min(max(h, 200), Self.maxHeight))
        setSize(size)
        try? await Task.sleep(for: .milliseconds(250))
        return size
    }

    /// Each `.page` section (documents, flyers), in CSS px; the whole body when there are none.
    func pageRects() async -> [CGRect] {
        let script = """
        (() => {
          if (!document.getElementById('ds-export-flat')) {
            const s = document.createElement('style'); s.id = 'ds-export-flat';
            s.textContent = '.page{box-shadow:none!important;border-radius:0!important;transform:none!important}';
            document.head.appendChild(s);
          }
          let els = [...document.querySelectorAll('section.page, .page')].filter(e => !e.parentElement.closest('.page'));
          if (!els.length) els = [document.body];
          return els.map(e => { const r = e.getBoundingClientRect(); return [r.left + scrollX, r.top + scrollY, r.width, r.height]; });
        })()
        """
        let list = await js(script) as? [[NSNumber]] ?? []
        return list.compactMap { a -> CGRect? in
            guard a.count == 4 else { return nil }
            let x0 = ceil(a[0].doubleValue), y0 = ceil(a[1].doubleValue)
            let x1 = floor(a[0].doubleValue + a[2].doubleValue), y1 = floor(a[1].doubleValue + a[3].doubleValue)
            guard x1 - x0 > 1, y1 - y0 > 1 else { return nil }
            return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
        }
    }

    /// The element's rectangle in the document (CSS px).
    func rect(of selector: String) async -> CGRect? {
        let script = """
        (() => { const e = document.querySelector(\(Export.jsString(selector))); if (!e) return null;
          const r = e.getBoundingClientRect(); return [r.left + scrollX, r.top + scrollY, r.width, r.height]; })()
        """
        guard let a = await js(script) as? [NSNumber], a.count == 4, a[2].doubleValue > 0, a[3].doubleValue > 0 else { return nil }
        return CGRect(x: a[0].doubleValue, y: a[1].doubleValue, width: a[2].doubleValue, height: a[3].doubleValue)
    }

    func snapshot(_ rect: CGRect, pixelWidth: Int) async -> NSImage? {
        let cfg = WKSnapshotConfiguration()
        cfg.rect = rect
        cfg.snapshotWidth = NSNumber(value: pixelWidth)
        cfg.afterScreenUpdates = true
        return await withCheckedContinuation { c in web.takeSnapshot(with: cfg) { img, _ in c.resume(returning: img) } }
    }

    /// PNG of `rect` (CSS px) at `scale` pixels per CSS px (reduced when the image would get huge).
    func png(_ rect: CGRect, scale: CGFloat) async -> Data? {
        let s = min(scale, Self.maxPixels / max(rect.width, rect.height, 1))
        let w = max(1, Int((rect.width * s).rounded())), h = max(1, Int((rect.height * s).rounded()))
        guard let img = await snapshot(rect, pixelWidth: w), let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        nonisolated(unsafe) let image = cg
        return await Task.detached(priority: .userInitiated) { Export.pngData(cg: image, width: w, height: h) }.value
    }

    func pdf(_ rect: CGRect) async -> Data? {
        let cfg = WKPDFConfiguration()
        cfg.rect = rect
        return await withCheckedContinuation { c in web.createPDF(configuration: cfg) { r in c.resume(returning: try? r.get()) } }
    }
}

// MARK: - Helpers

enum Export {
    /// A new folder for a file that has to outlive the export (it is handed to Blender or the share sheet). Folders
    /// older than a day are removed at launch (`sweepScratch`) and by Settings → Clear temporary files.
    static let scratchRoot = FileManager.default.temporaryDirectory.appendingPathComponent("DesignStudioExports")
    static func scratch(_ kind: String) -> URL { scratchRoot.appendingPathComponent("\(kind)-\(UUID().uuidString)") }
    static func sweepScratch() {
        let fm = FileManager.default, limit = Date().addingTimeInterval(-86_400)
        for f in (try? fm.contentsOfDirectory(at: scratchRoot, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
            if let d = try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, d < limit { try? fm.removeItem(at: f) }
        }
    }

    /// "Recording frame 3 of 10…" → 0.2 (two of ten are done).
    static func fraction(in progress: String) -> Double? {
        guard let r = progress.range(of: #"\d+ of \d+"#, options: .regularExpression) else { return nil }
        let n = progress[r].split(separator: " ").compactMap { Double($0) }
        guard n.count == 2, n[1] > 0 else { return nil }
        return min(max((n[0] - 1) / n[1], 0), 1)
    }

    /// The request that would put an export problem right, for the problems that lie in the design itself.
    static func fix(for problem: String) -> String? {
        switch problem {
        case ModelExport.shaderOnly:
            "The 3D export failed because the object is drawn with a custom WebGL shader. Rebuild it as a real Three.js mesh that looks as close to the current one as possible, so it can be exported as a 3D model."
        case ModelExport.notThree:
            "The 3D export failed because there is no Three.js scene on this page. Build the 3D objects with Three.js and real meshes, keeping the look, so they can be exported as a 3D model."
        case "The motion design has no stage to record.", "The motion design has no stage to capture.":
            "Export failed because the design has no stage. Put the whole animation inside one <section class=\"stage\"> as a motion design needs, without changing how it looks."
        case "The design has no pages to export.":
            "Export failed because the design has no pages. Structure it into page sections as this kind of design needs, without changing how it looks."
        case "The deck has no slides to export.":
            "Export failed because the deck has no slides. Structure it into slides as a presentation needs, without changing how it looks."
        default: nil
        }
    }

    static func jsString(_ s: String) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject: s, options: .fragmentsAllowed), let t = String(data: d, encoding: .utf8) else { return "\"\"" }
        return t
    }

    static func slug(_ s: String) -> String {
        let t = s.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? "design" : t
    }

    /// Same as `pngData(_:width:height:)`, from a CGImage; safe to call off the main thread.
    nonisolated static func pngData(cg: CGImage, width: Int, height: Int) -> Data? {
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let out = ctx.makeImage() else { return nil }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, out, nil)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }

    /// An image redrawn into a bitmap of exactly width × height pixels, as PNG.
    static func pngData(_ img: NSImage, width: Int, height: Int) -> Data? {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }
        rep.size = NSSize(width: width, height: height)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        img.draw(in: NSRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }

    static let stageJS = "(() => { const s = document.querySelector('.stage'); return s ? [parseInt(s.dataset.width) || 1920, parseInt(s.dataset.height) || 1080, parseFloat(s.dataset.duration) || 0] : null; })()"
}

/// Renders pages, documents and motion frames to PDF and PNG.
@MainActor
enum PageExport {
    /// Loads the design in a renderer sized for its type and runs `body` with it and the size of the whole design (CSS px).
    /// Motion designs show the frame at `seconds`; documents and flyers use their paper-wide canvas.
    static func session<T>(_ html: String, type: DesignType, width: CGFloat, seconds: Double = 0, transparent: Bool = false,
                           _ body: (PageRenderer, CGSize) async throws -> T) async throws -> T {
        if type == .motion {
            let alpha = transparent || Motion.isTransparent(html)
            let r = PageRenderer(width: 1920, height: 1080, transparent: alpha)
            defer { r.close() }
            await r.load(Motion.wrap(html, mode: .still(fraction: 0, seconds: seconds)))
            await r.js(Motion.outputJS(transparent: alpha))
            guard let d = await r.js(Export.stageJS) as? [NSNumber], d.count == 3 else { throw ClaudeError(message: "The motion design has no stage to capture.") }
            let size = NSSize(width: d[0].doubleValue, height: d[1].doubleValue)
            r.setSize(size)
            await r.js("window.dispatchEvent(new Event('resize')); 1")
            try? await Task.sleep(for: .milliseconds(250))
            return try await body(r, size)
        }
        let r = PageRenderer(width: type == .document || type == .flyer ? 1800 : width, transparent: transparent, liveFrames: true)
        defer { r.close() }
        await r.load(html)
        let size = await r.fitToContent()
        return try await body(r, size)
    }

    static func pagePDF(_ html: String, type: DesignType, width: CGFloat, seconds: Double, to url: URL) async throws {
        let data: Data = try await session(html, type: type, width: width, seconds: seconds) { r, size in
            guard let d = await r.pdf(CGRect(origin: .zero, size: size)) else { throw ClaudeError(message: "Couldn't render the PDF.") }
            return d
        }
        try data.write(to: url)
    }

    static func pagePNG(_ html: String, type: DesignType, width: CGFloat, seconds: Double, scale: CGFloat, to url: URL) async throws {
        let data: Data = try await session(html, type: type, width: width, seconds: seconds) { r, size in
            guard let d = await r.png(CGRect(origin: .zero, size: size), scale: scale) else { throw ClaudeError(message: "Couldn't render the image.") }
            return d
        }
        try data.write(to: url)
    }

    /// A folder of page-N.png (documents and flyers).
    static func pagePNGs(_ html: String, scale: CGFloat, to dir: URL, progress: @escaping (Int, Int) -> Void) async throws {
        try await session(html, type: .document, width: 1800) { r, _ in
            let rects = await r.pageRects()
            guard !rects.isEmpty else { throw ClaudeError(message: "The design has no pages to export.") }
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let digits = String(rects.count).count
            for (i, rect) in rects.enumerated() {
                try Task.checkCancellation()
                progress(i, rects.count)
                guard let d = await r.png(rect, scale: scale) else { continue }
                let num = String(repeating: "0", count: max(0, digits - String(i + 1).count)) + String(i + 1)
                try d.write(to: dir.appendingPathComponent("page-\(num).png"))
            }
        }
    }

    /// Hides everything but the element and what is inside it (page, backgrounds and all other elements), so a snapshot shows
    /// only the element on a transparent canvas. Returns the margin to keep for a shadow, or nil when the element isn't there.
    private static func isolateJS(_ selector: String) -> String {
        """
        (() => { const e = document.querySelector(\(Export.jsString(selector))); if (!e) return null;
          e.setAttribute('data-ds-iso', '');
          const st = document.createElement('style'); st.id = 'ds-iso-style';
          st.textContent = 'html,body{background:transparent!important}*,*::before,*::after{visibility:hidden!important}'
            + '[data-ds-iso],[data-ds-iso]::before,[data-ds-iso]::after,[data-ds-iso] *,[data-ds-iso] *::before,[data-ds-iso] *::after{visibility:visible!important}';
          document.head.appendChild(st);
          const shadow = [e, ...e.querySelectorAll('*')].some(x => getComputedStyle(x).boxShadow !== 'none' || getComputedStyle(x).filter !== 'none');
          return shadow ? 48 : 0; })()
        """
    }

    /// One element on an empty canvas: the page and everything around it is removed (transparent; JPG is flattened onto white),
    /// the element's own children stay.
    static func elementPNG(_ html: String, selector: String, type: DesignType, width: CGFloat, seconds: Double, scale: CGFloat, to url: URL) async throws {
        let data: Data = try await session(html, type: type, width: width, seconds: seconds, transparent: true) { r, size in
            guard let margin = (await r.js(isolateJS(selector)) as? NSNumber)?.doubleValue else { throw ClaudeError(message: "That element isn't on the page any more.") }
            guard var rect = await r.rect(of: selector) else { throw ClaudeError(message: "That element isn't on the page any more.") }
            if margin > 0 {
                let bounds = CGRect(origin: .zero, size: CGSize(width: max(size.width, rect.maxX), height: max(size.height, rect.maxY)))
                rect = rect.insetBy(dx: -margin, dy: -margin).intersection(bounds)
            }
            try? await Task.sleep(for: .milliseconds(120))
            guard let d = await r.png(rect, scale: scale) else { throw ClaudeError(message: "Couldn't render the element.") }
            return d
        }
        try data.write(to: url)
    }
}

