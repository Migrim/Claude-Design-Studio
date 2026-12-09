# Recipes

## Fragment shader bodies (`assets/shader.html`)
Uniforms available: `uRes` (px), `uTime` (s), `uMouse` (0..1), `uBg`, `uC1`, `uC2`, `uC3` (linear 0..1 colours from the CSS tokens). Helpers in the seed: `hash`, `noise`, `fbm`. Replace the body of `main()`.

### Soft blobs (gradient mesh)
```glsl
void main(){
  vec2 p = (gl_FragCoord.xy - 0.5*uRes) / min(uRes.x, uRes.y);
  float t = uTime * 0.15;
  vec3 col = uBg;
  col = mix(col, uC1, smoothstep(0.7, 0.0, length(p - vec2(sin(t)*0.4, cos(t*1.3)*0.3))));
  col = mix(col, uC2, smoothstep(0.6, 0.0, length(p - vec2(cos(t*0.9)*0.5, sin(t*0.7)*0.4 - 0.2))) * 0.8);
  col = mix(col, uC3, smoothstep(0.5, 0.0, length(p - vec2(0.5 + uMouse.x*0.1, 0.2))) * 0.6);
  col += (hash(gl_FragCoord.xy) - 0.5) * 0.03;      // grain keeps gradients from banding
  gl_FragColor = vec4(col, 1.0);
}
```

### Ripples from the pointer
```glsl
void main(){
  vec2 p = (gl_FragCoord.xy - 0.5*uRes) / min(uRes.x, uRes.y);
  vec2 m = (uMouse - 0.5) * vec2(uRes.x/uRes.y, 1.0);
  float d = length(p - m);
  float w = sin(d*28.0 - uTime*1.6) * exp(-d*3.5);
  vec3 col = mix(uBg, uC1, 0.5 + 0.5*w);
  col = mix(col, uC2, smoothstep(0.0, 0.8, w) * 0.6);
  gl_FragColor = vec4(col, 1.0);
}
```

### Warped grid (technical / data feel)
```glsl
void main(){
  vec2 p = (gl_FragCoord.xy - 0.5*uRes) / min(uRes.x, uRes.y);
  p += 0.06*vec2(noise(p*3.0 + uTime*0.1), noise(p*3.0 - uTime*0.1)) ;
  vec2 g = abs(fract(p*10.0) - 0.5);
  float line = smoothstep(0.48, 0.5, max(g.x, g.y));      // thin grid lines
  vec3 col = mix(uBg, uC1, line * 0.5);
  col += uC2 * smoothstep(0.9, 0.0, length(p)) * 0.12;
  gl_FragColor = vec4(col, 1.0);
}
```

### Halftone glow (print feel)
```glsl
void main(){
  vec2 uv = gl_FragCoord.xy / uRes;
  float v = fbm(uv*3.0 + vec2(uTime*0.03, 0.0)) * smoothstep(1.1, 0.0, length(uv - vec2(0.7, 0.5)));
  vec2 cell = fract(gl_FragCoord.xy / 9.0) - 0.5;
  float dotr = smoothstep(v*0.7 + 0.02, v*0.7 - 0.02, length(cell));
  gl_FragColor = vec4(mix(uBg, uC1, dotr), 1.0);
}
```

### Scroll-driven
Add `uniform float uScroll;`, set it in JS (`gl.uniform1f(U("uScroll"), scrollY / innerHeight)`) and call `kick()` from a `scroll` listener. Use it to shift hue mixes or camera zoom; ease it (`s += (target - s) * .08`).

## Avoid
- Black or empty canvases: always the CSS fallback underneath.
- Rainbow neon on black as the default. Pick a palette; one hue family plus a dark.
