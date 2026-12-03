---
name: mobile-app
description: iPhone app screens and clickable app flows shown in a realistic iPhone frame (Dynamic Island, status bar, home indicator, tab bar). Seed, 6 screen archetypes and a checklist. Use for any request for a mobile or iOS app.
types: prototype
---

# Mobile app

Build iOS app screens inside the seed's iPhone 15 Pro frame instead of drawing a phone from scratch. Adapted from Open Design (Apache-2.0).

## Files
- `assets/template.html`: the seed (frame, status bar SVGs, tab bar, screen switching, and the rule that drops the frame on a phone-sized preview). Read it through the end of the file.
- `references/layouts.md`: 6 screen archetypes (Feed, Detail, Onboarding, Profile, Checkout/form, Focus).
- `references/checklist.md`: run before you reply.

## Workflow
1. **Direction.** Rewrite the `:root` tokens for this app: colours, fonts, radii. iOS apps usually use SF (`-apple-system`) for body text; a branded display face for big titles is fine. With a design system, map its tokens instead.
2. **Plan the screens.** One job per screen. A single-screen request gets one screen. A flow or "an app" gets 3–6 screens, each one a `<main class="content" data-screen="id">`. Mark the first with `class="content is-active"`.
3. **Fill each screen** from the closest archetype in `layouts.md` with real, specific content: names, times, prices, messages that fit the app.
4. **Wire it up.** Put `data-go="screen-id"` on anything that navigates (list rows, buttons, tabs) and `data-back` on back buttons; the seed's script does the rest. Screens without a tab bar (detail, checkout, onboarding) get the `data-no-tabbar` attribute. Toggles, segmented controls, sheets and forms work with small vanilla JS.
5. **Check** with `references/checklist.md`.

## Rules
- Keep the frame: Dynamic Island, status bar, home indicator. Don't redraw it.
- One page (one HTML document) for the whole app; switch screens inside the frame. Don't use `<page>` blocks for app screens.
- iOS patterns: large titles, a tab bar for top-level sections, push navigation with a back chevron, bottom sheets, 44px touch targets. No Android/Material patterns.
- Text: body 15–17px, captions not below 12px.
- Accent budget: the active tab plus one primary action per screen.
- For Android, keep the structure but replace the frame chrome with a Pixel-style status bar and gesture bar, Material navigation and 48dp targets.
