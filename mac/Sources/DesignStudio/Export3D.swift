import Foundation
import WebKit

// MARK: - 3D model export

/// Saves the Three.js scene of a design as a model file. The design needs no export code of its own: Three.js announces
/// every renderer it creates to `__THREE_DEVTOOLS__`, so a hidden web view can note which scene gets drawn and hand it to
/// Three.js's own exporters (loaded through the page's import map, or from esm.sh in the same version).
@MainActor
enum ModelExport {
    static let notThree = "No Three.js scene was found on this page. 3D export works with designs built with Three.js."

    static let shaderOnly = "This design draws its 3D with a custom WebGL shader, so there is no model to save. Ask Claude to “rebuild the object as a real Three.js mesh”, then export again."

    private static let hookJS = """
    (() => {
      const get = HTMLCanvasElement.prototype.getContext;
      HTMLCanvasElement.prototype.getContext = function (type, ...rest) {
        if (/webgl|webgpu/.test(type)) window.__dsGL = true;
        return get.call(this, type, ...rest);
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
            n[1]++;
            drawn.set(scene, n);
          }
          return render.apply(this, arguments);
        };
      });
      window.__THREE_DEVTOOLS__ = hub;
    })();
    """

    private static func exportJS(usdz: Bool) -> String {
        let name = usdz ? "USDZExporter" : "GLTFExporter"
        return """
        (async () => {
          try {
            const scenes = [...window.__ds3d].sort((a, b) => (b[1][0] - a[1][0]) || (b[1][1] - a[1][1]));
            if (!scenes.length) return { none: true, shader: !!window.__dsGL };
            const scene = scenes[0][0];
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
              const drop = o.userData.dsExport === false || mats.some(m => m.isShaderMaterial)
                || (biggest > 0 && /Plane/.test(o.geometry.type) && size(o) > biggest * 4)
                || (\(usdz) && !(o.isMesh && !o.isInstancedMesh && mats.every(m => m.isMeshStandardMaterial)));
              if (drop) hidden.push(o); else if (o.isMesh || !\(usdz)) meshes++;
            });
            if (!meshes) return { error: 'The scene has no objects a \(usdz ? "USDZ" : "GLB") file can hold (custom shaders can\\'t be exported).' };
            hidden.forEach(o => o.visible = false);
            let bytes;
            try {
              const x = new mod.\(name)();
              bytes = \(usdz)
                ? await (x.parseAsync ? x.parseAsync(scene) : x.parse(scene))
                : await x.parseAsync(scene, { binary: true, onlyVisible: true });
            } finally { hidden.forEach(o => o.visible = true); }
            const url = await new Promise(done => { const f = new FileReader(); f.onload = () => done(f.result); f.readAsDataURL(new Blob([bytes])); });
            return { data: url.slice(url.indexOf(',') + 1), skipped: hidden.length };
          } catch (e) { return { error: String((e && e.message) || e) }; }
        })()
        """
    }

    /// Writes the design's scene to `url` as USDZ (`usdz`) or binary glTF. Returns how many objects were left out.
    @discardableResult
    static func export(_ html: String, usdz: Bool, to url: URL) async throws -> Int {
        let r = PageRenderer(width: 1280, height: 800, liveFrames: true,
                             scripts: [WKUserScript(source: hookJS, injectionTime: .atDocumentStart, forMainFrameOnly: true)])
        defer { r.close() }
        await r.load(html)
        for _ in 0..<40 {   // module scripts and Three.js arrive from the network
            try Task.checkCancellation()
            if (await r.js("window.__ds3d.size") as? NSNumber)?.intValue ?? 0 > 0 { break }
            try await Task.sleep(for: .milliseconds(250))
        }
        try await Task.sleep(for: .milliseconds(1500))   // models and textures the scene loads itself
        guard let d = await r.js(exportJS(usdz: usdz), timeout: 60) as? [String: Any] else { throw ClaudeError(message: "The 3D export didn't finish.") }
        if d["none"] != nil { throw ClaudeError(message: d["shader"] as? Bool == true ? shaderOnly : notThree) }
        if let e = d["error"] as? String { throw ClaudeError(message: e) }
        guard let s = d["data"] as? String, let data = Data(base64Encoded: s), !data.isEmpty else { throw ClaudeError(message: "The 3D export produced no data.") }
        try data.write(to: url)
        return (d["skipped"] as? NSNumber)?.intValue ?? 0
    }
}
