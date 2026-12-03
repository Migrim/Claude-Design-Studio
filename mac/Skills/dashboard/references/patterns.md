# Dashboard patterns

Rewrite the tokens for the brief. Everything else is a starting point, not a template to copy verbatim.

## Tokens and base
```css
:root {
  --bg: #f6f7f9; --surface: #ffffff; --sunken: #eef0f3; --fg: #14171c; --muted: #636b78;
  --border: #e2e5ea; --accent: #2d5be3;
  --ok: #1f8a4c; --warn: #b7791f; --bad: #c93c37; --info: #2d6fd1;
  --font: "Inter", system-ui, sans-serif; --mono: "JetBrains Mono", ui-monospace, monospace;
  --r: 8px; --h: 34px;  /* control height */
}
body { margin: 0; background: var(--bg); color: var(--fg); font: 14px/1.45 var(--font); font-variant-numeric: tabular-nums; }
.num { font-variant-numeric: tabular-nums; text-align: right; }
.id  { font-family: var(--mono); font-size: 12px; color: var(--muted); }
```

## Shell A: sidebar + topbar
```html
<div class="app" style="display:grid;grid-template-columns:232px 1fr;min-height:100vh">
  <aside class="side"><!-- logo mark + product name, nav groups with 13px uppercase labels, items with icon + label + optional count, workspace switcher at the bottom --></aside>
  <div>
    <header class="top"><!-- breadcrumb / page title · search (⌘K hint) · date range · primary action · avatar --></header>
    <main class="view" data-view="overview"><!-- … --></main>
    <main class="view" data-view="customers" hidden><!-- … --></main>
  </div>
</div>
```
Sidebar 232px; active item with a sunken background and fg text, not an accent fill. Under 900px the sidebar collapses behind a menu button.

## Shell B: topbar only
A 56px bar with product, 3–6 tabs, date range and actions; content max-width 1440px with 24–32px gutters.

## KPI row
```html
<section class="kpis" style="display:grid;grid-template-columns:repeat(4,1fr);gap:1px;background:var(--border);border:1px solid var(--border);border-radius:var(--r);overflow:hidden">
  <div style="background:var(--surface);padding:20px">
    <div style="color:var(--muted);font-size:13px">Net revenue</div>
    <div style="font-size:30px;font-weight:600;letter-spacing:-.02em;margin-top:6px">€482,190</div>
    <div style="font-size:12px;margin-top:4px"><span style="color:var(--ok)">▲ 8.4%</span> <span style="color:var(--muted)">vs last 30 days</span></div>
    <!-- optional 7–30 point sparkline SVG, 100% × 32px -->
  </div>
  <!-- … -->
</section>
```
Hairline grid, no shadows. 3–5 KPIs; the most important first.

## Chart card
Card with a title, a one-line takeaway in muted text, a segmented control (7d / 30d / 90d) and the SVG. Gridlines in `--border`, axis labels 12px muted, the highlighted series in `--accent` at 2px, area fill at 10% alpha. Hover shows a crosshair and a tooltip with exact values.

## Table
```html
<div class="card">
  <div class="toolbar"><!-- search input · filter chips (Status, Owner, Plan) · "Clear" · result count · export --></div>
  <table>
    <thead><tr><th><input type="checkbox" aria-label="Select all"></th><th data-sort="name">Customer</th><th data-sort="mrr" class="num">MRR</th><th>Status</th><th data-sort="date">Renewal</th></tr></thead>
    <tbody><!-- rendered from the data array --></tbody>
  </table>
  <div class="pager"><!-- "1–25 of 142" · prev/next --></div>
</div>
```
Sticky header, 44px rows, hover row tint, clickable rows open the drawer. Sorted column shows an arrow. Status pill: 6px dot + text on a 10% tinted background.

## Detail drawer
480px panel from the right over a dimmed backdrop; header with name, ID and status, then sections (summary key/value grid, activity timeline, related items), footer with actions. Esc and backdrop click close it.

## States
- Empty filter result: a short sentence saying what matched nothing and a "Clear filters" button.
- Loading: skeleton rows for 400–600ms after changing the date range.
- Toasts: bottom-right, 3 seconds, with Undo for destructive actions.
