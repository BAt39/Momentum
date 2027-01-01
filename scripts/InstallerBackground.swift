import AppKit

let size = NSSize(width: 720, height: 440)
let canvas = NSImage(size: size)
canvas.lockFocus()
let bounds = NSRect(origin: .zero, size: size)
let graphite = NSColor(srgbRed: 0.045, green: 0.055, blue: 0.052, alpha: 1)
let black = NSColor(srgbRed: 0.027, green: 0.035, blue: 0.031, alpha: 1)
NSGradient(starting: graphite, ending: black)!.draw(in: bounds, angle: -70)

func text(_ value: String, x: CGFloat, y: CGFloat, font: NSFont, color: NSColor) {
    (value as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: [.font: font, .foregroundColor: color])
}
let mint = NSColor(srgbRed: 0.60, green: 0.80, blue: 0.68, alpha: 1)
let white = NSColor(srgbRed: 0.91, green: 0.94, blue: 0.92, alpha: 1)
text("momentum.", x: 42, y: 352, font: .systemFont(ofSize: 44, weight: .semibold), color: white)
text("MAKE EVERY DAY COUNT", x: 44, y: 329, font: .monospacedSystemFont(ofSize: 10, weight: .medium), color: mint)
let line = NSBezierPath()
line.move(to: NSPoint(x: 44,y: 304)); line.line(to: NSPoint(x: 676,y: 304)); line.lineWidth = 1
mint.withAlphaComponent(0.20).setStroke(); line.stroke()
// Restrained particles and a thin installation path invoke the website without visual noise.
var seed: UInt64 = 1261
func random() -> CGFloat { seed = 2862933555777941757 &* seed &+ 3037000493; return CGFloat((seed >> 33) & 0x7fffffff) / CGFloat(0x7fffffff) }
for _ in 0..<420 {
    let x = 20 + random() * 680, y = 28 + random() * 265
    let r = random() * 1.15 + 0.28
    mint.withAlphaComponent(0.025 + random() * 0.14).setFill()
    NSBezierPath(ovalIn: NSRect(x:x,y:y,width:r,height:r)).fill()
}
let arrow = NSBezierPath(); arrow.lineWidth = 1.8; arrow.lineCapStyle = .round
arrow.move(to: NSPoint(x: 303, y: 168)); arrow.line(to: NSPoint(x: 417, y: 168))
arrow.move(to: NSPoint(x: 406, y: 176)); arrow.line(to: NSPoint(x: 417, y: 168)); arrow.line(to: NSPoint(x: 406, y: 160))
mint.withAlphaComponent(0.75).setStroke(); arrow.stroke()
let caption = "Drag Momentum to Applications."
let font = NSFont.systemFont(ofSize: 14, weight: .medium)
let w = (caption as NSString).size(withAttributes: [.font:font]).width
text(caption, x: (720-w)/2, y: 74, font: font, color: white.withAlphaComponent(0.72))
text("MACOS 26+  /  APPLE SILICON", x: 44, y: 26, font: .monospacedSystemFont(ofSize: 9, weight: .medium), color: mint.withAlphaComponent(0.55))
canvas.unlockFocus()
let bitmap = NSBitmapImageRep(data: canvas.tiffRepresentation!)!
try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
