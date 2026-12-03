---
name: dashboard
description: Dashboards, admin panels, analytics, internal tools and data-heavy app screens (tables, KPIs, charts, filters, settings). App-shell layouts, component patterns, working interactions and a checklist.
types: prototype
---

# Dashboard and tool UI

Information density is the feature. Build a working tool, not a poster of one: filters filter, tables sort, rows open details, numbers add up.

## Files
- `assets/template.html`: the seed, a working app: sidebar + topbar shell, KPI row with period comparison, SVG bar chart, split bars, a sortable/searchable/filterable table with bulk select, detail drawer, date range, toasts, light/dark. Everything renders from one `DATA` array. Read it through the end of the `<script>`.
- `references/patterns.md`: app shells, KPI rows, tables, charts, filters, detail drawers, empty/loading states, with markup and CSS.
- `references/checklist.md`: run before you reply.

## Workflow
0. **Start from the seed.** Copy `assets/template.html` and change the domain, not the mechanics: tokens, `DATA` (keep 40+ varied rows), labels, KPI definitions, columns, the drawer's fields, the sidebar views. Delete what the product doesn't need; don't leave the seed's demo labels ("Orders", "Product name") behind.
1. **The job.** Who opens this every morning, and what is the one question it answers in 5 seconds? That answer is the first thing on the screen, top left.
2. **Direction.** Calm and neutral foundations; colour is for meaning (status, the one series that matters, the primary action). Choose light or dark from the context (ops/monitoring often dark, finance/admin often light). One sans family with tabular numbers is right here; a mono for IDs and timestamps.
3. **Shell.** Pick a shell from `patterns.md`: sidebar + topbar for multi-section tools, topbar-only for single-purpose dashboards.
4. **Data first.** Before writing markup, write the dataset as a JS array (20–60 realistic rows with varied names, amounts, dates, statuses). Render the table, KPIs and charts from it, so totals agree and filters really work.
5. **Interactions.** Search and filter the rows, sort by column header, open a row in a detail drawer, switch date range (and re-render KPIs and charts), select rows for a bulk action with a confirmation toast. Sidebar items switch views.
6. **Check** with `references/checklist.md`.

## Rules
- KPIs show value, change against a stated period and direction, never a naked number.
- Charts: inline SVG, built from the data array. One highlighted series, others muted. Label directly instead of using a legend when there are 3 series or fewer.
- Tables: right-align numbers, tabular-nums, 40–48px rows, sticky header, status as small coloured pills with text (never colour alone).
- Consistent control heights (32 or 36px), one primary button per view.
- Show at least one realistic edge: an empty filter result, a failed item, a pending state.
