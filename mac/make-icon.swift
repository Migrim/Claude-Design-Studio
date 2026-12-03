// Renders the app icon (1024×1024 PNG) with CoreGraphics. Usage: swift make-icon.swift out.png
import AppKit

let size: CGFloat = 1024
let img = NSImage(size: NSSize(width: size, height: size))
img.lockFocus()
let ctx = NSGraphicsContext.current!.cgContext

// macOS icon grid: 824pt squircle centred in 1024 canvas.
let inset: CGFloat = 100
let rect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
let shape = NSBezierPath(roundedRect: rect, xRadius: 185, yRadius: 185)

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: NSColor.black.withAlphaComponent(0.28).cgColor)
NSColor.white.setFill(); shape.fill()
ctx.restoreGState()

shape.addClip()
let bg = NSGradient(colors: [NSColor(red: 0.99, green: 0.98, blue: 0.96, alpha: 1), NSColor(red: 0.93, green: 0.91, blue: 0.88, alpha: 1)])!
bg.draw(in: rect, angle: -90)

// Back card
let back = NSBezierPath(roundedRect: CGRect(x: 268, y: 400, width: 420, height: 330), xRadius: 44, yRadius: 44)
NSColor(red: 0.85, green: 0.47, blue: 0.33, alpha: 0.28).setFill(); back.fill()

// Front card with gradient
let frontRect = CGRect(x: 336, y: 300, width: 420, height: 330)
let front = NSBezierPath(roundedRect: frontRect, xRadius: 44, yRadius: 44)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 30, color: NSColor.black.withAlphaComponent(0.18).cgColor)
NSColor(red: 0.85, green: 0.42, blue: 0.27, alpha: 1).setFill(); front.fill()
ctx.restoreGState()
ctx.saveGState(); front.addClip()
NSGradient(colors: [NSColor(red: 0.95, green: 0.58, blue: 0.36, alpha: 1), NSColor(red: 0.80, green: 0.36, blue: 0.24, alpha: 1)])!.draw(in: frontRect, angle: -60)
// UI lines on the card
NSColor.white.withAlphaComponent(0.92).setFill()
NSBezierPath(roundedRect: CGRect(x: 384, y: 540, width: 190, height: 30), xRadius: 15, yRadius: 15).fill()
NSColor.white.withAlphaComponent(0.55).setFill()
NSBezierPath(roundedRect: CGRect(x: 384, y: 492, width: 300, height: 20), xRadius: 10, yRadius: 10).fill()
NSBezierPath(roundedRect: CGRect(x: 384, y: 458, width: 250, height: 20), xRadius: 10, yRadius: 10).fill()
NSColor.white.withAlphaComponent(0.92).setFill()
NSBezierPath(roundedRect: CGRect(x: 384, y: 360, width: 130, height: 50), xRadius: 25, yRadius: 25).fill()
ctx.restoreGState()

// Cursor
let cursor = NSBezierPath()
let o = CGPoint(x: 640, y: 420)
cursor.move(to: o)
cursor.line(to: CGPoint(x: o.x + 0, y: o.y - 200))
cursor.line(to: CGPoint(x: o.x + 52, y: o.y - 152))
cursor.line(to: CGPoint(x: o.x + 92, y: o.y - 236))
cursor.line(to: CGPoint(x: o.x + 128, y: o.y - 220))
cursor.line(to: CGPoint(x: o.x + 90, y: o.y - 138))
cursor.line(to: CGPoint(x: o.x + 158, y: o.y - 132))
cursor.close()
cursor.lineJoinStyle = .round
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 14, color: NSColor.black.withAlphaComponent(0.3).cgColor)
NSColor(white: 0.1, alpha: 1).setFill(); cursor.fill()
ctx.restoreGState()
NSColor.white.setStroke(); cursor.lineWidth = 14; cursor.stroke()
NSColor(white: 0.1, alpha: 1).setFill(); cursor.fill()

img.unlockFocus()
let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
