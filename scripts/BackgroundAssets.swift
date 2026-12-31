import AppKit
import CoreGraphics

let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let width = 1600
let height = 900
let bitmap = NSBitmapImageRep(
  bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
)!
let graphics = NSGraphicsContext(bitmapImageRep: bitmap)!
let context = graphics.cgContext
let colorSpace = CGColorSpaceCreateDeviceRGB()
func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
  CGColor(red: r, green: g, blue: b, alpha: a)
}

context.setFillColor(color(0.026, 0.029, 0.032))
context.fill(CGRect(x: 0, y: 0, width: width, height: height))
let wash = CGGradient(
  colorsSpace: colorSpace,
  colors: [color(0.15, 0.23, 0.21), color(0.045, 0.067, 0.06), color(0.026, 0.029, 0.032)]
    as CFArray,
  locations: [0, 0.45, 1]
)!
context.drawRadialGradient(
  wash, startCenter: CGPoint(x: 1290, y: 770), startRadius: 0,
  endCenter: CGPoint(x: 1140, y: 500), endRadius: 1050,
  options: [.drawsAfterEndLocation]
)
// Fine curved planes, placed away from the copy area.
for index in 0..<90 {
  let i = CGFloat(index)
  let path = CGMutablePath()
  path.move(to: CGPoint(x: 820 + i * 5, y: -160))
  path.addCurve(
    to: CGPoint(x: 1700, y: 1020 - i * 2.4),
    control1: CGPoint(x: 550 + i * 7.5, y: 240 + i * 5),
    control2: CGPoint(x: 1510 + i * 2.8, y: 360 + i * 7)
  )
  let energy = pow(sin(.pi * i / 90), 3)
  context.setStrokeColor(color(0.56, 0.72, 0.64, 0.005 + energy * 0.022))
  context.setLineWidth(1.0)
  context.addPath(path)
  context.strokePath()
}
let jpeg = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.89])!
try jpeg.write(to: output.appendingPathComponent("hero.jpg"))
try jpeg.write(to: output.appendingPathComponent("wallpaper.jpg"))
