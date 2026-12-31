import AppKit
import CoreGraphics

let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let root = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
let black = NSColor(srgbRed: 0.035, green: 0.041, blue: 0.044, alpha: 1)
let paper = NSColor(srgbRed: 0.945, green: 0.951, blue: 0.939, alpha: 1)
let mint = NSColor(srgbRed: 0.65, green: 0.80, blue: 0.70, alpha: 1)
let muted = NSColor(srgbRed: 0.55, green: 0.61, blue: 0.58, alpha: 1)
let photo: NSImage? = nil

func render(_ name: String, _ w: Int, _ h: Int, _ draw: (CGContext) -> Void) throws {
  let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
  let ctx = NSGraphicsContext(bitmapImageRep: rep)!
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = ctx
  draw(ctx.cgContext)
  NSGraphicsContext.restoreGraphicsState()
  try rep.representation(using: .jpeg, properties: [.compressionFactor: 0.90])!.write(
    to: output.appendingPathComponent(name + ".jpg"))
}
func text(
  _ s: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ weight: NSFont.Weight,
  _ color: NSColor, _ kern: CGFloat = 0
) {
  (s as NSString).draw(
    at: NSPoint(x: x, y: y),
    withAttributes: [
      .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .kern: kern,
    ])
}
func line(
  _ c: CGContext, _ x: CGFloat, _ y: CGFloat, _ x2: CGFloat, _ y2: CGFloat, _ color: NSColor,
  _ width: CGFloat = 1
) {
  c.setStrokeColor(color.cgColor)
  c.setLineWidth(width)
  c.setLineCap(.round)
  c.move(to: CGPoint(x: x, y: y))
  c.addLine(to: CGPoint(x: x2, y: y2))
  c.strokePath()
}
func rect(_ c: CGContext, _ r: CGRect, _ col: NSColor) {
  c.setFillColor(col.cgColor)
  c.fill(r)
}
func circle(
  _ c: CGContext, _ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ color: NSColor,
  _ filled: Bool = true
) {
  let r = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
  if filled {
    c.setFillColor(color.cgColor)
    c.fillEllipse(in: r)
  } else {
    c.setStrokeColor(color.cgColor)
    c.setLineWidth(1.7)
    c.strokeEllipse(in: r)
  }
}
func mark(_ c: CGContext, _ type: String) {
  let oX: CGFloat = 730
  let oY: CGFloat = 150
  let quiet = mint.withAlphaComponent(0.23)
  switch type {
  case "home":
    for i in 0..<4 {
      let x = oX + CGFloat(i) * 28
      let h = CGFloat(42 + i * 19)
      let col = i == 3 ? mint : quiet
      rect(c, CGRect(x: x, y: oY - 54, width: 13, height: h), col)
    }
    line(c, oX - 7, oY - 58, oX + 104, oY - 58, quiet)
  case "plan":
    for i in 0..<3 {
      let y = oY + 36 - CGFloat(i) * 32
      circle(c, oX, y, 7, i == 0 ? mint : quiet, false)
      line(c, oX + 19, y, oX + 102, y, i == 0 ? mint : quiet, 2)
    }
  case "capture":
    for (x, y) in [(oX - 15, oY - 36), (oX + 92, oY - 36), (oX - 15, oY + 46), (oX + 92, oY + 46)] {
      let dx = x < oX ? 19.0 : -19.0
      let dy = y < oY ? 19.0 : -19.0
      line(c, x, y, x + dx, y, mint, 2)
      line(c, x, y, x, y + dy, mint, 2)
    }
    line(c, oX + 38, oY - 17, oX + 38, oY + 23, mint, 3)
    line(c, oX + 18, oY + 3, oX + 58, oY + 3, mint, 3)
  case "notes":
    let r = CGRect(x: oX, y: oY - 48, width: 88, height: 99)
    c.setStrokeColor(mint.cgColor)
    c.setLineWidth(2)
    c.stroke(r)
    for i in 0..<4 {
      line(
        c, oX + 13, oY + 30 - CGFloat(i) * 19, oX + (i == 3 ? 52 : 74), oY + 30 - CGFloat(i) * 19,
        i == 0 ? mint : quiet, 2)
    }
  case "projects":
    for i in 0..<3 {
      let r = CGRect(x: oX + CGFloat(i) * 15, y: oY - 50 + CGFloat(i) * 15, width: 74, height: 64)
      c.setStrokeColor((i == 2 ? mint : quiet).cgColor)
      c.setLineWidth(2)
      c.stroke(r)
    }
  case "recap":
    let points = [
      CGPoint(x: oX - 20, y: oY - 38), CGPoint(x: oX + 4, y: oY - 18),
      CGPoint(x: oX + 25, y: oY - 28), CGPoint(x: oX + 52, y: oY + 5),
      CGPoint(x: oX + 70, y: oY - 7), CGPoint(x: oX + 109, y: oY + 41),
    ]
    for (a, b) in zip(points, points.dropFirst()) { line(c, a.x, a.y, b.x, b.y, mint, 3) }
    circle(c, points.last!.x, points.last!.y, 5, mint)
    line(c, oX - 20, oY - 50, oX + 110, oY - 50, quiet)
  case "music":
    let heights: [CGFloat] = [22, 45, 77, 34, 92, 58, 27, 64, 33]
    for (i, h) in heights.enumerated() {
      let x = oX - 13 + CGFloat(i) * 14
      line(c, x, oY - h / 2, x, oY + h / 2, i == 4 ? mint : mint.withAlphaComponent(0.60), 4)
    }
  case "calendar":
    for i in 0..<5 {
      for j in 0..<3 {
        let col = (i == 2 && j == 1) ? mint : quiet
        rect(
          c,
          CGRect(x: oX - 10 + CGFloat(i) * 24, y: oY - 35 + CGFloat(j) * 26, width: 16, height: 16),
          col)
      }
    }
    line(c, oX - 10, oY + 49, oX + 106, oY + 49, quiet, 2)
  case "receipt":
    circle(c, oX + 42, oY + 4, 42, quiet, false)
    line(c, oX + 22, oY + 3, oX + 37, oY - 13, mint, 4)
    line(c, oX + 37, oY - 13, oX + 65, oY + 20, mint, 4)
  default:
    circle(c, oX + 42, oY, 43, quiet, false)
    text("?", oX + 26, oY - 30, 47, .light, mint)
  }
}
let titles: [(String, String, String)] = [
  ("home", "YOUR COMMAND CENTER", "Make every day count."),
  ("plan", "THE DAILY PLAN", "One task at a time."),
  ("capture", "QUICK CAPTURE", "Catch the thought."),
  ("notes", "PRIVATE NOTES", "Ideas worth keeping."),
  ("projects", "PROJECTS", "Build what matters."),
  ("recap", "THE DAILY RECORD", "Progress, earned."),
  ("music", "EDIT LIBRARY", "Find your rhythm."),
  ("calendar", "YOUR SCHEDULE", "Make time for it."),
  ("receipt", "SAVED", "Back to work."),
  ("help", "GET STARTED", "Less noise. More momentum."),
]
for (kind, title, sub) in titles {
  try render(kind, 960, 300) { c in
    rect(c, CGRect(x: 0, y: 0, width: 960, height: 300), black)
    if let photo, kind == "home" || kind == "recap" {
      NSGraphicsContext.current?.imageInterpolation = .high
      photo.draw(
        in: NSRect(x: 405, y: -22, width: 555, height: 350), from: .zero, operation: .sourceOver,
        fraction: 0.23, respectFlipped: true, hints: nil)
      let colors =
        [
          black.cgColor, black.withAlphaComponent(0.94).cgColor,
          black.withAlphaComponent(0.40).cgColor,
        ] as CFArray
      if let g = CGGradient(
        colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.50, 1])
      {
        c.drawLinearGradient(
          g, start: CGPoint(x: 310, y: 150), end: CGPoint(x: 960, y: 150), options: [])
      }
    } else {
      let colors =
        [black.cgColor, NSColor(srgbRed: 0.055, green: 0.075, blue: 0.068, alpha: 1).cgColor]
        as CFArray
      if let g = CGGradient(
        colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])
      {
        c.drawLinearGradient(
          g, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 960, y: 300), options: [])
      }
    }
    // A short editorial rule and one restrained brand-green accent.
    line(c, 48, 38, 912, 38, paper.withAlphaComponent(0.14))
    line(c, 48, 38, 126, 38, mint, 2)
    text(title, 48, 226, 11, .semibold, mint, 2.1)
    text("momentum.", 45, 122, 77, .semibold, paper, -3.6)
    text(sub, 50, 82, 17, .medium, muted, 0.15)
    line(c, 675, 77, 675, 228, paper.withAlphaComponent(0.10))
    mark(c, kind)
    text("M / 01", 862, 248, 10, .medium, paper.withAlphaComponent(0.40), 1.0)
  }
}
try render("avatar", 512, 512) { c in
  rect(c, CGRect(x: 0, y: 0, width: 512, height: 512), black)
  // Match the existing app icon's lettermark and keep its safe circle margin.
  let mark = "m."
  let attrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 198, weight: .semibold), .foregroundColor: paper, .kern: -9,
  ]
  let size = (mark as NSString).size(withAttributes: attrs)
  (mark as NSString).draw(
    at: NSPoint(x: (512 - size.width) / 2, y: (512 - size.height) / 2 + 7), withAttributes: attrs)
}
print("11 JPEG brand assets")
