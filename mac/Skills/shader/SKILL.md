---
name: shader
description: A live WebGL shader that fills the canvas, with no page around it: aurora, flow, gradient mesh, ripples, grid, halftone, noise and other generative backgrounds. Also a shader behind a section of a page when the user asks for one. A raw WebGL seed with no dependencies, recipes and a checklist.
types: prototype
---

# Shaders

**Make only the effect.** The default result is the shader filling the viewport: no headline, text, buttons, navigation, cards, containers or extra sections. Add any of those only when the user explicitly asks for a page, UI or copy around it. This overrides the usual prototype expectations of screens, links and working buttons.

## Files
- `assets/shader.html`: a full-screen raw WebGL fragment shader. No libraries, works offline. Read it through the end of the `<script>`.
- `references/recipes.md`: shader bodies (blobs, ripples, grid, halftone, scroll) and what to avoid.
- `references/checklist.md`: run before you reply.

## Workflow
1. **What is the effect?** One sentence: "a slow aurora in deep blue". That is the whole deliverable.
2. **Direction first.** Rewrite the `:root` tokens (the shader reads `--c1`, `--c2`, `--c3`, `--bg` from CSS). Pick a restrained palette: 2–3 hues, one of them dark.
3. **Build from the seed.** Replace the body of `main()`. Keep the plumbing and the fallback gradient. Add nothing around it.
4. **Look at it.** Screenshot desktop and mobile, at least twice (it animates). A shader that looks muddy in a still frame is muddy.
5. **Check** with `references/checklist.md`.

For an object you can turn or look around (icon, logo, product, even glass or liquid), use the `studio:three-shader` skill instead: a shader has no geometry to export.

## Rules
- Fallback always: a CSS gradient that looks intentional shows without WebGL, while loading, and if the context is lost.
- Reduced motion: if `prefers-reduced-motion`, render a still frame.
- Performance: cap the pixel ratio at 1.5, pause when hidden, no per-frame allocations, fbm octaves ≤ 5.
- When the user did ask for text: real HTML, contrast ≥ 4.5:1 against the brightest the shader gets.
- No library from the web; no bundler.
- Shader compile errors are silent: check the console errors the screenshot tool reports, and look for an all-black or all-fallback result.
- Don't fade the canvas in with a CSS transition: the screenshot tool renders in a hidden window where transitions don't advance.
