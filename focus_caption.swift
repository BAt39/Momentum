import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Thin, restrained editorial typography. Real transparent PNG, not a title
// card. Native CoreText is available on the installed Mac without Pillow or
// FFmpeg drawtext, and the same overlay is baked across the moving montage.
guard CommandLine.arguments.count == 3 else { exit(2) }
let text = CommandLine.arguments[1]
guard !text.isEmpty, text.count <= 120 else { exit(2) }
let output = URL(fileURLWithPath: CommandLine.arguments[2])
let width = 1024
let height = 576
guard let space = CGColorSpace(name: CGColorSpace.sRGB),
  let ctx = CGContext(
    data: nil, width: width, height: height, bitsPerComponent: 8,
    bytesPerRow: width * 4, space: space,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
else { exit(3) }
ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))
func makeLine(_ size: CGFloat) -> CTLine {
  let font = CTFontCreateWithName("HelveticaNeue-Medium" as CFString, size, nil)
  let attrs: [NSAttributedString.Key: Any] = [
    NSAttributedString.Key(rawValue: kCTFontAttributeName as String): font,
    NSAttributedString.Key(rawValue: kCTForegroundColorAttributeName as String): CGColor(
      red: 0.965, green: 0.961, blue: 0.949, alpha: 1.0),
    NSAttributedString.Key(rawValue: kCTKernAttributeName as String): 0.10,
    NSAttributedString.Key(rawValue: kCTStrokeWidthAttributeName as String): -3.2,
    NSAttributedString.Key(rawValue: kCTStrokeColorAttributeName as String): CGColor(
      red: 0.025, green: 0.025, blue: 0.025, alpha: 0.97),
  ]
  return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
}
var size: CGFloat = 28
var line = makeLine(size)
while CTLineGetTypographicBounds(line, nil, nil, nil) > 840 && size > 22 {
  size -= 1
  line = makeLine(size)
}
var ascent: CGFloat = 0
var descent: CGFloat = 0
let span = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
ctx.setShouldAntialias(true)
ctx.textMatrix = .identity
// Small, centered and slightly below the visual horizon; soft, short shadow
// maintains contrast on headlights and night footage without a background box.
ctx.setShadow(
  offset: CGSize(width: 0, height: -1.5), blur: 3.2,
  color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.9))
ctx.textPosition = CGPoint(
  x: (CGFloat(width) - span) / 2,
  y: CGFloat(height) * 0.46 - (ascent - descent) / 2)
CTLineDraw(line, ctx)
guard let image = ctx.makeImage(),
  let dest = CGImageDestinationCreateWithURL(
    output as CFURL, UTType.png.identifier as CFString, 1, nil)
else { exit(4) }
CGImageDestinationAddImage(dest, image, nil)
guard CGImageDestinationFinalize(dest) else { exit(4) }
