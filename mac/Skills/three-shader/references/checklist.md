# 3D and shader checklist

P0 must pass before you reply.

## P0
- [ ] The effect has a stated purpose (atmosphere, proof, interaction) and the page works without it.
- [ ] A CSS fallback gradient shows without WebGL, while loading and if the context is lost. No black rectangle.
- [ ] `prefers-reduced-motion` is handled (still frame or very slow drift) and a visible Pause/Play control exists.
- [ ] The animation loop stops when the tab is hidden or the canvas is off-screen.
- [ ] Pixel ratio is capped (1.5 at most); the canvas resizes with its container.
- [ ] Colours come from the CSS tokens (`--c1`, `--c2`, `--bg`), not hard-coded in the shader or scene.
- [ ] Text contrast ≥ 4.5:1 over the brightest part of the effect; a scrim or calm area sits behind the copy.
- [ ] The canvas is `aria-hidden`; headline, copy and actions are real HTML and keyboard-reachable.
- [ ] No console errors (shader compile/link errors, failed imports, 404s). The screenshot tool's render problems are empty.
- [ ] Mobile (390px): the layout stacks, the effect still reads, nothing overflows horizontally.

- [ ] Smooth: no `backdrop-filter` over the canvas; a mirror (`Reflector`) renders at half size with `multisample: 0`; ≤ ~60,000 triangles.
- [ ] Exportable: objects use `MeshStandardMaterial`/`MeshPhysicalMaterial` and have a `name`; floors, backdrops and helpers set `userData.dsExport = false`.

## P1
- [ ] Looked at two screenshots a moment apart: the effect moves, and looks good in both frames.
- [ ] Interaction is eased (no snapping); nothing fights page scrolling.
- [ ] Three.js: geometry, materials and renderer are disposed on `pagehide`; version pinned in the import map.
- [ ] Particle and instance counts are modest (≤ ~3,000 points, ≤ ~500 instances); lights ≤ 4.
- [ ] The palette is the brand's, not default neon-on-black.
