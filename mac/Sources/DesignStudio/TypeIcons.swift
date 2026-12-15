import AppKit
import SwiftUI

/// Custom icons for the design types. All five are drawn on one 24-unit grid with the same
/// margin, stroke and corner radius, so none looks bigger or heavier than the others.
/// They are template images: they tint with foregroundStyle and work in menus and labels too.
enum TypeIcons {
    /// `color`: for menus, which show a template image drawn this way black; a dynamic colour follows light and dark.
    static func nsImage(_ type: DesignType, size: CGFloat, color: NSColor? = nil) -> NSImage {
        let img = NSImage(size: NSSize(width: size, height: size), flipped: true) { _ in
            let s = size / 24
            func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: x * s, y: y * s) }
            func rr(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> NSBezierPath {
                NSBezierPath(roundedRect: NSRect(x: x * s, y: y * s, width: w * s, height: h * s), xRadius: r * s, yRadius: r * s)
            }
            func line(_ pts: [(CGFloat, CGFloat)], close: Bool = false) -> NSBezierPath {
                let b = NSBezierPath()
                b.move(to: p(pts[0].0, pts[0].1))
                for q in pts.dropFirst() { b.line(to: p(q.0, q.1)) }
                if close { b.close() }
                return b
            }
            let w = max(1.25, 1.7 * s)
            var paths: [NSBezierPath] = []
            switch type {
            case .prototype:
                // A frame left open at the bottom right, with a solid cursor in the gap: "clickable", readable when small.
                let frame = NSBezierPath()
                frame.move(to: p(10, 19))
                frame.appendArc(from: p(3, 19), to: p(3, 4), radius: 2.5 * s)
                frame.appendArc(from: p(3, 4), to: p(21, 4), radius: 2.5 * s)
                frame.appendArc(from: p(21, 4), to: p(21, 19), radius: 2.5 * s)
                frame.line(to: p(21, 10))
                let cursor = line([(11.5, 11), (21.3, 14.6), (17, 16.5), (15.1, 20.8)], close: true)
                (color ?? .black).setFill()
                cursor.fill()
                paths = [frame, cursor]
            case .presentation:
                paths = [rr(3, 4, 18, 12, 2.5), line([(12, 16), (12, 20)]), line([(8.5, 20), (15.5, 20)]),
                         line([(8, 12.5), (8, 10.5)]), line([(12, 12.5), (12, 8.5)]), line([(16, 12.5), (16, 9.5)])]
            case .wireframe:
                let d = rr(3, 4, 18, 16, 2.5)
                d.setLineDash([3 * s, 2.4 * s], count: 2, phase: 0)
                paths = [d, line([(3, 9.5), (21, 9.5)]), line([(9.5, 9.5), (9.5, 20)])]
            case .document:
                paths = [rr(5, 3, 14, 18, 2.5), line([(8.5, 8), (15.5, 8)]), line([(8.5, 12), (15.5, 12)]), line([(8.5, 16), (12.5, 16)])]
            case .motion:
                paths = [rr(3, 5, 18, 14, 2.5), line([(10.2, 9.2), (15.2, 12), (10.2, 14.8)], close: true)]
            case .flyer:
                paths = [rr(5, 3, 14, 18, 2.5), rr(8, 6, 8, 6, 1), line([(8, 15.5), (16, 15.5)]), line([(8, 18), (12.5, 18)])]
            }
            (color ?? .black).setStroke()
            for b in paths { b.lineWidth = w; b.lineCapStyle = .round; b.lineJoinStyle = .round; b.stroke() }
            return true
        }
        img.isTemplate = color == nil
        return img
    }
}

/// A design's icon: its own kind's (3D object, shader), or its type's.
struct ProjectIcon: View {
    let project: Project
    var size: CGFloat = 14
    var body: some View {
        if let kind = project.ownKind { Image(systemName: kind.symbol).font(.system(size: size * 0.85, weight: .medium)) }
        else { TypeIcon(type: project.type, size: size) }
    }
}

/// The icon for a design type at a given point size. Drop-in for `Image(systemName: type.symbol)`.
struct TypeIcon: View {
    let type: DesignType
    var size: CGFloat = 14
    var body: some View {
        Image(nsImage: TypeIcons.nsImage(type, size: size)).renderingMode(.template)
    }
}
