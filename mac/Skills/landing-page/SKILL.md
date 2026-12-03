---
name: landing-page
description: Marketing, product, waitlist, pricing or docs-index pages for a brand or product. Seed with tokens and a class system, 8 section layouts, page rhythms, and a ship checklist.
types: prototype
---

# Landing page

Build the page from the seed and the section layouts instead of writing CSS from scratch. The seed already encodes good defaults (type scale, 8pt spacing, hairline borders, an accent budget, clamp()-based sizes, buttons, forms, tables). Your job is the direction, the composition and the words.

## Files
- `assets/template.html`: the seed. Read it through the end of `<style>`.
- `references/layouts.md`: 8 section skeletons (centred hero, split hero, feature triplet, stat row, pull quote, CTA strip, log list, comparison table).
- `references/checklist.md`: run before you reply.

## Workflow
1. **Direction first.** Decide the audience, the one feeling, and a concrete visual reference (see the design guidance). Then rewrite the `:root` tokens in the seed for that direction: all six colours, the three font stacks (load Google Fonts if the direction needs them), and the radii. The seed's values are neutral placeholders, never the answer. With a design system, map its tokens onto these variables instead.
2. **Plan the section list** from the rhythm table below, then adapt it to the brief. Write it into your thinking before any HTML.
3. **Compose.** Paste the chosen skeletons into `<main id="content">` and fill them with real, specific copy. Add one section of your own that only this product could have (a real product UI mock-up built in HTML, a worked example of the output, a timeline, a calculator), because that's what stops the page looking like a template.
4. **Make it work.** Nav links scroll to sections, the CTA opens a sign-up form or modal with validation and a success state, pricing toggles monthly/yearly, FAQ items expand.
5. **Check** with `references/checklist.md`. Fix every P0.

## Page rhythms

| Page | Default rhythm |
|---|---|
| Product landing | split hero with product visual → proof (logos as text wordmarks, or one stat row) → 2–3 sections showing the product doing real work → one pull quote → pricing or CTA |
| Waitlist / launch | centred hero with the email form inside it → 3 concrete reasons → what happens after you sign up → CTA repeat |
| Pricing | centred hero → plan cards with a billing toggle → comparison table → FAQ → CTA |
| Editorial / brand story | big typographic hero → long-form sections with pull quotes and images → log list → CTA |
| Docs index | centred hero with search → log list of sections → quick-start code block → CTA |

## Rules
- Vary the section layouts. Never two stat rows or two feature triplets in a row, and the feature triplet is never the page's main idea.
- One decisive flourish per page (one strong image, one orchestrated hero animation, one oversized number), not three.
- Accent used at most twice per screen.
- The `.ph-img` blocks are placeholders: replace them with an HTML/CSS product mock-up, an art-directed SVG composition, or a picsum.photos image with a fitting treatment.
