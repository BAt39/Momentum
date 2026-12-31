import Foundation
import ImageIO
import Vision

// Local image-only metadata. No network, recognition identities, or user content transmission.
for argument in CommandLine.arguments.dropFirst() {
  let url = URL(fileURLWithPath: argument)
  let text = VNRecognizeTextRequest()
  text.recognitionLevel = .fast
  let faces = VNDetectFaceRectanglesRequest()
  try? VNImageRequestHandler(url: url).perform([text, faces])
  let boxes =
    text.results?.compactMap { observation -> [String: Any]? in
      guard let value = observation.topCandidates(1).first?.string else { return nil }
      let b = observation.boundingBox
      return ["text": value, "x": b.minX, "y": 1 - b.maxY, "w": b.width, "h": b.height]
    } ?? []
  let faceBoxes =
    faces.results?.map { observation -> [String: Double] in
      let b = observation.boundingBox
      return ["x": b.midX, "y": 1 - b.midY, "w": b.width, "h": b.height]
    } ?? []
  var width = 0
  var height = 0
  if let src = CGImageSourceCreateWithURL(url as CFURL, nil),
    let properties = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
  {
    width = properties[kCGImagePropertyPixelWidth] as? Int ?? 0
    height = properties[kCGImagePropertyPixelHeight] as? Int ?? 0
  }
  let record: [String: Any] = [
    "file": url.lastPathComponent, "text": boxes, "faces": faceBoxes, "width": width,
    "height": height,
  ]
  if let data = try? JSONSerialization.data(withJSONObject: record),
    let line = String(data: data, encoding: .utf8)
  {
    print(line)
  }
}
