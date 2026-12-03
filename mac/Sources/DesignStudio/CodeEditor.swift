import SwiftUI
import AppKit

// MARK: - Editor (opened by clicking a text file in the Files tree)

/// A text file of the design in place of the canvas: line numbers, syntax colours, ⌘F to find, ⌘S to save as a new
/// version, and a diff against the unsaved or the previous version.
struct CodeEditorView: View {
    @Environment(AppModel.self) private var model
    let file: AppModel.OpenFile
    @State private var showDiff = false
    @AppStorage("codeWrapLines") private var wrap = false
    @State private var base: Base = .previous

    enum Base: String, CaseIterable { case saved = "Unsaved changes", previous = "Previous version" }

    private var path: String { file.editPath ?? file.name }
    private var previousText: String? {
        guard let i = model.viewing, i > 0 else { return nil }
        return Workspace.text(of: model.project?.versions[safe: i - 1], path)
    }

    var body: some View {
        let dirty = model.codeIsDirty
        VStack(spacing: 0) {
            header(dirty: dirty)
            Divider()
            if showDiff {
                diff
            } else {
                CodeTextView(text: Binding(get: { model.codeDraft }, set: { model.codeDraft = $0 }), language: CodeLanguage(path: path), wrap: wrap)
                    .id("\(model.viewing ?? -1)/\(path)")
                    .clipped()
            }
        }
    }

    private func header(dirty: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: FilesView.icon(path)).foregroundStyle(.secondary)
            Text(path).font(.system(size: 12.5, weight: .medium, design: .monospaced)).lineLimit(1).truncationMode(.middle)
            if dirty { Circle().fill(Color.yellow).frame(width: 7, height: 7).help("Unsaved edits") }
            Spacer(minLength: 8)
            if showDiff {
                Menu {
                    ForEach(Base.allCases, id: \.self) { b in
                        Button(b.rawValue) { base = b }.disabled(b == .previous && previousText == nil)
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(base.rawValue)
                        Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).opacity(0.6)
                    }
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 10).frame(height: 26)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.07)))
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }
            if !showDiff {
                Button { wrap.toggle() } label: { Label("Wrap", systemImage: "arrow.turn.down.left") }
                    .buttonStyle(HeaderPillButtonStyle(active: wrap)).help("Line wrapping")
            }
            HStack(spacing: 2) {
                ForEach([(false, "Code"), (true, "Diff")], id: \.0) { on, title in
                    Button(title) { showDiff = on }
                        .buttonStyle(HeaderPillButtonStyle(active: showDiff == on, plain: true))
                }
            }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
            .onChange(of: showDiff) { _, on in if on { base = dirty || previousText == nil ? .saved : .previous } }
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(model.codeDraft, forType: .string)
            } label: { Label("Copy", systemImage: "doc.on.doc") }
                .buttonStyle(HeaderPillButtonStyle()).help("Copy file")
            Button("Save as New Version") { model.saveCode() }
                .buttonStyle(HeaderPillButtonStyle(prominent: true))
                .disabled(!dirty || model.isGeneratingHere)
                .help("Save (⌘S)")
            Button { if model.confirmLeaveCode() { model.openFile = nil } } label: { Label("Close", systemImage: "xmark") }
                .buttonStyle(HeaderPillButtonStyle()).help("Show design (⌥⌘U)")
        }
        .padding(.horizontal, 14).frame(height: 42)
        .background(Color(nsColor: .windowBackgroundColor))
        .zIndex(1)
    }

    @ViewBuilder private var diff: some View {
        let old = base == .saved ? model.codeOriginal : (previousText ?? "")
        let hunks = LineDiff.hunks(old: old, new: model.codeDraft)
        if hunks.isEmpty {
            Text(base == .saved ? "No unsaved changes" : "Same as the previous version")
                .font(.system(size: 12)).foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView([.vertical, .horizontal]) {
                DiffLines(hunks: hunks).padding(16).frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .defaultScrollAnchor(.topLeading)
            .background(Color(nsColor: .textBackgroundColor))
        }
    }
}

// MARK: - NSTextView wrapper

struct CodeTextView: NSViewRepresentable {
    @Binding var text: String
    var language: CodeLanguage
    var wrap = false

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let tv = CodeNSTextView(usingTextLayoutManager: false)
        tv.delegate = context.coordinator
        tv.isRichText = false
        tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.usesFindBar = true
        tv.isIncrementalSearchingEnabled = true
        tv.font = SyntaxHighlighter.font
        tv.backgroundColor = .textBackgroundColor
        tv.textContainerInset = NSSize(width: 6, height: 8)
        tv.isVerticallyResizable = true
        tv.string = text

        let sv = NSScrollView()
        sv.documentView = tv
        sv.hasVerticalScroller = true
        sv.hasHorizontalScroller = true
        sv.drawsBackground = true
        sv.backgroundColor = .textBackgroundColor
        sv.verticalRulerView = LineNumberRuler(scrollView: sv, textView: tv)
        sv.hasVerticalRuler = true
        sv.rulersVisible = true

        context.coordinator.textView = tv
        Self.setWrap(wrap, tv, sv)
        context.coordinator.wrapped = wrap
        SyntaxHighlighter.apply(to: tv.textStorage!, language: language)
        DispatchQueue.main.async { tv.window?.makeFirstResponder(tv) }
        return sv
    }

    func updateNSView(_ sv: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let tv = sv.documentView as? NSTextView else { return }
        if context.coordinator.wrapped != wrap {
            context.coordinator.wrapped = wrap
            Self.setWrap(wrap, tv, sv)
        }
        guard tv.string != text else { return }
        let sel = tv.selectedRange()
        tv.string = text
        tv.setSelectedRange(NSRange(location: min(sel.location, (text as NSString).length), length: 0))
        SyntaxHighlighter.apply(to: tv.textStorage!, language: language)
    }

    /// Wrapping off keeps one line per row (and a horizontal scroller); on, lines break at the editor's width.
    static func setWrap(_ on: Bool, _ tv: NSTextView, _ sv: NSScrollView) {
        let huge = CGFloat.greatestFiniteMagnitude
        tv.maxSize = NSSize(width: huge, height: huge)
        if on {
            sv.hasHorizontalScroller = false
            tv.isHorizontallyResizable = false
            tv.autoresizingMask = [.width]
            tv.textContainer?.widthTracksTextView = true
            tv.textContainer?.containerSize = NSSize(width: sv.contentSize.width, height: huge)
            tv.setFrameSize(NSSize(width: sv.contentSize.width, height: tv.frame.height))
        } else {
            sv.hasHorizontalScroller = true
            tv.isHorizontallyResizable = true
            tv.autoresizingMask = []
            tv.textContainer?.widthTracksTextView = false
            tv.textContainer?.containerSize = NSSize(width: huge, height: huge)
        }
        tv.layoutManager?.ensureLayout(for: tv.textContainer!)
        tv.needsDisplay = true
        sv.verticalRulerView?.needsDisplay = true
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CodeTextView
        var wrapped = false
        weak var textView: NSTextView?
        init(_ p: CodeTextView) { parent = p }

        func textDidChange(_ n: Notification) {
            guard let tv = n.object as? NSTextView else { return }
            SyntaxHighlighter.apply(to: tv.textStorage!, language: parent.language)
            parent.text = tv.string
        }
    }
}

/// Handles ⌘F / ⌘G itself, so find works whether or not the app's menu has the Find items.
final class CodeNSTextView: NSTextView {
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        let flags = e.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.capsLock)
        if window?.firstResponder === self, flags.contains(.command), !flags.contains(.option), !flags.contains(.control) {
            var action: NSTextFinder.Action?
            switch e.charactersIgnoringModifiers?.lowercased() {
            case "f": action = flags.contains(.shift) ? nil : .showFindInterface
            case "g": action = flags.contains(.shift) ? .previousMatch : .nextMatch
            default: break
            }
            if let action {
                let item = NSMenuItem()
                item.tag = Int(action.rawValue)
                performTextFinderAction(item)
                return true
            }
        }
        return super.performKeyEquivalent(with: e)
    }
}

// MARK: - Line numbers

final class LineNumberRuler: NSRulerView {
    private weak var textView: NSTextView?
    private let numberFont = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)

    init(scrollView: NSScrollView, textView: NSTextView) {
        self.textView = textView
        super.init(scrollView: scrollView, orientation: .verticalRuler)
        clientView = textView
        ruleThickness = 40
        NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: NSText.didChangeNotification, object: textView)
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
    }
    required init(coder: NSCoder) { fatalError() }
    deinit { NotificationCenter.default.removeObserver(self) }

    @objc private func refresh() {
        if let tv = textView {
            let lines = max(1, tv.string.utf8.reduce(1) { $1 == 10 ? $0 + 1 : $0 })
            let t = CGFloat(String(lines).count) * 7 + 24
            if abs(ruleThickness - max(40, t)) > 0.5 { ruleThickness = max(40, t) }
        }
        needsDisplay = true
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let tv = textView, let lm = tv.layoutManager, let tc = tv.textContainer else { return }
        NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }
        NSBezierPath(rect: bounds).setClip()
        NSColor.controlBackgroundColor.setFill()
        bounds.fill()
        NSColor.separatorColor.setFill()
        NSRect(x: bounds.maxX - 1, y: bounds.minY, width: 1, height: bounds.height).fill()

        let ns = tv.string as NSString
        let attrs: [NSAttributedString.Key: Any] = [.font: numberFont, .foregroundColor: NSColor.tertiaryLabelColor]
        func draw(_ n: Int, _ frag: NSRect) {
            let s = NSAttributedString(string: String(n), attributes: attrs)
            let y = convert(NSPoint(x: 0, y: frag.minY + tv.textContainerOrigin.y), from: tv).y
            let size = s.size()
            s.draw(at: NSPoint(x: bounds.width - size.width - 8, y: y + (frag.height - size.height) / 2))
        }

        if ns.length > 0 {
            let glyphs = lm.glyphRange(forBoundingRect: tv.visibleRect, in: tc)
            let chars = lm.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            var idx = ns.lineRange(for: NSRange(location: chars.location, length: 0)).location
            var number = ns.substring(to: idx).utf8.reduce(1) { $1 == 10 ? $0 + 1 : $0 }
            while idx < ns.length, idx <= NSMaxRange(chars) {
                let lr = ns.lineRange(for: NSRange(location: idx, length: 0))
                let frag = lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: lr.location), effectiveRange: nil)
                draw(number, frag)
                number += 1
                idx = NSMaxRange(lr)
            }
        }
        // The empty last line (after a trailing newline, or an empty file).
        if ns.length == 0 || ns.hasSuffix("\n") {
            let extra = lm.extraLineFragmentRect
            if !extra.isEmpty { draw(ns.substring(to: ns.length).utf8.reduce(1) { $1 == 10 ? $0 + 1 : $0 }, extra) }
        }
    }
}

// MARK: - Syntax colours

enum CodeLanguage {
    case html, css, js, json, markdown, plain

    init(path: String) {
        switch (path as NSString).pathExtension.lowercased() {
        case "html", "htm", "svg", "xml": self = .html
        case "css", "scss": self = .css
        case "js", "mjs", "ts", "jsx", "tsx": self = .js
        case "json": self = .json
        case "md", "markdown": self = .markdown
        default: self = .plain
        }
    }
}

enum SyntaxHighlighter {
    static let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)

    private struct Rule {
        let re: NSRegularExpression
        let group: Int
        let color: NSColor
        init(_ pattern: String, _ color: NSColor, group: Int = 0, lines: Bool = false) {
            re = try! NSRegularExpression(pattern: pattern, options: lines ? [.anchorsMatchLines] : [])
            self.group = group; self.color = color
        }
    }

    private static let comment = NSColor.systemGreen
    private static let string = NSColor.systemOrange
    private static let keyword = NSColor.systemPurple
    private static let name = NSColor.systemTeal
    private static let number = NSColor.systemBlue

    private static let strings = #""(?:[^"\\\n]|\\.)*"|'(?:[^'\\\n]|\\.)*'"#
    private static let cssRules: [Rule] = [
        Rule(#"@[a-zA-Z-]+"#, keyword),
        Rule(#"(?<![\w-])(-?-?[a-zA-Z][\w-]*)(?=\s*:\s*[^;{}]*[;}])"#, name, group: 1),
        Rule(#"#[0-9a-fA-F]{3,8}\b|-?\b\d*\.?\d+(?:px|rem|em|%|vh|vw|vmin|vmax|ms|s|deg|fr|ch)?"#, number),
        Rule(strings, string),
        Rule(#"/\*[\s\S]*?\*/"#, comment),
    ]
    private static let jsRules: [Rule] = [
        Rule(#"\b(?:const|let|var|function|return|if|else|for|while|do|switch|case|break|continue|new|class|extends|import|export|from|default|async|await|try|catch|finally|throw|typeof|instanceof|in|of|this|null|undefined|true|false|void|delete|yield|static|super|interface|type|enum)\b"#, keyword),
        Rule(#"\b\d+(?:\.\d+)?\b"#, number),
        Rule(strings + #"|`(?:[^`\\]|\\.)*`"#, string),
        Rule(#"(?<![:\w])//[^\n]*"#, comment),
        Rule(#"/\*[\s\S]*?\*/"#, comment),
    ]
    private static let jsonRules: [Rule] = [
        Rule(#"\b(?:true|false|null)\b"#, keyword),
        Rule(#"-?\b\d+(?:\.\d+)?(?:[eE][+-]?\d+)?\b"#, number),
        Rule(#""(?:[^"\\\n]|\\.)*""#, string),
        Rule(#"("(?:[^"\\\n]|\\.)*")\s*:"#, name, group: 1),
    ]
    private static let htmlRules: [Rule] = [
        Rule(#"</?[a-zA-Z][a-zA-Z0-9-]*|/?>"#, keyword),
        Rule(#"\s([a-zA-Z_:@][\w:.-]*)(?==)"#, name, group: 1),
        Rule(#""[^"]*"|'[^']*'"#, string),
        Rule(#"<![a-zA-Z][^>]*>"#, number),
    ]
    private static let markdownRules: [Rule] = [
        Rule(#"\[[^\]\n]+\]\([^)\n]+\)"#, name),
        Rule(#"\*\*[^*\n]+\*\*"#, number),
        Rule(#"`[^`\n]+`"#, string),
        Rule(#"^#{1,6} .*$"#, keyword, lines: true),
        Rule(#"```[\s\S]*?```"#, string),
    ]
    private static let blockRe = [
        (try! NSRegularExpression(pattern: #"<style\b[^>]*>([\s\S]*?)</style>"#, options: .caseInsensitive), cssRules),
        (try! NSRegularExpression(pattern: #"<script\b[^>]*>([\s\S]*?)</script>"#, options: .caseInsensitive), jsRules),
    ]
    private static let htmlComment = Rule(#"<!--[\s\S]*?-->"#, comment)

    static func apply(to storage: NSTextStorage, language: CodeLanguage) {
        let ns = storage.string as NSString
        let full = NSRange(location: 0, length: ns.length)
        storage.beginEditing()
        storage.setAttributes([.font: font, .foregroundColor: NSColor.labelColor], range: full)
        func paint(_ rules: [Rule], _ range: NSRange) {
            for r in rules {
                r.re.enumerateMatches(in: storage.string, options: [], range: range) { m, _, _ in
                    guard let m else { return }
                    let g = m.range(at: r.group)
                    if g.location != NSNotFound { storage.addAttribute(.foregroundColor, value: r.color, range: g) }
                }
            }
        }
        switch language {
        case .css: paint(cssRules, full)
        case .js: paint(jsRules, full)
        case .json: paint(jsonRules, full)
        case .markdown: paint(markdownRules, full)
        case .plain: break
        case .html:
            paint(htmlRules, full)
            for (re, rules) in blockRe {
                re.enumerateMatches(in: storage.string, options: [], range: full) { m, _, _ in
                    guard let m, m.numberOfRanges > 1 else { return }
                    let r = m.range(at: 1)
                    guard r.location != NSNotFound, r.length > 0 else { return }
                    storage.addAttribute(.foregroundColor, value: NSColor.labelColor, range: r)
                    paint(rules, r)
                }
            }
            paint([htmlComment], full)
        }
        storage.endEditing()
    }
}

/// Compact rounded button used in the code editor's header, in the same style as the app's other pills.
struct HeaderPillButtonStyle: ButtonStyle {
    var prominent = false
    var active = false
    var plain = false   // segment inside a group: no chrome of its own unless active
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(.titleAndIcon)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(prominent ? Color.white : active ? Color.primary : plain ? Color.secondary : Color.primary)
            .padding(.horizontal, plain ? 12 : 10).frame(height: plain ? 22 : 26)
            .background(RoundedRectangle(cornerRadius: plain ? 6 : 7, style: .continuous)
                .fill(prominent ? Color.appAccent : active ? Color.primary.opacity(plain ? 0.14 : 0.12) : plain ? .clear : Color.primary.opacity(0.07)))
            .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.4)
            .contentShape(Rectangle())
    }
}
