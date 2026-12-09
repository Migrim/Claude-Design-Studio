import SwiftUI
import WebKit

// MARK: - 3D model export

/// Saves the Three.js scene of a design as a model file. The design needs no export code of its own: Three.js announces
/// every renderer it creates to `__THREE_DEVTOOLS__`, so a hidden web view can note which scene gets drawn and hand it to
/// Three.js's own exporters (loaded through the page's import map, or from esm.sh in the same version).
@MainActor
enum ModelExport {
    static let notThree = "No Three.js scene was found on this page. 3D export works with designs built with Three.js."

    static let shaderOnly = "This design draws its 3D with a custom WebGL shader, so there is no model to save. Ask Claude to “rebuild the object as a real Three.js mesh”, then export again."

    static let hookJS = """
    (() => {
      const get = HTMLCanvasElement.prototype.getContext;
      HTMLCanvasElement.prototype.getContext = function (type, ...rest) {
        if (/webgl|webgpu/.test(type)) window.__dsGL = true;
        return get.call(this, type, ...rest);
      };
      // The export steps the page's clock itself, so animation can be recorded frame by frame.
      const realNow = performance.now.bind(performance), frame = window.requestAnimationFrame.bind(window);
      // Waiting frames are kept here, so a step runs them without relying on timers (throttled in hidden windows).
      let manual = null, ids = 0; const pending = new Map();
      performance.now = () => manual ?? realNow();
      window.requestAnimationFrame = (cb) => {
        const id = ++ids;
        pending.set(id, cb);
        if (manual === null) frame((t) => { if (manual === null && pending.delete(id)) cb(t); });
        return id;
      };
      window.cancelAnimationFrame = (id) => pending.delete(id);
      window.__dsStep = (t) => {
        manual = t;
        const now = [...pending.values()]; pending.clear();
        now.forEach(cb => { try { cb(t); } catch (e) {} });
      };
      const drawn = new Map();   // scene → [renders to the screen, renders anywhere]
      window.__ds3d = drawn;
      const hub = new EventTarget();
      hub.addEventListener('observe', (e) => {
        const r = e.detail;
        if (!r || typeof r.render !== 'function' || !r.domElement) return;
        const render = r.render;
        r.render = function (scene, camera) {
          if (scene && scene.isScene) {
            const n = drawn.get(scene) || [0, 0];
            if (!r.getRenderTarget()) n[0]++;
            if (!r.getRenderTarget()) { n[2] = r; n[3] = camera; }
            n[1]++;
            drawn.set(scene, n);
          }
          return render.apply(this, arguments);
        };
      });
      window.__THREE_DEVTOOLS__ = hub;
    })();
    """

    /// What the user hid or isolated in the preview, and the loop length they chose.
    struct Choice {
        var hidden: [String] = []
        var solo: String?
        var seconds: Double?

        var js: String {
            let d: [String: Any] = ["hidden": hidden, "solo": solo as Any? ?? NSNull(), "seconds": seconds as Any? ?? NSNull()]
            return (try? JSONSerialization.data(withJSONObject: d)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        }
    }

    /// Marks the meshes the user doesn't want, by their position in the scene.
    private static let choiceJS = """
    const unwanted = (scene, choice) => {
      const out = [];
      const within = (id, root) => id === root || id.startsWith(root + '.');
      scene.traverse(o => {
        if (!o.isMesh && !o.isPoints && !o.isLine) return;
        const path = [];
        for (let p = o; p !== scene && p.parent; p = p.parent) path.unshift(p.parent.children.indexOf(p));
        const id = path.join('.');
        if ((choice.hidden || []).some(x => within(id, x)) || (choice.solo != null && !within(id, choice.solo))) out.push(o);
      });
      return out;
    };
    """

    private static func exportJS(usdz: Bool, textures: Bool, choice: Choice) -> String {
        let name = usdz ? "USDZExporter" : "GLTFExporter"
        return """
        (async () => {
          try {
            const scenes = [...window.__ds3d].sort((a, b) => (b[1][0] - a[1][0]) || (b[1][1] - a[1][1]));
            if (!scenes.length) return { none: true, shader: !!window.__dsGL };
            const scene = scenes[0][0];
            const move = () => window.__dsMoves ? window.__dsMoves.apply(scene) : () => {};   // parts moved by hand
            const choice = \(choice.js);
            \(choiceJS)
            const unseen = unwanted(scene, choice).map(o => [o, o.layers.mask]);
            let mod;
            try { mod = await import('three/addons/exporters/\(name).js'); }
            catch (e) { mod = await import('https://esm.sh/three@0.' + parseInt(window.__THREE__) + '.0/examples/jsm/exporters/\(name).js'); }

            // Left out: what a model file can't hold (custom shaders, mirrors), backdrops, and anything marked dsExport = false.
            const size = (o) => { const g = o.geometry; if (!g.boundingSphere) g.computeBoundingSphere();
              const s = o.getWorldScale(o.position.clone()); return g.boundingSphere.radius * Math.max(Math.abs(s.x), Math.abs(s.y), Math.abs(s.z)); };
            scene.updateMatrixWorld(true);
            let biggest = 0;
            scene.traverseVisible(o => { if (o.isMesh && !/Plane/.test(o.geometry.type)) biggest = Math.max(biggest, size(o)); });
            const hidden = [];
            let meshes = 0;
            scene.traverseVisible(o => {
              if (!o.isMesh && !o.isPoints && !o.isLine) return;
              const mats = [].concat(o.material);
              if (unseen.some(u => u[0] === o)) { hidden.push(o); return; }
              const drop = o.userData.dsExport === false || mats.some(m => m.isShaderMaterial)
                || (biggest > 0 && /Plane/.test(o.geometry.type) && size(o) > biggest * 4)
                || (\(usdz) && !(o.isMesh && !o.isInstancedMesh && mats.every(m => m.isMeshStandardMaterial)));
              if (drop) hidden.push(o); else if (o.isMesh || !\(usdz)) meshes++;
            });
            if (!meshes) return { error: 'The scene has no objects a \(usdz ? "USDZ" : "GLB") file can hold (custom shaders can\\'t be exported).' };
            hidden.forEach(o => o.visible = false);
            const maps = [];   // textures taken off for this export, put back afterwards
            if (!\(textures)) scene.traverse(o => [].concat(o.material || []).forEach(m => {
              for (const k in m) if (m[k] && m[k].isTexture) { maps.push([m, k, m[k]]); m[k] = null; }
            }));
            // Record what moves (clips and code-driven motion alike) as one clip. USDZ can't hold it.
            let clip = null;
            if (!\(usdz)) {
              let THREE;
              try { THREE = await import('three'); }
              catch (e) { THREE = await import('https://esm.sh/three@0.' + parseInt(window.__THREE__) + '.0'); }
              const parts = [];
              scene.children.forEach(c => { if (c.visible) c.traverseVisible(o => parts.push(o)); });
              const read = (o) => ({ position: o.position.toArray(), quaternion: o.quaternion.toArray(), scale: o.scale.toArray(),
                                     morphTargetInfluences: [...(o.morphTargetInfluences || [])] });
              const fps = 30, seconds = Math.min(Math.max(Number(choice.seconds || window.ds3d?.duration) || 5, 1), 30), frames = Math.round(seconds * fps) + 1;
              let t = performance.now();
              window.__dsStep(t);
              const samples = [], times = [];
              for (let i = 0; i < frames; i++) {
                window.__dsStep(t += 1000 / fps);
                times.push(i / fps);
                const unmove = move();
                samples.push(parts.map(read));
                unmove();
              }
              const tracks = [];
              parts.forEach((o, k) => {
                for (const key of ['position', 'quaternion', 'scale', 'morphTargetInfluences']) {
                  const first = samples[0][k][key];
                  if (!samples.some(s => s[k][key].some((v, j) => Math.abs(v - first[j]) > 1e-5))) continue;
                  const Track = key === 'quaternion' ? THREE.QuaternionKeyframeTrack : key === 'morphTargetInfluences' ? THREE.NumberKeyframeTrack : THREE.VectorKeyframeTrack;
                  tracks.push(new Track(o.uuid + '.' + key, times, samples.flatMap(s => s[k][key])));
                }
              });
              if (tracks.length) {
                clip = new THREE.AnimationClip('Animation', -1, tracks);
                parts.forEach((o, k) => { const s = samples[0][k]; o.position.fromArray(s.position); o.quaternion.fromArray(s.quaternion); o.scale.fromArray(s.scale); });
              }
            }
            if (!clip) move();   // an animation already starts from the moved places
            let bytes;
            try {
              const x = new mod.\(name)();
              bytes = \(usdz)
                ? await (x.parseAsync ? x.parseAsync(scene) : x.parse(scene))
                : await x.parseAsync(scene, { binary: true, onlyVisible: true, trs: !!clip, animations: clip ? [clip] : [] });
            } finally { hidden.forEach(o => o.visible = true); maps.forEach(([m, k, t]) => m[k] = t); }
            const url = await new Promise(done => { const f = new FileReader(); f.onload = () => done(f.result); f.readAsDataURL(new Blob([bytes])); });
            return { data: url.slice(url.indexOf(',') + 1), skipped: hidden.length };
          } catch (e) { return { error: String((e && e.message) || e) }; }
        })()
        """
    }

    /// The page in a hidden web view, once its scene has been drawn.
    private static func open(_ html: String, scripts: [String] = []) async throws -> PageRenderer {
        let r = PageRenderer(width: 1280, height: 800, liveFrames: true,
                             scripts: ([hookJS] + scripts).map { WKUserScript(source: $0, injectionTime: .atDocumentStart, forMainFrameOnly: true) })
        await r.load(html)
        for _ in 0..<40 {   // module scripts and Three.js arrive from the network
            try Task.checkCancellation()
            if (await r.js("window.__ds3d.size") as? NSNumber)?.intValue ?? 0 > 0 { break }
            try await Task.sleep(for: .milliseconds(250))
        }
        for _ in 0..<80 {   // a big model is still being read after the first frame
            let meshes = await r.js("[...window.__ds3d.keys()].some(s => { let n = false; s.traverse(o => { if (o.isMesh) n = true; }); return n; })")
            if meshes as? Bool != false { break }
            try await Task.sleep(for: .milliseconds(250))
        }
        try await Task.sleep(for: .milliseconds(1500))   // models and textures the scene loads itself
        return r
    }

    // MARK: pictures of the model

    /// A see-through canvas that can be read back.
    private static let clearJS = """
    (() => {
      const get = HTMLCanvasElement.prototype.getContext;
      HTMLCanvasElement.prototype.getContext = function (type, attrs) {
        return get.call(this, type, /webgl/.test(type) ? { ...attrs, alpha: true, preserveDrawingBuffer: true } : attrs);
      };
    })();
    """

    /// Frames the model alone with the page's own lights and camera angle; `__dsShot(turn, backdrop)` draws it.
    private static func stageJS(size: Int, choice: Choice) -> String {
        """
        (() => {
          const scenes = [...window.__ds3d].filter(s => s[1][2]).sort((a, b) => b[1][0] - a[1][0]);
          if (!scenes.length) return { none: true, shader: !!window.__dsGL };
          const [scene, [, , r, camera]] = scenes[0];
          \(choiceJS)
          unwanted(scene, \(choice.js)).forEach(o => o.layers.mask = 0);
          const unmove = window.__dsMoves?.apply(scene);
          scene.updateMatrixWorld(true);
          const radiusOf = (o) => { if (!o.geometry.boundingSphere) o.geometry.computeBoundingSphere(); return o.geometry.boundingSphere.radius * o.matrixWorld.getMaxScaleOnAxis(); };
          let biggest = 0;
          scene.traverseVisible(o => { if (o.isMesh && !/Plane/.test(o.geometry.type)) biggest = Math.max(biggest, radiusOf(o)); });
          let lo = null, hi = null;
          scene.traverseVisible(o => {
            if (!o.isMesh) return;
            if (o.userData.dsExport === false || (biggest > 0 && /Plane/.test(o.geometry.type) && radiusOf(o) > biggest * 4)) { o.layers.mask = 0; return; }
            if (!o.layers.mask) return;
            if (!o.geometry.boundingBox) o.geometry.computeBoundingBox();
            const a = o.geometry.boundingBox.min, b = o.geometry.boundingBox.max;
            for (let i = 0; i < 8; i++) {
              const v = a.clone().set(i & 1 ? b.x : a.x, i & 2 ? b.y : a.y, i & 4 ? b.z : a.z).applyMatrix4(o.matrixWorld);
              if (!lo) { lo = v.clone(); hi = v.clone(); } else { lo.min(v); hi.max(v); }
            }
          });
          unmove?.();
          if (!lo) return { error: 'There is nothing to picture.' };
          const centre = lo.clone().add(hi).multiplyScalar(0.5), radius = hi.distanceTo(lo) / 2 || 1;
          const cam = camera.clone();
          const from = camera.position.clone().sub(centre).normalize();
          const distance = cam.isPerspectiveCamera ? radius / Math.sin(cam.fov * Math.PI / 360) * 1.05 : camera.position.distanceTo(centre);
          if (cam.isPerspectiveCamera) { cam.aspect = 1; cam.zoom = 1; cam.near = distance / 100; cam.far = distance * 10; cam.updateProjectionMatrix(); }
          r.setPixelRatio(1); r.setSize(\(size), \(size), false);
          const sheet = document.createElement('canvas'); sheet.width = sheet.height = \(size);
          const ctx = sheet.getContext('2d');
          window.__dsShot = (turn, backdrop) => {
            const x = from.x * Math.cos(turn) + from.z * Math.sin(turn), z = from.z * Math.cos(turn) - from.x * Math.sin(turn);
            cam.position.set(centre.x + x * distance, centre.y + from.y * distance, centre.z + z * distance);
            cam.lookAt(centre);
            const was = [scene.background, scene.fog];
            scene.background = null; scene.fog = null;
            r.setRenderTarget(null); r.setClearColor(0x000000, 0);
            r.render(scene, cam);
            [scene.background, scene.fog] = was;
            ctx.clearRect(0, 0, sheet.width, sheet.height);
            if (backdrop) { ctx.fillStyle = backdrop; ctx.fillRect(0, 0, sheet.width, sheet.height); }
            ctx.drawImage(r.domElement, 0, 0, sheet.width, sheet.height);
            return sheet.toDataURL(backdrop ? 'image/jpeg' : 'image/png', 0.95);
          };
          return { ok: true };
        })()
        """
    }

    private static func stage(_ html: String, size: Int, choice: Choice) async throws -> PageRenderer {
        let r = try await open(html, scripts: [clearJS])
        let d = await r.js(stageJS(size: size, choice: choice), timeout: 30) as? [String: Any]
        if d?["ok"] == nil {
            r.close()
            if d?["none"] != nil { throw ClaudeError(message: d?["shader"] as? Bool == true ? shaderOnly : notThree) }
            throw ClaudeError(message: d?["error"] as? String ?? "The picture didn't finish.")
        }
        return r
    }

    private static func shot(_ r: PageRenderer, _ script: String) async throws -> Data {
        guard let url = await r.js(script) as? String, let data = Data(base64Encoded: String(url.drop { $0 != "," }.dropFirst())), !data.isEmpty
        else { throw ClaudeError(message: "Couldn't capture the model.") }
        return data
    }

    /// The model alone on a transparent background.
    static func cutout(_ html: String, choice: Choice = Choice(), to url: URL) async throws {
        let r = try await stage(html, size: 2048, choice: choice)
        defer { r.close() }
        try await shot(r, "window.__dsShot(0, null)").write(to: url)
    }

    /// One full turn around the model as an MP4, its animation playing.
    static func turntable(_ html: String, choice: Choice = Choice(), to url: URL, progress: (String) -> Void) async throws {
        let size = 1080, fps = 30, frames = 180
        let r = try await stage(html, size: size, choice: choice)
        defer { r.close() }
        try? FileManager.default.removeItem(at: url)
        var options = MotionVideo.Options()
        options.fps = fps
        let movie = try MotionVideo.MovieSink(url: url, width: size, height: size, options: options, alpha: false)
        do {
            var t = (await r.js("performance.now()") as? NSNumber)?.doubleValue ?? 0
            for i in 0..<frames {
                try Task.checkCancellation()
                progress("Recording frame \(i + 1) of \(frames)…")
                t += 1000 / Double(fps)
                let data = try await shot(r, "(window.__dsStep(\(t)), window.__dsShot(\(Double(i) / Double(frames) * 2 * Double.pi), '#3d3d3d'))")
                guard let image = NSImage(data: data) else { throw ClaudeError(message: "Couldn't capture a video frame.") }
                try await movie.append(image, index: i, width: size, height: size)
            }
            try await movie.finish()
        } catch { movie.cancel(); throw error }
    }

    /// Writes the design's scene to `url` as USDZ (`usdz`) or binary glTF. Returns how many objects were left out.
    @discardableResult
    static func export(_ html: String, usdz: Bool, textures: Bool = true, choice: Choice = Choice(), to url: URL) async throws -> Int {
        let r = try await open(html)
        defer { r.close() }
        guard let d = await r.js(exportJS(usdz: usdz, textures: textures, choice: choice), timeout: 60) as? [String: Any] else { throw ClaudeError(message: "The 3D export didn't finish.") }
        if d["none"] != nil { throw ClaudeError(message: d["shader"] as? Bool == true ? shaderOnly : notThree) }
        if let e = d["error"] as? String { throw ClaudeError(message: e) }
        guard let s = d["data"] as? String, let data = Data(base64Encoded: s), !data.isEmpty else { throw ClaudeError(message: "The 3D export produced no data.") }
        try data.write(to: url)
        return (d["skipped"] as? NSNumber)?.intValue ?? 0
    }
}

// MARK: - Blender

enum Blender {
    static var app: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: "org.blenderfoundation.blender") }

    /// The installed Blender's own icon.
    static var icon: some View {
        Image(nsImage: app.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSImage()).resizable().scaledToFit()
    }

    /// Run by Blender at start: an empty scene with the model and its animation.
    static let script = """
    import bpy, sys
    path = sys.argv[sys.argv.index("--") + 1]
    for o in list(bpy.data.objects):
        bpy.data.objects.remove(o)
    scene = bpy.context.scene
    scene.render.fps = 30
    bpy.ops.import_scene.gltf(filepath=path)
    ends = [a.frame_range[1] for a in bpy.data.actions]
    if ends:
        scene.frame_start, scene.frame_end = 0, int(max(ends))
    """

    @MainActor
    static func open(_ model: URL) async throws {
        guard let app else { throw ClaudeError(message: "Blender isn't installed.") }
        let file = model.deletingLastPathComponent().appendingPathComponent("open.py")
        try script.write(to: file, atomically: true, encoding: .utf8)
        let config = NSWorkspace.OpenConfiguration()
        config.arguments = ["--python", file.path, "--", model.path]
        config.createsNewApplicationInstance = true
        _ = try await NSWorkspace.shared.openApplication(at: app, configuration: config)
    }
}
