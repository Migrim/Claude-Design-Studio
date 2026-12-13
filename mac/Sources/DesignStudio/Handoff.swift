import SwiftUI
import AppKit
import WebKit
import AVFoundation
import CoreVideo
import PDFKit
import ImageIO
import UniformTypeIdentifiers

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

