---
name: three-shader
description: Pages with a live WebGL shader or a Three.js 3D scene: shader heroes, generative backgrounds, product turntables, particle fields, interactive 3D sections. Two seeds (raw WebGL with no dependencies, Three.js from a CDN), shader and scene recipes, performance and accessibility rules, and a checklist.
types: prototype
---

# 3D and shader pages

A shader or 3D scene is atmosphere or proof, never the whole page. It sits behind or beside real content, runs only while visible, degrades to a plain CSS gradient, and respects reduced motion. Build it from a seed so the plumbing (context, resize, DPR cap, pausing, fallbacks) is already right.

## Files
- `assets/shader.html`: raw WebGL fragment shader behind a hero. No libraries, works offline. Read it through the end of the `<script>`.
- `assets/three.html`: Three.js scene (import map, pinned version, from a CDN) with a lit object, particles and pointer parallax. Needs internet to show the scene; the CSS fallback shows otherwise.
- `references/recipes.md`: shader bodies (flow, blobs, ripples, grid, halftone), Three.js recipes (turntable, instanced shapes, particle field, scroll), and what to avoid.
- `references/checklist.md`: run before you reply.

## Workflow
1. **What is the effect for?** One sentence: "a slow aurora behind the headline so the label feels alive", "a headphone you can look at from all sides". If you can't say, don't add WebGL.
2. **Pick the tool.** Background effect, gradient, noise, distortion → `shader.html` (smaller, faster, offline). Any object (icon, logo, product, shape you can turn or look around), even glass or liquid ones → `three.html` with a real mesh (`ExtrudeGeometry` for icons and logos, `MeshPhysicalMaterial` with `transmission` for glass). Don't raymarch an object in a fragment shader: it has no geometry, so it can't be exported as a 3D model, and it is much heavier to draw. Do that only if the user asks for a shader. Don't use Three.js for a flat effect.
3. **Direction first.** Rewrite the `:root` tokens (the shader and scene read `--c1`, `--c2`, `--c3`, `--bg` from CSS, so colours live in one place). Pick a restrained palette: 2–3 hues, one of them dark.
4. **Build from the seed.** Replace only the effect: the body of `main()` or the object. Keep the plumbing, the fallback gradient, the pause/play control and the content structure. Write the real page content around it.
5. **Look at it.** Screenshot desktop and mobile. A shader that looks muddy in a still frame is muddy; check the contrast of text over the brightest region. Take screenshots at least twice (the effect animates), and if the page has several sections check the one below the hero too.
6. **Check** with `references/checklist.md`.

## 3D export
Design Studio saves the scene as GLB or USDZ (Export → More formats and apps → 3D model). Build so that file is useful:
- Real objects use `MeshStandardMaterial` or `MeshPhysicalMaterial`. Custom shaders and mirrors are left out; USDZ also leaves out points, lines and instanced meshes.
- Give objects a `name` and group the parts of one product.
- Set `userData.dsExport = false` on floors, backdrops, light markers and effects that aren't part of the model.
- Use metres when the object has a real size (a 25 cm headphone is 0.25 units), so it appears true to size in AR. Fit the camera to it.
- A pause button, drag to orbit and a reset view make a model reviewable.

## Rules
- Fallback always: a CSS gradient that looks intentional shows without WebGL, while loading, and if the context is lost. Never leave a black rectangle.
- Reduced motion: if `prefers-reduced-motion`, render one still frame (or a very slow drift), and always offer the visible Pause control.
- Performance: cap the pixel ratio at 1.5, pause when the tab is hidden or the canvas is off-screen, no per-frame allocations, keep fbm octaves ≤ 5, particles ≤ ~3,000, and geometry detail proportionate to the screen size.
- Text stays readable: a scrim or a calm region behind it; contrast ≥ 4.5:1 against the *brightest* the shader gets. The canvas is `aria-hidden`; meaningful content is real HTML.
- Interactions are gentle: pointer parallax or hover response with easing, no jarring jumps, nothing that fights scrolling.
- No library from the web beyond the pinned Three.js import map (and anything Three.js ships in `examples/jsm`). Don't pull in a bundler.
- Dispose what you create when the page goes away (`renderer.dispose()`, geometries, materials, textures).
- Shader compile errors are silent: after editing the shader, check the console errors the screenshot tool reports, and look for an all-black or all-fallback result.
- Don't fade the canvas in with a CSS transition: the screenshot tool renders in a hidden window where transitions don't advance, so the effect would look missing. Show it on the first frame (the seeds do).
- If a screenshot shows only the fallback gradient, check the console errors in the tool's render problems and the shader's compile log before assuming the effect works.
