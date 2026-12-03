# Landing page checklist

P0 must all pass before you reply. P1 should pass. Adapted from Open Design (Apache-2.0).

## P0
- [ ] The `:root` tokens were rewritten for this brief. The seed's placeholder palette and fonts are not what shipped.
- [ ] No raw hex/rgb colours outside `:root`, except inside SVG illustrations. Derived tones use `color-mix()` of the tokens.
- [ ] Headings use the display font; Inter, Roboto, Arial or plain system-ui are not the display face of a branded page.
- [ ] Accent appears at most twice per screen.
- [ ] No purple/indigo gradient backgrounds, no gradient text, no glowing blobs. No warm beige/cream/peach page canvas unless the brand calls for it.
- [ ] No emoji as icons. No icon next to every heading. No rounded card with a coloured left border.
- [ ] No invented marketing claims ("10× faster", "99.9% uptime", "Trusted by 10,000 teams") unless the user gave them. Use something concrete and honest instead, or a clearly labelled placeholder.
- [ ] No filler: no lorem ipsum, no "Feature One", no "Unlock your potential". Every headline says something specific.
- [ ] No real company logos as fake social proof. Invented brands only, as text wordmarks.
- [ ] Every link and button does something. No dead `href="#"`.
- [ ] No horizontal scroll at 375px. Grids collapse on purpose; the nav becomes a menu.

## P1
- [ ] One section that only this product could have.
- [ ] Section rhythm alternates. No two identical layouts back to back.
- [ ] Headlines under 14 words; lead text two sentences at most.
- [ ] CTAs say what happens ("Start a free trial", not "Get started").
- [ ] Figures use `.num` (tabular numbers).
- [ ] One image style across the page.
- [ ] Hover, focus-visible and active states on every interactive element.

## Two-second test
If it looks like every AI startup homepage this month, replace one generic section with a concrete example of the product's real output, and remove one accent.
