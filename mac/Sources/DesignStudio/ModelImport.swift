import SceneKit
import WebKit

// MARK: - 3D models as attachments
//
// Claude can't read a binary model, so an attached one is sent as rendered views and measurements, and the file
// itself is put in the working folder (models/) for the design to load. It is saved with a version only if a page uses it.

enum ModelImport {
    static let extensions: Set<String> = ["glb", "gltf", "obj", "stl", "usdz"]
    /// Not an upload limit (Claude only gets pictures): the file is kept in every version that uses it and inlined
    /// into the preview, so far bigger ones make the app crawl.
    static let maxSize = 100_000_000

    static func isModel(_ path: String) -> Bool { extensions.contains((path as NSString).pathExtension.lowercased()) }

    /// Where an attached model sits in the working folder.
    static func path(_ name: String) -> String {
        "models/" + String(name.map { $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) ? $0 : "-" })
    }

    static func place(_ attachments: [Attachment], in dir: URL) {
        for a in attachments where a.isModel {
            let url = dir.appendingPathComponent(path(a.name))
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? a.data.write(to: url, options: .atomic)
        }
    }

    /// Drops new files in models/ that no page or script uses.
    static func prune(in dir: URL, base: DesignVersion?) {
        let all = Workspace.allFiles(in: dir)
        let added = all.filter { p in p.hasPrefix("models/") && isModel(p) && base?.files?.contains { $0.path == p } != true }
        guard !added.isEmpty else { return }
        let sources = all.filter { ["html", "js", "mjs"].contains(($0 as NSString).pathExtension.lowercased()) }
            .compactMap { Workspace.read($0, in: dir) }
        for p in added where !sources.contains(where: { $0.contains((p as NSString).lastPathComponent) }) {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(p))
        }
    }

    static func note(_ a: Attachment) -> String {
        let p = path(a.name), ext = (p as NSString).pathExtension.lowercased()
        let loader = ["glb": "GLTFLoader", "gltf": "GLTFLoader", "obj": "OBJLoader", "stl": "STLLoader", "usdz": "USDZLoader"][ext] ?? "GLTFLoader"
        return """
        <attached_3d_model name="\(a.name)" file="\(p)">
        The user attached this 3D model. The file is in your working directory at \(p). \(a.info)
        \(a.preview == nil ? "No preview could be rendered." : "The image after this note shows it from four sides (front, right, back, three-quarter from above).") Judge the model from these.
        To show it in a design (load the studio:three-shader skill): put <link id="model" rel="preload" as="fetch" href="\(p)"> in the page and pass document.getElementById("model").href to Three.js's \(loader). The app inlines the file there; a path written only in JavaScript won't load. Keep the file name.
        </attached_3d_model>
        """
    }

    /// Renders the model and measures it. Fills in the attachment's `preview` and `info`.
    @MainActor
    static func describe(_ a: Attachment) async -> Attachment {
        var out = a
        let ext = (a.name as NSString).pathExtension.lowercased()
        if ext == "usdz" { return sceneKit(a) }
        let r = PageRenderer(width: 600, height: 600, liveFrames: true)
        defer { r.close() }
        await r.load(page(ext: ext, base64: a.data.base64EncodedString()))
        for _ in 0..<480 {   // Three.js arrives from the network; big models take a while to read
            if await r.js("window.__result ? 1 : 0") as? Int == 1 { break }
            try? await Task.sleep(for: .milliseconds(250))
        }
        let d = await r.js("window.__result || null") as? [String: Any]
        if let s = d?["image"] as? String { out.preview = Data(base64Encoded: String(s.drop { $0 != "," }.dropFirst())) }
        out.info = d?["info"] as? String ?? (d?["error"] as? String).map { "It failed to load: \($0)" } ?? ""
        return out
    }

    /// USDZ is usually binary USD, which only Apple's frameworks read.
    @MainActor
    private static func sceneKit(_ a: Attachment) -> Attachment {
        var out = a
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".usdz")
        defer { try? FileManager.default.removeItem(at: url) }
        guard (try? a.data.write(to: url)) != nil, let scene = try? SCNScene(url: url) else { return out }
        let (lo, hi) = scene.rootNode.boundingBox
        let size = SCNVector3(hi.x - lo.x, hi.y - lo.y, hi.z - lo.z)
        let radius = max(0.001, (size.x * size.x + size.y * size.y + size.z * size.z).squareRoot() / 2)
        let centre = SCNVector3((lo.x + hi.x) / 2, (lo.y + hi.y) / 2, (lo.z + hi.z) / 2)
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.fieldOfView = 35
        camera.camera?.automaticallyAdjustsZRange = true
        scene.rootNode.addChildNode(camera)
        scene.background.contents = NSColor(white: 0.24, alpha: 1)
        let renderer = SCNRenderer(device: nil)
        renderer.scene = scene
        renderer.pointOfView = camera
        renderer.autoenablesDefaultLighting = true
        let sheet = NSImage(size: NSSize(width: 1200, height: 1200))
        let views: [(CGFloat, CGFloat)] = [(0, 0), (.pi / 2, 0), (.pi, 0), (.pi / 4, 0.5)]
        for (i, v) in views.enumerated() {
            let d = radius * 3.6
            camera.position = SCNVector3(centre.x + d * sin(v.0) * cos(v.1), centre.y + d * sin(v.1), centre.z + d * cos(v.0) * cos(v.1))
            camera.look(at: centre)
            let shot = renderer.snapshot(atTime: 0, with: CGSize(width: 600, height: 600), antialiasingMode: .multisampling4X)
            sheet.lockFocus()
            shot.draw(in: NSRect(x: (i % 2) * 600, y: i < 2 ? 600 : 0, width: 600, height: 600))
            sheet.unlockFocus()
        }
        out.preview = AppModel.makeAttachment(data: sheet.tiffRepresentation ?? Data(), name: a.name)?.data
        out.info = String(format: "Size %.3g × %.3g × %.3g units (width × height × depth).", Double(size.x), Double(size.y), Double(size.z))
        return out
    }

    private static func page(ext: String, base64: String) -> String {
        """
        <!doctype html><html><head><script type="importmap">{"imports":{"three":"https://unpkg.com/three@0.170.0/build/three.module.js","three/addons/":"https://unpkg.com/three@0.170.0/examples/jsm/"}}</script></head><body>
        <script type="module">
        try {
          const THREE = await import("three");
          const { RoomEnvironment } = await import("three/addons/environments/RoomEnvironment.js");
          const ext = "\(ext)";
          const bytes = await (await fetch("data:application/octet-stream;base64,\(base64)")).arrayBuffer();
          let object, clips = 0;
          if (ext === "glb" || ext === "gltf") {
            const { GLTFLoader } = await import("three/addons/loaders/GLTFLoader.js");
            const g = await new GLTFLoader().parseAsync(bytes, "");
            object = g.scene; clips = g.animations.length;
          } else if (ext === "obj") {
            const { OBJLoader } = await import("three/addons/loaders/OBJLoader.js");
            object = new OBJLoader().parse(new TextDecoder().decode(bytes));
          } else {
            const { STLLoader } = await import("three/addons/loaders/STLLoader.js");
            const g = new STLLoader().parse(bytes);
            object = new THREE.Mesh(g, new THREE.MeshStandardMaterial({ color: 0xbfbfbf, roughness: 0.6 }));
          }
          const names = [], materials = new Set();
          let meshes = 0, triangles = 0;
          object.traverse(o => {
            if (!o.isMesh) return;
            meshes++;
            const g = o.geometry;
            triangles += (g.index ? g.index.count : g.attributes.position.count) / 3 * (o.isInstancedMesh ? o.count : 1);
            [].concat(o.material).forEach(m => materials.add(m));
            if (o.name && names.length < 30) names.push(o.name);
          });
          const box = new THREE.Box3().setFromObject(object);
          if (box.isEmpty()) throw new Error("the file holds no geometry");
          const size = box.getSize(new THREE.Vector3()), centre = box.getCenter(new THREE.Vector3()), radius = size.length() / 2 || 1;

          const renderer = new THREE.WebGLRenderer({ antialias: true, preserveDrawingBuffer: true });
          renderer.setSize(600, 600); renderer.toneMapping = THREE.AgXToneMapping; renderer.toneMappingExposure = 1.15;
          const scene = new THREE.Scene();
          scene.background = new THREE.Color(0x3d3d3d);
          scene.environment = new THREE.PMREMGenerator(renderer).fromScene(new RoomEnvironment(), 0.04).texture;
          const key = new THREE.DirectionalLight(0xffffff, 1.6); key.position.set(4, 6, 5);
          scene.add(object, key);
          const camera = new THREE.PerspectiveCamera(35, 1, radius / 100, radius * 100);
          const sheet = document.createElement("canvas"); sheet.width = sheet.height = 1200;
          const ctx = sheet.getContext("2d");
          [[0, 0], [Math.PI / 2, 0], [Math.PI, 0], [Math.PI / 4, 0.5]].forEach(([a, e], i) => {
            const d = radius * 3.6;
            camera.position.set(centre.x + d * Math.sin(a) * Math.cos(e), centre.y + d * Math.sin(e), centre.z + d * Math.cos(a) * Math.cos(e));
            camera.lookAt(centre);
            renderer.render(scene, camera);
            ctx.drawImage(renderer.domElement, (i % 2) * 600, i < 2 ? 0 : 600, 600, 600);
          });
          const n = (v) => +v.toPrecision(3);
          window.__result = { image: sheet.toDataURL("image/png"),
            info: `Size ${n(size.x)} × ${n(size.y)} × ${n(size.z)} units (width × height × depth), centre at ${n(centre.x)}, ${n(centre.y)}, ${n(centre.z)}. `
              + `${meshes} mesh${meshes === 1 ? "" : "es"}, ${Math.round(triangles)} triangles, ${materials.size} material${materials.size === 1 ? "" : "s"}, ${clips} animation${clips === 1 ? "" : "s"}.`
              + (names.length ? ` Parts: ${names.join(", ")}.` : "") };
        } catch (e) { window.__result = { error: String((e && e.message) || e) }; }
        </script></body></html>
        """
    }
}
