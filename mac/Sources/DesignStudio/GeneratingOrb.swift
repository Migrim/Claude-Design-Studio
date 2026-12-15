import SwiftUI

/// The animated dot orb shown in the composer while Claude works (Settings → General → Working animation).
/// The maths matches the preview page the styles were chosen from.
enum OrbStyle: String, CaseIterable, Identifiable {
    case rubik, slide, assembly, layers
    var id: String { rawValue }
    var name: String {
        switch self {
        case .rubik: "Rubik's Cube"; case .slide: "Slide Puzzle"; case .assembly: "Assembly"; case .layers: "Layers"
        }
    }

    /// The style to use: the saved choice, or for "random" one picked per generation (stable while it runs).
    static func resolve(_ saved: String, seed: Double) -> OrbStyle {
        if let s = OrbStyle(rawValue: saved) { return s }
        return allCases[Int(abs(seed).rounded()) % allCases.count]
    }

    // MARK: Geometry

    struct P { var x, y, z: Double; var a: Double = 1 }

    private static let tau = Double.pi * 2
    private static let lattice: [P] = {
        var out: [P] = []
        for x in -1...1 { for y in -1...1 { for z in -1...1 { out.append(P(x: Double(x), y: Double(y), z: Double(z))) } } }
        return out
    }()

    private static func rotX(_ p: P, _ a: Double) -> P { let c = cos(a), s = sin(a); return P(x: p.x, y: p.y * c - p.z * s, z: p.y * s + p.z * c, a: p.a) }
    private static func rotY(_ p: P, _ a: Double) -> P { let c = cos(a), s = sin(a); return P(x: p.x * c + p.z * s, y: p.y, z: -p.x * s + p.z * c, a: p.a) }
    private static func rotZ(_ p: P, _ a: Double) -> P { let c = cos(a), s = sin(a); return P(x: p.x * c - p.y * s, y: p.x * s + p.y * c, z: p.z, a: p.a) }
    private static func rotAxis(_ p: P, _ axis: Int, _ a: Double) -> P { axis == 0 ? rotX(p, a) : axis == 1 ? rotY(p, a) : rotZ(p, a) }
    private static func coord(_ p: P, _ axis: Int) -> Double { axis == 0 ? p.x : axis == 1 ? p.y : p.z }
    private static func ease(_ p: Double) -> Double { p < 0.5 ? 4 * p * p * p : 1 - pow(-2 * p + 2, 3) / 2 }
    private static func clamp01(_ v: Double) -> Double { min(1, max(0, v)) }
    private static func lerp(_ a: P, _ b: P, _ m: Double) -> P { P(x: a.x + (b.x - a.x) * m, y: a.y + (b.y - a.y) * m, z: a.z + (b.z - a.z) * m) }
    private static func rand(_ k: Double) -> Double { let v = sin(k * 12.9898 + 78.233) * 43758.5453; return v - floor(v) }
    private static func tumble(_ p: P, _ t: Double) -> P { rotX(rotY(p, t * 0.55), 0.55 + 0.18 * sin(t * 0.45)) }

    /// Dot positions (≈ ±1.75 units) at time t; `a` is extra opacity for fading dots.
    func points(_ t: Double) -> [P] {
        typealias O = OrbStyle
        switch self {
        case .rubik:
            let L = 0.9, k = floor(t / L)
            let p = min(1, (t / L - k) / 0.62)
            let a = (O.rand(k) < 0.5 ? 1 : -1) * Double.pi / 2 * O.ease(p)
            let axis = Int(O.rand(k + 7) * 3), layer = Double(Int(O.rand(k + 13) * 3) - 1)
            return O.lattice.map { q in
                var r = q
                if O.coord(q, axis) == layer { r = O.rotAxis(r, axis, a) }
                return O.tumble(r, t)
            }

        case .slide:
            let L = 0.8, k = floor(t / L)
            let p = O.ease(min(1, (t / L - k) / 0.6))
            let axis = Int(O.rand(k + 4) * 3), slideAxis = (axis + 1 + Int(O.rand(k + 6) * 2)) % 3
            let row = Double(Int(O.rand(k + 8) * 3) - 1), dir: Double = O.rand(k + 1) < 0.5 ? 1 : -1
            return O.lattice.map { q in
                var r = q
                if O.coord(q, axis).rounded() == row {
                    var v = O.coord(r, slideAxis) + dir * p
                    if v > 1.5 { v -= 3 }
                    if v < -1.5 { v += 3 }
                    switch slideAxis { case 0: r.x = v; case 1: r.y = v; default: r.z = v }
                    r.a = O.clamp01((1.5 - abs(v)) / 0.5)          // fade past the edge, back in on the other side
                }
                var out = O.tumble(r, t * 0.7)
                out.a = r.a
                return out
            }

        case .assembly:
            let L = 3.2, k = floor(t / L), f = t / L - k
            let easeOut = { (p: Double) in 1 - pow(1 - p, 3) }, easeIn4 = { (p: Double) in p * p * p * p }
            // Where dot i waits outside the orb before cycle n (also where it bursts to at the end of cycle n-1).
            func far(_ n: Double, _ i: Double) -> P {
                let th = O.rand(n * 31 + i) * O.tau, ph = acos(2 * O.rand(n * 17 + i * 3) - 1), R = 2.7 + O.rand(n * 7 + i) * 0.5
                return P(x: sin(ph) * cos(th) * R, y: cos(ph) * R, z: sin(ph) * sin(th) * R)
            }
            let axis = Int(O.rand(k * 3 + 2) * 3), dir: Double = O.rand(k * 5 + 1) < 0.5 ? 1 : -1
            let turns: Double = O.rand(k * 11 + 9) < 0.3 ? 2 : 1                       // sometimes a double twist
            let style = Int(O.rand(k * 19 + 4) * 3)                                      // 0 radial · 1 sweep · 2 spiral
            let sx = O.rand(k * 23) - 0.5, sy = O.rand(k * 29) - 0.5, sz = O.rand(k * 37) - 0.5
            let sl = max(1e-9, (sx * sx + sy * sy + sz * sz).squareRoot())
            let twist = dir * turns * Double.pi / 2 * O.ease(O.clamp01((f - 0.38) / (turns == 2 ? 0.3 : 0.22)))
            let squeeze = 1 - 0.16 * sin(O.clamp01((f - 0.66) / 0.09) * Double.pi)    // pull in before the burst
            return O.lattice.enumerated().map { idx, q in
                let i = Double(idx)
                let inSt = O.rand(k * 13 + i * 7) * 0.12
                let inM = easeOut(O.clamp01((f - inSt) / 0.26))
                let outSt = style == 1 ? ((q.x * sx + q.y * sy + q.z * sz) / sl + 1.75) / 3.5 * 0.07 : O.rand(k * 41 + i) * 0.03
                let outM = easeIn4(O.clamp01((f - 0.72 - outSt) / 0.12))
                let tight = f > 0.6 ? squeeze : 1
                let h0 = O.rotAxis(q, axis, twist)
                let home = P(x: h0.x * tight, y: h0.y * tight, z: h0.z * tight)
                var p: P
                if outM > 0 {
                    p = O.lerp(home, far(k + 1, i), outM)
                    if style == 2 { p = O.rotAxis(p, (axis + 1) % 3, sin(outM * Double.pi) * 1.4 * dir) }
                } else {
                    p = O.lerp(far(k, i), home, inM)
                }
                return O.tumble(p, t * 0.6)
            }

        case .layers:
            let L = 4.2, f = t / L - floor(t / L)
            let easeOut = { (p: Double) in 1 - pow(1 - p, 3) }, easeIn = { (p: Double) in p * p * p }
            return O.lattice.map { q in
                let n: Double = q.y == 1 ? 0 : q.y == 0 ? 1 : 2                 // bottom (y down), middle, top
                let inM = easeOut(O.clamp01((f - n * 0.14) / 0.16))
                let outM = easeIn(O.clamp01((f - 0.56 - n * 0.14) / 0.16))
                let off = -3 * (1 - inM) + 3 * outM                            // in from the left, out to the right
                var r = O.rotX(O.rotY(P(x: q.x + off, y: q.y, z: q.z), t * 0.45), 0.42)
                r.a = O.clamp01(1 - abs(off) / 2.4)
                return r
            }
        }
    }
}

/// A 26pt orb running one style. `start` is when its clock begins (so each run starts from the top).
struct OrbView: View {
    var style: OrbStyle
    var start: Date

    var body: some View {
        ZStack {
            Circle().fill(Color.appAccent.opacity(0.14))      // a faint disc, so it still reads as a button
            TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
                let t = max(0, ctx.date.timeIntervalSince(start))
                Canvas { g, size in
                    let k = size.width / 26                                       // drawn in 26pt units
                    let scale = 5.3
                    for p in style.points(t).sorted(by: { $0.z < $1.z }) where p.a > 0 {
                        let f = 3.6 / (3.6 - p.z * 0.5)
                        let depth = min(1, max(0, (p.z + 1.75) / 3.5))
                        let d = (1.0 + 1.3 * depth) * k                          // a touch larger: colour on tint is softer than white on colour
                        let c = CGPoint(x: (13 + p.x * scale * f) * k, y: (13 + p.y * scale * f) * k)
                        g.fill(Path(ellipseIn: CGRect(x: c.x - d / 2, y: c.y - d / 2, width: d, height: d)),
                               with: .color(Color.appAccent.opacity((0.5 + 0.5 * depth) * p.a)))
                    }
                }
            }
        }
        .clipShape(Circle())
    }
}

/// The composer's button while Claude works: the chosen orb, turning into the stop button on hover.
/// Fixed 26pt, so nothing around it moves.
struct GeneratingOrb: View {
    @Environment(AppModel.self) private var model
    @AppStorage("orbStyle") private var orbStyle = "rubik"
    var hovering: Bool

    var body: some View {
        let start = model.startedAt
        ZStack {
            OrbView(style: OrbStyle.resolve(orbStyle, seed: start.timeIntervalSince1970), start: start)
                .opacity(hovering ? 0 : 1)
            Circle().fill(Color.appAccent)
                .overlay(Image(systemName: "stop.fill").font(.system(size: 11, weight: .bold)).foregroundStyle(Color.onAccent))
                .opacity(hovering ? 1 : 0)
        }
        .frame(width: 26, height: 26)
        .contentShape(Circle())
        .motion(.easeOut(duration: 0.18), value: hovering)
        .accessibilityLabel("Stop generating")
    }
}
