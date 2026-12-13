import SwiftUI
import AppKit
import WebKit
import AVFoundation
import CoreVideo
import PDFKit
import ImageIO
import UniformTypeIdentifiers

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
            ThumbnailStore.shared.request(key: key, size: CGSize(width: 1280, height: 800), dark: false, deck: false, html: { card })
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
