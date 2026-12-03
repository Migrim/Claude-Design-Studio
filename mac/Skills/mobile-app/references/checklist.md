# Mobile app checklist

P0 must all pass before you reply. Adapted from Open Design (Apache-2.0).

## P0
- [ ] The frame is intact: Dynamic Island, status bar with signal/wifi/battery SVGs, home indicator.
- [ ] The `:root` tokens were rewritten for this app (not the seed's placeholders).
- [ ] Every screen does one job. No screen splices feed + checkout + profile together.
- [ ] Every tab, row and button that implies navigation has `data-go`, and every pushed screen has a working back button (`data-back`).
- [ ] Exactly one screen has `is-active` at load.
- [ ] Touch targets are at least 44×44px. Body text 15px or larger.
- [ ] No emoji as icons; icons are consistent inline SVG strokes.
- [ ] No lorem ipsum or "Item 1 / Item 2". Content is specific to the app.
- [ ] Content scrolls inside `.content`; the status bar and tab bar stay put. Nothing overflows the 390px screen horizontally.

## P1
- [ ] Accent at most twice per screen (active tab + one primary action).
- [ ] Large title on top-level screens, compact title with back chevron on pushed screens.
- [ ] Realistic states: an empty or loading state where it would happen, a confirmation after a primary action.
- [ ] Numbers, times and prices use `.num`.
- [ ] Images are placeholders with a treatment or picsum.photos photos with `object-fit: cover`, never broken.
