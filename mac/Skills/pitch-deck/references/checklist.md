# Pitch deck checklist

P0 must all pass before you reply. Adapted from Open Design (Apache-2.0).

## P0
- [ ] Every slide is `<section class="slide light|dark|accent" data-title="…">` directly in `<body>`, with `<aside class="notes">` at the end.
- [ ] No navigation, counters, keyboard handlers, scaling code, vw/vh units or media queries. The app does all of that.
- [ ] Nothing overflows 1920×1080. Long headlines were shortened, not shrunk below the type scale.
- [ ] Never three slides in a row with the same surface. Decks of 8+ slides have at least one `dark` slide.
- [ ] The `:root` tokens were rewritten for this company (not the placeholder blue and grey).
- [ ] Body text 28px or larger; captions and meta 22px or larger.
- [ ] One idea per slide; headlines state the point as a sentence.
- [ ] No invented traction, revenue or market numbers. Missing numbers are labelled placeholders.
- [ ] No emoji icons, purple gradients, or rounded boxes with a coloured left border.

## P1
- [ ] At least 5 different layouts across the deck.
- [ ] Big-stat slides show one number, not three.
- [ ] At most one quote slide.
- [ ] Charts are inline SVG with readable labels and one accent series.
- [ ] The closing slide asks for something specific.
- [ ] Speaker notes say what the presenter would actually say.
