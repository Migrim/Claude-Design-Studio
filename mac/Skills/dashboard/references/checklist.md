# Dashboard checklist

P0 must all pass before you reply.

## P0
- [ ] The data lives in one JS array and everything (table, KPIs, charts, counts) is rendered from it. Totals agree with each other.
- [ ] Search, filters, sort, date range, row → drawer and sidebar navigation all work. No dead controls.
- [ ] Numbers right-aligned with tabular-nums; currency and units consistent.
- [ ] Every KPI has a comparison period and direction.
- [ ] Status is shown with text, not colour alone. Body text meets 4.5:1 contrast.
- [ ] Colour is spent on meaning: status, one highlighted series, the primary action. No decorative gradients.
- [ ] Realistic, varied data: different name lengths, amounts that aren't round, dates spread out, a few failed/pending items.
- [ ] No horizontal page scroll at 1280px; wide tables scroll inside their card. Under 900px the sidebar collapses.
- [ ] No JS errors on load or when clicking through.

## P1
- [ ] The first thing on the screen answers the main question.
- [ ] Consistent control heights and one primary button per view.
- [ ] An empty state, a loading state and a toast exist somewhere in the flow.
- [ ] Keyboard: focus-visible rings, Esc closes overlays, / or ⌘K focuses search.
