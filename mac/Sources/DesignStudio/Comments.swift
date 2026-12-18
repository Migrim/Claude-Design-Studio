import SwiftUI
import AppKit

// MARK: - Model

/// A note pinned to an element of a design. Open comments are collected and applied by Claude in one request.
struct DesignComment: Codable, Hashable, Identifiable {
    var id: String = UUID().uuidString.lowercased()
    var text: String
    var selector: String
    var label: String              // e.g. "h1.hero-title"
    var snippet: String            // the element's HTML when the comment was made (trimmed)
    var page: String? = nil        // multi-page designs: the page it's on
    var slide: Int? = nil          // decks: 0-based slide index
    var slideTitle: String? = nil
    var at: Double
    var version: Int? = nil        // version number it was made on
    var resolvedIn: Int? = nil     // version number that applied it (nil = open)
    // Kept on one-auth.net too, for designs that sync unreadable-free (see CommentSync.swift).
    var remote: Int? = nil         // the thread's id on the server
    var author: String? = nil      // who wrote it, when it came from the website
    var replies: [CommentReply]? = nil
    var remoteResolved: Bool? = nil   // what the server had at the last sync
}

struct CommentReply: Codable, Hashable {
    var author: String
    var text: String
    var at: Double
}

/// A comment pin drawn in the preview.
struct CommentPin: Equatable {
    var id: String
    var n: Int
    var selector: String
    var text: String
    var active: Bool
}

extension Color {
    static let commentColor = Color(red: 0.949, green: 0.396, blue: 0.133)   // #f26522
}

// MARK: - Preview script

/// Comment mode in the preview: hover outline, click an element to write a note in a small popover,
/// and numbered pins on elements that have open comments. Everything lives in a shadow root so the
/// design's CSS can't touch it (and it never ends up in the saved HTML).
let commentJS = #"""
(() => {
  if (window.__ldsC) return;
  let on = false, pins = [], host = null, root = null, hv = null, layer = null, pop = null, target = null;
  const ORANGE = '#f26522';
  const mine = (e) => host && e.composedPath && e.composedPath().includes(host);
  const ui = () => {
    if (host && host.isConnected) return;
    host = document.createElement('div');
    host.setAttribute('data-lds-ui', '');
    host.style.cssText = 'position:fixed;inset:0;pointer-events:none;z-index:2147483647';
    root = host.attachShadow({ mode: 'open' });
    root.innerHTML = `<style>
      .hv{position:fixed;pointer-events:none;border:1.5px dashed ${ORANGE};background:rgba(242,101,34,.07);border-radius:4px;display:none}
      .lb{position:fixed;pointer-events:none;background:${ORANGE};color:#fff;font:600 11px/1 -apple-system,system-ui,sans-serif;padding:4px 7px;border-radius:5px;display:none;white-space:nowrap}
      .box{position:fixed;pointer-events:none;border:2px solid ${ORANGE};border-radius:5px;box-shadow:0 0 0 4px rgba(242,101,34,.18)}
      .pin{position:fixed;pointer-events:auto;width:24px;height:24px;border-radius:12px 12px 12px 3px;background:${ORANGE};color:#fff;
        font:700 11.5px/24px -apple-system,system-ui,sans-serif;text-align:center;cursor:pointer;
        box-shadow:0 2px 6px rgba(0,0,0,.28),0 0 0 2px #fff;transition:transform .12s ease-out;transform-origin:0 100%}
      .pin:hover,.pin.act{transform:scale(1.18)}
      .pin.act{z-index:2}.pin:hover{z-index:3}
      .pin .tip{display:none;position:absolute;left:27px;top:0;width:max-content;max-width:200px;background:#1c1c1e;color:#f5f5f7;
        font:400 10.5px/1.35 -apple-system,system-ui,sans-serif;padding:4px 7px;border-radius:6px;text-align:left;white-space:pre-wrap;
        box-shadow:0 4px 14px rgba(0,0,0,.3);transform:scale(.85);transform-origin:0 0}
      .pin:hover .tip,.pin.act .tip{display:block}
      .pop{position:fixed;pointer-events:auto;width:270px;box-sizing:border-box;background:#fff;color:#1d1d1f;border-radius:10px;padding:10px 12px 12px;
        box-shadow:0 12px 36px rgba(0,0,0,.26),0 0 0 1px rgba(0,0,0,.08);font:13px/1.4 -apple-system,system-ui,sans-serif}
      .ar{position:absolute;width:12px;height:12px;background:inherit;transform:rotate(45deg);left:20px}
      .ar.up{top:-6px;box-shadow:-1px -1px 0 rgba(0,0,0,.08)}
      .ar.down{bottom:-6px;box-shadow:1px 1px 0 rgba(0,0,0,.08)}
      .hd{display:flex;justify-content:space-between;align-items:center;margin:0 0 8px;position:relative}
      .hd b{font-weight:500;font-size:12px;color:#6e6e73}
      .x{background:none;border:0;padding:0 2px;font:400 14px/1 -apple-system,system-ui,sans-serif;color:#8e8e93;cursor:pointer}
      .x:hover{color:inherit}
      textarea{display:block;position:relative;width:100%;box-sizing:border-box;min-height:58px;max-height:160px;resize:none;border:1px solid #d2d2d7;border-radius:7px;
        padding:7px 9px;font:inherit;outline:none;background:#fff;color:inherit}
      textarea:focus{border-color:${ORANGE}}
      .row{display:flex;justify-content:flex-end;align-items:center;margin-top:9px;gap:6px}
      button.b{font:500 12px -apple-system,system-ui,sans-serif;border-radius:6px;padding:5px 10px;cursor:pointer}
      .add{background:transparent;color:inherit;border:1px solid #d2d2d7}.add:hover{background:rgba(0,0,0,.04)}
      .send{background:${ORANGE};color:#fff;border:1px solid ${ORANGE}}.send:hover{filter:brightness(1.06)}
      button.b:disabled{opacity:.45;cursor:default;filter:none}
      @media (prefers-color-scheme: dark){
        .pop{background:#262626;color:#f2f2f2;box-shadow:0 12px 36px rgba(0,0,0,.55),0 0 0 1px rgba(255,255,255,.09)}
        .ar.up{box-shadow:-1px -1px 0 rgba(255,255,255,.09)}.ar.down{box-shadow:1px 1px 0 rgba(255,255,255,.09)}
        .hd b{color:#b0b0b0}
        textarea{background:#262626;border-color:#4a4a4a}
        .add{border-color:#4a4a4a}.add:hover{background:rgba(255,255,255,.05)}
      }
    </style><div class="hv"></div><div class="lb"></div><div class="layer"></div>`;
    hv = root.querySelector('.hv'); layer = root.querySelector('.layer');
    document.documentElement.appendChild(host);
  };
  const label = (el) => el.tagName.toLowerCase() + (el.classList[0] ? '.' + el.classList[0] : '');
  const visible = (el) => {
    const r = el.getBoundingClientRect();
    if (r.width < 1 && r.height < 1) return null;
    if (el.checkVisibility && !el.checkVisibility({ visibilityProperty: true })) return null;
    return r;
  };
  const find = (s) => { try { return document.querySelector(s); } catch (e) { return null; } };
  const post = (m) => { try { window.webkit.messageHandlers.ldsComment.postMessage(m); } catch (e) {} };

  const drawPins = () => {
    if (!pins.length && !layer) return;
    ui();
    layer.innerHTML = '';
    for (const p of pins) {
      const el = find(p.selector); if (!el) continue;
      const r = visible(el); if (!r) continue;
      if (p.active) {
        const b = document.createElement('div'); b.className = 'box';
        Object.assign(b.style, { left: r.left - 3 + 'px', top: r.top - 3 + 'px', width: r.width + 6 + 'px', height: r.height + 6 + 'px' });
        layer.appendChild(b);
      }
      const d = document.createElement('div');
      d.className = 'pin' + (p.active ? ' act' : '');
      d.textContent = p.n;
      const x = Math.min(innerWidth - 28, Math.max(4, r.right - 10)), y = Math.min(innerHeight - 28, Math.max(4, r.top - 14));
      Object.assign(d.style, { left: x + 'px', top: y + 'px' });
      const tip = document.createElement('div'); tip.className = 'tip'; tip.textContent = p.text;
      if (x > innerWidth - 240) { tip.style.left = 'auto'; tip.style.right = '27px'; tip.style.transformOrigin = '100% 0'; }
      d.appendChild(tip);
      d.addEventListener('click', (e) => { e.preventDefault(); e.stopPropagation(); post({ focus: p.id }); });
      layer.appendChild(d);
    }
  };
  let raf = 0;
  const redraw = () => { if (!raf) raf = requestAnimationFrame(() => { raf = 0; drawPins(); if (pop && target) place(); outline(); }); };
  // Native comment box (drawn by the app): keep a dashed outline on the picked element until it closes.
  let picked = null, pickBox = null;
  const outline = () => {
    if (!picked || !pickBox) return;
    const r = picked.getBoundingClientRect();
    Object.assign(pickBox.style, { display: 'block', left: r.left + 'px', top: r.top + 'px', width: r.width + 'px', height: r.height + 'px' });
  };
  const unpick = () => { picked = null; if (pickBox) { pickBox.remove(); pickBox = null; } };
  const pick = (el, cx, cy) => {
    ui(); unpick();
    hv.style.display = 'none'; root.querySelector('.lb').style.display = 'none';
    picked = el; pickBox = document.createElement('div'); pickBox.className = 'hv'; root.appendChild(pickBox); outline();
    const info = window.__ldsInfo ? window.__ldsInfo(el) : { selector: '', html: el.outerHTML.slice(0, 1500), label: label(el) };
    post({ pick: info, x: cx, y: cy });
  };
  window.__ldsCommentDone = unpick;

  let tgtBox = null;   // dashed outline kept on the element while its comment box is open
  const closePop = () => { if (pop) { pop.remove(); pop = null; target = null; } if (tgtBox) { tgtBox.remove(); tgtBox = null; } };
  // The popover sits just below the click point, its arrow pointing at it (above it when there's no room below).
  let offX = 0, offY = 0;
  const place = () => {
    const r = target.getBoundingClientRect();
    if (tgtBox) Object.assign(tgtBox.style, { display: 'block', left: r.left + 'px', top: r.top + 'px', width: r.width + 'px', height: r.height + 'px' });
    const ax = r.left + offX, ay = r.top + offY;
    const w = pop.offsetWidth || 270, h = pop.offsetHeight || 150;
    const x = Math.max(8, Math.min(innerWidth - w - 8, ax - 26));
    const below = ay + 10 + h + 8 <= innerHeight || ay - 10 - h < 8;
    const y = below ? ay + 10 : ay - 10 - h;
    Object.assign(pop.style, { left: x + 'px', top: y + 'px' });
    const ar = pop.querySelector('.ar');
    ar.className = 'ar ' + (below ? 'up' : 'down');
    ar.style.left = Math.max(10, Math.min(w - 22, ax - x - 6)) + 'px';
  };
  const open = (el, cx, cy) => {
    ui(); closePop();
    target = el;
    const r0 = el.getBoundingClientRect();
    offX = (cx ?? r0.left + r0.width / 2) - r0.left; offY = (cy ?? r0.bottom) - r0.top;
    pop = document.createElement('div'); pop.className = 'pop';
    tgtBox = document.createElement('div'); tgtBox.className = 'hv'; root.appendChild(tgtBox);
    pop.innerHTML = `<div class="ar up"></div><div class="hd"><b>Comment</b><button class="x" title="Close">&#x2715;</button></div>
      <textarea placeholder="Describe the issue or suggestion..."></textarea>
      <div class="row"><button class="b add" disabled>Add comment</button><button class="b send" disabled>Send to Claude</button></div>`;
    root.appendChild(pop);
    place();
    const ta = pop.querySelector('textarea'), add = pop.querySelector('.add'), send = pop.querySelector('.send');
    const submit = (now) => {
      const text = ta.value.trim(); if (!text || !target) return;
      const info = window.__ldsInfo ? window.__ldsInfo(target) : { selector: '', html: target.outerHTML.slice(0, 1500), label: label(target) };
      post({ add: info, text, send: !!now });
      closePop();
    };
    ta.addEventListener('input', () => {
      add.disabled = send.disabled = !ta.value.trim();
      ta.style.height = 'auto'; ta.style.height = Math.min(220, Math.max(96, ta.scrollHeight)) + 'px';
    });
    ta.addEventListener('keydown', (e) => {
      e.stopPropagation();
      if (e.key === 'Escape') { e.preventDefault(); closePop(); }
      else if (e.key === 'Enter' && (e.metaKey || e.ctrlKey)) { e.preventDefault(); submit(true); }
      else if (e.key === 'Enter' && !e.shiftKey) { e.preventDefault(); submit(false); }
    });
    add.addEventListener('click', () => submit(false));
    send.addEventListener('click', () => submit(true));
    pop.querySelector('.x').addEventListener('click', closePop);
    setTimeout(() => ta.focus(), 0);
  };

  addEventListener('mousemove', (e) => {
    if (!on) return; ui();
    if (picked || mine(e) || window.__ds3dOwns?.(e.target)) { hv.style.display = 'none'; root.querySelector('.lb').style.display = 'none'; return; }
    const t = e.target; if (!t || !t.getBoundingClientRect) return;
    if (window.__ldsWhole?.(t)) { hv.style.display = 'none'; root.querySelector('.lb').style.display = 'none'; return; }
    const r = t.getBoundingClientRect(), lb = root.querySelector('.lb');
    Object.assign(hv.style, { display: 'block', left: r.left + 'px', top: r.top + 'px', width: r.width + 'px', height: r.height + 'px' });
    lb.textContent = label(t);
    Object.assign(lb.style, { display: 'block', left: r.left + 'px', top: Math.max(4, r.top - 24) + 'px' });
  }, true);
  const block = (e) => { if (on && !mine(e) && !window.__ds3dOwns?.(e.target)) { e.preventDefault(); e.stopPropagation(); } };
  addEventListener('mousedown', block, true);
  addEventListener('mouseup', block, true);
  addEventListener('click', (e) => {
    if (!on || mine(e) || window.__ds3dOwns?.(e.target)) return;
    e.preventDefault(); e.stopPropagation();
    if (pop) { closePop(); return; }   // first click outside an open popover just closes it
    if (picked) { unpick(); post({ cancel: true }); return; }   // same for the native comment box
    if (e.target && e.target !== document.documentElement) pick(e.target, e.clientX, e.clientY);
  }, true);
  addEventListener('keydown', (e) => { if (e.key === 'Escape' && pop) { e.preventDefault(); e.stopPropagation(); closePop(); } }, true);
  addEventListener('scroll', redraw, true);
  addEventListener('ldsleave', () => { if (hv) { hv.style.display = 'none'; root.querySelector('.lb').style.display = 'none'; } });
  addEventListener('resize', redraw);
  addEventListener('ldsdeck', () => { closePop(); drawPins(); });
  addEventListener('load', () => setTimeout(redraw, 300));

  window.__ldsC = (v) => {
    on = !!v;
    if (!on) { closePop(); unpick(); if (hv) { hv.style.display = 'none'; root.querySelector('.lb').style.display = 'none'; } }
    document.documentElement.style.cursor = on ? 'crosshair' : '';
  };
  window.__ldsPins = (list) => { pins = list || []; drawPins(); };
  window.__ldsReveal = (s) => { const el = find(s); if (el && el.scrollIntoView) el.scrollIntoView({ block: 'center', behavior: 'smooth' }); setTimeout(redraw, 450); };
})();
"""#

// MARK: - Model logic

/// A comment being written in the native popover: the picked element and where it was clicked (CSS px in the preview).
struct CommentDraft: Equatable {
    var selection: ElementSelection
    var point: CGPoint
}

extension AppModel {
    func closeCommentDraft() {
        commentDraft = nil
        runInPreview("window.__ldsCommentDone && window.__ldsCommentDone()")
    }

    var openComments: [DesignComment] { (project?.comments ?? []).filter { $0.resolvedIn == nil } }
    var resolvedComments: [DesignComment] { (project?.comments ?? []).filter { $0.resolvedIn != nil } }

    /// Pins for the page or slide on screen (only while commenting or the Comments panel is open).
    var commentPins: [CommentPin] {
        guard leftPanel == .comments || commenting, !isGeneratingHere, !showCode, let v = currentVersion else { return [] }
        let page = pageKey(v)
        return openComments.enumerated().compactMap { i, c in
            if v.isMultiPage, (c.page ?? v.pages?.first?.name) != page { return nil }
            if isDeck, let s = c.slide, s != deckSlide { return nil }
            return CommentPin(id: c.id, n: i + 1, selector: c.selector, text: c.text, active: c.id == focusedComment)
        }
    }

    private func updateComments(_ change: (inout [DesignComment]) -> Void) {
        guard var p = project else { return }
        var list = p.comments ?? []
        change(&list)
        p.comments = list.isEmpty ? nil : list
        persist(p)
    }

    func addComment(_ sel: ElementSelection, text: String, send: Bool = false) {
        guard let v = currentVersion else { return }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        var snippet = sel.html
        if snippet.count > 1500 { snippet = String(snippet.prefix(1500)) + "\n<!-- truncated -->" }
        let c = DesignComment(text: t, selector: sel.selector, label: sel.label.isEmpty ? sel.tag : sel.label, snippet: snippet,
                              page: v.isMultiPage ? pageKey(v) : nil,
                              slide: isDeck ? deckSlide : nil,
                              slideTitle: isDeck ? deckSlides[safe: deckSlide]?.title : nil,
                              at: Date().timeIntervalSince1970 * 1000, version: currentVersionNumber)
        updateComments { $0.append(c) }
        kickCommentSync()
        focusedComment = nil
        if send && !isGenerating { applyComments([c.id]); return }
        if leftPanel != .comments { leftPanel = .comments; commenting = true }
    }

    func editComment(_ id: String, text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        updateComments { list in if let i = list.firstIndex(where: { $0.id == id }) { list[i].text = t } }
        kickCommentSync()
    }

    func deleteComment(_ id: String) {
        if focusedComment == id { focusedComment = nil }
        deleteRemoteComments(project?.comments?.filter { $0.id == id }.compactMap(\.remote) ?? [])
        updateComments { $0.removeAll { $0.id == id } }
    }

    func reopenComment(_ id: String) {
        updateComments { list in if let i = list.firstIndex(where: { $0.id == id }) { list[i].resolvedIn = nil } }
        kickCommentSync()
    }

    func clearResolvedComments() {
        deleteRemoteComments(project?.comments?.filter { $0.resolvedIn != nil }.compactMap(\.remote) ?? [])
        updateComments { $0.removeAll { $0.resolvedIn != nil } }
    }
    func clearOpenComments() {
        focusedComment = nil
        deleteRemoteComments(project?.comments?.filter { $0.resolvedIn == nil }.compactMap(\.remote) ?? [])
        updateComments { $0.removeAll { $0.resolvedIn == nil } }
    }

    /// Selects a comment (its pin is highlighted; Apply sends just this one). Selecting it again deselects it.
    func toggleCommentSelection(_ id: String) {
        focusedComment = focusedComment == id ? nil : id
    }

    /// Shows a comment: selects it, switches to its page or slide and scrolls the element into view.
    func focusComment(_ id: String) {
        guard let c = project?.comments?.first(where: { $0.id == id }) else { return }
        focusedComment = id
        if leftPanel != .comments { leftPanel = .comments }
        if let page = c.page, page != currentPage, currentVersion?.pages?.contains(where: { $0.name == page }) == true { openPage(page) }
        if isDeck, let s = c.slide, s != deckSlide { goToSlide(s) }
        runInPreview("window.__ldsReveal && window.__ldsReveal(\(Self.jsLiteral(c.selector)))")
    }

    static func jsLiteral(_ s: String) -> String {
        (try? JSONSerialization.data(withJSONObject: s, options: .fragmentsAllowed)).flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
    }

    /// Sends open comments (all, or the given ones) to Claude as one request. They're marked resolved
    /// in the version it produces.
    func applyComments(_ ids: [String]? = nil) {
        guard let p = project, !isGenerating else { return }
        let numbered = openComments.enumerated().map { (n: $0.offset + 1, c: $0.element) }
            .filter { ids == nil || ids!.contains($0.c.id) }
        guard !numbered.isEmpty else { return }
        let pid = p.id, done = Set(numbered.map(\.c.id))
        commenting = false
        focusedComment = nil
        selection = nil
        let display = numbered.count == 1
            ? "Apply comment \(numbered[0].n) on \(numbered[0].c.label): \(numbered[0].c.text)"
            : "Apply \(numbered.count) comments:\n" + numbered.map { "\($0.n). \($0.c.label): \($0.c.text)" }.joined(separator: "\n")
        generate(Prompting.commentsRequest(numbered.map { ($0.n, $0.c) }, deck: isDeck), display: display, images: [], kind: .normal) { [weak self] no in
            guard let self, let i = self.projects.firstIndex(where: { $0.id == pid }) else { return }
            var q = self.projects[i]
            for k in (q.comments ?? []).indices where done.contains(q.comments![k].id) { q.comments![k].resolvedIn = no }
            self.projects[i] = q
            Store.save(q)
        }
        runs[pid]?.workingComments = done   // animated in the list while Claude works on them
    }
}

extension Prompting {
    static func commentsRequest(_ list: [(n: Int, c: DesignComment)], deck: Bool) -> String {
        var s = "The user pinned \(list.count == 1 ? "a comment" : "\(list.count) comments") on elements of the design. Address every comment, each on the element it is pinned to (and its knock-on effects); keep everything else exactly as it is. Prefer small Edits.\n\n<comments>\n"
        for (n, c) in list {
            var attrs = "number=\"\(n)\" selector=\"\(PPTX.esc(c.selector))\""
            if let page = c.page { attrs += " page=\"\(PPTX.esc(page))\"" }
            if let slide = c.slide { attrs += " slide=\"\(slide + 1)\"" + (c.slideTitle.map { " slide_title=\"\(PPTX.esc($0))\"" } ?? "") }
            s += "<comment \(attrs)>\n<element>\n\(c.snippet)\n</element>\n<note>\(c.text)</note>\n</comment>\n"
        }
        s += "</comments>\n\n"
        if deck { s += "Slide numbers are 1-based positions of <section class=\"slide\"> elements. " }
        s += "The selectors were computed in the live preview and may include :nth-of-type; use them and the element HTML to find the right place in the source. In your summary, say in a few words what you did for each comment, by number."
        return s
    }
}

// MARK: - Panel

/// Left panel: the design's comments, with "Apply" to send them to Claude.
struct CommentsPanel: View {
    @Environment(AppModel.self) private var model
    @State private var tab = "open"
    @State private var confirmClear = false

    var body: some View {
        let open = model.openComments, resolved = model.resolvedComments
        let showResolved = tab == "resolved" && !resolved.isEmpty
        VStack(spacing: 0) {
            if !resolved.isEmpty {
                Picker("", selection: $tab) {
                    Text(open.isEmpty ? "Open" : "Open  \(open.count)").tag("open")
                    Text("Resolved  \(resolved.count)").tag("resolved")
                }
                .pickerStyle(.segmented).labelsHidden()
                .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 2)
            }
            if open.isEmpty && !showResolved {
                empty.frame(maxHeight: .infinity)
            } else {
              ScrollViewReader { proxy in
                ScrollView {
                    if showResolved {
                        VStack(spacing: 0) {
                            ForEach(resolved.reversed()) { c in
                                ResolvedCommentRow(comment: c)
                                if c.id != resolved.first?.id { Divider().padding(.leading, 30) }
                            }
                        }
                        .padding(.horizontal, 6).padding(.vertical, 8)
                    } else {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(Array(open.enumerated()), id: \.element.id) { i, c in
                                CommentRow(comment: c, number: i + 1).id(c.id)
                            }
                        }
                        .padding(12)
                    }
                }
                .onChange(of: model.focusedComment) { _, id in if let id { withAnimation { proxy.scrollTo(id, anchor: .center) } } }
              }
            }
            if showResolved {
                VStack(spacing: 0) {
                    Divider()
                    HStack {
                        Spacer()
                        Button("Clear All") { model.clearResolvedComments(); tab = "open" }
                            .buttonStyle(.borderless).font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 14).frame(height: FooterBar.height)
                }
            } else if !open.isEmpty {
                footer(count: open.count)
            }
        }
        .background(Color(nsColor: .controlBackgroundColor))
        .task(id: model.selectedID) {   // comments from the website arrive while this panel is open
            while !Task.isCancelled {
                await model.syncComments()
                try? await Task.sleep(for: .seconds(8))
            }
        }
        .onChange(of: resolved.isEmpty) { _, none in if none { tab = "open" } }
        .confirmationDialog("Delete all \(open.count) open comments?", isPresented: $confirmClear) {
            Button("Delete Comments", role: .destructive) { model.clearOpenComments() }
        }
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Image(systemName: "plus.bubble").font(.system(size: 26)).foregroundStyle(.tertiary)
            Text("Pin feedback on the design").font(.system(size: 13, weight: .semibold))
            Text("Click any element in the preview to pin a note.")
                .font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            if !model.commenting {
                Button { model.commenting = true } label: { Label("Add a comment", systemImage: "plus.bubble") }
                    .buttonStyle(.borderedProminent).tint(Color.commentColor).controlSize(.small)
                    .disabled(model.currentHTML == nil || model.isGeneratingHere)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
    }

    private func footer(count: Int) -> some View {
        VStack(spacing: 0) {
            Divider()
            let open = model.openComments
            if let id = model.focusedComment, let n = open.firstIndex(where: { $0.id == id }) {
                // A comment is selected: its own actions, and Apply sends only it.
                let editing = model.editingComment == id
                ViewThatFits(in: .horizontal) {
                    selectedBar(id: id, number: n + 1, editing: editing, labels: true)
                    selectedBar(id: id, number: n + 1, editing: editing, labels: false)
                }
                .padding(.horizontal, 14).frame(height: FooterBar.height)
            } else {
                HStack(spacing: 8) {
                    Button(role: .destructive) { confirmClear = true } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless).foregroundStyle(.secondary)
                        .help("Delete all")
                    Spacer()
                    Button { model.applyComments() } label: {
                        Label(count == 1 ? "Apply comment" : "Apply \(count) comments", systemImage: "sparkles")
                            .font(.system(size: 12.5, weight: .semibold))
                            .padding(.horizontal, 4)
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: [.command, .shift])
                    .disabled(model.isGenerating)
                    .help("Apply all comments (⇧⌘↩)")
                }
                .padding(.horizontal, 14).frame(height: FooterBar.height)
            }
        }
    }

    private func selectedBar(id: String, number: Int, editing: Bool, labels: Bool) -> some View {
        HStack(spacing: labels ? 12 : 8) {
            Button(role: .destructive) { model.deleteComment(id) } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless).foregroundStyle(.secondary)
                .help("Delete")
            footerButton("Show in design", "scope", labels) { model.focusComment(id) }
                .help("Show element")
            footerButton("Edit", "pencil", labels) { model.editingComment = editing ? nil : id }
                .disabled(model.live?.workingComments.contains(id) == true)
                .help(editing ? "Done" : "Edit")
            Spacer(minLength: 4)
            Button { model.applyComments([id]) } label: {
                Label(labels ? "Apply comment \(number)" : "Apply", systemImage: "sparkles")
                    .font(.system(size: 12.5, weight: .semibold))
                    .padding(.horizontal, 4)
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.return, modifiers: [.command, .shift])
            .disabled(model.isGenerating || editing)
            .help("Apply comment \(number) (⇧⌘↩)")
        }
        .frame(maxWidth: .infinity)   // Apply stays at the right edge in both sizes
    }

    private func footerButton(_ title: String, _ symbol: String, _ labels: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if labels { Label(title, systemImage: symbol).font(.system(size: 12)) } else { Image(systemName: symbol) }
        }
        .buttonStyle(.borderless).foregroundStyle(.secondary)
        .fixedSize()
    }
}

/// A resolved comment: a quiet, flat line (no card), with the version it was applied in.
struct ResolvedCommentRow: View {
    @Environment(AppModel.self) private var model
    let comment: DesignComment
    @State private var hover = false

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.tertiary)
                .frame(width: 16).padding(.top, 3)
            VStack(alignment: .leading, spacing: 3) {
                Text(comment.text)
                    .font(.system(size: 12.5)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                Text(meta).font(.system(size: 10.5)).foregroundStyle(.tertiary).lineLimit(1)
                // Actions appear under the comment while it's hovered.
                if hover {
                    HStack(spacing: 0) {
                        Button { model.reopenComment(comment.id) } label: {
                            Image(systemName: "arrow.uturn.backward").font(.system(size: 11)).frame(width: 22, height: 20)
                        }.help("Reopen")
                        Button { model.deleteComment(comment.id) } label: {
                            Image(systemName: "trash").font(.system(size: 11)).frame(width: 22, height: 20)
                        }.help("Delete")
                    }
                    .buttonStyle(.borderless).foregroundStyle(.secondary)
                    .padding(.leading, -4)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(hover ? 0.04 : 0)))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
    }

    private var meta: String {
        var parts = [comment.label]
        if let s = comment.slide { parts.append("Slide \(s + 1)") } else if let p = comment.page { parts.append(p) }
        if let v = comment.resolvedIn { parts.append("v\(v)") }
        return parts.joined(separator: " · ")
    }
}

struct CommentRow: View {
    @Environment(AppModel.self) private var model
    let comment: DesignComment
    let number: Int?          // nil = resolved
    @State private var hover = false
    @State private var draft = ""
    private var editing: Bool { model.editingComment == comment.id }
    @FocusState private var focused: Bool

    var body: some View {
        let active = model.focusedComment == comment.id
        let working = model.live?.workingComments.contains(comment.id) == true
        HStack(alignment: .top, spacing: 9) {
            ZStack {
                if let number {
                    Text("\(number)").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(UnevenRoundedRectangle(topLeadingRadius: 11, bottomLeadingRadius: 3, bottomTrailingRadius: 11, topTrailingRadius: 11)
                            .fill(Color.commentColor))
                } else {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 17)).foregroundStyle(.green.opacity(0.8))
                }
            }
            .frame(width: 22)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(comment.label).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                    if let where_ = location { Text("· \(where_)").font(.system(size: 10.5)).foregroundStyle(.tertiary).lineLimit(1) }
                    if let who = comment.author { Text("· \(who)").font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary).lineLimit(1) }
                }
                if editing {
                    TextField("Comment", text: $draft, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12.5))
                        .lineLimit(1...6)
                        .focused($focused)
                        .shiftReturnNewline()
                        .onSubmit(save)
                        .onExitCommand { model.editingComment = nil }
                    HStack {
                        Spacer()
                        Button("Cancel") { model.editingComment = nil }.controlSize(.small)
                        Button("Save", action: save).controlSize(.small).buttonStyle(.borderedProminent)
                    }
                } else {
                    // No text selection here: it would swallow the click that selects the comment.
                    Text(comment.text)
                        .font(.system(size: 12.5))
                        .foregroundStyle(number == nil ? .secondary : .primary)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(Array((comment.replies ?? []).enumerated()), id: \.offset) { _, r in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(r.author).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary)
                            Text(r.text).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.leading, 8)
                        .overlay(alignment: .leading) { Rectangle().fill(Color.primary.opacity(0.15)).frame(width: 2) }
                    }
                    if let v = comment.resolvedIn {
                        Text("Applied in version \(v)").font(.system(size: 10.5)).foregroundStyle(.tertiary)
                    }
                    if working {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.mini)
                            Text("Claude is working on this…").font(.system(size: 11)).foregroundStyle(Color.commentColor)
                        }
                        .transition(.opacity)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(active ? Color.commentColor.opacity(0.13) : Color.primary.opacity(hover ? 0.06 : 0.035)))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
            .strokeBorder(active && !working ? Color.commentColor.opacity(0.7) : .clear, lineWidth: 1.5))
        .overlay { if working { WorkingBorder(cornerRadius: 9) } }
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture { if number != nil && !editing && !working { model.toggleCommentSelection(comment.id) } }
        .motion(.easeOut(duration: 0.2), value: working)
        .onChange(of: editing) { _, on in if on { draft = comment.text; focused = true } }
    }

    private var location: String? {
        if let s = comment.slide { return "Slide \(s + 1)" }
        if let p = comment.page { return p }
        return nil
    }

    private func save() {
        model.editComment(comment.id, text: draft)
        model.editingComment = nil
    }
}

// MARK: - Native comment box

/// Compact popover for writing a comment: floats above the preview with an arrow at the clicked spot.
struct CommentComposer: View {
    @Environment(AppModel.self) private var model
    let draft: CommentDraft
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        let empty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Comment").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                Spacer()
                Button { model.closeCommentDraft() } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)) }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .help("Discard comment").accessibilityLabel("Discard comment")
            }
            TextField("Describe the issue or suggestion...", text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .lineLimit(3...8)
                .focused($focused)
                .shiftReturnNewline()
                .padding(.horizontal, 9).padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color(nsColor: .textBackgroundColor).opacity(0.5)))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(focused ? Color.commentColor : Color.primary.opacity(0.15)))
                .onSubmit { submit(send: false) }
            HStack(spacing: 6) {
                Spacer()
                ComposerButton(title: "Add comment", filled: false, enabled: !empty) { submit(send: false) }
                ComposerButton(title: "Send to Claude", icon: "sparkles", filled: true, enabled: !empty && !model.isGenerating) { submit(send: true) }
                    .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(12)
        .frame(width: 280)
        .onAppear { focused = true }
        .onExitCommand { model.closeCommentDraft() }
    }

    private func submit(send: Bool) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        model.closeCommentDraft()
        model.addComment(draft.selection, text: t, send: send)
    }
}

/// Clear, high-contrast buttons for the comment box (the system ones wash out on the popover's glass).
private struct ComposerButton: View {
    var title: String
    var icon: String? = nil
    var filled: Bool
    var enabled: Bool
    var action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let icon { Image(systemName: icon).font(.system(size: 10.5, weight: .semibold)) }
                Text(title).font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(filled ? Color.white : Color.primary)
            .padding(.horizontal, 10).frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(filled ? Color.commentColor.opacity(hover && enabled ? 0.9 : 1) : Color.primary.opacity(hover && enabled ? 0.12 : 0.08)))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(filled ? Color.clear : Color.primary.opacity(0.18)))
            .opacity(enabled ? 1 : 0.45)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { hover = $0 }
    }
}

/// A comment-coloured light that travels around the card while Claude works on that comment, with a soft pulse.
struct WorkingBorder: View {
    var cornerRadius: CGFloat
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            ZStack {
                shape.fill(Color.commentColor.opacity(0.06 + 0.05 * (0.5 + 0.5 * sin(t * 2.4))))
                shape.strokeBorder(
                    AngularGradient(colors: [Color.commentColor.opacity(0.15), Color.commentColor, Color.commentColor.opacity(0.15),
                                             Color.commentColor.opacity(0.15)],
                                    center: .center, angle: .degrees(t.truncatingRemainder(dividingBy: 1.8) / 1.8 * 360)),
                    lineWidth: 1.5)
            }
        }
        .allowsHitTesting(false)
    }
}
