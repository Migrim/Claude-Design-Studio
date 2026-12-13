import SwiftUI

// MARK: - Motion runtime

/// A motion design is one HTML document with a `<section class="stage">` (1920×1080 by default) animated with CSS
/// keyframes or the Web Animations API. The app (and exported HTML) adds a small player: it scales the stage to fit
/// and plays, scrubs, loops and slows every animation by setting their time, so any moment can be shown.
enum Motion {
    enum Mode {
        /// `native`: the app draws the controls (a bar under the canvas); otherwise the page shows its own small player.
        case player(native: Bool)
        /// One frame, no controls: `fraction` of the duration, or `seconds` when given (thumbnails, screenshots).
        case still(fraction: Double, seconds: Double?)
    }

    private static let css = #"""
    html,body{margin:0!important;padding:0!important;width:100%!important;height:100%!important;overflow:hidden!important;background:#0e0e10!important}
    .stage{position:fixed!important;left:50%!important;top:calc((100% - var(--ds-bar,0px)) / 2)!important;width:var(--ds-w,1920px)!important;height:var(--ds-h,1080px)!important;min-height:0!important;max-width:none!important;margin:0!important;box-sizing:border-box!important;overflow:hidden!important;transform:translate(-50%,-50%) scale(var(--ds-scale,1))!important;transform-origin:center center!important}
    html:has(.stage[data-transparent]){background:repeating-conic-gradient(#8e8e93 0 25%,#a6a6ab 0 50%) 0 0/24px 24px!important}
    html:has(.stage[data-transparent]) body{background:transparent!important}
    html[data-ds-out][data-ds-out][data-ds-out=alpha],html[data-ds-out][data-ds-out][data-ds-out=alpha] body,html[data-ds-out=alpha] .stage{background:transparent!important}
    html[data-ds-out=alpha] [data-background]{visibility:hidden!important}
    """#

    private static let js = #"""
    (() => {
      if (window.__dsMotion) return;
      const me = document.currentScript;
      const still = !!(me && me.dataset.mode === 'still');
      const frac = parseFloat(me && me.dataset.frac), secs = parseFloat(me && me.dataset.sec);
      const native = !!(me && me.dataset.ui === 'native');
      const BAR = native ? 0 : 64;
      const PLAY = '<svg viewBox="0 0 24 24" width="20" height="20" fill="currentColor"><path d="M8 5.5v13a1 1 0 0 0 1.5.86l10.6-6.5a1 1 0 0 0 0-1.72L9.5 4.64A1 1 0 0 0 8 5.5z"/></svg>';
      const PAUSE = '<svg viewBox="0 0 24 24" width="20" height="20" fill="currentColor"><rect x="6.2" y="4.8" width="4.2" height="14.4" rx="1.5"/><rect x="13.6" y="4.8" width="4.2" height="14.4" rx="1.5"/></svg>';
      const LOOP = '<svg viewBox="0 0 24 24" width="17" height="17" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M17 2l4 4-4 4"/><path d="M3 11V9a3 3 0 0 1 3-3h15"/><path d="M7 22l-4-4 4-4"/><path d="M21 13v2a3 3 0 0 1-3 3H3"/></svg>';
      let W = 1920, H = 1080, DUR = 8, t = 0, playing = !still, loop = true, speed = 1, last = 0, dirty = true, drag = false, resume = false;
      let host = null, root = null, ui = {}, lastReport = 0;
      const tracked = new Set();
      const isTransition = (a) => typeof CSSTransition !== 'undefined' && a instanceof CSSTransition;
      const anims = () => {
        for (const a of document.getAnimations()) if (!isTransition(a)) tracked.add(a);
        return [...tracked];
      };
      const stage = () => {
        let s = document.querySelector('.stage');
        if (!s) {
          s = [...document.body.children].find(e => !/^(SCRIPT|STYLE|LINK|META|TEMPLATE)$/.test(e.tagName) && !e.hasAttribute('data-lds-ui'));
          if (s) s.classList.add('stage');
        }
        return s;
      };
      const duration = () => {
        const s = stage(), d = parseFloat(s && s.dataset.duration);
        if (d > 0) return d;
        let m = 0;
        for (const a of anims()) { const e = a.effect && a.effect.getComputedTiming().endTime; if (isFinite(e)) m = Math.max(m, e); }
        return m > 0 ? m / 1000 : 8;
      };
      const fmt = (x) => { const m = Math.floor(x / 60), s = x - m * 60; return m + ':' + (s < 10 ? '0' : '') + s.toFixed(1); };
      const post = (m) => { try { window.webkit.messageHandlers.ldsMotion.postMessage(m); } catch (e) {} };
      const report = (extra) => post(Object.assign({ t, duration: DUR, playing, loop, speed }, extra || {}));
      const apply = () => {
        for (const a of anims()) {
          try { if (a.playState !== 'paused') a.pause(); a.currentTime = t * 1000; } catch (e) {}
        }
        if (typeof window.motionSeek === 'function') { try { window.motionSeek(t); } catch (e) {} }
        dirty = false;
        paint();
      };
      const paint = () => {
        if (!root) return;
        if (!drag) ui.s.value = Math.round(t / DUR * 1000);
        ui.s.parentNode.style.setProperty('--p', (t / DUR * 100) + '%');
        ui.a.textContent = fmt(t); ui.t.textContent = fmt(DUR);
        if (ui.ps !== playing) { ui.ps = playing; ui.p.innerHTML = playing ? PAUSE : PLAY; }
        ui.l.classList.toggle('on', loop);
        ui.v.textContent = (speed === 0.5 ? '0.5' : speed) + '×';
      };
      const seek = (x) => { t = Math.max(0, Math.min(DUR, +x || 0)); dirty = true; apply(); report(); };
      const toggle = () => {
        if (!playing && !loop && t >= DUR) t = 0;
        playing = !playing; last = 0; paint(); report();
      };
      const setLoop = (b) => { loop = !!b; paint(); report(); };
      const setSpeed = (x) => { speed = +x > 0 ? +x : 1; paint(); report(); };
      const fit = () => {
        const r = document.documentElement.style, bar = still ? 0 : BAR;
        r.setProperty('--ds-bar', bar + 'px');
        r.setProperty('--ds-scale', Math.max(0.05, Math.min(innerWidth / W, (innerHeight - bar) / H)));
      };
      const build = () => {
        host = document.createElement('div'); host.setAttribute('data-lds-ui', '');
        host.style.cssText = 'position:fixed;left:0;right:0;bottom:0;height:' + BAR + 'px;z-index:2147483647;pointer-events:none';
        root = host.attachShadow({ mode: 'open' });
        root.innerHTML = `<style>
          *{box-sizing:border-box}
          .b{pointer-events:auto;position:absolute;left:50%;bottom:12px;transform:translateX(-50%);width:min(720px,calc(100% - 28px));height:42px;display:flex;align-items:center;gap:6px;padding:0 8px;border-radius:21px;
             background:rgba(44,44,48,.62);-webkit-backdrop-filter:blur(28px) saturate(180%);backdrop-filter:blur(28px) saturate(180%);
             box-shadow:0 0 0 .5px rgba(255,255,255,.16) inset,0 10px 30px rgba(0,0,0,.35);
             color:#fff;font:500 11.5px/1 -apple-system,BlinkMacSystemFont,system-ui,sans-serif;user-select:none;-webkit-user-select:none}
          button{all:unset;cursor:default;display:inline-flex;align-items:center;justify-content:center;height:30px;min-width:30px;padding:0 6px;border-radius:15px;color:rgba(255,255,255,.88);transition:background .15s,color .15s,transform .1s}
          button:hover{background:rgba(255,255,255,.14);color:#fff}
          button:active{background:rgba(255,255,255,.22);transform:scale(.94)}
          button.on{color:#0a84ff}
          .p{width:34px;color:#fff}
          .v{font-weight:600;font-variant-numeric:tabular-nums;min-width:38px}
          .a,.t{font-variant-numeric:tabular-nums;color:rgba(255,255,255,.62);min-width:34px}
          .a{text-align:right}
          .r{position:relative;flex:1;height:18px;margin:0 10px;--p:0%}
          .r i{position:absolute;top:50%;pointer-events:none}
          .tr{left:0;right:0;height:4px;margin-top:-2px;border-radius:2px;background:linear-gradient(to right,#fff var(--p),rgba(255,255,255,.26) var(--p))}
          .kn{left:var(--p);width:12px;height:12px;margin:-6px 0 0 -6px;border-radius:50%;background:#fff;box-shadow:0 1px 4px rgba(0,0,0,.45);transition:transform .12s}
          .r:hover .kn,.r:active .kn{transform:scale(1.25)}
          input{position:absolute;left:-6px;top:0;width:calc(100% + 12px);height:100%;margin:0;opacity:0;cursor:pointer}
          input:focus-visible~.kn{box-shadow:0 0 0 3px #0a84ff}
        </style><div class="b"><button class="p" title="Play / pause (Space)"></button><span class="a"></span><span class="r"><input class="s" type="range" min="0" max="1000" step="1" value="0" aria-label="Time"><i class="tr"></i><i class="kn"></i></span><span class="t"></span><button class="l" title="Loop (L)">${LOOP}</button><button class="v" title="Speed (S)"></button></div>`;
        document.documentElement.appendChild(host);
        ui = { p: root.querySelector('.p'), s: root.querySelector('.s'), a: root.querySelector('.a'), t: root.querySelector('.t'), l: root.querySelector('.l'), v: root.querySelector('.v') };
        ui.p.onclick = toggle;
        ui.l.onclick = () => setLoop(!loop);
        ui.v.onclick = () => setSpeed(speed === 1 ? 0.5 : speed === 0.5 ? 2 : 1);
        ui.s.addEventListener('pointerdown', () => { drag = true; resume = playing; playing = false; });
        ui.s.addEventListener('input', () => seek(ui.s.value / 1000 * DUR));
        const up = () => { if (!drag) return; drag = false; playing = resume; last = 0; paint(); };
        ui.s.addEventListener('pointerup', up); ui.s.addEventListener('pointercancel', up);
      };
      const tick = (now) => {
        requestAnimationFrame(tick);
        const dt = last ? Math.min(0.1, (now - last) / 1000) : 0; last = now;
        if (playing) {
          t += dt * speed;
          if (t >= DUR) { if (loop) t = t % DUR; else { t = DUR; playing = false; } }
          apply();
          if (now - lastReport > 66) { lastReport = now; report(); }
        } else if (dirty) apply();
      };
      const showStill = () => { t = Math.max(0, Math.min(DUR, isFinite(secs) ? secs : (isFinite(frac) ? frac : 0.5) * DUR)); apply(); };
      const ready = () => {
        const s = stage(); if (!s) return;
        W = parseInt(s.dataset.width) || 1920; H = parseInt(s.dataset.height) || 1080;
        document.documentElement.style.setProperty('--ds-w', W + 'px');
        document.documentElement.style.setProperty('--ds-h', H + 'px');
        DUR = duration(); fit(); anims();
        if (still) { showStill(); if (document.fonts && document.fonts.ready) document.fonts.ready.then(showStill); return; }
        if (!native) build();
        apply(); requestAnimationFrame(tick);
        report({ ready: true, width: W, height: H });
      };
      window.__dsMotion = { seek, toggle, setLoop, setSpeed, time: () => t, duration: () => DUR };
      addEventListener('resize', fit);
      addEventListener('load', () => { if (!stage()) return; DUR = duration(); fit(); anims(); if (still) showStill(); else { dirty = true; paint(); } });
      if (!still) addEventListener('keydown', (e) => {
        const el = e.composedPath ? e.composedPath()[0] : e.target;
        if (el && (el.isContentEditable || el.tagName === 'TEXTAREA' || (el.tagName === 'INPUT' && el.type !== 'range'))) return;
        if (e.metaKey || e.ctrlKey || e.altKey) return;
        const k = e.key; let ok = true;
        if (k === ' ' || k === 'k') toggle();
        else if (k === 'ArrowRight') seek(t + (e.shiftKey ? 1 : 0.1));
        else if (k === 'ArrowLeft') seek(t - (e.shiftKey ? 1 : 0.1));
        else if (k === 'Home') seek(0);
        else if (k === 'End') seek(DUR);
        else if (k === 'l' || k === 'L') setLoop(!loop);
        else if (k === 's' || k === 'S') setSpeed(speed === 1 ? 0.5 : speed === 0.5 ? 2 : 1);
        else ok = false;
        if (ok) e.preventDefault();
      }, true);
      if (document.readyState === 'loading') addEventListener('DOMContentLoaded', ready); else ready();
    })();
    """#

    /// The stage asks for no background (`data-transparent`): the player shows a checkerboard, exports keep the alpha.
    static func isTransparent(_ html: String) -> Bool {
        html.range(of: #"<section\b[^>]*\sdata-transparent\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Run in an export renderer: with alpha, the checkerboard and every background go; without, a transparent design
    /// gets the player's dark backdrop instead of the checkerboard.
    static func outputJS(transparent: Bool) -> String {
        transparent ? "(document.documentElement.setAttribute('data-ds-out', 'alpha'), 1)"
            : "(document.querySelector('.stage[data-transparent]') && document.documentElement.style.setProperty('background', '#0e0e10', 'important'), 1)"
    }

    /// The stage's size (data-width × data-height; 1920×1080 when not given).
    static func stageSize(of html: String) -> CGSize {
        func num(_ attr: String) -> CGFloat? {
            guard let r = html.range(of: #"data-\#(attr)\s*=\s*["']?(\d+)"#, options: .regularExpression) else { return nil }
            return Double(html[r].filter(\.isNumber)).map { CGFloat($0) }
        }
        let w = num("width") ?? 1920, h = num("height") ?? 1080
        return CGSize(width: max(w, 1), height: max(h, 1))
    }

    /// The design with the player added (inserted right after the doctype, so it also works while the document is
    /// still being streamed and isn't closed yet).
    static func wrap(_ html: String, mode: Mode = .player(native: true)) -> String {
        var attrs = "data-mode=\"player\""
        if case let .player(native) = mode, native { attrs += " data-ui=\"native\"" }
        if case let .still(fraction, seconds) = mode {
            attrs = "data-mode=\"still\" data-frac=\"\(fraction)\"" + (seconds.map { " data-sec=\"\($0)\"" } ?? "")
        }
        let block = "<style data-ds-motion>\(css)</style><script data-ds-motion \(attrs)>\(js)</script>"
        if let r = html.range(of: #"<!doctype[^>]*>"#, options: [.regularExpression, .caseInsensitive]) {
            var out = html
            out.insert(contentsOf: "\n" + block, at: r.upperBound)
            return out
        }
        return "<!doctype html>\n" + block + html
    }

    /// The design system prompt section for motion designs.
    static let prompt = """
    ## This design is a MOTION design
    It is a short animated composition (title sequence, logo reveal, kinetic type, animated social post, explainer, product teaser, loader), not a website. These rules override the responsive, multi-page and interactivity guidance above.
    - The design is ONE file, index.html. Put exactly one <section class="stage" data-title="Short title" data-width="1920" data-height="1080" data-duration="8"> directly inside <body>; nothing else visible goes in <body>.
    - Canvas: 1920×1080 (16:9) by default; use 1080×1920 for vertical stories/reels and 1080×1080 for square posts when the user asks, and set data-width / data-height to match. Everything inside is sized in px; no vw/vh units, media queries or scrolling. Keep important content ≥ 90px from the edges.
    - data-duration is the length in seconds (default 6–10). Plan the timeline as 3–5 beats with a hold of at least 1s on the final frame. When the user asks for a loop, make the last frame lead seamlessly back into the first.
    - The app wraps the stage in a player (play/pause, scrubber, loop, speed) and scales it to fit. Do NOT write controls, a timeline UI, scaling, restart or loop logic.
    - Animate ONLY with CSS @keyframes or the Web Animations API (`el.animate(...)` called right at load). The player scrubs by setting the time of every such animation, so: give each animation a finite duration, `animation-fill-mode: both`, and place it on the timeline with `animation-delay` measured from 0s. Infinite iterations only for ambient loops (spin, pulse, float) whose period divides data-duration evenly.
    - Never drive motion with setTimeout, setInterval, requestAnimationFrame, Date.now, CSS transitions or hover states: they would not follow the player. If you need GSAP (from a CDN), build ONE paused master timeline `const tl = gsap.timeline({ paused: true })` and add `window.motionSeek = (t) => tl.time(t)`; nothing else may run on its own.
    - Craft: stagger related elements by 60–120ms; entrances ease out (cubic-bezier(.2,.7,.2,1)), exits ease in; use overshoot and anticipation sparingly; animate transform and opacity (not width, height, top or left); one focal point at a time; a clear first impression at frame 0 and a clean poster frame at the end.
    - Type for video: headlines 96–220px, supporting text ≥ 44px, at most about 12 words on screen at once. Strong contrast, one dominant idea per beat.
    - Transparent background (GIF stickers, overlays, lower thirds, animated logos, emotes; whenever the user asks for it): add data-transparent to the stage, give html, body and the stage no background and add no full-frame backdrop. The app then shows a grey checkerboard that stands for "transparent" (never draw one yourself) and exports GIF, animated PNG or ProRes with alpha. GIF pixels are either opaque or clear, so for GIF avoid soft shadows, glows, blurs and fades to nothing. Make the artwork readable on both light and dark surfaces, size the canvas to it (for example 600×600) and loop seamlessly. In a design that does have a background, put it on the stage or on a layer marked data-background, so it can be left out on export.
    - No audio, no interactive UI, no navigation. "This frame" / "at 3 seconds" means that moment on the timeline.
    """
}

// MARK: - Controls

/// The motion player's controls under the canvas, styled like the deck filmstrip: play, restart, time, scrubber, loop, speed.
struct MotionBar: View {
    @Environment(AppModel.self) private var model
    @State private var resume = false

    private static func fmt(_ t: Double) -> String {
        let m = Int(t) / 60, s = t - Double(m * 60)
        return String(format: "%d:%04.1f", m, s)
    }

    var body: some View {
        let m = model.motion
        // Redrawn every frame while playing: the time is carried forward between the page's reports, so it doesn't step.
        TimelineView(.animation(paused: !m.playing || model.motionDragging)) { ctx in
        let now = model.motionDisplayTime(at: ctx.date)
        HStack(spacing: 10) {
            Button { model.motionToggle() } label: {
                Image(systemName: m.playing ? "pause.fill" : "play.fill").frame(width: 18)
            }
            .buttonStyle(.borderless)
            .help(m.playing ? "Pause (Space)" : "Play (Space)")
            Button { model.motionSeek(0) } label: { Image(systemName: "backward.end.fill") }
                .buttonStyle(.borderless)
                .help("Back to the start (Home)").accessibilityLabel("Back to the start")

            Text(Self.fmt(now)).font(.system(size: 12, weight: .semibold).monospacedDigit())
                .frame(minWidth: 40, alignment: .trailing)
            Slider(value: Binding(get: { now }, set: { model.motionSeek($0) }), in: 0...max(m.duration, 0.1)) { editing in
                if editing {
                    model.motionDragging = true
                    resume = model.motion.playing
                    if resume { model.motionToggle() }
                } else {
                    model.motionDragging = false
                    if resume { model.motionToggle() }
                }
            }
            .controlSize(.small)
            .tint(Color.appAccent)
            Text(Self.fmt(m.duration)).font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
                .frame(minWidth: 40, alignment: .leading)

            Button { model.motionSetLoop(!m.loop) } label: { Image(systemName: "repeat") }
                .buttonStyle(.borderless)
                .foregroundStyle(m.loop ? Color.appAccent : Color.secondary)
                .help(m.loop ? "Loop on (L)" : "Loop off (L)").accessibilityLabel(m.loop ? "Loop on" : "Loop off")
            Menu {
                Picker("Speed", selection: Binding(get: { m.speed }, set: { model.motionSetSpeed($0) })) {
                    Text("0.5×").tag(0.5); Text("1×").tag(1.0); Text("2×").tag(2.0)
                }
                .pickerStyle(.inline)
            } label: {
                Text(m.speed == 1 ? "1×" : m.speed == 0.5 ? "0.5×" : "\(Int(m.speed))×")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("Playback speed (S)")
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        }
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}
