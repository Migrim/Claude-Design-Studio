# 3D checklist

P0 must pass before you reply.

## P0
- [ ] Only the object is on screen: no text, buttons, navigation or containers the user didn't ask for.
- [ ] A CSS fallback gradient shows without WebGL, while loading and if the context is lost. No black rectangle.
- [ ] `prefers-reduced-motion` is handled (still frame).
- [ ] The animation loop stops when the tab is hidden or the canvas is off-screen.
- [ ] Pixel ratio is capped (1.5 at most); the canvas resizes with its container.
- [ ] Colours come from the CSS tokens, not hard-coded in the scene.
- [ ] No console errors (failed imports, 404s). The screenshot tool's render problems are empty.
- [ ] The object is centred and fully in frame, in wide and narrow viewports.
- [ ] Smooth: no `backdrop-filter` over the canvas; a mirror (`Reflector`) renders at half size with `multisample: 0`; ≤ ~60,000 triangles.
- [ ] Exportable: objects use `MeshStandardMaterial`/`MeshPhysicalMaterial` and have a `name`; floors, backdrops and helpers set `userData.dsExport = false`.

- [ ] `window.ds3d.spin(false)` stops the turning, `spin(true)` resumes it; other animation is clock-driven; WASD / arrow keys move through the scene.

## P1
- [ ] Looked at two screenshots a moment apart: the effect moves, and looks good in both frames.
- [ ] Interaction is eased (no snapping); nothing fights page scrolling.
- [ ] Three.js: geometry, materials and renderer are disposed on `pagehide`; version pinned in the import map.
- [ ] Particle and instance counts are modest (≤ ~3,000 points, ≤ ~500 instances); lights ≤ 4.
- [ ] Studio look kept: grey backdrop, neutral lights, unless the user asked otherwise.
