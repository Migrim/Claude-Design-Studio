---
name: pitch-deck
description: Pitch decks, investor updates, product launches, strategy and business review decks. Story arcs, 11 slide layouts on the 1920×1080 canvas with a shared style base, theme rhythm and a checklist.
types: presentation
---

# Pitch deck

Build the deck from the shared style base and the slide layouts in `references/layouts.md`. The app handles navigation, scaling, presenting and export, so the deck is only `<section class="slide">` elements and one `<style>` block. Theme rhythm and the checklist are adapted from Open Design (Apache-2.0).

## Files
- `references/layouts.md`: the style base (copy it into your `<style>`), then 11 slide skeletons.
- `references/checklist.md`: run before you reply.

## Workflow
1. **Story before slides.** Pick the arc that fits the request (below) and write the slide list into your thinking: one sentence per slide saying the single idea it lands. If the user gave a number of slides, use it.
2. **Direction.** Rewrite the `:root` tokens of the style base for this company: colours, display and body fonts (load them with a Google Fonts `<link>` in `<head>`). With a design system, map its tokens.
3. **Theme rhythm.** Give every slide one surface: `light`, `dark`, or `accent` (use `accent` once or twice in a deck at most). Never three slides in a row with the same surface. Decks of 8+ slides have at least one `dark` slide.
4. **Fill the layouts** with real, specific content. Charts are inline SVG built from the numbers in the brief.
5. **Speaker notes** on every slide: what the presenter actually says, 2–4 sentences.
6. **Check** with `references/checklist.md`.

## Story arcs

| Deck | Arc |
|---|---|
| Seed / Series A pitch | Cover → Problem → Why now → Solution → Product (how it works) → Traction → Market → Business model → Competition → Team → The ask → Close |
| Product launch | Cover → The old way → What's new (big statement) → How it works (pipeline) → Demo moments (image + text ×2) → Pricing / availability → Close |
| Investor / board update | Cover → Headline numbers (big stat) → What went well → What didn't → Metrics (chart) → Priorities next quarter → Asks → Close |
| Strategy / internal | Cover → Where we are → What's changed → Options (comparison) → Recommendation (big statement) → Plan (timeline) → Risks → Decision needed |

## Rules
- One idea per slide. Headlines are full sentences that state the point ("Teams waste 6 hours a week re-syncing files"), not labels ("Problem").
- Numbers come from the brief. When there are none, use a clearly labelled placeholder ("[ARR]") instead of inventing traction.
- The closing slide asks for something specific (an amount, a decision, a date), never just "Thank you".
- One pull quote per deck at most.
