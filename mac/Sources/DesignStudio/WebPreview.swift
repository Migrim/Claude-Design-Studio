import SwiftUI
import WebKit

private let inspectorJS = """
(() => {
  if (window.__lds) return;
  let on = false, box, lbl;
  const sel = (el) => {
    if (el.id) return '#' + CSS.escape(el.id);
    const parts = [];
    while (el && el.nodeType === 1 && el !== document.body) {
      let s = el.tagName.toLowerCase();
      const c = [...el.classList].slice(0, 2);
      if (c.length) s += '.' + c.map(CSS.escape).join('.');
      const sib = el.parentElement ? [...el.parentElement.children].filter(x => x.tagName === el.tagName) : [];
      if (sib.length > 1) s += ':nth-of-type(' + (sib.indexOf(el) + 1) + ')';
      parts.unshift(s); el = el.parentElement;
    }
    return parts.join(' > ') || 'body';
  };
  const mk = () => {
    box = document.createElement('div');
    box.style.cssText = 'position:fixed;pointer-events:none;z-index:2147483647;border:1.5px solid #0a84ff;background:rgba(10,132,255,.07);border-radius:4px;transition:all .08s ease-out';
    lbl = document.createElement('div');
    lbl.style.cssText = 'position:fixed;pointer-events:none;z-index:2147483647;background:#0a84ff;color:#fff;font:600 11px/1 -apple-system,system-ui;padding:4px 7px;border-radius:5px;box-shadow:0 2px 8px rgba(0,0,0,.15)';
    document.documentElement.append(box, lbl);
  };
  // Rendered size, position and the computed styles that matter for editing the element.
  const describe = (el) => {
    const r = el.getBoundingClientRect(), cs = getComputedStyle(el), vw = innerWidth;
    const px = (v) => Math.round(v);
    const skip = { 'background-color': 'rgba(0, 0, 0, 0)', 'background-image': 'none', 'border-radius': '0px', 'box-shadow': 'none',
      'opacity': '1', 'transform': 'none', 'gap': 'normal', 'letter-spacing': 'normal', 'text-transform': 'none', 'max-width': 'none',
      'margin': '0px', 'padding': '0px', 'border': '0px none', 'position': 'static', 'z-index': 'auto', 'overflow': 'visible',
      'flex-direction': 'row', 'justify-content': 'normal', 'align-items': 'normal', 'grid-template-columns': 'none', 'text-align': 'start' };
    const props = ['display', 'position', 'width', 'max-width', 'margin', 'padding', 'gap', 'flex-direction', 'justify-content', 'align-items',
      'grid-template-columns', 'font-family', 'font-size', 'font-weight', 'line-height', 'letter-spacing', 'text-transform', 'text-align',
      'color', 'background-color', 'background-image', 'border', 'border-radius', 'box-shadow', 'opacity', 'transform', 'overflow', 'z-index'];
    const lines = [`rendered size: ${px(r.width)}×${px(r.height)}px at x=${px(r.left + scrollX)}, y=${px(r.top + scrollY)} (viewport ${vw}×${innerHeight}px)`];
    for (const p of props) {
      let v = cs.getPropertyValue(p);
      if (p === 'border') v = cs.borderTopWidth + ' ' + cs.borderTopStyle + (cs.borderTopStyle !== 'none' ? ' ' + cs.borderTopColor : '');
      if (p === 'margin' || p === 'padding') v = [cs[p + 'Top'], cs[p + 'Right'], cs[p + 'Bottom'], cs[p + 'Left']].join(' ').replace(/^(\\S+) \\1 \\1 \\1$/, '$1').replace(/^(\\S+) (\\S+) \\1 \\2$/, '$1 $2');
      if (!v || skip[p] === v) continue;
      v = v.replace(/(\\d+\\.\\d+)px/g, (m, n) => Math.round(parseFloat(n)) + 'px');
      if (p === 'font-family') v = v.split(',').slice(0, 2).join(',');
      if (p === 'background-image' && v.length > 160) v = v.slice(0, 160) + '…';
      lines.push(`${p}: ${v}`);
    }
    const par = el.parentElement;
    if (par && par !== document.documentElement) {
      const ps = getComputedStyle(par);
      let pl = `parent <${par.tagName.toLowerCase()}${par.classList[0] ? '.' + par.classList[0] : ''}>: display ${ps.display}`;
      if (ps.display.includes('flex')) pl += `, ${ps.flexDirection}, gap ${ps.gap}, justify ${ps.justifyContent}, align ${ps.alignItems}`;
      if (ps.display.includes('grid')) pl += `, columns ${ps.gridTemplateColumns.slice(0, 80)}, gap ${ps.gap}`;
      pl += `, ${px(par.getBoundingClientRect().width)}px wide`;
      lines.push(pl);
    }
    return lines.join('\\n');
  };
  const hide = () => { if (box) { box.style.display = 'none'; lbl.style.display = 'none'; } };
  // Hover marks are never drawn around the page itself, and go when the pointer leaves the preview.
  const whole = (el) => {
    if (el === document.body || el === document.documentElement) return true;
    const r = el.getBoundingClientRect();
    return r.width >= innerWidth * 0.98 && r.height >= innerHeight * 0.98;
  };
  window.__ldsWhole = whole;
  addEventListener('ldsleave', hide);
  // keep: Edit mode, where picking stays on and double-clicking text edits it in place.
  let keep = false;
  window.__lds = (v, k) => { on = v; keep = !!k; document.documentElement.style.cursor = v && !keep ? 'crosshair' : ''; if (!v) hide(); };
  const STY = ['font-family', 'font-size', 'font-weight', 'line-height', 'letter-spacing', 'color', 'background-color', 'text-align',
    'padding-top', 'padding-right', 'padding-bottom', 'padding-left', 'margin-top', 'margin-right', 'margin-bottom', 'margin-left',
    'border-top-left-radius', 'border-top-width', 'border-top-style', 'border-top-color', 'box-shadow', 'opacity', 'width', 'height', 'gap', 'display',
    'font-style', 'text-transform', 'text-decoration-line', 'text-shadow', 'background-image',
    'position', 'top', 'right', 'bottom', 'left', 'z-index', 'overflow', 'flex-direction', 'flex-wrap', 'justify-content', 'align-items',
    'grid-template-columns', 'min-width', 'max-width', 'min-height', 'max-height', 'filter', 'backdrop-filter', 'rotate', 'scale',
    'mix-blend-mode', 'cursor', 'transition'];
  const info = (el) => {
    const cs = getComputedStyle(el), styles = {};
    for (const p of STY) styles[p] = cs.getPropertyValue(p);
    let h = el.outerHTML; if (h.length > 6000) h = h.slice(0, 6000) + '\\n<!-- truncated -->';
    const par = el.parentElement;
    return { selector: sel(el), html: h, tag: el.tagName.toLowerCase(), context: describe(el), styles,
      inner: el.innerHTML.length < 20000 ? el.innerHTML : '', leaf: el.children.length === 0 && el.textContent.trim().length > 0,
      parent: par && par !== document.body && par !== document.documentElement ? sel(par) : '',
      label: el.tagName.toLowerCase() + (el.classList[0] ? '.' + el.classList[0] : ''), similar: similar(el),
      place: { at: [...document.getElementsByTagName(el.tagName)].filter(n => !n.closest('[data-lds-ui]')).indexOf(el), cls: el.getAttribute('class') || '', id: el.id || '' } };
  };
  // "All .card (3)": the element's classes, or its tag when it has none, that match other elements too.
  const similar = (el) => {
    const names = el.classList.length ? [...el.classList].slice(0, 4).map(c => '.' + CSS.escape(c)) : [el.tagName.toLowerCase()];
    return names.map(s => ({ selector: s, count: document.querySelectorAll(s).length })).filter(s => s.count > 1);
  };
  window.__ldsSel = sel;
  const post = (el) => { try { window.webkit.messageHandlers.lds.postMessage(info(el)); } catch (e) {} };
  window.__ldsInfo = info;
  // Our own overlays (comment pins, presenter UI) are never picked.
  const ours = (e) => e.composedPath && e.composedPath().some(n => n.hasAttribute && n.hasAttribute('data-lds-ui'));
  // The element being edited, outlined until something else is picked.
  let selSel = null, slayer = null;
  const drawSel = () => {
    if (!slayer || !slayer.isConnected) {
      slayer = document.createElement('div');
      slayer.style.cssText = 'position:fixed;inset:0;pointer-events:none;z-index:2147483644;transition:opacity .35s ease';
      document.documentElement.appendChild(slayer);
    }
    slayer.innerHTML = '';
    if (!selSel) return;
    let el = null; try { el = document.querySelector(selSel); } catch (e) {}
    if (!el) return;
    const r = el.getBoundingClientRect();
    const b = document.createElement('div');
    b.style.cssText = `position:fixed;left:${r.left - 2}px;top:${r.top - 2}px;width:${r.width + 4}px;height:${r.height + 4}px;border:1.5px dashed #0a84ff;border-radius:4px;box-sizing:border-box`;
    slayer.appendChild(b);
    window.__ldsDrawn?.(el, slayer, keep);
  };
  window.__ldsRedraw = drawSel;
  // While something changes, the outline and handles fade away so the change itself can be seen.
  let faded = 0;
  const unfade = () => { clearTimeout(faded); if (slayer) slayer.style.opacity = '1'; };
  window.__ldsFade = () => {
    if (!slayer || !selSel) return;
    clearTimeout(faded);
    slayer.style.opacity = '0';
    faded = setTimeout(() => { if (window.__ldsDragging) window.__ldsFade(); else unfade(); }, 1200);
  };
  window.__ldsSelected = (s) => { if ((s || null) !== selSel) unfade(); selSel = s || null; drawSel(); };
  addEventListener('mousemove', (e) => { if (faded && !window.__ldsDragging && ours(e)) unfade(); }, true);
  window.__ldsPick = (s) => { let el = null; try { el = document.querySelector(s); } catch (e) {} if (el) post(el); };
  window.__ldsSetInner = (s, html) => { let el = null; try { el = document.querySelector(s); } catch (e) {} if (el) el.innerHTML = html; requestAnimationFrame(drawSel); };
  // Live element edits: the same CSS the page source gets on save, in its <style data-ds-edits> block.
  window.__ldsElemCSS = (css) => {
    let st = document.querySelector('style[data-ds-edits]');
    if (!st) { st = document.createElement('style'); st.setAttribute('data-ds-edits', ''); (document.head || document.documentElement).appendChild(st); }
    if (st.textContent !== css) window.__ldsFade();
    st.textContent = css;
    window.__ldsMirror?.();
    requestAnimationFrame(drawSel);
  };
  addEventListener('scroll', () => selSel && drawSel(), true);
  addEventListener('resize', () => selSel && drawSel());
  addEventListener('mousemove', (e) => {
    if (!on || ours(e) || window.__ldsDragging) return; if (!box) mk();
    if (window.__ds3dOwns?.(e.target) || whole(e.target)) { box.style.display = 'none'; lbl.style.display = 'none'; return; }
    const r = e.target.getBoundingClientRect();
    Object.assign(box.style, { display: 'block', left: r.left + 'px', top: r.top + 'px', width: r.width + 'px', height: r.height + 'px' });
    lbl.style.display = 'block';
    lbl.textContent = e.target.tagName.toLowerCase() + (e.target.classList[0] ? '.' + e.target.classList[0] : '');
    lbl.style.left = r.left + 'px'; lbl.style.top = Math.max(4, r.top - 24) + 'px';
  }, true);
  addEventListener('click', (e) => {
    if (window.__ldsDragged) { e.preventDefault(); e.stopPropagation(); return; }   // the end of a handle drag
    if (!on || ours(e) || window.__ds3dOwns?.(e.target)) return;
    const editing = window.__ldsTextCur && window.__ldsTextCur();
    e.preventDefault(); e.stopPropagation();
    if (editing && editing.contains(e.target)) return;          // clicks inside text being edited place the caret
    if (editing && window.__ldsTextFinish) window.__ldsTextFinish();
    if (keep && e.detail >= 2 && window.__ldsTextBegin) { window.__ldsTextBegin(e.target, e.clientX, e.clientY); return; }
    post(e.target);
    hide();   // the selection outline takes over
  }, true);
  // Persistent numbered outlines for marked elements (used by the Components tab).
  let marks = [], mlayer = null;
  const drawMarks = () => {
    if (!mlayer || !mlayer.isConnected) {
      mlayer = document.createElement('div');
      mlayer.style.cssText = 'position:fixed;inset:0;pointer-events:none;z-index:2147483645';
      document.documentElement.appendChild(mlayer);
    }
    mlayer.innerHTML = '';
    marks.forEach((sel, i) => {
      let el = null; try { el = document.querySelector(sel); } catch (e) {}
      if (!el) return;
      const r = el.getBoundingClientRect();
      const b = document.createElement('div');
      b.style.cssText = `position:fixed;left:${r.left - 3}px;top:${r.top - 3}px;width:${r.width + 6}px;height:${r.height + 6}px;border:2px solid #ff9f0a;border-radius:6px;background:rgba(255,159,10,.08)`;
      const n = document.createElement('div');
      n.textContent = i + 1;
      n.style.cssText = `position:fixed;left:${r.left - 11}px;top:${r.top - 11}px;width:18px;height:18px;border-radius:9px;background:#ff9f0a;color:#fff;font:700 10.5px/18px -apple-system,system-ui;text-align:center;box-shadow:0 1px 3px rgba(0,0,0,.3)`;
      mlayer.append(b, n);
    });
  };
  window.__ldsMarks = (list) => { marks = list || []; drawMarks(); };
  addEventListener('scroll', drawMarks, true);
  addEventListener('resize', drawMarks);
})();
"""

/// Measure tool, three modes. Spacing: a crosshair that casts lines to the nearest element edge on every side.
/// Elements: click one element, then point at another to read the distance between their own borders (the element
/// under the pointer, not the wrappers around it; ↑ / ↓ step to the parent or back). Ruler: drag any rectangle.
private let measureJS = """
(() => {
  if (window.__ldsMeasure) return;
  let on = false, mode = 'spacing', layer = null, mx = -1, my = -1, raf = 0;
  let alt = false, a = null, b = null, climb = 0, lastTarget = null, drag = null, ruler = null, down = null;
  const RED = '#ff3b6b', INK = '#1d1d22';
  const fmt = (v) => String(Math.round(v * 10) / 10).replace(/\\.0$/, '');
  const L = () => {
    if (!layer || !layer.isConnected) {
      layer = document.createElement('div');
      layer.style.cssText = 'position:fixed;inset:0;pointer-events:none;z-index:2147483646';
      document.documentElement.appendChild(layer);
    }
    return layer;
  };
  const el = (css) => { const d = document.createElement('div'); d.style.cssText = 'position:fixed;' + css; L().appendChild(d); return d; };
  const label = (x, y, text, bg) => {
    const d = el(`left:${x}px;top:${y}px;transform:translate(-50%,-50%);background:${bg || RED};color:#fff;font:600 10.5px/1 -apple-system,system-ui,sans-serif;padding:3px 5px;border-radius:4px;white-space:nowrap;box-shadow:0 1px 4px rgba(0,0,0,.25)`);
    d.textContent = text;
  };
  const outline = (r, solid, color) => el(`left:${r.left}px;top:${r.top}px;width:${r.width}px;height:${r.height}px;border:1px ${solid ? 'solid' : 'dashed'} ${color || RED};box-sizing:border-box;${solid ? 'background:rgba(255,59,107,.08)' : 'opacity:.55'}`);
  const hline = (x0, x1, y, dashed) => el(`left:${Math.min(x0, x1)}px;top:${y}px;width:${Math.abs(x1 - x0)}px;height:0;border-top:1px ${dashed ? 'dashed' : 'solid'} ${RED}`);
  const vline = (x, y0, y1, dashed) => el(`left:${x}px;top:${Math.min(y0, y1)}px;width:0;height:${Math.abs(y1 - y0)}px;border-left:1px ${dashed ? 'dashed' : 'solid'} ${RED}`);

  // Only what is actually seen counts: pictures, text, and boxes with a fill, border or shadow. Wrappers that merely
  // hold other elements (their padding is an "invisible limit") are skipped.
  let seenAt = 0, paintCache = new WeakMap();
  const painted = (n) => {
    if (paintCache.has(n)) return paintCache.get(n);
    let v = /^(IMG|SVG|VIDEO|CANVAS|PICTURE|INPUT|TEXTAREA|SELECT|HR|IFRAME)$/i.test(n.tagName);
    if (!v) {
      for (const c of n.childNodes) if (c.nodeType === 3 && c.textContent.trim()) { v = true; break; }
    }
    if (!v) {
      const cs = getComputedStyle(n);
      v = (cs.backgroundColor && cs.backgroundColor !== 'rgba(0, 0, 0, 0)' && cs.backgroundColor !== 'transparent')
        || cs.backgroundImage !== 'none' || cs.boxShadow !== 'none'
        || ['Top', 'Right', 'Bottom', 'Left'].some(k => parseFloat(cs['border' + k + 'Width']) > 0 && cs['border' + k + 'Style'] !== 'none' && cs['border' + k + 'Color'] !== 'rgba(0, 0, 0, 0)');
    }
    paintCache.set(n, v);
    return v;
  };
  const boxes = () => {
    if (Date.now() - seenAt > 2000) { paintCache = new WeakMap(); seenAt = Date.now(); }
    const out = [];
    for (const n of document.body ? document.body.getElementsByTagName('*') : []) {
      if (layer && layer.contains(n)) continue;
      const r = n.getBoundingClientRect();
      if (r.width < 1 || r.height < 1) continue;
      if (n.checkVisibility && !n.checkVisibility({ opacityProperty: false, visibilityProperty: true })) continue;
      if (!painted(n)) continue;
      out.push(r);
    }
    return out;
  };

  // ---- Spacing: nearest boundary in each direction from the pointer.
  const cast = (x, y, rs) => {
    const W = innerWidth, H = innerHeight;
    const hit = { left: { d: x, r: null }, right: { d: W - x, r: null }, up: { d: y, r: null }, down: { d: H - y, r: null } };
    const take = (k, d, r) => { if (d > 0.25 && d < hit[k].d) hit[k] = { d, r }; };
    for (const r of rs) {
      if (y >= r.top && y <= r.bottom) {
        if (r.right <= x) take('left', x - r.right, r);
        else if (r.left < x) take('left', x - r.left, r);
        if (r.left >= x) take('right', r.left - x, r);
        else if (r.right > x) take('right', r.right - x, r);
      }
      if (x >= r.left && x <= r.right) {
        if (r.bottom <= y) take('up', y - r.bottom, r);
        else if (r.top < y) take('up', y - r.top, r);
        if (r.top >= y) take('down', r.top - y, r);
        else if (r.bottom > y) take('down', r.bottom - y, r);
      }
    }
    return hit;
  };
  const spacing = () => {
    const x = mx, y = my;
    // Option: skip the elements and measure all the way to the sides of the page.
    const h = alt ? { left: { d: x, r: null }, right: { d: innerWidth - x, r: null }, up: { d: y, r: null }, down: { d: innerHeight - y, r: null } } : cast(x, y, boxes());
    const seen = new Set();
    for (const k of ['left', 'right', 'up', 'down']) if (h[k].r && !seen.has(h[k].r)) { seen.add(h[k].r); outline(h[k].r); }
    const lx = x - h.left.d, rx = x + h.right.d, ty = y - h.up.d, by = y + h.down.d;
    el(`left:${lx}px;top:${y}px;width:${rx - lx}px;height:1px;background:${RED}`);
    el(`left:${x}px;top:${ty}px;width:1px;height:${by - ty}px;background:${RED}`);
    for (const cx of [lx, rx - 1]) el(`left:${cx}px;top:${y - 4}px;width:1px;height:9px;background:${RED}`);
    for (const cy of [ty, by - 1]) el(`left:${x - 4}px;top:${cy}px;width:9px;height:1px;background:${RED}`);
    el(`left:${x - 3}px;top:${y - 3}px;width:7px;height:7px;border-radius:50%;background:${RED};box-shadow:0 0 0 2px #fff`);
    label((lx + x) / 2, y - 11, fmt(h.left.d));
    label((x + rx) / 2, y - 11, fmt(h.right.d));
    label(x + 8 + fmt(h.up.d).length * 3.4 + 6, (ty + y) / 2, fmt(h.up.d));
    label(x + 8 + fmt(h.down.d).length * 3.4 + 6, (y + by) / 2, fmt(h.down.d));
  };

  // ---- Elements: distance between the borders of two chosen elements.
  const under = () => {
    if (mx < 0) return null;
    let n = document.elementFromPoint(mx, my);
    if (!n) return null;
    if (n !== lastTarget) { lastTarget = n; climb = 0; }
    for (let i = 0; i < climb && n.parentElement; i++) n = n.parentElement;
    return n;
  };
  const dims = (r) => label(r.left + r.width / 2, Math.min(r.bottom + 12, innerHeight - 10), fmt(r.width) + ' × ' + fmt(r.height), INK);
  const hseg = (y, x0, x1, r0, r1) => {   // a horizontal measure between x0 and x1, reaching out to the boxes if it floats beside them
    if (Math.abs(x1 - x0) < 0.5) return;
    for (const [r, x] of [[r0, x0], [r1, x1]]) {
      if (!r) continue;
      if (y < r.top) vline(x, y, r.top, true); else if (y > r.bottom) vline(x, y, r.bottom, true);
    }
    hline(x0, x1, y);
    vline(x0, y - 4, y + 5); vline(x1, y - 4, y + 5);
    label((x0 + x1) / 2, y - 11, fmt(Math.abs(x1 - x0)));
  };
  const vseg = (x, y0, y1, r0, r1) => {
    if (Math.abs(y1 - y0) < 0.5) return;
    for (const [r, y] of [[r0, y0], [r1, y1]]) {
      if (!r) continue;
      if (x < r.left) hline(x, r.left, y, true); else if (x > r.right) hline(x, r.right, y, true);
    }
    vline(x, y0, y1);
    hline(x - 4, x + 5, y0); hline(x - 4, x + 5, y1);
    label(x + 8 + fmt(Math.abs(y1 - y0)).length * 3.4 + 6, (y0 + y1) / 2, fmt(Math.abs(y1 - y0)));
  };
  const between = (p, q) => {
    const ox0 = Math.max(p.left, q.left), ox1 = Math.min(p.right, q.right);
    const oy0 = Math.max(p.top, q.top), oy1 = Math.min(p.bottom, q.bottom);
    const xm = ox1 > ox0 ? (ox0 + ox1) / 2 : (p.left + p.right) / 2;
    const ym = oy1 > oy0 ? (oy0 + oy1) / 2 : (p.top + p.bottom) / 2;
    // horizontal
    if (p.right <= q.left) hseg(ym, p.right, q.left, p, q);
    else if (q.right <= p.left) hseg(ym, q.right, p.left, q, p);
    else {
      hseg(ym, Math.min(p.left, q.left), Math.max(p.left, q.left), p.left < q.left ? p : q, p.left < q.left ? q : p);
      hseg(ym, Math.min(p.right, q.right), Math.max(p.right, q.right), p.right < q.right ? p : q, p.right < q.right ? q : p);
    }
    // vertical
    if (p.bottom <= q.top) vseg(xm, p.bottom, q.top, p, q);
    else if (q.bottom <= p.top) vseg(xm, q.bottom, p.top, q, p);
    else {
      vseg(xm, Math.min(p.top, q.top), Math.max(p.top, q.top), p.top < q.top ? p : q, p.top < q.top ? q : p);
      vseg(xm, Math.min(p.bottom, q.bottom), Math.max(p.bottom, q.bottom), p.bottom < q.bottom ? p : q, p.bottom < q.bottom ? q : p);
    }
  };
  const rectOf = (n) => (n === document.documentElement || n === document.body)
    ? { left: 0, top: 0, right: innerWidth, bottom: innerHeight, width: innerWidth, height: innerHeight } : n.getBoundingClientRect();
  const elements = () => {
    const hover = alt ? document.documentElement : under();
    const A = a && a.isConnected ? a : null, B = b && b.isConnected ? b : (hover && hover !== A ? hover : null);
    if (!A) { if (hover) { const r = rectOf(hover); outline(r, true); dims(r); } return; }
    const ra = rectOf(A);
    outline(ra, true); dims(ra);
    if (!B) return;
    const rb = rectOf(B);
    outline(rb, true, '#2f7cf6'); dims(rb);
    between(ra, rb);
  };

  // ---- Ruler: any rectangle dragged on the page.
  const rulerDraw = () => {
    const r = drag || ruler;
    if (!r) { if (mx >= 0) { vline(mx, 0, innerHeight, true); hline(0, innerWidth, my, true); } return; }
    const x0 = Math.min(r.x0, r.x1), y0 = Math.min(r.y0, r.y1), w = Math.abs(r.x1 - r.x0), h = Math.abs(r.y1 - r.y0);
    el(`left:${x0}px;top:${y0}px;width:${w}px;height:${h}px;border:1px solid ${RED};box-sizing:border-box;background:rgba(255,59,107,.1)`);
    if (w > 24) label(x0 + w / 2, y0 - 11, fmt(w));
    if (h > 24) label(x0 + w + 8 + fmt(h).length * 3.4 + 6, y0 + h / 2, fmt(h));
    label(x0 + w / 2, y0 + h + 13, fmt(w) + ' × ' + fmt(h), INK);
  };

  const render = () => {
    raf = 0;
    if (layer) layer.innerHTML = '';
    if (!on) return;
    if (mode === 'ruler') rulerDraw();
    else if (mode === 'between') elements();
    else if (mx >= 0) spacing();
  };
  const schedule = () => { if (!raf) raf = requestAnimationFrame(render); };
  const swallow = (e) => { if (on) { e.preventDefault(); e.stopPropagation(); } };

  addEventListener('mousemove', (e) => {
    if (!on) return; mx = e.clientX; my = e.clientY; alt = e.altKey;
    if (drag) { drag.x1 = mx; drag.y1 = my; }
    schedule();
  }, true);
  addEventListener('mousedown', (e) => {
    if (!on) return; swallow(e);
    if (mode === 'ruler') { drag = { x0: e.clientX, y0: e.clientY, x1: e.clientX, y1: e.clientY }; ruler = null; schedule(); }
  }, true);
  addEventListener('mouseup', (e) => {
    if (!on) return; swallow(e);
    if (mode === 'ruler' && drag) { ruler = Math.hypot(drag.x1 - drag.x0, drag.y1 - drag.y0) > 2 ? drag : null; drag = null; schedule(); }
  }, true);
  addEventListener('click', (e) => {
    if (!on) return; swallow(e);
    if (mode !== 'between') return;
    const t = alt ? document.documentElement : under();
    if (!a || b) { a = t; b = null; }          // a first pick, or a fresh start after a pinned pair
    else if (t && t !== a) b = t;
    climb = 0; schedule();
  }, true);
  addEventListener('keyup', (e) => { if (on && e.key === 'Alt') { alt = false; schedule(); } }, true);
  addEventListener('keydown', (e) => {
    if (on && e.key === 'Alt') { alt = true; schedule(); }
    if (!on || mode !== 'between') return;
    if (e.key === 'ArrowUp') { climb++; e.preventDefault(); schedule(); }
    else if (e.key === 'ArrowDown') { climb = Math.max(0, climb - 1); e.preventDefault(); schedule(); }
  }, true);
  const gone = () => { mx = -1; schedule(); };
  addEventListener('mouseleave', gone);
  document.addEventListener('mouseleave', gone);
  addEventListener('ldsleave', gone);
  addEventListener('scroll', () => on && schedule(), true);
  addEventListener('resize', () => on && schedule());
  window.__ldsMeasure = (v, m) => {
    const next = m || 'spacing';
    if (next !== mode) { mode = next; a = b = null; drag = ruler = null; climb = 0; }
    on = v;
    let st = document.getElementById('__lds_measure_cursor');
    if (v && !st) { st = document.createElement('style'); st.id = '__lds_measure_cursor'; st.textContent = '*{cursor:crosshair!important}'; document.documentElement.appendChild(st); }
    if (!v && st) st.remove();
    if (!v) { mx = -1; a = b = null; drag = ruler = null; }
    schedule();
  };
})();
"""


/// Reports JavaScript errors, failed resource loads and console.error calls to the "ldsErr" handler.
let errorCaptureJS = """
(() => {
  if (window.__ldsErr) return; window.__ldsErr = true;
  const seen = new Set();
  const send = (m) => {
    m = String(m).replace(/\\s+/g, ' ').trim().slice(0, 280);
    if (!m || seen.has(m) || seen.size >= 15) return;
    seen.add(m);
    try { window.webkit.messageHandlers.ldsErr.postMessage(m); } catch (e) {}
  };
  addEventListener('error', (e) => {
    const t = e.target;
    if (t && t !== window && t.tagName) {
      const src = t.currentSrc || t.src || t.href || '';
      if (src) send('Failed to load <' + t.tagName.toLowerCase() + '> ' + src);
      return;
    }
    if (!e.message || e.message === 'Script error.') return;
    send('JavaScript error: ' + e.message + (e.lineno ? ' (line ' + e.lineno + ')' : ''));
  }, true);
  addEventListener('unhandledrejection', (e) => send('Unhandled promise rejection: ' + ((e.reason && e.reason.message) || e.reason)));
  const ce = console.error.bind(console);
  console.error = (...a) => { send('console.error: ' + a.map(x => (x && x.message) || String(x)).join(' ')); ce(...a); };
})();
"""

/// Keeps 3D smooth in the live preview: once a page opens a WebGL context, it sees a device pixel ratio of at most 1.25,
/// so scenes shade far fewer pixels than at Retina 2×. Other pages stay at full resolution, and so do screenshots and
/// exports (they use their own web views).
let previewWebGLJS = """
(() => {
  const native = window.devicePixelRatio, cap = 1.25;
  if (native <= cap) return;
  const get = HTMLCanvasElement.prototype.getContext;
  let capped = false;
  HTMLCanvasElement.prototype.getContext = function (type, ...rest) {
    const ctx = get.call(this, type, ...rest);
    if (!capped && ctx && /webgl|webgpu/.test(type)) {
      capped = true;
      Object.defineProperty(window, 'devicePixelRatio', { configurable: true, get: () => window.__dsLite ? 1 : cap });
    }
    return ctx;
  };
})();
"""

/// Watches how smoothly a design runs in the preview: after it has loaded, counts frames for a few seconds and reports the
/// rate. "Lighter preview" (preview only, never the design) caps the frame rate, drops the pixel ratio and turns off the
/// costly backdrop blur.
let perfJS = """
(() => {
  const post = (d) => window.webkit?.messageHandlers?.ldsPerf?.postMessage(d);
  const now = performance.now.bind(performance), native = window.requestAnimationFrame.bind(window), cancelNative = window.cancelAnimationFrame.bind(window);
  let lite = false, lastT = -1, seq = 0, style = null;
  // Slow designs open already lightened: the app sets window.__dsPerfBoot in the page's head before anything runs.
  Object.defineProperty(window, '__dsLite', { configurable: true, get: () => lite || !!window.__dsPerfBoot });
  const baseRatio = (() => { const d = Object.getOwnPropertyDescriptor(window, 'devicePixelRatio'); return d && d.get ? d.get.bind(window) : () => d ? d.value : 1; })();
  Object.defineProperty(window, 'devicePixelRatio', { configurable: true, get: () => window.__dsLite ? 1 : baseRatio() });
  const live = new Map();
  window.requestAnimationFrame = (cb) => {
    const id = ++seq;
    const go = () => live.set(id, native((t) => {
      // Lighter: callbacks of a frame come at most every 33 ms; a frame that is too early waits for the next.
      if (window.__dsLite && t !== lastT && t - lastT < 30) { go(); return; }
      live.delete(id); lastT = t; cb(t);
    }));
    go();
    return id;
  };
  window.cancelAnimationFrame = (id) => { const r = live.get(id); if (r !== undefined) { cancelNative(r); live.delete(id); } else cancelNative(id); };
  window.__dsPerfLite = (on) => {
    if (on === lite) return;
    lite = on;
    if (on) {
      style = document.createElement('style');
      style.textContent = '*,*::before,*::after{backdrop-filter:none!important;-webkit-backdrop-filter:none!important}';
      (document.head || document.documentElement).appendChild(style);
    } else { style?.remove(); style = null; }
    window.dispatchEvent(new Event('resize'));
  };

  let longMs = 0;
  try { new PerformanceObserver((l) => l.getEntries().forEach((e) => longMs += e.duration)).observe({ entryTypes: ['longtask'] }); } catch (e) {}
  let frames = 0, from = 0, sent = false;
  const sample = () => {
    if (sent) return;
    const t = now();
    if (document.visibilityState !== 'visible') { from = 0; frames = 0; longMs = 0; native(sample); return; }
    if (!from) { from = t; frames = 0; longMs = 0; }
    frames++;
    // Short: a design that barely runs is known after a second, the rest after two.
    const span = t - from, rate = frames / (span / 1000);
    if (span >= 2000 || (span >= 1000 && rate < 6)) {
      sent = true;
      post({ fps: +rate.toFixed(1), longMs: Math.round(longMs) });
      return;
    }
    native(sample);
  };
  // After the page has settled: the first moments of any page are busy.
  addEventListener('load', () => setTimeout(() => native(sample), 700));
})();
"""

struct WebPreview: NSViewRepresentable {
    var html: String
    var inspecting: Bool = false
    var measuring: Bool = false
    var measureMode: String = "spacing"
    var marks: [String] = []                  // selectors to outline with numbered badges
    var onNavigate: ((String) -> Void)? = nil  // multi-page designs: a link to another page (file name) was followed
    var interactive: Bool = true
    var reloadToken: Int = 0
    var appearance: NSAppearance? = nil       // force light/dark (nil = follow the app)
    var onIssues: (([String]) -> Void)? = nil  // render problems (JS errors, failed loads) of the current page
    var editingText: Bool = false
    var tweaks: [String: String] = [:]        // CSS variables to override live
    var fonts: [String] = []                  // Google Fonts to load live
    var domSynced: String? = nil              // html the DOM already shows (after an in-place edit): don't reload for it
    var onTextEdit: ((String, String) -> Bool)? = nil   // (old innerHTML, new innerHTML) → applied?
    var editMode: Bool = false                // Edit panel open: picking stays on, double-click edits text
    var editState = ""                        // :hover, :focus or :active being previewed
    var editScope: String? = nil              // all similar elements being edited
    var onEdit: (([String: Any]) -> Void)? = nil   // handle drags and the layer tree
    var selectedSelector: String? = nil       // element outlined as being edited
    var elementCSS: String? = nil             // live element edits (nil = none pending)
    var commands: [PreviewCommand] = []       // one-off scripts to run in the page, in order
    var zoom: CGFloat = 1                     // page zoom: shows a wide viewport (e.g. 1440px) scaled to fit
    var scaleOnly: Bool = false               // zoomed out: lay the page out at full size and only scale the picture (documents)
    var scrollKey: String? = nil              // reloads with the same key keep the scroll position
    var scheme: String = "auto"               // forced preview theme: "auto", "light" or "dark"
    var commenting: Bool = false              // comment mode: click an element to write a note
    var pins: [CommentPin] = []               // open comments drawn as numbered pins
    var onComment: ((CommentEvent) -> Void)? = nil
    var deckSlide: Int? = nil                 // decks: the slide to show
    var onDeck: ((DeckEvent) -> Void)? = nil  // decks: slide changed in the page / slide list loaded
    var onMotion: (([String: Any]) -> Void)? = nil  // motion designs: the player's state (time, duration, playing, …)
    var onPageSize: ((CGSize, Int) -> Void)? = nil // documents/flyers: size of the largest .page (CSS px) and how many pages, after each load
    var onlyPage: Int? = nil                  // multi-page documents: show just this page (nil = all of them)
    var threeView = ThreeView.material        // how real 3D objects are drawn
    var on3D: ((Bool) -> Void)? = nil         // a real 3D object is (or is no longer) on screen
    var on3DEvent: (([String: Any]) -> Void)? = nil
    var threeSpin = true                      // false: 3D objects don't rotate
    var threeAnimate = true                   // false: their animation pauses
    var threeStage = false                    // 3D objects get the shared studio backdrop and light
    var threeScript = ""                      // parts, timeline and picking
    var perfLite = false                      // lighter preview: capped frame rate and pixel ratio, no backdrop blur
    var onPerf: (([String: Any]) -> Void)? = nil   // frame rate measured after the page loaded
    var onPageArrow: ((Int) -> Void)? = nil   // ← / → pressed on the page (-1 / +1)
    var clearBackdrop = false                 // documents/flyers: hide the page's own backdrop so the canvas shows behind the pages
    var onPick: ((ElementSelection) -> Void)?

    enum CommentEvent { case add(ElementSelection, String, send: Bool), focus(String), pick(ElementSelection, CGPoint), cancel }
    enum DeckEvent { case index(Int), slides([Deck.SlideInfo]) }

    static func selection(from d: [String: Any]) -> ElementSelection {
        ElementSelection(selector: d["selector"] as? String ?? "", html: d["html"] as? String ?? "", tag: d["tag"] as? String ?? "element",
                         context: d["context"] as? String ?? "",
                         styles: d["styles"] as? [String: String] ?? [:], inner: d["inner"] as? String ?? "",
                         leaf: d["leaf"] as? Bool ?? false, parent: d["parent"] as? String ?? "",
                         label: d["label"] as? String ?? "",
                         place: (d["place"] as? [String: Any]).flatMap { p in
                             (p["at"] as? NSNumber).map { ElementPlace(tag: d["tag"] as? String ?? "", index: $0.intValue, classes: p["cls"] as? String ?? "", id: p["id"] as? String ?? "") }
                         },
                         similar: (d["similar"] as? [[String: Any]] ?? []).compactMap { s in
                             (s["selector"] as? String).map { SimilarElements(selector: $0, count: (s["count"] as? NSNumber)?.intValue ?? 0) }
                         })
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> PreviewContainer {
        let config = WKWebViewConfiguration()
        let ucc = WKUserContentController()
        ucc.addUserScript(WKUserScript(source: previewWebGLJS, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        if interactive {
            ucc.addUserScript(WKUserScript(source: inspectorJS, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
            ucc.addUserScript(WKUserScript(source: measureJS, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
            ucc.addUserScript(WKUserScript(source: editCanvasJS, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
            ucc.add(context.coordinator, name: "lds")
            ucc.addUserScript(WKUserScript(source: errorCaptureJS, injectionTime: .atDocumentStart, forMainFrameOnly: true))
            ucc.add(context.coordinator, name: "ldsErr")
            ucc.addUserScript(WKUserScript(source: textEditJS, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
            ucc.addUserScript(WKUserScript(source: tweakJS, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
            ucc.add(context.coordinator, name: "ldsText")
            ucc.addUserScript(WKUserScript(source: commentJS, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
            ucc.add(context.coordinator, name: "ldsComment")
            ucc.addUserScript(WKUserScript(source: peerJS, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
            ucc.add(context.coordinator, name: "ldsPeer")
            ucc.add(context.coordinator, name: "ldsDeck")
            ucc.add(context.coordinator, name: "ldsMotion")
            ucc.addUserScript(WKUserScript(source: perfJS, injectionTime: .atDocumentStart, forMainFrameOnly: true))
            ucc.add(context.coordinator, name: "ldsPerf")
            ucc.addUserScript(WKUserScript(source: threeViewJS + ThreeMoves.runtime, injectionTime: .atDocumentStart, forMainFrameOnly: true))
            ucc.add(context.coordinator, name: "lds3d")
        }
        if scaleOnly {   // documents and flyers: no scrollbar on the pages
            let css = "html::-webkit-scrollbar,body::-webkit-scrollbar{display:none!important}html{scrollbar-width:none}"
            let js = "(()=>{const s=document.createElement('style');s.textContent='\(css)';(document.head||document.documentElement).appendChild(s)})()"
            ucc.addUserScript(WKUserScript(source: js, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }
        config.userContentController = ucc
        let web = PreviewWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.setValue(false, forKey: "drawsBackground")
        web.underPageBackgroundColor = .white
        context.coordinator.web = web
        let box = PreviewContainer(web: web)
        context.coordinator.container = box
        context.coordinator.startWatchdog()
        return box
    }

    func updateNSView(_ box: PreviewContainer, context: Context) {
        let web = box.web
        let c = context.coordinator
        web.applyZoom(zoom, scaleOnly: scaleOnly)
        (web as? PreviewWebView)?.passesSidewaysScroll = scaleOnly
        if scheme != c.scheme {
            let wasForced = c.scheme != "auto"
            c.scheme = scheme
            if scheme == "auto" {
                // Back to the design's own theme: reload it (keeping the scroll position).
                if wasForced, let h = c.lastHTML, !h.isEmpty { c.reload(h, keepScroll: true, cover: interactive) }
            } else {
                web.evaluateJavaScript("window.__ldsScheme && window.__ldsScheme('\(scheme)')")
            }
        }
        c.onPick = onPick
        c.inspecting = inspecting
        c.measuring = measuring
        c.measureMode = measureMode
        c.marks = marks
        c.onNavigate = onNavigate
        c.onIssues = onIssues
        c.editingText = editingText
        c.onTextEdit = onTextEdit
        c.tweaks = tweaks
        c.fonts = fonts
        c.editMode = editMode
        c.selectedSelector = selectedSelector
        c.editState = editState
        c.editScope = editScope
        c.onEdit = onEdit
        c.elementCSS = elementCSS
        c.commenting = commenting
        c.pins = pins
        c.onComment = onComment
        c.onDeck = onDeck
        c.onMotion = onMotion
        c.onPageSize = onPageSize
        c.threeView = threeView
        c.on3D = on3D
        c.threeSpin = threeSpin
        c.threeAnimate = threeAnimate
        c.on3DEvent = on3DEvent
        c.threeScript = threeScript
        c.perfLite = perfLite
        c.onPerf = onPerf
        c.threeStage = threeStage
        c.onlyPage = onlyPage
        (web as? PreviewWebView)?.onArrow = onlyPage == nil ? nil : onPageArrow
        c.applyOnlyPage()
        if c.clearBackdrop != clearBackdrop {
            c.clearBackdrop = clearBackdrop
            c.applyBackdrop()
        }
        c.deckSlide = deckSlide
        if web.appearance != appearance { web.appearance = appearance }
        if html != c.lastHTML, reloadToken == c.lastToken, html == domSynced {
            c.lastHTML = html   // the page already shows this edit
            c.applyInspect()
        } else if html != c.lastHTML || reloadToken != c.lastToken {
            let hadPage = c.lastHTML?.isEmpty == false
            c.lastHTML = html; c.lastToken = reloadToken
            c.resetIssues()
            // Nothing to keep on screen (first load, or another design): show the placeholder until the page has painted.
            let otherDesign = scrollKey?.prefix { $0 != "|" } != c.lastScrollKey?.prefix { $0 != "|" }
            let spinner = !html.isEmpty && (!hadPage || otherDesign)
            c.expect3D(otherDesign: !hadPage || otherDesign)
            if spinner { box.showSpinner(scale: scaleOnly ? min(zoom, 1) : 1) }
            c.reload(html.isEmpty ? Self.placeholder : html,
                     keepScroll: scrollKey != nil && scrollKey == c.lastScrollKey, cover: interactive && hadPage && !spinner)
            c.lastScrollKey = scrollKey
        } else {
            c.applyInspect()
        }
        c.run(commands)
    }

    static func dismantleNSView(_ box: PreviewContainer, coordinator: Coordinator) {
        let web = box.web
        web.configuration.userContentController.removeScriptMessageHandler(forName: "lds")
        web.configuration.userContentController.removeScriptMessageHandler(forName: "ldsErr")
        web.configuration.userContentController.removeScriptMessageHandler(forName: "ldsText")
        web.configuration.userContentController.removeScriptMessageHandler(forName: "ldsComment")
        web.configuration.userContentController.removeScriptMessageHandler(forName: "ldsPeer")
        web.configuration.userContentController.removeScriptMessageHandler(forName: "ldsDeck")
        web.configuration.userContentController.removeScriptMessageHandler(forName: "ldsMotion")
        web.configuration.userContentController.removeScriptMessageHandler(forName: "lds3d")
        web.configuration.userContentController.removeScriptMessageHandler(forName: "ldsPerf")
    }

    static let placeholder = """
    <html><body style="margin:0;height:100vh;display:grid;place-items:center;background:#fff;font:13px -apple-system;color:#b0b0b5">Your design will appear here</body></html>
    """

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        weak var web: WKWebView?
        weak var container: PreviewContainer?
        var lastScrollKey: String?
        var scheme = "auto"
        private var restoreScroll: CGPoint?
        private var loadGeneration = 0

        // The web process can hang for good (a WebGL call waiting on a lost GPU connection, say), which leaves every
        // preview blank. A cheap ping tells; when it goes unanswered the process is ended and the page loads again.
        private var pingTimer: Timer?
        private var pingSince: Date?
        func startWatchdog() {
            guard pingTimer == nil else { return }
            pingTimer = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.ping() }
            }
        }
        private func ping() {
            guard let web, web.window != nil, NSApp.isActive else { pingSince = nil; return }
            if let since = pingSince {
                if Date().timeIntervalSince(since) > 12 { pingSince = nil; endWebProcess() }
                return
            }
            pingSince = Date()
            web.evaluateJavaScript("1") { [weak self] _, _ in self?.pingSince = nil }
        }
        private func endWebProcess() {
            guard let web else { return }
            let key = "_webProcessIdentifier"
            if web.responds(to: NSSelectorFromString(key)), let pid = (web.value(forKey: key) as? NSNumber)?.int32Value, pid > 1 {
                kill(pid, SIGKILL)   // webViewWebContentProcessDidTerminate reloads the page
            } else if let html = lastHTML, !html.isEmpty {
                reload(html, keepScroll: false, cover: false)
            }
        }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            pingSince = nil
            guard let html = lastHTML, !html.isEmpty else { return }
            reload(html, keepScroll: true, cover: false)
        }
        deinit { pingTimer?.invalidate() }

        /// The lighter preview from the first frame: a flag in the head, ahead of the page's own scripts.
        static func withLiteFlag(_ html: String) -> String {
            guard let r = html.range(of: #"<head[^>]*>"#, options: [.regularExpression, .caseInsensitive]) else { return html }
            var out = html
            out.insert(contentsOf: "<script>window.__dsPerfBoot=true</script>", at: r.upperBound)
            return out
        }

        /// Reloads without flicker: a snapshot of the current page covers the view while the new one loads,
        /// the scroll position is restored (same design and page), then the snapshot fades out.
        func reload(_ html: String, keepScroll: Bool, cover: Bool) {
            guard let web else { return }
            loading = true
            loadGeneration += 1
            let generation = loadGeneration
            let go: (CGPoint?) -> Void = { [weak self] point in
                guard let self, self.loadGeneration == generation else { return }
                if keepScroll, let point { self.restoreScroll = point } else if !keepScroll { self.restoreScroll = nil }
                web.loadHTMLString(self.perfLite ? Self.withLiteFlag(html) : html, baseURL: URL(string: "https://preview.local/"))
                // Never leave the snapshot up if the page doesn't finish.
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                    if self?.loadGeneration == generation { self?.container?.hideCover() }
                }
            }
            guard cover, let box = container else { go(nil); return }
            web.evaluateJavaScript("[window.scrollX, window.scrollY]") { result, _ in
                let xy = (result as? [Any])?.compactMap { ($0 as? NSNumber)?.doubleValue }
                let point = xy.flatMap { $0.count == 2 ? CGPoint(x: $0[0], y: $0[1]) : nil }
                if box.hasCover {
                    go(point)   // a reload is already covered (e.g. live preview while Claude writes)
                } else {
                    web.takeSnapshot(with: nil) { image, _ in
                        if let image { box.showCover(image) }
                        go(point)
                    }
                }
            }
        }
        var lastHTML: String?
        var lastToken = 0
        var inspecting = false
        var measuring = false
        var measureMode = "spacing"
        var marks: [String] = []
        var onNavigate: ((String) -> Void)?
        var onPick: ((ElementSelection) -> Void)?
        var onIssues: (([String]) -> Void)?
        var editingText = false
        var onTextEdit: ((String, String) -> Bool)?
        var tweaks: [String: String] = [:]
        var fonts: [String] = []
        var editMode = false
        var selectedSelector: String?
        var editState = ""
        var editScope: String?
        var onEdit: (([String: Any]) -> Void)?
        var elementCSS: String?
        var commenting = false
        var pins: [CommentPin] = []
        var onComment: ((CommentEvent) -> Void)?
        var onDeck: ((DeckEvent) -> Void)?
        var onMotion: (([String: Any]) -> Void)?
        var onPageSize: ((CGSize, Int) -> Void)?
        var threeView = ThreeView.material
        var threeSpin = true
        var threeAnimate = true
        var threeStage = false
        var on3DEvent: (([String: Any]) -> Void)?
        var threeScript = ""
        var perfLite = false
        var onPerf: (([String: Any]) -> Void)?
        var on3D: ((Bool) -> Void)?
        private var found3D = false
        private var check3D = 0
        func report3D(_ found: Bool) {
            found3D = found
            let cb = on3D
            DispatchQueue.main.async { cb?(found) }
        }
        /// A page is (re)loading. Another design starts without the 3D switch; a new version of the same one keeps it
        /// unless no object shows up again, so the toolbar doesn't flicker.
        func expect3D(otherDesign: Bool) {
            check3D += 1
            found3D = false
            if otherDesign { report3D(false); return }
            let check = check3D
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
                if let self, self.check3D == check, !self.found3D { self.report3D(false) }
            }
        }
        var onlyPage: Int?
        private var shownPage: Int??
        /// Multi-page documents show one page at a time: the others are hidden.
        func applyOnlyPage(force: Bool = false) {
            guard let web, force || shownPage != .some(onlyPage) else { return }
            shownPage = .some(onlyPage)
            let arg = onlyPage.map(String.init) ?? "null"
            web.evaluateJavaScript("(i=>{const ps=[...document.querySelectorAll('.page')];ps.forEach((p,k)=>p.style.display=(i===null||k===i)?'':'none');if(i!==null)window.scrollTo(0,0)})(\(arg))")
        }
        var clearBackdrop = false
        /// Documents and flyers draw their own grey backdrop behind the pages; the canvas dots should show instead.
        func applyBackdrop() {
            let css = "html,body{background:transparent!important;background-image:none!important}"
            let js = clearBackdrop
                ? "(() => { let s = document.getElementById('__ldsBackdrop'); if (!s) { s = document.createElement('style'); s.id = '__ldsBackdrop'; document.head.appendChild(s) } s.textContent = '\(css)' })()"
                : "document.getElementById('__ldsBackdrop')?.remove()"
            web?.evaluateJavaScript(js)
        }
        var deckSlide: Int?
        private var appliedPins: String?
        private var appliedSlide: Int?
        private var appliedTweaks: String?
        private var appliedElementCSS: String?
        private var lastCommand = 0
        var loading = false
        private var waiting: [String] = []   // commands that arrived while a page was loading

        /// Runs new commands now, or after the page that is loading has finished.
        func run(_ commands: [PreviewCommand]) {
            for c in commands where c.id > lastCommand {
                lastCommand = c.id
                if loading { waiting.append(c.js) } else { web?.evaluateJavaScript(c.js) }
            }
        }

        private func js(_ o: Any) -> String {
            (try? JSONSerialization.data(withJSONObject: o, options: .fragmentsAllowed)).flatMap { String(data: $0, encoding: .utf8) } ?? "null"
        }

        /// Pushes the live element CSS when it changed (or after a load).
        func applyElementCSS(force: Bool) {
            guard let css = elementCSS else { appliedElementCSS = nil; return }
            guard force || css != appliedElementCSS else { return }
            appliedElementCSS = css
            web?.evaluateJavaScript("window.__ldsElemCSS && window.__ldsElemCSS(\(js(css)))")
        }
        private var issues: [String] = []

        func resetIssues() {
            issues = []
            let cb = onIssues
            DispatchQueue.main.async { cb?([]) }
        }

        func applyInspect() {
            let json = (try? JSONSerialization.data(withJSONObject: marks)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
            web?.evaluateJavaScript("window.__ldsC && window.__ldsC(\(commenting && !loading)); window.__lds && window.__lds(\((inspecting || editMode) && !commenting), \(editMode)); window.__ldsMeasure && window.__ldsMeasure(\(measuring), '\(measureMode)'); window.__ldsMarks && window.__ldsMarks(\(json)); window.__ldsText && window.__ldsText(\(editingText)); window.__ldsPeerSel = \(js(editScope ?? "")); window.__ldsState && window.__ldsState(\(js(editScope ?? selectedSelector ?? "")), \(js(editMode ? editState : ""))); window.__ldsSelected && window.__ldsSelected(\(js(selectedSelector ?? "")))")
            web?.evaluateJavaScript("window.__dsPerfLite && window.__dsPerfLite(\(perfLite)); window.__ds3dView && window.__ds3dView('\(threeView.rawValue)'); window.__ds3dSpin && window.__ds3dSpin(\(threeSpin)); window.__ds3dStage && window.__ds3dStage(\(threeStage)); window.__ds3dAnimate && window.__ds3dAnimate(\(threeAnimate)); \(threeScript)")
            applyTweaks(force: false)
            applyElementCSS(force: false)
            applyDeck(force: false)
            applyPins(force: false)
        }

        /// Shows the requested slide (decks) when it changed, or always after a load.
        func applyDeck(force: Bool) {
            guard let s = deckSlide, !loading, force || s != appliedSlide else { return }
            appliedSlide = s
            web?.evaluateJavaScript("window.__dsDeck && window.__dsDeck.go(\(s))")
        }

        /// Draws comment pins when they changed, or always after a load.
        func applyPins(force: Bool) {
            guard !loading else { return }
            let list: [[String: Any]] = pins.map { ["id": $0.id, "n": $0.n, "selector": $0.selector, "text": $0.text, "active": $0.active] }
            let json = js(list)
            guard force || json != appliedPins else { return }
            appliedPins = json
            web?.evaluateJavaScript("window.__ldsPins && window.__ldsPins(\(json))")
        }

        /// Pushes tweak values (and fonts) into the page when they changed, or always after a load.
        func applyTweaks(force: Bool) {
            func js(_ o: Any) -> String { (try? JSONSerialization.data(withJSONObject: o)).flatMap { String(data: $0, encoding: .utf8) } ?? "null" }
            let script = "window.__ldsFonts && window.__ldsFonts(\(js(fonts.sorted()))); window.__ldsVars && window.__ldsVars(\(js(tweaks)))"
            guard force || script != appliedTweaks else { return }
            appliedTweaks = script
            if tweaks.isEmpty && fonts.isEmpty && !force { return }
            web?.evaluateJavaScript(force ? script : script + "; window.__ldsFade && window.__ldsFade()")
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            loading = false
            if scheme != "auto" { webView.evaluateJavaScript("window.__ldsScheme && window.__ldsScheme('\(scheme)')") }
            if let p = restoreScroll { webView.evaluateJavaScript("window.scrollTo(\(p.x), \(p.y))") }
            restoreScroll = nil
            // Reveal once the restored page has painted.
            webView.callAsyncJavaScript("await new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)))",
                                        arguments: [:], in: nil, in: .page) { [weak self] _ in self?.container?.hideCover() }
            applyElementCSS(force: true)
            applyDeck(force: true)
            applyInspect(); applyTweaks(force: true); applyPins(force: true)
            let queued = waiting; waiting = []
            for js in queued { webView.evaluateJavaScript(js) }
            applyBackdrop()
            if let report = onPageSize {
                let js = "(() => { let w = 0, h = 0, n = 0; document.querySelectorAll('.page').forEach(e => { n++; w = Math.max(w, e.offsetWidth); h = Math.max(h, e.offsetHeight) }); return w > 0 ? [w, h, n] : null })()"
                webView.evaluateJavaScript(js) { [weak self] v, _ in
                    guard let a = v as? [NSNumber], a.count == 3 else { return }
                    report(CGSize(width: a[0].doubleValue, height: a[1].doubleValue), a[2].intValue)
                    self?.applyOnlyPage(force: true)
                }
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            // Keep the preview on the design: in-page anchors are fine, real links open in the browser.
            // Links between pages of a multi-page design: switch page in the app instead of navigating away.
            if let url = action.request.url, url.host == "preview.local", url.pathExtension.lowercased() == "html",
               action.navigationType != .reload, let nav = onNavigate {
                nav(url.lastPathComponent)
                decisionHandler(.cancel); return
            }
            // Form submits would navigate away to a blank error page: keep the design on screen.
            if action.navigationType == .formSubmitted || action.navigationType == .formResubmitted {
                decisionHandler(.cancel); return
            }
            if action.navigationType == .linkActivated, let url = action.request.url {
                if url.host == "preview.local" { decisionHandler(url.path == "/" || url.path.isEmpty ? .allow : .cancel); return }
                if url.scheme == "http" || url.scheme == "https" { NSWorkspace.shared.open(url) }
                decisionHandler(.cancel); return
            }
            // Script navigation to a path that doesn't exist here (e.g. location.href = "/about").
            if let url = action.request.url, url.host == "preview.local", action.targetFrame?.isMainFrame != false,
               !(url.path == "/" || url.path.isEmpty) {
                decisionHandler(.cancel); return
            }
            decisionHandler(.allow)
        }

        func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
            if message.name == "ldsErr" {
                guard let m = message.body as? String, !issues.contains(m), issues.count < 15 else { return }
                issues.append(m)
                let list = issues, cb = onIssues
                DispatchQueue.main.async { cb?(list) }
                return
            }
            if message.name == "ldsText" {
                guard let d = message.body as? [String: Any], let old = d["old"] as? String, let new = d["new"] as? String else { return }
                if onTextEdit?(old, new) != true { web?.evaluateJavaScript("window.__ldsTextRevert && window.__ldsTextRevert()") }
                return
            }
            if message.name == "ldsPeer" {
                if let d = message.body as? [String: Any] { LocalPointer.set(d) }
                return
            }
            if message.name == "ldsComment" {
                guard let d = message.body as? [String: Any] else { return }
                if let id = d["focus"] as? String { onComment?(.focus(id)); return }
                if d["cancel"] as? Bool == true { onComment?(.cancel); return }
                if let info = d["pick"] as? [String: Any] {
                    let x = (d["x"] as? NSNumber)?.doubleValue ?? 0, y = (d["y"] as? NSNumber)?.doubleValue ?? 0
                    onComment?(.pick(WebPreview.selection(from: info), CGPoint(x: x, y: y))); return
                }
                if let info = d["add"] as? [String: Any], let text = d["text"] as? String {
                    onComment?(.add(WebPreview.selection(from: info), text, send: d["send"] as? Bool ?? false))
                }
                return
            }
            if message.name == "ldsMotion" {
                if let d = message.body as? [String: Any] { onMotion?(d) }
                return
            }
            if message.name == "ldsPerf" {
                if let d = message.body as? [String: Any] { let cb = onPerf; DispatchQueue.main.async { cb?(d) } }
                return
            }
            if message.name == "lds3d" {
                guard let d = message.body as? [String: Any] else { report3D(true); return }
                let cb = on3DEvent
                DispatchQueue.main.async { cb?(d) }
                return
            }
            if message.name == "ldsDeck" {
                guard let d = message.body as? [String: Any] else { return }
                if let i = (d["index"] as? NSNumber)?.intValue {
                    appliedSlide = i
                    onDeck?(.index(i))
                }
                if let list = d["slides"] as? [[String: Any]] {
                    onDeck?(.slides(list.map { Deck.SlideInfo(title: $0["title"] as? String ?? "", notes: $0["notes"] as? String ?? "") }))
                }
                return
            }
            guard let d = message.body as? [String: Any] else { return }
            if d["drag"] != nil || d["tree"] != nil || d["component"] != nil { onEdit?(d); return }
            onPick?(WebPreview.selection(from: d))
        }
    }
}


/// Holds the preview's web view, plus a cover while a page loads: a snapshot of the previous page on reloads,
/// or a spinner when there is no previous page to show.
final class PreviewContainer: NSView {
    let web: WKWebView
    private var cover: NSView?
    private var coverScale: CGFloat = 1       // the part of the view that is visible (zoomed-out documents), from the top left
    var hasCover: Bool { cover != nil }

    init(web: WKWebView) {
        self.web = web
        super.init(frame: .zero)
        addSubview(web)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        web.frame = bounds
        cover?.frame = coverFrame
    }

    private var coverFrame: NSRect {
        let w = bounds.width * coverScale, h = bounds.height * coverScale
        return NSRect(x: 0, y: isFlipped ? 0 : bounds.height - h, width: w, height: h)
    }

    func showCover(_ image: NSImage) {
        let v = NSImageView()
        v.image = image
        v.imageScaling = .scaleAxesIndependently
        install(v, scale: 1)
    }

    func showSpinner(scale: CGFloat) {
        let v = NSHostingView(rootView: PreviewLoading())
        v.sizingOptions = []                  // takes the preview's size, never asks for its own
        install(v, scale: scale)
    }

    private func install(_ v: NSView, scale: CGFloat) {
        cover?.removeFromSuperview()
        coverScale = scale
        cover = v
        v.frame = coverFrame
        addSubview(v)
    }

    func hideCover() {
        guard let c = cover else { return }
        cover = nil
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = c is NSImageView ? 0.14 : 0.45     // spinner → page is a gentler cross-fade
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            c.animator().alphaValue = 0
        }, completionHandler: { c.removeFromSuperview() })
    }
}


// MARK: - Offscreen rendering (screenshots + render checks)

/// Renders a design in a hidden web view to take screenshots and collect render problems.
@MainActor
final class DesignSnapshotter: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    struct Result {
        var desktop: [Data] = []       // PNG tiles, 1280×800 each, top to bottom
        var mobile: Data?              // PNG: 390px-wide screens side by side
        var issues: [String] = []
    }

    private let window: NSWindow
    private let web: WKWebView
    private var issues: [String] = []
    private var loadDone: (() -> Void)?

    /// `liveFrames`: let the page's animation frames run (WebGL, canvas, script animations); off for motion designs,
    /// which pause their own timeline.
    private init(liveFrames: Bool = true) {
        let config = WKWebViewConfiguration()
        let ucc = WKUserContentController()
        ucc.addUserScript(WKUserScript(source: errorCaptureJS, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        if liveFrames { ucc.addUserScript(OffscreenShim.script) }
        config.userContentController = ucc
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: 1280, height: 800), configuration: config)
        window = OffscreenWindow(contentRect: NSRect(x: -30000, y: -30000, width: 1280, height: 800),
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

    /// Screenshots at desktop and mobile width, plus render problems.
    static func capture(_ html: String, mobile: Bool = true) async -> Result {
        let s = DesignSnapshotter()
        defer { s.close() }
        var r = Result()
        await s.load(html, size: NSSize(width: 1280, height: 800))
        r.desktop = await s.tiles(max: 4).compactMap { s.png($0, width: 1280, height: 800) }
        if mobile {
            await s.load(html, size: NSSize(width: 390, height: 844))
            if await s.js("document.documentElement.scrollWidth > window.innerWidth + 1") as? Bool == true {
                s.issues.append("The page scrolls horizontally on a 390px-wide phone screen (something is wider than the viewport).")
            }
            r.mobile = s.strip(await s.tiles(max: 3), width: 390, height: 844)
        }
        r.issues = s.issues
        return r
    }

    /// Screens at one width for Claude's screenshot tool: desktop = one PNG per 1280×800 screen (up to 4),
    /// mobile = one PNG with up to 3 screens side by side.
    static func screens(_ html: String, mobile: Bool, liveFrames: Bool = true) async -> (images: [Data], issues: [String]) {
        let s = DesignSnapshotter(liveFrames: liveFrames)
        defer { s.close() }
        if mobile {
            await s.load(html, size: NSSize(width: 390, height: 844))
            if await s.js("document.documentElement.scrollWidth > window.innerWidth + 1") as? Bool == true {
                s.issues.append("The page scrolls horizontally on a 390px-wide phone screen (something is wider than the viewport).")
            }
            return (s.strip(await s.tiles(max: 3), width: 390, height: 844).map { [$0] } ?? [], s.issues)
        }
        await s.load(html, size: NSSize(width: 1280, height: 800))
        return (await s.tiles(max: 4).compactMap { s.png($0, width: 1280, height: 800) }, s.issues)
    }

    /// Only the render problems (no screenshots): JS errors and failed loads at desktop width.
    static func issues(_ html: String) async -> [String] {
        let s = DesignSnapshotter()
        defer { s.close() }
        await s.load(html, size: NSSize(width: 1280, height: 800))
        try? await Task.sleep(for: .seconds(1))
        return s.issues
    }

    private func load(_ html: String, size: NSSize) async {
        window.setContentSize(size)
        web.frame = NSRect(origin: .zero, size: size)
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            var resumed = false
            let finish = { if !resumed { resumed = true; c.resume() } }
            loadDone = finish
            web.loadHTMLString(html, baseURL: URL(string: "https://preview.local/"))
            Task { @MainActor in try? await Task.sleep(for: .seconds(12)); finish() }
        }
        loadDone = nil
        try? await Task.sleep(for: .milliseconds(900))   // web fonts, images, entrance animations
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loadDone?() }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { loadDone?() }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { loadDone?() }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        // Only the initial load; never follow links.
        decisionHandler(action.navigationType == .other ? .allow : .cancel)
    }

    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let m = message.body as? String, !issues.contains(m), issues.count < 15 else { return }
        issues.append(m)
    }

    private func js(_ script: String) async -> Any? {
        await withCheckedContinuation { c in
            web.evaluateJavaScript(script) { v, _ in c.resume(returning: v) }
        }
    }

    /// Scrolls through the page one viewport at a time and snapshots each.
    private func tiles(max: Int) async -> [NSImage] {
        let vh = web.frame.height
        let total = (await js("Math.max(document.documentElement.scrollHeight, document.body ? document.body.scrollHeight : 0)") as? Double) ?? Double(vh)
        let n = min(max, Swift.max(1, Int(ceil(total / Double(vh)))))
        var out: [NSImage] = []
        for i in 0..<n {
            _ = await js("window.scrollTo(0, \(Double(i) * Double(vh)))")
            try? await Task.sleep(for: .milliseconds(350))
            let img: NSImage? = await withCheckedContinuation { c in
                web.takeSnapshot(with: nil) { img, _ in c.resume(returning: img) }
            }
            if let img { out.append(img) }
        }
        _ = await js("window.scrollTo(0, 0)")
        return out
    }

    /// Draws images into one bitmap at 1× (keeps screenshots small for Claude).
    private func compose(_ images: [NSImage], width: Int, height: Int, gap: Int) -> Data? {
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
        for (i, img) in images.enumerated() {
            img.draw(in: NSRect(x: i * (width + gap), y: 0, width: width, height: height))
        }
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }

    private func png(_ img: NSImage, width: Int, height: Int) -> Data? { compose([img], width: width, height: height, gap: 0) }
    private func strip(_ imgs: [NSImage], width: Int, height: Int) -> Data? { compose(imgs, width: width, height: height, gap: 24) }
}

extension WKWebView {
    /// Zoom for the preview. Normally `pageZoom` (the page lays out at frame ÷ zoom CSS px). Zoomed out, WebKit bumps text
    /// below a minimum size, so a document reflows and breaks. With `scaleOnly` the page lays out at the view's own size and
    /// WebKit only scales the picture of it, so nothing reflows; the caller then makes the view `1/zoom` times larger.
    func applyZoom(_ zoom: CGFloat, scaleOnly: Bool) {
        let set = NSSelectorFromString("_setViewScale:"), get = NSSelectorFromString("_viewScale")
        typealias Getter = @convention(c) (AnyObject, Selector) -> Double
        typealias Setter = @convention(c) (AnyObject, Selector, Double) -> Void
        let canScale = responds(to: set) && responds(to: get)
        let useScale = scaleOnly && zoom < 1 && canScale
        let target = useScale ? Double(zoom) : 1
        if canScale {
            let current = unsafeBitCast(method(for: get), to: Getter.self)(self, get)
            if abs(current - target) > 0.0001 { unsafeBitCast(method(for: set), to: Setter.self)(self, set, target) }
        }
        let page = useScale ? 1 : zoom
        if pageZoom != page { pageZoom = page }
    }
}

/// The preview's web view. Zoomed in on a document, the canvas around it scrolls sideways; the page itself can't, so
/// sideways trackpad or wheel scrolling is handed on to the canvas instead of being swallowed here.
final class PreviewWebView: WKWebView {
    var passesSidewaysScroll = false
    /// Pages don't reliably hear that the pointer left the view, so the view tells them.
    private final class Exit: NSResponder {
        weak var web: WKWebView?
        override func mouseExited(with event: NSEvent) { web?.evaluateJavaScript("dispatchEvent(new Event('ldsleave'))") }
    }
    private let exit = Exit()
    private var exitArea: NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let exitArea { removeTrackingArea(exitArea) }
        exit.web = self
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: exit)
        addTrackingArea(area)
        exitArea = area
    }
    var onArrow: ((Int) -> Void)?
    override func keyDown(with event: NSEvent) {
        if let onArrow, event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty {
            if event.keyCode == 123 { onArrow(-1); return }
            if event.keyCode == 124 { onArrow(1); return }
        }
        super.keyDown(with: event)
    }
    override func scrollWheel(with event: NSEvent) {
        if passesSidewaysScroll, abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY), let next = nextResponder {
            next.scrollWheel(with: event)
        } else {
            super.scrollWheel(with: event)
        }
    }
}
