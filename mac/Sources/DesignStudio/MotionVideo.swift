import SwiftUI
import AppKit
import WebKit
import AVFoundation
import CoreVideo
import PDFKit
import ImageIO
import UniformTypeIdentifiers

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

