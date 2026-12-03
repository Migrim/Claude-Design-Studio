---
name: brand-extract
description: Match, restyle after or take cues from a live website or brand. Captures the site with capture_site and turns the facts (palette, type, radii, shadows, structure, logo) into design tokens and a brand note the whole design uses. Use whenever the request names a URL, a company site, or says "in the style of" / "match our website".
types: prototype, presentation, document, flyer, motion
---

# Brand from a site

The user points at a live site (theirs, a client's, or a reference). Don't guess from a screenshot: capture it, read the facts, write them down once as tokens, then build with the tokens.

## Files
- `assets/brand.css`: the token sheet to fill in (colours, type, radii, shadows, spacing, buttons). Link it from every page; never repeat raw values elsewhere.
- `references/checklist.md`: run before you reply.

## Workflow
1. **Whose brand?** If the site is the user's own or they say they have the rights, it's their brand: use its name, colours and assets. If it's someone else's site or only a reference, take the *system* (palette logic, type pairing, spacing, radii, structure, tone), not the logo, photos, product names or copy. Say which in one line.
2. **Capture.** Call `capture_site` on the page that best shows the brand (usually the home page). Add a second capture when it helps: a pricing or product page for components, `device: "mobile"` when the layout is for phones, `selector: "header"` / `".hero"` / `"footer"` for one element whose HTML and computed styles you want to reproduce closely. Look at the screenshots first, then read the report.
3. **Decide the tokens.** From `colors`, `typography`, `buttons`, `radii`, `shadows`, `contentWidths`, `cssVariables`:
   - Page background and surface from the biggest `backgrounds`; text and muted text from `text`; one accent (the button background that is not neutral); borders from `borders`.
   - Display and body fonts from `typography.h1`, `typography.body`, `families`. If the font is a web font you can't load (`loadedFonts`, `fontLinks`), pick the closest Google Fonts pair and say so; never fall back to Inter/Arial unless that *is* the brand.
   - Type scale from the real h1/h2/h3/body sizes and line heights. Radius from the most common radius; shadow from the most common shadow.
   - If `cssVariables` exist, prefer their names and values over inferred ones.
4. **Write `brand.css`** from `assets/brand.css`, all values filled in, comments naming the source ("h1 56px/1.05 600, from the capture"). Use the saved logo and images from `assets/<host>/` only if step 1 allows; otherwise draw a neutral text wordmark.
5. **Note it.** Add a short Brand section to CLAUDE.md: the site, the decisions (accent, fonts, radius), what you did not copy, anything you couldn't match (a licensed font). This is the memory for later requests.
6. **Build with the tokens.** Pages use `var(--…)` only. Keep the structure and rhythm of the source (section order, density, navigation pattern) when the user asked to match it; keep it as a reference only when they asked for inspiration.
7. **Compare.** Take a screenshot of your page and look at it next to the capture: palette, type weight, spacing, button shape. Fix the visible differences.
8. **Check** with `references/checklist.md`.

## Rules
- Never claim a match you didn't verify. List the differences you know about (font substitution, missing imagery).
- The capture is of one moment and one viewport: cookie banners, A/B variants and logged-out states appear in it. Ignore them.
- If `capture_site` fails (login wall, blocked, private address), say so and ask for screenshots or the brand's colours and fonts. Don't invent them.
- Don't copy marketing text, testimonials, customer logos or claims from someone else's site.
