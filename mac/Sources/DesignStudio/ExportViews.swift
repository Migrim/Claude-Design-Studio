import SwiftUI
import AppKit
import WebKit
import AVFoundation
import CoreVideo
import PDFKit
import ImageIO
import UniformTypeIdentifiers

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
                            .foregroundStyle(tab == name ? Color.onAccent : Color.secondary)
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

