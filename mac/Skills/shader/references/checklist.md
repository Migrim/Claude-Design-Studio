# Shader checklist

P0 must pass before you reply.

## P0
- [ ] Only the effect is on screen: no text, buttons or containers the user didn't ask for.
- [ ] A CSS fallback gradient shows without WebGL, while loading and if the context is lost. No black screen.
- [ ] `prefers-reduced-motion` is handled (still frame).
- [ ] The animation loop stops when the tab is hidden.
- [ ] Pixel ratio is capped (1.5 at most); the canvas resizes with the window.
- [ ] Colours come from the CSS tokens, not hard-coded in the shader.
- [ ] No console errors (shader compile or link errors).

## P1
- [ ] Looked at two screenshots a moment apart: the effect moves, and looks good in both.
- [ ] Pointer response is eased.
- [ ] The palette is deliberate, not default neon-on-black.
