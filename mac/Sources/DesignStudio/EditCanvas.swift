/// Edit mode inside the preview, on top of the inspector: drag handles on the selected element, a preview of
/// :hover / :focus / :active, and the element tree for the Layers list.
let editCanvasJS = """
(() => {
  if (window.__ldsDrawn) return;
  const q = (s) => { try { return [...document.querySelectorAll(s)]; } catch (e) { return []; } };

  // ---- drag handles ----
  const px = (cs, p) => parseFloat(cs.getPropertyValue(p)) || 0;
  const KINDS = {   // handle → property, how the drag changes it
    'width': (v, dx, dy) => v + dx, 'height': (v, dx, dy) => v + dy, 'size': null,
    'border-radius': (v, dx, dy) => v + (dx + dy) / 2,
    'padding-top': (v, dx, dy) => v + dy, 'padding-bottom': (v, dx, dy) => v - dy,
    'padding-left': (v, dx, dy) => v + dx, 'padding-right': (v, dx, dy) => v - dx,
    'margin-top': (v, dx, dy) => v - dy, 'margin-bottom': (v, dx, dy) => v + dy,
    'margin-left': (v, dx, dy) => v - dx, 'margin-right': (v, dx, dy) => v + dx,
  };
  let drag = null, held = null, tip = null, guideLayer = null;
  const drawGuides = (list) => {
    if (!list.length) { guideLayer?.remove(); guideLayer = null; return; }
    if (!guideLayer || !guideLayer.isConnected) { guideLayer = document.createElement('div'); guideLayer.setAttribute('data-lds-ui', ''); document.documentElement.appendChild(guideLayer); }
    guideLayer.innerHTML = list.map(g => g.x !== undefined
      ? `<div style="position:fixed;pointer-events:none;z-index:2147483646;left:${g.x}px;top:0;bottom:0;width:1px;background:#ff3b7f"></div>`
      : `<div style="position:fixed;pointer-events:none;z-index:2147483646;top:${g.y}px;left:0;right:0;height:1px;background:#ff3b7f"></div>`).join('');
  };
  // Edges and centres other elements offer to snap to: siblings, and the parent's own edges and middle.
  const candidates = (el) => {
    const x = [], y = [], par = el.parentElement;
    const add = (r) => { x.push(r.left, r.right, r.left + r.width / 2); y.push(r.top, r.bottom, r.top + r.height / 2); };
    if (par) { [...par.children].forEach(k => { if (k !== el && !k.hasAttribute('data-lds-ui')) add(k.getBoundingClientRect()); }); add(par.getBoundingClientRect()); }
    return { x, y };
  };
  const showTip = (text, x, y) => {
    if (!tip || !tip.isConnected) {
      tip = document.createElement('div'); tip.setAttribute('data-lds-ui', '');
      tip.style.cssText = 'position:fixed;pointer-events:none;z-index:2147483647;background:#111;color:#fff;font:600 11px/1 -apple-system,system-ui;padding:5px 7px;border-radius:5px;white-space:nowrap';
      document.documentElement.appendChild(tip);
    }
    tip.textContent = text; tip.style.left = (x + 12) + 'px'; tip.style.top = (y + 12) + 'px';
  };
  const move = (e) => {
    if (!drag) return;
    e.preventDefault(); e.stopPropagation();
    const dx = e.clientX - drag.x, dy = e.clientY - drag.y;
    if (!drag.moved && Math.abs(dx) + Math.abs(dy) < 2) return;
    drag.moved = true;
    window.__ldsFade?.();
    const names = drag.kind === 'size' ? ['width', 'height'] : [drag.kind];
    drag.props = {}; const guides = [];
    for (const p of names) {
      let v = Math.round(KINDS[p](drag.start[p], dx, dy));
      if (!p.startsWith('margin')) v = Math.max(0, v);
      if ((p === 'width' || p === 'height') && !e.shiftKey) {   // snap the moving edge to nearby edges and centres; ⇧ turns it off
        const horiz = p === 'width', at = horiz ? drag.rect.left : drag.rect.top, pad = horiz ? drag.start['padding-left'] + drag.start['padding-right'] : drag.start['padding-top'] + drag.start['padding-bottom'];
        const box = getComputedStyle(drag.el).boxSizing === 'border-box' ? 0 : pad;
        const edge = at + v + box, near = drag.cands[horiz ? 'x' : 'y'].reduce((b, c) => Math.abs(c - edge) < Math.abs(b - edge) ? c : b, Infinity);
        if (Math.abs(near - edge) <= 6) { v = Math.max(0, Math.round(near - at - box)); guides.push(horiz ? { x: near } : { y: near }); }
      }
      drag.props[p] = v + 'px';
      drag.el.style.setProperty(p, v + 'px', 'important');
    }
    drawGuides(guides);
    showTip(Object.entries(drag.props).map(([k, v]) => k + ' ' + v).join('  '), e.clientX, e.clientY);
    window.__ldsRedraw();
  };
  const up = (e) => {
    if (!drag) return;
    e.preventDefault(); e.stopPropagation();
    removeEventListener('mousemove', move, true); removeEventListener('mouseup', up, true);
    const d = drag; drag = null; tip?.remove(); drawGuides([]);
    window.__ldsDragging = false;
    window.__ldsDragged = true; setTimeout(() => { window.__ldsDragged = false; }, 50);   // swallow the click that follows
    if (!d.moved) return;
    held = d;
    window.webkit.messageHandlers.lds.postMessage({ drag: d.props });
  };
  // The app has applied the change as CSS: take the temporary inline styles off again.
  window.__ldsDragDone = () => {
    if (!held) return;
    held.el.getAttribute('style');   // WebKit writes the attribute late; without this, removing it leaves style=""
    if (held.style === null) held.el.removeAttribute('style'); else held.el.setAttribute('style', held.style);
    held = null;
    window.__ldsRedraw();
  };
  const begin = (kind, el) => (e) => {
    e.preventDefault(); e.stopPropagation();
    window.__ldsDragDone();
    const cs = getComputedStyle(el), start = {};
    for (const p of Object.keys(KINDS)) if (p !== 'size') start[p] = px(cs, p === 'border-radius' ? 'border-top-left-radius' : p);
    drag = { kind, el, start, rect: el.getBoundingClientRect(), cands: candidates(el), x: e.clientX, y: e.clientY, style: el.getAttribute('style'), props: {}, moved: false };
    window.__ldsDragging = true;
    addEventListener('mousemove', move, true); addEventListener('mouseup', up, true);
  };
  window.__ldsDrawn = (el, layer, editing) => {
    layer.setAttribute('data-lds-ui', '');
    for (const other of q(window.__ldsPeerSel || '').slice(0, 60)) {
      if (other === el) continue;
      const o = other.getBoundingClientRect(), b = document.createElement('div');
      b.style.cssText = `position:fixed;left:${o.left}px;top:${o.top}px;width:${o.width}px;height:${o.height}px;border:1.5px dashed #0a84ff;border-radius:4px;box-sizing:border-box`;
      layer.appendChild(b);
    }
    if (!editing || el === document.body || el === document.documentElement) return;
    const r = el.getBoundingClientRect(), cx = r.left + r.width / 2, cy = r.top + r.height / 2;
    // One visible handle, in the corner. The edges are invisible: drag the right or bottom one to resize,
    // or hold ⌥ and drag any edge for its padding.
    const add = (kind, x, y, w, h, cursor, title, side, visible) => {
      const d = document.createElement('div');
      d.setAttribute('data-ds-handle', kind);
      d.title = title;
      d.style.cssText = `position:fixed;pointer-events:auto;left:${x}px;top:${y}px;width:${w}px;height:${h}px;cursor:${cursor};box-sizing:border-box`
        + (visible ? ';background:#fff;border:1.5px solid #0a84ff;border-radius:2px' : '');
      d.addEventListener('mousedown', (e) => {
        const k = e.altKey && side ? 'padding-' + side : kind;
        if (k in KINDS) begin(k, el)(e); else { e.preventDefault(); e.stopPropagation(); }
      });
      layer.appendChild(d);
    };
    add('top-edge', r.left, r.top - 3, r.width, 6, 'default', '⌥ drag: padding', 'top');
    add('left-edge', r.left - 3, r.top, 6, r.height, 'default', '⌥ drag: padding', 'left');
    add('width', r.right - 3, r.top, 6, r.height, 'ew-resize', 'Drag: width · ⌥ drag: padding', 'right');
    add('height', r.left, r.bottom - 3, r.width, 6, 'ns-resize', 'Drag: height · ⌥ drag: padding', 'bottom');
    add('size', r.right - 4, r.bottom - 4, 9, 9, 'nwse-resize', 'Drag to resize', null, true);
  };

  // ---- states: copy every :hover (…) rule onto an attribute, and put the attribute on the element ----
  let state = '', target = '', mirror = null;
  window.__ldsMirror = () => {
    mirror?.remove(); mirror = null;
    if (!state) return;
    const re = new RegExp(':' + state + '(?![-\\\\w])', 'g'), out = [];
    const walk = (rules, wrap) => {
      for (const r of rules) {
        if (r.selectorText !== undefined) {
          re.lastIndex = 0;
          if (re.test(r.selectorText)) out.push(wrap(r.selectorText.replace(re, `[data-ds-state="${state}"]`) + ' { ' + r.style.cssText + ' }'));
        } else if (r.media && r.cssRules) {
          walk(r.cssRules, (css) => wrap(`@media ${r.media.mediaText} { ${css} }`));
        }
      }
    };
    for (const sheet of document.styleSheets) { try { walk(sheet.cssRules, (c) => c); } catch (e) {} }   // other sites' sheets can't be read
    mirror = document.createElement('style'); mirror.textContent = out.join('\\n');
    (document.head || document.documentElement).appendChild(mirror);
  };
  window.__ldsState = (sel, name) => {
    const els = name ? q(sel) : [];
    if (name === state && sel === target && els.every(e => e.getAttribute('data-ds-state') === name)) return;
    q('[data-ds-state]').forEach(e => e.removeAttribute('data-ds-state'));
    state = name; target = sel;
    els.forEach(e => e.setAttribute('data-ds-state', name));
    window.__ldsMirror();
    window.__ldsRedraw?.();
  };

  // ---- layers ----
  // Which slide or document page an element is on (-1 = none).
  const within = (el, what) => { const host = el.closest(what); return host ? [...document.querySelectorAll(what)].indexOf(host) : -1; };
  // Brings an element into view and rings it twice.
  window.__ldsHunt = (selector) => {
    const el = q(selector)[0];
    if (!el) return;
    if (!el.closest('section.slide')) el.scrollIntoView({ block: 'center', inline: 'nearest', behavior: 'smooth' });
    setTimeout(() => {
      const r = el.getBoundingClientRect();
      if (!r.width && !r.height) return;
      const ring = document.createElement('div');
      ring.setAttribute('data-lds-ui', '');
      ring.style.cssText = `position:fixed;pointer-events:none;z-index:2147483647;left:${r.left - 6}px;top:${r.top - 6}px;width:${r.width + 12}px;height:${r.height + 12}px;border:3px solid #0a84ff;border-radius:8px;box-sizing:border-box`;
      document.documentElement.appendChild(ring);
      ring.animate([{ opacity: 0, transform: 'scale(1.08)' }, { opacity: 1, transform: 'scale(1)' }, { opacity: 0 }], { duration: 700, iterations: 2 })
        .onfinish = () => ring.remove();
    }, 450);   // once the scroll has settled
  };
  window.__ldsTree = () => {
    const out = [];
    const walk = (el, depth) => {
      if (out.length >= 600 || /^(SCRIPT|STYLE|LINK|META|NOSCRIPT|TEMPLATE|BR)$/.test(el.tagName) || el.hasAttribute('data-lds-ui')) return;
      const kids = el.tagName.toLowerCase() === 'svg' ? [] : [...el.children];
      const text = [...el.childNodes].filter(n => n.nodeType === 3).map(n => n.textContent.trim()).join(' ').trim();
      const r = el.getBoundingClientRect();
      if (!r.width && !r.height && !kids.length && getComputedStyle(el).display !== 'none') return;   // our own empty overlays
      out.push({ selector: window.__ldsSel(el), depth, text: text.slice(0, 40), slide: within(el, 'section.slide'), page: within(el, '.page'),
        label: el.tagName.toLowerCase() + (el.id ? '#' + el.id : el.classList[0] ? '.' + el.classList[0] : '') });
      kids.forEach(k => walk(k, depth + 1));
    };
    [...(document.body?.children || [])].forEach(k => walk(k, 0));
    window.webkit.messageHandlers.lds.postMessage({ tree: out });
  };
  // The selected element as a standalone component: its markup and only the CSS that applies to it.
  // Where an element is in the page's source: its number among the elements of its kind.
  window.__ldsPlace = (el) => ({ tag: el.tagName.toLowerCase(), at: [...document.getElementsByTagName(el.tagName)].filter(n => !n.closest('[data-lds-ui]')).indexOf(el),
    cls: el.getAttribute('class') || '', id: el.id || '' });
  window.__ldsComponent = (sel) => {
    let el = null; try { el = document.querySelector(sel); } catch (e) {}
    if (!el) return;
    const kids = [el, ...el.querySelectorAll('*')];
    const hit = (txt) => { try { return kids.some(k => k.matches(txt)); } catch (e) { return false; } };
    const globalSel = /^(:root|html|body|\\*|::?(before|after)|\\*::?(before|after))$/;
    const out = [], names = new Set(), vars = [];
    const walk = (rules, wrap) => {
      for (const r of rules) {
        if (r.type === 1) {
          const parts = r.selectorText.split(',').map(x => x.trim());
          const keep = parts.filter(x => globalSel.test(x) || hit(x.replace(/::?(before|after|hover|focus|active|focus-visible|focus-within|placeholder|selection)\\b/g, '')));
          // Page-wide rules (body, html, :root) bring only variables, type and colour, never layout, so the component keeps its size.
          const pageWide = keep.some(x => /^(:root|html|body)$/.test(x));
          let css = r.style.cssText;
          if (pageWide) css = [...r.style].filter(n => /^(--|font|line-height$|color$)/.test(n)).map(n => n + ': ' + r.style.getPropertyValue(n) + ';').join(' ');
          if (keep.length && css) { out.push(wrap(keep.join(', ') + ' { ' + css + ' }')); const m = r.style.cssText.match(/animation(?:-name)?:\\s*([\\w-]+)/); if (m) names.add(m[1]); }
        } else if (r.type === 4 || r.type === 12) {
          const inner = []; walk(r.cssRules, (t) => { inner.push(t); return t; });
          if (inner.length) out.push((r.type === 4 ? '@media ' + r.conditionText : '@supports ' + r.conditionText) + ' {\\n' + inner.join('\\n') + '\\n}');
        } else if (r.type === 5) out.push(r.cssText);
      }
    };
    for (const sheet of document.styleSheets) {
      if (sheet.ownerNode && sheet.ownerNode.hasAttribute && sheet.ownerNode.hasAttribute('data-lds-ui')) continue;
      let rules; try { rules = sheet.cssRules; } catch (e) { continue; }
      walk(rules, (t) => t);
    }
    for (const sheet of document.styleSheets) {
      let rules; try { rules = sheet.cssRules; } catch (e) { continue; }
      for (const r of rules) if (r.type === 7 && names.has(r.name)) out.push(r.cssText);
    }
    const c = el.cloneNode(true);
    // A block keeps the width it had in the design (its parent decided it there), so it isn't stretched across the library.
    const rect = el.getBoundingClientRect(), cs0 = getComputedStyle(el);
    if (!/^inline/.test(cs0.display) && rect.width > 0) c.setAttribute('style', 'width:' + Math.round(rect.width) + 'px;max-width:100%;' + (c.getAttribute('style') || ''));
    [c, ...c.querySelectorAll('*')].forEach(n => { [...n.attributes].forEach(a => { if (/^data-lds|^data-ds-/.test(a.name)) n.removeAttribute(a.name); }); });
    c.setAttribute('data-component', '__ID__');
    window.webkit.messageHandlers.lds.postMessage({ component: { html: c.outerHTML, css: out.join('\\n'), label: el.tagName.toLowerCase() + (el.id ? '#' + el.id : el.classList[0] ? '.' + el.classList[0] : ''), text: (el.textContent || '').replace(/\\s+/g, ' ').trim().slice(0, 28), ...window.__ldsPlace(el) } });
  };
})();
"""
