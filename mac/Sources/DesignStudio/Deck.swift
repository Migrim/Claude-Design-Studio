import SwiftUI
import AppKit
import WebKit
import PDFKit
import UniformTypeIdentifiers

// MARK: - Deck runtime

/// Slide decks are one HTML document with <section class="slide"> elements designed at 1920×1080.
/// The app (and exported HTML) adds a small runtime that shows one slide at a time, scaled to fit,
/// with keyboard navigation, a presenter overlay with speaker notes, and messages back to the app.
enum Deck {
    static let width = 1920, height = 1080

    struct SlideInfo: Equatable { var title: String; var notes: String }

    enum Mode { case canvas, presenting, still }

    private static let css = #"""
    html,body{margin:0!important;padding:0!important;width:100%!important;height:100%!important;overflow:hidden!important;background:#0e0e10!important}
    section.slide{position:fixed!important;left:50%!important;top:50%!important;width:1920px!important;height:1080px!important;min-height:0!important;max-width:none!important;margin:0!important;box-sizing:border-box!important;overflow:hidden!important;transform:translate(-50%,-50%) scale(var(--ds-scale,1))!important;transform-origin:center center!important;scroll-snap-align:none!important}
    section.slide:not([data-ds-active]){display:none!important}
    section.slide aside.notes{display:none!important}
    """#

    private static let stillCSS = #"""
    *,*::before,*::after{animation-delay:0s!important;animation-duration:0s!important;animation-iteration-count:1!important;transition:none!important;caret-color:transparent!important}
    """#

    private static let js = #"""
    (() => {
      if (window.__dsDeck) return;
      const MODE = document.currentScript && document.currentScript.dataset.mode || 'canvas';
      const presenting = MODE === 'presenting';
      const slides = () => [...document.querySelectorAll('section.slide')];
      let i = 0, notesOn = false, host = null, root = null, hideT = 0;
      const post = (m) => { try { window.webkit.messageHandlers.ldsDeck.postMessage(m); } catch (e) {} };
      const clean = (s) => (s || '').replace(/\s+/g, ' ').trim();
      const info = () => slides().map((s, k) => {
        const n = s.querySelector('aside.notes');
        const h = s.querySelector('h1,h2,h3');
        return { title: clean(s.dataset.title) || clean(h && h.textContent).slice(0, 80) || ('Slide ' + (k + 1)),
                 notes: n ? n.textContent.split(/\n\s*\n/).map(clean).filter(Boolean).join('\n\n') : '' };
      });
      const fit = () => document.documentElement.style.setProperty('--ds-scale', Math.min(innerWidth / 1920, innerHeight / 1080));
      const overlay = () => {
        if (!presenting) return;
        if (!host || !host.isConnected) {
          host = document.createElement('div'); host.setAttribute('data-lds-ui', '');
          host.style.cssText = 'position:fixed;inset:0;pointer-events:none;z-index:2147483647';
          root = host.attachShadow({ mode: 'open' });
          root.innerHTML = `<style>
            .n{position:fixed;left:50%;bottom:28px;transform:translateX(-50%);width:min(980px,86vw);max-height:34vh;overflow:auto;background:rgba(18,18,20,.92);color:#f5f5f7;font:400 19px/1.5 -apple-system,system-ui,sans-serif;padding:18px 22px;border-radius:14px;box-shadow:0 12px 40px rgba(0,0,0,.45);white-space:pre-wrap;display:none}
            .n b{display:block;font:600 12px/1 -apple-system,system-ui;letter-spacing:.06em;text-transform:uppercase;color:#a1a1a6;margin-bottom:8px}
            .c{position:fixed;right:22px;bottom:18px;background:rgba(18,18,20,.75);color:#fff;font:600 13px/1 -apple-system,system-ui;padding:7px 11px;border-radius:8px;opacity:0;transition:opacity .3s}
            .h{position:fixed;left:50%;top:20px;transform:translateX(-50%);background:rgba(18,18,20,.75);color:#fff;font:500 13px/1 -apple-system,system-ui;padding:9px 14px;border-radius:9px;opacity:0;transition:opacity .4s}
          </style><div class="n"></div><div class="c"></div><div class="h">← → to move · N for speaker notes · Esc to exit</div>`;
          document.documentElement.appendChild(host);
          const h = root.querySelector('.h'); h.style.opacity = 1; setTimeout(() => h.style.opacity = 0, 2600);
        }
        const all = info(), cur = all[i] || { notes: '' };
        const n = root.querySelector('.n');
        n.style.display = notesOn ? 'block' : 'none';
        n.innerHTML = '';
        const b = document.createElement('b'); b.textContent = `Slide ${i + 1} of ${all.length} · Notes`;
        n.append(b, document.createTextNode(cur.notes || 'No speaker notes for this slide.'));
        const c = root.querySelector('.c'); c.textContent = `${i + 1} / ${all.length}`;
        c.style.opacity = 1; clearTimeout(hideT); hideT = setTimeout(() => c.style.opacity = 0, 1400);
      };
      const show = (n, quiet) => {
        const s = slides(); if (!s.length) return;
        i = Math.max(0, Math.min(s.length - 1, n | 0));
        s.forEach((el, k) => k === i ? el.setAttribute('data-ds-active', '') : el.removeAttribute('data-ds-active'));
        overlay();
        dispatchEvent(new Event('ldsdeck'));
        if (!quiet) post({ index: i, count: s.length });
      };
      window.__dsDeck = { go: show, next: () => show(i + 1), prev: () => show(i - 1), index: () => i,
        count: () => slides().length, info,
        // Elements that stick out of the slide on screen (used by the polish pass).
        overflow: () => {
          const out = [];
          slides().forEach((s, k) => {
            show(k, true);
            const r = s.getBoundingClientRect(), sc = r.width / 1920;
            for (const el of s.querySelectorAll('*')) {
              if (el.closest('aside.notes')) continue;
              const b = el.getBoundingClientRect();
              if (b.width < 2 || b.height < 2) continue;
              const over = Math.max(r.left - b.left, b.right - r.right, r.top - b.top, b.bottom - r.bottom) / sc;
              if (over > 6 && el.textContent.trim()) {
                out.push(`Slide ${k + 1}: <${el.tagName.toLowerCase()}${el.classList[0] ? '.' + el.classList[0] : ''}> extends ${Math.round(over)}px outside the 1920×1080 slide and is cut off.`);
                break;
              }
            }
          });
          show(0, true);
          return out;
        } };
      const ready = () => {
        fit(); show(i, true);
        post({ slides: info() });
      };
      addEventListener('resize', fit);
      addEventListener('keydown', (e) => {
        const t = e.composedPath ? e.composedPath()[0] : e.target;
        if (t && (t.isContentEditable || /^(INPUT|TEXTAREA|SELECT)$/.test(t.tagName || ''))) return;
        if (e.metaKey || e.ctrlKey || e.altKey) return;
        const k = e.key;
        let handled = true;
        if (k === 'ArrowRight' || k === 'ArrowDown' || k === 'PageDown' || k === ' ' || (presenting && k === 'Enter')) show(i + 1);
        else if (k === 'ArrowLeft' || k === 'ArrowUp' || k === 'PageUp' || (presenting && k === 'Backspace')) show(i - 1);
        else if (k === 'Home') show(0);
        else if (k === 'End') show(slides().length - 1);
        else if (presenting && (k === 'n' || k === 'N')) { notesOn = !notesOn; overlay(); }
        else if (presenting && k === 'Escape') post({ exit: true });
        else handled = false;
        if (handled) e.preventDefault();
      }, true);
      if (presenting) {
        addEventListener('click', (e) => {
          if (e.target.closest && e.target.closest('a,button,input,select,textarea,label,summary,[onclick]')) return;
          show(e.shiftKey ? i - 1 : i + 1);
        });
        let mt = 0;
        addEventListener('mousemove', () => {
          document.documentElement.style.cursor = '';
          clearTimeout(mt); mt = setTimeout(() => document.documentElement.style.cursor = 'none', 1500);
        });
      }
      if (document.readyState === 'loading') addEventListener('DOMContentLoaded', ready); else ready();
      addEventListener('load', fit);
    })();
    """#

    /// The deck with the runtime added (inserted right after the doctype, so it also works while the
    /// document is still being streamed and isn't closed yet).
    static func wrap(_ html: String, mode: Mode = .canvas) -> String {
        let modeName = mode == .presenting ? "presenting" : mode == .still ? "still" : "canvas"
        let block = "<style data-ds-deck>\(css)\(mode == .still ? stillCSS : "")</style>"
            + "<script data-ds-deck data-mode=\"\(modeName)\">\(js)</script>"
        if let r = html.range(of: #"<!doctype[^>]*>"#, options: [.regularExpression, .caseInsensitive]) {
            var out = html
            out.insert(contentsOf: "\n" + block, at: r.upperBound)
            return out
        }
        return "<!doctype html>\n" + block + html
    }

    /// The design system prompt section for decks.
    static let prompt = """
    ## This design is a SLIDE DECK
    These rules override the responsive and multi-page guidance above.
    - The deck is ONE file, index.html, in your working directory. Never create other pages or files.
    - Every slide is a <section class="slide" data-title="Short slide title"> placed directly inside <body>, in order. Nothing else visible goes in <body>.
    - Design each slide for a fixed 1920×1080 canvas, sized in px. The app scales slides to fit, shows one at a time, and handles navigation, presenting, thumbnails and PDF/PowerPoint export. Do NOT write navigation, slide counters, progress bars, keyboard handlers, scroll-snapping or scaling code, and do not use vw/vh units or media queries for slide layout.
    - Each slide sets its own background (on the section). Content must fit inside 1920×1080 with no scrolling: anything outside is cut off. Keep ≥ 96px margins.
    - Type for projection: titles 64–140px, body ≥ 28px, captions ≥ 22px. One idea per slide, few words, strong hierarchy.
    - Speaker notes: end every slide with <aside class="notes">what the presenter says, in plain sentences</aside>. It is hidden on the slide and exported as PowerPoint notes.
    - Theme rhythm: never three slides in a row with the same background treatment; alternate light, dark and (sparingly) accent slides so the deck breathes.
    - Headlines state the point as a sentence, not a label. Don't invent traction or market numbers the user didn't give: use labelled placeholders.
    - Vary the layouts across the deck: title, agenda, section divider, big statement or number, image + text, two-column comparison, chart or diagram (inline SVG), quote, timeline, team, closing. Keep one consistent grid, margin, type scale and colour system across all slides; shared styles go in one <style> block.
    - CSS entrance animations are fine (they replay when a slide is shown) but slides must look complete with animations disabled.
    - Default to 8–12 slides unless the user asks for a number.
    - "This slide" / "the current slide" means the slide the user is viewing, given as <viewing_slide>. When adding a slide, put it where the user says (default: after the viewing slide).
    """

    static let polishRequest = """
    Polish review for the deck. Do NOT change any file yet.

    1. Look at the whole deck: take screenshots of every slide with your screenshot tool.
    2. Review it like a demanding presentation designer: text too small to read when projected, overcrowded slides, content cut off at the edges, inconsistent margins, alignment or type scale between slides, weak hierarchy, low contrast, repetitive layouts, charts or images that look broken or generic, missing speaker notes, and any render problems the tool reports.
    3. Pick the 3 or 4 changes that would improve the deck the most and ask about them with the AskUserQuestion tool, all in ONE call. Each question is one concrete idea phrased as a question, for example "Slide 4 has seven bullets. Split it into two slides or cut it to three?". Use a 1 or 2 word header naming the area. Options: your recommended approach first (end its label with "(Recommended)"), one alternative, and "Leave as is".
    4. After the answers, apply exactly what was chosen without changing the story or visual direction, using small Edits, screenshot the slides you changed, and say briefly what changed. If you find nothing worth changing, say so and ask nothing.
    """
}

// MARK: - Offscreen slide rendering (thumbnails, PDF, PNG, PowerPoint, polish)

@MainActor
final class DeckRenderer: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    private let window: NSWindow
    private let web: WKWebView
    private var loadDone: (() -> Void)?
    private var issues: [String] = []

    private override init() {
        let size = NSSize(width: Deck.width, height: Deck.height)
        let config = WKWebViewConfiguration()
        let ucc = WKUserContentController()
        ucc.addUserScript(WKUserScript(source: errorCaptureJS, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        config.userContentController = ucc
        web = WKWebView(frame: NSRect(origin: .zero, size: size), configuration: config)
        window = OffscreenWindow(contentRect: NSRect(x: -30000, y: -30000, width: size.width, height: size.height),
                          styleMask: .borderless, backing: .buffered, defer: false)
        super.init()
        ucc.add(self, name: "ldsErr")
        web.navigationDelegate = self
        web.appearance = NSAppearance(named: .aqua)
        window.isReleasedWhenClosed = false
        window.isExcludedFromWindowsMenu = true
        window.contentView = web
        window.orderBack(nil)
    }

    private func close() {
        web.configuration.userContentController.removeScriptMessageHandler(forName: "ldsErr")
        web.navigationDelegate = nil
        window.orderOut(nil)
        window.contentView = nil
    }

    /// Loads a deck (raw design HTML, without the runtime) and runs `body` with the renderer.
    static func with<T>(_ html: String, _ body: (DeckRenderer) async throws -> T) async rethrows -> T {
        let r = DeckRenderer()
        defer { r.close() }
        await r.load(Deck.wrap(html, mode: .still))
        return try await body(r)
    }

    private func load(_ html: String) async {
        trace("load \(html.count) chars")
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            var resumed = false
            let finish = { if !resumed { resumed = true; c.resume() } }
            loadDone = finish
            web.loadHTMLString(html, baseURL: URL(string: "https://preview.local/"))
            Task { @MainActor in try? await Task.sleep(for: .seconds(12)); finish() }
        }
        loadDone = nil
        trace("loaded")
        _ = await js("document.fonts ? document.fonts.ready.then(() => 1) : 1")
        try? await Task.sleep(for: .milliseconds(500))   // images, late layout
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loadDone?() }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { loadDone?() }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { loadDone?() }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.navigationType == .other ? .allow : .cancel)
    }
    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let m = message.body as? String, !issues.contains(m), issues.count < 15 else { return }
        issues.append(m)
    }

    nonisolated(unsafe) static var debug = false
    private func trace(_ s: String) { if Self.debug { print("  [deck] " + s); fflush(stdout) } }

    /// Runs a script (awaiting a returned promise). Gives up after `timeout` so a stuck page can't hang an export.
    @discardableResult
    private func js(_ script: String, timeout: Double = 8) async -> Any? {
        trace("js: " + script.prefix(60))
        return await withCheckedContinuation { (c: CheckedContinuation<Any?, Never>) in
            var done = false
            let finish: (Any?) -> Void = { v in if !done { done = true; c.resume(returning: v) } }
            web.callAsyncJavaScript("return await (async () => { return \(script); })()", arguments: [:], in: nil, in: .page) { r in
                finish(try? r.get())
            }
            Task { @MainActor in try? await Task.sleep(for: .seconds(timeout)); finish(nil) }
        }
    }

    var count: Int { get async { (await js("window.__dsDeck ? window.__dsDeck.count() : 0") as? NSNumber)?.intValue ?? 0 } }

    var slides: [Deck.SlideInfo] {
        get async {
            let list = await js("window.__dsDeck ? window.__dsDeck.info() : []") as? [[String: Any]] ?? []
            return list.map { Deck.SlideInfo(title: $0["title"] as? String ?? "", notes: $0["notes"] as? String ?? "") }
        }
    }

    /// Shows slide i and waits until it has painted.
    func go(_ i: Int) async {
        // Not requestAnimationFrame: it doesn't fire in an offscreen window. Snapshots wait for the next paint anyway.
        await js("(window.__dsDeck && window.__dsDeck.go(\(i)), new Promise(r => setTimeout(() => r(1), 40)))", timeout: 3)
        try? await Task.sleep(for: .milliseconds(40))
    }

    func snapshot(width: CGFloat) async -> NSImage? {
        let cfg = WKSnapshotConfiguration()
        cfg.rect = NSRect(x: 0, y: 0, width: Deck.width, height: Deck.height)
        cfg.snapshotWidth = NSNumber(value: Double(width))
        cfg.afterScreenUpdates = true
        return await withCheckedContinuation { c in web.takeSnapshot(with: cfg) { img, _ in c.resume(returning: img) } }
    }

    /// PNG of the slide on screen at exactly width × (width·9/16) pixels.
    func png(width: Int) async -> Data? {
        guard let img = await snapshot(width: CGFloat(width)) else { return nil }
        let h = width * Deck.height / Deck.width
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }
        rep.size = NSSize(width: width, height: h)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        img.draw(in: NSRect(x: 0, y: 0, width: width, height: h))
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }

    /// Vector PDF of the slide on screen (one 1920×1080 pt page).
    func pdf() async -> Data? {
        let cfg = WKPDFConfiguration()
        cfg.rect = NSRect(x: 0, y: 0, width: Deck.width, height: Deck.height)
        return await withCheckedContinuation { c in
            web.createPDF(configuration: cfg) { r in c.resume(returning: try? r.get()) }
        }
    }

    func overflow() async -> [String] { await js("window.__dsDeck ? window.__dsDeck.overflow() : []") as? [String] ?? [] }

    // MARK: Editable PowerPoint

    /// Walks the slide on screen and returns its content as boxes: solid shapes, text with its runs, and pictures for
    /// everything that can't be a shape (images, SVG, gradients, background images). Positions are slide px (1920×1080).
    private static let extractJS = #"""
    (() => {
      const root = [...document.querySelectorAll('section.slide')].find(s => s.hasAttribute('data-ds-active')) || document.querySelector('section.slide');
      if (!root) return '[]';
      const rr = root.getBoundingClientRect(), sc = (rr.width / 1920) || 1;
      const out = [];
      const cv = document.createElement('canvas'); cv.width = cv.height = 1;
      const cx = cv.getContext('2d', { willReadFrequently: true });
      const rgba = (c) => {
        if (!c || c === 'transparent') return null;
        const m = c.match(/^rgba?\(([^)]+)\)$/);
        if (m) { const p = m[1].split(/[ ,\/]+/).filter(Boolean).map(parseFloat); return [p[0] | 0, p[1] | 0, p[2] | 0, p.length > 3 ? p[3] : 1]; }
        try { cx.clearRect(0, 0, 1, 1); cx.fillStyle = '#000'; cx.fillStyle = c; cx.fillRect(0, 0, 1, 1); const d = cx.getImageData(0, 0, 1, 1).data; return [d[0], d[1], d[2], d[3] / 255]; } catch (e) { return null; }
      };
      const opac = (el) => { let o = 1; for (let e = el; e && e !== root.parentElement; e = e.parentElement) o *= parseFloat(getComputedStyle(e).opacity); return o; };
      const SKIP = /^(SCRIPT|STYLE|ASIDE|LINK|META|TEMPLATE|NOSCRIPT|HEAD)$/;
      const MEDIA = /^(IMG|SVG|CANVAS|VIDEO|PICTURE)$/i;
      const box = (b) => ({ x: (b.left - rr.left) / sc, y: (b.top - rr.top) / sc, w: b.width / sc, h: b.height / sc });
      const num = (v) => parseFloat(v) || 0;
      const inlineOnly = (el) => [...el.children].every(c => c.tagName === 'BR' || getComputedStyle(c).display === 'inline');
      const hasTextNode = (el) => [...el.childNodes].some(n => n.nodeType === 3 && n.textContent.trim());

      const styleRun = (cs, o) => {
        let col = rgba(cs.webkitTextFillColor);
        if (!col || col[3] < 0.05) col = rgba(cs.color);
        if (!col) col = [0, 0, 0, 1];
        const ls = parseFloat(cs.letterSpacing);
        return { size: num(cs.fontSize) / sc, bold: parseInt(cs.fontWeight) >= 600, italic: cs.fontStyle === 'italic',
                 underline: (cs.textDecorationLine || '').includes('underline'),
                 color: [col[0], col[1], col[2], col[3] * o], font: cs.fontFamily, spacing: isFinite(ls) ? ls / sc : 0 };
      };
      const tx = (t, cs) => cs.textTransform === 'uppercase' ? t.toUpperCase() : cs.textTransform === 'lowercase' ? t.toLowerCase()
        : cs.textTransform === 'capitalize' ? t.replace(/(^|\s)\S/g, m => m.toUpperCase()) : t;

      // Runs of an inline-only element (text nodes, <br>, inline spans).
      const runsOf = (el, o) => {
        const runs = [];
        const walk = (node, cs) => {
          for (const n of node.childNodes) {
            if (n.nodeType === 3) {
              let t = n.textContent;
              const pre = (cs.whiteSpace || '').startsWith('pre');
              if (!pre) t = t.replace(/\s+/g, ' ');
              if (!t) continue;
              if (pre && t.includes('\n')) {
                t.split('\n').forEach((part, k) => { if (k) runs.push({ br: true, ...styleRun(cs, o) }); if (part) runs.push({ text: tx(part, cs), ...styleRun(cs, o) }); });
              } else runs.push({ text: tx(t, cs), ...styleRun(cs, o) });
            } else if (n.nodeType === 1) {
              if (n.tagName === 'BR') { runs.push({ br: true, ...styleRun(getComputedStyle(n), o) }); continue; }
              const ccs = getComputedStyle(n);
              if (ccs.display === 'none') continue;
              walk(n, ccs);
            }
          }
        };
        walk(el, getComputedStyle(el));
        // Trim the spaces at the ends of lines.
        let first = true;
        for (let k = 0; k < runs.length; k++) {
          const r = runs[k];
          if (r.br) { first = true; if (k && runs[k - 1].text) runs[k - 1].text = runs[k - 1].text.replace(/\s+$/, ''); continue; }
          if (first) { r.text = r.text.replace(/^\s+/, ''); if (r.text) first = false; }
        }
        for (let k = runs.length - 1; k >= 0; k--) { if (runs[k].br) continue; runs[k].text = runs[k].text.replace(/\s+$/, ''); if (runs[k].text) break; }
        return runs.filter(r => r.br || r.text);
      };

      const align = (cs) => ({ center: 'ctr', right: 'r', end: 'r', justify: 'just' }[cs.textAlign] || 'l');
      const lineH = (cs) => { const v = parseFloat(cs.lineHeight); return isFinite(v) ? v / sc : null; };

      const pushText = (el, cs, o, runs, rect, contentBox) => {
        if (!runs.length) return;
        const b = contentBox;
        const a = align(cs);
        // x and width from the content box (alignment), y and height from where the text actually sits (vertical centring).
        let x = b.x, w = b.w;
        const pad = Math.max(4, w * 0.02);               // other fonts are a little wider: don't wrap early
        if (a === 'l' || a === 'just') w += pad; else if (a === 'r') { x -= pad; w += pad; } else { x -= pad / 2; w += pad; }
        const ws = cs.whiteSpace || '';
        out.push({ t: 'text', x, y: rect.y, w, h: Math.max(rect.h, 4), wrap: !(ws === 'nowrap' || ws === 'pre'),
                   paras: [{ align: a, lh: lineH(cs), runs }] });
      };

      const contentBox = (el, cs, b) => ({
        x: b.x + (num(cs.borderLeftWidth) + num(cs.paddingLeft)) / sc, y: b.y + (num(cs.borderTopWidth) + num(cs.paddingTop)) / sc,
        w: b.w - (num(cs.borderLeftWidth) + num(cs.paddingLeft) + num(cs.borderRightWidth) + num(cs.paddingRight)) / sc,
        h: b.h - (num(cs.borderTopWidth) + num(cs.paddingTop) + num(cs.borderBottomWidth) + num(cs.paddingBottom)) / sc });

      const textRect = (node) => {
        const r = document.createRange(); r.selectNodeContents(node);
        const b = r.getBoundingClientRect(); return box(b);
      };

      const visit = (el) => {
        if (out.length > 700) return;
        if (el.nodeType !== 1 || SKIP.test(el.tagName) || el.hasAttribute('data-lds-ui')) return;
        const cs = getComputedStyle(el);
        if (cs.display === 'none' || cs.visibility === 'hidden') return;
        const o = opac(el);
        if (o < 0.02) return;
        const b = box(el.getBoundingClientRect());
        if (b.w < 1 || b.h < 1) { if (!(cs.display === 'contents')) return; }
        const media = MEDIA.test(el.tagName);
        const clipText = (cs.webkitBackgroundClip || cs.backgroundClip) === 'text';

        if (media) { out.push({ t: 'img', ...b }); return; }
        if (!clipText) {
          const hasImg = cs.backgroundImage && cs.backgroundImage !== 'none';
          if (hasImg) out.push({ t: 'img', ...b });
          else {
            const bg = rgba(cs.backgroundColor);
            const bw = ['Top', 'Right', 'Bottom', 'Left'].map(s => num(cs['border' + s + 'Width']) * ((cs['border' + s + 'Style'] === 'none' || cs['border' + s + 'Style'] === 'hidden') ? 0 : 1));
            const bc = ['Top', 'Right', 'Bottom', 'Left'].map(s => rgba(cs['border' + s + 'Color']));
            const uniform = bw.every(v => v === bw[0]) && bw[0] > 0 && bc.every(c => c && bc[0] && c.join() === bc[0].join());
            let rad = cs.borderTopLeftRadius || '0px';
            rad = rad.endsWith('%') ? parseFloat(rad) / 100 * Math.min(b.w, b.h) : num(rad) / sc;
            if ((bg && bg[3] * o > 0.01) || uniform) {
              out.push({ t: 'rect', ...b, fill: bg && bg[3] * o > 0.01 ? [bg[0], bg[1], bg[2], bg[3] * o] : null, radius: rad,
                         line: uniform && bc[0] ? { w: bw[0] / sc, c: [bc[0][0], bc[0][1], bc[0][2], bc[0][3] * o] } : null });
            }
            if (!uniform) {
              ['Top', 'Right', 'Bottom', 'Left'].forEach((s, k) => {
                if (bw[k] > 0 && bc[k] && bc[k][3] > 0.01) {
                  const t = bw[k] / sc, col = [bc[k][0], bc[k][1], bc[k][2], bc[k][3] * o];
                  const r = s === 'Top' ? { x: b.x, y: b.y, w: b.w, h: t } : s === 'Bottom' ? { x: b.x, y: b.y + b.h - t, w: b.w, h: t }
                          : s === 'Left' ? { x: b.x, y: b.y, w: t, h: b.h } : { x: b.x + b.w - t, y: b.y, w: t, h: b.h };
                  out.push({ t: 'rect', ...r, fill: col, radius: 0, line: null });
                }
              });
            }
          }
        }

        // Text: a block whose content is all inline is one text box; otherwise its own text nodes are boxes of their own.
        const isLI = el.tagName === 'LI';
        if (cs.display !== 'inline' && el.textContent.trim() && inlineOnly(el)) {
          const runs = runsOf(el, o);
          if (isLI && cs.listStyleType !== 'none' && runs.length) {
            const par = el.parentElement, idx = par ? [...par.children].indexOf(el) + 1 : 1;
            const mark = par && par.tagName === 'OL' ? idx + '. ' : '• ';
            runs.unshift({ text: mark, ...styleRun(cs, o) });
          }
          const rects = [...el.childNodes].map(n => (n.nodeType === 3 && n.textContent.trim()) || (n.nodeType === 1 && n.textContent.trim()) ? textRect(n) : null).filter(Boolean);
          let rect = b;
          if (rects.length) { const y0 = Math.min(...rects.map(r => r.y)), y1 = Math.max(...rects.map(r => r.y + r.h)); rect = { y: y0, h: y1 - y0 }; }
          pushText(el, cs, o, runs, rect, contentBox(el, cs, b));
          return;
        }
        for (const n of el.childNodes) {
          if (n.nodeType === 1) visit(n);
          else if (n.nodeType === 3 && n.textContent.trim()) {
            const r = textRect(n);
            const ccs = cs;
            const rs = [{ text: tx(n.textContent.replace(/\s+/g, ' ').trim(), ccs), ...styleRun(ccs, o) }];
            pushText(el, ccs, o, rs, r, { x: r.x, y: r.y, w: r.w, h: r.h });
          }
        }
      };
      visit(root);
      return JSON.stringify(out);
    })()
    """#

    private static let hideTextJS = #"""
    (() => { let s = document.getElementById('ds-notext');
      if (!s) { s = document.createElement('style'); s.id = 'ds-notext';
        s.textContent = '*,*::before,*::after{color:transparent!important;-webkit-text-fill-color:transparent!important;text-shadow:none!important;caret-color:transparent!important}';
        document.head.appendChild(s); } return 1; })()
    """#
    private static let showTextJS = "(() => { const s = document.getElementById('ds-notext'); if (s) s.remove(); return 1; })()"

    /// The slide on screen as editable shapes (nil when it couldn't be read: the caller falls back to a picture).
    func editableShapes() async -> [PPTX.Shape]? {
        guard let json = await js(Self.extractJS, timeout: 15) as? String,
              let data = json.data(using: .utf8),
              let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        func d(_ x: Any?) -> Double { (x as? NSNumber)?.doubleValue ?? 0 }
        func color(_ x: Any?) -> PPTX.RGBA? {
            guard let a = x as? [NSNumber], a.count >= 3 else { return nil }
            return PPTX.RGBA(r: a[0].intValue, g: a[1].intValue, b: a[2].intValue, a: a.count > 3 ? a[3].doubleValue : 1)
        }
        var shapes: [PPTX.Shape] = []
        for e in list {
            let x = d(e["x"]), y = d(e["y"]), w = d(e["w"]), h = d(e["h"])
            guard w >= 1, h >= 1 || e["t"] as? String == "text" else { continue }
            switch e["t"] as? String {
            case "rect":
                var line: PPTX.Line?
                if let l = e["line"] as? [String: Any], let c = color(l["c"]) { line = PPTX.Line(width: d(l["w"]), color: c) }
                shapes.append(PPTX.Shape(kind: .rect, x: x, y: y, w: w, h: h, fill: color(e["fill"]), radius: d(e["radius"]), line: line))
            case "img":
                shapes.append(PPTX.Shape(kind: .image, x: x, y: y, w: w, h: h))
            case "text":
                var paras: [PPTX.Para] = []
                for p in e["paras"] as? [[String: Any]] ?? [] {
                    var runs: [PPTX.Run] = []
                    for r in p["runs"] as? [[String: Any]] ?? [] {
                        runs.append(PPTX.Run(text: r["text"] as? String ?? "", size: d(r["size"]), bold: r["bold"] as? Bool ?? false,
                                             italic: r["italic"] as? Bool ?? false, underline: r["underline"] as? Bool ?? false,
                                             color: color(r["color"]) ?? PPTX.RGBA(r: 0, g: 0, b: 0), font: r["font"] as? String ?? "Arial",
                                             spacing: d(r["spacing"]), lineBreak: r["br"] as? Bool ?? false))
                    }
                    paras.append(PPTX.Para(runs: runs, align: p["align"] as? String ?? "l", lineHeight: (p["lh"] as? NSNumber)?.doubleValue))
                }
                shapes.append(PPTX.Shape(kind: .text, x: x, y: y, w: w, h: max(h, 1), paras: paras, wrap: e["wrap"] as? Bool ?? true))
            default: break
            }
        }
        guard !shapes.isEmpty else { return nil }

        // Pictures are cut out of the slide with its text hidden (the text is editable above them).
        let imageIdx = shapes.indices.filter { shapes[$0].kind == .image }
        if !imageIdx.isEmpty {
            await js(Self.hideTextJS, timeout: 3)
            try? await Task.sleep(for: .milliseconds(60))
            let scale = 2
            if let data = await png(width: Deck.width * scale), let rep = NSBitmapImageRep(data: data), let cg = rep.cgImage {
                for i in imageIdx {
                    let s = shapes[i]
                    let r = CGRect(x: s.x * Double(scale), y: s.y * Double(scale), width: s.w * Double(scale), height: s.h * Double(scale))
                        .intersection(CGRect(x: 0, y: 0, width: cg.width, height: cg.height)).integral
                    guard r.width >= 1, r.height >= 1, let crop = cg.cropping(to: r),
                          let png = NSBitmapImageRep(cgImage: crop).representation(using: .png, properties: [:]) else { continue }
                    shapes[i].image = png
                }
            }
            await js(Self.showTextJS, timeout: 3)
        }
        return shapes.filter { $0.kind != .image || $0.image != nil }
    }

    // MARK: Jobs

    static func thumbnails(_ html: String, width: CGFloat = 320) async -> [NSImage] {
        await with(html) { r in
            var out: [NSImage] = []
            let n = await r.count
            for i in 0..<n {
                if Task.isCancelled { break }
                await r.go(i)
                if let img = await r.snapshot(width: width) { out.append(img) }
            }
            return out
        }
    }

    /// Screenshots for the polish pass (1280×720 each) plus render problems.
    static func polishShots(_ html: String, max: Int = 10) async -> (shots: [Data], total: Int, issues: [String]) {
        await with(html) { r in
            let n = await r.count
            var shots: [Data] = []
            for i in 0..<min(n, max) {
                await r.go(i)
                if let d = await r.png(width: 1280) { shots.append(d) }
            }
            var issues = r.issues
            issues += await r.overflow()
            if n == 0 { issues.append("No <section class=\"slide\"> elements were found, so the deck shows nothing.") }
            return (shots, n, issues)
        }
    }

    /// Screenshots for Claude's screenshot tool: one slide (0-based) or the first `max`, plus render problems.
    static func slideShots(_ html: String, only: Int?, max: Int) async -> (shots: [Data], total: Int, issues: [String]) {
        await with(html) { r in
            let n = await r.count
            let range = only.map { $0..<Swift.min($0 + 1, n) } ?? 0..<Swift.min(n, max)
            var shots: [Data] = []
            for i in range where i >= 0 {
                await r.go(i)
                if let d = await r.png(width: 1280) { shots.append(d) }
            }
            var issues = r.issues
            issues += await r.overflow()
            if n == 0 { issues.append("No <section class=\"slide\"> elements were found, so the deck shows nothing.") }
            return (shots, n, issues)
        }
    }

    enum ExportFormat { case pdf, pptx, pptxEditable, png }

    /// Renders every slide and writes the file (or folder of PNGs). `progress` gets (done, total).
    static func export(_ html: String, format: ExportFormat, title: String, to url: URL,
                       progress: @escaping (Int, Int) -> Void) async throws {
        try await with(html) { r in
            let n = await r.count
            guard n > 0 else { throw ClaudeError(message: "The deck has no slides to export.") }
            let info = await r.slides
            switch format {
            case .pdf:
                let doc = PDFDocument()
                for i in 0..<n {
                    try Task.checkCancellation()
                    progress(i, n)
                    await r.go(i)
                    guard let d = await r.pdf(), let one = PDFDocument(data: d) else { continue }
                    for p in 0..<one.pageCount { if let page = one.page(at: p) { doc.insert(page, at: doc.pageCount) } }
                }
                guard doc.pageCount > 0 else { throw ClaudeError(message: "Couldn't render the slides to PDF.") }
                doc.documentAttributes = [PDFDocumentAttribute.titleAttribute: title, PDFDocumentAttribute.creatorAttribute: "Design Studio"]
                guard doc.write(to: url) else { throw ClaudeError(message: "Couldn't write the PDF.") }
            case .pptx:
                var slides: [PPTX.Slide] = []
                for i in 0..<n {
                    try Task.checkCancellation()
                    progress(i, n)
                    await r.go(i)
                    guard let d = await r.png(width: 1920) else { continue }
                    slides.append(PPTX.Slide(png: d, title: info[safe: i]?.title ?? "Slide \(i + 1)", notes: info[safe: i]?.notes ?? ""))
                }
                try PPTX.write(slides: slides, title: title, to: url)
            case .pptxEditable:
                var slides: [PPTX.Slide] = []
                for i in 0..<n {
                    try Task.checkCancellation()
                    progress(i, n)
                    await r.go(i)
                    let title = info[safe: i]?.title ?? "Slide \(i + 1)", notes = info[safe: i]?.notes ?? ""
                    if let shapes = await r.editableShapes() {
                        slides.append(PPTX.Slide(png: Data(), title: title, notes: notes, shapes: shapes))
                    } else if let d = await r.png(width: 1920) {   // couldn't read this slide: keep it as a picture
                        slides.append(PPTX.Slide(png: d, title: title, notes: notes))
                    }
                }
                try PPTX.write(slides: slides, title: title, to: url)
            case .png:
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                let digits = String(n).count
                for i in 0..<n {
                    try Task.checkCancellation()
                    progress(i, n)
                    await r.go(i)
                    guard let d = await r.png(width: 1920) else { continue }
                    let num = String(repeating: "0", count: max(0, digits - String(i + 1).count)) + String(i + 1)
                    try d.write(to: url.appendingPathComponent("slide-\(num).png"))
                }
            }
            progress(n, n)
        }
    }
}

// MARK: - Presenting

/// A borderless window that can take key focus (borderless windows can't by default).
private final class PresenterWindow: NSWindow {
    var onEscape: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
}

/// Full-screen slideshow: covers the screen the app is on, hides the menu bar and Dock.
@MainActor
final class Presenter: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    static private(set) var current: Presenter?

    private let window: PresenterWindow
    private let web: WKWebView
    private let start: Int
    private var index: Int
    private let onExit: (Int) -> Void
    private var savedOptions: NSApplication.PresentationOptions = []
    private var closed = false
    private var keyMonitor: Any?

    private var design: String?
    private let token = UUID()

    static func start(html: String, at slide: Int, design: String? = nil, onExit: @escaping (Int) -> Void) {
        current?.stop()
        let p = Presenter(html: html, at: slide, onExit: onExit)
        if let design {
            p.design = design
            PresentingState.shared.begin(design, token: p.token, front: { [weak p] in p?.window.makeKeyAndOrderFront(nil) }, stop: { [weak p] in p?.stop() })
        }
        current = p
    }

    private init(html: String, at slide: Int, onExit: @escaping (Int) -> Void) {
        let screen = NSApp.keyWindow?.screen ?? NSScreen.main ?? NSScreen.screens[0]
        start = slide; index = slide
        self.onExit = onExit
        let config = WKWebViewConfiguration()
        let ucc = WKUserContentController()
        config.userContentController = ucc
        web = WKWebView(frame: NSRect(origin: .zero, size: screen.frame.size), configuration: config)
        window = PresenterWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false, screen: screen)
        super.init()
        ucc.add(self, name: "ldsDeck")
        web.navigationDelegate = self
        web.setValue(false, forKey: "drawsBackground")
        web.appearance = NSAppearance(named: .aqua)
        window.backgroundColor = .black
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.fullScreenAuxiliary, .canJoinAllSpaces]
        window.contentView = web
        window.onEscape = { [weak self] in self?.stop() }
        window.setFrame(screen.frame, display: true)
        savedOptions = NSApp.presentationOptions
        NSApp.presentationOptions = [.hideDock, .hideMenuBar]
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(web)
        NSApp.activate()
        // Esc while the page has focus is handled by the runtime, but catch it here too.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, e.window === self.window, e.keyCode == 53 else { return e }
            self.stop(); return nil
        }
        web.loadHTMLString(Deck.wrap(html, mode: .presenting), baseURL: URL(string: "https://preview.local/"))
    }

    func stop() {
        guard !closed else { return }
        closed = true
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        web.configuration.userContentController.removeScriptMessageHandler(forName: "ldsDeck")
        web.navigationDelegate = nil
        NSApp.presentationOptions = savedOptions
        window.orderOut(nil)
        window.contentView = nil
        if Presenter.current === self { Presenter.current = nil }
        if let design { PresentingState.shared.end(design, token: token); self.design = nil }
        onExit(index)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        webView.evaluateJavaScript("window.__dsDeck && window.__dsDeck.go(\(start))")
        window.makeFirstResponder(webView)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if action.navigationType == .linkActivated, let url = action.request.url {
            if url.host != "preview.local", url.scheme == "http" || url.scheme == "https" { NSWorkspace.shared.open(url) }
            decisionHandler(url.host == "preview.local" && url.fragment != nil ? .allow : .cancel); return
        }
        decisionHandler(.allow)
    }

    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let d = message.body as? [String: Any] else { return }
        if d["exit"] as? Bool == true { stop(); return }
        if let i = (d["index"] as? NSNumber)?.intValue { index = i }
    }
}

// MARK: - Views

/// Composer pill: choose what the new design is (one entry per DesignType).
/// A plain button + popover (not a Menu), so the system hover highlight can't hide the icon.
struct DesignTypePill: View {
    @Environment(AppModel.self) private var model
    var compact = false
    @State private var open = false
    @State private var hover = false

    var body: some View {
        let t = model.newType
        let preset = model.newPreset
        Button { open.toggle() } label: {
            HStack(spacing: 5) {
                if let preset { Image(systemName: preset.symbol).font(.system(size: 12, weight: .medium)) } else { TypeIcon(type: t, size: 14) }
                if !compact { Text(preset?.title ?? t.title).font(.system(size: 11.5, weight: .medium)).lineLimit(1) }
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).opacity(0.6)
            }
            .foregroundStyle(Color.appAccent)
            .padding(.horizontal, 8).frame(height: 22)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Color.appAccent.opacity(hover || open ? 0.2 : 0.13)))
            .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .buttonStyle(.plain)
        .fixedSize()
        .onHover { hover = $0 }
        .help("Type: \(preset?.title ?? t.title)")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(DesignType.allCases) { d in
                    TypeRow(type: d, selected: d == t && preset == nil) { model.newType = d; model.newPreset = nil; open = false }
                }
                ForEach(DesignPreset.allCases.filter(\.isOwnType)) { presetRow($0) }
                Divider().padding(.vertical, 4).padding(.horizontal, 6)
                ForEach(DesignPreset.allCases.filter { !$0.isOwnType }) { presetRow($0) }
            }
            .padding(5)
            .frame(width: 190)
        }
    }

    private func presetRow(_ pr: DesignPreset) -> some View {
        TypeRow(symbol: pr.symbol, title: pr.title, selected: model.newPreset == pr) { model.newType = .prototype; model.newPreset = pr; open = false }
            .help(pr.subtitle)
    }

    private struct TypeRow: View {
        var type: DesignType?
        var symbol: String?
        var title: String
        var selected: Bool
        var action: () -> Void
        @State private var hover = false
        init(type: DesignType, selected: Bool, action: @escaping () -> Void) {
            self.type = type; self.symbol = nil; self.title = type.title; self.selected = selected; self.action = action
        }
        init(symbol: String, title: String, selected: Bool, action: @escaping () -> Void) {
            self.type = nil; self.symbol = symbol; self.title = title; self.selected = selected; self.action = action
        }
        var body: some View {
            Button(action: action) {
                HStack(spacing: 9) {
                    Group {
                        if let type { TypeIcon(type: type, size: 15) } else if let symbol { Image(systemName: symbol).font(.system(size: 13, weight: .medium)) }
                    }
                    .frame(width: 18)
                    .foregroundStyle(selected ? Color.appAccent : .secondary)
                    Text(title).font(.system(size: 13))
                    Spacer(minLength: 0)
                    if selected { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Color.appAccent) }
                }
                .padding(.horizontal, 8).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 5).fill(hover ? Color.primary.opacity(0.07) : .clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hover = $0 }
        }
    }
}

/// Filmstrip under a deck: thumbnails of every slide, the current one highlighted.
struct DeckStrip: View {
    @Environment(AppModel.self) private var model
    var thumbs: [NSImage]
    var rendering: Bool

    var body: some View {
        let count = max(model.deckSlides.count, thumbs.count)
        HStack(spacing: 10) {
            Button { model.goToSlide(model.deckSlide - 1) } label: { Image(systemName: "chevron.left") }
                .buttonStyle(.borderless)
                .disabled(model.deckSlide <= 0)
                .help("Previous slide (←)").accessibilityLabel("Previous slide")
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(0..<count, id: \.self) { i in
                            thumb(i)
                                .id(i)
                                .onTapGesture { model.goToSlide(i) }
                        }
                    }
                    .padding(.vertical, 6).padding(.horizontal, 2)
                }
                .onChange(of: model.deckSlide) { _, i in withMotion(.easeOut(duration: 0.2)) { proxy.scrollTo(i, anchor: .center) } }
            }
            Button { model.goToSlide(model.deckSlide + 1) } label: { Image(systemName: "chevron.right") }
                .buttonStyle(.borderless)
                .disabled(model.deckSlide >= count - 1)
                .help("Next slide (→)").accessibilityLabel("Next slide")
            VStack(alignment: .trailing, spacing: 3) {
                Text(count > 0 ? "\(model.deckSlide + 1) / \(count)" : "–")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                if rendering { ProgressView().controlSize(.mini) }
            }
            .frame(minWidth: 44, alignment: .trailing)
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    @ViewBuilder private func thumb(_ i: Int) -> some View {
        let on = i == model.deckSlide
        VStack(alignment: .leading, spacing: 3) {
            ZStack {
                if let img = thumbs[safe: i] {
                    Image(nsImage: img).resizable().aspectRatio(16 / 9, contentMode: .fill)
                } else {
                    Rectangle().fill(Color.primary.opacity(0.06))
                    Text(model.deckSlides[safe: i]?.title ?? "").font(.system(size: 8)).foregroundStyle(.secondary)
                        .lineLimit(3).multilineTextAlignment(.center).padding(4)
                }
            }
            .frame(width: 112, height: 63)
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(on ? Color.appAccent : Color.primary.opacity(0.12), lineWidth: on ? 2.5 : 1))
            .overlay(alignment: .topTrailing) {
                let n = model.openComments.filter { $0.slide == i }.count
                if n > 0 {
                    Text("\(n)").font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                        .frame(minWidth: 15, minHeight: 15).background(Circle().fill(Color.commentColor))
                        .padding(3)
                        .help("\(n) open comment\(n == 1 ? "" : "s")")
                }
            }
            Text("\(i + 1)  \(model.deckSlides[safe: i]?.title ?? "")")
                .font(.system(size: 10, weight: on ? .semibold : .regular))
                .foregroundStyle(on ? Color.primary : Color.secondary)
                .lineLimit(1).frame(width: 112, alignment: .leading)
        }
        .contentShape(Rectangle())
        .help(model.deckSlides[safe: i]?.title ?? "Slide \(i + 1)")
    }
}

/// Speaker notes of the slide on screen (under the slide).
struct DeckNotesBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let notes = model.deckSlides[safe: model.deckSlide]?.notes ?? ""
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                Text("SPEAKER NOTES · SLIDE \(model.deckSlide + 1)")
                    .font(.system(size: 10, weight: .semibold)).tracking(0.6).foregroundStyle(.secondary)
                Text(notes.isEmpty ? "No notes for this slide. Ask Claude to write them, e.g. “add speaker notes to every slide”." : notes)
                    .font(.system(size: 12.5))
                    .foregroundStyle(notes.isEmpty ? .tertiary : .primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
        }
        .frame(height: 96)
        .background(Color(nsColor: .controlBackgroundColor))
        .overlay(alignment: .top) { Divider() }
    }
}

/// Shown while a deck export is running.
struct ExportProgressPill: View {
    var text: String
    var eta: String? = nil
    var onHide: (() -> Void)? = nil
    var onCancel: (() -> Void)? = nil
    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            VStack(alignment: .leading, spacing: 0) {
                Text(text).font(.system(size: 12, weight: .medium)).monospacedDigit()
                if let eta { Text(eta).font(.system(size: 10)).foregroundStyle(.secondary) }
            }
            if let onHide {
                Button("Hide", action: onHide).buttonStyle(.borderless).font(.system(size: 12)).foregroundStyle(Color.appAccent)
                    .help("Export in the background")
            }
            if let onCancel {
                Button(action: onCancel) {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).frame(width: 16, height: 16).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .help("Stop exporting").accessibilityLabel("Stop exporting")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.separator))
    }
}
