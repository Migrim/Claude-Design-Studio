import Foundation

/// Writes a PowerPoint (.pptx) file: one full-bleed picture per slide (16:9) plus speaker notes.
/// Foundation only; the package is zipped with /usr/bin/zip.
enum PPTX {
    struct Slide {
        var png: Data
        var title: String
        var notes: String
        /// Editable content (text boxes, shapes, pictures) instead of one full-slide picture.
        var shapes: [Shape]? = nil
    }

    struct RGBA { var r: Int, g: Int, b: Int, a: Double = 1 }
    struct Line { var width: Double, color: RGBA }
    struct Run {
        var text: String
        var size: Double = 32          // CSS px on the 1920-wide slide
        var bold = false, italic = false, underline = false
        var color = RGBA(r: 0, g: 0, b: 0)
        var font = "Arial"
        var spacing: Double = 0        // letter spacing, px
        var lineBreak = false          // a <br>
    }
    struct Para { var runs: [Run]; var align = "l"; var lineHeight: Double? = nil }
    struct Shape {
        enum Kind { case rect, image, text }
        var kind: Kind
        var x: Double, y: Double, w: Double, h: Double   // px on the 1920×1080 slide
        var fill: RGBA? = nil
        var radius: Double = 0
        var line: Line? = nil
        var image: Data? = nil
        var paras: [Para] = []
        var wrap = true
    }

    // 16:9 at PowerPoint's default widescreen size (EMU).
    private static let cx = 12_192_000, cy = 6_858_000

    private static let ns = #"xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main""#
    private static let head = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"# + "\n"
    private static let relNS = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"

    static func write(slides: [Slide], title: String, to url: URL) throws {
        guard !slides.isEmpty else { throw ClaudeError(message: "The deck has no slides to export.") }
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("pptx-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: dir) }

        var files: [String: Data] = [:]
        func put(_ path: String, _ s: String) { files[path] = Data((head + s).utf8) }

        let n = slides.count
        put("[Content_Types].xml", contentTypes(n))
        put("_rels/.rels", rels([
            ("rId1", "\(relNS)/officeDocument", "ppt/presentation.xml"),
            ("rId2", "http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties", "docProps/core.xml"),
            ("rId3", "\(relNS)/extended-properties", "docProps/app.xml"),
        ]))
        put("docProps/core.xml", core(title: title))
        put("docProps/app.xml", app(n))
        put("ppt/presentation.xml", presentation(n))
        var presRels = [
            ("rId1", "\(relNS)/slideMaster", "slideMasters/slideMaster1.xml"),
            ("rId2", "\(relNS)/notesMaster", "notesMasters/notesMaster1.xml"),
            ("rId3", "\(relNS)/theme", "theme/theme1.xml"),
        ]
        for i in 1...n { presRels.append(("rId\(9 + i)", "\(relNS)/slide", "slides/slide\(i).xml")) }
        put("ppt/_rels/presentation.xml.rels", rels(presRels))
        put("ppt/slideMasters/slideMaster1.xml", master)
        put("ppt/slideMasters/_rels/slideMaster1.xml.rels", rels([
            ("rId1", "\(relNS)/slideLayout", "../slideLayouts/slideLayout1.xml"),
            ("rId2", "\(relNS)/theme", "../theme/theme1.xml"),
        ]))
        put("ppt/slideLayouts/slideLayout1.xml", layout)
        put("ppt/slideLayouts/_rels/slideLayout1.xml.rels", rels([("rId1", "\(relNS)/slideMaster", "../slideMasters/slideMaster1.xml")]))
        put("ppt/theme/theme1.xml", theme)
        put("ppt/theme/theme2.xml", theme)
        put("ppt/notesMasters/notesMaster1.xml", notesMaster)
        put("ppt/notesMasters/_rels/notesMaster1.xml.rels", rels([("rId1", "\(relNS)/theme", "../theme/theme2.xml")]))

        for (k, s) in slides.enumerated() {
            let i = k + 1
            var slideRels = [
                ("rId1", "\(relNS)/slideLayout", "../slideLayouts/slideLayout1.xml"),
                ("rId3", "\(relNS)/notesSlide", "../notesSlides/notesSlide\(i).xml"),
            ]
            if let shapes = s.shapes {
                var imageIDs: [Int: String] = [:]   // shape index → relationship id
                var n = 0
                for (j, sh) in shapes.enumerated() where sh.kind == .image {
                    guard let d = sh.image else { continue }
                    n += 1
                    files["ppt/media/image\(i)_\(n).png"] = d
                    imageIDs[j] = "rId\(10 + n)"
                    slideRels.append(("rId\(10 + n)", "\(relNS)/image", "../media/image\(i)_\(n).png"))
                }
                put("ppt/slides/slide\(i).xml", slide(i, shapes: shapes, images: imageIDs))
            } else {
                files["ppt/media/image\(i).png"] = s.png
                slideRels.insert(("rId2", "\(relNS)/image", "../media/image\(i).png"), at: 1)
                put("ppt/slides/slide\(i).xml", slide(i, title: s.title))
            }
            put("ppt/slides/_rels/slide\(i).xml.rels", rels(slideRels))
            put("ppt/notesSlides/notesSlide\(i).xml", notesSlide(s.notes))
            put("ppt/notesSlides/_rels/notesSlide\(i).xml.rels", rels([
                ("rId1", "\(relNS)/notesMaster", "../notesMasters/notesMaster1.xml"),
                ("rId2", "\(relNS)/slide", "../slides/slide\(i).xml"),
            ]))
        }

        for (path, data) in files {
            let u = dir.appendingPathComponent(path)
            try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: u)
        }
        let out = dir.appendingPathComponent("out.pptx")
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = dir
        // [Content_Types].xml first, then everything else.
        zip.arguments = ["-q", "-X", "-D", "-r", "out.pptx", "[Content_Types].xml", "_rels", "docProps", "ppt"]
        try zip.run()
        zip.waitUntilExit()
        guard zip.terminationStatus == 0, fm.fileExists(atPath: out.path) else {
            throw ClaudeError(message: "Couldn't package the PowerPoint file (zip failed).")
        }
        if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
        try fm.moveItem(at: out, to: url)
    }

    // MARK: Parts

    static func esc(_ s: String) -> String {
        var out = ""
        for ch in s.unicodeScalars {
            switch ch {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            default:
                // XML 1.0 forbids most control characters.
                if ch.value < 0x20 && ch != "\n" && ch != "\t" && ch != "\r" { continue }
                out.unicodeScalars.append(ch)
            }
        }
        return out
    }

    private static func rels(_ list: [(String, String, String)]) -> String {
        "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
            + list.map { "<Relationship Id=\"\($0.0)\" Type=\"\($0.1)\" Target=\"\($0.2)\"/>" }.joined()
            + "</Relationships>"
    }

    private static func contentTypes(_ n: Int) -> String {
        let pml = "application/vnd.openxmlformats-officedocument.presentationml"
        var s = """
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">\
        <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>\
        <Default Extension="xml" ContentType="application/xml"/>\
        <Default Extension="png" ContentType="image/png"/>\
        <Override PartName="/ppt/presentation.xml" ContentType="\(pml).presentation.main+xml"/>\
        <Override PartName="/ppt/slideMasters/slideMaster1.xml" ContentType="\(pml).slideMaster+xml"/>\
        <Override PartName="/ppt/slideLayouts/slideLayout1.xml" ContentType="\(pml).slideLayout+xml"/>\
        <Override PartName="/ppt/notesMasters/notesMaster1.xml" ContentType="\(pml).notesMaster+xml"/>\
        <Override PartName="/ppt/theme/theme1.xml" ContentType="application/vnd.openxmlformats-officedocument.theme+xml"/>\
        <Override PartName="/ppt/theme/theme2.xml" ContentType="application/vnd.openxmlformats-officedocument.theme+xml"/>\
        <Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>\
        <Override PartName="/docProps/app.xml" ContentType="application/vnd.openxmlformats-officedocument.extended-properties+xml"/>
        """
        for i in 1...n {
            s += "<Override PartName=\"/ppt/slides/slide\(i).xml\" ContentType=\"\(pml).slide+xml\"/>"
            s += "<Override PartName=\"/ppt/notesSlides/notesSlide\(i).xml\" ContentType=\"\(pml).notesSlide+xml\"/>"
        }
        return s + "</Types>"
    }

    private static func core(title: String) -> String {
        let now = ISO8601DateFormatter().string(from: Date())
        return """
        <cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" \
        xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/" \
        xmlns:dcmitype="http://purl.org/dc/dcmitype/" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">\
        <dc:title>\(esc(title))</dc:title><dc:creator>Design Studio</dc:creator>\
        <dcterms:created xsi:type="dcterms:W3CDTF">\(now)</dcterms:created>\
        <dcterms:modified xsi:type="dcterms:W3CDTF">\(now)</dcterms:modified>\
        </cp:coreProperties>
        """
    }

    private static func app(_ n: Int) -> String {
        """
        <Properties xmlns="http://schemas.openxmlformats.org/officeDocument/2006/extended-properties" \
        xmlns:vt="http://schemas.openxmlformats.org/officeDocument/2006/docPropsVTypes">\
        <Application>Design Studio</Application><Slides>\(n)</Slides><Notes>\(n)</Notes><PresentationFormat>Widescreen</PresentationFormat>\
        </Properties>
        """
    }

    private static func presentation(_ n: Int) -> String {
        let ids = (1...n).map { "<p:sldId id=\"\(255 + $0)\" r:id=\"rId\(9 + $0)\"/>" }.joined()
        return """
        <p:presentation \(ns) saveSubsetFonts="1">\
        <p:sldMasterIdLst><p:sldMasterId id="2147483648" r:id="rId1"/></p:sldMasterIdLst>\
        <p:notesMasterIdLst><p:notesMasterId r:id="rId2"/></p:notesMasterIdLst>\
        <p:sldIdLst>\(ids)</p:sldIdLst>\
        <p:sldSz cx="\(cx)" cy="\(cy)"/><p:notesSz cx="6858000" cy="9144000"/>\
        </p:presentation>
        """
    }

    private static let group = """
    <p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>\
    <p:grpSpPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/><a:chOff x="0" y="0"/><a:chExt cx="0" cy="0"/></a:xfrm></p:grpSpPr>
    """

    private static let clrMap = #"<p:clrMap bg1="lt1" tx1="dk1" bg2="lt2" tx2="dk2" accent1="accent1" accent2="accent2" accent3="accent3" accent4="accent4" accent5="accent5" accent6="accent6" hlink="hlink" folHlink="folHlink"/>"#

    private static var master: String {
        """
        <p:sldMaster \(ns)>\
        <p:cSld><p:bg><p:bgRef idx="1001"><a:schemeClr val="bg1"/></p:bgRef></p:bg><p:spTree>\(group)</p:spTree></p:cSld>\
        \(clrMap)\
        <p:sldLayoutIdLst><p:sldLayoutId id="2147483649" r:id="rId1"/></p:sldLayoutIdLst>\
        </p:sldMaster>
        """
    }

    private static var layout: String {
        """
        <p:sldLayout \(ns) type="blank" preserve="1">\
        <p:cSld name="Blank"><p:spTree>\(group)</p:spTree></p:cSld>\
        <p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr>\
        </p:sldLayout>
        """
    }

    private static var notesMaster: String {
        """
        <p:notesMaster \(ns)>\
        <p:cSld><p:bg><p:bgRef idx="1001"><a:schemeClr val="bg1"/></p:bgRef></p:bg><p:spTree>\(group)\
        <p:sp><p:nvSpPr><p:cNvPr id="2" name="Slide Image Placeholder 1"/><p:cNvSpPr><a:spLocks noGrp="1" noRot="1" noChangeAspect="1"/></p:cNvSpPr>\
        <p:nvPr><p:ph type="sldImg" idx="2"/></p:nvPr></p:nvSpPr>\
        <p:spPr><a:xfrm><a:off x="685800" y="1143000"/><a:ext cx="5486400" cy="3086100"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom>\
        <a:noFill/><a:ln w="12700"><a:solidFill><a:prstClr val="black"/></a:solidFill></a:ln></p:spPr></p:sp>\
        <p:sp><p:nvSpPr><p:cNvPr id="3" name="Notes Placeholder 2"/><p:cNvSpPr><a:spLocks noGrp="1"/></p:cNvSpPr>\
        <p:nvPr><p:ph type="body" sz="quarter" idx="3"/></p:nvPr></p:nvSpPr>\
        <p:spPr><a:xfrm><a:off x="685800" y="4400550"/><a:ext cx="5486400" cy="3600450"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></p:spPr>\
        <p:txBody><a:bodyPr vert="horz" lIns="91440" tIns="45720" rIns="91440" bIns="45720" rtlCol="0"/><a:lstStyle/><a:p><a:endParaRPr lang="en-US"/></a:p></p:txBody></p:sp>\
        </p:spTree></p:cSld>\
        \(clrMap)\
        <p:notesStyle><a:lvl1pPr marL="0" algn="l" defTabSz="914400" rtl="0" eaLnBrk="1" latinLnBrk="0" hangingPunct="1">\
        <a:defRPr sz="1200" kern="1200"><a:solidFill><a:schemeClr val="tx1"/></a:solidFill><a:latin typeface="+mn-lt"/><a:ea typeface="+mn-ea"/><a:cs typeface="+mn-cs"/></a:defRPr>\
        </a:lvl1pPr></p:notesStyle>\
        </p:notesMaster>
        """
    }

    private static func slide(_ i: Int, title: String) -> String {
        """
        <p:sld \(ns)>\
        <p:cSld><p:spTree>\(group)\
        <p:pic><p:nvPicPr><p:cNvPr id="2" name="Slide \(i)" descr="\(esc(title))"/><p:cNvPicPr><a:picLocks noChangeAspect="1"/></p:cNvPicPr><p:nvPr/></p:nvPicPr>\
        <p:blipFill><a:blip r:embed="rId2"/><a:stretch><a:fillRect/></a:stretch></p:blipFill>\
        <p:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="\(cx)" cy="\(cy)"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></p:spPr></p:pic>\
        </p:spTree></p:cSld>\
        <p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr>\
        </p:sld>
        """
    }

    // MARK: Editable slides

    private static func emu(_ px: Double) -> Int { Int((px * 6350).rounded()) }   // 1920 px = 12192000 EMU

    private static func hex(_ c: RGBA) -> String {
        String(format: "%02X%02X%02X", max(0, min(255, c.r)), max(0, min(255, c.g)), max(0, min(255, c.b)))
    }

    private static func fillXML(_ c: RGBA) -> String {
        let alpha = c.a < 0.999 ? "<a:alpha val=\"\(max(0, Int(c.a * 100_000)))\"/>" : ""
        return "<a:solidFill><a:srgbClr val=\"\(hex(c))\">\(alpha)</a:srgbClr></a:solidFill>"
    }

    /// A web font stack's first usable family as a font PowerPoint knows.
    static func fontName(_ css: String) -> String {
        let first = css.split(separator: ",").first.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"'")) } ?? "Arial"
        switch first.lowercased() {
        case "-apple-system", "system-ui", "blinkmacsystemfont", "ui-sans-serif", "sans-serif", "sf pro", "sf pro display", "sf pro text": return "Helvetica Neue"
        case "ui-serif", "serif": return "Georgia"
        case "ui-monospace", "monospace", "sf mono": return "Menlo"
        case "": return "Arial"
        default: return first
        }
    }

    private static func geometry(_ s: Shape, id: Int) -> String {
        "<a:xfrm><a:off x=\"\(emu(s.x))\" y=\"\(emu(s.y))\"/><a:ext cx=\"\(max(emu(s.w), 1))\" cy=\"\(max(emu(s.h), 1))\"/></a:xfrm>"
    }

    private static func shapeXML(_ s: Shape, id: Int, image rid: String?) -> String {
        let name = "\(s.kind == .text ? "Text" : s.kind == .image ? "Picture" : "Shape") \(id)"
        switch s.kind {
        case .image:
            guard let rid else { return "" }
            return "<p:pic><p:nvPicPr><p:cNvPr id=\"\(id)\" name=\"\(name)\"/><p:cNvPicPr><a:picLocks noChangeAspect=\"1\"/></p:cNvPicPr><p:nvPr/></p:nvPicPr>"
                + "<p:blipFill><a:blip r:embed=\"\(rid)\"/><a:stretch><a:fillRect/></a:stretch></p:blipFill>"
                + "<p:spPr>\(geometry(s, id: id))<a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></p:spPr></p:pic>"
        case .rect:
            let r = min(s.radius, min(s.w, s.h) / 2)
            let geom = r > 0.5
                ? "<a:prstGeom prst=\"roundRect\"><a:avLst><a:gd name=\"adj\" fmla=\"val \(Int(min(50_000, r / max(min(s.w, s.h), 1) * 100_000)))\"/></a:avLst></a:prstGeom>"
                : "<a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom>"
            let fill = s.fill.map(fillXML) ?? "<a:noFill/>"
            let line = s.line.map { "<a:ln w=\"\(emu($0.width))\">\(fillXML($0.color))</a:ln>" } ?? "<a:ln><a:noFill/></a:ln>"
            return "<p:sp><p:nvSpPr><p:cNvPr id=\"\(id)\" name=\"\(name)\"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr><p:spPr>\(geometry(s, id: id))\(geom)\(fill)\(line)</p:spPr></p:sp>"
        case .text:
            var paras = ""
            for p in s.paras {
                var ppr = "<a:pPr algn=\"\(p.align)\">"
                if let lh = p.lineHeight, lh > 0 { ppr += "<a:lnSpc><a:spcPts val=\"\(max(100, Int((lh * 50).rounded())))\"/></a:lnSpc>" }
                ppr += "<a:spcBef><a:spcPts val=\"0\"/></a:spcBef><a:spcAft><a:spcPts val=\"0\"/></a:spcAft></a:pPr>"
                var body = ""
                for r in p.runs {
                    let font = esc(fontName(r.font))
                    let rpr = "lang=\"en-US\" sz=\"\(max(100, min(400_000, Int((r.size * 50).rounded()))))\"\(r.bold ? " b=\"1\"" : "")\(r.italic ? " i=\"1\"" : "")\(r.underline ? " u=\"sng\"" : "")"
                        + (abs(r.spacing) > 0.01 ? " spc=\"\(Int((r.spacing * 50).rounded()))\"" : "") + " dirty=\"0\""
                    let props = "<a:rPr \(rpr)>\(fillXML(r.color))<a:latin typeface=\"\(font)\"/><a:cs typeface=\"\(font)\"/></a:rPr>"
                    body += r.lineBreak ? "<a:br>\(props)</a:br>" : "<a:r>\(props)<a:t>\(esc(r.text))</a:t></a:r>"
                }
                paras += "<a:p>\(ppr)\(body)</a:p>"
            }
            if paras.isEmpty { paras = "<a:p><a:endParaRPr lang=\"en-US\"/></a:p>" }
            return "<p:sp><p:nvSpPr><p:cNvPr id=\"\(id)\" name=\"\(name)\"/><p:cNvSpPr txBox=\"1\"/><p:nvPr/></p:nvSpPr>"
                + "<p:spPr>\(geometry(s, id: id))<a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom><a:noFill/></p:spPr>"
                + "<p:txBody><a:bodyPr wrap=\"\(s.wrap ? "square" : "none")\" lIns=\"0\" tIns=\"0\" rIns=\"0\" bIns=\"0\" rtlCol=\"0\" anchor=\"t\"><a:noAutofit/></a:bodyPr><a:lstStyle/>\(paras)</p:txBody></p:sp>"
        }
    }

    private static func slide(_ i: Int, shapes: [Shape], images: [Int: String]) -> String {
        var body = ""
        for (j, s) in shapes.enumerated() { body += shapeXML(s, id: j + 2, image: images[j]) }
        return """
        <p:sld \(ns)>\
        <p:cSld><p:spTree>\(group)\(body)</p:spTree></p:cSld>\
        <p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr>\
        </p:sld>
        """
    }

    private static func notesSlide(_ notes: String) -> String {
        let paras = notes.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        let body = paras.contains(where: { !$0.isEmpty })
            ? paras.map { $0.isEmpty ? "<a:p><a:endParaRPr lang=\"en-US\"/></a:p>" : "<a:p><a:r><a:rPr lang=\"en-US\" dirty=\"0\"/><a:t>\(esc($0))</a:t></a:r></a:p>" }.joined()
            : "<a:p><a:endParaRPr lang=\"en-US\"/></a:p>"
        return """
        <p:notes \(ns)>\
        <p:cSld><p:spTree>\(group)\
        <p:sp><p:nvSpPr><p:cNvPr id="2" name="Slide Image Placeholder 1"/><p:cNvSpPr><a:spLocks noGrp="1" noRot="1" noChangeAspect="1"/></p:cNvSpPr>\
        <p:nvPr><p:ph type="sldImg"/></p:nvPr></p:nvSpPr><p:spPr/></p:sp>\
        <p:sp><p:nvSpPr><p:cNvPr id="3" name="Notes Placeholder 2"/><p:cNvSpPr><a:spLocks noGrp="1"/></p:cNvSpPr>\
        <p:nvPr><p:ph type="body" idx="1"/></p:nvPr></p:nvSpPr><p:spPr/>\
        <p:txBody><a:bodyPr/><a:lstStyle/>\(body)</p:txBody></p:sp>\
        </p:spTree></p:cSld>\
        <p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr>\
        </p:notes>
        """
    }

    private static let theme = """
    <a:theme xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" name="Design Studio">\
    <a:themeElements>\
    <a:clrScheme name="Design Studio">\
    <a:dk1><a:sysClr val="windowText" lastClr="000000"/></a:dk1><a:lt1><a:sysClr val="window" lastClr="FFFFFF"/></a:lt1>\
    <a:dk2><a:srgbClr val="1F2937"/></a:dk2><a:lt2><a:srgbClr val="F3F4F6"/></a:lt2>\
    <a:accent1><a:srgbClr val="2563EB"/></a:accent1><a:accent2><a:srgbClr val="EA580C"/></a:accent2>\
    <a:accent3><a:srgbClr val="16A34A"/></a:accent3><a:accent4><a:srgbClr val="9333EA"/></a:accent4>\
    <a:accent5><a:srgbClr val="0891B2"/></a:accent5><a:accent6><a:srgbClr val="CA8A04"/></a:accent6>\
    <a:hlink><a:srgbClr val="2563EB"/></a:hlink><a:folHlink><a:srgbClr val="7C3AED"/></a:folHlink>\
    </a:clrScheme>\
    <a:fontScheme name="Design Studio">\
    <a:majorFont><a:latin typeface="Calibri Light"/><a:ea typeface=""/><a:cs typeface=""/></a:majorFont>\
    <a:minorFont><a:latin typeface="Calibri"/><a:ea typeface=""/><a:cs typeface=""/></a:minorFont>\
    </a:fontScheme>\
    <a:fmtScheme name="Design Studio">\
    <a:fillStyleLst><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:fillStyleLst>\
    <a:lnStyleLst>\
    <a:ln w="6350" cap="flat" cmpd="sng" algn="ctr"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:prstDash val="solid"/></a:ln>\
    <a:ln w="12700" cap="flat" cmpd="sng" algn="ctr"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:prstDash val="solid"/></a:ln>\
    <a:ln w="19050" cap="flat" cmpd="sng" algn="ctr"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:prstDash val="solid"/></a:ln>\
    </a:lnStyleLst>\
    <a:effectStyleLst><a:effectStyle><a:effectLst/></a:effectStyle><a:effectStyle><a:effectLst/></a:effectStyle><a:effectStyle><a:effectLst/></a:effectStyle></a:effectStyleLst>\
    <a:bgFillStyleLst><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:bgFillStyleLst>\
    </a:fmtScheme>\
    </a:themeElements>\
    <a:objectDefaults/><a:extraClrSchemeLst/>\
    </a:theme>
    """
}
