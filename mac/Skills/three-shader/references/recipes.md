# Recipes

## Three.js recipes (`assets/three.html`)

### Product turntable (procedural; no model file needed)
Build the product from primitives (`CapsuleGeometry`, `TorusGeometry`, `CylinderGeometry`, `RoundedBox` from `three/addons/geometries/RoundedBoxGeometry.js`) with `MeshPhysicalMaterial`. Add an environment for believable reflections:
```js
import { RoomEnvironment } from "three/addons/environments/RoomEnvironment.js";
const pmrem = new THREE.PMREMGenerator(renderer);
scene.environment = pmrem.fromScene(new RoomEnvironment(), 0.04).texture;
```
Rotate the group slowly; let pointer drag add rotation with damping. If the user supplies a `.glb`, load it with `GLTFLoader` from `three/addons/loaders/GLTFLoader.js` from the working folder.

### Instanced shapes (many objects, one draw call)
```js
const mesh = new THREE.InstancedMesh(new THREE.IcosahedronGeometry(.15, 1), new THREE.MeshStandardMaterial({color: c1, roughness: .35}), 400);
const m = new THREE.Matrix4(), q = new THREE.Quaternion();
for (let i = 0; i < 400; i++) { m.compose(new THREE.Vector3((Math.random()-.5)*14, (Math.random()-.5)*8, (Math.random()-.5)*6), q.random(), new THREE.Vector3().setScalar(.4 + Math.random()*1.2)); mesh.setMatrixAt(i, m); }
scene.add(mesh);
```
Animate by updating a handful per frame, or by rotating the whole mesh; never update all 400 matrices on every frame unless needed.

### Particle field that follows the pointer
Use `THREE.Points` with a `BufferGeometry` of ≤ 3,000 points; in the render loop, rotate the group slightly toward the eased pointer (as in the seed). For per-particle motion use a small `ShaderMaterial` with a time uniform instead of rewriting the buffer on the CPU.

### Scroll-linked camera
Keep the canvas `position: fixed` behind sections, and map `scrollY / (document.body.scrollHeight - innerHeight)` to camera position or object rotation, eased. Only for pages the user asked for.

## Avoid
- Black or empty canvases: always the CSS fallback underneath.
- `alpha: true` full-viewport canvases that block clicks: `pointer-events:none` on the canvas when it's decoration.
- Huge geometry (`IcosahedronGeometry(1, 100)`), many lights (more than 4), real-time shadows on mobile, post-processing chains.
- Rainbow neon on black as the default. Pick a palette from the brand; one hue family plus a dark.
- Text drawn inside WebGL. Use HTML.
