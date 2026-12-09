---
name: three-shader
description: A single 3D object as a real Three.js mesh that fills the canvas, with no page around it: icons, logos, products and shapes you can turn and export. Also a 3D section inside a page when the user asks for one. A Three.js seed (from a CDN), recipes and a checklist.
types: prototype
---

# 3D objects

**Make only the thing itself.** The default result is the 3D object filling the viewport: no headline, text, buttons, navigation, cards, containers, captions or extra sections. Add any of those only when the user explicitly asks for a page, UI or copy around it. This overrides the usual prototype expectations of screens, links and working buttons.

It should run smoothly, degrade to a plain CSS gradient and respect reduced motion. Build it from a seed so the plumbing (context, resize, DPR cap, pausing, fallbacks) is already right.

## Files
- `assets/three.html`: one lit Three.js object filling the viewport, drag to orbit and scroll to zoom (import map, pinned version, from a CDN). Needs internet to show the scene; the CSS fallback shows otherwise.
- `references/recipes.md`: Three.js recipes (turntable, instanced shapes, particle field, scroll), and what to avoid.
- `references/checklist.md`: run before you reply.

## Workflow
1. **What is the thing?** One sentence: "a glass icon you can turn". That is the whole deliverable.
2. **Use a real mesh** for any object, even glass or liquid ones (`ExtrudeGeometry` for icons and logos, `MeshPhysicalMaterial` with `transmission` for glass). Don't raymarch it in a fragment shader: it has no geometry, so it can't be exported. For a flat effect (gradient, noise, background), use the `studio:shader` skill instead.
3. **Colour the object, not the stage.** Set `--c1` (add more tokens if the object needs them; colours live in CSS).
4. **Build from the seed.** Replace only the object. Keep the plumbing and the fallback gradient. Add nothing around it.
5. **Look at it.** Screenshot desktop and mobile. Take screenshots at least twice (it turns).
6. **Check** with `references/checklist.md`.

## Studio look (the same for every object)
Keep the seed's grey backdrop (`#3d3d3d`), neutral key and fill lights, environment and AgX tone mapping. Don't add coloured backdrops, glows, fog or mood lighting unless the user asks. Light that belongs to the object (a glowing part) uses emissive materials. Design Studio draws a floor grid in its preview, so don't add one.

## Rotate and move (keep these when you change the seed)
- Define `window.ds3d = { spin(on), moves: true }`. Design Studio's Rotate switch calls `spin`: it stops and resumes **only the turning** (`controls.autoRotate`, a turntable). Dragging still works while stopped.
- **Add moving parts only when the user asks for animation.** If they ask for a still or non-animated model, nothing moves by itself: no floating, mixers or `ds3d.duration`, and `controls.autoRotate = false`.
- Give parts clear names: the user picks and hides them by name.
- Drive all other animation (mixers, floating, moving parts) from `THREE.Clock` or the frame timestamp, never by a fixed step per frame: Design Studio's Animation switch pauses it by stopping the clock, and the GLB / Blender export records it that way. Set `window.ds3d.duration` to the loop length in seconds (default 5). Only position, rotation, scale and morph targets are exported.
- Keep keyboard movement: WASD and arrow keys move forward, back and sideways, Q/E down and up, Shift faster, R resets. Move `camera.position` and `controls.target` together.
- No on-screen buttons or key hints for either unless asked.

## 3D export
Design Studio saves the scene as GLB or USDZ (Export → More formats and apps → 3D model). Build so that file is useful:
- Real objects use `MeshStandardMaterial` or `MeshPhysicalMaterial`. Custom shaders and mirrors are left out; USDZ also leaves out points, lines and instanced meshes.
- Give objects a `name` and group the parts of one product.
- Set `userData.dsExport = false` on floors, backdrops, light markers and effects that aren't part of the model.
- Use metres when the object has a real size (a 25 cm headphone is 0.25 units), so it appears true to size in AR. Fit the camera to it.
- Drag to orbit and scroll to zoom make a model reviewable; they need no buttons.

## Rules
- Fallback always: a CSS gradient that looks intentional shows without WebGL, while loading, and if the context is lost. Never leave a black rectangle.
- Reduced motion: if `prefers-reduced-motion`, render a still frame (no auto-rotation).
- Performance: cap the pixel ratio at 1.5, pause when the tab is hidden or the canvas is off-screen, no per-frame allocations, particles ≤ ~3,000, and geometry detail proportionate to the screen size.
- When the user did ask for text: it stays readable (contrast ≥ 4.5:1 against the brightest part of the scene), as real HTML, and the canvas is `aria-hidden`.
- Interactions are gentle: pointer parallax or hover response with easing, no jarring jumps, nothing that fights scrolling.
- No library from the web beyond the pinned Three.js import map (and anything Three.js ships in `examples/jsm`). Don't pull in a bundler.
- Dispose what you create when the page goes away (`renderer.dispose()`, geometries, materials, textures).
- Don't fade the canvas in with a CSS transition: the screenshot tool renders in a hidden window where transitions don't advance, so the effect would look missing. Show it on the first frame (the seeds do).
- If a screenshot shows only the fallback gradient, check the console errors in the tool's render problems before assuming it works.
