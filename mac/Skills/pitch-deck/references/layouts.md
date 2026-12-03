# Pitch deck layouts

Every slide is a 1920×1080 `<section class="slide …" data-title="…">` directly inside `<body>`, ending with `<aside class="notes">`. Copy the style base into your single `<style>` block, rewrite the tokens, then paste and fill the slides. All sizes are px.

## Style base

```css
:root {
  /* Rewrite all of these for the brief. */
  --bg: #f5f6f8;  --surface: #ffffff;  --fg: #121418;  --muted: #5b6270;
  --border: #dde1e7;  --accent: #2b59e6;  --on-accent: #ffffff;
  --font-display: "Instrument Sans", system-ui, sans-serif;
  --font-body: "Inter", system-ui, sans-serif;
  --font-mono: "JetBrains Mono", ui-monospace, monospace;
  --m: 120px;          /* slide margin */
}
* { box-sizing: border-box; }
body { margin: 0; font-family: var(--font-body); -webkit-font-smoothing: antialiased; }
.slide { position: relative; width: 1920px; height: 1080px; overflow: hidden; padding: var(--m);
  display: flex; flex-direction: column; gap: 40px; }
.slide.light  { background: var(--bg); color: var(--fg); }
.slide.dark   { background: var(--fg); color: var(--bg); --muted: color-mix(in oklch, var(--bg) 62%, var(--fg)); --border: color-mix(in oklch, var(--bg) 18%, var(--fg)); }
.slide.accent { background: var(--accent); color: var(--on-accent); --muted: color-mix(in oklch, var(--on-accent) 75%, var(--accent)); --border: color-mix(in oklch, var(--on-accent) 30%, var(--accent)); }
.slide.center { justify-content: center; align-items: center; text-align: center; }
.slide.bottom { justify-content: flex-end; }
.eyebrow { font: 500 24px/1 var(--font-mono); letter-spacing: .08em; text-transform: uppercase; color: var(--muted); margin: 0; }
.h-hero { font: 600 136px/1.0 var(--font-display); letter-spacing: -0.035em; margin: 0; max-width: 16ch; text-wrap: balance; }
.h-xl   { font: 600 84px/1.06 var(--font-display); letter-spacing: -0.025em; margin: 0; max-width: 22ch; text-wrap: balance; }
.h-md   { font: 600 40px/1.15 var(--font-display); letter-spacing: -0.015em; margin: 0; }
.lead   { font-size: 36px; line-height: 1.4; color: var(--muted); margin: 0; max-width: 40ch; text-wrap: pretty; }
.body   { font-size: 30px; line-height: 1.45; margin: 0; }
.meta   { font: 22px/1.3 var(--font-mono); color: var(--muted); }
.num    { font-family: var(--font-mono); font-variant-numeric: tabular-nums; }
.stat   { font: 600 300px/0.9 var(--font-display); letter-spacing: -0.05em; }
.grow   { flex: 1; min-height: 0; }
.cols-2 { display: grid; grid-template-columns: 1fr 1fr; gap: 96px; }
.cols-3 { display: grid; grid-template-columns: repeat(3, 1fr); gap: 64px; }
.split  { display: grid; grid-template-columns: 1fr 1fr; gap: 96px; align-items: center; height: 100%; }
.rule-top { border-top: 2px solid var(--fg); padding-top: 28px; }
.slide.dark .rule-top, .slide.accent .rule-top { border-color: currentColor; }
.foot   { position: absolute; left: var(--m); right: var(--m); bottom: 56px; display: flex; justify-content: space-between; }
.ph     { border: 2px dashed var(--border); border-radius: 16px; display: grid; place-items: center; color: var(--muted); font: 24px var(--font-mono); }
.notes  { display: none; }
```

Put the company name and slide number in `.foot` on content slides (`<div class="foot meta"><span>Acme</span><span>04</span></div>`), not on the cover or closing slide.

---

## 1. Cover (`light` or `dark`)
```html
<section class="slide light bottom" data-title="Cover">
  <p class="eyebrow">Acme · Seed round · March 2027</p>
  <h1 class="h-hero">Sync that ships only what changed.</h1>
  <p class="lead">Delta sync for creative teams moving terabytes a week.</p>
  <aside class="notes">…</aside>
</section>
```

## 2. Big statement (`dark` or `accent`): problem, insight, recommendation
```html
<section class="slide dark center" data-title="Problem">
  <p class="eyebrow">The problem</p>
  <h2 class="h-xl">Video teams re-upload the same 400 GB every time one frame changes.</h2>
  <aside class="notes">…</aside>
</section>
```

## 3. Body (eyebrow + headline + lead): the workhorse, use 3–5 times and vary the surface
```html
<section class="slide light" data-title="Why now">
  <p class="eyebrow">Why now</p>
  <h2 class="h-xl">Three shifts made this market real in 24 months.</h2>
  <div class="cols-3 grow" style="align-content:end">
    <div class="rule-top"><h3 class="h-md">Remote post-production</h3><p class="body" style="color:var(--muted)">…</p></div>
    <div class="rule-top"><h3 class="h-md">…</h3><p class="body" style="color:var(--muted)">…</p></div>
    <div class="rule-top"><h3 class="h-md">…</h3><p class="body" style="color:var(--muted)">…</p></div>
  </div>
  <aside class="notes">…</aside>
</section>
```

## 4. Big stat: one number per slide
```html
<section class="slide light" data-title="Traction">
  <p class="eyebrow">Traction</p>
  <div class="grow" style="display:flex;align-items:flex-end;gap:64px">
    <span class="stat num" style="color:var(--accent)">3,184</span>
    <p class="lead" style="padding-bottom:28px">paying teams, up from 410 a year ago. No paid acquisition.</p>
  </div>
  <aside class="notes">…</aside>
</section>
```

## 5. Image + text: product, demo moment
```html
<section class="slide light" data-title="Product">
  <div class="split">
    <div style="display:flex;flex-direction:column;gap:32px">
      <p class="eyebrow">How it works</p>
      <h2 class="h-xl">Change a frame, ship a frame.</h2>
      <p class="lead">…</p>
    </div>
    <!-- Product UI built in HTML/CSS, or an image. Fill the column. -->
    <div class="ph" style="height:720px">Product UI</div>
  </div>
  <aside class="notes">…</aside>
</section>
```

## 6. Pipeline (numbered steps)
```html
<section class="slide light" data-title="How it works">
  <p class="eyebrow">How it works</p>
  <h2 class="h-xl">From upload to delivery in three steps.</h2>
  <div class="cols-3 grow" style="align-content:center">
    <div><span class="num" style="font-size:96px;color:var(--accent)">01</span><h3 class="h-md">…</h3><p class="body" style="color:var(--muted)">…</p></div>
    <div><span class="num" style="font-size:96px;color:var(--accent)">02</span><h3 class="h-md">…</h3><p class="body" style="color:var(--muted)">…</p></div>
    <div><span class="num" style="font-size:96px;color:var(--accent)">03</span><h3 class="h-md">…</h3><p class="body" style="color:var(--muted)">…</p></div>
  </div>
  <aside class="notes">…</aside>
</section>
```

## 7. Chart (inline SVG)
Bar or line chart drawn with SVG at about 1680×600. Label axes at 22px or larger, label the last value directly, one accent series with the rest in `--muted`. Headline states what the chart proves.
```html
<section class="slide light" data-title="Revenue">
  <p class="eyebrow">Revenue</p>
  <h2 class="h-xl">ARR tripled in 12 months.</h2>
  <svg class="grow" viewBox="0 0 1680 600" role="img" aria-label="…"><!-- bars/lines from the brief's numbers --></svg>
  <aside class="notes">…</aside>
</section>
```

## 8. Comparison (before/after, us vs them, options)
```html
<section class="slide light" data-title="Competition">
  <p class="eyebrow">Landscape</p>
  <h2 class="h-xl">Everyone else syncs files. We sync changes.</h2>
  <div class="cols-2 grow" style="align-content:end">
    <div class="rule-top" style="border-color:var(--border)"><p class="meta">Others</p><p class="body">…</p></div>
    <div class="rule-top" style="border-color:var(--accent)"><p class="meta" style="color:var(--accent)">Acme</p><p class="body">…</p></div>
  </div>
  <aside class="notes">…</aside>
</section>
```
For three or more competitors, use a table or a 2×2 positioning grid drawn with CSS.

## 9. Quote (once per deck at most)
```html
<section class="slide dark center" data-title="Customer">
  <p class="h-xl" style="max-width:26ch">“We cut our transfer bill by 80% in the first month.”</p>
  <p class="meta">Head of Post, Northlight Studios</p>
  <aside class="notes">…</aside>
</section>
```

## 10. Team / timeline
```html
<section class="slide light" data-title="Team">
  <p class="eyebrow">Team</p>
  <h2 class="h-xl">Built by people who ran post-production pipelines.</h2>
  <div class="cols-3 grow" style="align-content:end">
    <div><div class="ph" style="width:160px;height:160px;border-radius:50%"></div><h3 class="h-md" style="margin-top:24px">…</h3><p class="body" style="color:var(--muted)">CEO · ex-…</p></div>
    <!-- … -->
  </div>
  <aside class="notes">…</aside>
</section>
```
Timeline: a horizontal rule with 4–6 dated markers, each with a `.meta` date and a `.body` milestone.

## 11. Close / ask (`accent` or `dark`)
```html
<section class="slide accent bottom" data-title="The ask">
  <p class="eyebrow">The ask</p>
  <h2 class="h-hero">Raising $4M to reach 10,000 teams.</h2>
  <p class="lead">18 months of runway · founders@acme.example</p>
  <aside class="notes">…</aside>
</section>
```
