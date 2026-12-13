import SwiftUI
import AppKit

// MARK: - Model

/// One adjustable value of a design: a CSS custom property, either marked by Claude with
/// `/* @tweak kind "Label" … */` or detected in the design's :root block.
struct Tweak: Identifiable, Hashable {
    enum Kind: String { case color, range, font, select, text }
    var name: String            // "--accent"
    var label: String
    var kind: Kind
    var value: String           // as written in the source
    var min: Double = 0
    var max: Double = 100
    var step: Double = 1
    var unit: String = ""
    var options: [String] = []
    var annotated: Bool
    var id: String { name }
}

enum Tweaks {
    static let defaultFonts = ["Inter", "DM Sans", "Manrope", "Space Grotesk", "IBM Plex Sans", "Outfit",
                               "Fraunces", "Playfair Display", "DM Serif Display", "Instrument Serif", "Newsreader",
                               "JetBrains Mono", "IBM Plex Mono"]

    private static let annotatedRe = try! NSRegularExpression(
        pattern: #"(--[A-Za-z0-9_-]+)\s*:\s*([^;{}]+?)\s*;[ \t]*/\*\s*@tweak\s+([a-z]+)([^*]*)\*/"#)
    private static let argRe = try! NSRegularExpression(pattern: #""([^"]*)"|'([^']*)'|(\S+)"#)
    private static let rootRe = try! NSRegularExpression(pattern: #"(?:^|[\s}])(?::root|html)\s*\{([^}]*)\}"#)
    private static let declRe = try! NSRegularExpression(pattern: #"(--[A-Za-z0-9_-]+)\s*:\s*([^;{}]+?)\s*;"#)
    private static let numRe = try! NSRegularExpression(pattern: #"^\s*(-?\d*\.?\d+)\s*([a-z%]*)\s*$"#)

    /// The controls for a page: Claude's annotated ones, or (for older designs) variables detected in :root.
    static func parse(_ html: String) -> [Tweak] {
        let ns = html as NSString
        var out: [Tweak] = []
        var seen = Set<String>()
        for m in annotatedRe.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let name = ns.substring(with: m.range(at: 1))
            guard seen.insert(name).inserted else { continue }
            let value = ns.substring(with: m.range(at: 2))
            let kind = Tweak.Kind(rawValue: ns.substring(with: m.range(at: 3))) ?? .text
            out.append(make(name: name, value: value, kind: kind, args: args(ns.substring(with: m.range(at: 4))), annotated: true))
        }
        if !out.isEmpty { return out }

        // Fallback: the first :root block's variables that look adjustable.
        guard let root = rootRe.firstMatch(in: html, range: NSRange(location: 0, length: ns.length)) else { return [] }
        let body = ns.substring(with: root.range(at: 1)) as NSString
        for m in declRe.matches(in: body as String, range: NSRange(location: 0, length: body.length)) {
            let name = body.substring(with: m.range(at: 1)), value = body.substring(with: m.range(at: 2))
            let lower = name.lowercased()
            guard seen.insert(name).inserted, !lower.hasPrefix("--z"), !lower.contains("index") else { continue }
            var kind: Tweak.Kind?
            if CSSColor.parse(value) != nil { kind = .color }
            else if number(value) != nil { kind = .range }
            else if lower.contains("font") || lower.contains("family") { kind = .font }
            if let kind { out.append(make(name: name, value: value, kind: kind, args: [], annotated: false)) }
            if out.count >= 16 { break }
        }
        return out
    }

    private static func args(_ s: String) -> [String] {
        let ns = s as NSString
        return argRe.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { m in
            for g in 1...3 where m.range(at: g).location != NSNotFound { return ns.substring(with: m.range(at: g)) }
            return ""
        }
    }

    private static func make(name: String, value: String, kind: Tweak.Kind, args: [String], annotated: Bool) -> Tweak {
        var a = args
        // The first argument is the label unless it's a number.
        let label = a.first.flatMap { Double($0) == nil ? $0 : nil } ?? defaultLabel(name)
        if a.first == label { a.removeFirst() }
        var t = Tweak(name: name, label: label, kind: kind, value: value, annotated: annotated)
        switch kind {
        case .range:
            guard let (v, unit) = number(value) else { t.kind = .text; return t }
            t.unit = unit
            let lowerName = name.lowercased()
            let nums = a.compactMap(Double.init)
            if lowerName.contains("weight") && unit.isEmpty {
                (t.min, t.max, t.step) = (100, 900, 100)
            } else {
                switch unit {
                case "px": (t.min, t.max, t.step) = (Swift.min(0, v * 2.5), Swift.max(48, (v * 2.5).rounded()), 1)
                case "rem", "em": (t.min, t.max, t.step) = (0, Swift.max(4, v * 2.5), 0.05)
                case "%", "vw", "vh": (t.min, t.max, t.step) = (0, 100, 1)
                case "ms": (t.min, t.max, t.step) = (0, Swift.max(1000, v * 3), 10)
                case "s": (t.min, t.max, t.step) = (0, Swift.max(2, v * 3), 0.05)
                case "deg": (t.min, t.max, t.step) = (-180, 180, 1)
                default: (t.min, t.max, t.step) = v <= 4 ? (0, Swift.max(2, v * 2.5), 0.05) : (0, v * 2.5, 1)
                }
            }
            if nums.count >= 2 { t.min = nums[0]; t.max = nums[1] }
            if nums.count >= 3, nums[2] > 0 { t.step = nums[2] }
            t.min = Swift.min(t.min, v); t.max = Swift.max(t.max, v)
            if t.max <= t.min { t.max = t.min + 1 }
        case .font:
            let current = primaryFamily(value)
            var opts = a.isEmpty ? defaultFonts : a
            if !current.isEmpty, !opts.contains(current) { opts.insert(current, at: 0) }
            t.options = opts
        case .select:
            t.options = a.contains(value) || a.isEmpty ? a : [value] + a
            if t.options.count < 2 { t.kind = .text }
        case .color, .text: break
        }
        return t
    }

    static func defaultLabel(_ name: String) -> String {
        let s = name.drop { $0 == "-" }.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
        return s.prefix(1).uppercased() + s.dropFirst()
    }

    /// "12px" → (12, "px"); nil for anything that isn't a single number with an optional unit.
    static func number(_ s: String) -> (Double, String)? {
        let ns = s as NSString
        guard let m = numRe.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)),
              let v = Double(ns.substring(with: m.range(at: 1))) else { return nil }
        return (v, ns.substring(with: m.range(at: 2)))
    }

    static func format(_ v: Double, unit: String) -> String {
        var s = String(format: "%.3f", v)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        if s == "-0" { s = "0" }
        return s + unit
    }

    /// `"Fraunces", Georgia, serif` → `Fraunces`
    static func primaryFamily(_ stack: String) -> String {
        (stack.split(separator: ",").first.map(String.init) ?? "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"' ").union(.whitespaces))
    }

    /// Swaps the first family of a font stack, keeping the fallbacks.
    static func replacingFamily(_ stack: String, with family: String) -> String {
        var parts = stack.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        let quoted = family.contains(" ") ? "\"\(family)\"" : family
        if parts.isEmpty { return quoted }
        parts[0] = quoted
        return parts.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: ", ")
    }

    // MARK: Writing values back

    /// Writes new values into a page's source: the @tweak-marked declaration if there is one,
    /// else the first declaration in a :root block, else the first declaration anywhere.
    static func write(_ values: [String: String], fonts: [String], into html: String) -> String {
        var out = html
        for (name, value) in values {
            let n = NSRegularExpression.escapedPattern(for: name)
            let tpl = "$1" + NSRegularExpression.escapedTemplate(for: value) + "$2"
            for pattern in ["(\(n)\\s*:\\s*)[^;{}]+?(\\s*;[ \\t]*/\\*\\s*@tweak)",
                            "((?::root|html)\\s*\\{[^}]*?\(n)\\s*:\\s*)[^;{}]+?(\\s*;)",
                            "(\(n)\\s*:\\s*)[^;{}]+?(\\s*;)"] {
                let re = try! NSRegularExpression(pattern: pattern)
                let ns = out as NSString
                if let m = re.firstMatch(in: out, range: NSRange(location: 0, length: ns.length)) {
                    out = ns.replacingCharacters(in: m.range, with: re.replacementString(for: m, in: out, offset: 0, template: tpl))
                    break
                }
            }
        }
        for f in Set(fonts) { out = ensureFontLink(out, family: f) }
        return out
    }

    static func fontURL(_ family: String) -> String {
        // The v1 API returns whichever of these weights exist instead of failing on missing ones.
        "https://fonts.googleapis.com/css?family=\(family.replacingOccurrences(of: " ", with: "+")):300,400,500,600,700,800&display=swap"
    }

    static func ensureFontLink(_ html: String, family: String) -> String {
        if html.contains("family=\(family.replacingOccurrences(of: " ", with: "+"))") { return html }
        let link = "<link rel=\"stylesheet\" href=\"\(fontURL(family))\">\n"
        var out = html
        if let r = out.range(of: "</head>", options: .caseInsensitive) { out.insert(contentsOf: link, at: r.lowerBound) }
        else { out = link + out }
        return out
    }

    static let addControlsPrompt = """
    Add tweak controls: expose this design's most important adjustable values (brand/accent colours, background and text colours, display and body fonts, base font size, corner radius, section spacing, content width) as CSS custom properties on :root, each marked with an @tweak comment, and make sure the CSS actually uses those variables everywhere they apply. Don't change how the design looks. Use small Edits.
    """
}

// MARK: - Text edits

enum TextPatch {
    /// Applies an in-preview text edit to the page source. `old`/`new` are the edited element's
    /// innerHTML before and after. Returns nil when the text can't be located unambiguously.
    static func apply(old: String, new: String, in src: String) -> String? {
        func unique(_ needle: String) -> Range<String.Index>? {
            guard !needle.isEmpty, let r = src.range(of: needle) else { return nil }
            return src.range(of: needle, range: r.upperBound..<src.endIndex) == nil ? r : nil
        }
        if let r = unique(old) { var s = src; s.replaceSubrange(r, with: new); return s }

        // The DOM's serialisation can differ from the source elsewhere in the element (attribute quoting,
        // <br/> vs <br>), so locate just the changed span with a little surrounding context.
        let o = Array(old), n = Array(new)
        var p = 0
        while p < o.count, p < n.count, o[p] == n[p] { p += 1 }
        var s = 0
        while s < o.count - p, s < n.count - p, o[o.count - 1 - s] == n[n.count - 1 - s] { s += 1 }
        let newMid = String(n[p..<(n.count - s)])
        for ctx in [48, 24, 12, 6] {
            let a = max(0, p - ctx), b = min(o.count, o.count - s + ctx)
            // Need some surrounding context so a short snippet can't match the wrong place.
            guard (p - a) + (b - (o.count - s)) >= 4 || (a == 0 && b == o.count) else { continue }
            let needle = String(o[a..<b])
            if let r = unique(needle) {
                var out = src
                out.replaceSubrange(r, with: String(o[a..<p]) + newMid + String(o[(o.count - s)..<b]))
                return out
            }
        }
        return nil
    }
}

// MARK: - Injected scripts

/// Edit Text mode: hover outlines text, click edits it in place (plain text), Enter keeps, Esc reverts.
/// Kept edits are posted to the "ldsText" handler as {old, new} innerHTML.
let textEditJS = """
(() => {
  if (window.__ldsText) return;
  let on = false, cur = null, orig = '', hov = null, last = null;
  const css = document.createElement('style');
  css.textContent = '[data-lds-hover]{outline:1.5px dashed #0a84ff!important;outline-offset:3px!important;cursor:text!important}' +
    '[data-lds-editing]{outline:2px solid #0a84ff!important;outline-offset:3px!important;cursor:text!important}';
  const HTMLNS = 'http://www.w3.org/1999/xhtml';
  const SKIP = /^(HTML|BODY|HEAD|INPUT|TEXTAREA|SELECT|OPTION|SCRIPT|STYLE|IMG|VIDEO|CANVAS|IFRAME)$/;
  const hasText = (el) => [...el.childNodes].some(n => n.nodeType === 3 && n.textContent.trim());
  const target = (el) => {
    for (let i = 0; el && i < 4; i++, el = el.parentElement) {
      if (el.nodeType !== 1 || el.namespaceURI !== HTMLNS || SKIP.test(el.tagName)) return null;
      if (hasText(el)) return el;
    }
    return null;
  };
  const setHover = (el) => {
    if (hov === el) return;
    if (hov) hov.removeAttribute('data-lds-hover');
    hov = el;
    if (el) el.setAttribute('data-lds-hover', '');
  };
  const finish = (keep) => {
    if (!cur) return;
    const el = cur; cur = null;
    setHover(null);
    el.removeAttribute('contenteditable'); el.removeAttribute('data-lds-editing');
    if (!keep) { el.innerHTML = orig; return; }
    const now = el.innerHTML;
    if (now === orig) return;
    last = { el, orig };
    try { window.webkit.messageHandlers.ldsText.postMessage({ old: orig, new: now }); } catch (e) {}
  };
  const start = (el, x, y) => {
    setHover(null);
    cur = el; orig = el.innerHTML;
    el.setAttribute('data-lds-editing', '');
    el.setAttribute('contenteditable', 'plaintext-only');
    el.focus();
    const r = document.caretRangeFromPoint && document.caretRangeFromPoint(x, y);
    if (r && el.contains(r.startContainer)) { const s = getSelection(); s.removeAllRanges(); s.addRange(r); }
  };
  addEventListener('mousemove', (e) => {
    if (!on) return;
    const t = target(e.target);
    setHover(t && !(cur && cur.contains(t)) && !window.__ldsWhole?.(t) ? t : null);
  }, true);
  addEventListener('ldsleave', () => setHover(null));
  addEventListener('mousedown', (e) => {
    if (!on) return;
    e.stopPropagation();
    if (cur && cur.contains(e.target)) return;   // place the caret
    e.preventDefault();
    finish(true);
    const t = target(e.target);
    if (t) start(t, e.clientX, e.clientY);
  }, true);
  addEventListener('click', (e) => { if (on) { e.preventDefault(); e.stopPropagation(); } }, true);
  addEventListener('keydown', (e) => {
    if (!cur) return;
    e.stopPropagation();
    if (e.key === 'Enter') { e.preventDefault(); finish(true); }
    else if (e.key === 'Escape') { e.preventDefault(); finish(false); }
  }, true);
  addEventListener('keyup', (e) => { if (cur) e.stopPropagation(); }, true);
  // Edit mode starts editing one element on double-click (Return keeps, Esc reverts, clicking elsewhere keeps).
  window.__ldsTextBegin = (t, x, y) => {
    const el = target(t); if (!el) return;
    finish(true);
    if (!css.isConnected) document.documentElement.appendChild(css);
    start(el, x, y);
  };
  window.__ldsTextCur = () => cur;
  window.__ldsTextFinish = () => finish(true);
  window.__ldsText = (v) => {
    if (v === on) return;
    on = v;
    if (v) document.documentElement.appendChild(css);
    else { finish(true); setHover(null); css.remove(); }
  };
  window.__ldsTextRevert = () => { if (last && last.el.isConnected) last.el.innerHTML = last.orig; last = null; };
})();
"""

/// Tweaks: sets CSS variables on the :root rule that defines them (so media-query overrides keep working)
/// and loads Google Fonts on demand.
let tweakJS = """
(() => {
  if (window.__ldsVars) return;
  const isRoot = (s) => s.split(',').some(x => /^\\s*(:root|html)\\s*$/.test(x));
  const ruleFor = (name) => {
    let hit = null;
    for (const sh of document.styleSheets) {
      let rules; try { rules = sh.cssRules; } catch (e) { continue; }
      for (const r of rules) if (r.selectorText && isRoot(r.selectorText) && r.style.getPropertyValue(name)) hit = r;
    }
    return hit;
  };
  window.__ldsVars = (vars) => {
    for (const [n, v] of Object.entries(vars || {})) {
      const r = ruleFor(n);
      (r ? r.style : document.documentElement.style).setProperty(n, v);
    }
  };
  // Preview appearance: besides prefers-color-scheme (set natively), drive the usual theme hooks.
  window.__ldsScheme = (s) => {
    if (s !== 'light' && s !== 'dark') return;
    const h = document.documentElement;
    h.setAttribute('data-theme', s);
    h.classList.toggle('dark', s === 'dark');
    h.classList.toggle('light', s === 'light');
    h.style.colorScheme = s;
  };
  window.__ldsFonts = (list) => {
    for (const f of list || []) {
      const id = '__lds_font_' + f.replace(/\\W+/g, '_');
      if (document.getElementById(id)) continue;
      const l = document.createElement('link');
      l.id = id; l.rel = 'stylesheet';
      l.href = 'https://fonts.googleapis.com/css?family=' + f.replace(/ /g, '+') + ':300,400,500,600,700,800&display=swap';
      document.head.appendChild(l);
    }
  };
})();
"""

// MARK: - Panel

/// The page-wide controls (colours, fonts, spacing) shown in the Edit panel when no element is selected.
struct PageStylesSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(model.tweaks) { TweakRow(tweak: $0) }
        }
        .disabled(model.isGeneratingHere)
    }
}

struct TweakRow: View {
    @Environment(AppModel.self) private var model
    var tweak: Tweak

    private var current: String { model.tweakValues[tweak.name] ?? tweak.value }
    private var modified: Bool { model.tweakValues[tweak.name] != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(tweak.label).font(.system(size: 12, weight: .medium)).lineLimit(1)
                if modified {
                    Button { model.resetTweak(tweak.name) } label: { Image(systemName: "arrow.uturn.backward").font(.system(size: 10)) }
                        .buttonStyle(.borderless).help("Reset to \(tweak.value)").accessibilityLabel("Reset to \(tweak.value)")
                }
                Spacer(minLength: 4)
                if tweak.kind == .range {
                    Text(current).font(.system(size: 11.5).monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            control
        }
        .help(tweak.name)
    }

    @ViewBuilder private var control: some View {
        switch tweak.kind {
        case .color:
            HStack(spacing: 8) {
                ColorPicker("", selection: Binding(
                    get: { Color(nsColor: CSSColor.parse(current) ?? .gray) },
                    set: { model.setTweak(tweak, CSSColor.hex(NSColor($0))) }), supportsOpacity: true)
                    .labelsHidden()
                TweakTextField(value: current) { model.setTweak(tweak, $0) }
            }
        case .range:
            Slider(value: Binding(
                get: { Tweaks.number(current)?.0 ?? tweak.min },
                set: { model.setTweak(tweak, Tweaks.format(($0 / tweak.step).rounded() * tweak.step, unit: tweak.unit)) }),
                   in: tweak.min...tweak.max)
                .controlSize(.small)
        case .font:
            Picker("", selection: Binding(
                get: { Tweaks.primaryFamily(current) },
                set: { model.setTweak(tweak, Tweaks.replacingFamily(current, with: $0), font: $0) })) {
                ForEach(tweak.options, id: \.self) { Text($0).tag($0) }
            }
            .labelsHidden()
        case .select:
            Picker("", selection: Binding(get: { current }, set: { model.setTweak(tweak, $0) })) {
                ForEach(tweak.options, id: \.self) { Text($0).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.menu)
        case .text:
            TweakTextField(value: current) { model.setTweak(tweak, $0) }
        }
    }
}

/// A text field that commits on Return / losing focus, and follows outside changes.
struct TweakTextField: View {
    var value: String
    var commit: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: $text)
            .textFieldStyle(.roundedBorder)
            .font(.system(size: 11.5, design: .monospaced))
            .focused($focused)
            .onSubmit { commit(text.trimmingCharacters(in: .whitespaces)) }
            .onChange(of: focused) { _, f in if !f, text != value { commit(text.trimmingCharacters(in: .whitespaces)) } }
            .onChange(of: value, initial: true) { _, v in if !focused { text = v } }
    }
}

/// Floating bar on the canvas while there are unsaved direct edits.
struct DirectEditsPill: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "pencil.line").foregroundStyle(.secondary)
            Text("\(model.directEditCount) unsaved change\(model.directEditCount == 1 ? "" : "s")")
                .font(.system(size: 12, weight: .medium))
            Button("Discard") { model.discardDirectEdits() }.controlSize(.small)
            Button("Save as Version") { model.saveDirectEdits() }
                .controlSize(.small).buttonStyle(.borderedProminent)
                .help("Save (⌘S)")
        }
        .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 6)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.separator))
        .shadow(color: .black.opacity(0.1), radius: 8, y: 3)
    }
}
