import SwiftUI
import AppKit
import WebKit
import AVFoundation
import CoreVideo
import PDFKit
import ImageIO
import UniformTypeIdentifiers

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

    /// Adds "Exported …" with a link to the saved file to the design's chat.
    private func addExportNote(_ pid: String, _ url: URL) {
        guard var p = projects.first(where: { $0.id == pid }) else { return }
        p.messages.append(ChatMessage(role: "export", text: url.lastPathComponent, at: Date().timeIntervalSince1970 * 1000,
                                      exportPath: url.path))
        if pid == selectedID { persist(p) }
        else if let i = projects.firstIndex(where: { $0.id == pid }) { projects[i] = p; Store.save(p) }
    }

    private func endExport(_ pid: String) {
        exports[pid] = nil
        exportTasks[pid] = nil
        exportFractions[pid] = nil
        exportETAs[pid] = nil
        exportStarts[pid] = nil
        hiddenExports.remove(pid)
    }

    /// Runs an export with the progress pill; reveals `reveal` in Finder when it's done.
    private func runExport(reveal: URL?, revealInFinder: Bool = true, _ work: @escaping @MainActor (@escaping (String) -> Void) async throws -> Void) {
        guard let pid = selectedID else { return }
        exports[pid] = "Exporting…"
        exportFractions[pid] = nil
        exportETAs[pid] = nil
        exportStarts[pid] = Date()
        hiddenExports.remove(pid)
        exportTasks[pid] = Task { [weak self] in
            do {
                try await work { text in
                    self?.exports[pid] = text
                    if let f = Export.fraction(in: text) {
                        self?.exportFractions[pid] = f
                        if let t0 = self?.exportStarts[pid] {
                            let el = Date().timeIntervalSince(t0)
                            let left = f > 0.05 && el > 5 ? el * (1 - f) / f : 0
                            self?.exportETAs[pid] = left >= 20 ? (left < 90 ? "about \(Int((left / 10).rounded()) * 10) sec left" : "about \(Int((left / 60).rounded())) min left") : nil
                        }
                    }
                    else if self?.exportFractions[pid] != nil { self?.exportFractions[pid] = 1 }   // counted through, now saving
                }
                self?.endExport(pid)
                if let reveal {
                    self?.addExportNote(pid, reveal)   // the chat links to what was saved
                    if revealInFinder { NSWorkspace.shared.activateFileViewerSelecting([reveal]) }
                }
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
        runExport(reveal: url, revealInFinder: false) { progress in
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

