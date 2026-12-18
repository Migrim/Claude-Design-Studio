import Foundation

// Live pointers: people with the same design open on one-auth.net show up in the preview with their name,
// and the web editor shows this app's pointer. Only for designs set to collaborate (same as comments).

/// In the preview: draws the others' pointers and reports this one's to the app.
let peerJS = #"""
(() => {
  if (window.__ldsPeerOn) return; window.__ldsPeerOn = true;
  const DELAY = 170;
  let layer = null, users = {}, running = false, buf = [], flushT = null;
  const post = (m) => { try { window.webkit.messageHandlers.ldsPeer.postMessage(m); } catch (e) {} };
  const ICONS = {
    comments: '<svg width="12" height="12" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="M21 12a8 8 0 0 1-11.6 7.1L4 20l1-4.8A8 8 0 1 1 21 12z"/><g fill="currentColor" stroke="none"><circle class="d1" cx="8.5" cy="12" r="1.5"/><circle class="d2" cx="12" cy="12" r="1.5"/><circle class="d3" cx="15.5" cy="12" r="1.5"/></g></svg>',
    edit: '<svg class="pen" width="12" height="12" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="M12 20h9M16.5 3.5a2.1 2.1 0 0 1 3 3L7 19l-4 1 1-4z"/></svg>',
    code: '<svg width="12" height="12" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="M16 18l6-6-6-6M8 6l-6 6 6 6"/></svg>' };
  let root = null;
  const ensure = () => {
    if (layer && layer.isConnected) return;
    layer = document.createElement('div');
    layer.setAttribute('data-lds-ui', '');
    layer.style.cssText = 'all:initial;position:absolute;left:0;top:0;width:0;height:0;pointer-events:none;z-index:2147483644';
    root = layer.attachShadow({ mode: 'open' });   // the design's own CSS can't reach in
    root.innerHTML = '<style>:host{all:initial}*{box-sizing:border-box;margin:0;padding:0}.c{position:absolute;left:0;top:0;will-change:transform;opacity:0;transition:opacity 240ms ease;font:600 11px/1 -apple-system,system-ui,sans-serif}.c.on{opacity:1}svg{display:block;filter:drop-shadow(0 1px 2px rgba(0,0,0,.35))}.t{position:absolute;left:13px;top:18px;display:flex;align-items:center;gap:6px;height:22px;padding:0 10px 0 2px;border-radius:11px;white-space:nowrap;color:#fff;box-shadow:0 1px 5px rgba(0,0,0,.3)}.a{flex:none;display:flex;align-items:center;justify-content:center;width:18px;height:18px;border-radius:50%;background:rgba(255,255,255,.28) center/cover;font-size:9px}.n{font-weight:600}.m{display:flex;align-items:center;opacity:.9}.m:empty{display:none}.m svg{display:block;animation:ipop 320ms cubic-bezier(.2,.8,.2,1) both}@keyframes ipop{from{opacity:0;transform:scale(.4) rotate(-12deg)}}@keyframes blink{0%,60%,100%{opacity:.3}30%{opacity:1}}.d1,.d2,.d3{animation:blink 1.3s ease-in-out infinite}.d2{animation-delay:.18s}.d3{animation-delay:.36s}@keyframes wig{0%,100%{transform:rotate(0)}30%{transform:rotate(-14deg)}65%{transform:rotate(8deg)}}.pen{transform-origin:20% 80%;animation:ipop 320ms cubic-bezier(.2,.8,.2,1) both,wig 1.6s ease-in-out .4s infinite}</style>';
    document.documentElement.appendChild(layer); users = {};
  };
  const make = (color) => {
    const d = document.createElement('div');
    d.className = 'c';
    d.innerHTML = '<svg width="18" height="20" viewBox="0 0 18 20"><path d="M1 1l6.5 17 2.3-7 7-2.3z" fill="COLOR" stroke="#fff" stroke-width="1.4" stroke-linejoin="round"/></svg><div class="t" style="background:COLOR"><span class="a"></span><span class="n"></span><span class="m"></span></div>'.replace(/COLOR/g, color);
    root.appendChild(d); void d.offsetWidth; d.classList.add('on'); return d;
  };
  const step = () => {
    const now = performance.now(); let any = false;
    Object.keys(users).forEach((k) => {
      const u = users[k], q = u.q;
      while (q.length > 1 && q[1].t <= now) q.shift();
      const a = q[0], b = q[1];
      if (a && now >= a.t) {
        if (b) { const f = (now - a.t) / (b.t - a.t); u.x = a.x + (b.x - a.x) * f; u.y = a.y + (b.y - a.y) * f; any = true; }
        else { u.x = a.x; u.y = a.y; }
      } else if (a) any = true;
      u.el.style.transform = 'translate(' + u.x.toFixed(1) + 'px,' + u.y.toFixed(1) + 'px)';
    });
    running = any;
    if (any) requestAnimationFrame(step);
  };
  window.__ldsCursors = (list) => {
    ensure();
    const seen = {}, now = performance.now();
    (list || []).forEach((c) => {
      const key = c.name + '|' + c.hue, color = 'hsl(' + c.hue + ',75%,48%)';
      seen[key] = 1;
      let u = users[key];
      if (!u) u = users[key] = { el: make(color), q: [], seq: null, x: c.x, y: c.y };
      const ini = (String(c.name).trim().split(/\s+/).map((w) => w[0]).join('').slice(0, 2) || '?').toUpperCase();
      const ic = u.el.querySelector('.a');
      ic.textContent = c.pic ? '' : ini;
      ic.style.backgroundImage = c.pic ? 'url(' + JSON.stringify(c.pic) + ')' : 'none';
      u.el.querySelector('.n').textContent = c.name;
      if (u.act !== c.act) { u.act = c.act; u.el.querySelector('.m').innerHTML = ICONS[c.act] || ''; }
      const has = c.pts && c.pts.length, pts = has ? c.pts : [[0, c.x, c.y]], seq = has ? c.seq : c.x + ',' + c.y;
      if (seq !== u.seq) {
        if (u.seq === null) { u.x = pts[0][1]; u.y = pts[0][2]; }
        u.seq = seq;
        pts.forEach((p) => {
          let t = now + DELAY + p[0]; const last = u.q[u.q.length - 1];
          if (last && t <= last.t) t = last.t + 1;
          u.q.push({ t: t, x: p[1], y: p[2] });
        });
      }
    });
    Object.keys(users).forEach((k) => {   // leaving: fade out, then remove
      if (seen[k]) return;
      const el = users[k].el; el.classList.remove('on'); delete users[k];
      setTimeout(() => el.remove(), 300);
    });
    if (!running) { running = true; requestAnimationFrame(step); }
  };
  const flush = () => {
    flushT = null; const now = performance.now();
    post({ pts: buf.map((p) => [Math.round(p[0] - now), Math.round(p[1]), Math.round(p[2])]) }); buf = [];
  };
  addEventListener('mousemove', (e) => {
    const t = performance.now(), last = buf[buf.length - 1];
    if (last && t - last[0] < 16) { last[0] = t; last[1] = e.pageX; last[2] = e.pageY; } else buf.push([t, e.pageX, e.pageY]);
    if (!flushT) flushT = setTimeout(flush, 90);
  }, true);
  document.addEventListener('mouseout', (e) => { if (!e.relatedTarget) { if (flushT) { clearTimeout(flushT); flush(); } post({ off: true }); } });
})();
"""#

/// The pointer in the preview, set by the web view and read by the sync loop. Points keep their own timing.
enum LocalPointer {
    nonisolated(unsafe) static var x = 0.0, y = 0.0, at = Date.distantPast
    nonisolated(unsafe) static var pending: [(t: Date, x: Double, y: Double)] = []
    static func set(_ d: [String: Any]) {
        if d["off"] as? Bool == true { at = .distantPast; pending = []; return }
        let now = Date()
        for p in d["pts"] as? [[Any]] ?? [] {
            guard p.count == 3, let o = (p[0] as? NSNumber)?.doubleValue, let nx = (p[1] as? NSNumber)?.doubleValue, let ny = (p[2] as? NSNumber)?.doubleValue else { continue }
            pending.append((now.addingTimeInterval(o / 1000), nx, ny)); x = nx; y = ny; at = now
        }
        if pending.count > 40 { pending.removeFirst(pending.count - 40) }
    }
    /// The path since the last call, as [ms before now, x, y].
    static func takePath() -> [[Double]] {
        let now = Date(); defer { pending = [] }
        return pending.map { [($0.t.timeIntervalSince(now) * 1000).rounded(), $0.x, $0.y] }
    }
}

extension AppModel {
    private static let actions = ["comments": "comments", "edit": "edit", "code": "code"]

    /// Runs while a design is open: reports this app's presence and pointer, draws everybody else's.
    func runPeers() async {
        var others = 0, lastPresence = Date.distantPast, shown = false
        while !Task.isCancelled {
            guard commentsOnline, let pid = selectedID, let v = currentVersion, !showCode else {
                if shown { runInPreview("window.__ldsCursors&&window.__ldsCursors([])"); shown = false }
                try? await Task.sleep(for: .seconds(2)); continue
            }
            let page = pageKey(v), mode = commenting ? "comments" : leftPanel == .files ? "code" : (leftPanel == .edit && editSelection != nil) ? "edit" : ""
            if Date().timeIntervalSince(lastPresence) > 3 {
                lastPresence = Date()
                let body = try? JSONSerialization.data(withJSONObject: ["page": page, "mode": mode])
                if let r = try? await SyncAPI.send("POST", "api/v1/sync/projects/\(pid)/presence", body: body, headers: ["Content-Type": "application/json"]), r.ok {
                    others = (r.json["others"] as? [[String: Any]])?.count ?? 0
                }
            }
            if others == 0 {
                if shown { runInPreview("window.__ldsCursors&&window.__ldsCursors([])"); shown = false }
                try? await Task.sleep(for: .milliseconds(700)); continue
            }
            var send: [String: Any] = ["off": true]
            if Date().timeIntervalSince(LocalPointer.at) < 2.5 {
                send = ["page": page, "x": LocalPointer.x, "y": LocalPointer.y, "mode": mode]
                let path = LocalPointer.takePath()
                if !path.isEmpty { send["pts"] = path }
            }
            let data = try? JSONSerialization.data(withJSONObject: send)
            if let r = try? await SyncAPI.send("POST", "api/v1/sync/projects/\(pid)/cursor", body: data, headers: ["Content-Type": "application/json"]), r.ok,
               let list = r.json["others"] as? [[String: Any]] {
                let here = list.filter { ($0["page"] as? String) == page }.map { c -> [String: Any] in
                    ["name": c["name"] ?? "", "hue": c["hue"] ?? 0, "x": c["x"] ?? 0, "y": c["y"] ?? 0, "pts": c["pts"] ?? [], "seq": c["seq"] ?? 0,
                     "pic": (c["pic"] as? String).map { OneAuthConfig.baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + $0 } ?? "",
                     "act": Self.actions[c["mode"] as? String ?? ""] ?? ""]
                }
                if let js = try? JSONSerialization.data(withJSONObject: here), let s = String(data: js, encoding: .utf8) {
                    runInPreview("window.__ldsCursors&&window.__ldsCursors(\(s))"); shown = true
                }
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }
}
