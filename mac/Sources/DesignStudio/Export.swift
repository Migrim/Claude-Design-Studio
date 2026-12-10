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

// MARK: - Video

enum MotionVideo {
    /// Records a motion design frame by frame (the player seeks every animation to the exact time) into a video or an
    /// animated picture. All formats but MP4 can keep a transparent background.
    enum Format: String, CaseIterable, Identifiable {
        case mp4, gif, apng, prores
        var id: String { rawValue }
        var label: String {
            switch self {
            case .mp4: "MP4 video"; case .gif: "GIF"; case .apng: "Animated PNG"; case .prores: "ProRes 4444 (.mov)"
            }
        }
        var ext: String { switch self { case .mp4: "mp4"; case .gif: "gif"; case .apng: "png"; case .prores: "mov" } }
        var utType: UTType { switch self { case .mp4: .mpeg4Movie; case .gif: .gif; case .apng: .png; case .prores: .quickTimeMovie } }
        var supportsAlpha: Bool { self != .mp4 }
        var isPicture: Bool { self == .gif || self == .apng }
        /// GIF delays are whole hundredths of a second, so only these rates play at the right speed.
        var frameRates: [Int] { isPicture ? [10, 20, 25, 50] : [24, 30, 60] }
    }

    struct Options {
        var resolution = 0       // short side in px (720, 1080, 1440, 2160); 0 = the stage's own size
        var fps = 30
        var quality = 1          // 0 standard, 1 high, 2 maximum
        var hevc = false
        var loops = 1            // the animation played this many times in a row (videos)
        var format = Format.mp4
        var transparent = false  // drop the page and stage background (not MP4)
        var loopForever = true   // GIF and animated PNG
        var seconds = 8.0        // pages that aren't motion designs: the recording, or each slide
        static var saved: Options { Options(resolution: Prefs.videoResolution, fps: Prefs.exportFPS, quality: Prefs.videoQuality, hevc: Prefs.videoCodec == "hevc", loops: Prefs.videoLoops) }
        /// Bits per pixel per frame.
        var bitsPerPixel: Double { [0.08, 0.15, 0.3][max(0, min(2, quality))] * (hevc ? 0.65 : 1) }
    }

    /// Output size for a stage of `w`×`h` at `resolution` (even numbers, aspect ratio kept).
    static func outputSize(stageWidth w: Int, stageHeight h: Int, resolution: Int) -> (width: Int, height: Int) {
        let k = resolution > 0 ? Double(resolution) / Double(max(1, min(w, h))) : 1
        let ow = Int((Double(w) * k).rounded()), oh = Int((Double(h) * k).rounded())
        return (max(2, ow - ow % 2), max(2, oh - oh % 2))
    }

    /// Stage size (px) and duration (s) read from the markup, for the options sheet.
    static func stageInfo(_ html: String) -> (width: Int, height: Int, duration: Double) {
        func attr(_ name: String) -> Double? {
            guard let r = html.range(of: "data-\(name)=\"([0-9.]+)\"", options: .regularExpression) else { return nil }
            return Double(html[r].dropFirst("data-\(name)=\"".count).dropLast())
        }
        return (Int(attr("width") ?? 1920), Int(attr("height") ?? 1080), attr("duration") ?? 8)
    }

    @MainActor
    static func export(_ html: String, to url: URL, options o: Options = .saved, progress: @escaping (Int, Int) -> Void) async throws {
        let fps = o.fps
        let alpha = o.transparent && o.format.supportsAlpha
        let r = PageRenderer(width: 1920, height: 1080, transparent: alpha)
        defer { r.close() }
        await r.load(Motion.wrap(html, mode: .still(fraction: 0, seconds: 0)))
        await r.js(Motion.outputJS(transparent: alpha))
        guard let d = await r.js(Export.stageJS) as? [NSNumber], d.count == 3 else { throw ClaudeError(message: "The motion design has no stage to record.") }
        let (w, h) = outputSize(stageWidth: d[0].intValue, stageHeight: d[1].intValue, resolution: o.resolution)
        let dur = max(d[2].doubleValue, 0.5)
        r.setSize(NSSize(width: w, height: h))
        await r.js("window.dispatchEvent(new Event('resize')); 1")
        try? await Task.sleep(for: .milliseconds(250))

        let perLoop = max(1, Int((dur * Double(fps)).rounded()))
        // An endlessly looping picture must not hold the last moment twice; everything else ends on the final frame.
        let endless = o.format.isPicture && o.loopForever
        let total = o.format.isPicture ? perLoop + (endless ? 0 : 1) : perLoop * max(1, o.loops) + 1
        if o.format.isPicture, total > maxPictureFrames {
            throw ClaudeError(message: "That would be \(total) frames, too many for a \(o.format.label). Lower the frame rate, or export a video.")
        }

        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
        let sink: FrameSink = o.format.isPicture
            ? try PictureSink(url: url, format: o.format, count: total, fps: fps, loopForever: o.loopForever)
            : try MovieSink(url: url, width: w, height: h, options: o, alpha: alpha)

        let rect = CGRect(x: 0, y: 0, width: w, height: h)
        var written = 0
        do {
            for i in 0..<total {
                try Task.checkCancellation()
                progress(i, total)
                let t = !endless && i == total - 1 ? dur : Double(i % perLoop) / Double(fps)
                await r.js("(window.__dsMotion && __dsMotion.seek(\(t)), new Promise(r => setTimeout(() => r(1), 30)))", timeout: 5)
                guard let img = await r.snapshot(rect, pixelWidth: w) else { continue }
                try await sink.append(img, index: i, width: w, height: h)
                written += 1
            }
            try Task.checkCancellation()
            progress(total, total)
            guard written > 0 else { throw ClaudeError(message: "Couldn't capture any frames.") }
            try await sink.finish()
        } catch {
            sink.cancel()
            try? fm.removeItem(at: url)
            throw error
        }
    }

    static let maxPictureFrames = 1500

    @MainActor
    private static func sink(_ url: URL, width: Int, height: Int, frames: Int, _ o: Options) throws -> FrameSink {
        if o.format.isPicture, frames > maxPictureFrames {
            throw ClaudeError(message: "That would be \(frames) frames, too many for a \(o.format.label). Lower the frame rate or the length.")
        }
        try? FileManager.default.removeItem(at: url)
        return o.format.isPicture ? try PictureSink(url: url, format: o.format, count: frames, fps: o.fps, loopForever: o.loopForever)
                                  : try MovieSink(url: url, width: width, height: height, options: o, alpha: false)
    }

    /// Any page: a screen-sized view that scrolls from top to bottom while its animations play.
    @MainActor
    static func record(_ html: String, width: CGFloat, to url: URL, options o: Options, progress: @escaping (Int, Int) -> Void) async throws {
        let size = NSSize(width: width, height: (width * 0.625).rounded())
        let r = PageRenderer(width: size.width, height: size.height, liveFrames: true,
                             scripts: [WKUserScript(source: ModelExport.hookJS, injectionTime: .atDocumentStart, forMainFrameOnly: true)])
        defer { r.close() }
        await r.load(html)
        let (w, h) = outputSize(stageWidth: Int(size.width), stageHeight: Int(size.height), resolution: o.resolution)
        let total = max(2, Int(o.seconds * Double(o.fps)))
        let out = try sink(url, width: w, height: h, frames: total, o)
        do {
            let start = (await r.js("performance.now()") as? NSNumber)?.doubleValue ?? 0
            for i in 0..<total {
                try Task.checkCancellation()
                progress(i, total)
                let t = Double(i) / Double(o.fps) * 1000
                // Rest a moment at the top and the bottom, ease between.
                let k = min(1, max(0, (Double(i) / Double(total - 1) - 0.15) / 0.7))
                let eased = k * k * (3 - 2 * k)
                await r.js("""
                (() => {
                  window.__dsStep(\(start + t));
                  document.getAnimations().forEach(a => { a.__t0 ??= \(t); a.pause(); a.currentTime = \(t) - a.__t0; });
                  const page = document.scrollingElement;
                  scrollTo({ top: Math.max(0, page.scrollHeight - innerHeight) * \(eased), behavior: 'instant' });
                  return new Promise(done => setTimeout(() => done(1), 20));
                })()
                """)
                guard let img = await r.snapshot(CGRect(origin: .zero, size: size), pixelWidth: w) else { continue }
                try await out.append(img, index: i, width: w, height: h)
            }
            try await out.finish()
        } catch { out.cancel(); try? FileManager.default.removeItem(at: url); throw error }
    }

    /// The design as pictures: a deck's slides, a document's pages, or a long page cut into screens.
    @MainActor
    static func stills(_ html: String, type: DesignType, width: CGFloat) async throws -> [NSImage] {
        if type == .presentation || type == .document || type == .flyer {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("stills-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: dir) }
            if type == .presentation { try await DeckRenderer.export(html, format: .png, title: "", to: dir) { _, _ in } }
            else { try await PageExport.pagePNGs(html, scale: 2, to: dir) { _, _ in } }
            let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            return files.compactMap { (try? Data(contentsOf: $0)).flatMap(NSImage.init(data:)) }
        }
        return try await PageExport.session(html, type: type, width: width) { r, size in
            let screen = (size.width * 9 / 16).rounded()
            var out: [NSImage] = [], y: CGFloat = 0
            while y < size.height, out.count < 40 {
                if let img = await r.snapshot(CGRect(x: 0, y: y, width: size.width, height: min(screen, size.height - y)), pixelWidth: 1920) { out.append(img) }
                y += screen
            }
            return out
        }
    }

    /// An image fitted and centred on a canvas of `w`×`h` pixels.
    private static func framed(_ image: NSImage, _ w: Int, _ h: Int) -> NSImage {
        NSImage(size: NSSize(width: w, height: h), flipped: false) { rect in
            NSColor(white: 0.11, alpha: 1).setFill()
            rect.fill()
            let k = min(rect.width / image.size.width, rect.height / image.size.height)
            let s = NSSize(width: image.size.width * k, height: image.size.height * k)
            image.draw(in: NSRect(x: (rect.width - s.width) / 2, y: (rect.height - s.height) / 2, width: s.width, height: s.height))
            return true
        }
    }

    @MainActor
    static func slides(_ html: String, type: DesignType, title: String, width: CGFloat, to url: URL) async throws {
        let pages = try await stills(html, type: type, width: width)
        let slides = pages.enumerated().compactMap { i, img in
            Export.pngData(framed(img, 1920, 1080), width: 1920, height: 1080).map { PPTX.Slide(png: $0, title: "Page \(i + 1)", notes: "") }
        }
        try PPTX.write(slides: slides, title: title, to: url)
    }

    @MainActor
    static func slideshow(_ html: String, type: DesignType, width: CGFloat, to url: URL, options o: Options,
                          progress: @escaping (Int, Int) -> Void) async throws {
        let pages = try await stills(html, type: type, width: width)
        guard let first = pages.first else { throw ClaudeError(message: "There are no pages to record.") }
        let (w, h) = outputSize(stageWidth: Int(first.size.width), stageHeight: Int(first.size.height), resolution: o.resolution > 0 ? o.resolution : 1080)
        let each = max(1, Int(o.seconds * Double(o.fps))), total = each * pages.count
        let out = try sink(url, width: w, height: h, frames: total, o)
        do {
            for (p, page) in pages.enumerated() {
                let img = framed(page, w, h)
                for i in 0..<each {
                    try Task.checkCancellation()
                    progress(p * each + i, total)
                    try await out.append(img, index: p * each + i, width: w, height: h)
                }
            }
            try await out.finish()
        } catch { out.cancel(); try? FileManager.default.removeItem(at: url); throw error }
    }

    @MainActor
    private protocol FrameSink {
        func append(_ image: NSImage, index: Int, width: Int, height: Int) async throws
        func finish() async throws
        func cancel()
    }

    /// MP4 (H.264 / HEVC) or QuickTime ProRes 4444, which carries an alpha channel.
    @MainActor
    final class MovieSink: FrameSink {
        private let writer: AVAssetWriter
        private let input: AVAssetWriterInput
        private let adaptor: AVAssetWriterInputPixelBufferAdaptor
        private let fps: Int

        init(url: URL, width w: Int, height h: Int, options o: Options, alpha: Bool) throws {
            fps = o.fps
            let prores = o.format == .prores
            writer = try AVAssetWriter(outputURL: url, fileType: prores ? .mov : .mp4)
            var settings: [String: Any] = [AVVideoWidthKey: w, AVVideoHeightKey: h,
                                           AVVideoCodecKey: prores ? AVVideoCodecType.proRes4444 : o.hevc ? .hevc : .h264]
            if !prores { settings[AVVideoCompressionPropertiesKey] = [AVVideoAverageBitRateKey: max(1_500_000, Int(Double(w * h * o.fps) * o.bitsPerPixel))] }
            input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
            input.expectsMediaDataInRealTime = false
            adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
            ])
            writer.add(input)
            guard writer.startWriting() else { throw ClaudeError(message: "Couldn't start the video: \(writer.error?.localizedDescription ?? "unknown error").") }
            writer.startSession(atSourceTime: .zero)
        }

        func append(_ image: NSImage, index: Int, width: Int, height: Int) async throws {
            guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { throw ClaudeError(message: "Couldn't capture a video frame.") }
            nonisolated(unsafe) let src = cg
            nonisolated(unsafe) let made = await Task.detached(priority: .userInitiated) { MotionVideo.pixelBuffer(src, width, height) }.value
            guard let pb = made else { throw ClaudeError(message: "Couldn't capture a video frame.") }
            var waited = 0
            while !input.isReadyForMoreMediaData {
                if writer.status == .failed { break }
                try? await Task.sleep(for: .milliseconds(5)); waited += 1
                if waited > 4000 { break }
            }
            guard adaptor.append(pb, withPresentationTime: CMTime(value: Int64(index), timescale: Int32(fps))) else {
                throw ClaudeError(message: "Couldn't write a video frame: \(writer.error?.localizedDescription ?? "unknown error").")
            }
        }

        func finish() async throws {
            input.markAsFinished()
            await writer.finishWriting()
            guard writer.status == .completed else { throw ClaudeError(message: "Couldn't finish the video: \(writer.error?.localizedDescription ?? "unknown error").") }
        }

        func cancel() { if writer.status == .writing { writer.cancelWriting() } }
    }

    /// GIF (256 colours, pixels fully opaque or fully clear) or animated PNG (full colour, soft transparency).
    @MainActor
    private final class PictureSink: FrameSink {
        private let destination: CGImageDestination
        private let frame: CFDictionary

        init(url: URL, format: Format, count: Int, fps: Int, loopForever: Bool) throws {
            let gif = format == .gif
            guard let d = CGImageDestinationCreateWithURL(url as CFURL, (gif ? UTType.gif : UTType.png).identifier as CFString, count, nil)
            else { throw ClaudeError(message: "Couldn't create the \(format.label).") }
            destination = d
            let delay = 1 / Double(fps)
            let dictionary = gif ? kCGImagePropertyGIFDictionary : kCGImagePropertyPNGDictionary
            frame = [dictionary: gif ? [kCGImagePropertyGIFDelayTime: delay, kCGImagePropertyGIFUnclampedDelayTime: delay]
                                     : [kCGImagePropertyAPNGDelayTime: delay, kCGImagePropertyAPNGUnclampedDelayTime: delay]] as CFDictionary
            // 0 = forever. A GIF without a loop count plays once.
            if gif { if loopForever { CGImageDestinationSetProperties(d, [dictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary) } }
            else { CGImageDestinationSetProperties(d, [dictionary: [kCGImagePropertyAPNGLoopCount: loopForever ? 0 : 1]] as CFDictionary) }
        }

        func append(_ image: NSImage, index: Int, width: Int, height: Int) async throws {
            // The destination keeps every frame until the end: hand it compressed ones, so memory stays small.
            guard let src = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { throw ClaudeError(message: "Couldn't capture a frame.") }
            nonisolated(unsafe) let cgSrc = src
            let data = await Task.detached(priority: .userInitiated) { Export.pngData(cg: cgSrc, width: width, height: height) }.value
            guard let data,
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let cg = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary)
            else { throw ClaudeError(message: "Couldn't capture a frame.") }
            CGImageDestinationAddImage(destination, cg, frame)
        }

        func finish() async throws {
            let d = destination
            nonisolated(unsafe) let dest = d
            guard await Task.detached(operation: { CGImageDestinationFinalize(dest) }).value else { throw ClaudeError(message: "Couldn't save the animation.") }
        }

        func cancel() {}
    }

    fileprivate nonisolated static func pixelBuffer(_ cg: CGImage, _ w: Int, _ h: Int) -> CVPixelBuffer? {
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, w, h, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferCGImageCompatibilityKey: true, kCVPixelBufferCGBitmapContextCompatibilityKey: true] as CFDictionary, &pb)
        guard let pb else { return nil }
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return pb
    }
}

// MARK: - Claude Code handoff

/// A folder a coding agent can implement the design from: the pages, screenshots and a HANDOFF.md with everything it needs.
enum Handoff {
    static var root: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Design Studio/Handoffs", isDirectory: true)
    }

    /// CSS custom properties found in the design and its design system (name → value), first occurrence wins.
    static func tokens(in sources: [String], limit: Int = 60) -> [(String, String)] {
        guard let re = try? NSRegularExpression(pattern: #"(--[A-Za-z0-9_-]+)\s*:\s*([^;}{]+)"#) else { return [] }
        var seen = Set<String>(), out: [(String, String)] = []
        for s in sources {
            let ns = s as NSString
            for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) where m.numberOfRanges == 3 {
                let k = ns.substring(with: m.range(at: 1))
                let v = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !k.hasPrefix("--ds-"), !seen.contains(k), !v.isEmpty, v.count < 120 else { continue }
                seen.insert(k); out.append((k, v))
                if out.count >= limit { return out }
            }
        }
        return out
    }

    struct Info {
        var name: String, type: DesignType, version: Int, prompt: String
        var pages: [String], files: [String], screens: [String]
        var systemName: String?, tokens: [(String, String)]
        var comments: [DesignComment], codebase: String?
    }

    static func markdown(_ i: Info) -> String {
        var s = "# Implement: \(i.name)\n\n"
        s += "A \(i.type.handoffLabel) designed in Design Studio (version \(i.version)). Recreate it in the user's codebase; this folder is the source of truth for how it should look and behave.\n\n"
        s += "## What's here\n"
        let pageList: String = i.pages.count > 1
            ? "Pages: " + i.pages.map { "`\($0)`" }.joined(separator: ", ") + "."
            : "Page: `\(i.pages.first ?? "index.html")`."
        s += "- `design/`: the design as HTML. \(pageList) Open it in a browser to see it live.\n"
        if !i.files.isEmpty {
            let names: String = i.files.prefix(30).map { "`\($0)`" }.joined(separator: ", ")
            s += "- Assets used by the pages (inside `design/`): \(names)\(i.files.count > 30 ? ", …" : "")\n"
        }
        if !i.screens.isEmpty {
            let names: String = i.screens.prefix(12).map { "`\($0)`" }.joined(separator: ", ")
            s += "- `screens/`: screenshots (\(names)\(i.screens.count > 12 ? ", …" : "")). Look at these first.\n"
        }
        s += "\n## How to implement\n"
        s += "1. Look at the screenshots, then read the HTML and CSS in `design/`.\n"
        s += "2. Use the framework, components, styling approach and file layout the target codebase already has. Don't paste the HTML in as it is.\n"
        s += "3. Match layout, spacing, type scale, colours, radii and states exactly; reuse existing components where they fit and extract new ones for repeated patterns.\n"
        s += "4. Keep it responsive and accessible (semantic elements, labels, focus states, contrast).\n"
        if i.type == .motion { s += "5. The animation is built from CSS keyframes / the Web Animations API on a `.stage`; keep the timing, easing and stagger.\n" }
        if i.type == .presentation { s += "5. Each `section.slide` is a 1920×1080 slide; speaker notes are in `aside.notes`.\n" }
        if let c = i.codebase, !c.isEmpty { s += "\nThe design was started from `\(c)`; implement it there.\n" }
        if let n = i.systemName { s += "\n## Design system\nRendered with the “\(n)” design system.\n" }
        if !i.tokens.isEmpty {
            s += "\n## Design tokens (CSS custom properties)\n```css\n:root {\n" + i.tokens.map { "  \($0.0): \($0.1);" }.joined(separator: "\n") + "\n}\n```\n"
        }
        if !i.prompt.isEmpty { s += "\n## The brief\n> " + i.prompt.replacingOccurrences(of: "\n", with: "\n> ") + "\n" }
        let open = i.comments.filter { $0.resolvedIn == nil }
        if !open.isEmpty {
            var lines: [String] = []
            for c in open {
                var l = "- `\(c.label)`"
                if let pg = c.page { l += " (\(pg))" }
                if let st = c.slideTitle { l += " (slide: \(st))" }
                l += ": " + c.text.replacingOccurrences(of: "\n", with: " ")
                lines.append(l)
            }
            s += "\n## Open notes on the design\n" + lines.joined(separator: "\n") + "\n"
        }
        return s
    }

    static func prompt(folder: URL) -> String {
        """
        Implement the design in \(folder.path).

        Read HANDOFF.md first, then look at the screenshots in screens/ and the HTML in design/. Recreate it in this codebase with its existing framework, components and conventions (don't copy the HTML verbatim), matching layout, spacing, type, colours and states. Ask me if anything is unclear.
        """
    }
}

extension DesignType {
    var handoffLabel: String {
        switch self {
        case .prototype: "web design / prototype"
        case .presentation: "slide deck"
        case .wireframe: "wireframe"
        case .document: "document"
        case .flyer: "flyer"
        case .motion: "motion design"
        }
    }
}

// MARK: - AppModel

extension AppModel {
    private var exportBaseName: String {
        "\(Export.slug(project?.name ?? "Design")) v\(project.map { $0.number(at: viewing ?? 0) } ?? 1)"
    }

    /// Width the design is laid out at for page exports: the device the preview shows (1280 when it fills the window).
    private var exportWidth: CGFloat { device.width ?? 1280 }

    private var exportScale: CGFloat { CGFloat(Prefs.exportScale) }

    /// A design's HTML as a standalone file would carry it: decks and motion designs bring their own player.
    private func exportWrap(_ html: String) -> String {
        isDeck ? Deck.wrap(html) : isMotion ? Motion.wrap(html, mode: .player(native: false)) : html
    }

    private var threeChoice: ModelExport.Choice {
        ModelExport.Choice(hidden: Array(three.hidden), solo: three.solo, seconds: threeLength)
    }

    private func askURL(_ name: String, _ type: UTType?, message: String? = nil) -> URL? {
        let panel = NSSavePanel()
        if let type { panel.allowedContentTypes = [type] }
        panel.nameFieldStringValue = name
        if let message { panel.message = message }
        return panel.runModal() == .OK ? panel.url : nil
    }

    private func endExport(_ pid: String) {
        exports[pid] = nil
        exportTasks[pid] = nil
        exportFractions[pid] = nil
        hiddenExports.remove(pid)
    }

    /// Runs an export with the progress pill; reveals `reveal` in Finder when it's done.
    private func runExport(reveal: URL?, _ work: @escaping @MainActor (@escaping (String) -> Void) async throws -> Void) {
        guard let pid = selectedID else { return }
        exports[pid] = "Exporting…"
        exportFractions[pid] = nil
        hiddenExports.remove(pid)
        exportTasks[pid] = Task { [weak self] in
            do {
                try await work { text in
                    self?.exports[pid] = text
                    if let f = Export.fraction(in: text) { self?.exportFractions[pid] = f }
                    else if self?.exportFractions[pid] != nil { self?.exportFractions[pid] = 1 }   // counted through, now saving
                }
                self?.endExport(pid)
                if let reveal { NSWorkspace.shared.activateFileViewerSelecting([reveal]) }
            } catch is CancellationError {
                self?.endExport(pid)
                if let reveal { try? FileManager.default.removeItem(at: reveal) }   // a stopped export leaves nothing half-written
            } catch {
                self?.endExport(pid)
                let message = "Export failed: \(error.localizedDescription)"
                self?.error = message
                self?.errorFix = Export.fix(for: error.localizedDescription).map { (pid, message, $0) }
            }
        }
    }

    /// The one entry point: asks where to save (when it needs to) and exports the design on screen.
    func export(_ format: ExportFormat) {
        saveDirectEdits()
        guard let p = project, exporting == nil, format.isAvailable(for: p.type), let html = currentRenderedHTML else { return }
        let type = p.type, name = p.name, base = exportBaseName
        let v = currentVersion
        let seconds = isMotion ? motionDisplayTime(at: Date()) : 0
        let width = exportWidth, scale = exportScale

        switch format {
        case .pdf:
            guard let url = askURL(base + ".pdf", .pdf) else { return }
            runExport(reveal: url) { [self] progress in try await writePDF(html, type: type, name: name, seconds: seconds, to: url, progress: progress) }

        case .png, .jpg, .webp:
            let pf = format.picture ?? .png
            if pf == .webp, Export.cwebp() == nil { self.error = Export.webpMissing; return }
            if type == .presentation {
                guard let url = askURL(base + " slides", nil, message: "Exports a folder with one 1920×1080 \(pf.label) per slide.") else { return }
                runExport(reveal: url) { progress in
                    try await DeckRenderer.export(html, format: .png, title: name, to: url) { d, n in progress(d < n ? "Rendering slide \(d + 1) of \(n)…" : "Saving…") }
                    try await Task.detached { try Export.convertInPlace(url, to: pf) }.value
                }
            } else if (type == .document || type == .flyer) && printPageCount > 1 {
                guard let url = askURL(base + " pages", nil, message: "Exports a folder with one \(pf.label) per page.") else { return }
                runExport(reveal: url) { progress in
                    try await PageExport.pagePNGs(html, scale: scale, to: url) { d, n in progress("Rendering page \(d + 1) of \(n)…") }
                    try await Task.detached { try Export.convertInPlace(url, to: pf) }.value
                }
            } else {
                guard let url = askURL(base + "." + pf.ext, pf.utType) else { return }
                runExport(reveal: url) { progress in
                    progress("Rendering…")
                    if type == .document || type == .flyer {
                        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("png-\(UUID().uuidString)")
                        defer { try? FileManager.default.removeItem(at: dir) }
                        try await PageExport.pagePNGs(html, scale: scale, to: dir) { _, _ in }
                        guard let first = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).sorted(by: { $0.path < $1.path }).first else {
                            throw ClaudeError(message: "Couldn't render the image.")
                        }
                        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
                        try FileManager.default.moveItem(at: first, to: url)
                    } else {
                        try await PageExport.pagePNG(html, type: type, width: width, seconds: seconds, scale: scale, to: url)
                    }
                    try await Task.detached { try Export.convertInPlace(url, to: pf) }.value
                }
            }

        case .pngElement, .jpgElement, .webpElement:
            let pf = format.picture ?? .png
            if pf == .webp, Export.cwebp() == nil { self.error = Export.webpMissing; return }
            commenting = false; measuring = false; editingText = false
            pickingPicture = pf
            pickingExport = true
            inspecting = true

        case .htmlZip:
            guard let v, let url = askURL(base + ".zip", .zip) else { return }
            runExport(reveal: url) { [self] progress in
                progress("Packaging…")
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zip-src-\(UUID().uuidString)")
                defer { try? FileManager.default.removeItem(at: dir) }
                Workspace.export(v, to: dir) { exportWrap(systems.render($0, systemID: v.renderSystemID)) }
                try await Task.detached { try Zip.create(contentsOf: dir, to: url) }.value
            }

        case .offlineZip:
            guard let v, let url = askURL(base + " offline.zip", .zip, message: "Downloads the fonts, images and scripts into the zip so it works without internet.") else { return }
            let latin = OfflineBundle.latinOnly
            runExport(reveal: url) { [self] progress in
                progress("Collecting…")
                let pages = Workspace.pages(of: v).map {
                    DesignPage(name: $0.name, title: $0.title, html: exportWrap(systems.render($0.html, systemID: v.renderSystemID)))
                }
                let out = await OfflineBundle.localize(pages: pages, files: v.files ?? [], latinOnly: latin) { progress($0) }
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent("offline-src-\(UUID().uuidString)")
                defer { try? FileManager.default.removeItem(at: dir) }
                progress("Packaging…")
                try OfflineBundle.write(out, to: dir)
                try await Task.detached { try Zip.create(contentsOf: dir, to: url) }.value
                if !out.failed.isEmpty {
                    self.error = "\(out.failed.count) source\(out.failed.count == 1 ? "" : "s") couldn't be downloaded and still load from the web (listed in README-offline.txt)."
                }
            }

        case .htmlStandalone:
            if let v, v.isMultiPage {
                guard let url = askURL(base + ".zip", .zip, message: "Every page becomes one self-contained file; the links between pages stay.") else { return }
                runExport(reveal: url) { [self] progress in
                    progress("Packaging…")
                    try await writeStandaloneZip(v, to: url)
                }
            } else {
                guard let out = shareableHTML, let url = askURL(base + ".html", .html) else { return }
                do { try out.write(to: url, atomically: true, encoding: .utf8); NSWorkspace.shared.activateFileViewerSelecting([url]) }
                catch { self.error = "Export failed: \(error.localizedDescription)" }
            }

        case .pptxImages where type != .presentation:
            guard let url = askURL(base + ".pptx", UTType(filenameExtension: "pptx") ?? .data, message: "Each page becomes picture slides.") else { return }
            runExport(reveal: url) { progress in
                progress("Rendering…")
                try await MotionVideo.slides(html, type: type, title: name, width: width, to: url)
            }

        case .pptxEditable, .pptxImages:
            let editable = format == .pptxEditable
            guard let url = askURL(base + ".pptx", UTType(filenameExtension: "pptx") ?? .data,
                                   message: editable ? "Text and shapes stay editable; images and gradients are pictures. Speaker notes are kept."
                                                     : "Each slide becomes a full-slide image; speaker notes are kept.") else { return }
            runExport(reveal: url) { progress in
                try await DeckRenderer.export(html, format: editable ? .pptxEditable : .pptx, title: name, to: url) { d, n in
                    progress(d < n ? "Rendering slide \(d + 1) of \(n)…" : "Saving…")
                }
            }

        case .glb, .usdz:
            let ar = format == .usdz
            guard let url = askURL(base + "." + format.rawValue, UTType(filenameExtension: format.rawValue) ?? .data,
                                   message: "Saves the 3D objects of the scene. Custom shaders, mirrors and backdrops are left out.") else { return }
            let choice = threeChoice
            runExport(reveal: url) { progress in
                progress("Building the 3D model…")
                try await ModelExport.export(html, usdz: ar, textures: UserDefaults.standard.object(forKey: "export3DTextures") as? Bool ?? true, choice: choice, to: url)
            }

        case .cutout, .turntable:
            let video = format == .turntable
            guard let url = askURL(base + (video ? " turntable.mp4" : ".png"), video ? .mpeg4Movie : .png) else { return }
            let choice = threeChoice
            runExport(reveal: url) { progress in
                progress("Preparing the model…")
                if video { try await ModelExport.turntable(html, choice: choice, to: url, progress: progress) }
                else { try await ModelExport.cutout(html, choice: choice, to: url) }
            }

        case .blender:
            let choice = threeChoice
            runExport(reveal: nil) { progress in
                progress("Building the 3D model…")
                let dir = Export.scratch("blender")
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let url = dir.appendingPathComponent(base + ".glb")
                try await ModelExport.export(html, usdz: false, textures: UserDefaults.standard.object(forKey: "export3DTextures") as? Bool ?? true, choice: choice, to: url)
                progress("Opening Blender…")
                try await Blender.open(url)
            }

        case .mp4, .gif:
            videoOptionsFormat = format == .gif ? .gif : .mp4
            videoOptionsOpen = true   // the sheet's Export button calls exportVideo(_:)

        case .claudeCode:
            guard let v else { return }
            runExport(reveal: nil) { [self] progress in try await writeHandoff(v, html: html, type: type, name: name, progress: progress) }

        case .share:
            runExport(reveal: nil) { [self] progress in
                progress("Preparing…")
                let dir = Export.scratch("share")
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let file: URL
                if type == .presentation || type == .document || type == .flyer {
                    file = dir.appendingPathComponent(base + ".pdf")
                    try await writePDF(html, type: type, name: name, seconds: seconds, to: file, progress: progress)
                } else if let v, v.isMultiPage {
                    file = dir.appendingPathComponent(base + ".zip")
                    try await writeStandaloneZip(v, to: file)
                } else {
                    file = dir.appendingPathComponent(base + ".html")
                    guard let out = shareableHTML else { throw ClaudeError(message: "Nothing to share yet.") }
                    try out.write(to: file, atomically: true, encoding: .utf8)
                }
                showSharePicker(file)
            }
        }
    }

    func exportHTML() { export(.htmlStandalone) }

    /// From the video options sheet: asks where to save and records in the background (progress in the sidebar and a pill).
    func exportVideo(_ options: MotionVideo.Options) {
        saveDirectEdits()
        guard let p = project, exporting == nil, let html = currentRenderedHTML else { return }
        let fps = options.fps, type = p.type, width = exportWidth
        guard let url = askURL(exportBaseName + "." + options.format.ext, options.format.utType,
                               message: "Records the animation at \(fps) frames per second. You can keep working while it renders.") else { return }
        runExport(reveal: url) { progress in
            let report = { (d: Int, n: Int) in progress(d < n ? "Recording frame \(d + 1) of \(n)…" : "Saving…") }
            switch type {
            case .motion: try await MotionVideo.export(html, to: url, options: options, progress: report)
            case .presentation, .document, .flyer:
                progress("Rendering pages…")
                try await MotionVideo.slideshow(html, type: type, width: width, to: url, options: options, progress: report)
            default: try await MotionVideo.record(html, width: width, to: url, options: options, progress: report)
            }
        }
    }

    /// After "Picture of element" and a click in the preview: the element alone on an empty canvas.
    func exportElement(_ sel: ElementSelection) {
        guard let p = project, let html = currentRenderedHTML else { return }
        let type = p.type, width = exportWidth, scale = exportScale
        let seconds = isMotion ? motionDisplayTime(at: Date()) : 0
        let label = sel.label.isEmpty ? sel.tag : sel.label
        let safe = Export.slug(label).replacingOccurrences(of: " ", with: "-").prefix(40)
        let pf = pickingPicture
        guard let url = askURL("\(exportBaseName) \(safe).\(pf.ext)", pf.utType,
                               message: pf.hasAlpha ? "The element alone on a transparent canvas." : "The element alone on a white canvas.") else { return }
        runExport(reveal: url) { progress in
            progress("Rendering…")
            try await PageExport.elementPNG(html, selector: sel.selector, type: type, width: width, seconds: seconds, scale: scale, to: url)
            try await Task.detached { try Export.convertInPlace(url, to: pf) }.value
        }
    }

    private func writePDF(_ html: String, type: DesignType, name: String, seconds: Double, to url: URL, progress: @escaping (String) -> Void) async throws {
        switch type {
        case .presentation:
            try await DeckRenderer.export(html, format: .pdf, title: name, to: url) { d, n in progress(d < n ? "Rendering slide \(d + 1) of \(n)…" : "Saving…") }
        case .document, .flyer:
            try await PrintRenderer.exportPDF(html, title: name, to: url) { d, n in progress(d < n ? "Rendering page \(d + 1) of \(n)…" : "Saving…") }
        default:
            progress("Rendering…")
            try await PageExport.pagePDF(html, type: type, width: exportWidth, seconds: seconds, to: url)
        }
    }

    private func writeStandaloneZip(_ v: DesignVersion, to url: URL) async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zip-src-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for pg in Workspace.pages(of: v) {
            let out = exportWrap(systems.render(v.standalone(pg.html), systemID: v.renderSystemID))
            try out.write(to: dir.appendingPathComponent(pg.name), atomically: true, encoding: .utf8)
        }
        try await Task.detached { try Zip.create(contentsOf: dir, to: url) }.value
    }

    private func writeHandoff(_ v: DesignVersion, html: String, type: DesignType, name: String, progress: @escaping (String) -> Void) async throws {
        let fm = FileManager.default
        let folder = Handoff.root.appendingPathComponent("\(Export.slug(name)) v\(currentVersionNumber)", isDirectory: true)
        if fm.fileExists(atPath: folder.path) { try fm.removeItem(at: folder) }
        let design = folder.appendingPathComponent("design", isDirectory: true)
        let screens = folder.appendingPathComponent("screens", isDirectory: true)
        try fm.createDirectory(at: screens, withIntermediateDirectories: true)

        try Task.checkCancellation()
        progress("Writing the pages…")
        Workspace.export(v, to: design) { systems.render($0, systemID: v.renderSystemID) }

        // Screenshots are a bonus: a failed one doesn't stop the handoff.
        try Task.checkCancellation()
        progress("Taking screenshots…")
        let scale = exportScale, width = exportWidth
        switch type {
        case .presentation:
            try? await DeckRenderer.export(html, format: .png, title: name, to: screens) { _, _ in }
        case .document, .flyer:
            try? await PageExport.pagePNGs(html, scale: 1, to: screens) { _, _ in }
        case .motion:
            let dur = motion.duration
            for (k, f) in [0.0, 0.25, 0.5, 0.75, 1.0].enumerated() {
                try? await PageExport.pagePNG(html, type: .motion, width: width, seconds: dur * f, scale: 1, to: screens.appendingPathComponent("frame-\(k + 1).png"))
            }
        default:
            try? await PageExport.pagePNG(html, type: type, width: width, seconds: 0, scale: min(scale, 1.5), to: screens.appendingPathComponent("page.png"))
        }

        let pageNames = Workspace.pages(of: v).map(\.name)
        let docCSS = systems.doc(v.renderSystemID)?.css ?? ""
        let hand = Handoff.Info(
            name: name, type: type, version: currentVersionNumber, prompt: v.prompt,
            pages: pageNames, files: (v.files ?? []).map(\.path),
            screens: ((try? fm.contentsOfDirectory(atPath: screens.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted(),
            systemName: systems.doc(v.renderSystemID)?.name,
            tokens: Handoff.tokens(in: [html, docCSS]),
            comments: project?.comments ?? [], codebase: project?.codebase)
        try Handoff.markdown(hand).write(to: folder.appendingPathComponent("HANDOFF.md"), atomically: true, encoding: .utf8)

        let prompt = Handoff.prompt(folder: folder)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(prompt, forType: .string)
        NSWorkspace.shared.activateFileViewerSelecting([folder.appendingPathComponent("HANDOFF.md")])
        info("**Handoff ready for Claude Code.** The folder is open in Finder and the prompt is on your clipboard. In your project run `claude`, then paste.\n\n`\(folder.path)`", copy: prompt)
    }

    private func showSharePicker(_ file: URL) {
        guard let view = NSApp.keyWindow?.contentView ?? NSApp.mainWindow?.contentView else {
            NSWorkspace.shared.activateFileViewerSelecting([file]); return
        }
        let picker = NSSharingServicePicker(items: [file])
        picker.show(relativeTo: NSRect(x: view.bounds.maxX - 90, y: view.bounds.maxY - 2, width: 1, height: 1), of: view, preferredEdge: .minY)
    }
}

// MARK: - Menu

/// Toolbar button with the Export popover: Claude Code, PDF, HTML, PowerPoint and more.
struct ExportButton: View {
    @Environment(AppModel.self) private var model
    @AppStorage("export3DTextures") private var textures3D = true
    @State private var tab = "Document"

    var body: some View {
        @Bindable var m = model
        Button { model.exportMenuOpen.toggle() } label: { Label("Export", systemImage: "square.and.arrow.up") }
            .help("Export (⇧⌘E)")
            .popover(isPresented: $m.exportMenuOpen, arrowEdge: .bottom) { content }
            .sheet(isPresented: $m.videoOptionsOpen) { VideoOptionsSheet() }
            .onChange(of: model.exportMenuOpen) { _, open in if open { tab = model.shows3D ? "3D" : type == .motion ? "Video" : "Document" } }
    }

    private var type: DesignType { model.project?.type ?? .prototype }
    private var tabs: [String] {
        let has3D = ExportFormat.glb.isAvailable(for: type) && (model.shows3D || model.project?.ownKind == .shader3D)
        return ExportFormat.groups.map(\.name).filter { $0 != "3D" || has3D }
    }

    private func go(_ f: ExportFormat) {
        model.exportMenuOpen = false
        // Let the popover go before a save panel or the picker mode starts.
        DispatchQueue.main.async { model.export(f) }
    }

    private func video(_ format: MotionVideo.Format) {
        model.exportMenuOpen = false
        DispatchQueue.main.async { model.videoOptionsFormat = format; model.videoOptionsOpen = true }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 2) {
            // Tabs as wide as their words: the system's segmented control doesn't fit five.
            HStack(spacing: 0) {
                ForEach(tabs, id: \.self) { name in
                    Button { tab = name } label: {
                        Text(name).font(.system(size: 11.5, weight: .medium)).lineLimit(1).fixedSize()
                            .foregroundStyle(tab == name ? Color.white : Color.secondary)
                            .padding(.horizontal, 11).padding(.vertical, 5)
                            .background(Capsule().fill(tab == name ? Color.appAccent : .clear))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(tab == name ? .isSelected : [])
                    if name != tabs.last { Spacer(minLength: 0) }
                }
            }
            .padding(2)
            .background(Capsule().fill(Color.primary.opacity(0.07)))
            .padding(.bottom, 4)
            switch tab {
            case "Code": row(.claudeCode); row(.htmlStandalone); row(.htmlZip); row(.offlineZip)
            case "Image":
                chips(type == .presentation ? "Slides" : type == .document || type == .flyer ? "Pages" : type == .motion ? "This frame" : "Whole page",
                      [.png, .jpg, .webp])
                if ExportFormat.pngElement.isAvailable(for: type) { chips("One element", [.pngElement, .jpgElement, .webpElement]) }
            case "Video":
                ForEach(MotionVideo.Format.allCases) { f in
                    ExportRow(icon: f.isPicture ? "square.stack.3d.forward.dottedline" : "play.rectangle", title: f.label,
                              help: ExportFormat.mp4.subtitle(type)) { video(f) }
                }
            case "3D":
                row(.glb); row(.usdz)
                if Blender.app != nil { row(.blender) }
                row(.cutout); row(.turntable)
                Toggle("Include textures", isOn: $textures3D)
                    .toggleStyle(.switch).controlSize(.mini).font(.system(size: 12))
                    .padding(.horizontal, 8).padding(.vertical, 4)
            default:
                row(.pdf)
                if ExportFormat.pptxEditable.isAvailable(for: type) { row(.pptxEditable) }
                row(.pptxImages)
            }
            Divider().padding(.vertical, 4)
            row(.share)
        }
        .padding(6)
        .frame(width: 300)
        .disabled(model.exporting != nil)
    }

    private func row(_ f: ExportFormat) -> some View {
        ExportRow(icon: f.icon, title: f.title, help: f.subtitle(type)) { go(f) }
    }

    /// One line for a picture in its three formats.
    private func chips(_ title: String, _ formats: [ExportFormat]) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.system(size: 13))
            Spacer()
            ForEach(formats) { f in
                Button(f.picture?.label ?? "") { go(f) }.controlSize(.small).help(f.subtitle(type))
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
    }

    private struct ExportRow: View {
        var icon: String, title: String, help: String
        var action: () -> Void
        @State private var hover = false
        var body: some View {
            Button(action: action) {
                HStack(spacing: 9) {
                    Group {
                        if icon == "claude" { ClaudeMark().frame(width: 15, height: 15) }
                        else if icon == "blender" { Blender.icon.frame(width: 17, height: 17) }
                        else { Image(systemName: icon).font(.system(size: 13)).foregroundStyle(.secondary) }
                    }
                    .frame(width: 20)
                    Text(title).font(.system(size: 13))
                    Spacer(minLength: 6)
                }
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 6).fill(hover ? Color.primary.opacity(0.07) : .clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(help)
            .onHover { hover = $0 }
        }
    }
}

/// Options before recording a motion design as a video or an animated picture.
struct VideoOptionsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @AppStorage("videoResolution") private var resolution = 0
    @AppStorage("exportFPS") private var fps = 30
    @AppStorage("videoQuality") private var quality = 1
    @AppStorage("videoCodec") private var codec = "h264"
    @AppStorage("videoLoops") private var loops = 1
    @AppStorage("gifResolution") private var pictureResolution = 480
    @AppStorage("gifFPS") private var pictureFPS = 20
    @AppStorage("gifLoopForever") private var loopForever = true
    @State private var format = MotionVideo.Format.mp4
    @State private var transparent = false

    @AppStorage("recordSeconds") private var recordSeconds = 8.0
    @AppStorage("slideSeconds") private var slideSeconds = 3.0

    private var type: DesignType { model.project?.type ?? .prototype }
    private var slideshow: Bool { type == .presentation || type == .document || type == .flyer }
    private var length: Double { slideshow ? slideSeconds : recordSeconds }
    private var info: (width: Int, height: Int, duration: Double) {
        if type == .motion { return MotionVideo.stageInfo(model.currentRenderedHTML ?? "") }
        if slideshow {
            let page = type == .presentation ? CGSize(width: 1920, height: 1080) : model.printPageSize ?? CGSize(width: 794, height: 1123)
            return (Int(page.width), Int(page.height), slideSeconds * Double(max(1, type == .presentation ? model.deckSlides.count : model.printPageCount)))
        }
        let w = model.device.width ?? 1280
        return (Int(w), Int(w * 0.625), recordSeconds)
    }
    private var out: (width: Int, height: Int) { MotionVideo.outputSize(stageWidth: info.width, stageHeight: info.height, resolution: shortSide) }
    private var seconds: Double { info.duration * Double(format.isPicture || type != .motion ? 1 : loops) }
    private var shortSide: Int { format.isPicture ? pictureResolution : resolution }
    private var rate: Int { let r = format.isPicture ? pictureFPS : fps; return format.frameRates.contains(r) ? r : format.frameRates[1] }

    private func row<C: View>(_ icon: String, _ label: String, @ViewBuilder _ control: () -> C) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 12)).frame(width: 18).foregroundStyle(.secondary)
            Text(label).font(.system(size: 13))
            Spacer(minLength: 12)
            control().labelsHidden().fixedSize()
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "play.rectangle").font(.system(size: 14)).frame(width: 30, height: 30)
                    .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.07))).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Export animation").font(.system(size: 14, weight: .semibold))
                    Text("\(out.width)×\(out.height) · \(String(format: "%g", (seconds * 10).rounded() / 10)) s · \(format.label)")
                        .font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            VStack(spacing: 0) {
                row("doc", "Format") {
                    Picker("", selection: $format) { ForEach(MotionVideo.Format.allCases) { Text($0.label).tag($0) } }.pickerStyle(.menu)
                }
                Divider().padding(.leading, 40)
                if type != .motion {
                    row("timer", slideshow ? "Per page" : "Length") {
                        Picker("", selection: slideshow ? $slideSeconds : $recordSeconds) {
                            ForEach(slideshow ? [2.0, 3, 5, 8] : [3.0, 5, 8, 12, 20, 30], id: \.self) { Text("\(Int($0)) s").tag($0) }
                        }.pickerStyle(.menu)
                    }
                    Divider().padding(.leading, 40)
                }
                row("arrow.up.left.and.arrow.down.right", "Resolution") {
                    Picker("", selection: format.isPicture ? $pictureResolution : $resolution) {
                        Text("Original (\(info.width)×\(info.height))").tag(0)
                        Divider()
                        if format.isPicture { Text("360p").tag(360); Text("480p").tag(480) }
                        Text("720p").tag(720); Text("1080p (Full HD)").tag(1080); if !format.isPicture { Text("1440p (2K)").tag(1440); Text("2160p (4K)").tag(2160) }
                    }.pickerStyle(.menu)
                }
                Divider().padding(.leading, 40)
                row("speedometer", "Frame rate") {
                    Picker("", selection: Binding(get: { rate }, set: { if format.isPicture { pictureFPS = $0 } else { fps = $0 } })) { ForEach(format.frameRates, id: \.self) { Text("\($0) fps").tag($0) } }.pickerStyle(.menu)
                }
                if format == .mp4 {
                    Divider().padding(.leading, 40)
                    row("sparkles", "Quality") {
                        Picker("", selection: $quality) { Text("Standard").tag(0); Text("High").tag(1); Text("Maximum").tag(2) }.pickerStyle(.menu)
                    }
                    Divider().padding(.leading, 40)
                    row("film", "Codec") {
                        Picker("", selection: $codec) { Text("H.264").tag("h264"); Text("HEVC (smaller)").tag("hevc") }.pickerStyle(.menu)
                    }
                }
                Divider().padding(.leading, 40)
                if format.isPicture {
                    row("repeat", "Loop forever") { Toggle("", isOn: $loopForever).toggleStyle(.switch).controlSize(.small) }
                } else {
                    if type == .motion { row("repeat", "Repeat") {
                        Stepper(value: $loops, in: 1...10) { Text(loops == 1 ? "Once" : "\(loops)×").monospacedDigit() }
                    } }
                }
                if format.supportsAlpha && type == .motion {
                    Divider().padding(.leading, 40)
                    row("checkerboard.rectangle", "Transparent background") { Toggle("", isOn: $transparent).toggleStyle(.switch).controlSize(.small) }
                }
            }
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
            if let note {
                Text(note).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Export…") {
                    let o = MotionVideo.Options(resolution: shortSide, fps: rate, quality: quality, hevc: codec == "hevc", loops: loops,
                                                format: format, transparent: transparent && format.supportsAlpha && type == .motion,
                                                loopForever: loopForever, seconds: length)
                    dismiss()
                    DispatchQueue.main.async { model.exportVideo(o) }
                }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 380)
        .onAppear {
            format = model.videoOptionsFormat
            transparent = Motion.isTransparent(model.currentRenderedHTML ?? "")
        }
    }

    private var note: String? {
        format == .gif && transparent ? "For soft shadows, use Animated PNG." : nil
    }
}

/// The Claude logo (claude-color.svg), drawn from the SVG itself.
struct ClaudeMark: View {
    private static let svg = ##"<svg viewBox="0 0 24 24" width="24" height="24" xmlns="http://www.w3.org/2000/svg"><path d="M4.709 15.955l4.72-2.647.08-.23-.08-.128H9.2l-.79-.048-2.698-.073-2.339-.097-2.266-.122-.571-.121L0 11.784l.055-.352.48-.321.686.06 1.52.103 2.278.158 1.652.097 2.449.255h.389l.055-.157-.134-.098-.103-.097-2.358-1.596-2.552-1.688-1.336-.972-.724-.491-.364-.462-.158-1.008.656-.722.881.06.225.061.893.686 1.908 1.476 2.491 1.833.365.304.145-.103.019-.073-.164-.274-1.355-2.446-1.446-2.49-.644-1.032-.17-.619a2.97 2.97 0 01-.104-.729L6.283.134 6.696 0l.996.134.42.364.62 1.414 1.002 2.229 1.555 3.03.456.898.243.832.091.255h.158V9.01l.128-1.706.237-2.095.23-2.695.08-.76.376-.91.747-.492.584.28.48.685-.067.444-.286 1.851-.559 2.903-.364 1.942h.212l.243-.242.985-1.306 1.652-2.064.73-.82.85-.904.547-.431h1.033l.76 1.129-.34 1.166-1.064 1.347-.881 1.142-1.264 1.7-.79 1.36.073.11.188-.02 2.856-.606 1.543-.28 1.841-.315.833.388.091.395-.328.807-1.969.486-2.309.462-3.439.813-.042.03.049.061 1.549.146.662.036h1.622l3.02.225.79.522.474.638-.079.485-1.215.62-1.64-.389-3.829-.91-1.312-.329h-.182v.11l1.093 1.068 2.006 1.81 2.509 2.33.127.578-.322.455-.34-.049-2.205-1.657-.851-.747-1.926-1.62h-.128v.17l.444.649 2.345 3.521.122 1.08-.17.353-.608.213-.668-.122-1.374-1.925-1.415-2.167-1.143-1.943-.14.08-.674 7.254-.316.37-.729.28-.607-.461-.322-.747.322-1.476.389-1.924.315-1.53.286-1.9.17-.632-.012-.042-.14.018-1.434 1.967-2.18 2.945-1.726 1.845-.414.164-.717-.37.067-.662.401-.589 2.388-3.036 1.44-1.882.93-1.086-.006-.158h-.055L4.132 18.56l-1.13.146-.487-.456.061-.746.231-.243 1.908-1.312-.006.006z" fill="#D97757" fill-rule="nonzero"/></svg>"##
    private static let image: NSImage? = {
        guard let img = NSImage(data: Data(svg.utf8)) else { return nil }
        img.size = NSSize(width: 24, height: 24)
        return img
    }()
    var body: some View {
        if let img = Self.image { Image(nsImage: img).resizable().scaledToFit() }
        else { Image(systemName: "sparkle").foregroundStyle(Color(red: 0.851, green: 0.467, blue: 0.341)) }
    }
}

/// "Click an element to export it" with a Cancel, shown while the picker is on.
struct ExportPickBanner: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "cursorarrow.click.2")
            Text("Click the element to export as \(model.pickingPicture.label)")
            Button("Cancel") { model.inspecting = false }.buttonStyle(.borderless).foregroundStyle(Color.appAccent)
        }
        .font(.system(size: 12, weight: .medium))
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(.regularMaterial, in: Capsule())
        .padding(.top, 26)
    }
}

// MARK: - Test (`Design Studio --exporttest <folder>`)
#if DEBUG

@MainActor
enum ExportTest {
    static func run(dir: URL) {
        var failures = 0
        func log(_ s: String) { print(s); fflush(stdout) }
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            if !ok { failures += 1 }
            log((ok ? "  ok   " : "  FAIL ") + name + (detail.isEmpty ? "" : " — " + detail))
        }
        func unzipText(_ zip: URL, _ path: String) -> String {
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/unzip"); p.arguments = ["-p", zip.path, path]
            let pipe = Pipe(); p.standardOutput = pipe; p.standardError = Pipe()
            guard (try? p.run()) != nil else { return "" }
            let d = pipe.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
            return String(decoding: d, as: UTF8.self)
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let deck = """
        <!doctype html><html><head><style>
        section.slide{display:flex;flex-direction:column;justify-content:center;padding:120px;font-family:Georgia,serif}
        .a{background:#14213d;color:#fff}.b{background:linear-gradient(135deg,#fca311,#e5383b);color:#000}
        h1{font-size:140px;margin:0}p{font-size:40px}
        .card{background:#fff;color:#111;border-radius:24px;padding:32px;border:2px solid #fca311;width:700px;font-size:36px}
        </style></head><body>
        <section class="slide a" data-title="Title"><h1>Hello deck</h1><p>Slide <b>one</b> text</p><aside class="notes">Welcome everyone.</aside></section>
        <section class="slide b"><h2 style="font-size:96px">Second</h2><div class="card">A rounded card with text</div><svg width="200" height="100"><rect width="200" height="100" fill="#14213d"/></svg><aside class="notes">Notes two</aside></section>
        <section class="slide a" data-title="End"><h1>Thanks</h1><ul style="font-size:44px"><li>First point</li><li>Second point</li></ul></section>
        </body></html>
        """
        let page = """
        <!doctype html><html><head><style>body{margin:0;font-family:-apple-system,sans-serif}
        #hero{height:600px;background:#0a84ff;color:#fff;padding:80px}.card{margin:40px;padding:40px;background:#eee;height:900px}</style></head>
        <body><section id="hero"><h1>Hero</h1></section><div class="card">Content</div></body></html>
        """
        let doc = """
        <!doctype html><html><head><style>body{margin:0;background:#888}.page{width:794px;height:1123px;background:#fff;margin:24px auto;padding:60px;box-sizing:border-box}</style></head>
        <body><section class="page"><h1>Page one</h1></section><section class="page"><h1>Page two</h1></section></body></html>
        """
        let motion = """
        <!doctype html><html><head><style>
        .stage{background:#111;position:relative;overflow:hidden}
        .b{position:absolute;left:0;top:400px;width:200px;height:200px;background:#0a84ff;animation:mv 2s linear both}
        @keyframes mv{from{transform:translateX(0)}to{transform:translateX(1500px)}}
        </style></head><body><section class="stage" data-width="960" data-height="540" data-duration="2"><div class="b"></div></section></body></html>
        """

        Task { @MainActor in
            // Deck
            log("deck")
            for (f, name) in [(DeckRenderer.ExportFormat.pdf, "deck.pdf"), (.pptx, "deck-images.pptx"), (.pptxEditable, "deck-editable.pptx")] {
                let url = dir.appendingPathComponent(name)
                do { try await DeckRenderer.export(deck, format: f, title: "Deck", to: url) { _, _ in }; check(name, FileManager.default.fileExists(atPath: url.path)) }
                catch { check(name, false, error.localizedDescription) }
            }
            check("deck.pdf has 3 pages", PDFDocument(url: dir.appendingPathComponent("deck.pdf"))?.pageCount == 3)
            let editable = dir.appendingPathComponent("deck-editable.pptx")
            let s1 = unzipText(editable, "ppt/slides/slide1.xml"), s2 = unzipText(editable, "ppt/slides/slide2.xml"), s3 = unzipText(editable, "ppt/slides/slide3.xml")
            check("editable slide 1 has the title as text", s1.contains("<a:t>Hello deck</a:t>"))
            check("editable slide 1 has bold run", s1.contains(" b=\"1\"") && s1.contains("<a:t>one</a:t>"))
            check("editable slide 1 has a background shape", s1.contains("<p:sp>") && s1.contains("14213D"))
            check("editable slide 2 has the card as roundRect", s2.contains("roundRect") && s2.contains("<a:t>A rounded card with text</a:t>"))
            check("editable slide 2 has pictures (gradient + svg)", s2.components(separatedBy: "<p:pic>").count >= 3)
            check("editable slide 3 has both list items", s3.contains("First point") && s3.contains("Second point"))
            check("editable pptx has media", Zip.list(editable).contains { $0.hasPrefix("ppt/media/") })

            // Page: PDF, PNG, element
            log("page")
            let pdfURL = dir.appendingPathComponent("page.pdf")
            do { try await PageExport.pagePDF(page, type: .prototype, width: 1280, seconds: 0, to: pdfURL)
                let d = PDFDocument(url: pdfURL); let size = d?.page(at: 0)?.bounds(for: .mediaBox).size
                check("page.pdf is one tall page", d?.pageCount == 1 && (size?.height ?? 0) > 1400, "\(size ?? .zero)")
            } catch { check("page.pdf", false, error.localizedDescription) }
            let pngURL = dir.appendingPathComponent("page.png")
            do { try await PageExport.pagePNG(page, type: .prototype, width: 1280, seconds: 0, scale: 2, to: pngURL)
                let img = NSImage(contentsOf: pngURL).flatMap { $0.representations.first }
                check("page.png is 2560 wide", img?.pixelsWide == 2560, "\(img?.pixelsWide ?? 0)×\(img?.pixelsHigh ?? 0)")
            } catch { check("page.png", false, error.localizedDescription) }
            let elURL = dir.appendingPathComponent("element.png")
            do { try await PageExport.elementPNG(page, selector: "#hero", type: .prototype, width: 1280, seconds: 0, scale: 1, to: elURL)
                let img = NSImage(contentsOf: elURL).flatMap { $0.representations.first }
                check("element.png is the hero (1280×760 incl. padding)", img?.pixelsWide == 1280 && img?.pixelsHigh == 760, "\(img?.pixelsWide ?? 0)×\(img?.pixelsHigh ?? 0)")
            } catch { check("element.png", false, error.localizedDescription) }

            // Element isolation: only the element, transparent around it
            let iso = """
            <!doctype html><html><head><style>body{margin:0;background:#2a6;padding:100px}
            .wrap{background:#fc0;padding:60px}#pill{width:200px;height:100px;border-radius:50px;background:#c00;position:relative}
            #pill i{position:absolute;left:20px;top:20px;width:30px;height:30px;background:#fff;display:block}</style></head>
            <body><div class="wrap"><p>other text</p><div id="pill"><i></i></div></div></body></html>
            """
            log("element isolation")
            let isoURL = dir.appendingPathComponent("iso.png")
            do { try await PageExport.elementPNG(iso, selector: "#pill", type: .prototype, width: 800, seconds: 0, scale: 1, to: isoURL)
                let rep = NSBitmapImageRep(data: (try? Data(contentsOf: isoURL)) ?? Data())
                check("iso.png is the pill only (200×100)", rep?.pixelsWide == 200 && rep?.pixelsHigh == 100, "\(rep?.pixelsWide ?? 0)×\(rep?.pixelsHigh ?? 0)")
                check("iso.png corner is transparent", (rep?.colorAt(x: 1, y: 1)?.alphaComponent ?? 1) < 0.01, "\(rep?.colorAt(x: 1, y: 1)?.alphaComponent ?? -1)")
                let mid = rep?.colorAt(x: 150, y: 80)
                check("iso.png keeps the pill's red, opaque", (mid?.alphaComponent ?? 0) > 0.99 && (mid?.redComponent ?? 0) > 0.7 && (mid?.greenComponent ?? 1) < 0.2)
                let child = rep?.colorAt(x: 30, y: 30)
                check("iso.png keeps the child (white square)", (child?.alphaComponent ?? 0) > 0.99 && (child?.greenComponent ?? 0) > 0.9)
                let png = try Data(contentsOf: isoURL)
                let jpg = try Export.convert(png, to: .jpg)
                let jrep = NSBitmapImageRep(data: jpg)
                check("iso as JPG: flattened onto white", jpg.starts(with: [0xFF, 0xD8]) && (jrep?.colorAt(x: 1, y: 1)?.redComponent ?? 0) > 0.95 && (jrep?.colorAt(x: 1, y: 1)?.greenComponent ?? 0) > 0.95)
                if Export.cwebp() != nil {
                    let w = try Export.convert(png, to: .webp)
                    check("iso as WEBP", w.starts(with: Array("RIFF".utf8)) && String(decoding: w[8..<12], as: UTF8.self) == "WEBP")
                } else { log("  skip WEBP (cwebp not installed)") }
            } catch { check("element isolation", false, error.localizedDescription) }

            // Document
            log("document")
            let docPDF = dir.appendingPathComponent("doc.pdf")
            do { try await PrintRenderer.exportPDF(doc, title: "Doc", to: docPDF) { _, _ in }; check("doc.pdf has 2 pages", PDFDocument(url: docPDF)?.pageCount == 2) }
            catch { check("doc.pdf", false, error.localizedDescription) }
            let docPNGs = dir.appendingPathComponent("doc-pages")
            do { try await PageExport.pagePNGs(doc, scale: 1, to: docPNGs) { _, _ in }
                check("doc pages png: 2 files", ((try? FileManager.default.contentsOfDirectory(atPath: docPNGs.path)) ?? []).count == 2)
            } catch { check("doc pages png", false, error.localizedDescription) }

            // Motion
            log("motion")
            let mFrame = dir.appendingPathComponent("motion.png")
            do { try await PageExport.pagePNG(motion, type: .motion, width: 1280, seconds: 1, scale: 1, to: mFrame)
                let img = NSImage(contentsOf: mFrame).flatMap { $0.representations.first }
                check("motion frame is 960×540", img?.pixelsWide == 960 && img?.pixelsHigh == 540, "\(img?.pixelsWide ?? 0)×\(img?.pixelsHigh ?? 0)")
            } catch { check("motion frame", false, error.localizedDescription) }
            let mp4 = dir.appendingPathComponent("motion.mp4")
            do { try await MotionVideo.export(motion, to: mp4, options: MotionVideo.Options(resolution: 0, fps: 12, quality: 1, hevc: false, loops: 1)) { _, _ in }
                let asset = AVURLAsset(url: mp4)
                let dur = (try? await asset.load(.duration).seconds) ?? 0
                let track = try? await asset.loadTracks(withMediaType: .video).first
                let size = (try? await track?.load(.naturalSize)) ?? .zero
                check("motion.mp4 is ~2s at 960×540", abs(dur - 2) < 0.5 && size.width == 960 && size.height == 540, "\(dur)s \(size)")
            } catch { check("motion.mp4", false, error.localizedDescription) }

            let mp4b = dir.appendingPathComponent("motion-2x.mp4")
            do { try await MotionVideo.export(motion, to: mp4b, options: MotionVideo.Options(resolution: 1080, fps: 10, quality: 0, hevc: true, loops: 2)) { _, _ in }
                let asset = AVURLAsset(url: mp4b)
                let dur = (try? await asset.load(.duration).seconds) ?? 0
                let size = (try? await asset.loadTracks(withMediaType: .video).first?.load(.naturalSize)) ?? .zero
                check("2x HEVC, 2 loops: ~4s at 1920×1080", abs(dur - 4) < 0.5 && size.width == 1920 && size.height == 1080, "\(dur)s \(size)")
            } catch { check("motion-2x.mp4", false, error.localizedDescription) }
            let mp4c = dir.appendingPathComponent("motion-cancel.mp4")
            let cancelTask = Task { @MainActor in try await MotionVideo.export(motion, to: mp4c, options: MotionVideo.Options()) { _, _ in } }
            try? await Task.sleep(for: .milliseconds(1500)); cancelTask.cancel()
            let cancelled: Bool = await { do { try await cancelTask.value; return false } catch is CancellationError { return true } catch { return false } }()
            check("cancelling stops the video and removes the partial file", cancelled && !FileManager.default.fileExists(atPath: mp4c.path))
            let sticker = "<!doctype html><html><body style='background:#222'><section class=\"stage\" data-transparent data-width=\"400\" data-height=\"200\" data-duration=\"1\"><div style=\"position:absolute;left:0;top:50px;width:100px;height:100px;background:#e00;animation:m 1s linear both\"></div><style>@keyframes m{to{transform:translateX(300px)}}</style></section></body></html>"
            for f in [MotionVideo.Format.gif, .apng, .prores] {
                let out = dir.appendingPathComponent("sticker-\(f.rawValue).\(f.ext)")
                do {
                    try await MotionVideo.export(sticker, to: out, options: MotionVideo.Options(resolution: 0, fps: 10, format: f, transparent: true)) { _, _ in }
                    var frames: [CGImage] = []
                    if f.isPicture {
                        if let src = CGImageSourceCreateWithURL(out as CFURL, nil) { frames = (0..<CGImageSourceGetCount(src)).compactMap { CGImageSourceCreateImageAtIndex(src, $0, nil) } }
                        check("\(f.ext): 10 frames", frames.count == 10, "\(frames.count)")
                    } else {
                        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: out))
                        gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
                        for t in [0.0, 0.9] { if let i = try? await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)).image { frames.append(i) } }
                    }
                    func alpha(_ i: CGImage?, _ x: Int, _ y: Int) -> CGFloat { i.flatMap { NSBitmapImageRep(cgImage: $0).colorAt(x: x, y: y)?.alphaComponent } ?? -1 }
                    check("\(f.rawValue): background is transparent", alpha(frames.first, 300, 20) < 0.02, "\(alpha(frames.first, 300, 20))")
                    check("\(f.rawValue): the square is opaque", alpha(frames.first, 50, 100) > 0.98, "\(alpha(frames.first, 50, 100))")
                    check("\(f.rawValue): no trail left behind", alpha(frames.last, 20, 100) < 0.02, "\(alpha(frames.last, 20, 100))")
                } catch { check("sticker \(f.rawValue)", false, error.localizedDescription) }
            }
            check("stageInfo", MotionVideo.stageInfo("<section class=\"stage\" data-width=\"960\" data-height=\"540\" data-duration=\"2\">") == (960, 540, 2))

            // 3D (needs the network for Three.js)
            log("3d")
            let three = """
            <!doctype html><html><head><script type="importmap">{"imports":{"three":"https://unpkg.com/three@0.170.0/build/three.module.js","three/addons/":"https://unpkg.com/three@0.170.0/examples/jsm/"}}</script></head>
            <body style="margin:0"><canvas id="c"></canvas><script type="module">
            import * as THREE from "three";
            const r = new THREE.WebGLRenderer({canvas: document.getElementById("c")}), s = new THREE.Scene(), cam = new THREE.PerspectiveCamera();
            const box = new THREE.Mesh(new THREE.BoxGeometry(1,1,1), new THREE.MeshStandardMaterial({color: 0xff0000})); box.name = "HeroBox"; s.add(box);
            const floor = new THREE.Mesh(new THREE.PlaneGeometry(60,60), new THREE.MeshStandardMaterial()); floor.name = "Backdrop"; s.add(floor);
            const fx = new THREE.Mesh(new THREE.BoxGeometry(), new THREE.ShaderMaterial()); fx.name = "ShaderThing"; s.add(fx);
            cam.position.z = 5; r.setAnimationLoop(() => r.render(s, cam));
            </script></body></html>
            """
            let glb = dir.appendingPathComponent("scene.glb")
            do {
                let skipped = try await ModelExport.export(three, usdz: false, to: glb)
                let d = try Data(contentsOf: glb), text = String(decoding: d, as: UTF8.self)
                check("scene.glb is binary glTF with the object", d.prefix(4) == Data("glTF".utf8) && text.contains("HeroBox"))
                check("scene.glb leaves out the backdrop and the shader", skipped == 2 && !text.contains("Backdrop") && !text.contains("ShaderThing"), "skipped \(skipped)")
            } catch { check("scene.glb", false, error.localizedDescription) }
            let skin = three.replacingOccurrences(of: "const floor", with: "const pic = document.createElement(\"canvas\"); pic.width = pic.height = 4; pic.getContext(\"2d\").fillRect(0,0,2,2); box.material.map = new THREE.CanvasTexture(pic); const floor")
            for textures in [true, false] {
                let out = dir.appendingPathComponent("skin-\(textures).glb")
                do {
                    try await ModelExport.export(skin, usdz: false, textures: textures, to: out)
                    let text = String(decoding: try Data(contentsOf: out), as: UTF8.self)
                    check(textures ? "scene.glb keeps its texture" : "scene.glb without textures has none", text.contains("\"images\"") == textures && text.contains("HeroBox"))
                } catch { check("textured scene.glb", false, error.localizedDescription) }
            }
            let usdz = dir.appendingPathComponent("scene.usdz")
            do { try await ModelExport.export(three, usdz: true, to: usdz); let l = Zip.list(usdz); check("scene.usdz holds a USD scene", l.contains { $0.hasSuffix(".usda") }, l.joined(separator: ",")) }
            catch { check("scene.usdz", false, error.localizedDescription) }
            let moving = three.replacingOccurrences(of: "const floor", with: "const clock = new THREE.Clock(); const move = () => { box.position.y = Math.sin(clock.getElapsedTime() * 3) * 0.2; requestAnimationFrame(move); }; requestAnimationFrame(move); const floor")
            do {
                try await ModelExport.export(moving, usdz: false, to: dir.appendingPathComponent("moving.glb"))
                let text = String(decoding: try Data(contentsOf: dir.appendingPathComponent("moving.glb")), as: UTF8.self)
                check("moving.glb holds the animation", text.contains("\"animations\"") && text.contains("\"translation\""))
            } catch { check("moving.glb", false, error.localizedDescription) }
            do {
                let png = dir.appendingPathComponent("cutout.png")
                try await ModelExport.cutout(three, to: png)
                let rep = (try? Data(contentsOf: png)).flatMap { NSBitmapImageRep(data: $0) }
                let corner = rep?.colorAt(x: 5, y: 5)?.alphaComponent ?? -1, middle = rep?.colorAt(x: 1024, y: 1024)?.alphaComponent ?? -1
                check("cutout.png: model on transparency", corner < 0.02 && middle > 0.98, "corner \(corner), middle \(middle)")
                let mp4 = dir.appendingPathComponent("turntable.mp4")
                try await ModelExport.turntable(moving, to: mp4) { _ in }
                let seconds = try await AVURLAsset(url: mp4).load(.duration).seconds
                check("turntable.mp4 is 6 seconds", abs(seconds - 6) < 0.2, "\(seconds)")
            } catch { check("model pictures", false, error.localizedDescription) }
            do {
                try await ModelExport.export(three, usdz: false, choice: ModelExport.Choice(hidden: ["0"]), to: dir.appendingPathComponent("hidden.glb"))
                check("a hidden part is left out", false)
            } catch { check("a hidden part is left out", error.localizedDescription.contains("no objects"), error.localizedDescription) }
            // the preview script: parts, timeline, picking
            let stub = "window.__msgs = []; window.webkit = { messageHandlers: { lds3d: { postMessage: (m) => window.__msgs.push(m) } } };"
            let live = PageRenderer(width: 800, height: 600, liveFrames: true,
                                    scripts: [stub, threeViewJS + ThreeMoves.runtime].map { WKUserScript(source: $0, injectionTime: .atDocumentStart, forMainFrameOnly: true) })
            let solo = moving.replacingOccurrences(of: "s.add(floor);", with: "floor.visible = false; s.add(floor);")
                .replacingOccurrences(of: "s.add(fx);", with: "fx.visible = false; s.add(fx); r.setSize(800, 600);")
            await live.load(solo)
            try? await Task.sleep(for: .seconds(4))
            func ask(_ js: String) async -> String { "\(await live.js(js, timeout: 20) ?? "nil")" }
            let stats = await ask("JSON.stringify(window.__msgs.filter(m => m.kind === 'stats').pop())")
            check("preview reports size and parts", stats.contains("HeroBox") && stats.contains("\"size\":[1,1,1]"), stats)
            let time = await ask("JSON.stringify(window.__msgs.filter(m => m.kind === 'time').pop())")
            check("preview sees the animation", time.contains("\"animated\":true"), time)
            let seek = await ask("(window.__ds3dAnimate(false), window.__ds3dTime(5, 2), new Promise(d => setTimeout(() => d(JSON.stringify(window.__msgs.filter(m => m.kind === 'time').pop())), 1500)))")
            check("preview scrubs to a time", seek.contains("\"time\":2"), seek)
            let pick = await ask("(() => { const c = document.getElementById('c'), b = c.getBoundingClientRect(), o = { bubbles: true, button: 0, clientX: b.left + b.width / 2, clientY: b.top + b.height / 2 }; c.dispatchEvent(new PointerEvent('pointerdown', o)); c.dispatchEvent(new PointerEvent('pointerup', o)); return new Promise(d => setTimeout(() => d(JSON.stringify(window.__msgs.filter(m => m.kind === 'pick').pop() || null)), 1500)); })()")
            check("preview picks a part by click", pick.contains("HeroBox"), pick)
            let pinned = await ask("(window.__ds3dPins([{ id: 'a', n: 1, part: '0', text: 'note', active: false }]), new Promise(d => setTimeout(() => { const p = document.querySelector('[data-ds3d-pin]'); d([p?.style.display, window.__ds3dOwns(document.getElementById('c')), pick = 0].join()); }, 800)))")
            check("preview pins a comment to its part", pinned.hasPrefix("block,true"), pinned)
            // move arrows: pick two parts, drag the red one, and the move is kept in the design and its exports
            let moved = await ask("""
                (async () => {
                  const wait = () => new Promise(d => setTimeout(d, 700));
                  const id = window.__msgs.filter(m => m.kind === 'pick' && m.id).pop().id;
                  window.__ds3dParts([], null, [id], true, true); await wait();
                  const line = document.querySelector('[data-ds3d-arrows] g[data-axis="0"] line:last-child');
                  if (!line) return 'no arrows';
                  const x = +line.getAttribute('x1'), y = +line.getAttribute('y1'), dx = line.getAttribute('x2') - x, dy = line.getAttribute('y2') - y, n = Math.hypot(dx, dy);
                  const send = (type, d) => line.dispatchEvent(new PointerEvent(type, { bubbles: true, button: 0, clientX: x + dx / n * d, clientY: y + dy / n * d }));
                  send('pointerdown', 0); send('pointermove', 60); send('pointerup', 60); await wait();
                  return JSON.stringify(window.__msgs.filter(m => m.kind === 'moved').pop()?.moves || null);
                })()
                """)
            check("dragging an arrow moves the part", moved.hasPrefix("{") && moved.contains("HeroBox"), moved)
            if let shot = await live.png(CGRect(x: 0, y: 0, width: 800, height: 600), scale: 1) { try? shot.write(to: dir.appendingPathComponent("arrows.png")) }
            if moved.hasPrefix("{") {
                let saved = ThreeMoves.write(moved, into: ThreeMoves.write(moved, into: three))
                check("the move is written into the page once", saved.components(separatedBy: "<script data-ds3d-moves>").count == 2)
                do {
                    let glb = dir.appendingPathComponent("moved.glb")
                    try await ModelExport.export(saved, usdz: false, to: glb)
                    let data = try Data(contentsOf: glb)
                    let length = data.subdata(in: 12..<16).withUnsafeBytes { Int($0.loadUnaligned(as: UInt32.self)) }
                    let nodes = (try JSONSerialization.jsonObject(with: data.subdata(in: 20..<20 + length)) as? [String: Any])?["nodes"] as? [[String: Any]] ?? []
                    let box = nodes.first { $0["name"] as? String == "HeroBox" }
                    let at = (box?["translation"] as? [NSNumber])?.map(\.doubleValue) ?? (box?["matrix"] as? [NSNumber])?.suffix(4).map(\.doubleValue) ?? []
                    check("the export has the moved part", abs(at.first ?? 0) > 0.05, "\(at)")
                } catch { check("the export has the moved part", false, error.localizedDescription) }
            }
            live.close()
            do {
                let long = "<!doctype html><html><body style=\"margin:0\"><div style=\"height:2400px;background:linear-gradient(red,blue)\"></div></body></html>"
                var o = MotionVideo.Options()
                o.seconds = 2; o.fps = 24
                let rec = dir.appendingPathComponent("page.mp4")
                try await MotionVideo.record(long, width: 1280, to: rec, options: o) { _, _ in }
                let d1 = try await AVURLAsset(url: rec).load(.duration).seconds
                check("a page records as a scrolling video", abs(d1 - 2) < 0.2, "\(d1)")
                let deck = dir.appendingPathComponent("page.pptx")
                try await MotionVideo.slides(long, type: .prototype, title: "Long", width: 1280, to: deck)
                let n = Zip.list(deck).filter { $0.hasPrefix("ppt/slides/slide") && $0.hasSuffix(".xml") }.count
                check("a page becomes picture slides", n == 4, "\(n)")
                let show = dir.appendingPathComponent("show.mp4")
                o.seconds = 1
                try await MotionVideo.slideshow(long, type: .prototype, width: 1280, to: show, options: o) { _, _ in }
                let d2 = try await AVURLAsset(url: show).load(.duration).seconds
                check("pages play as a slideshow", abs(d2 - 4) < 0.2, "\(d2)")
            } catch { check("video and slides for any page", false, error.localizedDescription) }
            let card = three.replacingOccurrences(of: "MeshStandardMaterial({color: 0xff0000})", with: "MeshBasicMaterial({color: 0xff0000})")
                .replacingOccurrences(of: "r.setAnimationLoop", with: "r.setSize(1280, 800, false); floor.visible = false; fx.visible = false; cam.aspect = 1.6; cam.updateProjectionMatrix(); r.setAnimationLoop")
            let key = ThumbnailStore.key(card + UUID().uuidString, size: CGSize(width: 1280, height: 800), dark: false, deck: false)
            ThumbnailStore.shared.request(.init(key: key, html: card, size: CGSize(width: 1280, height: 800), dark: false, deck: false))
            for _ in 0..<60 where ThumbnailStore.shared.images[key] == nil { try? await Task.sleep(for: .milliseconds(250)) }
            let shown = ThumbnailStore.shared.images[key]?.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0) }
            let red = shown.flatMap { $0.colorAt(x: $0.pixelsWide / 2, y: $0.pixelsHigh / 2)?.redComponent } ?? -1
            check("a 3D card thumbnail shows the object", red > 0.7, "red \(red)")
            try? FileManager.default.removeItem(at: ThumbnailStore.cacheFolder.appendingPathComponent(key + ".jpg"))
            var stl = Data(count: 80)
            let triangles = 600_000   // a 30 MB binary STL
            withUnsafeBytes(of: UInt32(triangles).littleEndian) { stl.append(contentsOf: $0) }
            stl.reserveCapacity(84 + triangles * 50)
            for i in 0..<triangles {
                let x = Float(i % 1000), y = Float(i / 1000)
                for v in [0, 0, 1, x, y, 0, x + 1, y, 0, x, y + 1, 0] as [Float] { withUnsafeBytes(of: v.bitPattern.littleEndian) { stl.append(contentsOf: $0) } }
                stl.append(contentsOf: [0, 0])
            }
            let started = Date()
            let big = await ModelImport.describe(Attachment(name: "big.stl", mediaType: "model/stl", data: stl))
            check("a 30 MB model is rendered and measured", big.preview != nil && big.info.contains("600000 triangles"),
                  "\(String(format: "%.1f", Date().timeIntervalSince(started))) s · \(big.info)")
            let sample = SamplePage()
            let shownWindow = PreviewWindow.open(title: "Test", fullscreen: false, size: .phone) { _ in sample.html }
            for _ in 0..<40 where shownWindow.loads < 1 { try? await Task.sleep(for: .milliseconds(250)) }
            let first = await shownWindow.js("return document.body.textContent") as? String ?? ""
            sample.html = "<!doctype html><body>second</body>"
            for _ in 0..<40 where shownWindow.loads < 2 { try? await Task.sleep(for: .milliseconds(250)) }
            let second = await shownWindow.js("return document.body.textContent") as? String ?? ""
            check("a presentation window follows the design", first.contains("first") && second.contains("second"), "\(first) → \(second)")
            shownWindow.close()
            for name in ["scene.glb", "scene.usdz"] {
                let data = (try? Data(contentsOf: dir.appendingPathComponent(name))) ?? Data()
                let a = await ModelImport.describe(Attachment(name: name, mediaType: "model/" + (name as NSString).pathExtension, data: data))
                try? a.preview?.write(to: dir.appendingPathComponent("views-\(name).png"))
                check("\(name) attached: rendered and measured", a.preview != nil && a.info.contains("Size"), a.info)
            }
            do { try await ModelExport.export(page, usdz: false, to: dir.appendingPathComponent("none.glb")); check("a page without 3D is refused", false) }
            catch { check("a page without 3D is refused", error.localizedDescription == ModelExport.notThree, error.localizedDescription) }

            let raw = "<!doctype html><html><body><canvas id=\"c\"></canvas><script>document.getElementById('c').getContext('webgl')</script></body></html>"
            do { try await ModelExport.export(raw, usdz: false, to: dir.appendingPathComponent("raw.glb")); check("a shader page is explained", false) }
            catch { check("a shader page is explained", error.localizedDescription == ModelExport.shaderOnly, error.localizedDescription) }

            // Zip + handoff text
            log("zip + handoff")
            let src = dir.appendingPathComponent("zip-src")
            try? FileManager.default.removeItem(at: src)
            try? FileManager.default.createDirectory(at: src.appendingPathComponent("css"), withIntermediateDirectories: true)
            try? "<h1>hi</h1>".write(to: src.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
            try? "a{}".write(to: src.appendingPathComponent("css/site.css"), atomically: true, encoding: .utf8)
            let zipURL = dir.appendingPathComponent("project.zip")
            do { try Zip.create(contentsOf: src, to: zipURL); let l = Zip.list(zipURL); check("zip lists index.html and css/site.css", l.contains("index.html") && l.contains("css/site.css"), l.joined(separator: ",")) }
            catch { check("zip", false, error.localizedDescription) }
            let toks = Handoff.tokens(in: [":root{--ink:#111;--bg: #fff}", ".x{--ink:#222}"])
            check("handoff tokens (first wins)", toks.count == 2 && toks[0].1 == "#111", "\(toks)")
            let md = Handoff.markdown(Handoff.Info(name: "Demo", type: .prototype, version: 3, prompt: "Make it pop", pages: ["index.html"], files: ["a.png"],
                                                   screens: ["page.png"], systemName: nil, tokens: toks, comments: [], codebase: nil))
            check("handoff markdown", md.contains("# Implement: Demo") && md.contains("--ink: #111;") && md.contains("> Make it pop"))
            check("ExportFormat.parse", ExportFormat.parse("pptx") == .pptxEditable && ExportFormat.parse("video") == .mp4 && ExportFormat.parse("nope") == nil)

            log(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
            exit(failures == 0 ? 0 : 3)
        }
    }
}

@MainActor @Observable
private final class SamplePage { var html = "<!doctype html><body>first</body>" }
#endif
