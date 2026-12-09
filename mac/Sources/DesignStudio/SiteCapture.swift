import AppKit
import WebKit
import Darwin

/// Claude's `capture_site` tool: loads a live web page in a hidden web view and returns what a designer would
/// note down: screenshots, the colours / fonts / radii / shadows actually in use, the page outline, a selected
/// element's HTML and computed styles, and the logo and key images saved into the design's folder.
///
/// Safety: only http(s); never localhost or private addresses (checked lexically, by DNS, and on every redirect);
/// a throwaway web view with no cookies or storage; short timeouts and size caps.
@MainActor
final class SiteCapture: NSObject, WKNavigationDelegate {
    struct SiteError: Error { let message: String }

    struct Output {
        var images: [Data] = []
        var report: [String: Any] = [:]
        var saved: [String] = []
        var finalURL = ""
    }

    /// Tests only: allow file:// and localhost.
    nonisolated(unsafe) static var allowLocal = false

    private let window: NSWindow
    private let web: WKWebView
    private var loadDone: (() -> Void)?
    private var blocked: String?

    private override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.addUserScript(OffscreenShim.script)
        config.applicationNameForUserAgent = "Version/17.0 Safari/605.1.15"
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: 1280, height: 800), configuration: config)
        window = OffscreenWindow(contentRect: NSRect(x: -30000, y: -30000, width: 1280, height: 800),
                          styleMask: .borderless, backing: .buffered, defer: false)
        super.init()
        web.navigationDelegate = self
        web.appearance = NSAppearance(named: .aqua)
        window.isReleasedWhenClosed = false
        window.isExcludedFromWindowsMenu = true
        window.contentView = web
        window.orderBack(nil)
    }

    private func close() {
        web.navigationDelegate = nil
        web.stopLoading()
        window.orderOut(nil)
        window.contentView = nil
    }

    // MARK: Entry point

    static func capture(url raw: String, mobile: Bool, selector: String?, saveAssets: Bool, into workspace: URL) async throws -> Output {
        let url = try await validate(raw)
        let s = SiteCapture()
        defer { s.close() }
        let size = mobile ? NSSize(width: 390, height: 844) : NSSize(width: 1280, height: 800)
        s.window.setContentSize(size)
        s.web.frame = NSRect(origin: .zero, size: size)
        if mobile { s.web.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1" }

        await s.load(url)
        if let b = s.blocked { throw SiteError(message: b) }
        var out = Output()
        out.finalURL = s.web.url?.absoluteString ?? url.absoluteString
        guard s.web.url != nil, await s.js("document.body ? 1 : 0") as? Int == 1 else {
            throw SiteError(message: "The page didn't load (no response within 20 seconds, or it refused the connection).")
        }

        // Screenshots scroll the page, which also triggers lazy-loaded images before the styles are read.
        out.images = await s.tiles(width: Int(size.width), height: Int(size.height), max: mobile ? 3 : 4, strip: mobile)
        let json = await s.js(extractionJS(selector: selector)) as? String
        guard let data = json?.data(using: .utf8), let report = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SiteError(message: "The page loaded but couldn't be read (it may block scripts).")
        }
        out.report = report
        if saveAssets { out.saved = await s.download(from: report, finalURL: s.web.url ?? url, workspace: workspace) }
        return out
    }

    /// Whether a design-system source is a website (not a GitHub repo or a local folder): `https://stripe.com`,
    /// `stripe.com`, `stripe.com/pricing`. `owner/repo` never is (GitHub owners have no dots), nor is a path.
    static func isSite(_ source: String) -> Bool {
        let s = source.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.hasPrefix("/") || s.hasPrefix("~") || s.hasPrefix("git@") { return false }
        if s.hasPrefix("http://") || s.hasPrefix("https://") {
            let host = URL(string: s)?.host ?? ""
            return !host.isEmpty && host != "github.com" && host != "www.github.com"
        }
        let first = s.split(separator: "/").first.map(String.init) ?? ""
        return first.contains(".") && !first.contains(" ") && !s.hasSuffix(".git")
    }

    // MARK: URL safety

    /// http(s) only, and never an address on this Mac or its network.
    static func validate(_ raw: String) async throws -> URL {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") { text = "https://" + text }
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased() else { throw SiteError(message: "That isn't a valid URL.") }
        if allowLocal, url.isFileURL || scheme == "http" { return url }
        guard scheme == "http" || scheme == "https" else { throw SiteError(message: "Only http and https pages can be captured.") }
        guard let host = url.host?.lowercased(), !host.isEmpty else { throw SiteError(message: "That isn't a valid URL.") }
        if let why = lexicalProblem(host) { throw SiteError(message: why) }
        let addresses = await Task.detached { resolve(host) }.value
        if addresses.isEmpty { throw SiteError(message: "Couldn't find \(host) (DNS lookup failed).") }
        if addresses.contains(where: isPrivate) { throw SiteError(message: "\(host) points to a private or local address, so it can't be captured.") }
        return url
    }

    nonisolated static func lexicalProblem(_ host: String) -> String? {
        let h = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if h == "localhost" || h.hasSuffix(".localhost") || h.hasSuffix(".local") || h.hasSuffix(".internal") || h.hasSuffix(".lan") || h.hasSuffix(".home.arpa") || !h.contains(".") && !h.contains(":") {
            return "\(host) is a local address, so it can't be captured."
        }
        if isPrivate(h) { return "\(host) is a private address, so it can't be captured." }
        return nil
    }

    /// Whether `ip` (a literal address) is loopback, private, link-local or otherwise not on the public internet.
    nonisolated static func isPrivate(_ ip: String) -> Bool {
        var v4 = in_addr()
        if inet_pton(AF_INET, ip, &v4) == 1 {
            let a = UInt32(bigEndian: v4.s_addr)
            let b0 = a >> 24, b1 = (a >> 16) & 255
            return b0 == 0 || b0 == 10 || b0 == 127 || (b0 == 100 && (64...127).contains(b1)) || (b0 == 169 && b1 == 254)
                || (b0 == 172 && (16...31).contains(b1)) || (b0 == 192 && b1 == 168) || (b0 == 192 && b1 == 0) || b0 >= 224
        }
        var v6 = in6_addr()
        if inet_pton(AF_INET6, ip, &v6) == 1 {
            let b = withUnsafeBytes(of: &v6) { Array($0) }
            if b.dropLast().allSatisfy({ $0 == 0 }) && (b.last == 0 || b.last == 1) { return true }              // :: and ::1
            if b[0] & 0xFE == 0xFC || (b[0] == 0xFE && b[1] & 0xC0 == 0x80) || b[0] == 0xFF { return true }    // fc00::/7, fe80::/10, multicast
            if b[0..<10].allSatisfy({ $0 == 0 }) && b[10] == 0xFF && b[11] == 0xFF {                             // ::ffff:a.b.c.d
                return isPrivate("\(b[12]).\(b[13]).\(b[14]).\(b[15])")
            }
            return false
        }
        return false
    }

    nonisolated static func resolve(_ host: String) -> [String] {
        var hints = addrinfo(); hints.ai_socktype = SOCK_STREAM
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &res) == 0, let first = res else { return [] }
        defer { freeaddrinfo(res) }
        var out: [String] = []
        var p: UnsafeMutablePointer<addrinfo>? = first
        while let ai = p {
            var buf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(ai.pointee.ai_addr, ai.pointee.ai_addrlen, &buf, socklen_t(buf.count), nil, 0, NI_NUMERICHOST) == 0 {
                out.append(String(cString: buf))
            }
            p = ai.pointee.ai_next
        }
        return out
    }

    // MARK: Loading

    private func load(_ url: URL) async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            var resumed = false
            let finish = { if !resumed { resumed = true; c.resume() } }
            loadDone = finish
            if url.isFileURL { web.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent()) }
            else { web.load(URLRequest(url: url, timeoutInterval: 20)) }
            Task { @MainActor in try? await Task.sleep(for: .seconds(20)); finish() }
        }
        loadDone = nil
        _ = await js("document.fonts && document.fonts.ready ? 1 : 1")
        try? await Task.sleep(for: .milliseconds(1500))   // web fonts, hydration, entrance animations
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loadDone?() }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { loadDone?() }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { loadDone?() }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        // Redirects of the main page must stay on public hosts; clicks and scripted navigations never happen.
        guard action.targetFrame?.isMainFrame != false else { decisionHandler(.allow); return }
        guard action.navigationType == .other else { decisionHandler(.cancel); return }
        if let u = action.request.url, !(Self.allowLocal && (u.isFileURL || u.scheme == "http")) {
            if let host = u.host?.lowercased(), let why = Self.lexicalProblem(host) { blocked = why; decisionHandler(.cancel); loadDone?(); return }
            if let s = u.scheme?.lowercased(), s != "http", s != "https", s != "about" { decisionHandler(.cancel); return }
        }
        decisionHandler(.allow)
    }

    private func js(_ script: String) async -> Any? {
        await withCheckedContinuation { c in
            var done = false
            let finish: (Any?) -> Void = { v in if !done { done = true; c.resume(returning: v) } }
            web.evaluateJavaScript(script) { v, _ in finish(v) }
            Task { @MainActor in try? await Task.sleep(for: .seconds(15)); finish(nil) }
        }
    }

    // MARK: Screenshots

    private func tiles(width: Int, height: Int, max: Int, strip: Bool) async -> [Data] {
        let total = (await js("Math.max(document.documentElement.scrollHeight, document.body ? document.body.scrollHeight : 0)") as? Double) ?? Double(height)
        let n = min(max, Swift.max(1, Int(ceil(total / Double(height)))))
        var shots: [NSImage] = []
        for i in 0..<n {
            _ = await js("window.scrollTo(0, \(i * height))")
            try? await Task.sleep(for: .milliseconds(450))
            let img: NSImage? = await withCheckedContinuation { c in web.takeSnapshot(with: nil) { img, _ in c.resume(returning: img) } }
            if let img { shots.append(img) }
        }
        _ = await js("window.scrollTo(0, 0)")
        if strip { return Self.compose(shots, width: width, height: height, gap: 24).map { [$0] } ?? [] }
        return shots.compactMap { Self.compose([$0], width: width, height: height, gap: 0) }
    }

    /// Draws screens side by side into one 1× PNG (keeps pictures small for Claude).
    static func compose(_ images: [NSImage], width: Int, height: Int, gap: Int) -> Data? {
        guard !images.isEmpty else { return nil }
        let w = images.count * width + (images.count - 1) * gap
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }
        rep.size = NSSize(width: w, height: height)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor(white: 0.85, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: w, height: height).fill()
        for (i, img) in images.enumerated() { img.draw(in: NSRect(x: i * (width + gap), y: 0, width: width, height: height)) }
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }

    // MARK: Assets

    private static let maxAsset = 600_000
    private static let maxAssets = 6

    /// Saves the logo, favicon and the largest images into `assets/<host>/` (they become part of the design's files).
    private func download(from report: [String: Any], finalURL: URL, workspace: URL) async -> [String] {
        let host = (finalURL.host ?? "site").lowercased().filter { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" }
        let rel = "assets/" + (host.isEmpty ? "site" : host)
        let dir = workspace.appendingPathComponent(rel)
        var saved: [String] = []
        let fm = FileManager.default

        func write(_ name: String, _ data: Data) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            if (try? data.write(to: dir.appendingPathComponent(name))) != nil { saved.append(rel + "/" + name) }
        }
        let brand = report["brand"] as? [String: Any] ?? [:]
        if let svg = brand["logoSVG"] as? String, !svg.isEmpty, svg.utf8.count < Self.maxAsset { write("logo.svg", Data(svg.utf8)) }

        var wanted: [(String, String)] = []   // (file stem, url)
        if let u = brand["logoURL"] as? String, !saved.contains(where: { $0.hasSuffix("logo.svg") }) { wanted.append(("logo", u)) }
        if let u = brand["icon"] as? String { wanted.append(("favicon", u)) }
        for (i, img) in ((report["images"] as? [[String: Any]]) ?? []).enumerated() {
            if let u = img["src"] as? String { wanted.append(("image-\(i + 1)", u)) }
        }
        var seen = Set<String>()
        for (stem, raw) in wanted where saved.count < Self.maxAssets + 1 {
            guard seen.insert(raw).inserted, let u = URL(string: raw, relativeTo: finalURL)?.absoluteURL else { continue }
            if u.isFileURL { guard Self.allowLocal, let d = try? Data(contentsOf: u), d.count <= Self.maxAsset else { continue }
                write(stem + "." + (Self.ext(for: u, mime: nil)), d); continue }
            guard u.scheme == "https" || u.scheme == "http", let h = u.host?.lowercased(), Self.lexicalProblem(h) == nil || Self.allowLocal else { continue }
            if !Self.allowLocal, await Task.detached(operation: { Self.resolve(h) }).value.contains(where: Self.isPrivate) { continue }
            var req = URLRequest(url: u, timeoutInterval: 10)
            req.setValue("image/*,*/*;q=0.5", forHTTPHeaderField: "Accept")
            guard let (data, resp) = try? await URLSession.shared.data(for: req), data.count <= Self.maxAsset, !data.isEmpty else { continue }
            let mime = (resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type")?.lowercased()
            guard mime == nil || mime!.hasPrefix("image/") else { continue }
            write(stem + "." + Self.ext(for: u, mime: mime), data)
        }
        return saved
    }

    private static func ext(for url: URL, mime: String?) -> String {
        if let m = mime {
            for (k, v) in ["svg": "svg", "png": "png", "jpeg": "jpg", "jpg": "jpg", "webp": "webp", "gif": "gif", "avif": "avif", "icon": "ico", "ico": "ico"] where m.contains(k) { return v }
        }
        let e = url.pathExtension.lowercased()
        return ["svg", "png", "jpg", "jpeg", "webp", "gif", "avif", "ico"].contains(e) ? e : "png"
    }

    // MARK: Report for Claude

    /// A compact text version of the report (the model reads this, the images come separately).
    static func text(_ o: Output, mobile: Bool) -> String {
        var report = o.report
        report["saved_files"] = o.saved
        report["url"] = o.finalURL
        report["viewport"] = mobile ? "390px (mobile)" : "1280px (desktop)"
        report["images"] = nil   // saved ones are listed in saved_files; the rest is noise
        if let brand = report["brand"] as? [String: Any] {
            var b = brand; b["logoSVG"] = (brand["logoSVG"] as? String).map { $0.isEmpty ? nil : "(saved as logo.svg, \($0.count) chars)" } ?? nil
            report["brand"] = b
        }
        guard let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]),
              var s = String(data: data, encoding: .utf8) else { return "Captured \(o.finalURL)." }
        let limit = 14000
        if s.count > limit { s = String(s.prefix(limit)) + "\n… (cut)" }
        return s
    }

    // MARK: Extraction script

    private static func extractionJS(selector: String?) -> String {
        let sel = selector.flatMap { try? JSONSerialization.data(withJSONObject: [$0]) }.flatMap { String(data: $0, encoding: .utf8) } ?? "[null]"
        return "(() => { const SEL = \(sel)[0];\n" + extractionBody + "\n})()"
    }

    private static let extractionBody = #"""
    const cv = document.createElement('canvas'); cv.width = cv.height = 1;
    const cx = cv.getContext('2d', { willReadFrequently: true });
    const cache = new Map();
    const hex = (c) => {
      if (!c) return null;
      if (cache.has(c)) return cache.get(c);
      let r = null;
      try {
        cx.clearRect(0, 0, 1, 1); cx.fillStyle = '#000'; cx.fillStyle = c; cx.fillRect(0, 0, 1, 1);
        const d = cx.getImageData(0, 0, 1, 1).data;
        if (d[3] >= 13) r = '#' + [d[0], d[1], d[2]].map(n => n.toString(16).padStart(2, '0')).join('');
      } catch (e) {}
      cache.set(c, r); return r;
    };
    const add = (m, k, w) => { if (k) m.set(k, (m.get(k) || 0) + w); };
    const top = (m, n) => [...m.entries()].sort((a, b) => b[1] - a[1]).slice(0, n);
    const clean = (t, n) => (t || '').replace(/\s+/g, ' ').trim().slice(0, n);
    const family = (s) => s.fontFamily.split(',')[0].replace(/["']/g, '').trim();
    const shown = (e) => { const r = e.getBoundingClientRect(); return r.width > 2 && r.height > 2; };
    const vw = innerWidth;

    const bg = new Map(), fg = new Map(), bd = new Map(), fam = new Map(), sizes = new Map(), rad = new Map(), sh = new Map(), grad = new Map();
    const all = [...document.body.querySelectorAll('*')].slice(0, 4000);
    for (const e of all) {
      const r = e.getBoundingClientRect();
      if (r.width < 2 || r.height < 2) continue;
      const s = getComputedStyle(e);
      if (s.display === 'none' || s.visibility === 'hidden' || +s.opacity === 0) continue;
      const area = Math.min(r.width, vw) * Math.min(r.height, 2000);
      const b = hex(s.backgroundColor);
      add(bg, b, area);
      if (s.backgroundImage && s.backgroundImage.includes('gradient')) add(grad, s.backgroundImage.slice(0, 160), 1);
      let own = 0; for (const n of e.childNodes) if (n.nodeType === 3) own += n.textContent.trim().length;
      if (own) { add(fg, hex(s.color), own); add(fam, family(s), own); add(sizes, s.fontSize, own); }
      if (parseFloat(s.borderTopWidth) > 0 && s.borderTopStyle !== 'none') add(bd, hex(s.borderTopColor), 1);
      if (s.borderTopLeftRadius !== '0px' && (b || parseFloat(s.borderTopWidth) > 0)) add(rad, s.borderTopLeftRadius, 1);
      if (s.boxShadow !== 'none') add(sh, s.boxShadow.slice(0, 120), 1);
    }
    const page = hex(getComputedStyle(document.body).backgroundColor) || hex(getComputedStyle(document.documentElement).backgroundColor) || '#ffffff';

    const role = (q) => {
      const e = [...document.querySelectorAll(q)].find(x => shown(x) && x.textContent.trim());
      if (!e) return null;
      const s = getComputedStyle(e);
      const o = { sample: clean(e.textContent, 50), font: family(s), size: s.fontSize, weight: s.fontWeight, lineHeight: s.lineHeight, color: hex(s.color) };
      if (s.letterSpacing !== 'normal' && s.letterSpacing !== '0px') o.letterSpacing = s.letterSpacing;
      if (s.textTransform !== 'none') o.transform = s.textTransform;
      return o;
    };
    const typography = {};
    for (const [k, q] of [['h1', 'h1'], ['h2', 'h2'], ['h3', 'h3'], ['body', 'p'], ['link', 'a[href]'], ['small', 'small, figcaption, footer p']]) { const r = role(q); if (r) typography[k] = r; }

    const btnSeen = new Set(), buttons = [];
    for (const e of document.querySelectorAll('button, a[class*="btn" i], a[class*="button" i], a[class*="cta" i], [role="button"], input[type=submit]')) {
      if (!shown(e) || buttons.length >= 4) continue;
      const s = getComputedStyle(e);
      const o = { text: clean(e.textContent || e.value, 30), background: hex(s.backgroundColor), color: hex(s.color), radius: s.borderTopLeftRadius,
                  padding: s.padding, font: s.fontSize + ' / ' + s.fontWeight, border: parseFloat(s.borderTopWidth) > 0 ? s.borderTopWidth + ' ' + hex(s.borderTopColor) : undefined };
      const key = JSON.stringify([o.background, o.color, o.radius, o.padding]);
      if (!o.text || btnSeen.has(key)) continue;
      btnSeen.add(key); buttons.push(o);
    }

    const vars = {};
    for (const ss of document.styleSheets) {
      let rules; try { rules = ss.cssRules; } catch (e) { continue; }
      for (const r of rules || []) {
        if (r.style && /^(:root|html|body)$/i.test(r.selectorText || '')) {
          for (const p of r.style) if (p.startsWith('--') && Object.keys(vars).length < 60) vars[p] = r.style.getPropertyValue(p).trim().slice(0, 60);
        }
      }
    }
    const loadedFonts = [...new Set([...document.fonts].filter(f => f.status === 'loaded').map(f => f.family.replace(/["']/g, '') + ' ' + f.weight))].slice(0, 12);
    const fontLinks = [...document.querySelectorAll('link[href*="fonts.googleapis"], link[href*="use.typekit"], link[href*="fonts.bunny"]')].map(l => l.href).slice(0, 3);

    const abs = (u) => { try { return new URL(u, location.href).href; } catch (e) { return null; } };
    const meta = (n) => (document.querySelector('meta[name="' + n + '"], meta[property="' + n + '"]') || {}).content;
    const header = document.querySelector('header, [role=banner], nav');
    let logoEl = [...document.querySelectorAll('img, svg')].find(e => shown(e) && (/logo|brand/i.test((e.getAttribute('class') || '') + (e.getAttribute('alt') || '') + (e.getAttribute('src') || '') + (e.id || '')) || (header && header.contains(e) && e.closest('a'))));
    const brand = { name: meta('og:site_name') || undefined, themeColor: meta('theme-color') || undefined, ogImage: meta('og:image') ? abs(meta('og:image')) : undefined };
    if (logoEl) {
      if (logoEl.tagName.toLowerCase() === 'svg') { const c = logoEl.cloneNode(true); c.removeAttribute('class'); brand.logoSVG = c.outerHTML.length < 6000 ? c.outerHTML : ''; }
      else brand.logoURL = abs(logoEl.currentSrc || logoEl.src);
    }
    const ic = document.querySelector('link[rel="apple-touch-icon"], link[rel~="icon"]');
    brand.icon = ic ? abs(ic.getAttribute('href')) : abs('/favicon.ico');

    const images = [...document.images].filter(i => shown(i) && i !== logoEl && (i.currentSrc || i.src) && !(i.currentSrc || i.src).startsWith('data:'))
      .map(i => { const r = i.getBoundingClientRect(); return { src: abs(i.currentSrc || i.src), w: Math.round(r.width), h: Math.round(r.height), alt: clean(i.alt, 60), a: r.width * r.height }; })
      .filter(i => i.a > 20000).sort((a, b) => b.a - a.a).slice(0, 5).map(({ a, ...o }) => o);

    const outline = {
      title: document.title, description: meta('description') || meta('og:description'), lang: document.documentElement.lang || undefined,
      nav: [...document.querySelectorAll('nav a, header a')].filter(shown).map(a => clean(a.textContent, 24)).filter(Boolean).filter((t, i, a) => a.indexOf(t) === i).slice(0, 12),
      headings: [...document.querySelectorAll('h1, h2, h3')].filter(shown).map(h => h.tagName.toLowerCase() + ': ' + clean(h.textContent, 70)).filter((t, i, a) => a.indexOf(t) === i).slice(0, 24),
      sections: [...document.querySelectorAll('main > *, body > section, body > div > section, body > main > div')].filter(shown).slice(0, 16).map(e => {
        const r = e.getBoundingClientRect(), h = e.querySelector('h1, h2, h3');
        return e.tagName.toLowerCase() + (e.className && typeof e.className === 'string' ? '.' + e.className.trim().split(/\s+/)[0].slice(0, 30) : '') + ' ' + Math.round(r.height) + 'px' + (h ? ' — ' + clean(h.textContent, 50) : '');
      }),
    };
    const widths = new Map();
    for (const e of document.querySelectorAll('main > *, section > div, [class*="container" i], [class*="wrapper" i]')) {
      const r = e.getBoundingClientRect(); if (r.width > 300 && r.width < vw - 1) add(widths, Math.round(r.width) + 'px', 1);
    }

    const result = {
      colors: { pageBackground: page, backgrounds: top(bg, 8).map(([c, w]) => c + ' (' + Math.round(w / (vw * 8)) / 100 + ' screens)'), text: top(fg, 6).map(([c]) => c), borders: top(bd, 4).map(([c]) => c), gradients: top(grad, 3).map(([c]) => c) },
      typography: { ...typography, families: top(fam, 4).map(([f]) => f), commonSizes: top(sizes, 6).map(([s]) => s), loadedFonts, fontLinks },
      buttons, radii: top(rad, 5).map(([r]) => r), shadows: top(sh, 4).map(([s]) => s), contentWidths: top(widths, 3).map(([w]) => w),
      cssVariables: Object.keys(vars).length ? vars : undefined, brand, images, outline,
    };
    if (SEL) {
      let el = null; try { el = document.querySelector(SEL); } catch (e) {}
      if (!el) result.selection = { error: 'No element matches ' + SEL };
      else {
        const props = ['display', 'position', 'width', 'height', 'margin', 'padding', 'gap', 'flexDirection', 'alignItems', 'justifyContent', 'gridTemplateColumns', 'color', 'backgroundColor', 'backgroundImage', 'fontFamily', 'fontSize', 'fontWeight', 'lineHeight', 'letterSpacing', 'textAlign', 'border', 'borderRadius', 'boxShadow', 'opacity', 'transform'];
        const defaults = { position: 'static', gap: 'normal', flexDirection: 'row', alignItems: 'normal', justifyContent: 'normal', gridTemplateColumns: 'none', backgroundImage: 'none', borderRadius: '0px', boxShadow: 'none', opacity: '1', transform: 'none', letterSpacing: 'normal', textAlign: 'start', margin: '0px', padding: '0px' };
        const styles = (e) => { const s = getComputedStyle(e), o = {}; for (const p of props) { const v = s[p]; if (v && v !== defaults[p] && !/^0px 0px 0px 0px$/.test(v)) o[p] = v.slice(0, 120); } return o; };
        const label = (e) => e.tagName.toLowerCase() + (typeof e.className === 'string' && e.className.trim() ? '.' + e.className.trim().split(/\s+/).slice(0, 2).join('.') : '');
        const parts = [{ element: label(el), ...styles(el) }];
        for (const d of [...el.querySelectorAll('*')].filter(shown).slice(0, 14)) parts.push({ element: label(d) + (d.children.length ? '' : ' “' + clean(d.textContent, 24) + '”'), ...styles(d) });
        const clone = el.cloneNode(true);
        clone.querySelectorAll('script, style, noscript').forEach(n => n.remove());
        clone.querySelectorAll('svg').forEach(n => { n.innerHTML = ''; });
        result.selection = { html: clone.outerHTML.replace(/\s+/g, ' ').slice(0, 5000), size: Math.round(el.getBoundingClientRect().width) + '×' + Math.round(el.getBoundingClientRect().height), computed: parts };
      }
    }
    return JSON.stringify(result);
    """#
}
